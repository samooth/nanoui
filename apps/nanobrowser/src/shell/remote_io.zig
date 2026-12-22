//! The renderer process's side of a tab: its frames drawn where the page
//! goes, the window's input forwarded to it, and its messages taken as a
//! local engine's would be. Browser keeps the tab; this keeps the wire.
const std = @import("std");
const ui = @import("nanoui").ui;
const nanoui = @import("nanoui");
const client = @import("../client.zig");
const remote_mod = @import("remote.zig");
const shm = @import("../shm.zig");
const transport = @import("../transport.zig");
const Tab = @import("tab.zig").Tab;
const Browser = @import("browser.zig").Browser;

/// As many renderer processes at once: a page can't take the machine by
/// opening tabs. Beyond it a tab's engine runs in process, as it did.
pub const max_remotes = 6;

/// The renderers running now, parked ones and iframes included.
pub fn remotes(b: *const Browser) usize {
    var n: usize = b.parked.items.len;
    for (b.tabs.items) |t| {
        n += @intFromBool(t.remote != null);
        n += t.frame_remotes.items.len;
    }
    return n;
}

/// The engine of `t` in its process, if the event loop can carry its
/// messages and the cap allows another.
pub fn start(b: *Browser, t: *Tab) void {
    if (b.io == null or t.remote != null) return;
    if (remotes(b) >= max_remotes) {
        std.log.warn("nanobrowser: {d} renderers already running; this tab's engine stays in process", .{max_remotes});
        return;
    }
    spawnFor(b, t, "");
}

fn spawnFor(b: *Browser, t: *Tab, site_key: []const u8) void {
    const io = b.io orelse return;
    const w: u32 = @intFromFloat(@max(1, b.page_size[0]));
    const h: u32 = @intFromFloat(@max(1, b.page_size[1]));
    t.remote = remote_mod.Remote.start(b.gpa, io, w, h, b, woke) catch |e| blk: {
        std.debug.print("remote start failed: {t}\n", .{e});
        break :blk null;
    };
    if (t.remote) |nr| {
        nr.setSite(site_key);
        shareFonts(b, nr);
    }
}

/// The fonts this process reads itself, sent to a renderer it starts: the
/// sandbox keeps them from the disk. On Apple's systems CoreText serves them,
/// so only the marker goes.
fn shareFonts(b: *Browser, r: *remote_mod.Remote) void {
    if (!ui.portable) return r.send(.fonts_done);
    const io = b.io orelse return r.send(.fonts_done);
    var ts = ui.TextSystem.init(b.gpa);
    defer ts.deinit();
    var paths: std.ArrayList([]const u8) = .empty;
    defer paths.deinit(b.gpa);
    ui.fontShare.filePaths(&ts, &paths) catch return r.send(.fonts_done);
    for (paths.items) |path| {
        const body = std.Io.Dir.cwd().readFileAlloc(io, path, b.gpa, .limited(256 << 20)) catch continue;
        defer b.gpa.free(body);
        var it: client.FileChunks = .{ .body = body };
        while (it.next()) |piece| r.send(.{ .font_file = .{ .path = path, .bytes = piece.bytes, .last = piece.last } });
    }
    r.send(.fonts_done);
}

/// The most renderers kept for later tabs: each is a process with its
/// memory, so a few, not every site ever visited.
pub const max_parked = 2;

/// Keeps `t`'s renderer for a later tab of its site, and lets its page go.
pub fn park(b: *Browser, t: *Tab) void {
    // Its iframe renderers belong to the page being let go: they stop.
    for (t.frame_remotes.items) |f| f.stop();
    t.frame_remotes.clearRetainingCapacity();
    const r = t.remote orelse return;
    t.remote = null;
    r.idle();
    while (b.parked.items.len >= max_parked) b.parked.orderedRemove(0).stop();
    b.parked.append(b.gpa, r) catch r.stop();
}

