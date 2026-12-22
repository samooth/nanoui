//! The window's messages to the renderer, round-tripped: kept apart from
//! client.zig's own tests, which are the page's messages.
const std = @import("std");
const testing = std.testing;
const client = @import("client.zig");
const WindowMessage = client.WindowMessage;

fn sampleDone() client.FetchDone {
    var f: client.FetchDone = .{ .id = 9, .status = 200, .url = "https://example.com/", .err = "", .body = "<p>" };
    f.headers[0] = .{ .name = "content-type", .value = "text/html" };
    f.header_count = 1;
    return f;
}

test "a window message encodes and decodes as it was" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const cases = [_]WindowMessage{
        .{ .navigate = .{ .url = "https://example.com/" } },
        .{ .navigate = .{ .url = "https://example.com/form", .post = true, .body = "a=1" } },
        .{ .resize = .{ .w = 400, .h = 300 } },
        .{ .pointer = .{ .kind = .down, .x = 12.5, .y = -3 } },
        .{ .pointer = .{ .kind = .up, .x = 0, .y = 7 } },
        .{ .text = "hola \u{f1}" },
        .{ .key = .enter },
        .{ .key = .backspace },
        .{ .fetch_done = sampleDone() },
        .{ .file_data = .{ .id = 3, .url = "file:///tmp/a.html", .body = "<p>", .last = false } },
        .{ .font_file = .{ .path = "/usr/share/fonts/x.ttf", .bytes = "\x00\x01", .last = false } },
        .fonts_done,
        .{ .frame_failed = 7 },
        .{ .frame_loaded = 7 },
    };
    for (cases) |msg| {
        const got = try client.decodeIn(try client.encodeIn(a, msg));
        try testing.expectEqual(std.meta.activeTag(msg), std.meta.activeTag(got));
        switch (msg) {
            .pointer => |p| {
                try testing.expectEqual(p.kind, got.pointer.kind);
                try testing.expectEqual(p.x, got.pointer.x);
                try testing.expectEqual(p.y, got.pointer.y);
            },
            .text => |t| try testing.expectEqualStrings(t, got.text),
            .navigate => |n| {
                try testing.expectEqualStrings(n.url, got.navigate.url);
                try testing.expectEqual(n.post, got.navigate.post);
                try testing.expectEqualStrings(n.body, got.navigate.body);
            },
            .resize => |r| try testing.expectEqual(r.w, got.resize.w),
            .key => |k| try testing.expectEqual(k, got.key),
            .fetch_done => |f| {
                const o = got.fetch_done;
                try testing.expectEqual(f.id, o.id);
                try testing.expectEqual(f.status, o.status);
                try testing.expectEqualStrings(f.url, o.url);
                try testing.expectEqualStrings(f.err, o.err);
                try testing.expectEqualStrings(f.body, o.body);
                try testing.expectEqual(f.header_count, o.header_count);
                try testing.expectEqualStrings(f.headers[0].name, o.headers[0].name);
                try testing.expectEqualStrings(f.headers[0].value, o.headers[0].value);
            },
            .file_data => |f| {
                const o = got.file_data;
                try testing.expectEqual(f.id, o.id);
                try testing.expectEqual(f.last, o.last);
                try testing.expectEqualStrings(f.url, o.url);
                try testing.expectEqualStrings(f.body, o.body);
                try testing.expectEqualStrings(f.err, o.err);
            },
            .font_file => |f| {
                const o = got.font_file;
                try testing.expectEqual(f.last, o.last);
                try testing.expectEqualStrings(f.path, o.path);
                try testing.expectEqualStrings(f.bytes, o.bytes);
            },
            .fonts_done => {},
            .frame_failed => |id| try testing.expectEqual(id, got.frame_failed),
            .frame_loaded => |id| try testing.expectEqual(id, got.frame_loaded),
        }
    }
    try testing.expectError(error.Truncated, client.decodeIn(&.{ 1, 0 }));
    try testing.expectError(error.BadTag, client.decodeIn(&.{11}));
}
