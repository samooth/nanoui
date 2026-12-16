//! A document's Content-Security-Policy: the policies from its response's
//! header and from `<meta http-equiv>`, each enforced on its own, so what one
//! forbids the others can't allow. Directives this browser doesn't check are
//! kept only as they parse.
const std = @import("std");
const source = @import("source.zig");
const Allocator = std.mem.Allocator;

/// What a check is for: a kind of resource, or a script's flavour.
pub const Kind = enum {
    script,
    /// An inline handler (`onclick`).
    script_attr,
    style,
    /// A `style=""` attribute or the CSSOM writing one.
    style_attr,
    img,
    font,
    connect,
    frame,
    worker,
    media,
    object,
    manifest,
    form,
    base,

    /// The directive a violation of `k` is reported under.
    pub fn name(k: Kind) []const u8 {
        return switch (k) {
            .script => "script-src",
            .script_attr => "script-src-attr",
            .style => "style-src",
            .style_attr => "style-src-attr",
            .img => "img-src",
            .font => "font-src",
            .connect => "connect-src",
            .frame => "frame-src",
            .worker => "worker-src",
            .media => "media-src",
            .object => "object-src",
            .manifest => "manifest-src",
            .form => "form-action",
            .base => "base-uri",
        };
    }

    fn directives(k: Kind) []const Directive {
        return switch (k) {
            .script => &.{ .script_src_elem, .script_src, .default_src },
            .script_attr => &.{ .script_src_attr, .script_src, .default_src },
            .style => &.{ .style_src_elem, .style_src, .default_src },
            .style_attr => &.{ .style_src_attr, .style_src, .default_src },
            .img => &.{ .img_src, .default_src },
            .font => &.{ .font_src, .default_src },
            .connect => &.{ .connect_src, .default_src },
            .frame => &.{ .frame_src, .child_src, .default_src },
            .worker => &.{ .worker_src, .child_src, .script_src, .default_src },
            .media => &.{ .media_src, .default_src },
            .object => &.{ .object_src, .default_src },
            .manifest => &.{ .manifest_src, .default_src },
            .form => &.{.form_action},
            .base => &.{.base_uri},
        };
    }
};

pub const Directive = enum {
    default_src,
    script_src,
    script_src_elem,
    script_src_attr,
    style_src,
    style_src_elem,
    style_src_attr,
    img_src,
    font_src,
    connect_src,
    frame_src,
    child_src,
    worker_src,
    media_src,
    object_src,
    manifest_src,
    form_action,
    base_uri,
    frame_ancestors,
    sandbox,
    report_uri,
    upgrade_insecure_requests,

    fn of(name: []const u8) ?Directive {
        const table = std.StaticStringMap(Directive).initComptime(.{
            .{ "default-src", .default_src },
            .{ "script-src", .script_src },
            .{ "script-src-elem", .script_src_elem },
            .{ "script-src-attr", .script_src_attr },
            .{ "style-src", .style_src },
            .{ "style-src-elem", .style_src_elem },
            .{ "style-src-attr", .style_src_attr },
            .{ "img-src", .img_src },
            .{ "font-src", .font_src },
            .{ "connect-src", .connect_src },
            .{ "frame-src", .frame_src },
            .{ "child-src", .child_src },
            .{ "worker-src", .worker_src },
            .{ "media-src", .media_src },
            .{ "object-src", .object_src },
            .{ "manifest-src", .manifest_src },
            .{ "form-action", .form_action },
            .{ "base-uri", .base_uri },
            .{ "frame-ancestors", .frame_ancestors },
            .{ "sandbox", .sandbox },
            .{ "report-uri", .report_uri },
            .{ "upgrade-insecure-requests", .upgrade_insecure_requests },
        });
        return table.get(name);
    }
};

pub const Entry = struct { name: Directive, list: source.List };

