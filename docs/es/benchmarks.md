[English](../benchmarks.md)

# Benchmarks de nanoui

Línea base: **[`v0.14.8`](https://github.com/justrach/nanoui/releases/tag/v0.14.8)** (2026-11-20).
Consulta la [hoja de ruta](roadmap.md) para el próximo trabajo de rendimiento, [hillclimb/README.md](../hillclimb/README.md) para las definiciones de escenas y [docs/linux-perf.md](linux-perf.md) para comparativas de frameworks en Linux x86_64 frente a GPUI, egui, iced, Slint y Clay.

## Método

Todas las tablas de frames y tamaños de binario de `hillclimb` a continuación se capturaron sobre la línea base `v0.14.7` en `ReleaseFast`, renderizando **30 frames de calentamiento seguidos de 300 frames medidos**, quedándose con la mejor de 3 ejecuciones por escena, headless y offscreen (sin abrir ventana). La tabla de arranque y PSS en reposo de Linux a continuación refleja `v0.14.8` ([PR #214](https://github.com/justrach/nanoui/pull/214)).

- **CPU de frame:** `build + layout + paint` por frame en milisegundos (mediana y p95).
- **CPU de encode:** tiempo de CPU subiendo instancias y codificando command buffers de Metal (o rasterizando en CPU en el backend portable).
- **GPU:** tiempo de ejecución en GPU del command buffer de Metal (`GPUEndTime - GPUStartTime`).
- **draw items:** instancias de GPU emitidas para el frame.

---

## macOS (Apple M3 Ultra)

Host: Apple M3 Ultra, macOS 26, `900×640` puntos a `2×` (`1800×1280` px).

### Metal + CoreText

```sh
cd hillclimb
zig build run -- --only nanoui --no-history
```

| escena | CPU de frame (mediana) | CPU de frame (p95) | build / layout / paint | CPU de encode | GPU | draw items |
|---|---:|---:|---:|---:|---:|---:|
| boxes | 0.103 ms | 0.126 ms | 0.047 / 0.018 / 0.028 ms | 0.028 ms | 0.238 ms | 1,201 |
| text | 0.187 ms | 0.220 ms | 0.031 / 0.061 / 0.086 ms | 0.027 ms | 0.049 ms | 1,201 |
| scroll | 0.665 ms | 0.717 ms | 0.187 / 0.311 / 0.145 ms | 0.029 ms | 0.039 ms | 1,221 |
| list | 0.096 ms | 0.111 ms | 0.008 / 0.053 / 0.034 ms | 0.020 ms | 0.039 ms | 813 |
| dashboard | 0.029 ms | 0.048 ms | 0.005 / 0.007 / 0.015 ms | 0.015 ms | 0.152 ms | 325 |
| springs | 0.647 ms | 0.813 ms | 0.494 / 0.058 / 0.093 ms | 0.035 ms | 0.120 ms | 2,001 |
| letters | 0.117 ms | 0.143 ms | 0.056 / 0.036 / 0.026 ms | 0.020 ms | 0.028 ms | 46 |

### Rasterizador de CPU portable (`-Dportable=true`)

Mide `src/ui/raster.zig` + `src/ui/text_tt.zig` en el mismo host Apple M3 Ultra (`900×640 @ 2×`). Ojo: `boxes` y `dashboard` ejecutan sombras gaussianas completas de 8 muestras en Y en hilos de CPU (`CPU de encode` ~19–20 ms), mientras que las rutas de GPU se quedan por debajo de 0.25 ms.

```sh
cd hillclimb
zig build -Dportable=true --prefix zig-out/cpu
./zig-out/cpu/bin/hillclimb --only nanoui --no-history
```

| escena | CPU de frame (mediana) | CPU de frame (p95) | CPU de encode (raster) | CPU de proceso / frame | draw items |
|---|---:|---:|---:|---:|---:|
| boxes | 0.107 ms | 0.118 ms | 19.142 ms | 241.160 ms | 1,201 |
| text | 0.159 ms | 0.184 ms | 1.134 ms | 7.686 ms | 1,201 |
| scroll | 0.574 ms | 0.627 ms | 0.831 ms | 10.855 ms | 1,221 |
| list | 0.050 ms | 0.056 ms | 0.783 ms | 9.909 ms | 813 |
| dashboard | 0.040 ms | 0.053 ms | 20.413 ms | 111.099 ms | 325 |
| springs | 0.639 ms | 0.855 ms | 1.720 ms | 23.655 ms | 2,001 |
| letters | 0.093 ms | 0.123 ms | 0.478 ms | 0.558 ms | 46 |

---

## iOS (Simulador de iPhone 18 Pro, iOS 27.2)

Medido headless con `xcrun simctl spawn` en un simulador de `iPhone 18 Pro` (`iOS 27.2`) usando el backend Metal + CoreText de nanoui (ejecutándose en la GPU del host Apple M3 Ultra).

```sh
cd hillclimb
zig build $(sh ../tools/ios/zig-lib.sh) -Dtarget=aarch64-ios-simulator --prefix zig-out/ios-sim
codesign --force --sign - --timestamp=none zig-out/ios-sim/bin/hillclimb
xcrun simctl spawn booted "$PWD/zig-out/ios-sim/bin/hillclimb" --only nanoui --no-history --width 393 --height 852 --scale 3
```

### iPhone en vertical (`393×852 @ 3×`, `1179×2556` px)

| escena | CPU de frame (mediana) | CPU de frame (p95) | build / layout / paint | CPU de encode | GPU | draw items |
|---|---:|---:|---:|---:|---:|---:|
| boxes | 0.215 ms | 0.499 ms | 0.078 / 0.044 / 0.072 ms | 0.079 ms | 0.062 ms | 1,201 |
| text | 0.188 ms | 0.478 ms | 0.022 / 0.065 / 0.092 ms | 0.037 ms | 0.075 ms | 1,201 |
| scroll | 0.653 ms | 1.051 ms | 0.158 / 0.312 / 0.155 ms | 0.038 ms | 0.087 ms | 1,390 |
| list | 0.283 ms | 0.444 ms | 0.019 / 0.159 / 0.107 ms | 0.064 ms | 0.085 ms | 1,020 |
| dashboard | 0.075 ms | 0.159 ms | 0.009 / 0.017 / 0.043 ms | 0.066 ms | 0.101 ms | 325 |
| springs | 1.489 ms | 1.939 ms | 1.037 / 0.155 / 0.280 ms | 0.109 ms | 0.084 ms | 2,001 |
| letters | 0.143 ms | 0.294 ms | 0.060 / 0.040 / 0.036 ms | 0.044 ms | 0.091 ms | 46 |

### Viewport de paridad con escritorio (`900×640 @ 2×`, `1800×1280` px)

| escena | CPU de frame (mediana) | CPU de frame (p95) | CPU de encode | GPU | draw items |
|---|---:|---:|---:|---:|---:|
| boxes | 0.091 ms | 0.456 ms | 0.052 ms | 0.087 ms | 1,201 |
| text | 0.237 ms | 0.567 ms | 0.055 ms | 0.061 ms | 1,201 |
| scroll | 1.542 ms | 1.976 ms | 0.086 ms | 0.095 ms | 1,221 |
| list | 0.295 ms | 0.569 ms | 0.078 ms | 0.105 ms | 813 |
| dashboard | 0.031 ms | 0.086 ms | 0.025 ms | 0.041 ms | 325 |
| springs | 0.806 ms | 2.028 ms | 0.071 ms | 0.092 ms | 2,001 |
| letters | 0.133 ms | 0.294 ms | 0.034 ms | 0.060 ms | 46 |

---

## iPadOS (Simulador de iPad Pro 13" M5, iPadOS 27.2)

Medido headless con `xcrun simctl spawn` en un simulador de `iPad Pro 13-inch (M5)` (runtime `iOS 27.2`) usando Metal + CoreText.

### iPad Pro 13" en horizontal (`1366×1024 @ 2×`, `2732×2048` px)

| escena | CPU de frame (mediana) | CPU de frame (p95) | build / layout / paint | CPU de encode | GPU | draw items |
|---|---:|---:|---:|---:|---:|---:|
| boxes | 0.096 ms | 0.248 ms | 0.034 / 0.022 / 0.030 ms | 0.058 ms | 0.080 ms | 1,201 |
| text | 0.296 ms | 0.543 ms | 0.025 / 0.103 / 0.107 ms | 0.064 ms | 0.110 ms | 1,201 |
| scroll | 0.803 ms | 2.039 ms | 0.179 / 0.387 / 0.173 ms | 0.071 ms | 0.117 ms | 1,540 |
| list | 0.209 ms | 0.408 ms | 0.012 / 0.125 / 0.062 ms | 0.063 ms | 0.108 ms | 1,176 |
| dashboard | 0.041 ms | 0.145 ms | 0.006 / 0.011 / 0.021 ms | 0.054 ms | 0.121 ms | 325 |
| springs | 0.802 ms | 1.000 ms | 0.604 / 0.066 / 0.132 ms | 0.075 ms | 0.121 ms | 2,001 |
| letters | 0.140 ms | 0.274 ms | 0.058 / 0.041 / 0.037 ms | 0.052 ms | 0.110 ms | 46 |

### Viewport de paridad con escritorio (`900×640 @ 2×`, `1800×1280` px)

| escena | CPU de frame (mediana) | CPU de frame (p95) | CPU de encode | GPU | draw items |
|---|---:|---:|---:|---:|---:|
| boxes | 0.095 ms | 0.135 ms | 0.058 ms | 0.072 ms | 1,201 |
| text | 0.209 ms | 0.381 ms | 0.057 ms | 0.068 ms | 1,201 |
| scroll | 0.705 ms | 0.997 ms | 0.061 ms | 0.079 ms | 1,221 |
| list | 0.136 ms | 0.236 ms | 0.046 ms | 0.049 ms | 813 |
| dashboard | 0.038 ms | 0.085 ms | 0.042 ms | 0.050 ms | 325 |
| springs | 0.732 ms | 1.343 ms | 0.063 ms | 0.109 ms | 2,001 |
| letters | 0.135 ms | 0.297 ms | 0.044 ms | 0.056 ms | 46 |

---

## Android

Los números de dispositivo de abajo se capturaron en un Moto G14 conectado. Para las escenas de rasterizado en CPU en un dispositivo conectado o un emulador headless (`sh tools/android/emulator.sh`), ejecuta:

```sh
cd hillclimb
zig build -Dtarget=aarch64-linux-android --prefix zig-out/android
adb push zig-out/android/bin/hillclimb /data/local/tmp/
adb shell /data/local/tmp/hillclimb --only nanoui --no-history --width 412 --height 915 --scale 3
```

### Referencia de viewport de móvil Android (host M3 Ultra, rasterizador de CPU portable)

Medido con el texto y el renderer de CPU de Android (`src/ui/text_tt.zig` + `src/ui/raster.zig`) en un viewport típico de móvil Android (`412×915 @ 3×`, `1236×2745` px) en el host Apple M3 Ultra como referencia sin GPU:

| escena | CPU de frame (mediana) | CPU de frame (p95) | CPU de encode (raster) | draw items |
|---|---:|---:|---:|---:|
| boxes | 0.111 ms | 0.126 ms | 19.491 ms | 1,201 |
| text | 0.163 ms | 0.197 ms | 1.081 ms | 1,201 |
| scroll | 0.592 ms | 0.665 ms | 1.164 ms | 1,440 |
| list | 0.062 ms | 0.081 ms | 1.138 ms | 1,072 |
| dashboard | 0.037 ms | 0.055 ms | 19.750 ms | 325 |
| springs | 0.666 ms | 0.832 ms | 1.909 ms | 2,001 |
| letters | 0.099 ms | 0.126 ms | 0.928 ms | 46 |

Los dispositivos Android reales con GPU dibujan mediante OpenGL ES 3 (`src/android/egl.zig` + `src/ui/opengl.zig`), evitando el coste de las sombras gaussianas en CPU de `boxes` y `dashboard`.

### Cadencia de frames en dispositivo (Moto G14, OpenGL ES 3)

Equipo: Moto G14 (Unisoc T7250, Mali-G57 MP1), Android 14 (API 34), `1080×2400` a 400 dpi (`432×960` puntos), 60 Hz. Gallery en `ReleaseFast`; la cadencia es la mediana del intervalo entre timestamps `frameReady` de SurfaceFlinger (`adb shell dumpsys SurfaceFlinger --latency <layer>`) durante un fling, cola de 15 frames.

| Página de la Gallery | antes del límite (2.5 px/pt) | límite 2.0 | límite 1.75 |
|---|---:|---:|---:|
| Home | 55.5 ms | 35.7 ms | 27.8 ms |
| Motion | 122 ms | 79.2 ms | 63.8 ms |

Las filas sin límite y con límite 2.0 se tomaron antes de la sincronización con v0.15.0 y la fila con límite 1.75 después; el dispositivo y el método son los mismos.

Esto es trabajo de fragmentos, no de CPU: `build + layout + paint` son 2-5 ms por frame, `sync` 0.5 ms y `swap` 1.2 ms, y `draw` se lleva el resto. Renderizar la página home a un cuarto de sus píxeles redujo su draw de 35 ms a 10.4 ms, así que la GPU está limitada por fill-rate.

A 1.75, Motion sigue siendo la página más pesada: draw 48.6 ms de mediana, sin layer groups en absoluto, paneles de cristal que valen unos 15 ms de eso (medido desactivando sus passes) y quads que cubren 5.05 Mpx frente a un frame de 1.27 Mpx.

---

## Linux (x86_64, rasterizado en CPU y arranque)

Consulta [docs/linux-perf.md](linux-perf.md) y `bench/frameworks.json` para las mediciones completas de rasterizado en CPU en Linux x86_64 (Ubuntu 24.04, `900×640 @ 2×`) y las comparativas de frameworks: nanoui supera a GPUI 0.2.2 en la CPU de frame de todas las escenas (`0.074` frente a `1.444 ms` en `boxes`, `0.205` frente a `2.285 ms` en `text`, `0.510` frente a `14.601 ms` en `scroll`, `0.571` frente a `5.562 ms` en `springs`) y rinde mejor que egui en `boxes`, `text` y `scroll`.

### Latencia de arranque y PSS en reposo de Linux (Xvfb, sin GPU, `ReleaseFast`)

Medido en GitHub Actions `ubuntu-24.04` (Xvfb + Mesa llvmpipe, sin GPU hardware, job `136069081683`) con `examples/counter` (`10.43 MiB`, `runs=9`, `tools/linux-startup-bench.py`), guiado por teoremas de Lean 4 en [`lean-proofs/NanoUI/LinuxStartup.lean`](../lean-proofs/NanoUI/LinuxStartup.lean):

| escenario | primer frame (mediana) | rango | PSS en reposo | CPU en reposo | traza |
|---|---:|---:|---:|---:|---|
| por defecto (sin GPU, caché caliente) | 74.3 ms | 70.9–75.3 ms | 74.3 MiB | 0.0 ms | `nanoui: first-frame (CPU)` |
| por defecto (sin GPU, caché fría) | 90.3 ms | 88.1–92.6 ms | 84.8 MiB | 0.0 ms | `nanoui: first-frame (CPU)` |
| por defecto (bus headless, sin portal) | 68.4 ms | 66.6–69.0 ms | 40.7 MiB | 0.0 ms | `nanoui: first-frame (CPU)` |
| GL por software forzado (`NANOUI_RENDERER=gl`, caché caliente) | 172.0 ms | 170.8–174.2 ms | 116.2 MiB | 10.0 ms | `nanoui: first-frame (OpenGL ES)` |
| GL por software forzado (`NANOUI_RENDERER=gl`, caché fría) | 723.7 ms | 718.1–726.1 ms | 180.0 MiB | 70.0 ms | `nanoui: first-frame (OpenGL ES)` |

Frente a GL por software forzado bajo Xvfb/llvmpipe: **-57%** en el primer frame en caliente (`74.3 ms` frente a `172.0 ms`), **-88%** (`8.0×` más rápido) en el primer frame con caché fría (`90.3 ms` frente a `723.7 ms`), **-36%** a **-53%** de PSS en reposo (`74.3–84.8 MiB`, o `40.7 MiB` sin portal, frente a `116.2–180.0 MiB`) y **0.0 ms** de CPU en reposo.

---

## Tamaños de binario (`v0.14.7`)

Tamaños de binario sin strip medidos con Zig 0.17.0 en `v0.14.7` (más la línea base documentada del APK de Android de [docs/android.md](android.md)):

| destino | modo | `counter` | `gallery` | `hello` |
|---|---|---:|---:|---:|
| macOS (`aarch64-macos`) | `ReleaseFast` | 1.75 MB (1,753,400 B) | 2.69 MB (2,687,816 B) | 1.78 MB (1,780,616 B) |
| macOS (`aarch64-macos`) | `ReleaseSmall` | 934 KB (933,752 B) | 1.51 MB (1,512,552 B) | 952 KB (952,056 B) |
| iOS Sim (`aarch64-ios-simulator`) | `ReleaseSmall` | 661 KB (660,720 B) | 874 KB (874,496 B) | 661 KB (660,736 B) |
| Android (`aarch64-linux-android`, [docs/android.md](android.md)) | `ReleaseSmall` | — | ~730 KB APK | — |
