//! The renderer as a process of its own: the engine side of the boundary,
//! in a child, reached by messages over a socket pair. For now the child
//! answers a navigation with a settled URL, to prove the pipe and the
//! encoding end to end; the page engine moves in a later phase.
const std = @import("std");
const Io = std.Io;
const client = @import("client.zig");
const transport = @import("transport.zig");

/// Runs a renderer mode if `args` asks for one; true then (nothing else
/// should run: no window, no display).
pub fn main(gpa: std.mem.Allocator, io: Io, args: []const []const u8) bool {
    if (args.len < 2) return false;
    if (std.mem.eql(u8, args[1], "--renderer-ping")) {
        ping(gpa, io) catch |e| std.debug.print("renderer ping failed: {t}\n", .{e});
        return true;
    }
    if (std.mem.eql(u8, args[1], "--renderer")) {
        serve(gpa, io) catch |e| std.debug.print("renderer stopped: {t}\n", .{e});
        return true;
    }
    return false;
}

/// The browser side, for a check: makes a channel, starts this same binary
/// as a renderer with one end as its stdin, asks it to go somewhere, and
/// reads the answer.
fn ping(gpa: std.mem.Allocator, io: Io) !void {
    var ends = try transport.Channel.pair(io);
    const exe = try std.process.executablePathAlloc(io, gpa);
    defer gpa.free(exe);
    var child = try std.process.spawn(io, .{
        .argv = &.{ exe, "--renderer" },
        .stdin = .{ .file = .{ .handle = ends[0].fd, .flags = .{ .nonblocking = false } } },
    });
    ends[0].close();
    var buf: [transport.max_message]u8 = undefined;
    const ask = try client.encode(gpa, 1, .{ .navigate = .{ .url = "https://example.com/" } });
    defer gpa.free(ask);
    try ends[1].send(ask);
    const got = try client.decode(try ends[1].recv(&buf));
    if (got.message != .loaded or !std.mem.eql(u8, got.message.loaded.url, "https://example.com/")) return error.BadAnswer;
    std.debug.print("renderer answered: {s} from {d}\n", .{ got.message.loaded.url, got.from });
    ends[1].close();
    const term = try child.wait(io);
    if (term != .exited or term.exited != 0) return error.RendererFailed;
}

/// The renderer side: its stdin is the channel. It reads a message, and
/// answers as the engine will: a navigation settles where it went.
fn serve(gpa: std.mem.Allocator, io: Io) !void {
    var ch: transport.Channel = .{ .io = io, .fd = std.posix.STDIN_FILENO };
    var buf: [transport.max_message]u8 = undefined;
    while (true) {
        const bytes = ch.recv(&buf) catch return;
        const msg = client.decode(bytes) catch return;
        const reply: ?client.Message = switch (msg.message) {
            .navigate => |to| .{ .loaded = .{ .url = to.url, .title = "renderer" } },
            else => null,
        };
        if (reply) |r| {
            const out = try client.encode(gpa, msg.from, r);
            defer gpa.free(out);
            try ch.send(out);
        }
    }
}
