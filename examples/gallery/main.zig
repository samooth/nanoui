//! A tour of the native UI toolkit: layout, text, every widget and motion,
//! drawn by nanoui (with Metal on macOS and iOS, OpenGL or its CPU renderer
//! elsewhere).
const std = @import("std");
const nanoui = @import("nanoui");
const ui = nanoui.ui;
const catalog = @import("catalog.zig");
const phone = @import("phone.zig");

const web = @import("builtin").os.tag == .wasi;

pub const Gallery = @import("gallery.zig").Gallery;
pub const Appearance = @import("gallery.zig").Appearance;

var web_gallery: ?*Gallery = null;
/// State read by the browser acceptance fixture.
export fn gallery_palette_query_bytes() i32 {
    if (web_gallery) |g| {
        if (g.palette.open) return @intCast(g.palette.query.text().len);
    }
    return -1;
}

export fn gallery_page(index: u32) void {
    if (comptime web) {
        if (web_gallery) |g| {
            g.page = @min(index, phone.pages.len - 1);
            if (nanoui.web.active) |surface| surface.requestFrame();
        }
    }
}

/// `gallery` opens the window; `gallery PAGE` opens it at a page (`colors`,
/// `icons`, a component such as `button`, or a demo such as `studio`);
/// `gallery --shot PAGE OUT.png [WIDTH [HEIGHT]]` draws that page offscreen
/// into a PNG at twice the size and quits, with no window.
pub fn main(init: std.process.Init) !void {
    var g: Gallery = .{};
    defer g.deinit();
    g.add("Write a UI toolkit in Zig");
    g.add("Draw it with Metal");
    g.add("Ship it");
    g.items[1].done = true;
    if (comptime web) {
        web_gallery = &g;
        _ = nanoui.web.registerBundledFonts();
        _ = try nanoui.web.mount(.init(&g, Gallery.view), .{ .width = 900, .height = 640 });
        nanoui.web.run();
    }
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len > 1 and std.mem.eql(u8, args[1], "--shot")) {
        if (args.len < 4) return usage();
        g.page = catalog.find(args[2]) orelse return usage();
        const w = if (args.len > 4) try std.fmt.parseFloat(f32, args[4]) else 1040;
        const h = if (args.len > 5) try std.fmt.parseFloat(f32, args[5]) else 700;
        var t: ui.Tester = undefined;
        try t.init(init.gpa, .init(&g, Gallery.view), .{ .width = w, .height = h });
        defer t.deinit();
        t.settle(4);
        try t.screenshot(args[3]);
        return;
    }
    for (args[1..]) |arg| {
        if (std.mem.startsWith(u8, arg, "--nanoui-") or std.mem.startsWith(u8, arg, "-psn_")) continue;
        g.page = catalog.find(arg) orelse return usage();
        break;
    }
    const app = try nanoui.App.create(init, .{ .name = "Gallery" });
    defer app.destroy();
    g.app = app;
    const win = try app.newWindow(.{
        .title = "Gallery",
        .width = 1040,
        .height = 700,
        // Below the phone's breakpoint (`phone.compact`: `size.w < 600`), so
        // the narrow layout is reachable — a minimum at the breakpoint itself
        // would pin the window at the widest "compact" width and never let the
        // layout switch.
        .min_width = 420,
        .min_height = 400,
        .title_bar = .hidden,
        // The Windows page's "This window" card is about this window, so it is
        // made with a material already: Mica where the build can draw it. That
        // card never retargets — the second window has a card of its own.
        //
        // Whether it presents through DirectComposition is decided here, once,
        // from that material — it cannot change later, which is why the card
        // can switch the material freely and `.none` still comes back.
        .backdrop = g.windows.host_backdrop,
        // No cover: the material is the background, and the view's own cards
        // and panels sit on it. A cover near 1 makes the window an ordinary
        // opaque surface and the material invisible, which is not what a page
        // about materials should open on. The Backdrop card raises it when the
        // user wants to see what a cover does.
        .backdrop_tint = .{ .opacity = g.windows.host_cover },
        .content = .{ .view = .init(&g, Gallery.view) },
    });
    g.window = win;
    try app.run();
}

fn usage() error{UnknownPage} {
    var buf: [32]u8 = undefined;
    std.debug.print("usage: gallery [PAGE] | gallery --shot PAGE OUT.png [WIDTH [HEIGHT]]\npages:", .{});
    for (0..catalog.page_count) |i| std.debug.print(" {s}", .{catalog.slug(&buf, i)});
    std.debug.print("\n", .{});
    return error.UnknownPage;
}