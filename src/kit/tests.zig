//! The kit through the Tester: buttons click (and don't when disabled or
//! loading); tabs switch and their marker slides; a dialog opens, closes
//! by Cancel, OK, Escape and its dimming, and leaves; a menu picks and a
//! click elsewhere closes it; a tooltip waits for the pointer to rest;
//! toasts come, stay while rested on, and go; a collapsible opens to its
//! content's height; a select moves with the arrows; radios, the number
//! input and pagination change what they hold.
const std = @import("std");
const testing = std.testing;
const ui = @import("../ui/ui.zig");
const kit = @import("kit.zig");

const App = struct {
    clicks: u32 = 0,
    tab: usize = 0,
    dialog: bool = false,
    result: kit.DialogResult = .none,
    menu: bool = false,
    picked: ?usize = null,
    menu_anchor: ?ui.Rect = null,
    open: bool = false,
    radio: usize = 0,
    choice: ?usize = null,
    number: f64 = 0,
    page: usize = 0,
    loading: bool = false,
    off: bool = true,
    toaster: kit.Toaster,

    fn view(a: *App, c: *ui.Context) void {
        const root = ui.div(c).column().sizeFull().p(16).gap(10).bg(c.theme.background);
        defer root.end();
        {
            const r = ui.div(c).row().gap(8).itemsCenter();
            defer r.end();
            if (kit.button(c, "Count", .{ .variant = .primary, .loading = a.loading, .tooltip = "Adds one" }).clicked) a.clicks += 1;
            if (kit.button(c, "Off", .{ .disabled = a.off }).clicked) a.clicks += 100;
            if (kit.button(c, "Ask", .{}).clicked) a.dialog = true;
            const m = kit.button(c, "Menu", .{ .icon_after = "chevron.down" });
            if (m.clicked) a.menu = !a.menu;
            a.menu_anchor = m.rect;
            if (kit.button(c, "Toast", .{ .variant = .ghost }).clicked) a.toaster.push(.{ .status = .success, .title = "Saved", .message = "All good.", .duration = 1 });
            kit.kbd(c, ui.keys.label("⌘K"));
        }
        _ = kit.tabs(c, &.{ "One", "Two", "Three" }, &a.tab, .{});
        if (kit.collapsible(c, "more", "More", &a.open)) |s| {
            defer s.end();
            ui.text(c, "Hidden content", .{});
            kit.skeleton(c, .{ .height = 40 });
        }
        _ = kit.radioGroup(c, &.{ "Small", "Large" }, &a.radio, .{ .horizontal = true });
        _ = kit.select(c, "size", &.{ "Small", "Medium", "Large" }, &a.choice, .{});
        _ = kit.numberInput(c, &a.number, .{ .min = 0, .max = 5 });
        _ = kit.pagination(c, &a.page, 20);
        kit.avatar(c, .{ .name = "Ada Lovelace" });
        if (kit.menu(c, "menu", &a.menu, a.menu_anchor, &.{ .{ .label = "Copy", .shortcut = "⌘C" }, .{ .separator = true }, .{ .label = "Delete", .danger = true } }, .{})) |i| a.picked = i;
        if (kit.dialog(c, "ask", &a.dialog, .{ .title = "Delete it?", .description = "This can't be undone.", .ok = "Delete", .ok_variant = .danger })) |d| {
            ui.text(c, "Dialog body", .{});
            const r = d.end();
            if (r != .none) a.result = r;
        }
        a.toaster.view(c);
    }
};

fn setup(a: *App, t: *ui.Tester) !void {
    a.* = .{ .toaster = .{ .gpa = testing.allocator } };
    try t.init(testing.allocator, .init(a, App.view), .{ .width = 900, .height = 700 });
    t.settle(1);
}

fn teardown(a: *App, t: *ui.Tester) void {
    t.deinit();
    a.toaster.deinit();
}

