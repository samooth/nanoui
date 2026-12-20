//! The text a field edits, kept by the app: bytes on the C heap, or in
//! memory the caller fixes in place (`initFixed`) so they never move and can
//! be locked (`mlock`), as a passphrase's.
const std = @import("std");

/// The text a field edits, kept by the app. Its bytes are on the C heap,
/// as long as they grow: `deinit` frees them. With fixed memory
/// (`initFixed`) they stay at one address for the buffer's whole life.
pub const TextBuffer = struct {
    buf: std.ArrayList(u8) = .empty,
    /// UTF-8 byte offset for the next frame, clamped to a scalar boundary.
    want_caret: ?usize = null,
    /// The next selection (anchor, caret), both byte offsets as in `want_caret`.
    want_selection: ?[2]usize = null,
    /// The box id this buffer was last built under, so focus, caret and undo
    /// survive when a parent container is added or removed around the field.
    last_id: u64 = 0,
    /// Asked to take the keyboard (`focus`): its field does, next frame.
    want_focus: bool = false,
    /// The memory `initFixed` gave, all of it reserved: the text's only source.
    fixed: ?std.heap.FixedBufferAllocator = null,

    /// Where the text's bytes come from: the fixed memory, else the C heap.
    fn allocator(b: *TextBuffer) std.mem.Allocator {
        if (b.fixed) |*fixed| return fixed.allocator();
        return std.heap.c_allocator;
    }

    /// Backs the text with `memory`, all of it reserved now: the buffer never
    /// reallocates, so its text keeps `memory.ptr` for the buffer's life and
    /// the caller can lock it (`mlock`). Edits that do not fit are refused
    /// whole: `insert` and `replace` return 0, `tryReplace` says
    /// `error.OutOfMemory`, and the text is as it was. Call it on a fresh
    /// buffer; `deinit` ends it (the memory stays the caller's). An empty
    /// `memory` holds nothing but the empty text.
    pub fn initFixed(b: *TextBuffer, memory: []u8) !void {
        std.debug.assert(b.buf.items.len == 0 and b.buf.capacity == 0);
        b.fixed = std.heap.FixedBufferAllocator.init(memory);
        errdefer b.fixed = null;
        try b.buf.ensureTotalCapacityPrecise(b.allocator(), memory.len);
    }

    pub fn deinit(b: *TextBuffer) void {
        // Nothing reserved (a fresh buffer, or fixed memory of none) has
        // nothing to free, and the empty slice is not the fixed memory's.
        if (b.buf.capacity > 0) b.buf.deinit(b.allocator());
        b.* = .{};
    }

    /// Gives its field the keyboard, as clicking into it would: ⌘L to the
    /// composer, a new tab's prompt.
    pub fn focus(b: *TextBuffer) void {
        b.want_focus = true;
    }

    pub fn text(b: *const TextBuffer) []const u8 {
        return b.buf.items;
    }

    /// Replaces the text; the caret goes to its end.
    pub fn set(b: *TextBuffer, s: []const u8) void {
        const items = b.buf.items;
        // A part of its own text (trimmed): moved to the front, in place.
        if (s.len > 0 and @intFromPtr(s.ptr) >= @intFromPtr(items.ptr) and @intFromPtr(s.ptr) < @intFromPtr(items.ptr) + items.len) {
            std.mem.copyForwards(u8, items[0..s.len], s);
            b.buf.shrinkRetainingCapacity(s.len);
        } else _ = b.replace(0, items.len, s);
        b.want_caret = b.buf.items.len;
    }

    pub fn clear(b: *TextBuffer) void {
        b.buf.clearRetainingCapacity();
        b.want_caret = 0;
    }

    /// Inserts `s` at byte `at`; returns how many bytes went in.
    pub fn insert(b: *TextBuffer, at: usize, s: []const u8) usize {
        return b.replace(at, at, s);
    }

    pub fn remove(b: *TextBuffer, from: usize, to: usize) void {
        _ = b.replace(from, to, "");
    }

    /// Replaces bytes [from, to) with `s`; fails with `error.OutOfMemory`
    /// (and changes nothing) when they do not fit.
    pub fn tryReplace(b: *TextBuffer, from: usize, to: usize, s: []const u8) std.mem.Allocator.Error!void {
        try b.buf.replaceRange(b.allocator(), from, to - from, s);
    }

    /// Replaces bytes [from, to) with `s`; returns the bytes inserted:
    /// all of them, or none (and nothing changes) when memory runs out.
    pub fn replace(b: *TextBuffer, from: usize, to: usize, s: []const u8) usize {
        b.tryReplace(from, to, s) catch return 0;
        return s.len;
    }
};

