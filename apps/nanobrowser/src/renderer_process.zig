//! The renderer as a process of its own: the engine side of the boundary,
//! in a child, reached by messages over a socket pair. It draws into an
//! offscreen nanoui frame (no window, no display), and answers the window
//! with what the page asks (client.Message).
const std = @import("std");
const Io = std.Io;
const nanoui = @import("nanoui");
const ui = nanoui.ui;
const Page = @import("page.zig").Page;
const client = @import("client.zig");
const transport = @import("transport.zig");
const shm = @import("shm.zig");

const width: f32 = 400;
const height: f32 = 300;

/// Runs a renderer mode if `args` asks for one; true then (nothing else
/// should run: no window, no display).
pub fn main(gpa: std.mem.Allocator, io: Io, args: []const []const u8) bool {
    if (args.len < 2) return false;
    if (std.mem.eql(u8, args[1], "--renderer-ping")) {
        ping(gpa, io) catch |e| std.debug.print("renderer ping failed: {t}\n", .{e});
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

/// The browser side, for a check: makes a channel, starts this same binary
/// as a renderer with one end as its stdin, asks it to open a page, and
/// reads what the page says of it.
fn ping(gpa: std.mem.Allocator, io: Io) !void {
    var ends = try transport.Channel.pair(io);
    const exe = try std.process.executablePathAlloc(io, gpa);
    defer gpa.free(exe);
    // The pixels go through shared memory: the child draws into it, this
    // side reads it.
    const frame = try shm.Frame.create(width, height);
    defer frame.close();
    var len_buf: [24]u8 = undefined;
    const len = try std.fmt.bufPrint(&len_buf, "{d}", .{frame.mem.len});
    var child = try std.process.spawn(io, .{
        .argv = &.{ exe, "--renderer", len },
        .stdin = .{ .file = .{ .handle = ends[0].fd, .flags = .{ .nonblocking = false } } },
        .stdout = .{ .file = .{ .handle = frame.fd, .flags = .{ .nonblocking = false } } },
    });
    ends[0].close();
    var buf: [transport.max_message]u8 = undefined;
    // No spaces: a data: URL as it is typed keeps them out of the way.
    const ask = try client.encode(gpa, 1, .{ .navigate = .{ .url = "data:text/html,<title>hi</title><p>drawn" } });
    defer gpa.free(ask);
    try ends[1].send(ask);
    var tries: u32 = 0;
    while (tries < 4000) : (tries += 1) {
        const got = try client.decode(try ends[1].recv(&buf));
        if (got.message != .loaded) continue;
        std.debug.print("renderer page: title '{s}' at {s}\n", .{ got.message.loaded.title, got.message.loaded.url[0..@min(got.message.loaded.url.len, 30)] });
        if (!std.mem.eql(u8, got.message.loaded.title, "hi")) return error.BadAnswer;
        break;
    } else return error.NoAnswer;
    // What the renderer drew, in the shared frame.
    const epoch = frame.wait(0);
    const px = frame.pixels();
    var drawn: usize = 0;
    var at: usize = 0;
    while (at + 4 <= px.len) : (at += 4) {
        if (px[at] != 255 or px[at + 1] != 255 or px[at + 2] != 255) drawn += 1;
    }
    std.debug.print("renderer frame: {d}x{d}, epoch {d}, {d} pixels drawn\n", .{ frame.header().width, frame.header().height, epoch, drawn });
    if (drawn == 0) return error.EmptyFrame;
    ends[1].close();
    const term = try child.wait(io);
    if (term != .exited or term.exited != 0) return error.RendererFailed;
}

/// The renderer side: its stdin is the channel, its stdout the frame, and
/// its drawing offscreen.
fn serve(gpa: std.mem.Allocator, io: Io, frame_len: usize) !void {
    var ch: transport.Channel = .{ .io = io, .fd = std.posix.STDIN_FILENO };
    const frame = try shm.Frame.open(std.posix.STDOUT_FILENO, frame_len);
    defer frame.closeMapping();
    var engine: Engine = .{ .gpa = gpa, .tester = undefined, .ch = &ch, .frame = frame };
    try engine.tester.init(gpa, .init(&engine, Engine.view), .{ .width = width, .height = height });
    // Last in, first out: the page goes (and is retired), what it retired is
    // freed, then the frame that drew it.
    defer engine.tester.deinit();
    defer engine.retired.deinit(gpa);
    defer engine.freeRetired();
    defer if (engine.page) |p| p.destroy();
    var buf: [transport.max_message]u8 = undefined;
    while (true) {
        const bytes = ch.recv(&buf) catch return;
        const msg = client.decode(bytes) catch return;
        switch (msg.message) {
            .navigate => |to| engine.load(to.url),
            else => {},
        }
    }
}

/// What the renderer keeps: the page it shows and the offscreen frame it
/// draws into, the window's side being a channel of messages.
const Engine = struct {
    gpa: std.mem.Allocator,
    tester: ui.Tester,
    ch: *transport.Channel,
    /// The pixels of a frame, for the window to read.
    frame: shm.Frame,
    page: ?*Page = null,
    retired: std.ArrayList(*Page) = .empty,

    fn view(e: *Engine, c: *ui.Context) void {
        e.freeRetired();
        if (e.page) |p| p.view(c, .{ .x = 0, .y = 0, .w = c.size.w, .h = c.size.h });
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
        const bytes = client.encode(e.gpa, 0, msg) catch return;
        defer e.gpa.free(bytes);
        e.ch.send(bytes) catch {};
    }

    fn uiContext(ctx: *anyopaque) ?*ui.Context {
        const e: *Engine = @ptrCast(@alignCast(ctx));
        return &e.tester.ctx;
    }

    fn viewport(_: *anyopaque) [2]f32 {
        return .{ width, height };
    }

    fn retire(ctx: *anyopaque, page: *Page) void {
        const e: *Engine = @ptrCast(@alignCast(ctx));
        e.retired.append(e.gpa, page) catch {
            page.busy -= 1;
            page.maybeFree();
        };
    }

    /// Opens `url`, drawing frames until the page settles.
    fn load(e: *Engine, url: []const u8) void {
        if (e.page) |p| p.destroy();
        e.page = null;
        const p = Page.create(e.gpa, e.host()) catch return;
        e.page = p;
        p.load(url, .{});
        var waited: u32 = 0;
        while (waited < 2000) : (waited += 1) {
            e.tester.frame();
            nanoui.runFor(0.002);
            if (e.page == null or !e.page.?.isLoading()) break;
        }
        e.tester.frame();
        e.draw();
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
