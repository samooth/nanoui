//! What a page asks of the window it is in, as messages, and the queue
//! between them: the boundary the engine will sit behind when it is a
//! process of its own. A message owns its data (the queue copies it), so
//! the sender may go on or go away before it is read.
const std = @import("std");
const Page = @import("page.zig").Page;

pub const Message = union(enum) {
    /// Go somewhere: a link, a form, `location.href`, a popup.
    navigate: struct { url: []const u8, new_tab: bool = false, post: bool = false, body: []const u8 = "" },
    /// Something changed outside a frame: draw one.
    redraw,
    /// It settled on a URL and a title.
    loaded: struct { url: []const u8, title: []const u8 },
    /// The page moved to another address by itself (`history`, a fragment).
    url_changed: struct { url: []const u8, pushed: bool },
    /// `history.go` past what the document itself pushed.
    history: i32,
    /// Do this request (a renderer has no network of its own).
    fetch: Fetch,
};

/// As many request or answer headers as one message carries.
pub const max_headers = 24;

pub const Header = struct { name: []const u8, value: []const u8 };

/// A request on its way to the process with the network.
pub const Fetch = struct {
    id: u32,
    url: []const u8,
    method: []const u8 = "GET",
    body: []const u8 = "",
    timeout_ms: u32 = 30_000,
    headers: [max_headers]Header = undefined,
    header_count: u8 = 0,

    pub fn head(f: *const Fetch) []const Header {
        return f.headers[0..f.header_count];
    }
};

/// Its answer, on the way back: what http.Response holds, by value.
pub const FetchDone = struct {
    id: u32,
    status: u16 = 0,
    url: []const u8 = "",
    err: []const u8 = "",
    body: []const u8 = "",
    headers: [max_headers]Header = undefined,
    header_count: u8 = 0,

    pub fn head(f: *const FetchDone) []const Header {
        return f.headers[0..f.header_count];
    }
};

/// A message and the page that sent it (which tab it is).
pub const Envelope = struct { page: *Page, message: Message };

/// Messages on their way from one side to the other, in order. The payloads
/// live in its arena until the queue is empty again.
pub const Queue = struct {
    gpa: std.mem.Allocator,
    arena: std.heap.ArenaAllocator,
    items: std.ArrayList(Envelope) = .empty,

    pub fn init(gpa: std.mem.Allocator) Queue {
        return .{ .gpa = gpa, .arena = .init(gpa) };
    }

    pub fn deinit(q: *Queue) void {
        q.items.deinit(q.gpa);
        q.arena.deinit();
    }

    /// Appends `msg` from `page`, copying what it carries.
    pub fn push(q: *Queue, page: *Page, msg: Message) std.mem.Allocator.Error!void {
        try q.items.append(q.gpa, .{ .page = page, .message = try q.copy(msg) });
    }

    /// The oldest message, or null.
    pub fn pop(q: *Queue) ?Envelope {
        if (q.items.items.len == 0) return null;
        return q.items.orderedRemove(0);
    }

    /// After a drain: what the messages carried is let go with the last one.
    pub fn release(q: *Queue) void {
        if (q.items.items.len == 0) _ = q.arena.reset(.retain_capacity);
    }

    fn copy(q: *Queue, msg: Message) std.mem.Allocator.Error!Message {
        const a = q.arena.allocator();
        return switch (msg) {
            .navigate => |n| .{ .navigate = .{
                .url = try a.dupe(u8, n.url),
                .new_tab = n.new_tab,
                .post = n.post,
                .body = try a.dupe(u8, n.body),
            } },
            .loaded => |l| .{ .loaded = .{ .url = try a.dupe(u8, l.url), .title = try a.dupe(u8, l.title) } },
            .url_changed => |u| .{ .url_changed = .{ .url = try a.dupe(u8, u.url), .pushed = u.pushed } },
            .fetch => |f| blk: {
                var kept = f;
                kept.url = try a.dupe(u8, f.url);
                kept.method = try a.dupe(u8, f.method);
                kept.body = try a.dupe(u8, f.body);
                for (f.head(), 0..) |h, i| kept.headers[i] = .{ .name = try a.dupe(u8, h.name), .value = try a.dupe(u8, h.value) };
                break :blk .{ .fetch = kept };
            },
            .redraw, .history => msg,
        };
    }
};

/// What the window asks of the renderer, on the same channel, the other way.
pub const WindowMessage = union(enum) {
    /// Open this address (a data: URL for HTML) and show it, with a
    /// form's body when there is one.
    navigate: Navigate,
    /// The page's room in the window, in points.
    resize: struct { w: u32, h: u32 },
    /// A pointer event at (x, y), in the page's own points.
    pointer: struct { kind: PointerKind, x: f32, y: f32 },
    /// Typed text.
    text: []const u8,
    /// A named key.
    key: Key,
    /// The answer to a fetch the browser made.
    fetch_done: FetchDone,

    pub const Navigate = struct { url: []const u8, post: bool = false, body: []const u8 = "" };
    pub const PointerKind = enum(u8) { down, move, up };
    pub const Key = enum(u8) { enter, backspace, escape, tab, left, right, up, down };
};

