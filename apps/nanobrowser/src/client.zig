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
            .redraw, .history => msg,
        };
    }
};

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
