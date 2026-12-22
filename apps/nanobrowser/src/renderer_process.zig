//! The renderer as a process of its own: the engine side of the boundary,
//! in a child, reached by messages over a socket pair. It draws into an
//! offscreen nanoui frame (no window, no display), answers the window with
//! what the page asks (client.Message), and takes what it sends back
//! (client.WindowMessage: navigations, input).
const std = @import("std");
const Io = std.Io;
const nanoui = @import("nanoui");
const ui = nanoui.ui;
const Page = @import("page.zig").Page;
const client = @import("client.zig");
const transport = @import("transport.zig");
const shm = @import("shm.zig");
const frames_mod = @import("frames.zig");
const layout = @import("layout/layout.zig");
const box = @import("layout/box.zig");

/// Runs a renderer mode if `args` asks for one; true then (nothing else
/// should run: no window, no display).
pub fn main(gpa: std.mem.Allocator, io: Io, args: []const []const u8) bool {
    if (args.len < 2) return false;
    if (std.mem.eql(u8, args[1], "--renderer-ping")) {
        ping(gpa, io, if (args.len > 2) args[2] else default_page) catch |e| std.debug.print("renderer ping failed: {t}\n", .{e});
        return true;
    }
    if (std.mem.eql(u8, args[1], "--sandbox-probe")) {
        // What the sandbox gives here: entered once, in this process, so it
        // is a run of its own that ends with it.
        const sandbox = @import("sandbox.zig");
        const r = sandbox.enter();
        const p = sandbox.probe();
        const l = sandbox.readLimits();
        std.debug.print("sandbox: user={} mount={} net={} root={} seccomp={} limits={} | socket={} passwd={} | as={d} fsize={d} cpu={d}\n", .{ r.user, r.mount, r.net, r.root, r.seccomp, r.limits, p.socket, p.passwd, l.address_space, l.file_size, l.cpu_seconds });
        return true;
    }
    if (std.mem.eql(u8, args[1], "--renderer")) {
        // Its frame is the second argument (the browser made it and knows
        // how long it is); without one it draws nowhere.
        const len = std.fmt.parseInt(usize, if (args.len > 2) args[2] else "", 10) catch 0;
        if (len > 0) serve(gpa, io, len) catch |e| std.debug.print("renderer stopped: {t}\n", .{e});
        return true;
    }
    return false;
}

/// What the frame has drawn: pixels that aren't white.
fn drawn(px: []const u8) usize {
    var n: usize = 0;
    var at: usize = 0;
    while (at + 4 <= px.len) : (at += 4) {
        if (px[at] != 255 or px[at + 1] != 255 or px[at + 2] != 255) n += 1;
    }
    return n;
}

/// The browser side, for a check: makes a channel and a frame, starts this
/// same binary as a renderer (stdin the channel, stdout the frame), asks it
/// for a page, then clicks in it, and reads what changed.
const default_page = "data:text/html,<title>hi</title><input>";