const InTag = enum(u8) { navigate = 0, resize = 1, pointer = 2, text = 3, key = 4, fetch_done = 5 };

/// A window message as bytes: the tag, then what it carries.
pub fn encodeIn(a: std.mem.Allocator, msg: WindowMessage) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(a);
    switch (msg) {
        .navigate => |n| {
            try out.append(a, @intFromEnum(InTag.navigate));
            try out.append(a, @intFromBool(n.post));
            try putString(a, &out, n.url);
            try putString(a, &out, n.body);
        },
        .resize => |r| {
            try out.append(a, @intFromEnum(InTag.resize));
            try out.appendSlice(a, std.mem.asBytes(&std.mem.nativeToBig(u32, r.w)));
            try out.appendSlice(a, std.mem.asBytes(&std.mem.nativeToBig(u32, r.h)));
        },
        .pointer => |p| {
            try out.append(a, @intFromEnum(InTag.pointer));
            try out.append(a, @intFromEnum(p.kind));
            try out.appendSlice(a, std.mem.asBytes(&std.mem.nativeToBig(u32, @bitCast(p.x))));
            try out.appendSlice(a, std.mem.asBytes(&std.mem.nativeToBig(u32, @bitCast(p.y))));
        },
        .text => |t| {
            try out.append(a, @intFromEnum(InTag.text));
            try putString(a, &out, t);
        },
        .key => |k| {
            try out.append(a, @intFromEnum(InTag.key));
            try out.append(a, @intFromEnum(k));
        },
        .fetch_done => |f| {
            try out.append(a, @intFromEnum(InTag.fetch_done));
            try out.appendSlice(a, std.mem.asBytes(&std.mem.nativeToBig(u32, f.id)));
            try out.appendSlice(a, std.mem.asBytes(&std.mem.nativeToBig(u16, f.status)));
            try putString(a, &out, f.url);
            try putString(a, &out, f.err);
            try putHeaders(a, &out, f.head());
            try putString(a, &out, f.body);
        },
    }
    return out.toOwnedSlice(a);
}

/// The window message `bytes` hold.
pub fn decodeIn(bytes: []const u8) DecodeError!WindowMessage {
    var at: usize = 0;
    const tag = std.enums.fromInt(InTag, try take(u8, bytes, &at)) orelse return error.BadTag;
    return switch (tag) {
        .navigate => blk: {
            const post = (try take(u8, bytes, &at)) != 0;
            const url = try takeString(bytes, &at);
            break :blk .{ .navigate = .{ .url = url, .post = post, .body = try takeString(bytes, &at) } };
        },
        .resize => .{ .resize = .{ .w = try take(u32, bytes, &at), .h = try take(u32, bytes, &at) } },
        .pointer => .{ .pointer = .{
            .kind = std.enums.fromInt(WindowMessage.PointerKind, try take(u8, bytes, &at)) orelse return error.BadTag,
            .x = @bitCast(try take(u32, bytes, &at)),
            .y = @bitCast(try take(u32, bytes, &at)),
        } },
        .text => .{ .text = try takeString(bytes, &at) },
        .key => .{ .key = std.enums.fromInt(WindowMessage.Key, try take(u8, bytes, &at)) orelse return error.BadTag },
        .fetch_done => blk: {
            var f: FetchDone = .{ .id = try take(u32, bytes, &at), .status = try take(u16, bytes, &at) };
            f.url = try takeString(bytes, &at);
            f.err = try takeString(bytes, &at);
            f.header_count = try takeHeaders(bytes, &at, &f.headers);
            f.body = try takeString(bytes, &at);
            break :blk .{ .fetch_done = f };
        },
    };
}

const testing = std.testing;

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

/// Which renderer a message came from: the window routes by it, not by a
/// pointer, once the two are processes.
pub const RendererId = u32;

/// What a message is, as a byte: stable, as two builds may be the two ends.
const Tag = enum(u8) { navigate = 0, redraw = 1, loaded = 2, url_changed = 3, history = 4, fetch = 5 };