/// Takes a parked renderer for `site_key`: blank (nothing of the old tab
/// left to arrive) and with a frame that fits.
fn adopt(b: *Browser, t: *Tab, site_key: []const u8) bool {
    const shape: shm.Shape = .{ .width = @intFromFloat(@max(1, b.page_size[0])), .height = @intFromFloat(@max(1, b.page_size[1])) };
    var i: usize = 0;
    while (i < b.parked.items.len) {
        const r = b.parked.items[i];
        if (!r.serves(site_key) or !r.blank) {
            i += 1;
            continue;
        }
        _ = b.parked.orderedRemove(i);
        if (!r.adopt(shape)) {
            r.stop();
            continue;
        }
        r.setSite(site_key);
        t.remote = r;
        return true;
    }
    return false;
}

/// The tab goes to `site_key`: its renderer served another site, so it is
/// parked, and one for this site is taken if waiting, else started.
pub fn wentTo(b: *Browser, t: *Tab, site_key: []const u8) void {
    park(b, t);
    if (adopt(b, t, site_key)) return;
    if (remotes(b) >= max_remotes) {
        std.log.warn("nanobrowser: {d} renderers already running; this tab's engine stays in process", .{max_remotes});
        return;
    }
    spawnFor(b, t, site_key);
}

/// Reads what parked renderers say and drops it, until each has said its
/// blank page loaded: only then may a tab take it, so nothing of the old
/// one can arrive after.
pub fn drainParked(b: *Browser) void {
    var buf: [transport.max_message]u8 = undefined;
    for (b.parked.items) |r| {
        while (r.next(&buf)) |msg| {
            if (msg == .loaded and std.mem.startsWith(u8, msg.loaded.url, "about:blank")) r.blank = true;
        }
    }
}

/// The app stops: no parked renderer outlives it.
pub fn stopParked(b: *Browser) void {
    for (b.parked.items) |r| r.stop();
    b.parked.deinit(b.gpa);
}

/// Which iframe renderer an input goes to: its owner's id and its number
/// (numbers are per owner, as each renderer starts them at one).
pub const FrameKey = struct { owner: u32, id: u32 };

fn frameKey(fr: *const remote_mod.FrameRemote) FrameKey {
    return .{ .owner = fr.owner.id, .id = fr.id };
}

fn frameByKey(t: *Tab, k: ?FrameKey) ?*remote_mod.FrameRemote {
    const key = k orelse return null;
    for (t.frame_remotes.items) |fr| {
        if (fr.owner.id == key.owner and fr.id == key.id) return fr;
    }
    return null;
}

/// A renderer for an iframe, asked by its parent: one process for the
/// iframe's site, drawing at its box. The parent is told when it can't be.
fn createFrame(b: *Browser, t: *Tab, owner: *remote_mod.Remote, ask: client.FrameBox) void {
    const io = b.io orelse return owner.send(.{ .frame_failed = ask.id });
    for (t.frame_remotes.items) |fr| if (fr.owner == owner and fr.id == ask.id) return;
    if (remotes(b) >= max_remotes) return owner.send(.{ .frame_failed = ask.id });
    const w: u32 = @intFromFloat(@max(1, ask.rect.w));
    const h: u32 = @intFromFloat(@max(1, ask.rect.h));
    const remote = remote_mod.Remote.start(b.gpa, io, w, h, b, woke) catch return owner.send(.{ .frame_failed = ask.id });
    var buf: [512]u8 = undefined;
    var fba = std.heap.FixedBufferAllocator.init(&buf);
    const site_key = @import("../site.zig").key(fba.allocator(), ask.url) catch "";
    remote.setSite(site_key);
    shareFonts(b, remote);
    remote.send(.{ .navigate = .{ .url = ask.url } });
    const fr = b.gpa.create(remote_mod.FrameRemote) catch {
        remote.stop();
        return owner.send(.{ .frame_failed = ask.id });
    };
    fr.* = .{ .id = ask.id, .owner = owner, .remote = remote, .rect = ask.rect };
    t.frame_remotes.append(b.gpa, fr) catch {
        fr.stop();
        return owner.send(.{ .frame_failed = ask.id });
    };
}

/// Takes a frame renderer out of its tab: it stops, and the frames it owned
/// stop with it.
fn dropFrame(t: *Tab, fr: *remote_mod.FrameRemote) void {
    for (t.frame_remotes.items, 0..) |x, i| if (x == fr) {
        _ = t.frame_remotes.orderedRemove(i);
        break;
    };
    var i: usize = 0;
    while (i < t.frame_remotes.items.len) {
        const other = t.frame_remotes.items[i];
        if (other.owner != fr.remote) {
            i += 1;
            continue;
        }
        dropFrame(t, other);
    }
    fr.stop();
}