fn ping(gpa: std.mem.Allocator, io: Io, page: []const u8) !void {
    var ends = try transport.Channel.pair(io);
    const exe = try std.process.executablePathAlloc(io, gpa);
    defer gpa.free(exe);
    const frame = try shm.Frame.create(400, 300);
    defer frame.close();
    var len_buf: [24]u8 = undefined;
    const len = try std.fmt.bufPrint(&len_buf, "{d}", .{frame.mem.len});
    var child = try std.process.spawn(io, .{
        .argv = &.{ exe, "--renderer", len },
        .stdin = .{ .file = .{ .handle = ends[0].fd, .flags = .{ .nonblocking = false } } },
        .stdout = .{ .file = .{ .handle = frame.fd, .flags = .{ .nonblocking = false } } },
    });
    ends[0].close();
    // The renderer draws with this process's fonts: sent before the page.
    if (ui.portable) try sendFonts(gpa, &ends[1]) else try sendIn(gpa, &ends[1], .fonts_done);
    var buf: [transport.max_message]u8 = undefined;
    const ask = try client.encodeIn(gpa, .{ .navigate = .{ .url = page } });
    defer gpa.free(ask);
    try ends[1].send(ask);
    var tries: u32 = 0;
    while (tries < 4000) : (tries += 1) {
        const got = try client.decode(try ends[1].recv(&buf));
        switch (got.message) {
            // This process is the browser here: it has the files.
            .read_file => |f| try answerFile(gpa, io, &ends[1], f),
            .loaded => |l| {
                std.debug.print("renderer page: title '{s}' at {s}\n", .{ l.title, l.url[0..@min(l.url.len, 30)] });
                if (!std.mem.eql(u8, l.title, "hi")) return error.BadAnswer;
                break;
            },
            else => {},
        }
    } else return error.NoAnswer;
    const first = frame.wait(0);
    const before = drawn(frame.pixels());
    std.debug.print("renderer frame: {d}x{d}, epoch {d}, {d} pixels drawn\n", .{ frame.header().width, frame.header().height, first, before });
    if (before == 0) return error.EmptyFrame;

    // A click on the button turns the page black: input goes one way, the
    // frame comes back the other.
    for ([_]client.WindowMessage.PointerKind{ .down, .up }) |kind| {
        const ev = try client.encodeIn(gpa, .{ .pointer = .{ .kind = kind, .x = 20, .y = 15 } });
        defer gpa.free(ev);
        try ends[1].send(ev);
    }
    var seen = first;
    while (seen < first + 2) seen = frame.wait(seen);
    const after = drawn(frame.pixels());
    std.debug.print("renderer frame after a click: epoch {d}, {d} pixels drawn\n", .{ seen, after });
    if (after <= before) return error.InputDidNothing;

    // Typed text, the same way: the focused field draws it.
    const typed = try client.encodeIn(gpa, .{ .text = "ab" });
    defer gpa.free(typed);
    try ends[1].send(typed);
    seen = frame.wait(seen);
    const with_text = drawn(frame.pixels());
    std.debug.print("renderer frame after text: epoch {d}, {d} pixels drawn\n", .{ seen, with_text });
    if (with_text <= after) return error.TextDidNothing;

    // The window's page area shrinks: the same mapping draws a smaller view.
    frame.setShape(.{ .width = 200, .height = 150 });
    seen = frame.wait(seen);
    const small = frame.shape();
    std.debug.print("renderer frame after a resize: {d}x{d}, epoch {d}\n", .{ small.width, small.height, seen });
    if (small.width != 200 or small.height != 150) return error.ResizeIgnored;

    ends[1].close();
    const term = try child.wait(io);
    if (term != .exited or term.exited != 0) return error.RendererFailed;
}

/// Every installed font file, to a renderer that cannot read them: each in
/// pieces the channel can carry, then the marker that says no more come.
fn sendFonts(gpa: std.mem.Allocator, ch: *transport.Channel) !void {
    var ts = ui.TextSystem.init(gpa);
    defer ts.deinit();
    var paths: std.ArrayList([]const u8) = .empty;
    defer paths.deinit(gpa);
    try ui.fontShare.filePaths(&ts, &paths);
    const io = std.Io.Threaded.global_single_threaded.io();
    for (paths.items) |path| {
        const body = std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(256 << 20)) catch continue;
        defer gpa.free(body);
        var it: client.FileChunks = .{ .body = body };
        while (it.next()) |piece| try sendIn(gpa, ch, .{ .font_file = .{ .path = path, .bytes = piece.bytes, .last = piece.last } });
    }
    try sendIn(gpa, ch, .fonts_done);
}

fn sendIn(gpa: std.mem.Allocator, ch: *transport.Channel, msg: client.WindowMessage) !void {
    const bytes = try client.encodeIn(gpa, msg);
    defer gpa.free(bytes);
    try ch.send(bytes);
}

/// The ping's side of a file's read: this process has the files, so it reads
/// it and sends it back in pieces the channel can carry.
fn answerFile(gpa: std.mem.Allocator, io: Io, ch: *transport.Channel, f: client.ReadFile) !void {
    const path = if (std.mem.startsWith(u8, f.url, "file://")) f.url["file://".len..] else "";
    const body = std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(64 << 20)) catch |e| {
        return sendFileData(gpa, ch, .{ .id = f.id, .url = f.url, .err = @errorName(e), .last = true });
    };
    defer gpa.free(body);
    var it: client.FileChunks = .{ .body = body };
    while (it.next()) |piece| try sendFileData(gpa, ch, .{ .id = f.id, .url = f.url, .body = piece.bytes, .last = piece.last });
}

fn sendFileData(gpa: std.mem.Allocator, ch: *transport.Channel, f: client.FileData) !void {
    const bytes = try client.encodeIn(gpa, .{ .file_data = f });
    defer gpa.free(bytes);
    try ch.send(bytes);
}

