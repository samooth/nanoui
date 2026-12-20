//! The QR widget: a text as modules, each run of dark ones a box.
const std = @import("std");
const types = @import("types.zig");
const Context = @import("context.zig").Context;
const code = @import("qr.zig");

pub const Options = struct {
    /// The side of the symbol drawn, quiet zone included.
    size: f32 = 160,
    level: code.Level = .m,
    /// The dark modules' color; the light ones are what is under.
    color: ?types.Color = null,
    /// Modules of margin, as the spec asks (four).
    quiet: u8 = 4,
};

/// Draws `text` as a QR code, its quiet zone included, in `opts.size` points.
pub fn qr(c: *Context, text: []const u8, opts: Options) void {
    // Too long for any symbol: nothing to draw.
    const m = code.encode(text, opts.level) catch return;
    const n = m.size + 2 * @as(usize, opts.quiet);
    // Whole points a module where it can: a hairline module is no module.
    const scale: f32 = @max(1, @floor(opts.size / @as(f32, @floatFromInt(n))));
    const side = scale * @as(f32, @floatFromInt(n));
    _ = c.open(.{ .width = .{ .px = side }, .height = .{ .px = side } }, null);
    defer c.end();
    const color = opts.color orelse c.theme.text;
    for (0..m.size) |y| {
        var x: usize = 0;
        while (x < m.size) {
            if (!m.dark(x, y)) {
                x += 1;
                continue;
            }
            const from = x;
            while (x < m.size and m.dark(x, y)) x += 1;
            _ = c.leaf(.{
                .absolute = true,
                .offset = .{
                    .x = @as(f32, @floatFromInt(from + opts.quiet)) * scale,
                    .y = @as(f32, @floatFromInt(y + opts.quiet)) * scale,
                },
                .width = .{ .px = @as(f32, @floatFromInt(x - from)) * scale },
                .height = .{ .px = scale },
                .background = color,
            }, .none, null);
        }
    }
}
