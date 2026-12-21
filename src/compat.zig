//! What Zig versions differ in: this tree builds with 0.16 and 0.17.
//! Each helper does with older builtins what a newer one does, so a file
//! that needs it imports it and works with both.
const std = @import("std");
const builtin = @import("builtin");

/// 0.17 or later (0.17 changed the I/O API and a few builtins).
pub const v17: bool = builtin.zig_version.minor >= 17;

/// The integer type behind an enum: what 0.17's `@backingInt` works on.
/// 0.17 made the tag type plain where 0.16 had it optional.
pub fn Backing(comptime T: type) type {
    return switch (@typeInfo(T)) {
        .@"enum" => |e| e.tag_type,
        else => @compileError(@tagName(T) ++ " is not an enum"),
    };
}

/// What 0.17 writes as `@backingInt(x)`: the integer of an enum.
pub inline fn backingInt(x: anytype) Backing(@TypeOf(x)) {
    return @intFromEnum(x);
}

/// What 0.17 writes as `@fromBackingInt(v)`, the type given here.
pub inline fn fromBackingInt(comptime T: type, v: Backing(T)) T {
    return @enumFromInt(v);
}

test "a backing integer goes and comes back" {
    const E = enum(u3) { a = 1, b = 5 };
    try std.testing.expectEqual(@as(u3, 5), backingInt(E.b));
    try std.testing.expectEqual(E.b, fromBackingInt(E, 5));
}
