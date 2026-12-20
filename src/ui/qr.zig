//! QR codes, byte mode: the matrix of a text, every version and level.
//! The widget that draws one is qr_draw.zig.

const std = @import("std");
const tables = @import("qr_tables.zig");

pub const Level = enum(u2) {
    l,
    m,
    q,
    h,

    /// Its two bits in the format information (the spec's own numbering).
    fn formatBits(l: Level) u3 {
        return switch (l) {
            .l => 1,
            .m => 0,
            .q => 3,
            .h => 2,
        };
    }
};

pub const Error = error{TooLong};

pub const max_size = 177;
const max_bits = max_size * max_size;
const Reserved = [max_bits / 8 + 1]u8;

pub const Matrix = struct {
    version: u8,
    size: u8,
    /// One bit a module, row by row: dark where set.
    bits: Reserved = @splat(0),

    pub fn dark(m: *const Matrix, x: usize, y: usize) bool {
        const i = y * m.size + x;
        return m.bits[i / 8] & (@as(u8, 1) << @intCast(i % 8)) != 0;
    }

    fn set(m: *Matrix, x: usize, y: usize, on: bool) void {
        const i = y * m.size + x;
        const bit = @as(u8, 1) << @intCast(i % 8);
        if (on) m.bits[i / 8] |= bit else m.bits[i / 8] &= ~bit;
    }
};

/// The largest a symbol needs, from the tables: data and all codewords.
const largest = blk: {
    var data: usize = 0;
    var total: usize = 0;
    for (tables.blocks) |by_level| {
        for (by_level) |grps| {
            var d: usize = 0;
            var t: usize = 0;
            for (grps) |g| {
                d += g.count * g.data;
                t += g.count * g.total;
            }
            data = @max(data, d);
            total = @max(total, t);
        }
    }
    break :blk .{ .data = data, .total = total };
};

fn groups(version: u8, level: Level) []const tables.Group {
    return tables.blocks[version - 1][@backingInt(level)];
}

/// The most bytes one symbol holds at `level`: version 40, byte mode.
pub fn capacity(level: Level) usize {
    // Version 40's count indicator is 16 bits.
    return (dataCodewords(40, level) * 8 - 4 - 16) / 8;
}

fn dataCodewords(version: u8, level: Level) usize {
    var n: usize = 0;
    for (groups(version, level)) |g| n += g.count * g.data;
    return n;
}

/// The smallest version that holds a mode indicator, `payload` bits after the
/// count indicator, at `level`.
fn smallestVersion(payload: usize, level: Level) ?u8 {
    var v: u8 = 1;
    while (v <= 40) : (v += 1) {
        const count_bits: usize = if (v < 10) 8 else 16;
        if (4 + count_bits + payload <= dataCodewords(v, level) * 8) return v;
    }
    return null;
}

/// The matrix of `text` at `level`, the mask that scores best.
pub fn encode(text: []const u8, level: Level) Error!Matrix {
    const sym = try placed(text, level);
    var best: Matrix = undefined;
    var best_score: usize = std.math.maxInt(usize);
    for (0..8) |mask| {
        var m: Matrix = undefined;
        sym.masked(@intCast(mask), level, &m);
        const score = penalty(&m);
        if (score < best_score) {
            best_score = score;
            best = m;
        }
    }
    return best;
}

/// The matrix of `text` at `level` with `mask`, as the spec names them.
pub fn encodeMask(text: []const u8, level: Level, mask: u3) Error!Matrix {
    const sym = try placed(text, level);
    var m: Matrix = undefined;
    sym.masked(mask, level, &m);
    return m;
}

/// A symbol with its function patterns and its data, unmasked: what each of
/// the eight masks is scored on.
const Symbol = struct {
    m: Matrix,
    reserved: Reserved,

    /// `out` is `s` with `mask` over its data modules, and the format (and
    /// version) information for it: the mask never touches those.
    fn masked(s: *const Symbol, mask: u3, level: Level, out: *Matrix) void {
        out.* = s.m;
        const n: usize = out.size;
        for (0..n) |y| {
            for (0..n) |x| {
                if (isMarked(&s.reserved, out.size, x, y)) continue;
                if (maskedAt(mask, x, y)) out.set(x, y, !out.dark(x, y));
            }
        }
        writeFormat(out, level, mask);
        if (out.version >= 7) writeVersion(out);
    }
};

