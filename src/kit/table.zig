//! A data table: a header of columns, rows of cells, the chosen row and the
//! sort a header click asks for. The app owns the rows and sorts them. Each
//! column's width is worked out once for the whole table, so the header and
//! every row share exactly the same edges.
const std = @import("std");
const ui = @import("../ui/ui.zig");
const types = @import("../ui/types.zig");

/// A row's cells, one string each, in the columns' order.
pub const Row = []const []const u8;

pub const Align = enum { start, end };

pub const Column = struct {
    title: []const u8,
    /// A fixed width, `.fill` to share what is left equally with the other
    /// filling columns, or `.auto` for as wide as its widest cell.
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

const header_style: types.TextStyle = .{ .size = 12, .weight = .semibold, .truncate = .ellipsis };
const cell_style: types.TextStyle = .{ .size = 12.5, .truncate = .ellipsis };

/// Draws the table: a header, then the rows. True when a click changed
/// `selected` or `sort`.
pub fn table(c: *ui.Context, opts: Options) bool {
    const th = c.theme;
    const widths = columnWidths(c, opts);
    var changed = false;
    // Inset by the border's width, so a row's background stops inside it.
    const root = ui.div(c).column().wFull().border(th.border).rounded(8).p(1).clip();
    defer root.end();
    {
        const head = ui.div(c).row().wFull().h(32).itemsCenter().px(10).gap(10).bg(th.surface);
        defer head.end();
        for (opts.columns, 0..) |col, i| {
            const sorted = if (opts.sort) |s| s.column == i else false;
            var cell = ui.div(c).row().itemsCenter().gap(4);
            if (opts.sort != null) cell = cell.control();
            const sized = sizeCell(cell, widthAt(widths, i));
            defer sized.end();
            if (col.alignment == .end) ui.spacer(c);
            ui.text(c, col.title, .{ .size = 12, .weight = .semibold, .color = if (sorted) th.text else th.muted, .truncate = .ellipsis });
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
            const cell = sizeCell(ui.div(c).row().itemsCenter(), widthAt(widths, ci));
            defer cell.end();
            if (col.alignment == .end) ui.spacer(c);
            ui.text(c, if (ci < cells.len) cells[ci] else "", .{ .size = 12.5, .truncate = .ellipsis });
        }
        if (opts.selected != null and row.clicked()) {
            opts.selected.?.* = ri;
            changed = true;
        }
    }
    return changed;
}

/// How wide one column is, the same in the header and in every row: a fixed
/// width, a share of the leftover, or the widest thing the column holds.
const Resolved = union(enum) { px: f32, fill };

fn columnWidths(c: *ui.Context, opts: Options) []const Resolved {
    const widths = c.alloc().alloc(Resolved, opts.columns.len) catch return &.{};
    for (opts.columns, 0..) |col, i| {
        widths[i] = switch (col.width) {
            .px => |v| .{ .px = v },
            .fill => .fill,
            .auto => .{ .px = autoWidth(c, opts, i) },
        };
    }
    return widths;
}

fn widthAt(widths: []const Resolved, i: usize) Resolved {
    return if (i < widths.len) widths[i] else .fill;
}

/// The widest cell of column `i`, its title included (and room for the sort
/// arrow when the table sorts).
fn autoWidth(c: *ui.Context, opts: Options, i: usize) f32 {
    var w = @ceil(c.text.width(opts.columns[i].title, header_style));
    if (opts.sort != null) w += 14;
    for (opts.rows) |cells| {
        if (i < cells.len) w = @max(w, @ceil(c.text.width(cells[i], cell_style)));
    }
    return w;
}

/// `d` sized as the column's resolved width asks. A filling column takes
/// `.fill` (a share of the leftover from zero), never a grown content
/// width: shares are equal, so the column edges stay put from row to row.
fn sizeCell(d: ui.Div, res: Resolved) ui.Div {
    return switch (res) {
        .px => |v| d.w(v),
        .fill => d.wFull(),
    };
}
