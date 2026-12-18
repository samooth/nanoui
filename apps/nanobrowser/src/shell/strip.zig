//! The row across the top: the traffic lights, the tabs, a plus, and at the far
//! end back, forward and reload. Tabs keep a fixed width so the cross always
//! lands in the same place; with too many they narrow, then show only their mark.
const std = @import("std");
const nanoui = @import("nanoui");
const ui = nanoui.ui;
const theme = @import("theme.zig");
const m = theme.metrics;
const Tab = @import("tab.zig").Tab;

/// Fingers, not a pointer: bigger doors, a taller tab, and the address
/// field on one tap of the row.
pub const touch = @import("builtin").abi.isAndroid();
const door: f32 = if (touch) 44 else 26;
/// No traffic lights to keep clear of where the window has none.
const left: f32 = if (touch) 10 else m.lights;
const helm: f32 = if (touch) 3 * door + 2 * 2 + 8 else m.helm;
const plus: f32 = if (touch) door else m.plus;

pub const Action = union(enum) {
    none,
    select: usize,
    close: usize,
    new_tab,
    back,
    forward,
    reload,
    /// The hamburger: what this app can do to the tab.
    menu,
    /// A double click on the tab's title or on the row: the address field.
    address,
};

fn tabSpan(room: f32, n: usize) f32 {
    const count: f32 = @floatFromInt(@max(n, 1));
    const each = (room - (count - 1) * m.tab_gap) / count;
    return std.math.clamp(each, m.tab_min, m.tab_width);
}

/// The strip's height: the tabs row, and on touch screens the address
/// pill under it.
pub fn height() f32 {
    return if (touch) m.strip + m.address_row else m.strip;
}

/// Draws the strip across the window's width.
pub fn view(c: *ui.Context, tabs: []const *Tab, current: usize, menu_open: bool, row_id: *?u64) Action {
    const p = theme.of(c);
    var action: Action = .none;
    const room = c.size.w - left - plus - helm - 24;
    const span = tabSpan(room, tabs.len);
    _ = c.open(.{
        .direction = .column,
        .width = .fill,
        .height = .{ .px = height() },
        .background = if (touch) p.wash else p.ground,
        .window_drag = true,
    }, "strip");
    defer c.end();
    c.title_bar_height = m.strip;
    _ = c.open(.{
        .direction = .row,
        .width = .fill,
        .height = .{ .px = m.strip },
        .padding = .{ .left = left, .right = 12 },
        .gap = m.tab_gap,
        .align_items = .center,
    }, "tabs");
    const row = c.interact(c.stack.items[c.stack.items.len - 1], .{});
    row_id.* = row.id;
    if (row.double_clicked or (touch and row.clicked)) action = .address;
    for (tabs, 0..) |t, i| {
        c.next_key_int = @intFromPtr(t);
        const a = tab(c, t, i == current, span);
        if (a == .select) action = .{ .select = i };
        if (a == .close) action = .{ .close = i };
    }
    if (square(c, "plus", 10, false, "New Tab")) action = .new_tab;
    ui.spacer(c);
    const live = if (current < tabs.len) tabs[current] else null;
    if (square(c, "chevron.left", 13, live == null or !live.?.canGoBack(), "Back")) action = .back;
    if (square(c, "chevron.right", 13, live == null or !live.?.canGoForward(), "Forward")) action = .forward;
    if (square(c, if (live != null and live.?.loading()) "xmark" else "arrow.clockwise", 12, live == null or live.?.isEmpty(), "Reload")) action = .reload;
    // The row ends here: the address pill is a row of its own, under it.
    c.end();
    if (touch) {
        if (address(c, if (live) |t| t.url() else "", menu_open)) |a| action = a;
    }
    return action;
}

/// The address pill (what the page is, and a tap to go somewhere else) and
/// the hamburger at its right.
fn address(c: *ui.Context, url: []const u8, menu_open: bool) ?Action {
    var out: ?Action = null;
    const p = theme.of(c);
    _ = c.open(.{
        .direction = .row,
        .width = .fill,
        .height = .{ .px = m.address_row },
        .padding = .{ .left = 10, .right = 8, .bottom = 8 },
        .gap = 6,
        .align_items = .center,
    }, "address row");
    defer c.end();
    const i = c.open(.{
        .direction = .row,
        .grow = 1,
        .height = .{ .px = 32 },
        .radius = 16,
        .background = p.ground,
        // A field on the strip's wash: its edge is what says it is one.
        .border = p.faint,
        .padding = .{ .left = 12, .right = 14 },
        .gap = 8,
        .align_items = .center,
        .clip = true,
        .control = true,
    }, "address");
    const it = c.interact(i, .{});
    if (it.clicked) {
        c.changed = true;
        out = .address;
    }
    ui.icon(c, "magnifyingglass", .{ .size = 12, .frame = 14, .color = p.muted });
    // Empty, it says what it is for; a page's address speaks for itself.
    const empty = url.len == 0;
    _ = c.leaf(.{ .grow = 1, .clip = true }, .{ .text = .{
        .str = if (empty) "Search or enter address" else url,
        .style = .{ .size = 13, .truncate = .fade, .fade_width = 20 },
        .color = if (empty) p.muted else p.ink,
    } }, null);
    // The pill ends here: the hamburger is beside it, not inside it.
    c.end();
    if (hamburger(c, menu_open)) {
        c.changed = true;
        out = .menu;
    }
    return out;
}

