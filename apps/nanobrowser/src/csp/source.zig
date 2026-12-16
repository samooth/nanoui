//! A CSP source list: what one directive allows, and whether a URL, an
//! inline script or `eval` matches it. CSP3's "source lists" and "does url
//! match expression" are the reference; the scheme-upgrade and wildcard
//! rules are the ones pages rely on.
const std = @import("std");
const Allocator = std.mem.Allocator;

/// A URL, as far as matching needs it.
pub const Url = struct {
    scheme: []const u8 = "",
    host: []const u8 = "",
    /// The port written out, if one was.
    port: ?u16 = null,
    /// From its first '/' on; "" for none.
    path: []const u8 = "",

    pub fn parse(s: []const u8) Url {
        const colon = std.mem.indexOfScalar(u8, s, ':') orelse return .{ .path = s };
        const scheme = s[0..colon];
        var out: Url = .{ .scheme = scheme };
        var rest = s[colon + 1 ..];
        if (std.mem.startsWith(u8, rest, "//")) {
            rest = rest[2..];
            const end = std.mem.indexOfAny(u8, rest, "/?#") orelse rest.len;
            var authority = rest[0..end];
            rest = rest[end..];
            if (std.mem.lastIndexOfScalar(u8, authority, '@')) |at| authority = authority[at + 1 ..];
            // "[::1]:8080", "host:8080".
            const close = if (authority.len > 0 and authority[0] == '[') std.mem.indexOfScalar(u8, authority, ']') else null;
            const colon_from = if (close) |c| c else 0;
            if (std.mem.lastIndexOfScalar(u8, authority, ':')) |c| if (c > colon_from) {
                out.port = std.fmt.parseInt(u16, authority[c + 1 ..], 10) catch null;
                authority = authority[0..c];
            };
            out.host = if (close != null) authority[1 .. authority.len - 1] else authority;
        }
        const hash = std.mem.indexOfScalar(u8, rest, '#') orelse rest.len;
        const query = std.mem.indexOfScalar(u8, rest[0..hash], '?') orelse hash;
        out.path = rest[0..query];
        return out;
    }

    /// The port a URL has when it writes none.
    pub fn defaultPort(u: Url) ?u16 {
        const s = u.scheme;
        if (std.ascii.eqlIgnoreCase(s, "http") or std.ascii.eqlIgnoreCase(s, "ws")) return 80;
        if (std.ascii.eqlIgnoreCase(s, "https") or std.ascii.eqlIgnoreCase(s, "wss")) return 443;
        if (std.ascii.eqlIgnoreCase(s, "ftp")) return 21;
        return null;
    }

    pub fn portOr(u: Url, other: u16) u16 {
        return u.port orelse u.defaultPort() orelse other;
    }
};

/// The port of a source expression: left out, any, or one.
pub const Port = union(enum) { none, any, at: u16 };

pub const Host = struct {
    scheme: ?[]const u8 = null,
    host: []const u8 = "",
    port: Port = .none,
    path: ?[]const u8 = null,
};

/// One entry of a source list.
pub const Source = union(enum) {
    none,
    self_,
    star,
    /// "https:"
    scheme: []const u8,
    host: Host,
};

pub const HashAlgo = enum { sha256, sha384, sha512 };

pub const Hash = struct {
    algo: HashAlgo,
    /// The digest, base64.
    value: []const u8,
};