/// Whether the text's encoding must be said: it is UTF-8 and not ASCII.
/// Bytes that aren't UTF-8 are just bytes (a blob, a key), and are not
/// labelled as text.
pub fn needsEci(text: []const u8) bool {
    for (text) |ch| {
        if (!std.ascii.isAscii(ch)) return std.unicode.utf8ValidateSlice(text);
    }
    return false;
}

fn placed(text: []const u8, level: Level) Error!Symbol {
    // Not ASCII: say the bytes are UTF-8 (ECI 26), twelve bits before the
    // segment, so a reader shows them as written and not as Latin-1.
    const eci = needsEci(text);
    const version = smallestVersion(8 * text.len + (if (eci) @as(usize, 12) else 0), level) orelse return error.TooLong;

    // The data, a bit at a time.
    const data_len = dataCodewords(version, level);
    var data: [largest.data]u8 = @splat(0);
    var bits: usize = 0;
    if (eci) {
        put(&data, &bits, 0b0111, 4);
        put(&data, &bits, 26, 8);
    }
    put(&data, &bits, 0b0100, 4);
    put(&data, &bits, @intCast(text.len), if (version < 10) 8 else 16);
    for (text) |ch| put(&data, &bits, ch, 8);
    // Terminator, to a byte, then the two pad bytes by turns.
    const cap = data_len * 8;
    put(&data, &bits, 0, @intCast(@min(4, cap - bits)));
    bits = (bits + 7) / 8 * 8;
    var pad: u1 = 0;
    while (bits < cap) : (pad +%= 1) {
        put(&data, &bits, if (pad == 0) 0xEC else 0x11, 8);
    }

    // Each block's correction.
    var count: usize = 0;
    for (groups(version, level)) |g| count += g.count;
    var data_starts: [80]usize = undefined;
    var ec_starts: [80]usize = undefined;
    var block_data: [80]u16 = undefined;
    var block_ec: [80]u16 = undefined;
    var data_at: usize = 0;
    var ec_at: usize = 0;
    var max_data: usize = 0;
    var max_ec: usize = 0;
    var i: usize = 0;
    for (groups(version, level)) |g| {
        for (0..g.count) |_| {
            data_starts[i] = data_at;
            block_data[i] = g.data;
            data_at += g.data;
            block_ec[i] = g.total - g.data;
            ec_starts[i] = ec_at;
            ec_at += g.total - g.data;
            max_data = @max(max_data, g.data);
            max_ec = @max(max_ec, block_ec[i]);
            i += 1;
        }
    }
    var ecs: [largest.total]u8 = @splat(0);
    for (0..count) |b| {
        const ec = block_ec[b];
        remainder(data[data_starts[b]..][0..block_data[b]], ec, ecs[ec_starts[b]..][0..ec]);
    }
    // Interleaved: every block's first data byte, then every first correction…
    var stream: [largest.total]u8 = @splat(0);
    var at: usize = 0;
    for (0..max_data) |col| {
        for (0..count) |b| {
            if (col >= block_data[b]) continue;
            stream[at] = data[data_starts[b] + col];
            at += 1;
        }
    }
    for (0..max_ec) |col| {
        for (0..count) |b| {
            if (col >= block_ec[b]) continue;
            stream[at] = ecs[ec_starts[b] + col];
            at += 1;
        }
    }

    var sym: Symbol = .{
        .m = .{ .version = version, .size = version * 4 + 17 },
        .reserved = @splat(0),
    };
    functionPatterns(&sym);
    dataModules(&sym, stream[0..at]);
    return sym;
}

fn put(buf: []u8, at: *usize, value: u32, n: u5) void {
    var left: u5 = n;
    while (left > 0) {
        left -= 1;
        if ((value >> left) & 1 == 1) buf[at.* / 8] |= @as(u8, 1) << @intCast(7 - at.* % 8);
        at.* += 1;
    }
}

