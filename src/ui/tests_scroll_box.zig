//! A scroll box's height: as tall as its content, then its greatest.
const std = @import("std");
const ui = @import("ui.zig");
const testing = std.testing;

test "a scrolling box with a greatest height is as tall as its content, then scrolls" {
    const Page = struct {
        lines: usize = 2,
        fn view(p: *@This(), c: *ui.Context) void {
            const root = ui.div(c).column().sizeFull();
            defer root.end();
            const s = ui.div(c).column().wFull().maxH(100).scrollY();
            defer s.end();
            for (0..p.lines) |_| ui.text(c, "a line of an answer", .{ .size = 13 });
        }
    };
    var p: Page = .{};
    var t: ui.Tester = undefined;
    try t.init(testing.allocator, .init(&p, Page.view), .{ .width = 300, .height = 400 });
    defer t.deinit();
    t.settle(1);
    try testing.expect(scrollBox(&t).h > 20 and scrollBox(&t).h < 60);
    p.lines = 30;
    t.settle(1);
    try testing.expectEqual(@as(f32, 100), scrollBox(&t).h);
}

fn scrollBox(t: *ui.Tester) ui.Rect {
    for (t.ctx.nodes.items) |n| if (n.style.scroll) return n.rect;
    return .{ .x = 0, .y = 0, .w = 0, .h = 0 };
}
