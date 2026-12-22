[English](../cli.md)

# CLI `nui`

`nui` es la herramienta de línea de comandos para crear, compilar, testear y
verificar apps nanoui — pensada tanto para personas como para agentes de código.
Todos los comandos aceptan `--json` para salida legible por máquina y nunca abren
una ventana GUI salvo que ejecutes `nui run` (o `nui dev`).

## Instalación

Requisitos: **Zig 0.16.0 o 0.17.0** (más el SDK de macOS / Xcode en macOS, GTK 4 o
GTK 3 en tiempo de ejecución en Linux).

Desde un checkout de nanoui:

```sh
sh tools/install-nui.sh --from-source
# installs ReleaseSafe `nui` into ~/.local/bin (override with --dir PATH)
```

En Windows PowerShell:

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File tools/install-nui.ps1 -FromSource
# installs ReleaseSafe `nui.exe` into %LOCALAPPDATA%\nanoui\bin (override with -Dir PATH)
```

O desde un release de GitHub (una vez publicado en un tag):

```sh
sh tools/install-nui.sh                 # macOS / Linux
pwsh -File tools/install-nui.ps1        # Windows
```

O compila directamente en `zig-out/bin/nui`:

```sh
zig build nui -Doptimize=ReleaseSafe
```

Comprueba tu entorno en cualquier momento:

```sh
nui doctor
nui doctor --target ios-sim
nui doctor --target android
```

## Crear un proyecto

```sh
nui start my-app                       # native counter starter (default)
nui start my-app --template kit        # nanoui.kit components + toasts + tabs
nui start my-app --template page       # system webview + typed Zig <-> JS IPC
```

Opciones:

- `--local PATH` — enlaza un checkout local de nanoui en lugar de descargarlo de GitHub
- `--nanoui REF` — fija un tag o commit concreto de nanoui (por defecto: el que coincide con la versión de `nui`)
- `--id BUNDLE_ID` — id de bundle/aplicación para iOS y Android (por defecto: `dev.nanoui.<name>`)
- `--dir PATH` — directorio de destino (por defecto: `NAME`)
- `--no-build` — genera los archivos sin ejecutar el `zig build` inicial

Las apps generadas incluyen un `build.zig` multiplataforma compatible con escritorio, iOS,
Android y WebGPU (`wasm32-wasi`), además de specs offscreen de `ui.Tester` y un
`AGENTS.md` con flujos de trabajo headless seguros.

## Compilar, comprobar e iterar

Todos los comandos de proyecto encuentran automáticamente el `build.zig.zon`
(o `build.zig`) ancestro más cercano, así que funcionan desde `src/` o cualquier subdirectorio:

```sh
nui build                              # native debug build
nui build --release                    # ReleaseFast
nui build --small                      # ReleaseSmall
nui build --portable                   # portable TrueType text + CPU renderer
nui build --target linux               # x86_64-linux-gnu
nui build --target windows             # x86_64-windows-gnu
nui build --target ios-sim             # aarch64-ios-simulator (resolves zig-lib.sh)
nui build --target android             # aarch64-linux-android APK
nui build --target web                 # wasm32-wasi WebGPU bundle in zig-out/web/
```

Alias de destinos:

| Alias | Destino de Zig |
|---|---|
| `macos` / `macos-arm64` | `aarch64-macos` |
| `macos-x64` | `x86_64-macos` |
| `linux` / `linux-x64` | `x86_64-linux-gnu` |
| `linux-arm64` | `aarch64-linux-gnu` |
| `windows` / `windows-x64` | `x86_64-windows-gnu` |
| `windows-arm64` | `aarch64-windows-gnu` |
| `ios-sim` / `ios-simulator` | `aarch64-ios-simulator` |
| `ios` | `aarch64-ios` |
| `android` / `android-arm64` | `aarch64-linux-android` |
| `android-x64` | `x86_64-linux-android` |
| `web` / `wasm` | `wasm32-wasi` |

Cualquier triple completo de Zig que contenga `-` (por ejemplo `aarch64-macos.14.0`)
también se pasa directamente.

Bucles de verificación y watch:

```sh
nui test                               # run ui.Tester specs offscreen
nui test --portable                    # run with nanoui's CPU renderer
nui test --all                         # run both native and portable CPU suites
nui test --filter "Reset"              # filter tests by name
nui check --lines                      # zig fmt --check + <=600 lines/file + build + test
nui dev --test                         # watch and re-run tests headlessly on save
nui dev                                # watch and relaunch the app window (interactive)
nui run -- --nanoui-dark               # pass flags after `--` to the app
nui info                               # show project name, root, and nanoui source
```

## Snapshots headless y bindings de webview

Renderiza la primera ventana de UI nativa offscreen a un PNG sin abrir ventana:

```sh
nui snapshot --out shots/light.png
nui snapshot --out shots/dark.png --dark --script "click:Increment;click:Increment"
nui snapshot --out shots/cpu.png --portable --wait 0.5
```

Para apps de webview (`--template page`):

```sh
nui gen                                # emits src/frontend/nanoui.{js,d.ts} (or frontend/)
nui snapshot --eval 'import("/nanoui.js").then(async m => { nanoui.log(await m.Greeter.greet("Ada")); nanoui.window.close(); })'
```

## Salida legible por máquina (`--json`)

Coloca `--json` en cualquier lugar antes de `--`. Los diagnósticos del compilador al fallar se
capturan en el campo `"detail"` del objeto JSON para que stdout siga siendo JSON válido:

```sh
nui check --lines --json
nui snapshot --out shot.png --script "click:Increment" --json
```