/// What an iframe's renderer says. Its page is the whole of its process, so
/// what a tab's messages do, they do for it:
fn fromFrame(b: *Browser, t: *Tab, fr: *remote_mod.FrameRemote, msg: client.Message) void {
    const r = fr.remote;
    switch (msg) {
        .navigate => |to| {
            if (to.new_tab) {
                b.newTab(to.url) catch {};
                return;
            }
            var buf: [512]u8 = undefined;
            var fba = std.heap.FixedBufferAllocator.init(&buf);
            const key = @import("../site.zig").key(fba.allocator(), to.url) catch "";
            if (r.serves(key)) return r.send(.{ .navigate = .{ .url = to.url, .post = to.post, .body = to.body } });
            // Another site in the iframe: one renderer serves one site, so it
            // gets another (its own frames go with the old one).
            const io = b.io orelse return;
            const shape = r.frame.shape();
            const nr = remote_mod.Remote.start(b.gpa, io, shape.width, shape.height, b, woke) catch return;
            nr.setSite(key);
            nr.send(.{ .navigate = .{ .url = to.url, .post = to.post, .body = to.body } });
            var i: usize = 0;
            while (i < t.frame_remotes.items.len) {
                const other = t.frame_remotes.items[i];
                if (other.owner != r) {
                    i += 1;
                    continue;
                }
                dropFrame(t, other);
            }
            fr.remote = nr;
            r.stop();
        },
        .loaded => |l| {
            r.loading = false;
            r.setUrl(l.url);
            r.setTitle(l.title);
            fr.owner.send(.{ .frame_loaded = fr.id });
        },
        .url_changed => |u| r.setUrl(u.url),
        .fetch => |f| startFetch(b, r.id, f),
        .read_file => |f| answerFile(b, r.id, f),
        // A frame's frames, as a page's: they nest.
        .frame_create => |ask| createFrame(b, t, r, ask),
        .frame_rect => |f| for (t.frame_remotes.items) |x| if (x.owner == r and x.id == f.id) {
            x.rect = f.rect;
            break;
        },
        .frame_destroy => |id| for (t.frame_remotes.items) |x| if (x.owner == r and x.id == id) {
            dropFrame(t, x);
            break;
        },
        .redraw, .history => {},
    }
    b.dirty = true;
}

/// A message came outside a frame: draw one, which reads it.
pub fn woke(ctx: ?*anyopaque) callconv(.c) void {
    const r: *remote_mod.Remote = @ptrCast(@alignCast(ctx.?));
    r.ready = true;
    if (r.browser) |b| Browser.redrawn(@ptrCast(@alignCast(b)));
}

pub fn drain(b: *Browser, t: *Tab) void {
    var buf: [transport.max_message]u8 = undefined;
    // A message may take the renderer down with it (a navigation to another
    // site gets a new one): the next is read from whatever the tab has now.
    while (t.remote) |r| {
        const msg = r.next(&buf) orelse break;
        fromRemote(b, t, msg);
    }
    // Its iframes' renderers, each a page of its own.
    var i: usize = 0;
    while (i < t.frame_remotes.items.len) {
        const fr = t.frame_remotes.items[i];
        if (fr.remote.next(&buf)) |msg| fromFrame(b, t, fr, msg) else i += 1;
    }
}

