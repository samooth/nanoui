//! The renderer process's side of a tab: its frames drawn where the page
//! goes, the window's input forwarded to it, and its messages taken as a
//! local engine's would be. Browser keeps the tab; this keeps the wire.
const std = @import("std");
const ui = @import("nanoui").ui;
const client = @import("../client.zig");
const remote_mod = @import("remote.zig");
const shm = @import("../shm.zig");
const transport = @import("../transport.zig");
const Tab = @import("tab.zig").Tab;
const Browser = @import("browser.zig").Browser;

/// The engine of `t` in its process, if the event loop can carry its
/// messages.
pub fn start(b: *Browser, t: *Tab) void {
    const io = b.io orelse return;
    if (t.remote != null) return;
    const w: u32 = @intFromFloat(@max(1, b.page_size[0]));
    const h: u32 = @intFromFloat(@max(1, b.page_size[1]));
    t.remote = remote_mod.Remote.start(b.gpa, io, w, h, b, woke) catch |e| blk: {
        std.debug.print("remote start failed: {t}\n", .{e});
        break :blk null;
    };
}

/// A message came outside a frame: draw one, which reads it.
pub fn woke(ctx: ?*anyopaque) callconv(.c) void {
    const b: *Browser = @ptrCast(@alignCast(ctx.?));
    Browser.redrawn(b);
}

pub fn drain(b: *Browser, t: *Tab) void {
    const r = t.remote orelse return;
    var buf: [transport.max_message]u8 = undefined;
    while (r.next(&buf)) |msg| fromRemote(b, t, msg);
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
    const hdr = r.frame.header();
    if (hdr.width > 0 and hdr.height > 0) {
        // Where the page goes, exactly: an image in the flow would sit a
        // couple of points in.
        _ = c.open(.{ .absolute = true, .offset = .{ .x = x, .y = y }, .width = .{ .px = w }, .height = .{ .px = h } }, "remote frame");
        var key_buf: [40]u8 = undefined;
        _ = ui.image(c, .{
            .key = r.key(&key_buf),
            .source = .{ .pixels = .{ .bgra = r.frame.pixels(), .width = hdr.width, .height = hdr.height, .stride = hdr.stride } },
            .box = .{ .w = w, .h = h },
            .scale = 1,
            .radius = 0,
        });
        c.end();
    }
    // One box over it takes the input, as the page's own boxes would.
    const area = c.open(.{
        .absolute = true,
        .offset = .{ .x = x, .y = y },
        .width = .{ .px = w },
        .height = .{ .px = h },
    }, "remote");
    _ = c.interact(area, .{ .focusable = true, .text = true });
    forwardInput(b, r, c, x, y);
    c.end();
}

/// A page area the frame cannot hold: a renderer with a bigger frame,
/// reloaded where it was (the mapping is given at spawn, so growth is a
/// new process; it is rare, as the first frame has room to spare).
fn restart(b: *Browser, t: *Tab, want: shm.Shape) void {
    const io = b.io orelse return;
    const old = t.remote orelse return;
    const url = b.gpa.dupe(u8, t.url()) catch return;
    defer b.gpa.free(url);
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

/// The window's input, in the page's own points, sent to its renderer.
pub fn forwardInput(b: *Browser, r: *remote_mod.Remote, c: *ui.Context, ox: f32, oy: f32) void {
    _ = b;
    const in = &c.input;
    const at: remote_mod.Point = .{ .x = in.mouse.x - ox, .y = in.mouse.y - oy };
    if (in.pressed) r.send(.{ .pointer = .{ .kind = .down, .x = at.x, .y = at.y } });
    if (in.released) r.send(.{ .pointer = .{ .kind = .up, .x = at.x, .y = at.y } });
    if (r.last_mouse.x != at.x or r.last_mouse.y != at.y) {
        r.send(.{ .pointer = .{ .kind = .move, .x = at.x, .y = at.y } });
        r.last_mouse = at;
    }
    if (in.chars.len > 0) r.send(.{ .text = in.chars });
    if (in.key) |k| if (keyOf(k)) |name| r.send(.{ .key = name });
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
