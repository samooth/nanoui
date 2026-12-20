[Español](es/apps.md)

# Apps

## [nanoterm](https://github.com/justrach/nanoterm) & [nanomon](https://github.com/justrach/nanomon)

<p align="center">
  <a href="https://github.com/justrach/nanoterm"><img src="docs/images/nanoterm-light.png" width="48%" alt="nanoterm: an agent's answer with a native visual"></a>
  <a href="https://github.com/justrach/nanomon"><img src="docs/images/nanomon-dark.png" width="48%" alt="nanomon: the overview with graff's suggestions"></a>
</p>

- **[nanoterm](https://github.com/justrach/nanoterm):** a terminal of blocks, in the manner of Warp, with a coding agent (graff or Claude Code) over ACP. It has native visuals, a ⌘P launcher, and SSH sessions where the agent works on the remote host.
- **[nanomon](https://github.com/justrach/nanomon):** an activity monitor in Codegraff colors, with cell graphs of CPU, memory, GPU, disk and network. You can quit several processes at once, and a graff bubble suggests what to quit.

## [nanostudio](https://github.com/justrach/nanostudio) & [nanofly](https://github.com/justrach/nanofly)

<p align="center">
  <a href="https://github.com/justrach/nanostudio"><img src="docs/images/nanostudio-dark.png" width="58%" alt="nanostudio: the editor with a zoom on the timeline"></a>
  <a href="https://github.com/justrach/nanofly"><img src="docs/images/nanofly.png" width="32%" alt="nanofly: Singapore to San Francisco over the Pacific, with the weather's radar, and the flight's card in a sheet of glass"></a>
</p>

- **[nanostudio](https://github.com/justrach/nanostudio):** a screen recorder and editor. It records a display or a window with its sound, then zooms where you clicked. You can trim, speed up and dress the take, and export it. Every frame, preview and export alike, is a nanoui view.
- **[nanofly](https://github.com/justrach/nanofly):** flights, live, on a map, for iPhone (and the Mac), after Flighty. It finds a flight's route, follows it from open ADS-B data, and says when it lands by each airport's clock, with the weather there. Its map, drawn by `ui.canvas`, has the night's side, the weather's radar and the planes around; you can pinch it, and its card is a sheet of Liquid Glass you drag between three heights.

## [nanomail](https://github.com/gstohl/nanomail) & [nanolight](https://github.com/justrach/nanolight)

<p align="center">
  <a href="https://github.com/gstohl/nanomail"><img src="docs/images/nanomail-dark.png" width="48%" alt="nanomail: a message with links and a picture, shared mailboxes in the sidebar"></a>
  <a href="https://github.com/justrach/nanolight"><img src="docs/images/nanolight.jpg" width="48%" alt="Nanolight: its panel has found Safari from 'saf'"></a>
</p>

- **[nanomail](https://github.com/gstohl/nanomail):** a JMAP mail client for macOS and iOS. It shows rich mail with links and pictures, loading pictures from the web only when you ask. New mail arrives by push, and mailboxes others share with you appear with what you may do in them. It signs in with a password, a token, or OAuth in the browser.
- **[nanolight](https://github.com/justrach/nanolight):** a launcher for the Mac, Windows and Linux. It finds apps as you type (initials and typos too), does math, and completes Google searches inline, showing the results in its own panel. It runs Raycast extensions and script commands, and asks Grok or searches X a row away.

## [nanodocs](https://github.com/justrach/nanodocs), [nanobrowser](../apps/nanobrowser) & [nanocua](../apps/nanocua)

<p align="center">
  <a href="https://github.com/justrach/nanodocs"><img src="docs/images/nanodocs-light.png" width="48%" alt="nanodocs in Paper mode: rendering nanoui's README natively on the GPU with Liquid Glass capsules"></a>
  <a href="https://github.com/justrach/nanodocs"><img src="docs/images/nanodocs-dark.png" width="48%" alt="nanodocs in Dark mode: rendering an agent HTML report from .nanoui/shelf/ with the Discord .env inspector open"></a>
</p>

- **[nanodocs](https://github.com/justrach/nanodocs):** a native GPU Markdown (`.md`) and HTML (`.html`) studio and agent artifact shelf (`.nanoui/shelf/`), with Liquid Glass capsules, warm paper and obsidian palettes, 120 Hz transaction-synced live resize, and a `.env` Discord server inspector.
- **[nanobrowser](../apps/nanobrowser):** a web browser on nanoui with an engine of its own in Zig — no WebKit, no Blink, no Gecko, and no C (WHATWG HTML, CSS cascade, block/flex/grid/table layout, display list, and bytecode JS VM).
- **[nanocua](../apps/nanocua):** lets coding agents see and use apps on your Mac in the background through the accessibility tree and an MCP server, with a native nanoui control panel and stop switch (**⌃⌥⌘.**).

Download them for macOS: [nanoterm](https://github.com/justrach/nanoterm/releases/latest/download/nanoterm-macos-arm64.dmg) · [nanomon](https://github.com/justrach/nanomon/releases/latest/download/nanomon-macos-arm64.dmg) · [nanostudio](https://github.com/justrach/nanostudio/releases/latest/download/nanostudio-macos-arm64.dmg) · [nanolight](https://github.com/justrach/nanolight/releases/latest/download/nanolight-macos-arm64.dmg). nanomail and nanodocs build from source (`zig build`). They live in `apps/` as submodules; use `--fork=../..` to build one against a local checkout.