/// The renderer side: its stdin is the channel, its stdout the frame, and
/// its drawing offscreen. It frames while it waits, and reads what comes.
fn serve(gpa: std.mem.Allocator, io: Io, frame_len: usize) !void {
    var ch: transport.Channel = .{ .io = io, .fd = std.posix.STDIN_FILENO };
    // The network and the files are the browser's: requests cross the channel.
    @import("fetch.zig").enable(gpa, &ch);
    @import("files.zig").enable(gpa, &ch);
    const frame = try shm.Frame.open(std.posix.STDOUT_FILENO, frame_len);
    defer frame.closeMapping();
    // What it needs is open before the door closes: the channel, the frame,
    // the fonts it is sent, and GLib's loop (timers and replies run on it).
    nanoui.runFor(0.001);
    _ = @import("sandbox.zig").enterAndCheck();
    var engine: Engine = .{ .gpa = gpa, .tester = undefined, .ch = &ch, .frame = frame };
    engine.oopif_iface = .{ .ctx = &engine, .create = oopifCreate, .destroy = oopifDestroy, .rect = oopifRect };
    // Points, as the window measures: a frame's pixels are its points.
    const size = frame.shape();
    try engine.tester.init(gpa, .init(&engine, Engine.view), .{ .width = @floatFromInt(size.width), .height = @floatFromInt(size.height), .scale = 1 });
    // Last in, first out: the page goes (and is retired), what it retired is
    // freed, then the frame that drew it.
    defer @import("files.zig").deinit();
    defer @import("fetch.zig").deinit();
    // After the tester lets its text go.
    defer engine.freeFonts(gpa);
    defer engine.tester.deinit();
    defer engine.retired.deinit(gpa);
    defer engine.oopif.frames.deinit(gpa);
    defer engine.freeRetired();
    defer {
        for (engine.retired.items) |p| p.pending = 0;
    }
    defer if (engine.page) |p| {
        // The channel is gone: no answer to what it waits for can come, and
        // a page stopped mid-load is freed none the less.
        p.pending = 0;
        p.destroy();
    };

    var buf: [transport.max_message]u8 = undefined;
    while (true) {
        engine.tick();
        // Its clock goes on (timers, replies) and a message waits for it.
        nanoui.runFor(0.002);
        var fds = [_]std.posix.pollfd{.{ .fd = ch.fd, .events = std.posix.POLL.IN, .revents = 0 }};
        if (try std.posix.poll(&fds, 2) == 0) continue;
        const bytes = ch.recv(&buf) catch return;
        const msg = client.decodeIn(bytes) catch continue;
        engine.input(msg);
    }
}