pub const List = struct {
    sources: []const Source = &.{},
    unsafe_inline: bool = false,
    unsafe_eval: bool = false,
    strict_dynamic: bool = false,
    wasm_unsafe_eval: bool = false,
    nonces: []const []const u8 = &.{},
    hashes: []const Hash = &.{},

    /// The list's entries, split on whitespace. Anything it doesn't know is
    /// skipped, as browsers do; keywords are case-sensitive, hosts are not.
    pub fn parse(arena: Allocator, text: []const u8) Allocator.Error!List {
        var out: List = .{};
        var sources: std.ArrayList(Source) = .empty;
        var nonces: std.ArrayList([]const u8) = .empty;
        var hashes: std.ArrayList(Hash) = .empty;
        var it = std.mem.tokenizeAny(u8, text, " \t\r\n\x0c");
        while (it.next()) |raw| {
            const token = raw;
            if (std.mem.eql(u8, token, "'none'")) {
                try sources.append(arena, .none);
            } else if (std.mem.eql(u8, token, "'self'")) {
                try sources.append(arena, .self_);
            } else if (std.mem.eql(u8, token, "'unsafe-inline'")) {
                out.unsafe_inline = true;
            } else if (std.mem.eql(u8, token, "'unsafe-eval'")) {
                out.unsafe_eval = true;
            } else if (std.mem.eql(u8, token, "'strict-dynamic'")) {
                out.strict_dynamic = true;
            } else if (std.mem.eql(u8, token, "'wasm-unsafe-eval'")) {
                out.wasm_unsafe_eval = true;
            } else if (std.mem.startsWith(u8, token, "'nonce-") and std.mem.endsWith(u8, token, "'")) {
                try nonces.append(arena, try arena.dupe(u8, token["'nonce-".len .. token.len - 1]));
            } else if (std.mem.startsWith(u8, token, "'") and std.mem.indexOfScalar(u8, token, '-') != null) {
                // 'sha256-…', 'sha384-…', 'sha512-…'
                const dash = std.mem.indexOfScalar(u8, token, '-').?;
                const algo: HashAlgo = if (std.mem.eql(u8, token[1..dash], "sha256")) .sha256 else if (std.mem.eql(u8, token[1..dash], "sha384")) .sha384 else if (std.mem.eql(u8, token[1..dash], "sha512")) .sha512 else continue;
                try hashes.append(arena, .{ .algo = algo, .value = try arena.dupe(u8, token[dash + 1 .. token.len - 1]) });
            } else if (std.mem.eql(u8, token, "*")) {
                try sources.append(arena, .star);
            } else if (token.len > 1 and token[token.len - 1] == ':' and std.mem.indexOfAny(u8, token[0 .. token.len - 1], "/") == null) {
                try sources.append(arena, .{ .scheme = try arena.dupe(u8, token[0 .. token.len - 1]) });
            } else if (hostOf(token)) |h| {
                try sources.append(arena, .{ .host = h });
            }
        }
        out.sources = sources.items;
        out.nonces = nonces.items;
        out.hashes = hashes.items;
        return out;
    }

    /// "https://a.b:80/c" → its parts; a bare "a.b" has no scheme or path.
    fn hostOf(token: []const u8) ?Host {
        var rest = token;
        var h: Host = .{};
        if (std.mem.indexOf(u8, rest, "://")) |sep| {
            const scheme = rest[0..sep];
            if (!isScheme(scheme)) return null;
            h.scheme = scheme;
            rest = rest[sep + 3 ..];
        }
        const end = std.mem.indexOfAny(u8, rest, "/") orelse rest.len;
        var authority = rest[0..end];
        if (end < rest.len) h.path = rest[end..];
        if (authority.len == 0) return null;
        if (std.mem.lastIndexOfScalar(u8, authority, ':')) |colon| {
            const port = authority[colon + 1 ..];
            if (std.mem.eql(u8, port, "*")) {
                h.port = .any;
                authority = authority[0..colon];
            } else if (std.fmt.parseInt(u16, port, 10)) |n| {
                h.port = .{ .at = n };
                authority = authority[0..colon];
            } else |_| {}
        }
        h.host = authority;
        return h;
    }

    fn isScheme(s: []const u8) bool {
        if (s.len == 0 or !std.ascii.isAlphabetic(s[0])) return false;
        for (s[1..]) |ch| if (!(std.ascii.isAlphanumeric(ch) or ch == '+' or ch == '-' or ch == '.')) return false;
        return true;
    }

    /// Whether `url` is one the list allows, coming from a document at `self`.
    pub fn allowsUrl(l: List, self: []const u8, url: []const u8) bool {
        const s = Url.parse(self);
        const u = Url.parse(url);
        for (l.sources) |src| switch (src) {
            .none => {},
            .star => if (isNetworkScheme(u.scheme)) return true,
            .self_ => if (selfMatches(s, u)) return true,
            .scheme => |sc| if (schemeMatches(sc, u.scheme)) return true,
            .host => |h| if (hostMatches(h, s, u)) return true,
        };
        return false;
    }

    /// Whether an inline script, style or handler of `text` may run: its
    /// nonce or a hash of it, else `'unsafe-inline'` when neither is listed.
    pub fn allowsInline(l: List, text: []const u8, nonce: ?[]const u8) bool {
        if (nonce) |n| for (l.nonces) |want| if (std.mem.eql(u8, want, n)) return true;
        if (l.hashes.len > 0) for (l.hashes) |h| if (hashMatches(h, text)) return true;
        if (l.nonces.len > 0 or l.hashes.len > 0) return false;
        return l.unsafe_inline;
    }

    pub fn allowsEval(l: List) bool {
        return l.unsafe_eval;
    }

    pub fn hasNonce(l: List, nonce: []const u8) bool {
        for (l.nonces) |n| if (std.mem.eql(u8, n, nonce)) return true;
        return false;
    }
};