// The field QR's Reed-Solomon code lives in: GF(2^8) modulo x^8+x^4+x^3+x^2+1.
const Gf = struct {
    exp: [512]u8,
    log: [256]u8,

    const one: Gf = blk: {
        var e: [512]u8 = @splat(0);
        var l: [256]u8 = @splat(0);
        var x: u16 = 1;
        for (0..255) |i| {
            e[i] = @intCast(x);
            l[x] = @intCast(i);
            x <<= 1;
            if (x & 0x100 != 0) x ^= 0x11D;
        }
        for (255..512) |i| e[i] = e[i - 255];
        break :blk .{ .exp = e, .log = l };
    };

    fn mul(a: u8, b: u8) u8 {
        if (a == 0 or b == 0) return 0;
        return one.exp[@as(usize, one.log[a]) + one.log[b]];
    }
};

/// The error correction codewords of `data`, into `out` (as long as `ec`).
fn remainder(data: []const u8, ec: usize, out: []u8) void {
    // The generator (x - α^0)(x - α^1)…, highest first: its first term is 1.
    var gen: [31]u8 = @splat(0);
    gen[0] = 1;
    var deg: usize = 0;
    for (0..ec) |i| {
        const root = Gf.one.exp[i];
        deg += 1;
        var k: usize = deg;
        while (k > 0) : (k -= 1) gen[k] ^= Gf.mul(gen[k - 1], root);
    }
    @memset(out, 0);
    for (data) |byte| {
        const factor = byte ^ out[0];
        std.mem.copyForwards(u8, out[0 .. ec - 1], out[1..ec]);
        out[ec - 1] = 0;
        for (0..ec) |i| out[i] ^= Gf.mul(gen[i + 1], factor);
    }
}

/// The spec's BCH(15,5) remainder for the format information.
fn formatBch(data: u5) u10 {
    var rem: u11 = data;
    for (0..10) |_| rem = (rem << 1) ^ (@as(u11, @intFromBool(rem & 0x200 != 0)) * 0x537);
    return @intCast(rem & 0x3FF);
}

/// The spec's BCH(18,6) remainder for a version's information.
fn versionBch(version: u6) u12 {
    var rem: u19 = version;
    // G18 is of degree 12: the bit that becomes its first term is bit 11.
    for (0..12) |_| rem = (rem << 1) ^ (@as(u19, @intFromBool(rem & 0x800 != 0)) * 0x1F25);
    return @intCast(rem & 0xFFF);
}

fn marked(res: *Reserved, size: u8, x: usize, y: usize, on: bool) void {
    const i = y * size + x;
    const bit = @as(u8, 1) << @intCast(i % 8);
    if (on) res[i / 8] |= bit else res[i / 8] &= ~bit;
}

fn isMarked(res: *const Reserved, size: u8, x: usize, y: usize) bool {
    const i = y * size + x;
    return res[i / 8] & (@as(u8, 1) << @intCast(i % 8)) != 0;
}

