//! A site: the scheme and the registrable domain (eTLD+1) of an address,
//! which is what one renderer process serves. Two pages of `a.example.com`
//! and `b.example.com` are one site (they may script each other through
//! `document.domain`-free cookies anyway); `example.com` and `example.co.uk`
//! are not the same, and neither is `http` and `https`.
//!
//! The suffix list is a subset of the public one (the common second levels
//! and the shared hosting domains), with the standard fallback: an unknown
//! name's suffix is its last label. A full list is data to bring later;
//! the algorithm here is the public suffix one.
const std = @import("std");

/// Multi-label public suffixes: a host ending in one needs a label more.
const suffixes = [_][]const u8{
    // Country second levels.
    "co.uk", "org.uk", "me.uk", "ac.uk", "gov.uk", "net.uk", "sch.uk", "ltd.uk", "plc.uk",
    "com.au", "net.au", "org.au", "edu.au", "gov.au", "id.au", "asn.au",
    "co.nz",  "net.nz", "org.nz", "govt.nz", "ac.nz", "geek.nz",
    "co.jp",  "ne.jp",  "or.jp", "go.jp",  "ac.jp",  "ad.jp", "ed.jp", "gr.jp", "lg.jp",
    "com.br", "net.br", "org.br", "gov.br", "edu.br",
    "com.cn", "net.cn", "org.cn", "gov.cn", "edu.cn", "ac.cn",
    "com.mx", "org.mx", "gob.mx", "edu.mx",
    "com.ar", "com.co", "com.pe", "com.ve", "com.ec", "com.uy", "com.py", "com.bo", "com.cl",
    "co.in",  "net.in", "org.in", "gov.in", "ac.in", "edu.in", "firm.in", "gen.in", "ind.in",
    "com.sg", "net.sg", "org.sg", "gov.sg", "edu.sg",
    "com.hk", "org.hk", "net.hk", "gov.hk", "edu.hk",
    "com.tw", "org.tw", "net.tw", "gov.tw", "edu.tw",
    "co.kr",  "or.kr",  "ne.kr", "go.kr", "ac.kr",
    "com.tr", "net.tr", "org.tr", "gov.tr", "edu.tr",
    "co.za",  "org.za", "gov.za", "net.za",
    "com.eg", "com.sa", "com.ua", "co.il", "org.il", "net.il", "gov.il", "ac.il",
    "com.pl", "net.pl", "org.pl", "gov.pl", "info.pl", "co.at", "or.at",
    "com.es", "org.es", "nom.es", "gob.es", "edu.es",
    "com.pt", "edu.pt", "gov.pt", "org.pt", "net.pt",
    "com.gr", "edu.gr", "gov.gr", "net.gr", "org.gr",
    // Shared hosting: each name under these is a site of its own.
    "github.io", "gitlab.io", "pages.dev", "appspot.com", "blogspot.com", "web.app",
    "firebaseapp.com", "herokuapp.com", "vercel.app", "netlify.app", "workers.dev",
    "glitch.me", "neocities.org", "000webhostapp.com",
};

/// The scheme and registrable domain of `url`, lowercased: what one
/// renderer serves. `file:` is one site (the user's own files); an address
/// with no domain (`data:`, `about:`, `blob:`) is a site of its own, so two
/// never share a process. The caller owns it.
pub fn key(a: std.mem.Allocator, url: []const u8) ![]u8 {
    const colon = std.mem.indexOfScalar(u8, url, ':') orelse return a.dupe(u8, url);
    const scheme = url[0..colon];
    if (std.ascii.eqlIgnoreCase(scheme, "file")) return a.dupe(u8, "file:");
    if (!std.ascii.eqlIgnoreCase(scheme, "http") and !std.ascii.eqlIgnoreCase(scheme, "https")) {
        const out = try std.fmt.allocPrint(a, "opaque:{s}", .{url});
        lower(out);
        return out;
    }
    const rest = if (url.len > colon + 3 and std.mem.eql(u8, url[colon + 1 .. colon + 3], "//")) url[colon + 3 ..] else return a.dupe(u8, url);
    const host = hostOf(rest);
    const out = try std.fmt.allocPrint(a, "{s}://{s}", .{ scheme, registrable(host) });
    lower(out);
    return out;
}