/// Whether `host` is trustworthy without TLS: loopback, by name or address.
pub fn trustworthyHost(host: []const u8) bool {
    if (std.ascii.eqlIgnoreCase(host, "localhost") or std.ascii.endsWithIgnoreCase(host, ".localhost")) return true;
    if (std.mem.startsWith(u8, host, "127.")) return true;
    if (std.mem.eql(u8, host, "[::1]") or std.mem.eql(u8, host, "::1")) return true;
    return false;
}

/// `url` with an insecure scheme made secure (http→https, ws→wss), as
/// `upgrade-insecure-requests` asks: unchanged when it already is, when it is
/// a trustworthy origin (loopback), or when it is no network URL at all.
pub fn upgrade(arena: Allocator, url: []const u8) Allocator.Error![]const u8 {
    const u = Url.parse(url);
    if (trustworthyHost(u.host)) return url;
    const secure: []const u8 = if (std.ascii.eqlIgnoreCase(u.scheme, "http")) "https" else if (std.ascii.eqlIgnoreCase(u.scheme, "ws")) "wss" else return url;
    const colon = std.mem.indexOfScalar(u8, url, ':') orelse return url;
    return std.fmt.allocPrint(arena, "{s}{s}", .{ secure, url[colon..] });
}

fn isNetworkScheme(s: []const u8) bool {
    for ([_][]const u8{ "http", "https", "ws", "wss", "ftp" }) |n| if (std.ascii.eqlIgnoreCase(s, n)) return true;
    return false;
}

/// Scheme-part matching: equal, or an upgrade (http→https, ws→wss).
fn schemeMatches(expr: []const u8, url: []const u8) bool {
    if (std.ascii.eqlIgnoreCase(expr, url)) return true;
    if (std.ascii.eqlIgnoreCase(expr, "http") and std.ascii.eqlIgnoreCase(url, "https")) return true;
    if (std.ascii.eqlIgnoreCase(expr, "ws") and (std.ascii.eqlIgnoreCase(url, "wss") or std.ascii.eqlIgnoreCase(url, "http") or std.ascii.eqlIgnoreCase(url, "https"))) return true;
    return false;
}

fn selfMatches(s: Url, u: Url) bool {
    if (!schemeMatches(s.scheme, u.scheme)) return false;
    if (!std.ascii.eqlIgnoreCase(s.host, u.host)) return false;
    return s.portOr(0) == u.portOr(0);
}

fn hostMatches(h: Host, s: Url, u: Url) bool {
    const scheme = h.scheme orelse s.scheme;
    if (!schemeMatches(scheme, u.scheme)) return false;
    if (!std.mem.eql(u8, h.host, "*")) {
        if (std.mem.startsWith(u8, h.host, "*.")) {
            const suffix = h.host[1..];
            if (!std.ascii.endsWithIgnoreCase(u.host, suffix)) return false;
        } else if (!std.ascii.eqlIgnoreCase(h.host, u.host)) return false;
    }
    switch (h.port) {
        .none => if (u.port) |p| if (p != (u.defaultPort() orelse 0)) return false,
        .any => {},
        .at => |want| if (want != u.portOr(0)) return false,
    }
    if (h.path) |want| {
        if (std.mem.endsWith(u8, want, "/")) {
            if (!std.mem.startsWith(u8, u.path, want)) return false;
        } else if (!std.mem.eql(u8, u.path, want)) return false;
    }
    return true;
}

fn hashMatches(h: Hash, text: []const u8) bool {
    var buf: [64]u8 = undefined;
    const digest: []const u8 = switch (h.algo) {
        .sha256 => blk: {
            std.crypto.hash.sha2.Sha256.hash(text, buf[0..32], .{});
            break :blk buf[0..32];
        },
        .sha384 => blk: {
            std.crypto.hash.sha2.Sha384.hash(text, buf[0..48], .{});
            break :blk buf[0..48];
        },
        .sha512 => blk: {
            std.crypto.hash.sha2.Sha512.hash(text, buf[0..64], .{});
            break :blk buf[0..64];
        },
    };
    var b64: [std.base64.standard.Encoder.calcSize(64)]u8 = undefined;
    const encoded = std.base64.standard.Encoder.encode(&b64, digest);
    return std.mem.eql(u8, encoded, h.value);
}

