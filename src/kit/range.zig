//! A range slider: two thumbs on one track, the low and the high end.
const std = @import("std");
const ui = @import("../ui/ui.zig");
const types = @import("../ui/types.zig");

pub const Options = struct {
    min: f32 = 0,
    max: f32 = 1,
    width: types.Length = .fill,
    /// What VoiceOver reads for the pair.
    label: []const u8 = "Range",
};

/// Draws the track with a thumb at `low` and one at `high`; a press moves
/// the nearer one, kept on its side of the other. True when either changed.
pub fn rangeSlider(c: *ui.Context, low: *f32, high: *f32, opts: Options) bool {
    const th = c.theme;
    const knob: f32 = 18;
    const i = c.open(.{ .direction = .row, .width = opts.width, .height = .{ .px = 22 }, .align_items = .center, .control = true }, null);
    defer c.end();
    const it = c.interact(i, .{});
    const span = @max(opts.max - opts.min, 1e-6);
    var lo = std.math.clamp(@min(low.*, high.*), opts.min, opts.max);
    var hi = std.math.clamp(@max(low.*, high.*), opts.min, opts.max);
    var changed = false;
    c.adjustable(i, .{ .label = opts.label, .value = c.print("{d:.1} – {d:.1}", .{ lo, hi }) });
    if (it.a11y_step != 0) {
        const step = @as(f32, @floatFromInt(it.a11y_step)) * span / 10;
        const want_hi = it.a11y_step > 0 and hi < opts.max;
        if (want_hi) {
            hi = std.math.clamp(hi + step, lo, opts.max);
        } else {
            lo = std.math.clamp(lo + step, opts.min, hi);
        }
        changed = true;
    }
    if (it.pressed) if (it.rect) |r| {
        const t = std.math.clamp((c.input.mouse.x - r.x - knob / 2) / @max(1, r.w - knob), 0, 1);
        const v = opts.min + t * span;
        if (@abs(v - lo) <= @abs(v - hi)) {
            lo = @min(v, hi);
        } else {
            hi = @max(v, lo);
        }
        changed = true;
    };
    if (changed) {
        low.* = lo;
        high.* = hi;
        c.changed = true;
    }
    const tl = (lo - opts.min) / span;
    const th_ = (hi - opts.min) / span;
    const hover = c.animate(it.id, 0, if (it.hovered or it.pressed) 1 else 0, 20);
    _ = c.leaf(.{ .grow = tl, .height = .{ .px = 4 }, .radius = 2, .background = th.track }, .none, null);
    _ = c.leaf(.{
        .width = .{ .px = knob },
        .height = .{ .px = knob },
        .radius = knob / 2,
        .background = th.knob,
        .border = th.border.mix(th.accent, hover),
        .shadow = .{ .color = .{ .a = 0.2 + 0.1 * hover }, .blur = 3 + 2 * hover, .y = 1 },
    }, .none, null);
    _ = c.leaf(.{ .grow = th_ - tl, .height = .{ .px = 4 }, .radius = 2, .background = th.accent }, .none, null);
    _ = c.leaf(.{
        .width = .{ .px = knob },
        .height = .{ .px = knob },
        .radius = knob / 2,
        .background = th.knob,
        .border = th.border.mix(th.accent, hover),
        .shadow = .{ .color = .{ .a = 0.2 + 0.1 * hover }, .blur = 3 + 2 * hover, .y = 1 },
    }, .none, null);
    _ = c.leaf(.{ .grow = 1 - th_, .height = .{ .px = 4 }, .radius = 2, .background = th.track }, .none, null);
    return changed;
}
