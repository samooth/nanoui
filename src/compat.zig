//! What Zig versions differ in: this tree builds with 0.16 and 0.17.
//! Each helper does with older builtins what a newer one does, so a file
//! that needs it imports it and works with both.
const std = @import("std");
const builtin = @import("builtin");

/// 0.17 or later (0.17 changed the I/O API and a few builtins).
pub const v17: bool = builtin.zig_version.minor >= 17;

/// Debug, however this Zig spells the optimize mode's field.
pub const debug_mode: std.builtin.OptimizeMode = if (v17) .debug else .Debug;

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

/// What 0.17 writes as `@fromBackingInt(v)`, the type given here. The
/// parameter is typed, so an `@intCast` passed here knows its result type.
pub inline fn fromBackingInt(comptime T: type, v: Backing(T)) T {
    return @enumFromInt(v);
}

test "a backing integer goes and comes back" {
    const E = enum(u3) { a = 1, b = 5 };
    try std.testing.expectEqual(@as(u3, 5), backingInt(E.b));
    try std.testing.expectEqual(E.b, fromBackingInt(E, 5));
}

/// How many fields a struct has.
pub fn fieldCount(comptime T: type) usize {
    const s = @typeInfo(T).@"struct";
    return if (v17) s.field_names.len else s.fields.len;
}

/// A struct's field names: 0.17's `field_names`.
pub fn fieldNames(comptime T: type) [fieldCount(T)][:0]const u8 {
    if (v17) {
        const names = @typeInfo(T).@"struct".field_names;
        var out: [names.len][:0]const u8 = undefined;
        inline for (names, 0..) |n, i| out[i] = n;
        return out;
    } else {
        const fields = @typeInfo(T).@"struct".fields;
        var names: [fields.len][:0]const u8 = undefined;
        inline for (fields, 0..) |f, i| names[i] = f.name;
        return names;
    }
}

/// A struct's field types: 0.17's `field_types`.
pub fn fieldTypes(comptime T: type) [fieldCount(T)]type {
    if (v17) {
        const types = @typeInfo(T).@"struct".field_types;
        var out: [types.len]type = undefined;
        inline for (types, 0..) |FT, i| out[i] = FT;
        return out;
    } else {
        const fields = @typeInfo(T).@"struct".fields;
        var types: [fields.len]type = undefined;
        inline for (fields, 0..) |f, i| types[i] = f.type;
        return types;
    }
}

/// A type's declarations' names: 0.17's `decl_names`.
pub fn declNames(comptime T: type) [declCount(T)][:0]const u8 {
    if (v17) {
        const names = @typeInfo(T).@"struct".decl_names;
        var out: [names.len][:0]const u8 = undefined;
        inline for (names, 0..) |n, i| out[i] = n;
        return out;
    } else {
        const decls = @typeInfo(T).@"struct".decls;
        var names: [decls.len][:0]const u8 = undefined;
        inline for (decls, 0..) |d, i| names[i] = d.name;
        return names;
    }
}

fn declCount(comptime T: type) usize {
    const s = @typeInfo(T).@"struct";
    return if (v17) s.decl_names.len else s.decls.len;
}

fn enumFieldCount(comptime E: type) usize {
    const e = @typeInfo(E).@"enum";
    return if (v17) e.field_names.len else e.fields.len;
}

/// An enum's field names: 0.17's `field_names`.
pub fn enumFieldNames(comptime E: type) [enumFieldCount(E)][:0]const u8 {
    if (v17) {
        const names = @typeInfo(E).@"enum".field_names;
        var out: [names.len][:0]const u8 = undefined;
        inline for (names, 0..) |n, i| out[i] = n;
        return out;
    } else {
        const fields = @typeInfo(E).@"enum".fields;
        var names: [fields.len][:0]const u8 = undefined;
        inline for (fields, 0..) |f, i| names[i] = f.name;
        return names;
    }
}

/// Whether a child process ended well: 0.17's `Term.success`.
pub fn termSuccess(term: std.process.Child.Term) bool {
    return switch (term) {
        .exited => |code| code == 0,
        else => false,
    };
}

fn fnParamCount(comptime F: type) usize {
    const f = @typeInfo(F).@"fn";
    return if (v17) f.param_types.len else f.params.len;
}

/// A function type's parameter types: 0.17's `param_types`.
pub fn fnParamTypes(comptime F: type) [fnParamCount(F)]?type {
    if (v17) {
        const types = @typeInfo(F).@"fn".param_types;
        var out: [types.len]?type = undefined;
        inline for (types, 0..) |T, i| out[i] = T;
        return out;
    } else {
        const params = @typeInfo(F).@"fn".params;
        var out: [params.len]?type = undefined;
        inline for (params, 0..) |p, i| out[i] = p.type;
        return out;
    }
}

test "fields and declarations are named as 0.17 names them" {
    const S = struct { a: u8, b: bool, pub const c = 1; };
    try std.testing.expectEqual(@as(usize, 2), fieldCount(S));
    try std.testing.expectEqualStrings("a", fieldNames(S)[0]);
    try std.testing.expectEqualStrings("b", fieldNames(S)[1]);
    try std.testing.expectEqual(u8, fieldTypes(S)[0]);
    try std.testing.expectEqual(bool, fieldTypes(S)[1]);
    try std.testing.expectEqualStrings("c", declNames(S)[0]);
    const E = enum { x, y };
    try std.testing.expectEqualStrings("y", enumFieldNames(E)[1]);
}
