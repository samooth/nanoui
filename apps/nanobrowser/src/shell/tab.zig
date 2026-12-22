//! One tab: where it has been, and the page it shows now. Each navigation
//! makes a new `Page`; going back loads again, at the scroll it left.
const std = @import("std");
const nanoui = @import("nanoui");
const Page = @import("../page.zig").Page;
const address = @import("address.zig");
const Renderer = @import("../renderer.zig").Renderer;
const remote_mod = @import("remote.zig");

/// `doc`: the page this entry is a state of, when scripts pushed it
/// (`history.pushState`, a fragment): going there needs no load.
pub const Entry = struct { url: []u8, scroll: f32 = 0, doc: ?*Page = null };

pub const Tab = struct {
    gpa: std.mem.Allocator,
    host: Page.Host,
    /// The engine side: the page it shows now.
    renderer: Renderer = .{},
    /// The engine in another process, when it is: then there is no local
    /// page, and what it says comes as messages.
    remote: ?*remote_mod.Remote = null,
    /// Its iframes in renderers of their own (OOPIF), each drawn over the
    /// page where the parent placed it.
    frame_remotes: std.ArrayList(*remote_mod.FrameRemote) = .empty,
    history: std.ArrayList(Entry) = .empty,
    /// Which entry shows.
    at: usize = 0,
    /// What a tab shows while it is empty.
    title_buf: [128]u8 = undefined,

    pub fn create(gpa: std.mem.Allocator, host: Page.Host) !*Tab {
        const t = try gpa.create(Tab);
        t.* = .{ .gpa = gpa, .host = host };
        return t;
    }

    pub fn destroy(t: *Tab) void {
        for (t.frame_remotes.items) |f| f.stop();
        t.frame_remotes.deinit(t.gpa);
        if (t.remote) |r| {
            r.stop();
            t.remote = null;
        }
        t.renderer.destroy();
        for (t.history.items) |e| t.gpa.free(e.url);
        t.history.deinit(t.gpa);
        t.gpa.destroy(t);
    }

    pub fn isEmpty(t: *const Tab) bool {
        return t.history.items.len == 0;
    }

    pub fn url(t: *const Tab) []const u8 {
        if (t.remote) |r| if (r.url.items.len > 0) return r.url.items;
        if (t.renderer.page) |p| return p.url();
        return if (t.history.items.len > 0) t.history.items[t.at].url else "";
    }

    pub fn title(t: *Tab) []const u8 {
        if (t.remote) |r| if (r.title.items.len > 0) return r.title.items;
        if (t.renderer.page) |p| {
            const s = p.title();
            if (s.len > 0) return s;
        }
        if (t.isEmpty()) return "New Tab";
        return address.hostOf(t.url());
    }

    pub fn loading(t: *const Tab) bool {
        if (t.remote) |r| return r.loading;
        return if (t.renderer.page) |p| p.isLoading() else false;
    }

    /// Goes to `dest`, leaving what was ahead of here behind.
    pub fn go(t: *Tab, dest: []const u8) void {
        t.keepScroll();
        const copy = t.gpa.dupe(u8, dest) catch return;
        for (t.history.items[@min(t.at + 1, t.history.items.len)..]) |e| t.gpa.free(e.url);
        t.history.items.len = @min(t.at + 1, t.history.items.len);
        t.history.append(t.gpa, .{ .url = copy }) catch {
            t.gpa.free(copy);
            return;
        };
        t.at = t.history.items.len - 1;
        t.show(.{});
    }

    /// Goes to `dest` with a form's body.
    pub fn post(t: *Tab, dest: []const u8, body: []const u8) void {
        t.keepScroll();
        const copy = t.gpa.dupe(u8, dest) catch return;
        for (t.history.items[@min(t.at + 1, t.history.items.len)..]) |e| t.gpa.free(e.url);
        t.history.items.len = @min(t.at + 1, t.history.items.len);
        t.history.append(t.gpa, .{ .url = copy }) catch {
            t.gpa.free(copy);
            return;
        };
        t.at = t.history.items.len - 1;
        t.show(.{ .method = "POST", .body = body });
    }

    pub fn canGoBack(t: *const Tab) bool {
        return t.at > 0;
    }

    pub fn canGoForward(t: *const Tab) bool {
        return t.at + 1 < t.history.items.len;
    }

    pub fn back(t: *Tab) void {
        if (!t.canGoBack()) return;
        t.keepScroll();
        t.at -= 1;
        if (t.sameDocument()) return t.renderer.step(-1);
        t.show(.{});
    }

    /// The system's Back: the page before, or the start page when there is
    /// none (the first page it opened, such as one that failed).
    pub fn backOrStart(t: *Tab) void {
        if (t.canGoBack()) return t.back();
        if (!t.isEmpty()) t.clear();
    }

    /// Empties it: what a new tab shows.
    pub fn clear(t: *Tab) void {
        if (t.remote) |r| {
            r.stop();
            t.remote = null;
        }
        t.renderer.destroy();
        for (t.history.items) |e| t.gpa.free(e.url);
        t.history.clearRetainingCapacity();
        t.at = 0;
    }

    pub fn forward(t: *Tab) void {
        if (!t.canGoForward()) return;
        t.keepScroll();
        t.at += 1;
        if (t.sameDocument()) return t.renderer.step(1);
        t.show(.{});
    }

    fn sameDocument(t: *const Tab) bool {
        if (t.remote != null) return false;
        const d = t.history.items[t.at].doc orelse return false;
        return t.renderer.page == d;
    }

    /// The page's scripts pushed a state: a new entry, ahead of here given up.
    pub fn pushed(t: *Tab, page: ?*Page, to: []const u8) void {
        if (t.history.items.len == 0) return;
        const copy = t.gpa.dupe(u8, to) catch return;
        for (t.history.items[t.at + 1..]) |e| t.gpa.free(e.url);
        t.history.items.len = t.at + 1;
        t.history.items[t.at].doc = page;
        t.history.append(t.gpa, .{ .url = copy, .doc = page }) catch {
            t.gpa.free(copy);
            return;
        };
        t.at = t.history.items.len - 1;
    }

    pub fn reload(t: *Tab) void {
        if (t.isEmpty()) return;
        t.keepScroll();
        t.show(.{});
    }

    /// The page's redirects settled on another URL: this entry is that one.
    pub fn settled(t: *Tab, final: []const u8) void {
        if (t.history.items.len == 0) return;
        const copy = t.gpa.dupe(u8, final) catch return;
        const e = &t.history.items[t.at];
        t.gpa.free(e.url);
        e.url = copy;
    }

    fn keepScroll(t: *Tab) void {
        if (t.remote != null) return;
        if (t.renderer.page) |p| if (t.history.items.len > 0) {
            t.history.items[t.at].scroll = p.scrollY();
        };
    }

    fn show(t: *Tab, req: Page.Load) void {
        const e = t.history.items[t.at];
        if (t.remote) |r| {
            // One site per renderer: another site is another process, and
            // this renderer (with the old site's page) is let go first.
            var buf: [512]u8 = undefined;
            var fba = std.heap.FixedBufferAllocator.init(&buf);
            const site = @import("../site.zig");
            const key = site.key(fba.allocator(), e.url) catch "";
            if (!r.serves(key)) {
                // A tab with a renderer is the browser's, which is who made it.
                const b: *@import("browser.zig").Browser = @ptrCast(@alignCast(t.host.ctx));
                @import("remote_io.zig").wentTo(b, t, key);
                if (t.remote == null) return t.renderer.load(t.gpa, t.host, e.url, req, e.scroll);
            } else if (r.site.items.len == 0) r.setSite(key);
            // The engine is elsewhere: told where to go, body included.
            if (t.remote) |nr| {
                nr.loading = true;
                nr.send(.{ .navigate = .{ .url = e.url, .post = std.mem.eql(u8, req.method, "POST"), .body = req.body } });
            }
            return;
        }
        t.renderer.load(t.gpa, t.host, e.url, req, e.scroll);
    }
};