/// What the renderer of `t` says: its page's messages, as the local
/// engine's would be.
pub fn fromRemote(b: *Browser, t: *Tab, msg: client.Message) void {
    const r = t.remote.?;
    switch (msg) {
        .navigate => |to| {
            if (to.new_tab) {
                b.newTab(to.url) catch {};
            } else t.go(to.url);
        },
        .loaded => |l| {
            r.loading = false;
            r.setUrl(l.url);
            r.setTitle(l.title);
            t.settled(l.url);
            b.remember(l.url, l.title);
        },
        .url_changed => |u| {
            r.setUrl(u.url);
            if (u.pushed) t.pushed(null, u.url) else t.settled(u.url);
        },
        .fetch => |f| startFetch(b, r.id, f),
        .read_file => |f| answerFile(b, r.id, f),
        // Its cross-site iframes run in renderers of their own.
        .frame_create => |ask| createFrame(b, t, r, ask),
        .frame_rect => |f| for (t.frame_remotes.items) |fr| if (fr.owner == r and fr.id == f.id) {
            fr.rect = f.rect;
            break;
        },
        .frame_destroy => |id| for (t.frame_remotes.items) |fr| if (fr.owner == r and fr.id == id) {
            dropFrame(t, fr);
            break;
        },
        .redraw, .history => {},
    }
    b.dirty = true;
}

/// What the renderer drew, and the input it is given: the page's
/// messages carry the rest.
pub fn view(b: *Browser, c: *ui.Context, t: *Tab, r0: *remote_mod.Remote, x: f32, y: f32, w: f32, h: f32) void {
    const want: shm.Shape = .{ .width = @intFromFloat(@max(1, w)), .height = @intFromFloat(@max(1, h)) };
    var r = r0;
    const now = r.frame.shape();
    if (now.width != want.width or now.height != want.height) {
        if (!r.reshape(want)) {
            restart(b, t, want);
            r = t.remote orelse return;
        }
    }
    // The page's box: what the renderer drew, and over it its iframes in
    // renderers of their own, each where the parent placed it.
    _ = c.open(.{ .absolute = true, .offset = .{ .x = x, .y = y }, .width = .{ .px = w }, .height = .{ .px = h }, .clip = true }, "remote frame");
    defer c.end();
    const hdr = r.frame.header();
    if (hdr.width > 0 and hdr.height > 0) {
        var key_buf: [48]u8 = undefined;
        _ = ui.image(c, .{
            .key = r.key(&key_buf),
            .source = .{ .pixels = .{ .bgra = r.frame.pixels(), .width = hdr.width, .height = hdr.height, .stride = hdr.stride } },
            .box = .{ .w = w, .h = h },
            .scale = 1,
            .radius = 0,
        });
    }
    // One box over it takes the input, as the page's own boxes would.
    const area = c.open(.{
        .absolute = true,
        .width = .{ .px = w },
        .height = .{ .px = h },
    }, "remote");
    _ = c.interact(area, .{ .focusable = true, .text = true });
    routeInput(b, t, r, c, area, x, y);
    c.end();
    framesView(b, t, r, c);
}

/// The iframe renderers of `owner` over its frame, each at its box and with
/// its own frames nested inside it: the box clips, as the iframe does.
fn framesView(b: *Browser, t: *Tab, owner: *remote_mod.Remote, c: *ui.Context) void {
    for (t.frame_remotes.items) |fr| {
        if (fr.owner != owner) continue;
        const r = fr.rect;
        if (r.w <= 0 or r.h <= 0) continue;
        // Its viewport is its box: the mapping is re-shaped to it.
        const want: shm.Shape = .{ .width = @intFromFloat(@max(1, r.w)), .height = @intFromFloat(@max(1, r.h)) };
        const now = fr.remote.frame.shape();
        if (now.width != want.width or now.height != want.height) _ = fr.remote.reshape(want);
        _ = c.open(.{ .absolute = true, .offset = .{ .x = r.x, .y = r.y }, .width = .{ .px = r.w }, .height = .{ .px = r.h }, .clip = true }, "frame remote");
        const hdr = fr.remote.frame.header();
        if (hdr.width > 0 and hdr.height > 0) {
            var key_buf: [48]u8 = undefined;
            _ = ui.image(c, .{
                .key = fr.remote.key(&key_buf),
                .source = .{ .pixels = .{ .bgra = fr.remote.frame.pixels(), .width = hdr.width, .height = hdr.height, .stride = hdr.stride } },
                .box = .{ .w = r.w, .h = r.h },
                .scale = 1,
                .radius = 0,
            });
        }
        framesView(b, t, fr.remote, c);
        c.end();
    }
}