/// `msg` from `from`, as bytes for the other side: the renderer id, the tag,
/// then what it carries (strings as their length and their bytes).
pub fn encode(a: std.mem.Allocator, from: RendererId, msg: Message) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(a);
    try out.appendSlice(a, std.mem.asBytes(&std.mem.nativeToBig(u32, from)));
    switch (msg) {
        .navigate => |n| {
            try out.append(a, @intFromEnum(Tag.navigate));
            try out.append(a, @as(u8, @intFromBool(n.new_tab)) | @as(u8, @intFromBool(n.post)) << 1);
            try putString(a, &out, n.url);
            try putString(a, &out, n.body);
        },
        .redraw => try out.append(a, @intFromEnum(Tag.redraw)),
        .loaded => |l| {
            try out.append(a, @intFromEnum(Tag.loaded));
            try putString(a, &out, l.url);
            try putString(a, &out, l.title);
        },
        .url_changed => |u| {
            try out.append(a, @intFromEnum(Tag.url_changed));
            try out.append(a, @intFromBool(u.pushed));
            try putString(a, &out, u.url);
        },
        .history => |by| {
            try out.append(a, @intFromEnum(Tag.history));
            try out.appendSlice(a, std.mem.asBytes(&std.mem.nativeToBig(i32, by)));
        },
        .fetch => |f| {
            try out.append(a, @intFromEnum(Tag.fetch));
            try out.appendSlice(a, std.mem.asBytes(&std.mem.nativeToBig(u32, f.id)));
            try out.appendSlice(a, std.mem.asBytes(&std.mem.nativeToBig(u32, f.timeout_ms)));
            try putString(a, &out, f.url);
            try putString(a, &out, f.method);
            try putHeaders(a, &out, f.head());
            try putString(a, &out, f.body);
        },
    }
    return out.toOwnedSlice(a);
}

fn putHeaders(a: std.mem.Allocator, out: *std.ArrayList(u8), hs: []const Header) !void {
    try out.append(a, @intCast(hs.len));
    for (hs) |h| {
        try putString(a, out, h.name);
        try putString(a, out, h.value);
    }
}

fn takeHeaders(bytes: []const u8, at: *usize, out: *[max_headers]Header) DecodeError!u8 {
    const n = try take(u8, bytes, at);
    if (n > max_headers) return error.BadLength;
    for (0..n) |i| out[i] = .{ .name = try takeString(bytes, at), .value = try takeString(bytes, at) };
    return n;
}

fn putString(a: std.mem.Allocator, out: *std.ArrayList(u8), s: []const u8) !void {
    try out.appendSlice(a, std.mem.asBytes(&std.mem.nativeToBig(u32, @intCast(s.len))));
    try out.appendSlice(a, s);
}

/// What `decode` read: the strings are into the bytes given, which must
/// outlive them (the queue copies what it keeps).
pub const Decoded = struct { from: RendererId, message: Message };

pub const DecodeError = error{ Truncated, BadTag, BadLength };

/// The message `bytes` hold, as `encode` wrote it.
pub fn decode(bytes: []const u8) DecodeError!Decoded {
    var at: usize = 0;
    const from = try take(u32, bytes, &at);
    const tag: Tag = std.enums.fromInt(Tag, try take(u8, bytes, &at)) orelse return error.BadTag;
    const message: Message = switch (tag) {
        .navigate => blk: {
            const flags = try take(u8, bytes, &at);
            const url = try takeString(bytes, &at);
            const body = try takeString(bytes, &at);
            break :blk .{ .navigate = .{ .url = url, .new_tab = flags & 1 != 0, .post = flags & 2 != 0, .body = body } };
        },
        .redraw => .redraw,
        .loaded => .{ .loaded = .{ .url = try takeString(bytes, &at), .title = try takeString(bytes, &at) } },
        .url_changed => .{ .url_changed = .{ .pushed = (try take(u8, bytes, &at)) != 0, .url = try takeString(bytes, &at) } },
        .history => .{ .history = try take(i32, bytes, &at) },
        .fetch => blk: {
            var f: Fetch = .{ .id = try take(u32, bytes, &at), .url = "", .timeout_ms = try take(u32, bytes, &at) };
            f.url = try takeString(bytes, &at);
            f.method = try takeString(bytes, &at);
            f.header_count = try takeHeaders(bytes, &at, &f.headers);
            f.body = try takeString(bytes, &at);
            break :blk .{ .fetch = f };
        },
    };
    return .{ .from = from, .message = message };
}

fn take(comptime T: type, bytes: []const u8, at: *usize) DecodeError!T {
    if (at.* + @sizeOf(T) > bytes.len) return error.Truncated;
    const v = std.mem.readInt(T, bytes[at.*..][0..@sizeOf(T)], .big);
    at.* += @sizeOf(T);
    return v;
}

fn takeString(bytes: []const u8, at: *usize) DecodeError![]const u8 {
    const len = try take(u32, bytes, at);
    if (at.* + len > bytes.len) return error.Truncated;
    const s = bytes[at.*..][0..len];
    at.* += len;
    return s;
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
            .redraw => {},
        }
    }
}

test "a truncated or unknown message is refused, not read past" {
    try testing.expectError(error.Truncated, decode(&.{ 0, 0, 0, 1, 0 }));
    try testing.expectError(error.BadTag, decode(&.{ 0, 0, 0, 1, 99 }));
    // A string longer than what came.
    try testing.expectError(error.Truncated, decode(&.{ 0, 0, 0, 1, 2, 0, 0, 0, 9, 'a' }));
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
    };
    for (cases) |msg| {
        const got = try decodeIn(try encodeIn(a, msg));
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
        }
    }
    try testing.expectError(error.Truncated, decodeIn(&.{ 1, 0 }));
    try testing.expectError(error.BadTag, decodeIn(&.{9}));
}