const testing = std.testing;

test "a fixed buffer keeps one address through edits" {
    var memory: [64]u8 = undefined;
    var b: TextBuffer = .{};
    defer b.deinit();
    try b.initFixed(&memory);
    // The whole memory is reserved up front.
    try testing.expectEqual(memory.len, b.buf.capacity);
    b.set("passphrase");
    try testing.expectEqualStrings("passphrase", b.text());
    try testing.expectEqual(@intFromPtr(&memory), @intFromPtr(b.text().ptr));
    var len = b.text().len;
    for (0..32) |i| {
        const at = (i * 7) % (len + 1);
        _ = b.insert(at, "x");
        len += 1;
        const from = (i * 3) % len;
        b.remove(from, from + 1);
        len -= 1;
        try testing.expectEqual(@intFromPtr(&memory), @intFromPtr(b.text().ptr));
    }
    // Filled to its last byte, emptied, and filled again: same address.
    while (b.text().len < memory.len) _ = b.insert(b.text().len, "s");
    try testing.expectEqual(memory.len, b.text().len);
    try testing.expectEqual(@intFromPtr(&memory), @intFromPtr(b.text().ptr));
    b.clear();
    try testing.expectEqual(@intFromPtr(&memory), @intFromPtr(b.text().ptr));
    b.set("again");
    try testing.expectEqual(@intFromPtr(&memory), @intFromPtr(b.text().ptr));
}

test "a fixed buffer past its memory fails cleanly" {
    var memory: [8]u8 = undefined;
    var b: TextBuffer = .{};
    defer b.deinit();
    try b.initFixed(&memory);
    b.set("abcdef");
    try testing.expectEqualStrings("abcdef", b.text());
    // Inserting, replacing or setting past the memory changes nothing.
    try testing.expectEqual(@as(usize, 0), b.insert(3, "XYZ"));
    try testing.expectEqualStrings("abcdef", b.text());
    try testing.expectEqual(@as(usize, 0), b.replace(0, 6, "123456789"));
    try testing.expectEqualStrings("abcdef", b.text());
    try testing.expectError(error.OutOfMemory, b.tryReplace(0, 0, "XYZ"));
    try testing.expectEqualStrings("abcdef", b.text());
    b.set("abcdefghij");
    try testing.expectEqualStrings("abcdef", b.text());
    // Removing makes room; what fits goes in, what does not is refused.
    b.remove(0, 3);
    try testing.expectEqualStrings("def", b.text());
    try testing.expectEqual(@as(usize, 5), b.insert(3, "12345"));
    try testing.expectEqualStrings("def12345", b.text());
    try testing.expectError(error.OutOfMemory, b.tryReplace(0, 1, "toolong"));
    try testing.expectEqualStrings("def12345", b.text());
}

test "fixed memory of none holds only the empty text" {
    var none: [0]u8 = .{};
    var b: TextBuffer = .{};
    defer b.deinit();
    try b.initFixed(&none);
    try testing.expectEqual(@as(usize, 0), b.insert(0, "x"));
    try testing.expectEqualStrings("", b.text());
}

test "without fixed memory the buffer grows on the heap as before" {
    var b: TextBuffer = .{};
    defer b.deinit();
    try testing.expect(b.fixed == null);
    b.set("hello");
    _ = b.insert(5, " world");
    try testing.expectEqualStrings("hello world", b.text());
    for (0..100) |_| _ = b.insert(b.text().len, "!");
    try testing.expectEqual(@as(usize, 111), b.text().len);
    try testing.expect(b.fixed == null);
}