test "a source list matches URLs as browsers do" {
    var a = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer a.deinit();
    const arena = a.allocator();
    const self = "https://app.example.com/page";

    const any = try List.parse(arena, "*");
    try std.testing.expect(any.allowsUrl(self, "https://x.y/z"));
    try std.testing.expect(!any.allowsUrl(self, "data:text/html,x"));

    const own = try List.parse(arena, "'self'");
    try std.testing.expect(own.allowsUrl(self, "https://app.example.com/other"));
    try std.testing.expect(!own.allowsUrl(self, "https://evil.example.com/"));
    try std.testing.expect(!own.allowsUrl(self, "http://app.example.com/"));

    const none = try List.parse(arena, "'none'");
    try std.testing.expect(!none.allowsUrl(self, "https://app.example.com/"));

    const host = try List.parse(arena, "example.com");
    try std.testing.expect(host.allowsUrl(self, "https://example.com/x")); // the document's scheme, upgraded is not needed
    try std.testing.expect(!host.allowsUrl(self, "https://sub.example.com/"));
    const wild = try List.parse(arena, "*.example.com");
    try std.testing.expect(wild.allowsUrl(self, "https://a.example.com/"));
    try std.testing.expect(!wild.allowsUrl(self, "https://example.com/"));

    const scheme = try List.parse(arena, "https:");
    try std.testing.expect(scheme.allowsUrl(self, "https://anything/"));
    try std.testing.expect(!scheme.allowsUrl(self, "http://anything/"));

    const upgraded = try List.parse(arena, "http://example.com");
    try std.testing.expect(upgraded.allowsUrl(self, "https://example.com/"));

    const ported = try List.parse(arena, "example.com:8080");
    try std.testing.expect(ported.allowsUrl(self, "https://example.com:8080/"));
    try std.testing.expect(!ported.allowsUrl(self, "https://example.com/"));

    const path = try List.parse(arena, "example.com/docs/");
    try std.testing.expect(path.allowsUrl(self, "https://example.com/docs/x"));
    try std.testing.expect(!path.allowsUrl(self, "https://example.com/other"));
}

test "insecure requests upgrade, but not to loopback" {
    var a = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer a.deinit();
    const arena = a.allocator();
    try std.testing.expectEqualStrings("https://example.com/a?b", try upgrade(arena, "http://example.com/a?b"));
    try std.testing.expectEqualStrings("wss://example.com/", try upgrade(arena, "ws://example.com/"));
    // Loopback is trustworthy already.
    try std.testing.expectEqualStrings("http://127.0.0.1:8080/x", try upgrade(arena, "http://127.0.0.1:8080/x"));
    try std.testing.expectEqualStrings("http://localhost/x", try upgrade(arena, "http://localhost/x"));
    try std.testing.expectEqualStrings("https://x/", try upgrade(arena, "https://x/"));
    try std.testing.expectEqualStrings("data:text/html,x", try upgrade(arena, "data:text/html,x"));
}

test "inline scripts: nonce and hash, and when unsafe-inline counts" {
    var a = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer a.deinit();
    const arena = a.allocator();
    const plain = try List.parse(arena, "'unsafe-inline'");
    try std.testing.expect(plain.allowsInline("alert(1)", null));
    const nonced = try List.parse(arena, "'nonce-abc' 'unsafe-inline'");
    try std.testing.expect(nonced.allowsInline("alert(1)", "abc"));
    // A nonce in the list makes 'unsafe-inline' ignored.
    try std.testing.expect(!nonced.allowsInline("alert(1)", null));
    try std.testing.expect(!nonced.allowsInline("alert(1)", "other"));
    // sha256("alert(1)") as browsers print it.
    const hashed = try List.parse(arena, "'sha256-bhHHL3z2vDgxUt0W3dWQOrprscmda2Y5pLsLg4GF+pI='");
    try std.testing.expect(hashed.allowsInline("alert(1)", null));
    try std.testing.expect(!hashed.allowsInline("alert(2)", null));
    try std.testing.expect(!plain.allowsEval());
    const evaling = try List.parse(arena, "'unsafe-eval'");
    try std.testing.expect(evaling.allowsEval());
}
