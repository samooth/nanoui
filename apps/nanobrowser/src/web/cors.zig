//! Cross-Origin Resource Sharing: which requests are simple (no
//! preflight), what a preflight answer must say, and whether an answer may
//! be read at all.
const std = @import("std");
const http = @import("nanoui").http;
const Header = http.Header;

/// Whether a header is on CORS's safelist: simple requests may carry it.
pub fn safelisted(h: Header) bool {
    const value = std.mem.trim(u8, h.value, " \t");
    const eq = std.ascii.eqlIgnoreCase;
    if (eq(h.name, "accept") or eq(h.name, "accept-language") or eq(h.name, "content-language")) return true;
    if (eq(h.name, "content-type")) {
        return eq(value, "application/x-www-form-urlencoded") or
            std.ascii.startsWithIgnoreCase(value, "multipart/form-data") or
            std.ascii.startsWithIgnoreCase(value, "text/plain");
    }
    // A simple range: bytes, one range.
    if (eq(h.name, "range")) return std.ascii.startsWithIgnoreCase(value, "bytes=") and std.mem.indexOfScalar(u8, value, ',') == null;
    return false;
}

/// Whether a request is simple: a method of the three, and only safelisted
/// headers. Anything else is asked about first.
pub fn simple(method: []const u8, headers: []const Header) bool {
    const eq = std.ascii.eqlIgnoreCase;
    if (!(eq(method, "GET") or eq(method, "HEAD") or eq(method, "POST"))) return false;
    for (headers) |h| if (!safelisted(h)) return false;
    return true;
}

/// The non-safelisted header names, lowercased, sorted and once each, comma
/// separated: what a preflight asks about. Empty when none.
pub fn requestHeaders(a: std.mem.Allocator, headers: []const Header) ![]const u8 {
    var names: std.ArrayList([]const u8) = .empty;
    defer names.deinit(a);
    for (headers) |h| if (!safelisted(h)) try names.append(a, h.name);
    std.mem.sort([]const u8, names.items, {}, struct {
        fn less(_: void, x: []const u8, y: []const u8) bool {
            return std.mem.lessThan(u8, x, y);
        }
    }.less);
    var out: std.ArrayList(u8) = .empty;
    for (names.items, 0..) |n, i| {
        var seen = false;
        for (names.items[0..i]) |m| {
            if (std.ascii.eqlIgnoreCase(m, n)) seen = true;
        }
        if (seen) continue;
        if (out.items.len > 0) try out.appendSlice(a, ", ");
        for (n) |ch| try out.append(a, std.ascii.toLower(ch));
    }
    return out.toOwnedSlice(a);
}

/// Whether `allow` (a comma separated list) names `word`.
fn listed(allow: []const u8, word: []const u8) bool {
    var it = std.mem.splitScalar(u8, allow, ',');
    while (it.next()) |raw| {
        if (std.ascii.eqlIgnoreCase(std.mem.trim(u8, raw, " \t"), word)) return true;
    }
    return false;
}

fn credentialsAllowed(res: http.Response) bool {
    const v = res.header("access-control-allow-credentials") orelse return false;
    return std.ascii.eqlIgnoreCase(std.mem.trim(u8, v, " \t"), "true");
}

/// `page_origin` is `origin` of the page asking, or "null": what an
/// Allow-Origin must name.
fn originAllowed(page_origin: []const u8, res: http.Response, credentials: bool) bool {
    const allow = res.header("access-control-allow-origin") orelse return false;
    const trimmed = std.mem.trim(u8, allow, " \t");
    if (std.mem.eql(u8, trimmed, "*")) return !credentials;
    if (!std.ascii.eqlIgnoreCase(trimmed, page_origin)) return false;
    if (credentials and !credentialsAllowed(res)) return false;
    return true;
}

/// Whether a preflight answer lets `method`, with the headers asked about,
/// go: a 2xx, this page allowed, the method and every header named.
pub fn preflightAllows(page_origin: []const u8, res: http.Response, method: []const u8, asked_headers: []const u8, credentials: bool) bool {
    if (res.status < 200 or res.status >= 300) return false;
    if (!originAllowed(page_origin, res, credentials)) return false;
    const methods = res.header("access-control-allow-methods") orelse return false;
    if (!listed(methods, method)) return false;
    if (asked_headers.len > 0) {
        const allow = res.header("access-control-allow-headers") orelse return false;
        var it = std.mem.splitScalar(u8, asked_headers, ',');
        while (it.next()) |raw| {
            const name = std.mem.trim(u8, raw, " ");
            if (name.len > 0 and !listed(allow, name)) return false;
        }
    }
    return true;
}

/// Whether a cross-origin answer may be read: this page allowed, as
/// `preflightAllows` asks.
pub fn readable(page_origin: []const u8, res: http.Response, credentials: bool) bool {
    return originAllowed(page_origin, res, credentials);
}

test "simple requests: the three methods, and the safelist" {
    const of = struct {
        fn f(name: []const u8, value: []const u8) Header {
            return .{ .name = name, .value = value };
        }
    }.f;
    try std.testing.expect(simple("GET", &.{}));
    try std.testing.expect(simple("POST", &.{of("content-type", "text/plain")}));
    try std.testing.expect(simple("POST", &.{of("content-type", "application/x-www-form-urlencoded")}));
    try std.testing.expect(!simple("PUT", &.{}));
    try std.testing.expect(!simple("POST", &.{of("content-type", "application/json")}));
    try std.testing.expect(!simple("GET", &.{of("x-mine", "1")}));
}

test "the preflight's header list is lowercased, sorted, once each" {
    var a = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer a.deinit();
    const Z = struct {
        fn of(name: []const u8, value: []const u8) Header {
            return .{ .name = name, .value = value };
        }
    }.of;
    try std.testing.expectEqualStrings("", try requestHeaders(a.allocator(), &.{Z("Accept", "*/*")}));
    try std.testing.expectEqualStrings("content-type, x-a, x-b", try requestHeaders(a.allocator(), &.{ Z("X-B", "1"), Z("Content-Type", "application/json"), Z("X-A", "2"), Z("x-a", "3") }));
}

test "a preflight answer: origin, method, headers" {
    const res = http.Response{
        .status = 204,
        .body = "",
        .url = "https://api.example/x",
        .headers = &.{
            .{ .name = "Access-Control-Allow-Origin", .value = "https://page.example" },
            .{ .name = "Access-Control-Allow-Methods", .value = "GET, PUT" },
            .{ .name = "Access-Control-Allow-Headers", .value = "x-mine, content-type" },
        },
    };
    try std.testing.expect(preflightAllows("https://page.example", res, "PUT", "x-mine, content-type", false));
    try std.testing.expect(preflightAllows("https://page.example", res, "PUT", "", false));
    try std.testing.expect(!preflightAllows("https://other.example", res, "PUT", "x-mine", false));
    try std.testing.expect(!preflightAllows("https://page.example", res, "DELETE", "", false));
    try std.testing.expect(!preflightAllows("https://page.example", res, "PUT", "x-other", false));
    // Credentials: "*" is no answer, and Allow-Credentials must say yes.
    const star = http.Response{ .status = 200, .body = "", .headers = &.{.{ .name = "access-control-allow-origin", .value = "*" }} };
    try std.testing.expect(originAllowed("https://page.example", star, false));
    try std.testing.expect(!originAllowed("https://page.example", star, true));
}
