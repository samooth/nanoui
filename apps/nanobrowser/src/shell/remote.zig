//! A tab's page in another process: the renderer child, the channel of
//! messages to it, and the shared frame it draws into. The browser side of
//! the boundary.
const std = @import("std");
const Io = std.Io;
const nanoui = @import("nanoui");
const client = @import("../client.zig");
const transport = @import("../transport.zig");
const shm = @import("../shm.zig");
pub const Point = struct { x: f32, y: f32 };

var next_id: u32 = 1;

pub const Remote = struct {
    /// Which renderer this is: an answer arriving later finds it by this,
    /// as the tab holding it may be gone.
    id: u32,
    gpa: std.mem.Allocator,
    child: std.process.Child,
    ch: transport.Channel,
    frame: shm.Frame,
    watch: ?nanoui.fdwatch.Watch = null,
    /// Who to ask for a frame when a message comes (the watch's handler runs
    /// without a frame of its own).
    browser: ?*anyopaque = null,
    /// A message came: read it at the next frame.
    ready: bool = false,
    /// The epoch of the frame last drawn.
    epoch: u32 = 0,
    /// What the page settled on, kept here (`Tab`'s when it has no page).
    url: std.ArrayList(u8) = .empty,
    title: std.ArrayList(u8) = .empty,
    /// The site this renderer serves (`site.zig`'s key): one per process.
    site: std.ArrayList(u8) = .empty,
    loading: bool = true,
    /// The pointer as last sent, so a move goes once.
    last_mouse: Point = .{ .x = -1e6, .y = -1e6 },
    /// Parked, and its page let go: a blank one is all it shows, so nothing
    /// of the old tab can arrive after a new one takes it.
    blank: bool = false,

    /// Starts a renderer for a page `w` by `h` points, drawing into a frame
    /// of its own. `wake` is called (outside a frame) when a message comes.
    pub fn start(gpa: std.mem.Allocator, io: Io, w: u32, h: u32, wake_ctx: ?*anyopaque, wake: nanoui.fdwatch.Handler) !*Remote {
        const r = try gpa.create(Remote);
        errdefer gpa.destroy(r);
        const exe = try std.process.executablePathAlloc(io, gpa);
        defer gpa.free(exe);
        var ends = try transport.Channel.pair(io);
        errdefer ends[1].close();
        // Room to grow: the shape inside follows the page's area, the mapping
        // stays (a new viewport writes the header, not the mapping).
        const frame = try shm.Frame.create(@max(w + w / 2, w), @max(h + h / 2, h));
        errdefer frame.close();
        frame.setShape(.{ .width = w, .height = h });
        var len_buf: [24]u8 = undefined;
        const len = try std.fmt.bufPrint(&len_buf, "{d}", .{frame.mem.len});
        const child = try std.process.spawn(io, .{
            .argv = &.{ exe, "--renderer", len },
            .stdin = .{ .file = .{ .handle = ends[0].fd, .flags = .{ .nonblocking = false } } },
            .stdout = .{ .file = .{ .handle = frame.fd, .flags = .{ .nonblocking = false } } },
        });
        ends[0].close();
        r.* = .{ .id = next_id, .gpa = gpa, .child = child, .ch = ends[1], .frame = frame };
        next_id +%= 1;
        r.browser = wake_ctx;
        // The handler's context is this, so it can mark it readable.
        r.watch = nanoui.fdwatch.readable(r.ch.fd, r, wake) catch null;
        return r;
    }

    pub fn stop(r: *Remote) void {
        if (r.watch) |w| w.cancel();
        r.ch.close();
        _ = r.child.wait(r.ch.io) catch {};
        r.frame.close();
        r.url.deinit(r.gpa);
        r.title.deinit(r.gpa);
        r.site.deinit(r.gpa);
        const gpa = r.gpa;
        gpa.destroy(r);
    }

    pub fn send(r: *Remote, msg: client.WindowMessage) void {
        const bytes = client.encodeIn(r.gpa, msg) catch return;
        defer r.gpa.free(bytes);
        r.ch.send(bytes) catch {};
    }

    /// The next message from the renderer, in `buf` (the caller keeps it
    /// while it reads it), or null when none waits.
    pub fn next(r: *Remote, buf: []u8) ?client.Message {
        if (!r.ready) return null;
        var fds = [_]std.posix.pollfd{.{ .fd = r.ch.fd, .events = std.posix.POLL.IN, .revents = 0 }};
        const waiting = std.posix.poll(&fds, 0) catch 0;
        if (waiting == 0) {
            r.ready = false;
            return null;
        }
        const bytes = r.ch.recv(buf) catch {
            r.ready = false;
            return null;
        };
        return (client.decode(bytes) catch return null).message;
    }

    /// A name for the frame as it is: an image is cached by its key.
    pub fn key(r: *Remote, out: []u8) []const u8 {
        return std.fmt.bufPrint(out, "renderer-frame-{d}-{d}", .{ r.id, @as(*const Remote, r).frame.header().epoch }) catch "renderer-frame";
    }

    /// The view the page draws: false when the mapping is too small and a
    /// renderer with a bigger frame is needed.
    pub fn reshape(r: *Remote, s: shm.Shape) bool {
        if (!r.frame.fits(s)) return false;
        r.frame.setShape(s);
        return true;
    }

    pub fn setUrl(r: *Remote, url: []const u8) void {
        r.url.clearRetainingCapacity();
        r.url.appendSlice(r.gpa, url) catch {};
    }

    pub fn setTitle(r: *Remote, title: []const u8) void {
        r.title.clearRetainingCapacity();
        r.title.appendSlice(r.gpa, title) catch {};
    }

    /// The site it serves now: one renderer, one site.
    pub fn setSite(r: *Remote, site_key: []const u8) void {
        r.site.clearRetainingCapacity();
        r.site.appendSlice(r.gpa, site_key) catch {};
    }

    /// Whether it is the renderer for `site_key` (a fresh one serves none yet).
    pub fn serves(r: *const Remote, site_key: []const u8) bool {
        return r.site.items.len == 0 or std.mem.eql(u8, r.site.items, site_key);
    }

    /// Parked for a later tab of its site: its page is let go (a blank one
    /// replaces it), and what comes before that is read and dropped
    /// (`remote_io.drainParked`) until the blank page says it loaded.
    pub fn idle(r: *Remote) void {
        r.blank = false;
        r.ready = true;
        r.send(.{ .navigate = .{ .url = "about:blank" } });
    }

    /// A tab takes it again: the frame at the tab's size (false if it
    /// can't grow there), and nothing of the old one shown.
    pub fn adopt(r: *Remote, shape: shm.Shape) bool {
        if (!r.reshape(shape)) return false;
        r.blank = false;
        r.ready = false;
        r.loading = true;
        r.setUrl("");
        r.setTitle("");
        r.last_mouse = .{ .x = -1e6, .y = -1e6 };
        return true;
    }
};

/// An iframe in a renderer of its own (OOPIF), as the browser keeps it: the
/// number its parent knows it by, the renderer, and where the parent placed
/// it in its own points.
pub const FrameRemote = struct {
    id: u32,
    /// The renderer whose page draws the iframe's box (a tab's, or another
    /// frame's: frames nest).
    owner: *Remote,
    remote: *Remote,
    /// Where it is in the window, as last told; a 0 size is not shown.
    rect: client.Rect = .{},
    /// Where that is in the window, while the pointer walks the frames.
    origin: Point = .{ .x = 0, .y = 0 },

    pub fn stop(f: *FrameRemote) void {
        const gpa = f.remote.gpa;
        f.remote.stop();
        gpa.destroy(f);
    }
};