/// What the renderer keeps: the page it shows, the offscreen frame it draws
/// into and the pixels it shares, the window's side being a channel.
const Engine = struct {
    gpa: std.mem.Allocator,
    tester: ui.Tester,
    ch: *transport.Channel,
    /// The pixels of a frame, for the window to read.
    frame: shm.Frame,
    page: ?*Page = null,
    retired: std.ArrayList(*Page) = .empty,
    /// Cross-site frames in renderers of their own (OOPIF): their numbers
    /// and the frames here they stand for, and how it is asked for.
    oopif: Oopif = .{},
    oopif_iface: frames_mod.Oopif = undefined,
    /// Something changed since the last frame was published.
    dirty: bool = false,
    /// The font file coming: its path, the pieces so far, and every one
    /// registered (the registry keeps the slice, so it is never freed early).
    font_path: std.ArrayList(u8) = .empty,
    font_bytes: std.ArrayList(u8) = .empty,
    fonts_kept: std.ArrayList([]u8) = .empty,

    fn view(e: *Engine, c: *ui.Context) void {
        e.freeRetired();
        if (e.page) |p| {
            p.view(c, .{ .x = 0, .y = 0, .w = c.size.w, .h = c.size.h });
            // Where its frames in other processes are now: the browser draws them there.
            if (!p.dead) e.noteRects(p, c.frame);
        }
    }

    /// The rectangles of the frames in other processes, sent when they change
    /// (a frame not placed this one is told as hidden).
    fn noteRects(e: *Engine, p: *Page, now: u64) void {
        for (p.frames.list.items) |f| {
            if (f.remote_id != 0) {
                const r: box.Rect = if (f.rect_seen == now) f.rect else .{};
                if (!std.meta.eql(r, f.sent_rect)) {
                    f.sent_rect = r;
                    sendRect(e, f.remote_id, r);
                }
            }
            if (f.page) |c| e.noteRects(c, now);
        }
    }

    /// A frame, and if anything changed, its pixels published.
    fn tick(e: *Engine) void {
        // The window's page area changed: the same frame draws a new view.
        const s = e.frame.shape();
        if (s.width != @as(u32, @intFromFloat(@max(1, e.tester.size.w))) or s.height != @as(u32, @intFromFloat(@max(1, e.tester.size.h)))) {
            e.tester.size = .{ .w = @floatFromInt(s.width), .h = @floatFromInt(s.height) };
            e.dirty = true;
        }
        e.tester.frame();
        if (!e.dirty) return;
        e.dirty = false;
        e.draw();
    }

    /// A font file from the browser, a piece at a time: given to the text
    /// system whole, so text draws with it though this process can't read
    /// the disk. The bytes stay as long as it may use them.
    fn fontFile(e: *Engine, f: client.FontFile) void {
        if (f.path.len > 0 and !std.mem.eql(u8, e.font_path.items, f.path)) {
            e.font_path.clearRetainingCapacity();
            e.font_path.appendSlice(e.gpa, f.path) catch return;
            e.font_bytes.clearRetainingCapacity();
        }
        e.font_bytes.appendSlice(e.gpa, f.bytes) catch return;
        if (!f.last) return;
        const bytes = e.font_bytes.toOwnedSlice(e.gpa) catch return;
        // Kept before it is given: the text system may hold it from then on.
        e.fonts_kept.append(e.gpa, bytes) catch return e.gpa.free(bytes);
        ui.fontShare.addFile(e.tester.text, e.font_path.items, bytes);
    }

    fn freeFonts(e: *Engine, gpa: std.mem.Allocator) void {
        e.font_path.deinit(gpa);
        e.font_bytes.deinit(gpa);
        for (e.fonts_kept.items) |bytes| gpa.free(bytes);
        e.fonts_kept.deinit(gpa);
    }

    fn freeRetired(e: *Engine) void {
        for (e.retired.items) |p| {
            p.busy -= 1;
            p.maybeFree();
        }
        e.retired.clearRetainingCapacity();
    }

    fn host(e: *Engine) Page.Host {
        return .{ .ctx = e, .send = sent, .uiContext = uiContext, .viewport = viewport, .retire = retire };
    }

    /// What the page asks of its window, kept as messages for the other side.
    fn sent(ctx: *anyopaque, _: *Page, msg: client.Message) void {
        const e: *Engine = @ptrCast(@alignCast(ctx));
        // It asked to be drawn: the frame after this one publishes.
        if (msg == .redraw) e.dirty = true;
        e.sendMsg(msg);
    }

    /// A message to the browser, on its channel (no page behind it).
    fn sendMsg(e: *Engine, msg: client.Message) void {
        const bytes = client.encode(e.gpa, 0, msg) catch return;
        defer e.gpa.free(bytes);
        e.ch.send(bytes) catch {};
    }

    /// The browser couldn't give that iframe a renderer: it loads here,
    /// as a frame did before, and is not asked for again while it shows this.
    fn frameFailed(e: *Engine, id: u32) void {
        const f = e.oopif.frames.get(id) orelse return;
        _ = e.oopif.frames.remove(id);
        f.remote_id = 0;
        f.remote_refused = true;
        f.loading = false;
        frames_mod.start(f);
        e.dirty = true;
    }

    fn uiContext(ctx: *anyopaque) ?*ui.Context {
        const e: *Engine = @ptrCast(@alignCast(ctx));
        return &e.tester.ctx;
    }

    fn viewport(ctx: *anyopaque) [2]f32 {
        const e: *Engine = @ptrCast(@alignCast(ctx));
        const s = e.frame.shape();
        return .{ @floatFromInt(s.width), @floatFromInt(s.height) };
    }

    fn retire(ctx: *anyopaque, page: *Page) void {
        const e: *Engine = @ptrCast(@alignCast(ctx));
        e.retired.append(e.gpa, page) catch {
            page.busy -= 1;
            page.maybeFree();
        };
    }

    /// Opens `req.url`, with a form's body when it carries one, drawing
    /// frames until the page settles.
    fn load(e: *Engine, req: client.WindowMessage.Navigate) void {
        if (e.page) |p| p.destroy();
        e.page = null;
        const p = Page.create(e.gpa, e.host()) catch return;
        e.page = p;
        p.oopif = &e.oopif_iface;
        p.load(req.url, .{ .method = if (req.post) "POST" else "GET", .body = req.body });
        var waited: u32 = 0;
        while (waited < 2000) : (waited += 1) {
            e.tick();
            nanoui.runFor(0.002);
            if (e.page == null or !e.page.?.isLoading()) break;
        }
        // Still waiting: its answer comes through the channel, read outside
        // this call, and drawing it then is one frame, not an empty one now.
        if (e.page != null and e.page.?.isLoading()) return;
        e.dirty = true;
        e.tick();
    }

    /// What the window sent: applied as the input a window would give.
    fn input(e: *Engine, msg: client.WindowMessage) void {
        const c = &e.tester.ctx;
        switch (msg) {
            .navigate => |n| return e.load(n),
            // The frame's size is fixed for now.
            .resize => return,
            .pointer => |p| {
                c.input.mouse = .{ .x = p.x, .y = p.y };
                switch (p.kind) {
                    .down => {
                        c.input.click_count = 1;
                        c.pointerDown();
                    },
                    .move => if (!c.input.down) c.updateHot(),
                    .up => c.pointerUp(),
                }
            },
            .text => |t| c.input.chars = t,
            .fetch_done => |f| @import("fetch.zig").answered(f),
            .file_data => |f| @import("files.zig").answered(f),
            // Fonts change nothing on screen by themselves: the page that
            // next draws uses them (one frame, not one per piece).
            .font_file => |f| return e.fontFile(f),
            .fonts_done => return ui.fontShare.withoutSystemFonts(e.tester.text),
            // No renderer for that iframe: it loads in this process instead.
            .frame_failed => |id| return e.frameFailed(id),
            // Its page loaded: its element hears `load`, and may change this one.
            .frame_loaded => |id| if (e.oopif.frames.get(id)) |f| frames_mod.remoteLoaded(f),
            .key => |k| c.input.key = switch (k) {
                .enter => .enter,
                .backspace => .backspace,
                .escape => .escape,
                .tab => .tab,
                .left => .left,
                .right => .right,
                .up => .up,
                .down => .down,
            },
        }
        e.dirty = true;
        e.tick();
        if (msg == .pointer and msg.pointer.kind == .up) c.updateHot();
    }

    /// What the frame holds, into shared memory, then published: the
    /// window reads a whole frame or waits for the next.
    fn draw(e: *Engine) void {
        const shown = e.tester.render(e.gpa) catch return;
        defer shown.deinit(e.gpa);
        const h = e.frame.header();
        const w: usize = @min(shown.width, h.width);
        const rows: usize = @min(shown.height, h.height);
        const px = e.frame.pixels();
        for (0..rows) |y| {
            @memcpy(px[y * h.stride ..][0 .. w * 4], shown.bytes[y * shown.width * 4 ..][0 .. w * 4]);
        }
        e.frame.publish();
    }
};

