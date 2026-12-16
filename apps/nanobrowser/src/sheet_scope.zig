//! What a page's style sheets belong to: the shadow root they style, and
//! their life with the element that brought them (a `<link>` gone takes its
//! sheet with it).
const std = @import("std");
const dom = @import("dom.zig");
const Page = @import("page.zig").Page;
const web = @import("web/web.zig");

/// The shadow root of the tree the element is in.
pub fn shadowOf(n: *const dom.Node) ?*dom.Node {
    var at = n.parent;
    while (at) |x| : (at = x.parent) if (x.is_shadow) return x;
    return null;
}

fn connected(n: *const dom.Node) bool {
    var at: ?*const dom.Node = n;
    while (at) |x| : (at = x.parent) if (x.kind == .document) return true;
    return false;
}

/// Sheets whose element left the document go with it. True when any went.
pub fn dropGone(p: *Page) bool {
    var any = false;
    var it = p.sheets.slot_of.iterator();
    while (it.next()) |e| {
        if (connected(e.key_ptr.*)) continue;
        const slot = &p.sheets.slots.items[e.value_ptr.*];
        if (slot.sheet != null) any = true;
        slot.sheet = null;
        slot.imports.clearRetainingCapacity();
        // Back in the document, it is asked for again.
        _ = p.sheets.seen.remove(e.key_ptr.*);
    }
    return any;
}

/// A `<link>`'s address or kind changed: look at it again.
pub fn forget(p: *Page, n: *dom.Node) void {
    _ = p.sheets.seen.remove(n);
    if (p.sheets.slot_of.get(n)) |i| {
        p.sheets.slots.items[i].sheet = null;
        p.sheets.slots.items[i].imports.clearRetainingCapacity();
    }
    p.doc.scan_dirty = true;
    p.doc.touchStyle();
}

