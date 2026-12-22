//! The message layer's own tests: the queue's order and copies, and both
//! directions' wire format (kept out of client.zig, which is the types).
const std = @import("std");
const testing = std.testing;
const client = @import("client.zig");
const Page = @import("page.zig").Page;
const Queue = client.Queue;
const Message = client.Message;
const WindowMessage = client.WindowMessage;
const Fetch = client.Fetch;
const FetchDone = client.FetchDone;
const RendererId = client.RendererId;
const FileChunks = client.FileChunks;
const file_chunk = client.file_chunk;
const encode = client.encode;
const decode = client.decode;
const encodeIn = client.encodeIn;
const decodeIn = client.decodeIn;


test "messages keep their order and their data after the sender's is gone" {
    var q: Queue = .init(testing.allocator);
    defer q.deinit();
    // A page, only for the envelope's identity: never read here.
    var page: Page = undefined;
    var buf: [32]u8 = undefined;
    @memcpy(buf[0..9], "https://a");
    try q.push(&page, .{ .navigate = .{ .url = buf[0..9] } });
    try q.push(&page, .redraw);
    @memset(buf[0..9], 'x');
    const first = q.pop().?;
    try testing.expectEqualStrings("https://a", first.message.navigate.url);
    try testing.expect(first.message == .navigate);
    try testing.expect(q.pop().?.message == .redraw);
    try testing.expect(q.pop() == null);
    q.release();
}

test "a pushed message is read once, oldest first" {
    var q: Queue = .init(testing.allocator);
    defer q.deinit();
    var page: Page = undefined;
    for ([_]i32{ 1, 2, 3 }) |by| try q.push(&page, .{ .history = by });
    var seen: [3]i32 = undefined;
    var n: usize = 0;
    while (q.pop()) |e| : (n += 1) seen[n] = e.message.history;
    try testing.expectEqualSlices(i32, &.{ 1, 2, 3 }, &seen);
    q.release();
}


fn sampleFetch() Fetch {
    var f: Fetch = .{ .id = 9, .url = "https://example.com/x?y", .method = "POST", .body = "q=1", .timeout_ms = 5_000 };
    f.headers[0] = .{ .name = "accept", .value = "text/html" };
    f.header_count = 1;
    return f;
}

fn sampleDone() FetchDone {
    var f: FetchDone = .{ .id = 9, .status = 200, .url = "https://example.com/", .err = "", .body = "<p>" };
    f.headers[0] = .{ .name = "content-type", .value = "text/html" };
    f.header_count = 1;
    return f;
}

