//! The window's view: the tabs and the page are the whole of it. ⌘L to go
//! somewhere, ⌘K to find a tab, ⌘S to hide the tabs altogether, ⌘D for two
//! pages side by side.
const std = @import("std");
const nanoui = @import("nanoui");
const ui = nanoui.ui;
const Page = @import("../page.zig").Page;
const client = @import("../client.zig");
const transport = @import("../transport.zig");
const remote_mod = @import("remote.zig");
const Tab = @import("tab.zig").Tab;
const strip = @import("strip.zig");
const omnibox = @import("omnibox.zig");
const switcher = @import("switcher.zig");
const address = @import("address.zig");
const search = @import("search.zig");
const Suggest = @import("suggest.zig").Suggest;
const theme = @import("theme.zig");
const box = @import("../layout/box.zig");
const m = theme.metrics;

const max_offers = 8;

pub const Browser = struct {
    gpa: std.mem.Allocator,
    window: ?*nanoui.Window = null,
    tabs: std.ArrayList(*Tab) = .empty,
    current: usize = 0,
    /// Addresses of closed tabs, the newest last: ⇧⌘T.
    closed: std.ArrayList([]u8) = .empty,
    tabs_hidden: bool = false,
    /// The other page of a split, beside the current one.
    split: ?*Tab = null,
    /// The address field raised over the page.
    address_open: bool = false,
    /// The hamburger's menu, under the strip.
    menu_open: bool = false,
    /// The tabs row's hit id last frame: where the strip really ends.
    strip_row: ?u64 = null,
    box: omnibox.Omnibox = .{},
    engine: search.Engine = .google,
    /// Null where nothing should reach an engine as it's typed: in tests.
    suggest: ?*Suggest = null,
    /// Remembers the engine across runs: `main` says so, tests don't.
    keep_engine: bool = false,
    /// In tests, where a search goes instead of the engine.
    search_base: ?[]const u8 = null,
    /// ⌘K.
    finder: switcher.Switcher = .{},
    /// ⌘F.
    find_open: bool = false,
    find_field: ui.TextBuffer = .{},
    find_wants_focus: bool = false,
    /// Places been, for the field's offers.
    visited: std.ArrayList(omnibox.Offer) = .empty,
    /// The window's title, last set.
    title_set: u64 = 0,
    /// The frame drew and something it didn't own moved on: draw another.
    dirty: bool = false,
    /// The context of the last frame, and the page's size in it: pages measure
    /// text with it when a script asks for geometry outside a frame.
    context: ?*ui.Context = null,
    page_size: [2]f32 = .{ 1280, 800 },
    /// Pages let go of in this frame: what it has drawn may still read their
    /// strings, so they are freed when the next one starts.
    retired: std.ArrayList(*Page) = .empty,
    /// What the pages asked of the window, on their way to it.
    inbox: client.Queue,
    /// The event loop's I/O, for a renderer's process: null in tests.
    io: ?std.Io = null,
    /// A tab's engine runs in a renderer process (NANOBROWSER_REMOTE).
    remote_mode: bool = false,

    pub fn init(b: *Browser) !void {
        try b.newTab(null);
    }

    /// What a real run has and a test doesn't: the chosen engine, and suggestions.
    pub fn connect(b: *Browser) !void {
        b.engine = search.load(b.gpa);
        b.keep_engine = true;
        b.suggest = try Suggest.create(b.gpa, b, redrawn);
    }

    pub fn deinit(b: *Browser) void {
        if (b.suggest) |s| s.release();
        for (b.tabs.items) |t| t.destroy();
        b.tabs.deinit(b.gpa);
        if (b.split) |t| t.destroy();
        for (b.closed.items) |s| b.gpa.free(s);
        b.closed.deinit(b.gpa);
        for (b.visited.items) |o| {
            b.gpa.free(o.url);
            b.gpa.free(o.title);
        }
        b.visited.deinit(b.gpa);
        b.freeRetired();
        b.retired.deinit(b.gpa);
        b.inbox.deinit();
    }

    fn retire(ctx: *anyopaque, page: *Page) void {
        const b: *Browser = @ptrCast(@alignCast(ctx));
        b.retired.append(b.gpa, page) catch {
            page.busy -= 1;
            page.maybeFree();
        };
    }

    fn freeRetired(b: *Browser) void {
        for (b.retired.items) |page| {
            page.busy -= 1;
            page.maybeFree();
        }
        b.retired.clearRetainingCapacity();
    }

    fn host(b: *Browser) Page.Host {
        return .{ .ctx = b, .send = sent, .uiContext = uiContext, .viewport = viewport, .retire = retire };
    }

    /// The page's side of the boundary: what it asks goes to the inbox, and
    /// the frame that reads it is asked for.
    fn sent(ctx: *anyopaque, page: *Page, msg: client.Message) void {
        const b: *Browser = @ptrCast(@alignCast(ctx));
        b.inbox.push(page, msg) catch return;
        redrawn(ctx);
    }

    /// Reads what the pages asked for, in order: their messages are the only
    /// way they reach the window. Called each frame, and by a harness after a
    /// script task, as the window's loop would.
    pub fn drain(b: *Browser, c: *ui.Context) void {
        while (b.inbox.pop()) |e| b.received(c, e.page, e.message);
        b.inbox.release();
        for (b.tabs.items) |t| b.drainRemote(t);
    }

    /// The engine of `t` in its process, if the event loop can carry its
    /// messages.
    fn startRemote(b: *Browser, t: *Tab) void {
        const io = b.io orelse return;
        if (t.remote != null) return;
        const w: u32 = @intFromFloat(@max(1, b.page_size[0]));
        const h: u32 = @intFromFloat(@max(1, b.page_size[1]));
        t.remote = remote_mod.Remote.start(b.gpa, io, w, h, b, remoteWoke) catch |e| blk: {
            std.debug.print("remote start failed: {t}\n", .{e});
            break :blk null;
        };
    }

    /// A message came outside a frame: draw one, which reads it.
    fn remoteWoke(ctx: ?*anyopaque) callconv(.c) void {
        const b: *Browser = @ptrCast(@alignCast(ctx.?));
        redrawn(b);
    }

    fn drainRemote(b: *Browser, t: *Tab) void {
        const r = t.remote orelse return;
        var buf: [transport.max_message]u8 = undefined;
        while (r.next(&buf)) |msg| b.fromRemote(t, msg);
    }

    /// What the renderer of `t` says: its page's messages, as the local
    /// engine's would be.
    fn fromRemote(b: *Browser, t: *Tab, msg: client.Message) void {
        const r = t.remote.?;
        switch (msg) {
            .navigate => |to| {
                if (to.new_tab) {
                    b.newTab(to.url) catch {};
                } else t.go(to.url);
            },
            .loaded => |l| {
                r.loading = false;
                r.setUrl(l.url);
                r.setTitle(l.title);
                t.settled(l.url);
                b.remember(l.url, l.title);
            },
            .url_changed => |u| {
                r.setUrl(u.url);
                if (u.pushed) t.pushed(null, u.url) else t.settled(u.url);
            },
            .redraw, .history => {},
        }
        b.dirty = true;
    }

    fn received(b: *Browser, c: *ui.Context, page: *Page, msg: client.Message) void {
        const t = b.tabOf(page) orelse return;
        switch (msg) {
            .navigate => |to| {
                if (to.new_tab) {
                    b.newTab(to.url) catch {};
                } else if (to.post) t.post(to.url, to.body) else t.go(to.url);
            },
            .redraw => {},
            .loaded => |l| {
                t.settled(l.url);
                b.remember(l.url, l.title);
            },
            .url_changed => |u| if (u.pushed) t.pushed(page, u.url) else t.settled(u.url),
            .history => |by| {
                var left = by;
                while (left < 0) : (left += 1) t.back();
                while (left > 0) : (left -= 1) t.forward();
            },
        }
        b.dirty = true;
        c.changed = true;
    }

    pub fn redrawn(ctx: *anyopaque) void {
        const b: *Browser = @ptrCast(@alignCast(ctx));
        b.dirty = true;
        if (b.window) |w| w.redraw();
        if (b.context) |c| if (!c.building) if (c.waker) |waker| waker.wake(waker.ctx);
    }

    fn uiContext(ctx: *anyopaque) ?*ui.Context {
        const b: *Browser = @ptrCast(@alignCast(ctx));
        return b.context;
    }

    fn viewport(ctx: *anyopaque) [2]f32 {
        const b: *Browser = @ptrCast(@alignCast(ctx));
        return b.page_size;
    }

    fn remember(b: *Browser, url: []const u8, title: []const u8) void {
        if (url.len == 0 or std.mem.startsWith(u8, url, "about:") or std.mem.startsWith(u8, url, "data:")) return;
        const u = b.gpa.dupe(u8, url) catch return;
        const t = b.gpa.dupe(u8, title) catch {
            b.gpa.free(u);
            return;
        };
        b.visited.append(b.gpa, .{ .url = u, .title = t }) catch {
            b.gpa.free(u);
            b.gpa.free(t);
        };
    }

    fn tabOf(b: *Browser, page: *Page) ?*Tab {
        for (b.tabs.items) |t| if (t.renderer.page == page) return t;
        if (b.split) |t| if (t.renderer.page == page) return t;
        return null;
    }

    fn live(b: *Browser) ?*Tab {
        return if (b.current < b.tabs.items.len) b.tabs.items[b.current] else null;
    }

    pub fn newTab(b: *Browser, url: ?[]const u8) !void {
        const t = try Tab.create(b.gpa, b.host());
        errdefer t.destroy();
        try b.tabs.append(b.gpa, t);
        b.current = b.tabs.items.len - 1;
        if (b.remote_mode) b.startRemote(t);
        if (url) |u| t.go(u) else b.box.reset("");
    }

    pub fn closeCurrentTab(b: *Browser) void {
        b.closeTab(b.current);
    }

    fn closeTab(b: *Browser, i: usize) void {
        const t = b.tabs.items[i];
        if (!t.isEmpty()) {
            if (b.gpa.dupe(u8, t.url())) |s| b.closed.append(b.gpa, s) catch b.gpa.free(s) else |_| {}
        }
        _ = b.tabs.orderedRemove(i);
        t.destroy();
        if (b.tabs.items.len == 0) {
            b.newTab(null) catch {};
            return;
        }
        if (b.current >= b.tabs.items.len or b.current > i) b.current -|= 1;
    }

    fn openAddress(b: *Browser) void {
        const t = b.live() orelse return;
        b.address_open = true;
        b.box.reset(t.url());
    }

    fn toggleSplit(b: *Browser) void {
        if (b.split) |other| {
            b.split = null;
            b.tabs.append(b.gpa, other) catch other.destroy();
            return;
        }
        // The last tab beside this one, or a new one.
        if (b.tabs.items.len > 1) {
            const i: usize = if (b.current == 0) 1 else b.current - 1;
            b.split = b.tabs.orderedRemove(i);
            if (i < b.current) b.current -= 1;
            return;
        }
        b.split = Tab.create(b.gpa, b.host()) catch null;
    }

    /// ⌘ keys: the browser's before the page's.
    fn shortcuts(b: *Browser, c: *ui.Context) void {
        const t = b.live();
        if (c.shortcut(.{ .key = 't', .cmd = true })) b.newTab(null) catch {};
        if (c.shortcut(.{ .key = 'w', .cmd = true })) b.closeTab(b.current);
        if (c.shortcut(.{ .key = 'l', .cmd = true })) b.openAddress();
        if (c.shortcut(.{ .key = 'k', .cmd = true })) b.finder.open();
        if (c.shortcut(.{ .key = 's', .cmd = true })) b.tabs_hidden = !b.tabs_hidden;
        if (c.shortcut(.{ .key = 'd', .cmd = true })) b.toggleSplit();
        if (c.shortcut(.{ .key = 'd', .cmd = true, .shift = true })) if (t) |x| b.newTab(x.url()) catch {};
        if (c.shortcut(.{ .key = 't', .cmd = true, .shift = true })) if (b.closed.pop()) |s| {
            defer b.gpa.free(s);
            b.newTab(s) catch {};
        };
        if (c.shortcut(.{ .key = '[', .cmd = true })) if (t) |x| x.back();
        if (c.shortcut(.{ .key = ']', .cmd = true })) if (t) |x| x.forward();
        if (c.shortcut(.{ .key = 'r', .cmd = true })) if (t) |x| x.reload();
        if (c.shortcut(.{ .key = 'f', .cmd = true })) {
            b.find_open = true;
            b.find_wants_focus = true;
        }
        if (c.shortcut(.{ .key = 'g', .cmd = true })) if (t) |x| if (x.renderer.page) |p| p.findStep(1);
        if (c.shortcut(.{ .key = 'g', .cmd = true, .shift = true })) if (t) |x| if (x.renderer.page) |p| p.findStep(-1);
        if (c.shortcut(.{ .key = '\t', .ctrl = true })) b.current = (b.current + 1) % @max(b.tabs.items.len, 1);
        if (c.shortcut(.{ .key = '\t', .ctrl = true, .shift = true })) b.current = (b.current + b.tabs.items.len - 1) % @max(b.tabs.items.len, 1);
        for (0..9) |i| if (c.shortcut(.{ .key = '1' + @as(u21, @intCast(i)), .cmd = true })) {
            if (i < b.tabs.items.len) b.current = i;
        };
        if (c.shortcut(.{ .key = ui.Shortcut.escape })) {
            if (b.finder.showing) b.finder.showing = false else if (b.address_open) b.address_open = false else if (b.find_open) {
                b.find_open = false;
                if (t) |x| if (x.renderer.page) |p| p.findStop();
            } else if (t) |x| {
                if (x.loading()) {
                    x.renderer.page.?.stop();
                } else if (@import("builtin").abi.isAndroid()) {
                    // The system's Back, which the app offers as Escape
                    // first: out of the page it is on.
                    x.backOrStart();
                }
            }
        }
    }

    pub fn view(b: *Browser, c: *ui.Context) void {
        const p = theme.of(c);
        b.dirty = false;
        b.context = c;
        b.freeRetired();
        b.drain(c);
        b.shortcuts(c);
        b.keepTitle();
        _ = c.open(.{ .width = .fill, .height = .fill, .background = p.ground }, "browser");
        defer c.end();
        var top: f32 = m.bare;
        if (b.tabs_hidden) {
            c.title_bar_height = m.bare;
            _ = c.open(.{ .width = .fill, .height = .{ .px = m.bare }, .window_drag = true }, "bare");
            c.end();
        } else {
            top = strip.height();
            var row_id: ?u64 = null;
            const action = strip.view(c, b.tabs.items, b.current, b.menu_open, &row_id);
            b.strip_row = row_id;
            b.act(c, action);
        }
        // The page is fixed to the viewport, which may include a system bar the
        // window itself sits below (Android's status bar): it starts where the
        // strip really ends, not where its height says.
        if (b.strip_row) |id| for (c.hits.items) |hit| if (hit.id == id) {
            top = hit.rect.y + strip.height();
            break;
        };
        const h = @max(0, c.size.h - top);
        const w = c.size.w;
        if (b.split) |other| {
            const half = @floor(w / 2);
            if (b.live()) |t| b.pageIn(c, t, 0, top, half - 0.5, h, false);
            b.pageIn(c, other, half + 0.5, top, w - half - 0.5, h, true);
            _ = c.leaf(.{ .absolute = true, .fixed = true, .offset = .{ .x = half - 0.5, .y = top }, .width = .{ .px = 1 }, .height = .{ .px = h }, .background = p.hairline }, .none, "divider");
        } else if (b.live()) |t| b.pageIn(c, t, 0, top, w, h, false);
        if (b.find_open) b.findBar(c, top);
        if (b.menu_open) b.menuView(c, top);
        if (b.finder.showing) b.switcherView(c, top, h);
        if (b.address_open) if (b.live()) |t| {
            var buf: [max_offers]omnibox.Offer = undefined;
            const r = b.box.view(c, 0, top, w, h, true, b.currentOffers(c, &buf), b.engine);
            b.fieldResult(c, t, r);
        };
    }

    /// A tab's page in a rectangle, or the field alone on an empty tab.
    fn pageIn(b: *Browser, c: *ui.Context, t: *Tab, x: f32, y: f32, w: f32, h: f32, side: bool) void {
        b.page_size = .{ w, h };
        if (t.remote) |r| {
            if (!t.isEmpty()) {
                b.remoteView(c, r, x, y, w, h);
                b.drain(c);
                return;
            }
        }
        if (t.renderer.page) |page| {
            page.view(c, .{ .x = x, .y = y, .w = w, .h = h });
        } else if (!b.address_open or side) {
            var buf: [max_offers]omnibox.Offer = undefined;
            const r = b.box.view(c, x, y, w, h, false, b.currentOffers(c, &buf), b.engine);
            b.fieldResult(c, t, r);
        }
        // What the page asked for while drawing: after its frame's work, as
        // a navigation must wait for the page that asked to be done.
        b.drain(c);
    }

    /// What the renderer drew, and the input it is given: the page's
    /// messages carry the rest.
    fn remoteView(b: *Browser, c: *ui.Context, r: *remote_mod.Remote, x: f32, y: f32, w: f32, h: f32) void {
        const hdr = r.frame.header();
        if (hdr.width > 0 and hdr.height > 0) {
            var key_buf: [40]u8 = undefined;
            _ = ui.image(c, .{
                .key = r.key(&key_buf),
                .source = .{ .pixels = .{ .bgra = r.frame.pixels(), .width = hdr.width, .height = hdr.height, .stride = hdr.stride } },
                .box = .{ .w = w, .h = h },
                .scale = 1,
                .radius = 0,
            });
        }
        // One box over it takes the input, as the page's own boxes would.
        const area = c.open(.{
            .absolute = true,
            .offset = .{ .x = x, .y = y },
            .width = .{ .px = w },
            .height = .{ .px = h },
        }, "remote");
        _ = c.interact(area, .{ .focusable = true, .text = true });
        b.forwardInput(r, c, x, y);
        c.end();
    }

    /// The window's input, in the page's own points, sent to its renderer.
    fn forwardInput(b: *Browser, r: *remote_mod.Remote, c: *ui.Context, ox: f32, oy: f32) void {
        _ = b;
        const in = &c.input;
        const at: remote_mod.Point = .{ .x = in.mouse.x - ox, .y = in.mouse.y - oy };
        if (in.pressed) r.send(.{ .pointer = .{ .kind = .down, .x = at.x, .y = at.y } });
        if (in.released) r.send(.{ .pointer = .{ .kind = .up, .x = at.x, .y = at.y } });
        if (r.last_mouse.x != at.x or r.last_mouse.y != at.y) {
            r.send(.{ .pointer = .{ .kind = .move, .x = at.x, .y = at.y } });
            r.last_mouse = at;
        }
        if (in.chars.len > 0) r.send(.{ .text = in.chars });
        if (in.key) |k| if (keyOf(k)) |name| r.send(.{ .key = name });
    }

    fn keyOf(k: ui.Key) ?client.WindowMessage.Key {
        return switch (k) {
            .enter => .enter,
            .backspace => .backspace,
            .escape => .escape,
            .tab => .tab,
            .left => .left,
            .right => .right,
            .up => .up,
            .down => .down,
            else => null,
        };
    }

    fn fieldResult(b: *Browser, c: *ui.Context, t: *Tab, r: omnibox.Omnibox.Result) void {
        switch (r) {
            .none, .typed => {},
            .dismiss => b.address_open = false,
            .go => |typed| {
                const url = search.destination(b.gpa, typed, b.engine, b.search_base) catch return orelse {
                    b.box.refuse(c.time);
                    return;
                };
                b.goTo(c, t, url);
            },
            .search => |query| {
                const url = search.resultsUrl(b.gpa, b.engine, query, b.search_base) catch return;
                b.goTo(c, t, url);
            },
            .engine => |e| {
                b.engine = e;
                if (b.keep_engine) search.save(e);
                b.box.wants_focus = true;
                c.changed = true;
            },
        }
    }

    /// Takes `url`, which it frees.
    fn goTo(b: *Browser, c: *ui.Context, t: *Tab, url: []u8) void {
        defer b.gpa.free(url);
        b.address_open = false;
        t.go(url);
        c.changed = true;
    }

    /// Places it knows first, then what the engine suggests for the same text.
    pub fn currentOffers(b: *Browser, c: *ui.Context, buf: *[max_offers]omnibox.Offer) []omnibox.Offer {
        const typed = b.box.field.text();
        const s = b.suggest orelse return omnibox.offersFor(typed, b.visited.items, buf);
        s.watch(c, typed, b.engine);
        if (typed.len == 0) return buf[0..0];
        var n = omnibox.offersFor(typed, b.visited.items, buf[0..if (s.rows.len > 0) @as(usize, 3) else buf.len]).len;
        const shown = std.mem.trim(u8, typed, " \t\r\n");
        for (s.rows) |row| {
            if (n == buf.len) break;
            if (std.ascii.eqlIgnoreCase(row, shown)) continue;
            buf[n] = .{ .url = row, .title = "", .search = true };
            n += 1;
        }
        return buf[0..n];
    }

    fn act(b: *Browser, c: *ui.Context, a: strip.Action) void {
        const t = b.live();
        switch (a) {
            .none => {},
            .select => |i| b.current = i,
            .close => |i| b.closeTab(i),
            .new_tab => b.newTab(null) catch {},
            .menu => {
                b.menu_open = !b.menu_open;
                c.changed = true;
            },
            .back => if (t) |x| x.back(),
            .forward => if (t) |x| x.forward(),
            .reload => if (t) |x| {
                if (x.loading()) x.renderer.page.?.stop() else x.reload();
            },
            .address => b.openAddress(),
        }
    }

    const Menu = enum { new_tab, close_tab, reload, find, tabs, address };

    const menu_rows = [_]struct { label: []const u8, action: Menu }{
        .{ .label = "New Tab", .action = .new_tab },
        .{ .label = "Close Tab", .action = .close_tab },
        .{ .label = "Reload", .action = .reload },
        .{ .label = "Find in Page", .action = .find },
        .{ .label = "Tabs", .action = .tabs },
        .{ .label = "Address", .action = .address },
    };

    fn runMenu(b: *Browser, what: Menu) void {
        const t = b.live();
        switch (what) {
            .new_tab => b.newTab(null) catch {},
            .close_tab => if (t != null) b.closeTab(b.current),
            .reload => if (t) |x| {
                if (x.loading()) x.renderer.page.?.stop() else x.reload();
            },
            .find => {
                b.find_open = true;
                b.find_wants_focus = true;
            },
            .tabs => b.finder.showing = !b.finder.showing,
            .address => b.openAddress(),
        }
    }

    /// The hamburger's menu: a panel under the strip, and a tap elsewhere
    /// to put it away.
    fn menuView(b: *Browser, c: *ui.Context, top: f32) void {
        const p = theme.of(c);
        const scrim = c.open(.{
            .absolute = true,
            .fixed = true,
            .offset = .{ .x = 0, .y = top },
            .width = .{ .px = c.size.w },
            .height = .{ .px = @max(0, c.size.h - top) },
            .layer = 2,
        }, "menu scrim");
        const hit = c.interact(scrim, .{});
        c.end();
        if (hit.clicked) {
            b.menu_open = false;
            c.changed = true;
        }
        const w: f32 = @min(250, c.size.w - 24);
        _ = c.open(.{
            .absolute = true,
            .offset = .{ .x = c.size.w - w - 12, .y = top + 6 },
            .width = .{ .px = w },
            .padding = .all(6),
            .radius = 12,
            .background = p.ground,
            .border = p.hairline,
            .shadow = .{ .color = .{ .a = 0.08 }, .blur = 18, .y = 6 },
            .layer = 3,
        }, "menu");
        defer c.end();
        for (menu_rows) |row| {
            ui.key(c, row.label);
            // A row tall enough for a thumb.
            const it = ui.pressable(c, .{
                .direction = .row,
                .width = .fill,
                .height = .{ .px = 44 },
                .padding = .xy(12, 0),
                .radius = 9,
                .align_items = .center,
                .control = true,
            }, p.hover);
            defer c.end();
            _ = c.leaf(.{ .grow = 1 }, .{ .text = .{ .str = row.label, .style = .{ .size = 14 }, .color = p.ink } }, null);
            if (it.clicked) {
                b.menu_open = false;
                b.runMenu(row.action);
                c.changed = true;
            }
        }
    }

    fn switcherView(b: *Browser, c: *ui.Context, top: f32, h: f32) void {
        const titles = c.alloc().alloc(switcher.Row, b.tabs.items.len) catch return;
        for (b.tabs.items, titles) |t, *row| row.* = .{ .title = t.title(), .url = t.url() };
        if (b.finder.view(c, 0, top, c.size.w, h, titles)) |i| {
            b.current = i;
            c.changed = true;
        }
    }

    fn findBar(b: *Browser, c: *ui.Context, top: f32) void {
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

    /// The window's title follows the live page.
    fn keepTitle(b: *Browser) void {
        const t = b.live() orelse return;
        const w = b.window orelse return;
        const s = t.title();
        const h = std.hash.Wyhash.hash(0, s);
        if (h == b.title_set) return;
        b.title_set = h;
        w.setTitle(s);
    }
};

/// What windows draw.
pub fn viewOf(b: *Browser, c: *ui.Context) void {
    b.view(c);
}

test {
    _ = strip;
    _ = omnibox;
    _ = address;
    _ = switcher;
    _ = box;
}