fn functionPatterns(s: *Symbol) void {
    const m = &s.m;
    const reserved = &s.reserved;

    const n: usize = m.size;

    // The three finders: a 7x7 eye, and its separator, one module around.
    const corners = [_][2]isize{ .{ 0, 0 }, .{ @intCast(n - 7), 0 }, .{ 0, @intCast(n - 7) } };
    for (corners) |corner| {
        for (0..9) |dy| {
            for (0..9) |dx| {
                const x = corner[0] - 1 + @as(isize, @intCast(dx));
                const y = corner[1] - 1 + @as(isize, @intCast(dy));
                if (x < 0 or y < 0 or x >= n or y >= n) continue;
                const ux: usize = @intCast(x);
                const uy: usize = @intCast(y);
                marked(reserved, m.size, ux, uy, true);
                if (dx == 0 or dy == 0 or dx == 8 or dy == 8) {
                    m.set(ux, uy, false);
                } else {
                    const d = @max(@abs(@as(isize, @intCast(dx)) - 4), @abs(@as(isize, @intCast(dy)) - 4));
                    m.set(ux, uy, d != 2);
                }
            }
        }
    }

    // Timing: the sixth row and column, dark on even modules.
    for (0..n) |k| {
        if (!isMarked(reserved, m.size, k, 6)) {
            m.set(k, 6, k % 2 == 0);
            marked(reserved, m.size, k, 6, true);
        }
        if (!isMarked(reserved, m.size, 6, k)) {
            m.set(6, k, k % 2 == 0);
            marked(reserved, m.size, 6, k, true);
        }
    }

    // Alignment: a 5x5 ring on each pair of centers, but where a finder is.
    const pos = tables.alignment[m.version - 1];
    for (pos) |cy| {
        for (pos) |cx| {
            if ((cx == 6 and cy == 6) or (cx == 6 and cy == n - 7) or (cx == n - 7 and cy == 6)) continue;
            for (0..5) |dy| {
                for (0..5) |dx| {
                    const x = cx - 2 + dx;
                    const y = cy - 2 + dy;
                    marked(reserved, m.size, x, y, true);
                    const d = @max(@abs(@as(isize, @intCast(dx)) - 2), @abs(@as(isize, @intCast(dy)) - 2));
                    m.set(x, y, d != 1);
                }
            }
        }
    }

    // Room for the format information, the dark module, and the version's.
    for (0..9) |k| {
        if (k == 6) continue;
        marked(reserved, m.size, 8, k, true);
        marked(reserved, m.size, k, 8, true);
    }
    for (0..8) |k| {
        marked(reserved, m.size, n - 1 - k, 8, true);
        marked(reserved, m.size, 8, n - 1 - k, true);
    }
    m.set(8, n - 8, true);
    marked(reserved, m.size, 8, n - 8, true);
    if (m.version >= 7) {
        for (0..6) |k| {
            for (0..3) |j| {
                marked(reserved, m.size, n - 11 + j, k, true);
                marked(reserved, m.size, k, n - 11 + j, true);
            }
        }
    }
}

fn dataModules(s: *Symbol, data: []const u8) void {
    const m = &s.m;
    const reserved = &s.reserved;
    const n: usize = m.size;
    // The data: the zigzag from the bottom right, two columns at a time.
    var i: usize = 0;
    var right: isize = @as(isize, @intCast(n)) - 1;
    while (right >= 1) : (right -= 2) {
        if (right == 6) right = 5;
        for (0..n) |vert| {
            for (0..2) |j| {
                const x: usize = @intCast(right - @as(isize, @intCast(j)));
                const upward = ((right + 1) & 2) == 0;
                const y = if (upward) n - 1 - vert else vert;
                if (isMarked(reserved, m.size, x, y)) continue;
                m.set(x, y, if (i < data.len * 8) data[i / 8] & (@as(u8, 1) << @intCast(7 - i % 8)) != 0 else false);
                i += 1;
            }
        }
    }
}

fn maskedAt(mask: u3, x: usize, y: usize) bool {
    return switch (mask) {
        0 => (x + y) % 2 == 0,
        1 => y % 2 == 0,
        2 => x % 3 == 0,
        3 => (x + y) % 3 == 0,
        4 => (x / 3 + y / 2) % 2 == 0,
        5 => x * y % 2 + x * y % 3 == 0,
        6 => (x * y % 2 + x * y % 3) % 2 == 0,
        else => ((x + y) % 2 + x * y % 3) % 2 == 0,
    };
}

fn writeFormat(m: *Matrix, level: Level, mask: u3) void {
    const n: usize = m.size;
    const data: u5 = @as(u5, level.formatBits()) << 3 | mask;
    const bits: u15 = (@as(u15, data) << 10 | formatBch(data)) ^ 0x5412;
    for (0..15) |i| {
        const on = bits & (@as(u15, 1) << @intCast(i)) != 0;
        if (i < 6) {
            m.set(8, i, on);
        } else if (i < 8) {
            m.set(8, i + 1, on);
        } else if (i == 8) {
            m.set(7, 8, on);
        } else {
            m.set(14 - i, 8, on);
        }
        if (i < 8) {
            m.set(n - 1 - i, 8, on);
        } else {
            m.set(8, n - 15 + i, on);
        }
    }
}

