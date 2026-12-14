//! A row of stars: a value out of `max`, set by a click.
const ui = @import("../ui/ui.zig");

pub const Options = struct {
    max: usize = 5,
    size: f32 = 18,
};

/// Draws `max` stars, the first `value.*` filled; a click on one sets the
/// value to it. True when it changed.
pub fn rating(c: *ui.Context, value: *usize, opts: Options) bool {
    const th = c.theme;
    var changed = false;
    const row = ui.div(c).row().gap(2).itemsCenter();
    defer row.end();
    for (0..opts.max) |i| {
        const lit = i < value.*;
        const star = ui.div(c).control().p(2).rounded(4);
        defer star.end();
        ui.icon(c, if (lit) "star.fill" else "star", .{ .size = opts.size, .color = if (lit) th.warning orelse th.accent else th.muted });
        if (star.clicked()) {
            value.* = i + 1;
            changed = true;
        }
    }
    if (changed) c.changed = true;
    return changed;
}
