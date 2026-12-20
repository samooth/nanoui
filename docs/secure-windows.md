[Español](es/secure-windows.md)

# Secure windows, and where a secret may go

## Keeping a window out of captures

`WindowOptions.secure = true` asks the system to keep what a window shows
out of screenshots and screen recordings:

| | what it does | what it does not |
|---|---|---|
| Android | `FLAG_SECURE` on the activity's window: no screenshots, no screen recording, and a blank recents thumbnail | it is the activity's flag, so it stays for the app's life once set |
| Windows | `SetWindowDisplayAffinity(hwnd, WDA_EXCLUDEFROMCAPTURE)` (Windows 10 2004+): a capture shows nothing of the window; where that is unsupported, `WDA_MONITOR` shows it black | nothing on a system older than Windows 10 |
| macOS | `NSWindow.sharingType = none`: window captures leave it out | a recording of the whole screen may still show what the compositor draws |
| iOS | nothing: a capture cannot be prevented | detection (`UIScreen.isCaptured`) is not implemented yet |
| Linux | nothing: no guarantee | X11 and a compositor can capture anything |

So on Linux and iOS it is a request the app must still be careful about,
and on every platform it protects the pixels, not the app's own outputs.

A headless snapshot (`--nanoui-snapshot`) of a secure window is refused:
it would write the very pixels the window keeps out of captures. Pass
`--nanoui-snapshot-insecure` to take one anyway (a developer asking twice).

## The other ways out

A password field is redacted along all of these, as checked:

- **Drawn text**: bullets, never the value (`textfield.zig`).
- **Accessibility**: the value registered for a password field is empty
  (`textfield.zig`), and the platform layers redact by the `password` flag:
  macOS (`a11y.zig`), iOS (`access_model.zig`), Android (`access.zig`),
  Windows (`automation_model.zig`). `axdump` reads that platform value.
- **Clipboard**: copy and cut refuse a password field (`textfield.zig`,
  `text_services.zig`), and the macOS services pasteboard and attributed
  substring refuse it too.
- **The text operation log** (`NANOUI_TEXT_LOG`): only the operation's name
  for a password field.
- **`frame_log`**: its records are timings and counts; no text field exists.
- **Snapshots** (`--nanoui-snapshot`): they paint what the window paints,
  bullets included; a secure window does not stop an in-process snapshot,
  which is a developer tool of the app itself.
- **`focused_text`**: plaintext by design (the input method needs it); every
  consumer checks `focused_password`.

An app handling seeds or one-time codes should still treat the process as
the trust boundary: nothing here stops a debugger or a core dump.