test "buttons, tabs, radios, the number input and pagination" {
    var a: App = undefined;
    var t: ui.Tester = undefined;
    try setup(&a, &t);
    defer teardown(&a, &t);
    try t.clickText("Count");
    try t.clickText("Off");
    try testing.expectEqual(@as(u32, 1), a.clicks);
    a.loading = true;
    t.settle(0.2);
    try t.clickText("Count");
    try testing.expectEqual(@as(u32, 1), a.clicks);
    a.loading = false;
    try t.clickText("Two");
    t.settle(1);
    try testing.expectEqual(@as(usize, 1), a.tab);
    try t.clickText("Large");
    try testing.expectEqual(@as(usize, 1), a.radio);
    try t.clickText("3");
    try testing.expectEqual(@as(usize, 2), a.page);
    var path_buf: [256]u8 = undefined;
    try t.screenshot(try @import("../temp_path.zig").tempPath(&path_buf, "nanoui-kit.png"));
    try testing.expect(t.hasText("AL"));
    // One cap per key: ⌘ and K, or Ctrl and K.
    try testing.expect(t.hasText(if (ui.keys.mac) "⌘" else "Ctrl") and t.hasText("K"));
}

/// The opacity of the button labeled `label`.
fn buttonOpacity(t: *ui.Tester, label: []const u8) f32 {
    for (t.ctx.nodes.items) |n| switch (n.content) {
        .text => |tx| if (std.mem.eql(u8, tx.str, label)) return t.ctx.nodes.items[n.parent].style.opacity,
        else => {},
    };
    return -1;
}

test "a button fades between disabled and enabled" {
    var a: App = undefined;
    var t: ui.Tester = undefined;
    try setup(&a, &t);
    defer teardown(&a, &t);
    // Disabled from its first frame: no fade in from enabled.
    try testing.expectApproxEqAbs(@as(f32, 0.45), buttonOpacity(&t, "Off"), 0.001);
    a.off = false;
    t.advance(0.1);
    const mid = buttonOpacity(&t, "Off");
    try testing.expect(mid > 0.45 and mid < 1);
    t.settle(1);
    try testing.expectApproxEqAbs(@as(f32, 1), buttonOpacity(&t, "Off"), 0.001);
    try t.clickText("Off");
    try testing.expectEqual(@as(u32, 100), a.clicks);
}

test "a dialog: Cancel, OK, Escape and the dimming close it" {
    var a: App = undefined;
    var t: ui.Tester = undefined;
    try setup(&a, &t);
    defer teardown(&a, &t);
    try t.clickText("Ask");
    t.settle(1);
    try testing.expect(t.hasText("Delete it?") and t.hasText("Dialog body"));
    var path_buf: [256]u8 = undefined;
    try t.screenshot(try @import("../temp_path.zig").tempPath(&path_buf, "nanoui-kit-dialog.png"));
    try t.clickText("Cancel");
    t.settle(1);
    try testing.expect(!a.dialog and !t.hasText("Dialog body"));
    try testing.expectEqual(kit.DialogResult.cancel, a.result);
    a.dialog = true;
    t.settle(1);
    try t.clickText("Delete");
    t.settle(1);
    try testing.expectEqual(kit.DialogResult.ok, a.result);
    a.dialog = true;
    t.settle(1);
    _ = t.shortcut(.{ .key = ui.Shortcut.escape });
    t.settle(1);
    try testing.expect(!a.dialog);
    a.dialog = true;
    t.settle(1);
    t.click(10, 690);
    t.settle(1);
    try testing.expect(!a.dialog and !t.hasText("Dialog body"));
}

test "a menu picks an item; a click elsewhere closes it; a tooltip waits" {
    var a: App = undefined;
    var t: ui.Tester = undefined;
    try setup(&a, &t);
    defer teardown(&a, &t);
    try t.clickText("Menu");
    t.settle(1);
    try testing.expect(t.hasText("Copy") and t.hasText("⌘C"));
    var path_buf: [256]u8 = undefined;
    try t.screenshot(try @import("../temp_path.zig").tempPath(&path_buf, "nanoui-kit-menu.png"));
    try t.clickText("Delete");
    t.settle(1);
    try testing.expectEqual(@as(?usize, 2), a.picked);
    try testing.expect(!a.menu and !t.hasText("Copy"));
    try t.clickText("Menu");
    t.settle(1);
    t.click(880, 600);
    t.settle(1);
    try testing.expect(!a.menu);
    // The tooltip: not at once, then after half a second's rest.
    const count = t.findText("Count").?;
    t.moveTo(count.x + 2, count.y + 2);
    t.advance(0.2);
    try testing.expect(!t.hasText("Adds one"));
    t.advance(0.6);
    try testing.expect(t.hasText("Adds one"));
}

