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
    /// Read this file (a renderer has no files of its own).
    read_file: ReadFile,
    /// A cross-site iframe asks for a renderer of its own: it draws in this
    /// rectangle of the page's viewport instead (OOPIF).
    frame_create: FrameBox,
    /// Where that iframe is now, in the viewport's points; a 0 size means
    /// not shown.
    frame_rect: FrameRect,
    /// The iframe left the document: its renderer goes.
    frame_destroy: u32,
};

/// A rectangle in a page's viewport, in points: what a frame draws in.
pub const Rect = struct { x: f32 = 0, y: f32 = 0, w: f32 = 0, h: f32 = 0 };

/// An iframe asking for its own renderer: a number it keeps while it lives
/// (the browser's handle on it), what it shows, and where.
pub const FrameBox = struct { id: u32, url: []const u8, rect: Rect };

pub const FrameRect = struct { id: u32, rect: Rect };

/// A file a renderer asked for: the process with the user's files reads it.
pub const ReadFile = struct { id: u32, url: []const u8 };

/// The most a file's piece carries: a seqpacket message must fit the
/// socket's buffer, so this stays well under `transport.max_message`.
pub const file_chunk = 64 << 10;

pub const FileChunk = struct { bytes: []const u8, last: bool };

/// The pieces a file body crosses the channel in, in order, the last one
/// flagged: an empty file is one empty piece.
pub const FileChunks = struct {
    body: []const u8,
    at: usize = 0,

    pub fn next(c: *FileChunks) ?FileChunk {
        if (c.at >= c.body.len) {
            if (c.at > 0) return null;
            c.at = 1;
            return .{ .bytes = "", .last = true };
        }
        const end = @min(c.body.len, c.at + file_chunk);
        defer c.at = end;
        return .{ .bytes = c.body[c.at..end], .last = end == c.body.len };
    }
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

/// A file's bytes on their way back to the renderer that asked: a piece at
/// a time (`last` ends it, and an empty file is one empty piece), or why it
/// could not be read.
pub const FileData = struct {
    id: u32,
    url: []const u8 = "",
    body: []const u8 = "",
    err: []const u8 = "",
    last: bool = true,
};

/// A font file's bytes on their way to a renderer, a piece at a time
/// (`FileChunks`), and where they came from.
pub const FontFile = struct { path: []const u8, bytes: []const u8 = "", last: bool = true };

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
            .read_file => |f| .{ .read_file = .{ .id = f.id, .url = try a.dupe(u8, f.url) } },
            .frame_create => |f| .{ .frame_create = .{ .id = f.id, .url = try a.dupe(u8, f.url), .rect = f.rect } },
            .redraw, .history, .frame_rect, .frame_destroy => msg,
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
    /// A piece of the answer to a file the browser read.
    file_data: FileData,
    /// A piece of a font file, for a renderer that can't read the system's.
    font_file: FontFile,
    /// No more fonts: the renderer stops looking for them on the disk.
    fonts_done,
    /// No renderer for that iframe (the cap, a spawn that failed): it loads
    /// in process instead.
    frame_failed: u32,
    /// That iframe's page loaded: its element hears `load`.
    frame_loaded: u32,

    pub const Navigate = struct { url: []const u8, post: bool = false, body: []const u8 = "" };
    pub const PointerKind = enum(u8) { down, move, up };
    pub const Key = enum(u8) { enter, backspace, escape, tab, left, right, up, down };
};