/// The deepest iframe renderer under the pointer, each one on the way given
/// its place in the window.
fn frameUnder(t: *Tab, owner: *remote_mod.Remote, ox: f32, oy: f32, px: f32, py: f32) ?*remote_mod.FrameRemote {
    var found: ?*remote_mod.FrameRemote = null;
    for (t.frame_remotes.items) |fr| {
        if (fr.owner != owner) continue;
        const x = ox + fr.rect.x;
        const y = oy + fr.rect.y;
        if (px < x or py < y or px >= x + fr.rect.w or py >= y + fr.rect.h) continue;
        fr.origin = .{ .x = x, .y = y };
        found = fr;
        if (frameUnder(t, fr.remote, x, y, px, py)) |deep| found = deep;
    }
    return found;
}

/// Which renderer the input goes to: the deepest iframe under the pointer for
/// the pointer (the one it was pressed in while it is held), and the one it
/// was last pressed in for text and keys; the tab's page when none was.
fn routeInput(b: *Browser, t: *Tab, r: *remote_mod.Remote, c: *ui.Context, area: u32, ox: f32, oy: f32) void {
    const target = frameUnder(t, r, ox, oy, c.input.mouse.x, c.input.mouse.y);
    if (c.input.pressed) {
        b.frame_focus = if (target) |f| frameKey(f) else null;
        b.frame_mouse = b.frame_focus;
        b.mouse_held = true;
    }
    const under = if (b.mouse_held) frameByKey(t, b.frame_mouse) else target;
    if (under) |fr| {
        sendPointer(fr.remote, c, fr.origin.x, fr.origin.y);
    } else if (c.hot == area or (b.mouse_held and b.frame_mouse == null)) {
        sendPointer(r, c, ox, oy);
    }
    if (c.input.released) b.mouse_held = false;
    // Text and keys go where the last press did, or to the current tab's page:
    // in a split, one page hears them, not both.
    const owner = frameByKey(t, b.frame_focus);
    const keys_here = if (b.frame_focus != null) owner != null else b.live() == t;
    if (keys_here) {
        if (owner) |fr| sendKeys(fr.remote, c) else sendKeys(r, c);
    }
}

/// The pointer part of the input, in the page's own points.
fn sendPointer(r: *remote_mod.Remote, c: *ui.Context, ox: f32, oy: f32) void {
    const in = &c.input;
    const at: remote_mod.Point = .{ .x = in.mouse.x - ox, .y = in.mouse.y - oy };
    if (in.pressed) r.send(.{ .pointer = .{ .kind = .down, .x = at.x, .y = at.y } });
    if (in.released) r.send(.{ .pointer = .{ .kind = .up, .x = at.x, .y = at.y } });
    if (r.last_mouse.x != at.x or r.last_mouse.y != at.y) {
        r.send(.{ .pointer = .{ .kind = .move, .x = at.x, .y = at.y } });
        r.last_mouse = at;
    }
}

/// Typed text and keys, to the renderer that has the keyboard.
fn sendKeys(r: *remote_mod.Remote, c: *ui.Context) void {
    const in = &c.input;
    if (in.chars.len > 0) r.send(.{ .text = in.chars });
    if (in.key) |k| if (keyOf(k)) |name| r.send(.{ .key = name });
}

/// A request from the renderer: nanoui.http does it here, in the process
/// with the network, and its answer goes back the same way. The strings are
/// kept until the answer: http may read them on another thread.
fn startFetch(b: *Browser, remote_id: u32, f: client.Fetch) void {
    const gpa = b.gpa;
    const k = gpa.create(Fetched) catch return;
    k.* = .{ .browser = b, .remote_id = remote_id, .fetch_id = f.id } ;
    k.url = gpa.dupe(u8, f.url) catch return freeFetched(k);
    k.method = gpa.dupe(u8, f.method) catch return freeFetched(k);
    k.body = gpa.dupe(u8, f.body) catch return freeFetched(k);
    k.headers = gpa.alloc(nanoui.http.Header, f.header_count) catch return freeFetched(k);
    var made: usize = 0;
    for (f.head()) |h| {
        const name = gpa.dupe(u8, h.name) catch break;
        const value = gpa.dupe(u8, h.value) catch {
            gpa.free(name);
            break;
        };
        k.headers[made] = .{ .name = name, .value = value };
        made += 1;
    }
    k.headers = k.headers[0..made];
    nanoui.http.fetch(gpa, .{
        .url = k.url,
        .method = k.method,
        .headers = k.headers,
        .body = k.body,
        .timeout = @as(f64, @floatFromInt(f.timeout_ms)) / 1000,
    }, k, fetched);
}

