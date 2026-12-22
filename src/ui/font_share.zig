//! Fonts shared between processes: a sandboxed renderer has no font files to
//! read, so the process that has them sends their bytes, and the renderer's
//! text system draws with those instead of scanning folders. Where nanoui
//! shapes with CoreText (Apple's systems) the system serves the fonts and
//! there is nothing to share.
const std = @import("std");
const text = @import("text.zig");
const TextSystem = text.TextSystem;

/// The system's font files are not this process's to read: only fonts the
/// app registered (`ui.registerFont`) or that were added (`addFile`) are
/// looked at, and no folder is scanned. Call it before any text is shaped.
pub fn withoutSystemFonts(ts: *TextSystem) void {
    if (text.portable) ts.db.scanned = true;
}

/// A font file's bytes from elsewhere, under the path they came from: its
/// faces are found like an installed font's. The caller keeps `data` while
/// the text system draws with it.
pub fn addFile(ts: *TextSystem, path: []const u8, data: []const u8) void {
    if (text.portable) ts.db.addMemoryFile(path, data);
}

/// Every installed font file, each once: what another process needs to draw
/// the same text when it cannot read them. The paths are the text system's.
pub fn filePaths(ts: *TextSystem, out: *std.ArrayList([]const u8)) !void {
    if (!text.portable) return;
    ts.db.scan();
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    defer seen.deinit(ts.gpa);
    for (ts.db.faces.items) |f| {
        if (f.memory != null or f.path.len == 0) continue;
        const gop = try seen.getOrPut(ts.gpa, f.path);
        if (!gop.found_existing) try out.append(ts.gpa, f.path);
    }
}

const testing = std.testing;

const candidates = [_][]const u8{
    "/System/Library/Fonts/Supplemental/Arial.ttf",
    "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
    "/usr/share/fonts/TTF/DejaVuSans.ttf",
    "C:\\Windows\\Fonts\\arial.ttf",
};

test "a font file given from elsewhere is found, and the disk is not scanned" {
    if (!text.portable) return error.SkipZigTest;
    const gpa = testing.allocator;
    var data: ?[]u8 = null;
    for (candidates) |p| {
        data = std.Io.Dir.cwd().readFileAlloc(testing.io, p, gpa, .limited(64 << 20)) catch continue;
        break;
    }
    const bytes = data orelse return error.SkipZigTest;
    defer gpa.free(bytes);
    var ts = TextSystem.init(gpa);
    defer ts.deinit();
    withoutSystemFonts(&ts);
    addFile(&ts, "/nowhere/given.ttf", bytes);
    const family = ts.db.faces.items[0].style.name();
    const face = ts.db.family(family, 400, false) orelse return error.FontNotFound;
    try testing.expect(ts.db.load(face) != null);
    // Nothing was looked for on the disk.
    try testing.expectEqual(@as(usize, 0), ts.db.scan_files);
    try testing.expectEqual(@as(usize, 0), ts.db.scan_directories);
    var paths: std.ArrayList([]const u8) = .empty;
    defer paths.deinit(gpa);
    try filePaths(&ts, &paths);
    try testing.expectEqual(@as(usize, 0), paths.items.len);
}