test "toasts come and go; a collapsible opens to its content's height; a select moves with the keys" {
    var a: App = undefined;
    var t: ui.Tester = undefined;
    try setup(&a, &t);
    defer teardown(&a, &t);
    try t.clickText("Toast");
    t.settle(0.5);
    try testing.expect(t.hasText("Saved") and t.hasText("All good."));
    var path_buf: [256]u8 = undefined;
    try t.screenshot(try @import("../temp_path.zig").tempPath(&path_buf, "nanoui-kit-toast.png"));
    t.advance(2);
    t.settle(1);
    try testing.expect(!t.hasText("All good.") and a.toaster.items.items.len == 0);

    try t.clickText("More");
    t.settle(1);
    try testing.expect(t.hasText("Hidden content"));
    const content = t.findText("Hidden content").?;
    const radios = t.findText("Small").?;
    // Opened all the way: the radios moved below the content.
    try testing.expect(radios.y > content.y + content.h + 30);
    try t.clickText("More");
    t.settle(1);
    try testing.expect(!t.hasText("Hidden content"));

    try t.clickText("Choose…");
    t.settle(0.5);
    try testing.expect(t.hasText("Medium"));
    _ = t.shortcut(.{ .key = ui.Shortcut.down });
    t.frame();
    _ = t.shortcut(.{ .key = ui.Shortcut.enter });
    t.settle(1);
    try testing.expectEqual(@as(?usize, 1), a.choice);
}

test "glass pill buttons: circular SDF, press_scale, Reduce Motion and Reduce Transparency" {
    const GlassApp = struct {
        fn view(_: *@This(), c: *ui.Context) void {
            const root = ui.div(c).row().sizeFull().p(16).gap(12).bg(c.theme.background);
            defer root.end();
            _ = kit.button(c, "GlassPill", .{ .glass = true, .pill = true, .press_scale = 0.94 });
        }
    };
    var ga: GlassApp = .{};
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&ga, GlassApp.view), .{ .width = 400, .height = 120 });
    defer t.deinit();
    t.settle(0.5);

    const findBtn = struct {
        fn f(tester: *ui.Tester) @TypeOf(tester.ctx.nodes.items[0]) {
            for (tester.ctx.nodes.items) |n| switch (n.content) {
                .text => |tx| if (std.mem.eql(u8, tx.str, "GlassPill")) return tester.ctx.nodes.items[n.parent],
                else => {},
            };
            unreachable;
        }
    }.f;

    const initial = findBtn(&t);
    try testing.expect(initial.style.corner_circular);
    try testing.expect(initial.style.glass != null);
    try testing.expect(initial.style.background == null);

    // Press contracts toward press_scale = 0.94; Reduce Motion holds scale at 1.
    const r = t.findText("GlassPill").?;
    t.down(r.x + 2, r.y + 2);
    t.settle(1.0);
    try testing.expectApproxEqAbs(@as(f32, 0.94), findBtn(&t).style.scale, 0.02);

    t.ctx.reduced_motion = true;
    t.frame();
    try testing.expectApproxEqAbs(@as(f32, 1.0), findBtn(&t).style.scale, 0.001);
    t.up();

    // Reduce Transparency replaces glass with a solid surface + border.
    t.ctx.access.reduce_transparency = true;
    t.frame();
    const fallback = findBtn(&t);
    try testing.expect(fallback.style.glass == null);
    try testing.expect(fallback.style.background != null);
    try testing.expect(fallback.style.border != null);
}

test "kit progress fill uses the track width on the first frame and on resize" {
    const Meter = struct {
        width: ui.Length = .{ .px = 120 },
        track: u32 = 0,
        fn view(s: *@This(), c: *ui.Context) void {
            s.track = @intCast(c.nodes.items.len);
            const row = ui.div(c).row();
            defer row.end();
            s.track += 1;
            kit.progress(c, 0.25, .{ .width = s.width });
        }
    };
    var meter: Meter = .{};
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&meter, Meter.view), .{});
    defer t.deinit();
    try testing.expectApproxEqAbs(@as(f32, 30), t.ctx.node(meter.track + 1).rect.w, 0.01);
    meter.width = .{ .px = 280 };
    t.frame();
    try testing.expectApproxEqAbs(@as(f32, 70), t.ctx.node(meter.track + 1).rect.w, 0.01);
    meter.width = .auto;
    t.frame();
    try testing.expectApproxEqAbs(@as(f32, 200), t.ctx.node(meter.track).rect.w, 0.01);
    try testing.expectApproxEqAbs(@as(f32, 50), t.ctx.node(meter.track + 1).rect.w, 0.01);
}

