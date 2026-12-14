//! A data table: a header of columns, rows of cells, the chosen row and the
//! sort a header click asks for. The app owns the rows and sorts them.
const std = @import("std");
const ui = @import("../ui/ui.zig");
const types = @import("../ui/types.zig");

/// A row's cells, one string each, in the columns' order.
pub const Row = []const []const u8;

pub const Align = enum { start, end };

pub const Column = struct {
    title: []const u8,
    /// A fixed width, or `.fill` to share what is left.
    width: types.Length = .fill,
    alignment: Align = .start,
};

/// Which column the rows are sorted by, and which way.
pub const Sort = struct { column: usize = 0, descending: bool = false };

pub const Options = struct {
    columns: []const Column,
    rows: []const Row,
    /// The chosen row: a click on a row sets it.
    selected: ?*?usize = null,
    /// Set by a header click: the app sorts its rows by it.
    sort: ?*Sort = null,
    /// Taller than this, the rows scroll (0: never).
    max_height: f32 = 0,
    row_height: f32 = 34,
    striped: bool = true,
};

/// Draws the table: a header, then the rows. True when a click changed
/// `selected` or `sort`.
pub fn table(c: *ui.Context, opts: Options) bool {
    const th = c.theme;
    var changed = false;
    const root = ui.div(c).column().wFull().border(th.border).rounded(8);
    defer root.end();
    {
        const head = ui.div(c).row().wFull().h(32).itemsCenter().px(10).gap(10).bg(th.surface);
        defer head.end();
        for (opts.columns, 0..) |col, i| {
            const sorted = if (opts.sort) |s| s.column == i else false;
            var cell = ui.div(c).row().itemsCenter().gap(4);
            if (opts.sort != null) cell = cell.control();
            const sized = sizeCell(cell, col);
            defer sized.end();
            ui.text(c, col.title, .{ .size = 12, .weight = .semibold, .color = if (sorted) th.text else th.muted });
            if (sorted) ui.icon(c, if (opts.sort.?.descending) "chevron.down" else "chevron.up", .{ .size = 10, .color = th.muted });
            if (opts.sort != null and sized.clicked()) {
                const s = opts.sort.?;
                s.descending = s.column == i and !s.descending;
                s.column = i;
                changed = true;
            }
        }
    }
    ui.div(c).wFull().h(1).bg(th.border).end();
    var body = ui.div(c).column().wFull();
    if (opts.max_height > 0) body = body.maxH(opts.max_height).scrollY();
    defer body.end();
    for (opts.rows, 0..) |cells, ri| {
        const chosen = if (opts.selected) |sel| sel.* == ri else false;
        var row = ui.div(c).row().wFull().h(opts.row_height).itemsCenter().px(10).gap(10).bg(if (chosen)
            th.accent.alpha(0.10)
        else if (opts.striped and ri % 2 == 1)
            th.surface_hover.alpha(0.35)
        else
            th.background);
        if (opts.selected != null) row = row.control().hover(th.surface_hover);
        defer row.end();
        for (opts.columns, 0..) |col, ci| {
            const cell = sizeCell(ui.div(c).row().itemsCenter(), col);
            defer cell.end();
            if (col.alignment == .end) ui.spacer(c);
            ui.text(c, if (ci < cells.len) cells[ci] else "", .{ .size = 12.5 });
        }
        if (opts.selected != null and row.clicked()) {
            opts.selected.?.* = ri;
            changed = true;
        }
    }
    return changed;
}

/// `d` sized as `col` asks.
fn sizeCell(d: ui.Div, col: Column) ui.Div {
    return switch (col.width) {
        .px => |v| d.w(v),
        .fill => d.grow(),
        .auto => d,
    };
}