const InTag = enum(u8) { navigate = 0, resize = 1, pointer = 2, text = 3, key = 4, fetch_done = 5, file_data = 6, font_file = 7, fonts_done = 8, frame_failed = 9, frame_loaded = 10 };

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
        .file_data => |f| {
            try out.append(a, @intFromEnum(InTag.file_data));
            try out.appendSlice(a, std.mem.asBytes(&std.mem.nativeToBig(u32, f.id)));
            try out.append(a, @intFromBool(f.last));
            try putString(a, &out, f.url);
            try putString(a, &out, f.err);
            try putString(a, &out, f.body);
        },
        .font_file => |f| {
            try out.append(a, @intFromEnum(InTag.font_file));
            try out.append(a, @intFromBool(f.last));
            try putString(a, &out, f.path);
            try putString(a, &out, f.bytes);
        },
        .fonts_done => try out.append(a, @intFromEnum(InTag.fonts_done)),
        .frame_failed => {
            try out.append(a, @intFromEnum(InTag.frame_failed));
            try out.appendSlice(a, std.mem.asBytes(&std.mem.nativeToBig(u32, msg.frame_failed)));
        },
        .frame_loaded => {
            try out.append(a, @intFromEnum(InTag.frame_loaded));
            try out.appendSlice(a, std.mem.asBytes(&std.mem.nativeToBig(u32, msg.frame_loaded)));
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
        .file_data => blk: {
            var f: FileData = .{ .id = try take(u32, bytes, &at), .last = (try take(u8, bytes, &at)) != 0 };
            f.url = try takeString(bytes, &at);
            f.err = try takeString(bytes, &at);
            f.body = try takeString(bytes, &at);
            break :blk .{ .file_data = f };
        },
        .font_file => blk: {
            const last = (try take(u8, bytes, &at)) != 0;
            const path = try takeString(bytes, &at);
            break :blk .{ .font_file = .{ .path = path, .bytes = try takeString(bytes, &at), .last = last } };
        },
        .fonts_done => .fonts_done,
        .frame_failed => .{ .frame_failed = try take(u32, bytes, &at) },
        .frame_loaded => .{ .frame_loaded = try take(u32, bytes, &at) },
    };
}

/// Which renderer a message came from: the window routes by it, not by a
/// pointer, once the two are processes.
pub const RendererId = u32;

/// What a message is, as a byte: stable, as two builds may be the two ends.
const Tag = enum(u8) { navigate = 0, redraw = 1, loaded = 2, url_changed = 3, history = 4, fetch = 5, read_file = 6, frame_create = 7, frame_rect = 8, frame_destroy = 9 };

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
        .read_file => |f| {
            try out.append(a, @intFromEnum(Tag.read_file));
            try out.appendSlice(a, std.mem.asBytes(&std.mem.nativeToBig(u32, f.id)));
            try putString(a, &out, f.url);
        },
        .frame_create => |f| {
            try out.append(a, @intFromEnum(Tag.frame_create));
            try out.appendSlice(a, std.mem.asBytes(&std.mem.nativeToBig(u32, f.id)));
            try putRect(a, &out, f.rect);
            try putString(a, &out, f.url);
        },
        .frame_rect => |f| {
            try out.append(a, @intFromEnum(Tag.frame_rect));
            try out.appendSlice(a, std.mem.asBytes(&std.mem.nativeToBig(u32, f.id)));
            try putRect(a, &out, f.rect);
        },
        .frame_destroy => |id| {
            try out.append(a, @intFromEnum(Tag.frame_destroy));
            try out.appendSlice(a, std.mem.asBytes(&std.mem.nativeToBig(u32, id)));
        },
    }
    return out.toOwnedSlice(a);
}

/// A rectangle as four numbers of points, each as its bits.
fn putRect(a: std.mem.Allocator, out: *std.ArrayList(u8), r: Rect) !void {
    for ([_]f32{ r.x, r.y, r.w, r.h }) |v| try out.appendSlice(a, std.mem.asBytes(&std.mem.nativeToBig(u32, @bitCast(v))));
}

fn takeRect(bytes: []const u8, at: *usize) DecodeError!Rect {
    const x = @as(f32, @bitCast(try take(u32, bytes, at)));
    const y = @as(f32, @bitCast(try take(u32, bytes, at)));
    const w = @as(f32, @bitCast(try take(u32, bytes, at)));
    const h = @as(f32, @bitCast(try take(u32, bytes, at)));
    return .{ .x = x, .y = y, .w = w, .h = h };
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
        .read_file => .{ .read_file = .{ .id = try take(u32, bytes, &at), .url = try takeString(bytes, &at) } },
        .frame_create => .{ .frame_create = .{ .id = try take(u32, bytes, &at), .rect = try takeRect(bytes, &at), .url = try takeString(bytes, &at) } },
        .frame_rect => .{ .frame_rect = .{ .id = try take(u32, bytes, &at), .rect = try takeRect(bytes, &at) } },
        .frame_destroy => .{ .frame_destroy = try take(u32, bytes, &at) },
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
