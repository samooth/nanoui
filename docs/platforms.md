[Español](es/platforms.md)

# Platforms

nanoui loads what each platform has instead of linking it, so every platform
builds from any machine (iOS from a Mac with Xcode, for its SDK; Android with
Android's SDK and NDK). On a Mac, `zig build -Dtarget=x86_64-linux-gnu` or
`-Dtarget=x86_64-windows-gnu` makes a Linux or Windows binary.

| | macOS | iOS | Android | Linux | Windows |
|---|---|---|---|---|---|
| windows, input, timers | AppKit | UIKit: screens over each other, touch, keyboards | NativeActivity: screens over each other, touch, keyboards, Back | GTK 4, else GTK 3 (loaded with `dlopen`); `layer_shell` windows are Wayland layer surfaces (gtk4-layer-shell) | Win32 |
| text | CoreText | CoreText | nanoui's TrueType reader, Android's fonts | nanoui's TrueType reader (`src/ui/tt/`) | the same |
| rendering | Metal | Metal | OpenGL ES 3; CPU without it | OpenGL in a GtkGLArea: desktop GL 3.3 or OpenGL ES 3, whichever GTK gives; the CPU renderer when GTK gives no GL context, or with `NANOUI_RENDERER=cpu` | CPU, shown by Direct3D 11 (a DXGI flip swap chain; GDI without it) |
| icons | SF Symbols | SF Symbols | line icons drawn by nanoui (`src/ui/icons.zig`) | the same | the same |
| SVG (`ui.svg`) | drawn by nanoui (`src/ui/svg.zig`) | the same | the same | the same | the same |
| pages (webview) | WKWebView | not yet | not yet | WebKitGTK (loaded with `dlopen`; [docs](linux-pages.md)) | WebView2 |
| menus | the menu bar | a keyboard's shortcuts | a keyboard's shortcuts | accelerators | accelerators |
| HTTP (`nanoui.http`) | NSURLSession | NSURLSession | http-zig, names looked up by Android | [http-zig](https://github.com/justrach/http-zig): HTTP/2 over TLS, a thread per request | the same |
| input methods that compose text | NSTextInputClient: marked text, the text around the caret, the edit menu | UITextInput: marked text (pinyin), autocorrect, ⌘C ⌘X ⌘V | not yet: a software keyboard types keys | GTK's input method, its preedit | not yet: only what arrives as `WM_CHAR` |
| accessibility | VoiceOver: the same tree as iOS (`ui.access`): controls, text, headings, boxes that take clicks, `nanoui.kit`; announcements, Increase Contrast | VoiceOver: controls, text, headings, boxes that take clicks (`ui.access`); Dynamic Type, Increase Contrast | not yet | not yet | not yet |

The CPU renderer matches the Metal one pixel for pixel, and a test compares
them; others compare the OpenGL renderer with the CPU one, with OpenGL 3.3
and with OpenGL ES 3, in a context without a window. On Linux a native UI
window draws with OpenGL in a GtkGLArea when GTK gives a context; when it
can't (no GPU, a remote display), the window swaps the GL area for a drawing
area and goes on drawing with the CPU: slowly rather than not at all
(`Surface.fallbackToCpu`, from an idle, never inside the area's own signal).
`NANOUI_RENDERER=cpu` asks for the CPU renderer explicitly (a shaped window
uses it too, to read its shape).

## Frames from other threads

A view shows state that other threads make (a worker, a decoder, a
process's output). Frames are drawn on input and while something animates,
so a thread with something new asks for one instead of polling:

```zig
c.requestFrameFromAnyThread();
```

It is safe from any thread while the window is open, and lock-free: many
asks before the frame runs are one frame, drawn at the display's next
refresh. The frame then reads the latest state (a snapshot the producer
switches atomically), rather than the view draining one item per ask. Asking
on every change is the pattern; a timer that redraws to see whether anything
changed draws the same thing again and again. On Linux the ask is a GLib
idle source (itself thread-safe), and it wakes a GLib loop that was
blocking.

## Embedding in another process

`App.run` takes the platform's event loop for the app. A process that
already has a loop of its own (a server, an agent, a test) keeps it:

- `nanoui.runFor(seconds)` runs the platform's loop for a while and
  returns: windows made before it still take input, timers and replies in
  it.
- `ui.Tester` runs a view with no window at all (frames, input and
  snapshots in memory), for tests and headless renders.
- `--nanoui-snapshot` draws the first native window offscreen, without a
  display, and exits.

So a headless process can make its window hidden, keep its own loop, and
call `runFor` between pieces of its own work; a worker with state for the
view asks for a frame as above.
`zig build test -Dportable=true` runs the Linux and Windows text and
renderer on a Mac. Linux is also tested in a container
(`tools/linux.Dockerfile`: GTK 3 and 4, WebKitGTK, fonts, a virtual display).

On Linux nanoui loads GTK 4 when it's installed and GTK 3 otherwise;
`NANOUI_GTK=3` asks for GTK 3. Both work the same: GTK 4's event
controllers, draw function, clipboard and dialogs stand in for GTK 3's
event signals and waiting calls (`src/linux/surface_gtk4.zig`). A window
made with `layer_shell` is not a window among windows but a Wayland layer
surface — a panel, a bar or a launcher, in a layer above (or below) them,
placed by its anchors — through gtk4-layer-shell, installed separately,
which nanoui loads ahead of GTK 4 so the library's libwayland shim is the
one the symbol lookups find (`Options.layer_shell`, `src/linux/gtk.zig`).
On Windows, frames reach the screen through a Direct3D 11 device (hardware, else WARP)
and a flip-sequential swap chain, so resizing stays smooth and content
stays anchored (`src/windows/d3d.zig`).

## iOS

<p align="center"><img src="docs/images/ios-gallery.gif" width="300" alt="The gallery example on an iPhone in the iOS Simulator: pages pushed from a list, buttons, toggles, a task list typed into, a 10 000-row list filtered, springs, and Liquid Glass"></p>

The gallery on an iPhone ([MP4](images/ios-gallery.mp4)). It's the same
Zig view as on the Mac. When the window is narrow it shows its pages as a list
and pushes each one in. The app played this itself:

```sh
xcrun simctl launch booted dev.nanoui.gallery "--nanoui-play=tap:Tasks;tap:Something to do;type:Record a demo;tap:Add"
xcrun simctl io booted recordVideo demo.mov
```

`--nanoui-play` takes the same steps as `--nanoui-script` (tap, type, key,
scroll, wait) and plays them in the running app at a person's pace, with a
dot where each finger lands. It works on macOS too. The Simulator can record
its screen but can't tap, so this is how you make demo videos.

Native UI runs on iOS with the Mac's renderer and text, Metal and CoreText;
`src/ios/` puts them on UIKit. The first window fills the screen, and
windows shown after it cover it until they close or hide; a window over
another needs its own way to close (no swipe down). A finger is the
pointer: it presses and drags, and scrolls what it moves up or down over,
flinging as iOS's scroll views do. Two fingers pinch: their spread and
movement come to the view as `input.zoom` and `input.pan` (a trackpad's
pinch does on the Mac). Holding on text selects its word, with handles, the
loupe and the edit menu. A hardware keyboard's keys and shortcuts work as on
the Mac, held keys repeat, and a focused text field brings up the software
keyboard. Views are laid out inside the safe area, clear of the status bar,
the home indicator and the keyboard; a window made with `.full_bleed = true`
spans the screen and keeps its content clear itself with
`ui.div(c).safeArea()`.

```sh
zig build $(sh tools/ios/zig-lib.sh) -Dtarget=aarch64-ios-simulator               # zig-out/ios/Counter.app, Gallery.app
zig build $(sh tools/ios/zig-lib.sh) run-gallery -Dtarget=aarch64-ios-simulator   # in the booted Simulator
zig build $(sh tools/ios/zig-lib.sh) run-gallery -Dtarget=aarch64-ios-simulator --watch   # again on every save
```

With `--watch`, each save builds the app, installs it and launches it
again in the Simulator in a few seconds, its output in the same terminal.
A release build (`-Doptimize=ReleaseSmall`) is stripped of its local
symbols as it is bundled: the counter is about 300 KB, the gallery about
500 KB, the renderer, text and widgets in them.

You need Xcode for the iOS SDK. Zig 0.17.0's std can't build programs for
iOS as it ships: it takes iOS for a system that can replace its process
image (`std.process.can_replace`). `tools/ios/zig-lib.sh` makes Zig's lib
folder again out of links to it, with that one line fixed, and prints the
`--zig-lib` flag that uses it (nothing, once Zig is fixed), which goes
first after `zig build`.

Devices, signing, app icons, extensions and iOS versions are in
[docs/ios.md](ios.md).

Windows show pages too, in WKWebView, with the same typed IPC as the Mac's.
WebKit loads with the first page, so an app without one doesn't pay for it.

On an iPad, an app built with `.multiple_windows` can have several windows
beside each other ([docs/ios.md](ios.md#ipad-windows)).

## Android

<p align="center"><img src="docs/images/android-gallery.png" width="720" alt="The gallery example on an Android phone in the emulator: its pages as a list, the task list typed into with the software keyboard up, and the list in dark mode"></p>

Native UI runs on Android with Linux's text and renderer, nanoui's TrueType
reader on Android's fonts and OpenGL ES 3 (or the CPU), on the NDK's
NativeActivity (`src/android/`). There's no Java of nanoui's own: the app's
`main` runs on a thread of its own with a looper, and Java's classes are
called through JNI where Android has no C interface (the clipboard, links,
dialogs, the software keyboard, the insets). As on iOS, the first window
fills the screen and windows shown after it cover it; a finger presses,
scrolls and flings, two pinch, and views are laid out clear of the bars,
the cutout and the keyboard. Back is Escape for the top window's view
first (a menu, a sheet or a page closes), then closes the top window, and
on the last one sends the app to the background. A mouse hovers, clicks
and scrolls; dark mode, rotation and density follow the system.

```sh
zig build -Dtarget=aarch64-linux-android               # zig-out/android/Counter.apk, Gallery.apk
sh tools/android/emulator.sh                           # an emulator without a window
zig build run-gallery -Dtarget=aarch64-linux-android   # installed and run there (or on a phone), its log here
```

What you need, an app's build.zig, and what isn't there yet:
[docs/android.md](android.md).
