//! The Linux surface's own behavior, beyond the GtkWindow's options
//! (`tests_window.zig`): a frame asked for from another thread, and the CPU
//! fallback when GTK gives no OpenGL context. Need a display (CI runs them
//! under Xvfb) and skip without one.

const std = @import("std");
const testing = std.testing;
const ui = @import("../ui/ui.zig");
const gtk = @import("gtk.zig");
const App = @import("app.zig").App;

const Page = struct {
    frames: usize = 0,
    fn view(self: *Page, c: *ui.Context) void {
        self.frames += 1;
        ui.text(c, "surface", .{});
    }
};

/// An app with GTK up, or a skip where there is no GTK or no display.
fn makeApp(gpa: std.mem.Allocator) !*App {
    if (!gtk.load()) return error.SkipZigTest;
    const ok = if (gtk.v4) gtk.v4api.gtk_init_check() else gtk.v3.gtk_init_check(null, null);
    if (ok == 0) return error.SkipZigTest;
    const app = try gpa.create(App);
    app.* = .{
        .gpa = gpa,
        .io = testing.io,
        .options = .{ .quit_on_last_window_closed = false },
        .flags = .{ .hidden = true },
        .gui = true,
        .cpu_only = true,
    };
    return app;
}

test "a frame asked for from another thread reaches the window's idle" {
    const app = try makeApp(testing.allocator);
    defer app.destroy();
    var page: Page = .{};
    const w = try app.newWindow(.{ .visible = false, .width = 200, .height = 120, .content = .{ .view = .init(&page, Page.view) } });
    const s = w.surface.?;
    s.size = .{ .w = 200, .h = 120 };
    s.frame();
    // The context knows who draws its frames, from whichever thread.
    try testing.expect(s.ctx.waker != null);
    const before = page.frames;
    const Ask = struct {
        fn run(ctx: *ui.Context) void {
            ctx.requestFrameFromAnyThread();
        }
    };
    const thread = try std.Thread.spawn(.{}, Ask.run, .{&s.ctx});
    thread.join();
    // One idle is queued, and running the loop draws one frame.
    try testing.expect(s.idle.load(.acquire) != 0);
    var rounds: u8 = 0;
    while (s.idle.load(.acquire) != 0 and rounds < 100) : (rounds += 1) {
        _ = gtk.api.g_main_context_iteration(null, 0);
    }
    try testing.expect(rounds < 100);
    try testing.expectEqual(before + 1, page.frames);
    // Many asks before it runs are one frame.
    const Many = struct {
        fn run(ctx: *ui.Context) void {
            for (0..8) |_| ctx.requestFrameFromAnyThread();
        }
    };
    const many = try std.Thread.spawn(.{}, Many.run, .{&s.ctx});
    many.join();
    rounds = 0;
    while (s.idle.load(.acquire) != 0 and rounds < 100) : (rounds += 1) {
        _ = gtk.api.g_main_context_iteration(null, 0);
    }
    try testing.expectEqual(before + 2, page.frames);
}

test "a GL area that cannot draw falls back to the CPU drawing area" {
    const app = try makeApp(testing.allocator);
    defer app.destroy();
    // A GL area is only asked for when the app didn't choose the CPU.
    app.cpu_only = false;
    var page: Page = .{};
    const w = try app.newWindow(.{ .visible = false, .width = 200, .height = 120, .content = .{ .view = .init(&page, Page.view) } });
    const s = w.surface.?;
    // Without GtkGLArea at all, create already fell back: nothing to swap.
    if (!s.gl) {
        try testing.expectEqualStrings("CPU", s.ctx.renderer);
        return;
    }
    s.size = .{ .w = 200, .h = 120 };
    s.frame();
    const old = s.area;
    @import("surface.zig").fallbackToCpu(s);
    try testing.expect(!s.gl);
    try testing.expect(s.area != old);
    try testing.expect(s.renderer == null);
    try testing.expectEqualStrings("CPU", s.ctx.renderer);
    // It goes on: the frame is built and drawn by the CPU.
    const before = page.frames;
    s.frame();
    try testing.expect(page.frames > before);
    s.pixels.draw(s.gpa, s.shown());
    try testing.expect(s.pixels.bytes.len != 0);
    // Swapping again is nothing.
    @import("surface.zig").fallbackToCpu(s);
}
