//! Shared memory for a renderer's frames: one side makes it and draws into
//! it, the other maps the same memory and reads what was published. The
//! transport carries the small messages; the pixels go here.
const std = @import("std");
const builtin = @import("builtin");
const posix = std.posix;

/// What a frame says of itself: where the pixels are, and which frame they are.
pub const Header = extern struct {
    /// Bumped by the drawing side when a frame is complete, read by the other.
    /// Atomic: a plain field so the struct stays extern, with atomic loads and
    /// stores on it.
    epoch: u32 = 0,
    /// A seqlock over the shape: odd while it is written, even when settled.
    shape_seq: u32 = 0,
    /// The view now drawn: at most the mapping's columns and rows.
    width: u32 = 0,
    height: u32 = 0,
    /// Bytes a row of the mapping: four a pixel, BGRA as the rasterizer writes
    /// them. It does not change with the shape.
    stride: u32 = 0,
    /// Rows the mapping holds.
    rows: u32 = 0,
};

/// The view a frame draws: what the window gives the page.
pub const Shape = struct { width: u32, height: u32 };

/// A frame of pixels after the header, mapped.
pub const Frame = struct {
    fd: posix.fd_t,
    mem: []align(std.heap.page_size_min) u8,

    pub fn header(f: Frame) *Header {
        return @ptrCast(&f.mem[0]);
    }

    pub fn pixels(f: Frame) []u8 {
        const h = f.header();
        return f.mem[@sizeOf(Header)..][0 .. h.stride * h.height];
    }

    /// The shape now drawn, read so that no half-written one comes back.
    pub fn shape(f: Frame) Shape {
        const h = f.header();
        while (true) {
            const a = @atomicLoad(u32, &h.shape_seq, .acquire);
            if (a % 2 == 1) continue;
            const s: Shape = .{ .width = h.width, .height = h.height };
            if (a == @atomicLoad(u32, &h.shape_seq, .acquire)) return s;
        }
    }

    /// Changes the view drawn, not the mapping: the writer sees it whole.
    pub fn setShape(f: Frame, s: Shape) void {
        const h = f.header();
        const seq = @atomicLoad(u32, &h.shape_seq, .monotonic);
        @atomicStore(u32, &h.shape_seq, seq +% 1, .release);
        h.width = s.width;
        h.height = s.height;
        @atomicStore(u32, &h.shape_seq, seq +% 2, .release);
    }

    /// What the mapping can hold, at most.
    pub fn room(f: Frame) Shape {
        const h = f.header();
        return .{ .width = h.stride / 4, .height = h.rows };
    }

    pub fn fits(f: Frame, s: Shape) bool {
        const room_ = f.room();
        return s.width <= room_.width and s.height <= room_.height;
    }

    /// How long a mapping of `w` by `h` is.
    pub fn length(w: u32, h: u32) usize {
        return @sizeOf(Header) + w * 4 * h;
    }

    /// Makes one, `w` by `h`, for another process to map by this `fd`.
    pub fn create(w: u32, h: u32) !Frame {
        const len = length(w, h);
        const fd = switch (builtin.os.tag) {
            .linux => try posix.memfd_create("nanoui-frame", 0),
            .macos, .ios => blk: {
                var name_buf: [64]u8 = undefined;
                const name = try std.fmt.bufPrintZ(&name_buf, "/nanoui-frame-{d}-{d}", .{ std.c.getpid(), std.crypto.random.int(u32) });
                const fd = std.c.shm_open(name, std.c.O.RDWR | std.c.O.CREAT | std.c.O.EXCL, 0o600);
                if (fd < 0) return error.SharedMemoryFailed;
                _ = std.c.shm_unlink(name);
                break :blk fd;
            },
            else => return error.Unsupported,
        };
        errdefer _ = std.c.close(fd);
        if (std.c.ftruncate(fd, @intCast(len)) != 0) return error.SharedMemoryFailed;
        const f: Frame = .{ .fd = fd, .mem = try posix.mmap(null, len, .{ .READ = true, .WRITE = true }, .{ .TYPE = .SHARED }, fd, 0) };
        f.header().* = .{ .width = w, .height = h, .stride = w * 4, .rows = h };
        return f;
    }

    /// The same memory, from a descriptor already open (`len` bytes).
    pub fn open(fd: posix.fd_t, len: usize) !Frame {
        return .{ .fd = fd, .mem = try posix.mmap(null, len, .{ .READ = true, .WRITE = true }, .{ .TYPE = .SHARED }, fd, 0) };
    }

    /// The frame is whole: whoever reads sees it after this.
    pub fn publish(f: Frame) void {
        _ = @atomicRmw(u32, &f.header().epoch, .Add, 1, .release);
    }

    /// Waits for a frame other than `seen` (spinning: a frame at a time),
    /// and gives its epoch.
    pub fn wait(f: Frame, seen: u32) u32 {
        while (true) {
            const now = @atomicLoad(u32, &f.header().epoch, .acquire);
            if (now != seen) return now;
            std.atomic.spinLoopHint();
        }
    }

    /// Unmaps; the descriptor is whose it was (a child's inherited one is not).
    pub fn closeMapping(f: Frame) void {
        posix.munmap(f.mem);
    }

    pub fn close(f: Frame) void {
        posix.munmap(f.mem);
        _ = std.c.close(f.fd);
    }
};

const testing = std.testing;

test "a frame's shape changes without remapping, read whole" {
    var f = try Frame.create(8, 4);
    defer f.close();
    try testing.expectEqual(Shape{ .width = 8, .height = 4 }, f.shape());
    f.setShape(.{ .width = 5, .height = 3 });
    try testing.expectEqual(Shape{ .width = 5, .height = 3 }, f.shape());
    try testing.expect(f.fits(.{ .width = 8, .height = 4 }));
    try testing.expect(!f.fits(.{ .width = 9, .height = 4 }));
    try testing.expectEqual(Shape{ .width = 8, .height = 4 }, f.room());
}

test "a frame is written by one mapping and read by the other" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    var f = try Frame.create(8, 4);
    defer f.close();
    try testing.expectEqual(@as(u32, 8), f.header().width);
    try testing.expectEqual(@as(u32, 32), f.header().stride);
    try testing.expectEqual(Frame.length(8, 4), f.mem.len);
    // Another mapping of the same memory, as another process would have.
    const other = try Frame.open(f.fd, f.mem.len);
    defer other.closeMapping();
    @memset(f.pixels(), 7);
    f.publish();
    try testing.expectEqual(@as(u32, 1), other.wait(0));
    try testing.expectEqual(@as(u8, 7), other.pixels()[0]);
    try testing.expectEqualSlices(u8, f.pixels(), other.pixels());
    @memset(other.pixels(), 9);
    other.publish();
    try testing.expectEqual(@as(u32, 2), f.wait(1));
    try testing.expectEqual(@as(u8, 9), f.pixels()[31]);
}