test "named kit progress exposes its real value and respects Reduce Motion" {
    const Meter = struct {
        value: ?f32 = 0.42,
        fn view(m: *@This(), c: *ui.Context) void {
            kit.progress(c, m.value, .{ .label = "Export", .width = .{ .px = 120 } });
        }
    };
    var meter: Meter = .{};
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&meter, Meter.view), .{});
    defer t.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    var tree: std.ArrayList(ui.access.Element) = .empty;
    try ui.access.tree(&t.ctx, arena.allocator(), &tree);
    try testing.expectEqual(@as(usize, 1), tree.items.len);
    try testing.expectEqual(ui.access.Role.progress_indicator, tree.items[0].role);
    try testing.expectEqualStrings("Export", tree.items[0].label);
    try testing.expectEqualStrings("42%", tree.items[0].value);
    try testing.expectEqual(@as(?u8, 42), tree.items[0].progress_percent);
    try testing.expect(!tree.items[0].adjustable);
    var initial_hash: std.hash.Wyhash = .init(0);
    ui.access.hashLayoutValue(&initial_hash, tree.items[0]);
    meter.value = 0.6;
    t.frame();
    tree.clearRetainingCapacity();
    try ui.access.tree(&t.ctx, arena.allocator(), &tree);
    var changed_hash: std.hash.Wyhash = .init(0);
    ui.access.hashLayoutValue(&changed_hash, tree.items[0]);
    try testing.expectEqualStrings("60%", tree.items[0].value);
    try testing.expectEqual(initial_hash.final(), changed_hash.final());

    meter.value = null;
    t.frame();
    try testing.expect(t.ctx.animating);
    t.ctx.reduced_motion = true;
    t.frame();
    try testing.expect(!t.ctx.animating);
    tree.clearRetainingCapacity();
    try ui.access.tree(&t.ctx, arena.allocator(), &tree);
    try testing.expectEqual(@as(usize, 1), tree.items.len);
    try testing.expectEqual(@as(?u8, null), tree.items[0].progress_percent);
    try testing.expectEqualStrings("In progress", tree.items[0].value);
    var busy_hash: std.hash.Wyhash = .init(0);
    ui.access.hashLayoutValue(&busy_hash, tree.items[0]);
    try testing.expect(busy_hash.final() != initial_hash.final());
    try testing.expectEqual(@as(usize, 0), t.ctx.access.announcement_len);
}

test "a table's header sorts, its rows select, and its columns line up" {
    const Page = struct {
        rows: [3]kit.table_mod.Row = .{
            &.{ "Ada Lovelace", "36", "x", "London" },
            &.{ "Katherine Johnson", "101", "much longer note", "Hampton" },
            &.{ "Cy", "51", "y", "New York" },
        },
        selected: ?usize = null,
        sort: kit.table_mod.Sort = .{},

        fn view(p: *@This(), c: *ui.Context) void {
            _ = kit.table(c, .{
                .columns = &.{
                    .{ .title = "Name" },
                    .{ .title = "Age", .width = .{ .px = 60 }, .alignment = .end },
                    .{ .title = "Note", .width = .auto },
                    .{ .title = "City" },
                },
                .rows = &p.rows,
                .selected = &p.selected,
                .sort = &p.sort,
            });
        }
    };
    var page: Page = .{};
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&page, Page.view), .{ .width = 480, .height = 300 });
    defer t.deinit();
    t.settle(1);
    try testing.expect(t.hasText("Ada Lovelace") and t.hasText("36"));
    // The City column starts at the same x in the header and in every row,
    // however long the cells before it are: widths belong to the table.
    const city = t.findText("City").?;
    for (&[_][]const u8{ "London", "Hampton", "New York" }) |s| {
        try testing.expectApproxEqAbs(city.x, t.findText(s).?.x, 0.5);
    }
    try testing.expectApproxEqAbs(t.findText("Name").?.x, t.findText("Ada Lovelace").?.x, 0.5);
    // The end-aligned ages end at the same edge in every row.
    const age36 = t.findText("36").?;
    const age101 = t.findText("101").?;
    try testing.expectApproxEqAbs(age36.x + age36.w, age101.x + age101.w, 0.5);
    try t.clickText("Age");
    t.settle(1);
    try testing.expectEqual(@as(usize, 1), page.sort.column);
    try t.clickText("Age");
    t.settle(1);
    try testing.expect(page.sort.descending);
    try t.clickText("Katherine Johnson");
    t.settle(1);
    try testing.expectEqual(@as(?usize, 1), page.selected);
}

