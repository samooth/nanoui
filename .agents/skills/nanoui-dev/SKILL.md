---
name: nanoui-dev
description: Use when developing nanoui itself - the framework repo in Zig 0.17 - rather than an app that consumes it. Covers the hard rules, the repo map, the build/test loop, headless verification, Android on-device profiling, renderer/GL parity work, documentation upkeep, and the traps learned from real changes.
---

# Developing nanoui

This is the framework's own repo: you change `src/`, `examples/gallery/`,
`tools/`, `docs/` and the platform backends. Read `AGENTS.md` first - it is
the source of truth - then follow this operational playbook.

## Before touching anything

- `git status` and `git log --oneline -10`. Never build on someone else's
  uncommitted work without reading its diff first; if it breaks the app,
  save it (`git diff > /tmp/name.patch`) before reverting.
- One heavy build at a time. Examples and tests share `.zig-cache`.
- Never show a window on the developer's screen, and never drive the real
  screen. Everything below is headless or on a connected device.

## Hard rules (AGENTS.md, non-negotiable)

1. **Every file at most 600 lines** - source, scripts, shaders, docs.
   Split by responsibility before growing past it. `zig build lines`.
2. **Zig 0.17.0** idioms (`std.Io`, `std.process.Init`, `@Fn`,
   `std.lang.Type`), not older patterns.
3. **No C shims**: ObjC through `src/objc.zig`, C frameworks through
   `extern`, GTK through `dlopen`, Java through JNI. No `@cImport`, no
   `.c/.m/.java`.
4. **Every platform keeps building** after a change (see the commands).
5. **Every widget behavior gets a test** in `src/ui/tests.zig`; every IPC
   type mapping one in `src/tsgen.zig`. Fast paths come with tests that
   prove they match the slow path.
6. **Nothing polls**: frames on input, resize, animation or a wake.
7. Threading and ObjC ownership as AGENTS.md says (main thread owns UI).

## Repo map (where to look)

- Public API: `src/nanoui.zig`. Native UI: `src/ui/` (`ui.zig`, `context.zig`,
  `layout.zig`, `paint.zig`, `widgets.zig`, `div.zig`, `text.zig`, `atlas*.zig`,
  `opengl.zig`, `raster.zig`, `tester.zig`). Kit: `src/kit/`.
- Platforms: `src/linux/`, `src/windows/`, `src/ios/`, `src/android/`.
- Pages/webviews: `src/page*.zig` + `src/bridge.js`. HTTP: `src/http_portable.zig`.
- Demos: `examples/` (Gallery is the main native-UI demo).
- Check a file's exact role in AGENTS.md's layout before assuming.

## Build & test loop

```sh
zig build                       # every example
zig build test                  # unit + widget tests (offscreen)
zig build test -Dportable=true   # CPU text/raster path
zig build test-gallery          # Gallery pages, palette, Studio, phone layout
zig build lines && zig fmt --check src examples hillclimb
zig build run-gallery           # opens a window: don't, unless asked
```

Cross-builds (after backend changes):

```sh
zig build -Dtarget=aarch64-linux-gnu --prefix zig-out/linux
zig build -Dtarget=x86_64-windows-gnu
zig build $(sh tools/ios/zig-lib.sh) -Dtarget=aarch64-ios-simulator
zig build -Dtarget=aarch64-linux-android    # APKs in zig-out/android
```

Android device loop (SDK at `/ai/tools/android-sdk`, NDK at
`/ai/tools/android-ndk-r30`): `zig build run-gallery -Dtarget=aarch64-linux-android`
installs and starts it; `adb` drives it. The full suite on the device:

```sh
zig build test-bin -Dtarget=aarch64-linux-android --prefix zig-out/android-tests
adb push zig-out/android-tests/bin/nanoui-tests /data/local/tmp/
adb shell "cd /data/local/tmp && ./nanoui-tests"   # writable cwd: tmpDir needs it
```

## Headless verification

- `ui.Tester` in-process: sizes, input, time, PNG snapshots. Use it for
  every widget and layout change.
- Real apps: `zig-out/bin/gallery --nanoui-snapshot=/tmp/g.png
  --nanoui-script="click:Tasks;type:Hi;key:enter"`, or `--nanoui-eval`.
- Renderer parity: `src/ui/tests_opengl.zig` renders a scene with GL/GLES
  and with the CPU rasterizer and compares pixels. Add scenes for new
  shader paths (negative circular clips, nested masked scroll fades...).
- Android profiling (debug build, `NANOUI_DEBUG=1` through the intent
  extras - release builds ignore extras):
  `adb logcat -s nanoui` prints each frame's build/layout/paint and the
  present split (sync/draw/swap) plus primitive counts and areas. Measure
  cadence with `adb shell dumpsys SurfaceFlinger --latency <layer>`;
  `adb shell wm size 540x1200` (then reset) tells fill-rate from CPU.

## Workflows

**A widget or behavior**: find the nearest widget in `src/ui/widgets.zig` /
`src/kit/`, add a `ui.Tester` test in `src/ui/tests.zig` first, keep ids
stable with `ui.key`, set `c.changed` when interaction changes app state.

**A renderer bug**: reproduce with a Tester scene, compare GL against the
CPU rasterizer, fix both paths or prove the fast path matches, keep the
scene as a regression test.

**A platform backend**: mirror the same feature across backends when the
API is shared; build every target; test on the device when one is attached.

**Docs**: a behavior change updates `docs/<topic>.md`; release-facing
numbers (README pin, roadmap baseline) go stale fast - check
`git ls-remote --tags` before writing a version. No claim without a
measurement or a test behind it.

## Traps learned from real changes

- **Input handlers assume synchronous frames.** `keys.zig` and `touch.zig`
  clear `input.shortcut/key/chars/ops` and reset the pointer right after
  `s.frame()`. Replacing it with `requestFrame()` loses events (taps stop
  opening pages). Coalescing input per vsync needs the state to survive
  until the frame consumes it - a real refactor, not a rename.
- **Scale is not density.** Layout, insets, accessibility bounds, IME,
  edit menus and touch conversion use the display's true scale. The
  Android raster cap (`max_render_scale`) only affects glyph/AA
  rasterization and the frame buffer. Don't feed the capped scale into
  pixel conversions.
- **GL group layers** render at the group's rect with an origin offset;
  a group holding glass keeps the full frame because a pane's backdrop is
  read in parent coordinates.
- **`eglSwapInterval(0)`** does not fix a slow frame: the cost is in GPU
  `draw`, not the swap, and it can tear.
- **Release builds ignore intent extras** (`nanoui.args/env`): `--shot`
  and `NANOUI_DEBUG` need a Debug APK.
- **The text atlas re-uploads when its generation changes**; images
  recreate their texture. Check `sync` before blaming the GPU.
- Commit messages: imperative subject, body says why; no attribution.
