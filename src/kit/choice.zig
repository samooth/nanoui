//! Choosing: a checkbox, a switch, a slider and a segmented control, each
//! with its label and its disabled state.
const ui = @import("../ui/ui.zig");
const kit = @import("kit.zig");

/// A box and a label; a click on either flips `on`. True when it changed.
pub fn checkbox(c: *ui.Context, label: []const u8, on: *bool, opts: struct { disabled: bool = false }) bool {
    const t = kit.tokens(c);
    const row = ui.div(c).row().gap(8).itemsCenter().control();
    const it = row.interaction();
    if (opts.disabled) c.node(row.index).style.opacity = 0.45;
    defer row.end();
    var changed = false;
    if (it.clicked and !opts.disabled) {
        on.* = !on.*;
        changed = true;
        c.changed = true;
    }
    {
        const box = ui.div(c).w(18).h(18).rounded(4).center().bg(if (on.*) t.primary else t.surface).border(if (on.*) t.primary else t.border);
        defer box.end();
        if (on.*) ui.icon(c, "checkmark", .{ .size = 11, .weight = .bold, .color = t.primary_foreground });
    }
    ui.text(c, label, .{ .size = 13, .color = t.foreground });
    return changed;
}

/// A track with a knob: a click on it or its label flips `on`. True when
/// it changed.
pub fn toggle(c: *ui.Context, label: []const u8, on: *bool, opts: struct { disabled: bool = false }) bool {
    const t = kit.tokens(c);
    const row = ui.div(c).row().gap(8).itemsCenter().control();
    const it = row.interaction();
    if (opts.disabled) c.node(row.index).style.opacity = 0.45;
    defer row.end();
    var changed = false;
    if (it.clicked and !opts.disabled) {
        on.* = !on.*;
        changed = true;
        c.changed = true;
    }
    {
        const track = ui.div(c).row().w(34).h(20).roundedFull().itemsCenter().px(2).bg(if (on.*) t.primary else t.border);
        defer track.end();
        if (on.*) ui.spacer(c);
        _ = c.leaf(.{
            .width = .{ .px = 16 },
            .height = .{ .px = 16 },
            .radius = 8,
            .background = .white,
            .shadow = .{ .color = t.shadow.alpha(0.3), .blur = 2, .y = 1 },
        }, .none, null);
        if (!on.*) ui.spacer(c);
    }
    ui.text(c, label, .{ .size = 13, .color = t.foreground });
    return changed;
}

/// A labelled slider with its number at the right; true while it changes.
/// Disabled, it still draws but never writes `value`.
pub fn slider(c: *ui.Context, label: []const u8, value: *f32, opts: struct { min: f32 = 0, max: f32 = 1, width: f32 = 220, disabled: bool = false }) bool {
    const t = kit.tokens(c);
    const col = ui.div(c).column().gap(6);
    if (opts.disabled) c.node(col.index).style.opacity = 0.45;
    defer col.end();
    {
        const head = ui.div(c).row().w(opts.width).itemsCenter();
        defer head.end();
        ui.text(c, label, .{ .size = 12.5, .color = t.foreground });
        ui.spacer(c);
        ui.text(c, c.print("{d:.1}", .{value.*}), .{ .size = 12, .color = t.muted });
    }
    var shown = value.*;
    const moved = ui.slider(c, &shown, .{ .min = opts.min, .max = opts.max, .width = .{ .px = opts.width }, .label = label });
    const changed = moved and !opts.disabled;
    if (changed) {
        value.* = shown;
        c.changed = true;
    }
    return changed;
}

/// A labelled row of choices, one selected; true when `selected.*`
/// changed. Disabled, it draws the current one and takes nothing.
pub fn segmented(c: *ui.Context, label: []const u8, options: []const []const u8, selected: *usize, opts: struct { disabled: bool = false }) bool {
    const t = kit.tokens(c);
    const row = ui.div(c).row().gap(10).itemsCenter();
    if (opts.disabled) c.node(row.index).style.opacity = 0.45;
    defer row.end();
    ui.text(c, label, .{ .size = 12.5, .color = t.foreground });
    var shown = selected.*;
    const changed = ui.segmented(c, options, &shown);
    if (changed and !opts.disabled) {
        selected.* = shown;
        c.changed = true;
        return true;
    }
    return false;
}
