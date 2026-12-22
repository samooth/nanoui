//! Files from a renderer: the request goes to the browser process, which has
//! the user's files, and the bytes come back on the channel to the reader
//! that asked, a piece at a time. Outside a renderer, callers read the disk
//! as they always did.
const std = @import("std");
const client = @import("client.zig");
const transport = @import("transport.zig");
const Page = @import("page.zig").Page;

const Waiter = struct {
    ctx: *anyopaque,
    call: *const fn (*anyopaque, []const u8, []const u8, []const u8) void,
    /// What came so far: a file crosses in pieces.
    body: std.ArrayList(u8) = .empty,
};

var channel: ?*transport.Channel = null;
var gpa: std.mem.Allocator = undefined;
var next_id: u32 = 1;
var waiting: std.AutoHashMapUnmanaged(u32, Waiter) = .empty;

/// In a renderer: files are read by the process at `ch`'s other end.
pub fn enable(a: std.mem.Allocator, ch: *transport.Channel) void {
    gpa = a;
    channel = ch;
}

/// Whether reads go through the browser (a renderer) rather than the disk.
pub fn remote() bool {
    return channel != null;
}

/// The renderer stops: what waited for a file no longer can get it.
pub fn deinit() void {
    var it = waiting.valueIterator();
    while (it.next()) |w| w.body.deinit(gpa);
    waiting.deinit(gpa);
    waiting = .empty;
    channel = null;
}

/// A `file://` address the page needs: read here when this process has the
/// disk (no renderer), else by the browser, whose answer draws the document.
pub fn request(p: *Page, url: []const u8) void {
    if (!remote()) return local(p, url);
    // The page is kept while the answer is on its way.
    p.pending += 1;
    read(url, p, arrived);
}

fn arrived(p: *Page, url: []const u8, body: []const u8, err: []const u8) void {
    p.pending -= 1;
    if (p.dead) return p.maybeFree();
    if (err.len > 0) return p.documentArrived(0, "", url, "", err);
    p.documentArrived(200, body, url, kindOf(url), "");
}

fn local(p: *Page, url: []const u8) void {
    const path = url["file://".len..];
    const io = std.Io.Threaded.global_single_threaded.io();
    const alloc = p.gpa;
    const body = std.Io.Dir.cwd().readFileAlloc(io, path, alloc, .limited(64 << 20)) catch |e| {
        return p.documentArrived(0, "", url, "", @errorName(e));
    };
    defer alloc.free(body);
    p.documentArrived(200, body, url, kindOf(url), "");
}

fn kindOf(url: []const u8) []const u8 {
    return if (std.mem.endsWith(u8, url, ".txt")) "text/plain" else "";
}

/// Asks the browser for `url`; `done(ctx, url, body, err)` runs once, with
/// the body valid only while it does.
pub fn read(url: []const u8, ctx: anytype, comptime done: fn (@TypeOf(ctx), []const u8, []const u8, []const u8) void) void {
    const ch = channel orelse return;
    const Ctx = @TypeOf(ctx);
    if (comptime @typeInfo(Ctx) != .pointer) @compileError("a file read's context must be a pointer");
    const Call = struct {
        fn call(p: *anyopaque, url_: []const u8, body: []const u8, err: []const u8) void {
            done(@as(Ctx, @ptrCast(@alignCast(p))), url_, body, err);
        }
    };
    const id = next_id;
    next_id +%= 1;
    waiting.put(gpa, id, .{ .ctx = @ptrCast(ctx), .call = Call.call }) catch return done(ctx, url, "", "OutOfMemory");
    const bytes = client.encode(gpa, 0, .{ .read_file = .{ .id = id, .url = url } }) catch {
        _ = waiting.remove(id);
        return done(ctx, url, "", "OutOfMemory");
    };
    defer gpa.free(bytes);
    ch.send(bytes) catch {
        _ = waiting.remove(id);
        done(ctx, url, "", "ChannelClosed");
    };
}

/// A piece the browser sent: kept, and the reader called once it is all there.
pub fn answered(f: client.FileData) void {
    const entry = waiting.getPtr(f.id) orelse return;
    if (f.err.len > 0) {
        var w = waiting.fetchRemove(f.id).?;
        w.value.body.deinit(gpa);
        return w.value.call(w.value.ctx, f.url, "", f.err);
    }
    entry.body.appendSlice(gpa, f.body) catch {
        var w = waiting.fetchRemove(f.id).?;
        w.value.body.deinit(gpa);
        return w.value.call(w.value.ctx, f.url, "", "OutOfMemory");
    };
    if (!f.last) return;
    var w = waiting.fetchRemove(f.id).?;
    defer w.value.body.deinit(gpa);
    w.value.call(w.value.ctx, f.url, w.value.body.items, "");
}