/// The frames this renderer hosts in other processes: their numbers (the
/// browser's handles) and the frames here they stand for.
const Oopif = struct {
    next: u32 = 1,
    frames: std.AutoHashMapUnmanaged(u32, *frames_mod.Frame) = .empty,
};

fn oopifCreate(ctx: *anyopaque, f: *frames_mod.Frame, url: []const u8) bool {
    const e: *Engine = @ptrCast(@alignCast(ctx));
    const id = e.oopif.next;
    e.oopif.next +%= 1;
    if (e.oopif.next == 0) e.oopif.next = 1;
    e.oopif.frames.put(e.gpa, id, f) catch return false;
    f.remote_id = id;
    e.sendMsg(.{ .frame_create = .{ .id = id, .url = url, .rect = placedRect(f) } });
    return true;
}

fn oopifDestroy(ctx: *anyopaque, id: u32) void {
    const e: *Engine = @ptrCast(@alignCast(ctx));
    _ = e.oopif.frames.remove(id);
    e.sendMsg(.{ .frame_destroy = id });
}

fn oopifRect(ctx: *anyopaque, id: u32, r: box.Rect) void {
    const e: *Engine = @ptrCast(@alignCast(ctx));
    sendRect(e, id, r);
}

fn sendRect(e: *Engine, id: u32, r: box.Rect) void {
    e.sendMsg(.{ .frame_rect = .{ .id = id, .rect = .{ .x = r.x, .y = r.y, .w = r.w, .h = r.h } } });
}

/// Where the iframe is in its page's viewport now: layout's box, less the scroll.
fn placedRect(f: *frames_mod.Frame) client.Rect {
    const r = layout.rectOf(f.node) orelse return .{};
    return .{ .x = r.x, .y = r.y - f.owner.scrollY(), .w = r.w, .h = r.h };
}
