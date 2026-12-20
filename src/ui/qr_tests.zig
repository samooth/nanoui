//! The QR encoder's tests, apart from it.
const std = @import("std");
const qr = @import("qr.zig");
const encode = qr.encode;
const encodeMask = qr.encodeMask;
const penalty = qr.penalty;
const penaltyParts = qr.penaltyParts;
const needsEci = qr.needsEci;
const capacity = qr.capacity;
const smallestVersion = qr.smallestVersion;
const Level = qr.Level;
const grid = qr.grid;

const testing = std.testing;


test "the most one symbol holds" {
    // What the spec gives version 40: 2953 bytes at L, 2331 at M, 1663 at Q,
    // 1273 at H.
    try testing.expectEqual(@as(usize, 2953), capacity(.l));
    try testing.expectEqual(@as(usize, 2331), capacity(.m));
    try testing.expectEqual(@as(usize, 1663), capacity(.q));
    try testing.expectEqual(@as(usize, 1273), capacity(.h));
}

test "the encoding is said only for UTF-8 text" {
    try testing.expect(!needsEci("hello"));
    try testing.expect(needsEci("contrase\u{f1}a"));
    try testing.expect(needsEci("\u{65e5}\u{672c}\u{8a9e}"));
    // Not UTF-8: bytes (a blob, a raw key), not text to be shown as written.
    try testing.expect(!needsEci("\xff\xfe"));
    try testing.expect(!needsEci("\xc3"));
}

test "the smallest version that holds it" {
    try testing.expectEqual(@as(?u8, 1), smallestVersion(17 * 8, .l));
    try testing.expectEqual(@as(?u8, 2), smallestVersion(18 * 8, .l));
    try testing.expectEqual(@as(?u8, null), smallestVersion(2954 * 8, .l));
    // An ECI marker costs twelve bits: one byte less fits version 1.
    try testing.expectEqual(@as(?u8, 1), smallestVersion(17 * 8, .l));
    try testing.expectEqual(@as(?u8, 2), smallestVersion(17 * 8 + 12, .l));
}

test "a version 1 symbol is the reference's" {
    const m = try encodeMask("hello", .l, 0);
    try testing.expectEqual(@as(u8, 1), m.version);
    try testing.expectEqual(@as(u8, 21), m.size);
    const want =
        \\#######..#.##.#######
        \\#.....#..###..#.....#
        \\#.###.#.##.##.#.###.#
        \\#.###.#..#.#..#.###.#
        \\#.###.#...#.#.#.###.#
        \\#.....#.....#.#.....#
        \\#######.#.#.#.#######
        \\........##.##........
        \\###.########.##...#..
        \\.#####.###....#....##
        \\.######.#...#...#####
        \\..##..........#....#.
        \\....#.##.##.#.#.#....
        \\........##.#.#.#..###
        \\#######.####.###..###
        \\#.....#.######.##....
        \\#.###.#.####.###...##
        \\#.###.#...#...##..##.
        \\#.###.#.###.#...#.#.#
        \\#.....#.##....#.#..#.
        \\#######.#.#.#.##...##
    ;
    var row: usize = 0;
    var lines = std.mem.splitScalar(u8, want, '\n');
    while (lines.next()) |line| : (row += 1) {
        try testing.expectEqual(m.size, line.len);
        for (0..m.size) |x| try testing.expectEqual(line[x] == '#', m.dark(x, row));
    }
    try testing.expectEqual(@as(usize, 21), row);
}

test "bigger symbols hash as the reference's" {
    const long = "The quick brown fox jumps over the lazy dog. 0123456789 " ++
        "The quick brown fox jumps over the lazy dog. 0123456789 " ++
        "The quick brown fox jumps over the lazy dog. 0123456789 " ++
        "The quick brown fox jumps over the lazy dog. 0123456789 " ++
        "The quick brown fox jumps over the lazy dog. 0123456789 " ++
        "The quick brown fox jumps over the lazy dog. 0123456789";
    const Case = struct { text: []const u8, level: Level, mask: u3, want: []const u8 };
    const cases = [_]Case{
        .{ .text = "hello", .level = .h, .mask = 5, .want = "1777778b7f5782fd7b3a07b5e50d3ad606ef432e9b4fe8408f53ac86286a2b9b" },
        .{ .text = "https://example.com/a?b=c", .level = .m, .mask = 3, .want = "fd33b708caea2b7a9bd7877924364f3309a6d3b5b05d756222917a3bbc1afd7a" },
        .{ .text = "otpauth://totp/Example:alice@example.com?secret=JBSWY3DPEHPK3PXP&issuer=Example", .level = .m, .mask = 2, .want = "c188e8308f262504ac306d791237a96ef2d6cd522c0d3f48437207653b0febaa" },
        .{ .text = long, .level = .q, .mask = 7, .want = "5a1068a10a915476ef28c9ff5788949f5853bfa53d2d774e384f569c01b47739" },
    };
    for (cases) |cs| {
        const m = try encodeMask(cs.text, cs.level, cs.mask);
        var hasher = std.crypto.hash.sha2.Sha256.init(.{});
        var byte: [1]u8 = undefined;
        for (0..m.size) |y| {
            for (0..m.size) |x| {
                byte[0] = @intFromBool(m.dark(x, y));
                hasher.update(&byte);
            }
        }
        var got: [32]u8 = undefined;
        hasher.final(&got);
        try testing.expectEqualStrings(cs.want, &std.fmt.bytesToHex(got, .lower));
    }
}

test "the mask is the one that scores least" {
    const m = try encode("hello", .l);
    var best: usize = std.math.maxInt(usize);
    for (0..8) |mask| {
        const x = try encodeMask("hello", .l, @intCast(mask));
        best = @min(best, penalty(&x));
    }
    try testing.expectEqual(best, penalty(&m));
}

test "a non-ASCII text is ECI 26" {
    // The reference encoder has no ECI, so this is not its hash: the symbol
    // was decoded by zbarimg back to "contraseña QR" as UTF-8, and this
    // pins it.
    const m = try encode("contraseña QR", .m);
    try testing.expectEqual(@as(u8, 2), m.version);
    var hasher = std.crypto.hash.sha2.Sha256.init(.{});
    var byte: [1]u8 = undefined;
    for (0..m.size) |y| {
        for (0..m.size) |x| {
            byte[0] = @intFromBool(m.dark(x, y));
            hasher.update(&byte);
        }
    }
    var got: [32]u8 = undefined;
    hasher.final(&got);
    try testing.expectEqualStrings("72939600dedfc844e5ef63e333b359c6640e8900a42b0edfe1bb2d5f3944b46b", &std.fmt.bytesToHex(got, .lower));
}
