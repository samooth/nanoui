//! What an e-ink screen wants: no motion, and ink on paper. A refresh is
//! slow and a fading pixel is a ghost; gray washes turn into mud.
const types = @import("types.zig");
const Theme = @import("theme.zig").Theme;
const Context = @import("context.zig").Context;

/// Turns off what moves: animations jump to where they end.
pub fn quiet(c: *Context) void {
    c.reduce_motion = true;
}

/// Ink on paper: black text and borders on white, no shadows, an accent
/// that is black, and muted text dark enough to read.
pub fn theme(base: Theme) Theme {
    const clear: types.Color = .{ .r = 0, .g = 0, .b = 0, .a = 0 };
    return .{
        .dark = false,
        .background = .hex(0xffffff),
        .surface = .hex(0xffffff),
        .surface_hover = .hex(0xe8e8e8),
        .text = .hex(0x000000),
        .muted = .hex(0x3a3a3a),
        .border = .hex(0x000000),
        .accent = .hex(0x000000),
        .accent_hover = .hex(0x2b2b2b),
        .accent_text = .hex(0xffffff),
        .track = .hex(0xd0d0d0),
        .knob = .hex(0x000000),
        .danger = .hex(0x000000),
        .success = .hex(0x1f1f1f),
        .warning = .hex(0x000000),
        .info = .hex(0x1f1f1f),
        .danger_text = .hex(0xffffff),
        .shadow = clear,
        .font = base.font,
        .mono_font = base.mono_font,
    };
}

const testing = @import("std").testing;

/// How light a color is, 0 (black) to 1 (white).
fn luminance(c: types.Color) f32 {
    return 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b;
}

test "e-ink is ink on paper, and still" {
    const t = theme(Theme.light);
    try testing.expect(luminance(t.text) < 0.05);
    try testing.expect(luminance(t.background) > 0.95);
    // Muted text is readable, not a wash.
    try testing.expect(luminance(t.text) + 0.5 < luminance(t.muted) + luminance(t.background));
    try testing.expect(luminance(t.muted) < 0.3);
    // No shadow to smear, and a filled accent still reads.
    try testing.expectEqual(@as(f32, 0), t.shadow.a);
    try testing.expect(luminance(t.accent_text) > 0.95 and luminance(t.accent) < 0.05);
}
