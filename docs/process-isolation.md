[Español](es/process-isolation.md)

# Site and process isolation

Why: today one bug in a page's parser, decoder or script can take the whole
browser down with it, and a page's code can reach everything the browser can.
The README of nanobrowser says it plainly: *"Not safe for hostile sites yet.
Nothing is sandboxed: a page's scripts, parsers and decoders share one process
with everything else."* This is the plan to change that, in phases, each one
useful on its own.

Scope: nanoui (the framework: windows, input, renderers) and nanobrowser (the
engine: DOM, CSS, layout, JavaScript). iOS is out of the process part: an app
there cannot spawn helper processes for its own engine, so on iOS the boundary
is the app sandbox alone (see the platform matrix).

## What is true today

- One process for everything: the shell (tabs, strip, omnibox), every page of
  every tab, every frame, and every worker. `apps/nanobrowser/src/shell/browser.zig`
  holds the tabs; each `Tab` (`shell/tab.zig`) holds a `Page` (`page.zig`).
- Threads, not processes: HTTP is asynchronous (`src/http.zig` sends and
  answers on the main thread; `http_portable.zig` runs a request on a thread
  of its own); Windows has a vblank thread; Android runs the app on a thread
  of its own (`src/android/activity.zig`).
  `posix_spawnp` appears once, to start WebKitGTK for webview windows
  (`src/linux/webkit.zig`), never for our own engine.
- Workers are not isolated: `Worker` runs on the UI thread, a turn at a time
  among the page's (README of nanobrowser).
- The only boundary between a page and the shell is `Page.Host`
  (`apps/nanobrowser/src/page.zig`): navigate, redraw, loaded, uiContext,
  viewport, urlChanged, history, retire. Every one of those is a message
  already; today it is a function pointer.