pub const Policy = struct {
    directives: []const Entry = &.{},
    upgrade_insecure: bool = false,
    block_all_mixed: bool = false,
    /// Where violations of this policy are reported (`report-uri`).
    report_uris: []const []const u8 = &.{},
    /// `sandbox`'s tokens, space separated; null when it isn't given.
    sandbox: ?[]const u8 = null,

    pub fn get(p: Policy, d: Directive) ?source.List {
        for (p.directives) |e| if (e.name == d) return e.list;
        return null;
    }

    /// One serialized policy (a header's value, or a meta's content). Null
    /// when nothing in it is a directive this browser knows: not a policy.
    pub fn parse(arena: Allocator, text: []const u8) Allocator.Error!?Policy {
        var out: Policy = .{};
        var entries: std.ArrayList(Entry) = .empty;
        var it = std.mem.splitScalar(u8, text, ';');
        while (it.next()) |part| {
            const trimmed = std.mem.trim(u8, part, " \t\r\n\x0c");
            if (trimmed.len == 0) continue;
            const name_end = std.mem.indexOfAny(u8, trimmed, " \t\r\n\x0c") orelse trimmed.len;
            const name = trimmed[0..name_end];
            const value = std.mem.trim(u8, trimmed[name_end..], " \t\r\n\x0c");
            const d = Directive.of(name) orelse continue;
            // The first of a name counts; a repeat is ignored.
            var seen = false;
            for (entries.items) |e| if (e.name == d) {
                seen = true;
                break;
            };
            if (seen) continue;
            switch (d) {
                .sandbox => out.sandbox = value,
                .upgrade_insecure_requests => out.upgrade_insecure = true,
                .report_uri => {
                    var urls: std.ArrayList([]const u8) = .empty;
                    var tokens = std.mem.tokenizeAny(u8, value, " \t\r\n\x0c");
                    while (tokens.next()) |u| try urls.append(arena, u);
                    out.report_uris = urls.items;
                },
                else => try entries.append(arena, .{ .name = d, .list = try source.List.parse(arena, value) }),
            }
        }
        out.directives = entries.items;
        if (out.directives.len == 0 and out.sandbox == null and !out.upgrade_insecure and out.report_uris.len == 0) return null;
        return out;
    }
};

pub const PolicySet = struct {
    policies: std.ArrayListUnmanaged(Policy) = .empty,

    pub fn isEmpty(s: PolicySet) bool {
        return s.policies.items.len == 0;
    }

    /// Adds the policy `text` says, if it says one. `arena` holds it for as
    /// long as the document lives.
    pub fn add(s: *PolicySet, arena: Allocator, text: []const u8) Allocator.Error!void {
        // What it says outlives what it was said in: the text may be a
        // response's header, freed long before the page stops asking.
        const kept = try arena.dupe(u8, text);
        const policy = try Policy.parse(arena, kept) orelse return;
        try s.policies.append(arena, policy);
    }

    /// Whether some policy asks for insecure requests to be upgraded.
    pub fn upgradesInsecure(s: PolicySet) bool {
        for (s.policies.items) |p| if (p.upgrade_insecure) return true;
        return false;
    }

    /// Appends another document's policies, for a frame that inherits them.
    pub fn addAll(s: *PolicySet, arena: Allocator, other: PolicySet) Allocator.Error!void {
        for (other.policies.items) |p| try s.policies.append(arena, p);
    }

    fn firstList(p: Policy, k: Kind) ?source.List {
        for (k.directives()) |d| if (p.get(d)) |l| return l;
        return null;
    }

    /// Whether every policy lets `url` load for `k`, from the document at `self`.
    pub fn allowsUrl(s: PolicySet, k: Kind, self: []const u8, url: []const u8) bool {
        for (s.policies.items) |p| {
            const l = firstList(p, k) orelse continue;
            if (!l.allowsUrl(self, url)) return false;
        }
        return true;
    }

    /// Whether every policy lets the inline `text` run for `k` (`nonce`, when
    /// the element has one).
    pub fn allowsInline(s: PolicySet, k: Kind, text: []const u8, nonce: ?[]const u8) bool {
        for (s.policies.items) |p| {
            const l = firstList(p, k) orelse continue;
            if (!l.allowsInline(text, nonce)) return false;
        }
        return true;
    }

    /// Whether the script at `url` may load: its nonce, else the source
    /// list. With 'strict-dynamic' (and a nonce or hash to start from) the
    /// hosts are ignored: only a nonce, or a script a trusted script made,
    /// gets through.
    pub fn allowsScript(s: PolicySet, self: []const u8, url: []const u8, nonce: ?[]const u8, parser_inserted: bool, trusted: bool) bool {
        for (s.policies.items) |p| {
            const l = firstList(p, .script) orelse continue;
            if (nonce) |n| if (l.hasNonce(n)) continue;
            if (l.strict_dynamic and (l.nonces.len > 0 or l.hashes.len > 0)) {
                if (parser_inserted or !trusted) return false;
                continue;
            }
            if (!l.allowsUrl(self, url)) return false;
        }
        return true;
    }

    /// Whether `eval` and `new Function` may run: no policy forbids them.
    pub fn allowsEval(s: PolicySet) bool {
        for (s.policies.items) |p| {
            const l = firstList(p, .script) orelse continue;
            if (!l.allowsEval()) return false;
        }
        return true;
    }
};

