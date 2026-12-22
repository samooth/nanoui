//! HTTP from a renderer: the request goes to the browser process, which has
//! the network, and the answer comes back on the channel to its callback.
//! Outside a renderer these are http's own functions.
const std = @import("std");
const nanoui = @import("nanoui");
const http = nanoui.http;
const client = @import("client.zig");
const transport = @import("transport.zig");

const Waiter = struct {
    ctx: *anyopaque,
    call: *const fn (*anyopaque, http.Response) void,
};

var channel: ?*transport.Channel = null;
var gpa: std.mem.Allocator = undefined;
var next_id: u32 = 1;
var waiting: std.AutoHashMapUnmanaged(u32, Waiter) = .empty;

/// In a renderer: requests go to `ch`, answered by the process at its other end.
pub fn enable(a: std.mem.Allocator, ch: *transport.Channel) void {
    gpa = a;
    channel = ch;
}

/// The renderer stops: what waited for an answer no longer can get one.
pub fn deinit() void {
    waiting.deinit(gpa);
    waiting = .empty;
    channel = null;
}

/// http.fetch; in a renderer, the same request sent over the channel.
pub fn fetch(a: std.mem.Allocator, req: http.Request, ctx: anytype, comptime done: fn (@TypeOf(ctx), http.Response) void) void {
    // A data: URL is its own bytes: nothing for the browser to do.
    const ch = channel orelse return http.fetch(a, req, ctx, done);
    if (std.ascii.startsWithIgnoreCase(req.url, "data:")) return http.fetch(a, req, ctx, done);
    const Ctx = @TypeOf(ctx);
    if (comptime @typeInfo(Ctx) != .pointer) @compileError("a fetch context must be a pointer");
    const Call = struct {
        fn call(p: *anyopaque, r: http.Response) void {
            done(@as(Ctx, @ptrCast(@alignCast(p))), r);
        }
    };
    const id = next_id;
    next_id +%= 1;
    waiting.put(gpa, id, .{ .ctx = @ptrCast(ctx), .call = Call.call }) catch return;
    var msg: client.Fetch = .{
        .id = id,
        .url = req.url,
        .method = req.method,
        .body = req.body,
        .timeout_ms = @intFromFloat(@max(0, req.timeout) * 1000),
    };
    for (req.headers) |h| {
        if (msg.header_count == client.max_headers) break;
        msg.headers[msg.header_count] = .{ .name = h.name, .value = h.value };
        msg.header_count += 1;
    }
    const bytes = client.encode(gpa, 0, .{ .fetch = msg }) catch {
        _ = waiting.remove(id);
        return;
    };
    defer gpa.free(bytes);
    ch.send(bytes) catch {
        _ = waiting.remove(id);
    };
}

/// An answer the browser sent: its callback runs now, once, and the body is
/// valid only while it does (as http.Response promises).
pub fn answered(f: client.FetchDone) void {
    const w = waiting.fetchRemove(f.id) orelse return;
    var headers: [client.max_headers]http.Header = undefined;
    for (f.head(), 0..) |h, i| headers[i] = .{ .name = h.name, .value = h.value };
    w.value.call(w.value.ctx, .{
        .status = f.status,
        .body = f.body,
        .err = f.err,
        .headers = headers[0..f.header_count],
        .url = f.url,
    });
}