- Nothing shared: no `shm_open`, `memfd` or `mmap` in nanoui outside what the
  OS libs do; the page draws into the same `ui.Context` as the shell
  (`page_view.zig` opens boxes in the browser's context).
- `src/ipc.zig` is the webview page↔app API (bound services, typed events),
  not a process transport.

## What crosses the boundary

The renderer keeps: the document, its arena, the CSS engine, layout, the
display list, the JavaScript world, the workers of that page, and the
page's cookies and storage.

The browser process keeps: the window and its native UI, the strip and
omnibox, tab and history models, the network (in the target model), the
clipboard, dialogs, and every file the user opened.

Messages, browser → renderer:
- input: pointer, wheel, keys, text operations, IME composition, resize,
  focus, visibility, zoom.
- navigation: load this URL (or this HTML), stop, reload, go back/forward,
  find.
- policy: the CSP headers of the document, permissions, settings.

Messages, renderer → browser:
- navigation requests (a link, a form, a redirect, `window.open`), title and
  URL changes, history pushes.
- frames: the display list (or pixels), hit regions, text field state,
  cursor wants, dialogs asked (`alert`, `confirm`, file pickers).
- network: in the sandboxed model, every fetch (the renderer has no socket).
- lifecycle: crash, hang, out-of-memory.

The `Host` struct is already this list. Phase 0 turns it into data.

## The shape

```
browser process                     renderer process (one per site instance)
┌─────────────────────────┐  IPC   ┌──────────────────────────────┐
│ window, strip, omnibox  │◄──────►│ Page: DOM, CSS, layout, JS   │
│ tabs, history, session │  socket│ workers of that page         │
│ network, disk, clip    │  + shm │ no files, no sockets (P2+)   │
│ GPU compositor         │        │ seccomp / AppContainer / ... │
└─────────────────────────┘        └──────────────────────────────┘
```

Transport: a socketpair (`std.posix.socketpair`, `SOCK_SEQPACKET`) for small
messages, length-prefixed; shared memory (`memfd_create` + `mmap` on Linux and
Android, `shm_open` on macOS, named sections on Windows) for the big ones:
display lists, image pixels, glyph atlases, input buffers.

Two ways for the renderer to say what it drew, decided per phase:
- **pixels**: draw the page area with the existing CPU rasterizer
  (`src/ui/raster.zig`) into a shared buffer; the browser process presents it.
  Simple, works everywhere, no GPU sharing. Phase 1.
- **display list**: serialize what `page_view.zig` opened (boxes, text runs,
  pictures), and let the browser process build and draw them with the real
  renderer. Cheaper on battery, needs a stable serialization and the text
  system split (shaping in the renderer, glyphs in the browser). Phase 4.

Phase 1 picks pixels on purpose: it proves the boundary with the least
machinery, and the CPU renderer already matches the Metal one.

## Phases

### Phase 0: the boundary, in one process

Goal: the shell and the engine talk only through messages, with no behavior
change. No fork yet.

Work:
- Add `apps/nanobrowser/src/client.zig`: the message types above, with owned
  payloads (arena-backed per dispatch), and a `Client` queue the shell drains
  each frame.
- Turn `Page.Host` into that queue: each callback appends a message instead
  of calling the shell. The shell handles them where it handled the calls.
- Add `Renderer` (`apps/nanobrowser/src/renderer.zig`) owning the pages of
  one tab (page, frames, workers) with `handle(Message) -> []Message` and no
  pointer to the Browser. `Tab` holds a `Renderer`.
- Serialize the frame output: a `Frame` struct with the page rectangle, the
  display list items opened, and the hit regions (the Tester's context can
  be asked for them), so the shell can draw a page it didn't build.

Tests: every existing browser test passes untouched (`zig build test` in
`apps/nanobrowser`); new unit tests for each message round trip and for the
queue order; a test that a page's navigation never calls the shell
directly.

Exit: `Renderer` has no reference to `Browser` and the suite is green.

### Phase 1: one renderer process

Goal: the engine of a tab runs in a child process; the browser survives its
death.

Work:
- Spawn: `std.process.Child` with a socketpair and the renderer's args
  (a hidden mode: `nanobrowser --renderer=FD`), one child for the first tab.
- Loop: the browser process polls the socket in its event loop (nanoui's
  fd watches exist on Linux, Windows, macOS); the renderer runs its own
  loop on the engine side, with the page's timers.
- Pixels: the renderer draws the page area with the CPU rasterizer into a
  shared buffer; the browser draws it as an image box under the strip. Hit
  regions and text field state come along.
- Crash isolation: a signalled renderer is a "page crashed" view with
  reload; the strip, the other tabs and the app live on.
- First frame of each tab: one renderer per tab at first (site isolation
  comes later), so a crash costs one tab.

Tests: run the app hidden with `--nanoui-snapshot` and compare the page
pixels to the in-process run; a test that `kill -9` on the renderer shows
the crashed view and reload starts a new one; the loopback server tests
(fetch, cookies) run through the renderer.

Exit: all of nanobrowser's suite passes with the page in a child process;
crashing it is contained.

### Phase 2: the sandbox

Goal: the renderer can do only what a page needs, and the browser process is
the only one with the user's things.

Work:
- Network leaves the renderer: `http.fetch` becomes an IPC call; the browser
  process performs it (with the page's cookies, CSP still checked in the
  renderer where the document lives, and again where it can be).
- Files leave the renderer: fonts are read by the browser and shared (a
  font file is mapped read-only), uploads/downloads go through it.
- Platform sandboxes:
  - Linux: unprivileged user namespace + mount namespace (no files but the
    fonts and the shm), network namespace without interfaces, `seccomp-bpf`
    allowlist.
  - Android: `fork` from the app's thread or a `:sandbox` process, `seccomp`
    with the NDK's filter, no Java beyond what the process needs.
  - macOS: the app's sandbox already exists; an XPC service or a forked
    child with a tighter sandbox profile, no network entitlement on it.
  - Windows: `AppContainer` (no network capability), job object limits,
    restricted token.
- Limits: address space cap, file size cap, CPU time, renderer count.

Tests: a renderer test that `socket()` and `open("/etc/passwd")` fail (the
sandbox's own probe, run at startup and logged); a page that tries both and
sees a fetch error / a read error; the suite still green.

Exit: the renderer runs under the sandbox on Linux (and the other platforms
as they are checked), with the probes denied.

### Phase 3: site isolation

Goal: one site's page cannot read another's memory, even by a bug in the
engine.

Work:
- `SiteInstance`: keyed by scheme + eTLD+1 (a public suffix list in the
  browser process), one renderer per site instance, process-per-site
  semantics for the same site.
- Cross-origin iframes in their own process (OOPIF): the parent's document
  proxy talks to the child's renderer; `postMessage` and navigation go
  through the browser process; a frame's process is chosen by its URL, not
  by its parent.
- `BrowsingContextGroup`: which pages can script each other.
- Renderer reuse, a cap (say 6), and recycling on memory pressure.
- The shell: a tab's title, URL and favicon now come from several frames.

Tests: a page with iframes from two loopback origins reports different
process ids (a test hook, not a page API); a crash of the cross-site iframe
leaves the parent alive; `window.parent` across sites is the proxy with
the right properties.

Exit: cross-site frames have different processes and the suite passes.

### Phase 4: hardening and the rest

Goal: the remaining attack surface and the rendering cost.

Work:
- GPU process (WebGL/WebGPU), a network service, an image decoder process,
  a font service: each a smaller sandbox than the renderer.
- Shared memory for the display list and images; text shaped in the
  renderer, glyphs in the browser (or a font service).
- Spectre-class mitigations: site isolation is the base; cross-origin
  read blocking, `CORB`-like filtering, timers clamped, `Cross-Origin-Opener`
  and `-Embedder` policies where the engine knows them.
- Hang detection: a renderer that stops answering is killed and reloaded.
- Fuzzing: the parser, CSS, decoders, and the IPC deserializer (a fuzzer for
  every message), with a corpus in the repo.
- Crash reports: a local minidump path, no network by default.

Exit: the isolation table below is checked on each platform, with tests.

## Platform matrix

| | process split | sandbox | notes |
|---|---|---|---|
| Linux | yes | user ns + seccomp | the reference, checked in the container |
| macOS | yes | app sandbox + profile | XPC service or forked child |
| Windows | yes | AppContainer + job | `CreateProcess`, named shm |
| Android | yes | seccomp + SELinux | the app thread model already exists |
| iOS | no | app sandbox only | no child processes for a custom engine |

## Alternatives considered

- **Threads with a JS context per tab**: no memory boundary; a Zig bug in the
  engine stays fatal. Rejected as a security boundary, kept as today's model
  until phase 1.
- **A WASM renderer inside a WASM runtime** (the engine compiled to wasm,
  the runtime providing the sandbox): a memory-safe boundary for free, but
  the engine needs threads, fonts, and the GPU, and the port would be a
  second engine. Not rejected for a later look; not this plan.
- **A webview**: WebKit/Chromium already do all of this, but then the engine
  is not ours, which is the point of nanobrowser.
- **Per-tab processes without site isolation**: useful (phase 1) but a
  cross-site iframe in the same tab still shares memory. Not enough.

## What this is not

- It is not a promise that the engine becomes safe to bank with: the
  sandbox limits what a bug can reach; the engine's own correctness is the
  rest, and fuzzing is part of it.
- It does not move the UI process into the sandbox: the browser process
  keeps the user's files and the window, as browsers do.
- iOS stays in-process: its sandbox is the boundary.

## Where this stands

- **Phase 0, done** (`6da2644`): `Page.Host` sends `client.Message`s (navigate,
  redraw, loaded, url changed, history); the browser keeps them in a queue
  that copies what they carry, drains it each frame and after each script
  task; `Renderer` owns a tab's page; `Tab` is the browser's side. The
  queries that still reach back (`uiContext`, `viewport`) and the page
  hand-off (`retire`) are named in `page.zig`, to go when the engine owns its
  text and its pages.
- **Phase 1, started** (`3d7daea`, `3fedae2`): messages encode with a
  renderer id and decode without the sender; `transport.zig` moves framed
  messages over a socket pair (POSIX, close-on-exec); and the binary has a
  hidden renderer mode: `--renderer-ping` spawns it as a child whose stdin is
  one end of the pair, sends it a serialized navigation and reads the answer
  it sends back. The page engine now runs in the child, in an offscreen
  nanoui frame (`ui.Tester`, no window): a `data:` page is parsed, laid out
  and drawn there, and the page's own "loaded" message carries its title
  back to the parent. The frame's pixels come back through shared memory
  (`shm.zig`: a header with an atomically published epoch, `memfd` on Linux,
  `shm_open` on Apple's systems; Windows is unsupported for now):
  `--renderer-ping` reads what the child drew, clicks and types in it, and
  reads the changed frames. The browser draws that frame where the page
  goes (`ui.image` of the mapped pixels), forwards pointer, text and keys to
  the renderer, and takes its messages as a local engine's would:
  `NANOBROWSER_REMOTE=1` turns it on. The frame follows the window (a
  seqlock in its header, the mapping kept while it fits: the renderer
  re-sizes the view without remapping) and a form's body crosses with
  its navigation. The renderer's HTTP goes to the browser too: `fetch.zig`
  sends the request over the channel, the browser process makes it with
  nanoui.http (it has the network) and the answer comes back to the
  callback that asked. Files cross the same way: `files.zig` sends a
  `file://` read to the browser, which has the user's files, and its bytes
  come back in pieces the channel can carry; `data:` URLs stay in the
  renderer, which decodes them itself. Fonts cross too: the browser sends
  the installed font files it has, the renderer registers them by path and
  stops looking at the disk (`font_share.zig`); on Apple's systems CoreText
  serves the fonts and nothing crosses.
- **The sandbox, on Linux** (`sandbox.zig`): the renderer unshares a user
  namespace of its own (with a mount and network namespace it owns), chroots
  into a root with nothing in it, and installs a seccomp filter that refuses
  sockets. It is capped at 2 GiB of address space, 1 MiB written to a file
  and an hour of CPU (backstops, not budgets), and the browser runs six
  renderers at once: past that a tab's engine stays in process. A probe at
  startup checks that `socket()` and `open("/etc/passwd")` fail and reads
  the caps back, logging what stayed open; where `unshare` is not permitted
  (a locked-down container), the renderer says so and runs unsandboxed
  rather than not at all. The renderer ping and its pages still draw: the
  channel, the frame and the fonts are open before the door closes.
- **Phase 3, started**: a site is its scheme and registrable domain
  (eTLD+1), from a subset of the public suffix list (`site.zig`), and a
  renderer serves one site: a tab that navigates to another site gets a
  new renderer process, and the old one, with the old site's page, is
  parked for a later tab of that site (its page reset to a blank one first,
  and taken again only once that blank page has loaded, so nothing of the
  old tab can arrive after the new one): two are kept, more are stopped.
  A cross-site iframe splits too (OOPIF): its renderer asks the browser for
  a process for it (`frame_create`, with where it is; `frame_rect` as the
  layout moves it; `frame_destroy` when it goes), the browser starts one for
  the frame's site, draws its pixels over the page at the parent's
  rectangle and routes pointer and keyboard input to the deepest frame
  under them; the iframe's renderer is stopped with its tab or when the
  frame does, and counts against the same cap. Fonts now go to every
  renderer the browser starts, tab or frame: the sandbox keeps them from
  the disk.
  Not yet: browsing context groups, two tabs sharing one renderer at the
  same time, or `window.parent` and `postMessage` across a frame's process
  boundary (the child's `parent` is still itself); a frame is drawn over
  its parent's content, not in its z-order.

## Rough size

Phase 0: days. Phase 1: one to two weeks for pixels over shm on Linux, plus
per-platform transport work. Phase 2: a week per platform for the sandbox,
after the network is out of the renderer. Phase 3: weeks: the site instance
model touches every navigation and frame. Phase 4: never quite done, as
browsers go.