test "a policy's directives, and the ones a browser doesn't check" {
    var a = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer a.deinit();
    const arena = a.allocator();
    const p = (try Policy.parse(arena, "default-src 'self'; script-src 'nonce-x' https://cdn.example; unknown-thing y; img-src data:")).?;
    try std.testing.expect(p.get(.default_src) != null);
    try std.testing.expect(p.get(.script_src) != null);
    try std.testing.expect(p.get(.img_src) != null);
    try std.testing.expect(p.get(.font_src) == null);
    // Not a policy: nothing it says is a directive.
    try std.testing.expect((try Policy.parse(arena, "hello there")) == null);
    // Upgrade and report are directives of their own, not source lists.
    const up = (try Policy.parse(arena, "upgrade-insecure-requests; report-uri https://r.example/a https://r.example/b")).?;
    try std.testing.expect(up.upgrade_insecure);
    try std.testing.expectEqual(@as(usize, 2), up.report_uris.len);
    var set: PolicySet = .{};
    try set.add(arena, "upgrade-insecure-requests");
    try std.testing.expect(set.upgradesInsecure());
    try std.testing.expect(!(PolicySet{}).upgradesInsecure());
    try std.testing.expect((try Policy.parse(arena, "   ")) == null);
}

test "every policy is enforced: one forbidding is enough" {
    var a = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer a.deinit();
    const arena = a.allocator();
    var set: PolicySet = .{};
    try set.add(arena, "default-src https://ok.example");
    try set.add(arena, "script-src 'self'");
    const self = "https://app.example/";
    try std.testing.expect(set.allowsUrl(.img, self, "https://ok.example/x.png"));
    // The second policy has no img-src: its default-src is the first's.
    try std.testing.expect(!set.allowsUrl(.img, self, "https://elsewhere.example/x.png"));
    // The first policy's default-src is script-src's fallback too, so a
    // script must pass both 'self' and ok.example: neither alone is enough.
    try std.testing.expect(!set.allowsUrl(.script, self, "https://app.example/a.js"));
    try std.testing.expect(!set.allowsUrl(.script, self, "https://ok.example/a.js"));
    // No policies at all: nothing is refused.
    try std.testing.expect((PolicySet{}).allowsUrl(.script, self, "https://anything/"));
    try std.testing.expect((PolicySet{}).allowsEval());
    var one: PolicySet = .{};
    try one.add(arena, "script-src 'self'");
    try std.testing.expect(one.allowsUrl(.script, self, "https://app.example/a.js"));
}

test "a policy keeps what it says after the text it came from is gone" {
    var a = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer a.deinit();
    const arena = a.allocator();
    // The text is a response's header: its memory is reused once answered.
    const text = "font-src https://cdn.example.com; report-uri https://r.example/csp";
    const buf = try arena.dupe(u8, text);
    var set: PolicySet = .{};
    try set.add(arena, buf);
    @memset(buf, 'x');
    try std.testing.expect(set.allowsUrl(.font, "https://page.example/", "https://cdn.example.com/a.woff2"));
    try std.testing.expect(!set.allowsUrl(.font, "https://page.example/", "https://other.example/a.woff2"));
    try std.testing.expectEqualStrings("https://r.example/csp", set.policies.items[0].report_uris[0]);
}