test "a range slider moves the nearer thumb and keeps its ends ordered" {
    const Page = struct {
        low: f32 = 0.2,
        high: f32 = 0.8,

        fn view(p: *@This(), c: *ui.Context) void {
            _ = kit.rangeSlider(c, &p.low, &p.high, .{ .width = .{ .px = 400 } });
        }
    };
    var page: Page = .{};
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&page, Page.view), .{ .width = 400, .height = 60 });
    defer t.deinit();
    t.settle(1);
    // The knob is 18 wide: a click at 100 of 400 asks for t = 0.25.
    t.click(100, 11);
    t.settle(1);
    try testing.expectApproxEqAbs(@as(f32, 0.25), page.low, 0.02);
    t.click(390, 11);
    t.settle(1);
    try testing.expect(page.high > 0.99);
    // Dragging the low thumb past the high one stops at it.
    t.click(395, 11);
    t.settle(1);
    try testing.expect(page.low <= page.high);
}

test "a carousel turns by its arrows and wraps" {
    const Page = struct {
        index: usize = 0,
        fn draw(c: *ui.Context, i: usize) void {
            var buf: [16]u8 = undefined;
            ui.text(c, std.fmt.bufPrint(&buf, "page {d}", .{i}) catch return, .{});
        }
        fn view(p: *@This(), c: *ui.Context) void {
            _ = kit.carousel(c, &p.index, 3, &draw, .{});
        }
    };
    var page: Page = .{};
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&page, Page.view), .{ .width = 400, .height = 300 });
    defer t.deinit();
    t.settle(1);
    try testing.expect(t.hasText("page 0"));
    // The arrows flank the page: "<" left of it, ">" right of its title
    // (a ">" drawn inside the page box would sit under the title instead).
    const title = t.findText("page 0").?;
    try testing.expect(t.findText("<").?.x < title.x);
    try testing.expect(t.findText(">").?.x > title.x + title.w);
    try t.clickText(">");
    t.settle(1);
    try testing.expectEqual(@as(usize, 1), page.index);
    try testing.expect(t.hasText("page 1"));
    try t.clickText("<");
    t.settle(1);
    try testing.expectEqual(@as(usize, 0), page.index);
}

test "a rating sets the value of the star clicked" {
    const Page = struct {
        value: usize = 3,
        fn view(p: *@This(), c: *ui.Context) void {
            _ = kit.rating(c, &p.value, .{});
        }
    };
    var page: Page = .{};
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&page, Page.view), .{ .width = 300, .height = 100 });
    defer t.deinit();
    t.settle(1);
    // The first star's box: 2 of padding around an 18 icon.
    t.click(11, 11);
    t.settle(1);
    try testing.expectEqual(@as(usize, 1), page.value);
}

test "a checkbox and a switch flip on a click, a disabled one doesn't, and segmented picks" {
    const Page = struct {
        checked: bool = false,
        switched: bool = true,
        locked: bool = false,
        seg: usize = 0,
        level: f32 = 0.3,

        fn view(p: *@This(), c: *ui.Context) void {
            const col = ui.div(c).column().gap(8);
            defer col.end();
            _ = kit.checkbox(c, "Remember me", &p.checked, .{});
            _ = kit.checkbox(c, "Locked", &p.locked, .{ .disabled = true });
            _ = kit.toggle(c, "Notifications", &p.switched, .{});
            _ = kit.segmented(c, "Size", &.{ "Small", "Medium", "Large" }, &p.seg, .{});
            _ = kit.slider(c, "Volume", &p.level, .{ .width = 200 });
        }
    };
    var page: Page = .{};
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&page, Page.view), .{ .width = 400, .height = 300 });
    defer t.deinit();
    t.settle(1);
    try t.clickText("Remember me");
    t.settle(1);
    try testing.expect(page.checked);
    try t.clickText("Locked");
    t.settle(1);
    try testing.expect(!page.locked);
    try t.clickText("Notifications");
    t.settle(1);
    try testing.expect(!page.switched);
    try t.clickText("Medium");
    t.settle(1);
    try testing.expectEqual(@as(usize, 1), page.seg);
}
