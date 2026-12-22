//! The small panels over a page: where to find in it, and the switcher of
//! open tabs. They read and set the browser's state, as its methods did.
const std = @import("std");
const nanoui = @import("nanoui");
const ui = nanoui.ui;
const Browser = @import("browser.zig").Browser;
const switcher_ui = @import("switcher.zig");
const theme = @import("theme.zig");

/// The find bar, under the strip: what is typed goes to the live page.
pub fn findBar(b: *Browser, c: *ui.Context, top: f32) void {
    const p = theme.of(c);
    const t = b.live() orelse return;
    const page = t.renderer.page orelse return;
    _ = c.open(.{
        .absolute = true,
        .fixed = true,
        .offset = .{ .x = c.size.w - 340, .y = top + 10 },
        .width = .{ .px = 320 },
        .direction = .row,
        .gap = 8,
        .padding = .xy(14, 8),
        .radius = 12,
        .align_items = .center,
        .background = p.ground,
        .border = p.hairline,
        .shadow = .{ .color = .{ .a = 0.08 }, .blur = 18, .y = 6 },
        .layer = 1,
    }, "find");
    defer c.end();
    @import("../perf_rules.zig").preFocus(&c.focus, &b.find_wants_focus, c.peekId("find-field"));
    ui.key(c, "find-field");
    const r = ui.textField(c, &b.find_field, .{ .placeholder = "Find on page", .width = .fill, .size = 13, .bare = true, .select_all_on_focus = true, .color = p.ink, .placeholder_color = p.muted });
    if (r.changed) page.findText(b.find_field.text());
    if (r.submitted) {
        page.findStep(1);
        c.changed = true;
    }
    ui.textf(c, .{ .size = 12, .color = p.muted }, "{d}", .{page.findCount()});
}

/// The tabs' switcher, a row of them over the page.
pub fn switcher(c: *ui.Context, b: *Browser, top: f32, h: f32) void {
    const titles = c.alloc().alloc(switcher_ui.Row, b.tabs.items.len) catch return;
    for (b.tabs.items, titles) |t, *row| row.* = .{ .title = t.title(), .url = t.url() };
    if (b.finder.view(c, 0, top, c.size.w, h, titles)) |i| {
        b.current = i;
        c.changed = true;
    }
}