const TabAction = enum { none, select, close };

fn tab(c: *ui.Context, t: *Tab, live: bool, span: f32) TabAction {
    const p = theme.of(c);
    var result: TabAction = .none;
    const i = c.open(.{
        .direction = .row,
        .width = .{ .px = span },
        .height = .{ .px = if (touch) 38 else 28 },
        .padding = .{ .left = if (span < m.tab_titled) 0 else 11, .right = if (span < m.tab_titled) 0 else 7 },
        .gap = if (touch) 10 else 7,
        .radius = m.tab_radius,
        .align_items = .center,
        .justify = if (span < m.tab_titled) .center else .start,
        .control = true,
    }, null);
    defer c.end();
    const it = c.interact(i, .{});
    const hover = c.animate(it.id, 0, if (it.hovered) 1 else 0, 20);
    const n = c.node(i);
    n.style.background = if (live) (if (touch) p.ground else p.wash) else p.hover.alpha(hover);
    if (it.clicked) result = .select;
    if (t.loading()) {
        ui.icon(c, "circle.dotted", .{ .size = 13, .frame = 16, .color = p.muted });
    } else if (t.renderer.page) |page| {
        if (page.favicon()) |bytes| {
            if (!ui.image(c, .{ .key = page.faviconKey(), .source = .{ .encoded = bytes }, .box = .{ .w = 16, .h = 16 }, .radius = 3 }))
                ui.icon(c, "globe", .{ .size = 13, .frame = 16, .color = p.muted });
        } else ui.icon(c, "globe", .{ .size = 13, .frame = 16, .color = p.muted });
    } else ui.icon(c, "globe", .{ .size = 13, .frame = 16, .color = p.muted });
    if (span >= m.tab_titled) {
        _ = c.leaf(.{ .grow = 1, .clip = true }, .{ .text = .{
            .str = t.title(),
            .style = .{ .size = if (touch) 14 else 12.5, .weight = if (live) .medium else .regular, .truncate = .fade, .fade_width = 16 },
            .color = if (live) p.ink else p.muted,
        } }, null);
        const show = it.hovered or live;
        if (show) {
            const cross: f32 = if (touch) 22 else 15;
            const x = ui.pressable(c, .{ .width = .{ .px = cross }, .height = .{ .px = cross }, .radius = 4, .align_items = .center, .justify = .center }, p.faint.alpha(0.5));
            defer c.end();
            ui.icon(c, "xmark", .{ .size = if (touch) 12 else 8, .weight = .semibold, .color = p.muted });
            if (x.clicked) result = .close;
        }
    }
    return result;
}

/// A small door in the row: an icon on a square that lights under the pointer.
fn square(c: *ui.Context, icon: []const u8, size: f32, off: bool, _: []const u8) bool {
    const p = theme.of(c);
    const i = c.open(.{
        .width = .{ .px = door },
        .height = .{ .px = door },
        .radius = m.tab_radius,
        .align_items = .center,
        .justify = .center,
        .control = true,
        .opacity = if (off) 0.4 else 1,
    }, null);
    defer c.end();
    const it = c.interact(i, .{});
    const hover = c.animate(it.id, 0, if (it.hovered and !off) 1 else 0, 20);
    c.node(i).style.background = p.hover.alpha(hover);
    ui.icon(c, icon, .{ .size = if (touch) size + 3 else size, .weight = .medium, .color = if (touch) p.ink else p.muted });
    if (it.clicked and !off) {
        c.changed = true;
        return true;
    }
    return false;
}

test "tabs narrow to fit, then stop" {
    try std.testing.expectEqual(m.tab_width, tabSpan(1000, 2));
    try std.testing.expectApproxEqAbs(@as(f32, 98.2), tabSpan(1000, 10), 0.01);
    try std.testing.expectEqual(m.tab_min, tabSpan(1000, 100));
}

/// The menu button: three lines, in a thumb's circle.
fn hamburger(c: *ui.Context, open: bool) bool {
    const p = theme.of(c);
    ui.key(c, "menu");
    const side: f32 = 32;
    const i = c.open(.{
        .width = .{ .px = side },
        .height = .{ .px = side },
        .radius = side / 2,
        .align_items = .center,
        .justify = .center,
        .control = true,
        .background = if (open) p.wash else null,
    }, null);
    defer c.end();
    const it = c.interact(i, .{});
    ui.icon(c, "line.3.horizontal", .{ .size = 14, .color = p.ink });
    return it.clicked;
}
