//! EditorInfo metadata for the hidden EditText's focused mode.
const std = @import("std");

pub const Config = struct { input_type: i32, ime_options: i32 };

/// The hidden editor is always a multiline buffer: composition spans lines,
/// and Return is text. It never offers an action key (Done, Go, the
/// checkmark): that is an editor action no one here takes. Return inserts a
/// line break, which a single-line field submits.
pub fn forField(_: bool) Config {
    const class_text = 0x0000_0001;
    const flag_multiline = 0x0002_0000;
    const no_fullscreen = 0x0200_0000;
    const no_extract_ui = 0x1000_0000;
    const action_none = 1;
    return .{
        .input_type = class_text | flag_multiline,
        .ime_options = no_fullscreen | no_extract_ui | action_none,
    };
}

test "Android IME advertises Return, never an action key" {
    try std.testing.expectEqual(Config{
        .input_type = 0x0002_0001,
        .ime_options = 0x1200_0001,
    }, forField(true));
    try std.testing.expectEqual(forField(true), forField(false));
}
