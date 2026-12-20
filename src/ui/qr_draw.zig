//! The QR widget: a text as modules, merged into boxes.
const std = @import("std");
const types = @import("types.zig");
const Context = @import("context.zig").Context;
const code = @import("qr.zig");

pub const Options = struct {
    /// The side of the symbol drawn, quiet zone included.
    size: f32 = 160,
    level: code.Level = .m,
    /// The dark modules' color. Black by default: a QR is read dark on
    /// light, whatever the app's theme, so a dark theme does not turn it
    /// pale on dark.
    color: ?types.Color = null,
    /// What is under them: white by default, for the same reason.
    background: ?types.Color = null,
    /// Modules of margin, as the spec asks (four).
    quiet: u8 = 4,
};

/// Draws `text` as a QR code, its quiet zone included, in `opts.size` points.
/// False when it doesn't fit one symbol: `code.capacity` says how much does
/// (a longer secret wants several symbols, or another way).
pub fn qr(c: *Context, text: []const u8, opts: Options) bool {
    const m = code.encode(text, opts.level) catch return false;
    draw(c, &m, opts);
    return true;
}

/// Draws a symbol already encoded: keep the `Matrix` to redraw without
/// encoding it again (a widget's state is too small for one).
pub fn draw(c: *Context, m: *const code.Matrix, opts: Options) void {
    const n = m.size + 2 * @as(usize, opts.quiet);
    // Whole points a module where it can: a hairline module is no module.
    const scale: f32 = @max(1, @floor(opts.size / @as(f32, @floatFromInt(n))));
    const side = scale * @as(f32, @floatFromInt(n));
    _ = c.open(.{
        .width = .{ .px = side },
        .height = .{ .px = side },
        .background = opts.background orelse types.Color.white,
    }, null);
    defer c.end();
    const color = opts.color orelse types.Color.black;

    // A row's runs of dark modules, as boxes; where the next row has the
    // same run, the box grows instead of a new one.
    const Run = struct { x: usize, w: usize, top: usize };
    const max_runs = code.max_size / 2 + 1;
    var prev: [max_runs]Run = undefined;
    var prev_len: usize = 0;
    var cur: [max_runs]Run = undefined;
    var y: usize = 0;
    while (y <= m.size) : (y += 1) {
        var cur_len: usize = 0;
        if (y < m.size) {
            var x: usize = 0;
            while (x < m.size) {
                if (!m.dark(x, y)) {
                    x += 1;
                    continue;
                }
                const from = x;
                while (x < m.size and m.dark(x, y)) x += 1;
                // Continued from above: the same box, taller.
                var top = y;
                for (prev[0..prev_len]) |o| {
                    if (o.x == from and o.w == x - from) {
                        top = o.top;
                        break;
                    }
                }
                cur[cur_len] = .{ .x = from, .w = x - from, .top = top };
                cur_len += 1;
            }
        }
        for (prev[0..prev_len]) |o| {
            var goes_on = false;
            for (cur[0..cur_len]) |k| {
                if (k.x == o.x and k.w == o.w) goes_on = true;
            }
            if (goes_on) continue;
            box(c, o.x, o.top, o.w, y - o.top, scale, opts.quiet, color);
        }
        @memcpy(prev[0..cur_len], cur[0..cur_len]);
        prev_len = cur_len;
    }
}

fn box(c: *Context, x: usize, y: usize, w: usize, h: usize, scale: f32, quiet: u8, color: types.Color) void {
    _ = c.leaf(.{
        .absolute = true,
        .offset = .{
            .x = @as(f32, @floatFromInt(x + quiet)) * scale,
            .y = @as(f32, @floatFromInt(y + quiet)) * scale,
        },
        .width = .{ .px = @as(f32, @floatFromInt(w)) * scale },
        .height = .{ .px = @as(f32, @floatFromInt(h)) * scale },
        .background = color,
    }, .none, null);
}

const testing = std.testing;
const Tester = @import("tester.zig").Tester;

test "a QR draws its dark modules as merged boxes" {
    const View = struct {
        fn view(_: *@This(), c: *Context) void {
            _ = qr(c, "hello", .{ .size = 84, .level = .l });
        }
    };
    var v: View = .{};
    var t: Tester = undefined;
    try t.init(testing.allocator, .init(&v, View.view), .{});
    defer t.deinit();
    t.settle(1);
    const m = try code.encode("hello", .l);
    var dark: usize = 0;
    for (0..m.size) |y| {
        for (0..m.size) |x| dark += @intFromBool(m.dark(x, y));
    }
    const n: usize = m.size + 8;
    const scale: f32 = @max(1, @floor(84 / @as(f32, @floatFromInt(n))));
    var area: f32 = 0;
    var boxes: usize = 0;
    for (t.ctx.nodes.items[1..]) |node| {
        if (node.style.background == null) continue;
        boxes += 1;
        area += node.rect.w * node.rect.h;
    }
    // The sheet, and each dark module covered exactly once.
    try testing.expectApproxEqAbs(@as(f32, @floatFromInt(n * n)) * scale * scale, area - @as(f32, @floatFromInt(dark)) * scale * scale, 0.01);
    // Merged into rectangles, not one box a module.
    try testing.expect(boxes - 1 < dark);
}