fn writeVersion(m: *Matrix) void {
    const n: usize = m.size;
    const bits: u18 = @as(u18, m.version) << 12 | versionBch(@intCast(m.version));
    for (0..18) |i| {
        const on = bits & (@as(u18, 1) << @intCast(i)) != 0;
        m.set(n - 11 + i % 3, i / 3, on);
        m.set(i / 3, n - 11 + i % 3, on);
    }
}

/// What the spec scores a symbol: runs, blocks, finder look-alikes, balance.
pub fn penalty(m: *const Matrix) usize {
    const p = penaltyParts(m);
    return p[0] + p[1] + p[2] + p[3];
}

/// The four rules apart, for tests.
pub fn penaltyParts(m: *const Matrix) [4]usize {
    const n: usize = m.size;
    var out: [4]usize = @splat(0);
    // 1: runs of five or more of one color, in rows and columns.
    for (0..n) |line| {
        var run: usize = 1;
        for (1..n) |k| {
            if (m.dark(k, line) == m.dark(k - 1, line)) {
                run += 1;
            } else {
                if (run >= 5) out[0] += 3 + run - 5;
                run = 1;
            }
        }
        if (run >= 5) out[0] += 3 + run - 5;
    }
    for (0..n) |line| {
        var run: usize = 1;
        for (1..n) |k| {
            if (m.dark(line, k) == m.dark(line, k - 1)) {
                run += 1;
            } else {
                if (run >= 5) out[0] += 3 + run - 5;
                run = 1;
            }
        }
        if (run >= 5) out[0] += 3 + run - 5;
    }
    // 2: 2x2 blocks of one color.
    for (0..n - 1) |y| {
        for (0..n - 1) |x| {
            const a = m.dark(x, y);
            if (a == m.dark(x + 1, y) and a == m.dark(x, y + 1) and a == m.dark(x + 1, y + 1)) out[1] += 3;
        }
    }
    // 3: a finder's look-alike (1:1:3:1:1), four light modules on one side.
    const pattern = [_]bool{ true, false, true, true, true, false, true };
    for (0..n) |y| {
        for (0..n) |x| {
            for ([_][2]usize{ .{ 1, 0 }, .{ 0, 1 } }) |d| {
                if (x + 6 * d[0] >= n or y + 6 * d[1] >= n) continue;
                var fits = true;
                for (pattern, 0..) |want, k| {
                    if (m.dark(x + k * d[0], y + k * d[1]) != want) fits = false;
                }
                if (!fits) continue;
                // The whole eleven-module window must be in the symbol.
                if (x + 10 * d[0] < n and y + 10 * d[1] < n and light(m, x + 7 * d[0], y + 7 * d[1], d)) out[2] += 40;
                if (x >= 4 * d[0] and y >= 4 * d[1] and light(m, x - 4 * d[0], y - 4 * d[1], d)) out[2] += 40;
            }
        }
    }
    // 4: how far it is from half its modules dark, for each 5%.
    var dark: usize = 0;
    for (0..n) |y| {
        for (0..n) |x| dark += @intFromBool(m.dark(x, y));
    }
    const total = n * n;
    const off = if (dark * 100 > total * 50) dark * 100 - total * 50 else total * 50 - dark * 100;
    out[3] = off / (total * 5) * 10;
    return out;
}

/// Four modules from (`x`, `y`) along `d` are all light (past an edge: light).
fn light(m: *const Matrix, x: usize, y: usize, d: [2]usize) bool {
    for (0..4) |k| {
        const px = x + k * d[0];
        const py = y + k * d[1];
        if (px < m.size and py < m.size and m.dark(px, py)) return false;
    }
    return true;
}

const testing = std.testing;

fn grid(a: std.mem.Allocator, m: *const Matrix) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    for (0..m.size) |y| {
        for (0..m.size) |x| try out.append(a, if (m.dark(x, y)) '#' else '.');
        try out.append(a, '\n');
    }
    return out.toOwnedSlice(a);
}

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