/// The host in an authority: no user info, no port, no brackets around IPv6.
fn hostOf(rest: []const u8) []const u8 {
    const end = std.mem.indexOfAny(u8, rest, "/?#") orelse rest.len;
    var authority = rest[0..end];
    if (std.mem.lastIndexOfScalar(u8, authority, '@')) |at| authority = authority[at + 1 ..];
    if (authority.len > 0 and authority[0] == '[') {
        const close = std.mem.indexOfScalar(u8, authority, ']') orelse return authority;
        return authority[1..close];
    }
    if (std.mem.lastIndexOfScalar(u8, authority, ':')) |port| authority = authority[0..port];
    return authority;
}

/// The registrable domain of `host`: its public suffix plus one label.
/// An address (IPv4 or IPv6) or a name without a dot is itself.
pub fn registrable(host_in: []const u8) []const u8 {
    var host = host_in;
    if (host.len > 0 and host[host.len - 1] == '.') host = host[0 .. host.len - 1];
    if (host.len == 0 or isAddress(host)) return host;
    var labels: usize = 1;
    var i: usize = 0;
    while (i < host.len) : (i += 1) labels += @intFromBool(host[i] == '.');
    var suffix: usize = 1; // the default rule: the last label
    for (suffixes) |s| {
        if (endsWithLabel(host, s)) suffix = @max(suffix, labelCount(s));
    }
    if (labels <= suffix) return host;
    // One label past the suffix: the dot before it starts the domain.
    var seen: usize = 0;
    i = host.len;
    while (i > 0) {
        i -= 1;
        if (host[i] != '.') continue;
        seen += 1;
        if (seen == suffix + 1) return host[i + 1 ..];
    }
    return host;
}

fn labelCount(name: []const u8) usize {
    var n: usize = 1;
    for (name) |ch| n += @intFromBool(ch == '.');
    return n;
}

/// Whether `host` is `suffix` or ends in it at a label boundary.
fn endsWithLabel(host: []const u8, suffix: []const u8) bool {
    if (host.len < suffix.len) return false;
    const tail = host[host.len - suffix.len ..];
    if (!std.ascii.eqlIgnoreCase(tail, suffix)) return false;
    return host.len == suffix.len or host[host.len - suffix.len - 1] == '.';
}

/// A dotted number (IPv4) or something with colons (IPv6): no labels.
fn isAddress(host: []const u8) bool {
    if (std.mem.indexOfScalar(u8, host, ':') != null) return true;
    var dots: usize = 0;
    for (host) |ch| {
        if (ch == '.') dots += 1 else if (!std.ascii.isDigit(ch)) return false;
    }
    return dots == 3;
}

fn lower(s: []u8) void {
    for (s) |*ch| ch.* = std.ascii.toLower(ch.*);
}

const testing = std.testing;

fn expectKey(url: []const u8, want: []const u8) !void {
    const got = try key(testing.allocator, url);
    defer testing.allocator.free(got);
    try testing.expectEqualStrings(want, got);
}

test "a site is its scheme and registrable domain" {
    try expectKey("https://example.com/a?b#c", "https://example.com");
    try expectKey("https://a.b.example.com/", "https://example.com");
    try expectKey("http://EXAMPLE.COM:8080/x", "http://example.com");
    try expectKey("https://example.com@evil.org/", "https://evil.org");
    try expectKey("https://user:pw@example.com/", "https://example.com");
    // A scheme is part of the site; a port is not.
    try expectKey("http://example.com/", "http://example.com");
    try expectKey("https://example.com:444/", "https://example.com");
}

test "the public suffix decides where the domain starts" {
    try expectKey("https://foo.co.uk/", "https://foo.co.uk");
    try expectKey("https://a.foo.co.uk/", "https://foo.co.uk");
    try expectKey("https://x.github.io/y", "https://x.github.io");
    try expectKey("https://y.x.github.io/", "https://x.github.io");
    // An unknown name's suffix is its last label.
    try expectKey("https://a.b.example/", "https://b.example");
    // Local names and addresses are themselves.
    try expectKey("http://localhost:3000/", "http://localhost");
    try expectKey("http://127.0.0.1:3000/", "http://127.0.0.1");
    try expectKey("http://[::1]:3000/", "http://::1");
    try expectKey("http://192.168.0.1/", "http://192.168.0.1");
}

test "files are one site and an opaque address is its own" {
    try expectKey("file:///tmp/a.html", "file:");
    const a = try key(testing.allocator, "data:text/html,<p>a");
    defer testing.allocator.free(a);
    const b = try key(testing.allocator, "data:text/html,<p>b");
    defer testing.allocator.free(b);
    try testing.expectEqualStrings(a, a);
    try testing.expect(!std.mem.eql(u8, a, b));
    try testing.expect(std.mem.startsWith(u8, a, "opaque:data:text/html"));
}
