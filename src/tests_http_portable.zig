//! `nanoui.http`'s portable HTTPS path (http-zig): a server that isn't TLS
//! fails with a reason, and a live one answers when asked
//! (NANOUI_TEST_NETWORK=1, since the suite otherwise stays offline).
const std = @import("std");
const builtin = @import("builtin");
const http = @import("http.zig");
const portable = @import("http_portable.zig");

/// HTTPS is nanoui's own on Linux, Windows and Android; Apple's systems use
/// NSURLSession, which http.zig's tests cover instead.
const tested = builtin.os.tag == .linux or builtin.os.tag == .windows;

/// A plain HTTP server where a TLS one is expected: it reads the start of the
/// ClientHello, answers in clear text and closes, for every connection tried
/// (the h2 handshake, then the HTTP/1.1 fallback).
const PlainServer = struct {
    server: std.Io.net.Server,
    io: std.Io,

    fn run(s: *PlainServer) void {
        while (true) {
            var stream = s.server.accept(s.io) catch return;
            defer stream.close(s.io);
            var in_buf: [512]u8 = undefined;
            var reader = stream.reader(s.io, &in_buf);
            _ = reader.interface.takeByte() catch continue;
            var out_buf: [128]u8 = undefined;
            var writer = stream.writer(s.io, &out_buf);
            writer.interface.writeAll("HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\nConnection: close\r\n\r\n") catch continue;
            writer.interface.flush() catch continue;
        }
    }
};

/// A server that accepts and holds its connections, answering nothing, until
/// the test says to stop.
const HoldServer = struct {
    server: std.Io.net.Server,
    io: std.Io,
    stop: *std.atomic.Value(bool),

    fn run(s: *HoldServer) void {
        while (true) {
            var stream = s.server.accept(s.io) catch return;
            while (!s.stop.load(.acquire)) s.io.sleep(.fromMilliseconds(10), .awake) catch {};
            stream.close(s.io);
        }
    }
};

test "HTTPS to a server that never answers times out" {
    if (!tested) return error.SkipZigTest;
    const gpa = std.testing.allocator;
    var threaded: std.Io.Threaded = .init(gpa, .{});
    defer threaded.deinit();
    const io = threaded.io();
    const any = try std.Io.net.IpAddress.parse("127.0.0.1", 0);
    var stop = std.atomic.Value(bool).init(false);
    var hold: HoldServer = .{ .server = try any.listen(io, .{ .reuse_address = true }), .io = io, .stop = &stop };
    const thread = try std.Thread.spawn(.{}, HoldServer.run, .{&hold});
    defer {
        stop.store(true, .release);
        // Shutdown wakes the blocked accept; the listener is closed only once
        // its thread has returned (closing first makes accept fail on a BADF).
        const listener: std.Io.net.Stream = .{ .socket = hold.server.socket };
        listener.shutdown(io, .both) catch {};
        thread.join();
        hold.server.deinit(io);
    }

    const url = try std.fmt.allocPrint(gpa, "https://127.0.0.1:{d}/", .{hold.server.socket.address.getPort()});
    defer gpa.free(url);
    var answer: http.Answer = .{};
    defer {
        gpa.free(answer.body);
        answer.freeHead(gpa);
        if (answer.err_owned) gpa.free(answer.err);
    }
    portable.sendSync(gpa, .{ .url = url, .timeout = 1 }, &answer);
    try std.testing.expectEqual(@as(u16, 0), answer.status);
    try std.testing.expectEqualStrings("timed out", answer.err);
}

test "HTTPS to a server that doesn't speak TLS fails and says why" {
    if (!tested) return error.SkipZigTest;
    const gpa = std.testing.allocator;
    var threaded: std.Io.Threaded = .init(gpa, .{});
    defer threaded.deinit();
    const io = threaded.io();
    const any = try std.Io.net.IpAddress.parse("127.0.0.1", 0);
    var plain: PlainServer = .{ .server = try any.listen(io, .{ .reuse_address = true }), .io = io };
    const thread = try std.Thread.spawn(.{}, PlainServer.run, .{&plain});
    defer {
        // Accept is blocked in the other thread: shutdown wakes it (deinit
        // alone would leave it waiting, and join with it).
        const listener: std.Io.net.Stream = .{ .socket = plain.server.socket };
        listener.shutdown(io, .both) catch {};
        thread.join();
        plain.server.deinit(io);
    }

    const url = try std.fmt.allocPrint(gpa, "https://127.0.0.1:{d}/", .{plain.server.socket.address.getPort()});
    defer gpa.free(url);
    var answer: http.Answer = .{};
    defer {
        gpa.free(answer.body);
        answer.freeHead(gpa);
        if (answer.err_owned) gpa.free(answer.err);
    }
    portable.sendSync(gpa, .{ .url = url, .timeout = 5 }, &answer);
    try std.testing.expectEqual(@as(u16, 0), answer.status);
    try std.testing.expect(answer.err.len > 0);
}

test "HTTPS answers from a live server (NANOUI_TEST_NETWORK=1)" {
    if (!tested) return error.SkipZigTest;
    if (std.c.getenv("NANOUI_TEST_NETWORK") == null) return error.SkipZigTest;
    const gpa = std.testing.allocator;
    var answer: http.Answer = .{};
    defer {
        gpa.free(answer.body);
        answer.freeHead(gpa);
        if (answer.err_owned) gpa.free(answer.err);
    }
    // HTTP/2 through ALPN: the h2 path, not just the HTTP/1.1 fallback.
    portable.sendSync(gpa, .{ .url = "https://nghttp2.org/", .timeout = 30 }, &answer);
    try std.testing.expectEqual(@as(u16, 200), answer.status);
    try std.testing.expect(answer.body.len > 0);
    try std.testing.expect(std.mem.startsWith(u8, answer.url, "https://nghttp2.org/"));
}