test "a message encodes and decodes as it was, with its renderer" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const cases = [_]Message{
        .{ .navigate = .{ .url = "https://example.com/a?b", .new_tab = true, .post = true, .body = "x=1" } },
        .{ .navigate = .{ .url = "about:blank" } },
        .redraw,
        .{ .loaded = .{ .url = "https://example.com/", .title = "Example" } },
        .{ .url_changed = .{ .url = "https://example.com/#a", .pushed = true } },
        .{ .history = -2 },
        .{ .fetch = sampleFetch() },
        .{ .read_file = .{ .id = 11, .url = "file:///tmp/a.html" } },
        .{ .frame_create = .{ .id = 3, .url = "https://b.example/x", .rect = .{ .x = 1, .y = 2, .w = 300, .h = 200 } } },
        .{ .frame_rect = .{ .id = 3, .rect = .{ .x = 0, .y = 5.5, .w = 10, .h = 20 } } },
        .{ .frame_destroy = 3 },
    };
    for (cases) |msg| {
        const bytes = try encode(a, 7, msg);
        const got = try decode(bytes);
        try testing.expectEqual(@as(RendererId, 7), got.from);
        try testing.expectEqual(std.meta.activeTag(msg), std.meta.activeTag(got.message));
        switch (msg) {
            .navigate => |n| {
                try testing.expectEqualStrings(n.url, got.message.navigate.url);
                try testing.expectEqual(n.new_tab, got.message.navigate.new_tab);
                try testing.expectEqual(n.post, got.message.navigate.post);
                try testing.expectEqualStrings(n.body, got.message.navigate.body);
            },
            .loaded => |l| {
                try testing.expectEqualStrings(l.url, got.message.loaded.url);
                try testing.expectEqualStrings(l.title, got.message.loaded.title);
            },
            .url_changed => |u| {
                try testing.expectEqualStrings(u.url, got.message.url_changed.url);
                try testing.expectEqual(u.pushed, got.message.url_changed.pushed);
            },
            .history => |by| try testing.expectEqual(by, got.message.history),
            .fetch => |f| {
                const o = got.message.fetch;
                try testing.expectEqual(f.id, o.id);
                try testing.expectEqual(f.timeout_ms, o.timeout_ms);
                try testing.expectEqualStrings(f.url, o.url);
                try testing.expectEqualStrings(f.method, o.method);
                try testing.expectEqualStrings(f.body, o.body);
                try testing.expectEqual(f.header_count, o.header_count);
                try testing.expectEqualStrings(f.headers[0].name, o.headers[0].name);
                try testing.expectEqualStrings(f.headers[0].value, o.headers[0].value);
            },
            .read_file => |f| {
                try testing.expectEqual(f.id, got.message.read_file.id);
                try testing.expectEqualStrings(f.url, got.message.read_file.url);
            },
            .frame_create => |f| {
                try testing.expectEqual(f.id, got.message.frame_create.id);
                try testing.expectEqualStrings(f.url, got.message.frame_create.url);
                try testing.expectEqual(f.rect, got.message.frame_create.rect);
            },
            .frame_rect => |f| {
                try testing.expectEqual(f.id, got.message.frame_rect.id);
                try testing.expectEqual(f.rect, got.message.frame_rect.rect);
            },
            .frame_destroy => |id| try testing.expectEqual(id, got.message.frame_destroy),
            .redraw => {},
        }
    }
}

test "what the window sends a frame's renderer encodes and decodes" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const cases = [_]WindowMessage{
        .{ .frame_failed = 4 },
        .{ .frame_loaded = 4 },
    };
    for (cases) |msg| {
        const bytes = try encodeIn(a, msg);
        const got = try decodeIn(bytes);
        try testing.expectEqual(std.meta.activeTag(msg), std.meta.activeTag(got));
        switch (msg) {
            .frame_failed => |id| try testing.expectEqual(id, got.frame_failed),
            .frame_loaded => |id| try testing.expectEqual(id, got.frame_loaded),
            else => {},
        }
    }
}

test "a truncated or unknown message is refused, not read past" {
    try testing.expectError(error.Truncated, decode(&.{ 0, 0, 0, 1, 0 }));
    try testing.expectError(error.BadTag, decode(&.{ 0, 0, 0, 1, 99 }));
    // A string longer than what came.
    try testing.expectError(error.Truncated, decode(&.{ 0, 0, 0, 1, 2, 0, 0, 0, 9, 'a' }));
}

test "a file crosses in pieces, the last one flagged" {
    var empty: FileChunks = .{ .body = "" };
    const one = empty.next().?;
    try testing.expectEqualStrings("", one.bytes);
    try testing.expect(one.last);
    try testing.expect(empty.next() == null);

    const body = try testing.allocator.alloc(u8, file_chunk * 2 + 7);
    defer testing.allocator.free(body);
    for (body, 0..) |*b, i| b.* = @truncate(i);
    var it: FileChunks = .{ .body = body };
    var seen: usize = 0;
    var pieces: usize = 0;
    while (it.next()) |piece| {
        pieces += 1;
        try testing.expectEqual(seen + piece.bytes.len == body.len, piece.last);
        try testing.expectEqualSlices(u8, body[seen..][0..piece.bytes.len], piece.bytes);
        seen += piece.bytes.len;
    }
    try testing.expectEqual(@as(usize, 3), pieces);
    try testing.expectEqual(body.len, seen);
}
