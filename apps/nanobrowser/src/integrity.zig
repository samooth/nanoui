//! Subresource Integrity: an `integrity` attribute says what bytes a
//! script or sheet must be, as `algo-base64` hashes. The strongest
//! algorithm it names decides; one it names must match, or the resource
//! is refused. Empty or unreadable metadata checks nothing.
const std = @import("std");

/// Weakest to strongest: the strongest named in the attribute is the one
/// that decides.
const Algo = enum(u8) { sha256, sha384, sha512 };

const Hash = struct { algo: Algo, value: []const u8 };

fn parseToken(token: []const u8) ?Hash {
    const dash = std.mem.indexOfScalar(u8, token, '-') orelse return null;
    const algo = std.meta.stringToEnum(Algo, token[0..dash]) orelse return null;
    var value = token[dash + 1 ..];
    // Options after `?` say how to get it, not what it is.
    if (std.mem.indexOfScalar(u8, value, '?')) |q| value = value[0..q];
    if (value.len == 0) return null;
    return .{ .algo = algo, .value = value };
}

fn tokens(text: []const u8) std.mem.TokenIterator(u8, .any) {
    return std.mem.tokenizeAny(u8, text, " \t\r\n\x0c");
}

/// Whether `body` may be used under `integrity`.
pub fn allows(integrity: []const u8, body: []const u8) bool {
    var strongest: ?Algo = null;
    var it = tokens(integrity);
    while (it.next()) |token| {
        const h = parseToken(token) orelse continue;
        if (strongest == null or @intFromEnum(h.algo) > @intFromEnum(strongest.?)) strongest = h.algo;
    }
    const want = strongest orelse return true;
    var digest: [64]u8 = undefined;
    const got: []const u8 = switch (want) {
        .sha256 => blk: {
            std.crypto.hash.sha2.Sha256.hash(body, digest[0..32], .{});
            break :blk digest[0..32];
        },
        .sha384 => blk: {
            std.crypto.hash.sha2.Sha384.hash(body, digest[0..48], .{});
            break :blk digest[0..48];
        },
        .sha512 => blk: {
            std.crypto.hash.sha2.Sha512.hash(body, digest[0..64], .{});
            break :blk digest[0..64];
        },
    };
    var text: [88]u8 = undefined;
    const encoded = std.base64.standard.Encoder.encode(&text, got);
    it = tokens(integrity);
    while (it.next()) |token| {
        const h = parseToken(token) orelse continue;
        if (h.algo == want and std.mem.eql(u8, h.value, encoded)) return true;
    }
    return false;
}

test "the strongest hash named decides" {
    const body = "document.title='sri'";
    const sha256 = "sha256-WK/RCWMTEJkauTA9rBGE+5ii05kPVATQa91NI/t+C6I=";
    const sha384 = "sha384-wHvpRuzcrW4Kn6RrWEvSqy5S9OSR9QRVCijQmZ26j41c6tCeCboRMz8vp6dO+hj7";
    const sha512 = "sha512-PdY5yQGTRtkjA/IzXDtzhUajBz2yGeha1zvyIdxIWKzH0MOSEea399GrRC9NYPh5q+WNYHeNePCa98nNaz7fbA==";
    try std.testing.expect(allows(sha256, body));
    try std.testing.expect(allows(sha384, body));
    try std.testing.expect(allows(sha512, body));
    try std.testing.expect(!allows("sha256-AAAA", body));
    // One bad and one good of the same strength: the good one passes.
    try std.testing.expect(allows("sha256-AAAA " ++ sha256, body));
    // A stronger one that doesn't match fails even with a weaker match.
    try std.testing.expect(!allows(sha256 ++ " sha512-AAAA", body));
    // Nothing readable checks nothing.
    try std.testing.expect(allows("", body));
    try std.testing.expect(allows("md5-AAAA ? ", body));
    // Options after ? are not part of the value.
    try std.testing.expect(allows("sha256-WK/RCWMTEJkauTA9rBGE+5ii05kPVATQa91NI/t+C6I=?foo", body));
}
