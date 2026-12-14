//! A paged view: one page at a time, turned by its arrows or its dots.
const std = @import("std");
const ui = @import("../ui/ui.zig");

pub const Options = struct {
    /// The page box's height.
    height: f32 = 160,
    /// Shows the arrows and the dots (false: just the page).
    controls: bool = true,
};

/// Draws page `index` of `count` through `draw`, with arrows and dots that
/// change it. True when it changed.
pub fn carousel(c: *ui.Context, index: *usize, count: usize, draw: *const fn (*ui.Context, usize) void, opts: Options) bool {
    const th = c.theme;
    var changed = false;
    const last = count -| 1;
    if (index.* > last) index.* = last;
    const root = ui.div(c).column().wFull().gap(8).itemsCenter();
    defer root.end();
    {
        const body = ui.div(c).row().wFull().h(opts.height).itemsCenter().gap(8);
        defer body.end();
        if (opts.controls and count > 1 and ui.button(c, "<", .{}).clicked) {
            index.* = if (index.* == 0) last else index.* - 1;
            changed = true;
        }
        const page = ui.div(c).grow().hFull().rounded(10).bg(th.surface).border(th.border).clip();
        defer page.end();
        draw(c, index.*);
        if (opts.controls and count > 1 and ui.button(c, ">", .{}).clicked) {
            index.* = if (index.* == last) 0 else index.* + 1;
            changed = true;
        }
    }
    if (opts.controls and count > 1) {
        const dots = ui.div(c).row().gap(6);
        defer dots.end();
        for (0..count) |i| {
            const d = ui.div(c).w(8).h(8).roundedFull().bg(if (i == index.*) th.accent else th.track).control();
            defer d.end();
            if (d.clicked()) {
                index.* = i;
                changed = true;
            }
        }
    }
    if (changed) c.changed = true;
    return changed;
}
