//! The channel between the browser and a renderer: messages framed with
//! their length over a connected socket pair. Which process is on the other
//! end is not its business; a message is whole or nothing.
const std = @import("std");
const builtin = @import("builtin");

/// As long as a message may be. Big things (a display list, a frame of
/// pixels) travel another way: shared memory.
pub const max_message = 1 << 20;

pub const Channel = struct {
    io: std.Io,
    fd: std.posix.fd_t,

    /// Two ends of one channel. POSIX's socket pair; Windows will have its
    /// own (a named pipe), when it is checked there.
    pub fn pair(io: std.Io) ![2]Channel {
        if (comptime builtin.os.tag == .windows) return error.Unsupported;
        var fds: [2]std.posix.fd_t = undefined;
        // Close-on-exec: a child gets only what it is given (its stdin),
        // never the other end, which would keep the channel open forever.
        // Seqpacket: a read takes a whole message, so a loop can wait for
        // one to be readable and read it without blocking halfway.
        const rc = std.c.socketpair(@intCast(std.posix.AF.UNIX), @intCast(std.posix.SOCK.SEQPACKET | std.posix.SOCK.CLOEXEC), 0, &fds);
        if (std.posix.errno(rc) != .SUCCESS) return error.PairFailed;
        return .{ .{ .io = io, .fd = fds[0] }, .{ .io = io, .fd = fds[1] } };
    }

    fn file(ch: Channel) std.Io.File {
        return .{ .handle = ch.fd, .flags = .{ .nonblocking = false } };
    }

    pub fn close(ch: *Channel) void {
        ch.file().close(ch.io);
    }

    /// Sends `msg`: its length, then it.
    pub fn send(ch: *Channel, msg: []const u8) !void {
        if (msg.len > max_message) return error.MessageTooLong;
        var head: [4]u8 = undefined;
        std.mem.writeInt(u32, &head, @intCast(msg.len), .big);
        try ch.writeAll(&head);
        try ch.writeAll(msg);
    }

    /// The next message, all of it, into `buf`.
    pub fn recv(ch: *Channel, buf: []u8) ![]u8 {
        var head: [4]u8 = undefined;
        try ch.readAll(&head);
        const len = std.mem.readInt(u32, &head, .big);
        if (len > buf.len) return error.MessageTooLong;
        try ch.readAll(buf[0..len]);
        return buf[0..len];
    }

    fn readAll(ch: *Channel, buf: []u8) !void {
        var got: usize = 0;
        while (got < buf.len) {
            var parts = [_][]u8{buf[got..]};
            const n = try ch.file().readStreaming(ch.io, &parts);
            if (n == 0) return error.EndOfStream;
            got += n;
        }
    }

    fn writeAll(ch: *Channel, buf: []const u8) !void {
        try ch.file().writeStreamingAll(ch.io, buf);
    }
};

const testing = std.testing;

test "two ends of a channel carry messages both ways, whole" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    var threaded: std.Io.Threaded = .init(testing.allocator, .{});
    defer threaded.deinit();
    var ends = try Channel.pair(threaded.io());
    defer ends[0].close();
    defer ends[1].close();
    // Larger than one write takes: it is still read whole.
    const big = try testing.allocator.alloc(u8, 70_000);
    defer testing.allocator.free(big);
    for (big, 0..) |*b, i| b.* = @truncate(i *% 31);
    const Sender = struct {
        fn run(ch: *Channel, data: []const u8) void {
            ch.send("one") catch @panic("send one");
            ch.send(data) catch @panic("send big");
        }
    };
    const th = try std.Thread.spawn(.{}, Sender.run, .{ &ends[0], big });
    th.join();
    const buf = try testing.allocator.alloc(u8, max_message);
    defer testing.allocator.free(buf);
    try testing.expectEqualStrings("one", try ends[1].recv(buf));
    try testing.expectEqualSlices(u8, big, try ends[1].recv(buf));
    try ends[1].send("back");
    try testing.expectEqualStrings("back", try ends[0].recv(buf));
}
