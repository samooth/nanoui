[Español](es/qr.md)

# QR codes

`ui.qr(c, text, .{})` draws `text` as a QR code. The encoder is
`src/ui/qr.zig`, the widget `src/ui/qr_draw.zig`, the spec's tables
`src/ui/qr_tables.zig`.

## What it supports

- **Byte mode**, versions 1 to 40, all four error levels (L, M, Q, H): the
  smallest symbol that holds the text is chosen.
- **UTF-8 is declared** (ECI 26) when the text is not ASCII, so a reader shows
  "contraseña" as written instead of reading its bytes as Latin-1. It costs
  twelve bits, so `capacity` (which counts them not) is an ASCII figure.
- Every part of the spec: the data and its terminator and padding,
  Reed-Solomon error correction over GF(2^8) with the blocks interleaved,
  finder, separator, timing and alignment patterns, the format and version
  information (BCH), and the eight masks scored by the spec's four penalty
  rules, the best applied.
- The encoder is verified against a reference implementation at versions 1,
  2, 5 and 17 (exact matrices, and the four penalty rules apart), and a drawn
  symbol decodes back to its text with `zbarimg`.

## Drawing

- A QR is read dark on light, so the widget draws **black modules on a white
  sheet by default, whatever the app's theme**. `color` and `background` in
  `Options` override that, for a reader known to take an inverted symbol.
- Modules are whole points where the size allows: a hairline module is no
  module.
- A run of dark modules that continues into the next row becomes one taller
  rectangle (a box per rectangle, not per module).
- `qr` returns false when the text does not fit one symbol: `qr.capacity(level)`
  says how many bytes do (2953 at L, 2331 at M, 1663 at Q, 1273 at H). A longer
  secret needs several symbols (structured append) or another way; that is not
  implemented.

## Keeping the matrix

Encoding costs what it costs, and a widget is rebuilt on every event.
`draw(c, &matrix, opts)` draws a `Matrix` already encoded, which an app can
keep between frames:

```zig
const m = try ui.qr_mod.encode(text, .m);   // once
// every frame:
ui.qr_mod.draw(c, &m, .{ .size = 200 });
```

A widget cannot keep it in `Context.state`: that holds at most 48 bytes
(`context_hooks.zig`), and a version 40 matrix is about 4 KB.
