//! A tab's engine side: the page it shows, made and let go in one place.
//! It reaches the window only through `Page.Host`'s messages; the window
//! reaches it through the page it holds. When the engine is a process of
//! its own, this is what moves behind the boundary.
const std = @import("std");
const Page = @import("page.zig").Page;

pub const Renderer = struct {
    page: ?*Page = null,

    /// Lets go of what it showed, and makes a page for `host` at `dest`,
    /// scrolled to `scroll`.
    pub fn load(r: *Renderer, gpa: std.mem.Allocator, host: Page.Host, dest: []const u8, req: Page.Load, scroll: f32) void {
        r.destroy();
        const p = Page.create(gpa, host) catch return;
        r.page = p;
        p.restore_scroll = scroll;
        p.load(dest, req);
    }

    /// Lets the page go. What it asks after this is the window's to drop.
    pub fn destroy(r: *Renderer) void {
        if (r.page) |p| p.destroy();
        r.page = null;
    }

    /// The same page, moved along its own history (a pushed state, a fragment).
    pub fn step(r: Renderer, by: i32) void {
        if (r.page) |p| p.stepHistory(by);
    }
};