const Fetched = struct {
    browser: *Browser,
    remote_id: u32,
    fetch_id: u32,
    url: []u8 = &.{},
    method: []u8 = &.{},
    body: []u8 = &.{},
    headers: []nanoui.http.Header = &.{},
};

fn freeFetched(k: *Fetched) void {
    const gpa = k.browser.gpa;
    gpa.free(k.url);
    gpa.free(k.method);
    gpa.free(k.body);
    for (k.headers) |h| {
        gpa.free(h.name);
        gpa.free(h.value);
    }
    gpa.free(k.headers);
    gpa.destroy(k);
}

fn fetched(k: *Fetched, res: nanoui.http.Response) void {
    defer freeFetched(k);
    var out: client.FetchDone = .{ .id = k.fetch_id, .status = res.status, .url = res.url, .err = res.err, .body = res.body };
    for (res.headers) |h| {
        if (out.header_count == client.max_headers) break;
        out.headers[out.header_count] = .{ .name = h.name, .value = h.value };
        out.header_count += 1;
    }
    sendTo(k.browser, k.remote_id, .{ .fetch_done = out });
}

/// To the renderer `remote_id`, if the tab holding it still exists: the
/// tab's own, or one of its iframes'.
fn sendTo(b: *Browser, remote_id: u32, msg: client.WindowMessage) void {
    for (b.tabs.items) |t| {
        if (t.remote) |r| if (r.id == remote_id) return r.send(msg);
        for (t.frame_remotes.items) |fr| if (fr.remote.id == remote_id) return fr.remote.send(msg);
    }
}

/// The renderer asked for a file: read here, in the process with the user's
/// files, and sent back in pieces the channel can carry.
fn answerFile(b: *Browser, remote_id: u32, f: client.ReadFile) void {
    const io = b.io orelse return sendTo(b, remote_id, .{ .file_data = .{ .id = f.id, .url = f.url, .err = "NoIo", .last = true } });
    const path = if (std.mem.startsWith(u8, f.url, "file://")) f.url["file://".len..] else "";
    const body = std.Io.Dir.cwd().readFileAlloc(io, path, b.gpa, .limited(64 << 20)) catch |e| {
        return sendTo(b, remote_id, .{ .file_data = .{ .id = f.id, .url = f.url, .err = @errorName(e), .last = true } });
    };
    defer b.gpa.free(body);
    var it: client.FileChunks = .{ .body = body };
    while (it.next()) |piece| sendTo(b, remote_id, .{ .file_data = .{ .id = f.id, .url = f.url, .body = piece.bytes, .last = piece.last } });
}

/// A page area the frame cannot hold: a renderer with a bigger frame,
/// reloaded where it was (the mapping is given at spawn, so growth is a
/// new process; it is rare, as the first frame has room to spare).
fn restart(b: *Browser, t: *Tab, want: shm.Shape) void {
    const io = b.io orelse return;
    const old = t.remote orelse return;
    const url = b.gpa.dupe(u8, t.url()) catch return;
    defer b.gpa.free(url);
    // Its iframe renderers were the old page's: they stop with it.
    for (t.frame_remotes.items) |f| f.stop();
    t.frame_remotes.clearRetainingCapacity();
    t.remote = null;
    old.stop();
    const w = want.width + want.width / 2;
    const h = want.height + want.height / 2;
    t.remote = remote_mod.Remote.start(b.gpa, io, w, h, b, woke) catch null;
    if (t.remote) |nr| {
        _ = nr.reshape(want);
        if (url.len > 0) nr.send(.{ .navigate = .{ .url = url } });
    }
}

pub fn keyOf(k: ui.Key) ?client.WindowMessage.Key {
    return switch (k) {
        .enter => .enter,
        .backspace => .backspace,
        .escape => .escape,
        .tab => .tab,
        .left => .left,
        .right => .right,
        .up => .up,
        .down => .down,
        else => null,
    };
}
