[English](../linux-perf.md)

# Escalada de rendimiento en Linux

Mediciones headless de nanoui en Linux contra sí mismo y contra otros
frameworks de GUI. La fuente de verdad en JSON es `bench/frameworks.json`.

Host: Ubuntu 24.04, x86_64, **sin GPU dedicada**. nanoui dibuja con
`src/ui/raster.zig` a través de `ui.Tester` (offscreen, 900×640 a 2×).
rustc **1.99.1** (rustup stable). Mesa **lavapipe** (llvmpipe LLVM 20.1.2)
es el ICD de Vulkan bajo `xvfb-run`.

## Método

Escenas: `boxes` (600 rectángulos con sombra en movimiento), `text`, `scroll`, `list`,
`dashboard`, `springs` (2 000 cajas de `ui.motion`), `letters`. 30 fotogramas de
calentamiento, 20 medidos. Un cambio solo se conserva si una escena mejora más
de un 3% y nada importante empeora más que eso.

GPUI 0.2.2 se compila con su backend Linux X11 + Blade. Se abre una ventana
en Xvfb y se cronometra `Window::draw` (layout, prepaint, paint, scene).
La **presentación de Blade se colgó** en la ruta de vsync de lavapipe, así que la
presentación por GPU no está en los tiempos de GPUI. También se registra
`TestAppContext` (con la presentación descartada) y coincide con los tiempos
de dibujado de X11.

## Resultados (tras la escalada, con GPUI)

La CPU de fotograma es build + layout + paint (nanoui `Tester.frame` / GPUI
`Window::draw`). La codificación es el rasterizado de la CPU de nanoui a píxeles.

| escena | fotograma nanoui | codificación nanoui | fotograma GPUI (X11/Blade) | egui | árbol iced | slint | clay |
|---|---:|---:|---:|---:|---:|---:|---:|
| boxes | 0.074 ms | 24.0 ms | 1.444 ms | 0.107 | 0.072* | ≤1.05† | 0.064 |
| text | 0.205 ms | 2.1 ms | 2.285 ms | 0.315 | 0.033* | 17.4 | — |
| scroll | 0.510 ms | 2.0 ms | 14.601 ms | 1.431 | 0.377* | ≤1.14† | — |
| list | 0.057 ms | 2.0 ms | 0.380 ms | — | — | — | — |
| dashboard | 0.044 ms | 12.8 ms | 0.340 ms | — | — | — | — |
| springs | 0.571 ms | 4.7 ms | 5.562 ms | 0.334‡ | 0.281*‡ | ≤1.04†‡ | — |
| letters | 0.081 ms | 0.71 ms | 1.474 ms | — | — | — | — |

\* los tiempos de iced son solo la construcción del árbol de widgets (sin hook de layout/present).
† suelo de 1 ms del temporizador de Slint excepto en text.
‡ los "springs" de egui/iced/slint son desplazamientos con `sin()`. GPUI y nanoui resuelven
el mismo resorte en forma cerrada (k=240, c=26, m=1).

nanoui **va por delante de GPUI en la CPU de fotograma de todas las escenas**
(unas 10–30× en boxes/text/scroll/springs). Va por delante de egui en boxes,
text y scroll. Clay sigue ligeramente por delante en el layout de boxes
(0.064 frente a 0.074) y no dibuja nada.

La diferencia en Linux frente a una ventana GPUI en vivo es la
**codificación**, no el tick de la vista: las sombras gaussianas de
boxes/dashboard cuestan 13–24 ms en la CPU. La presentación de Blade de GPUI
no se cronometró aquí (se colgó en lavapipe). Una ventana de CPU a 60 Hz
perdería fotogramas en esas dos escenas; la ruta OpenGL es la ruta en vivo
prevista cuando hay GPU.

`--cheap-shadow` (1 muestra en Y en vez de las 4 de Metal) recorta la
codificación de boxes 24.0 → 13.5 ms (−44%) y la de dashboard
12.8 → 7.4 ms (−42%). **No** coincide con los tests de rasterizado de Metal;
el valor por defecto sigue siendo el de Metal (4 entonces, 8 ahora).

Binario ReleaseFast: gallery 8.1 MB, counter 6.9 MB. La CPU en reposo es 0
(nada hace polling).

## Pasos

### 0. Línea base

Ampliación de la API de Motion y `scroll_max` en cada contenedor desplazable.
Primeros números en Linux: fotograma de springs 0.807 ms (build 0.682),
codificación de boxes 26 ms.

### 1. `ui.keyInt` (conservado, springs −9.3%)

Claves enteras para la escena de 2 000 cajas. Sin cadenas formateadas por caja
y por fotograma.

### 2. Reutilizar `ui.Canvas` (conservado)

La ruta de CPU de hill-climb ahora dibuja en un búfer retenido, como hace una
ventana de Linux. codificación de letters −65%, codificación de dashboard
−46%, codificación de text −47%. boxes sigue redibujando todo el framebuffer
(todas las sombras se mueven).

### 3. `Channel.sample` con t ≤ 0 (conservado, springs −11.5%)

`retarget` muestrea el movimiento anterior y luego vuelve a muestrear en
t = 0. El segundo muestreo se saltaba la matriz del resorte.

### 4. Caché del último valor de `Spring.matrix` (conservado, springs −11.9%)

Los canales de un mismo resorte comparten reloj. La última solución en forma
cerrada se reutiliza cuando coinciden la rigidez, el amortiguamiento, la masa y t.

CPU de fotograma de springs: **0.807 → 0.571 ms (−29%)**.

### 5. GPUI / iced / Slint (rustc 1.99.1)

GPUI 0.2.2 compila. La ventana X11 se abre bajo Xvfb con el ICD lavapipe.
`Window::draw` tarda 1.4–14.6 ms según la escena. La presentación de Blade
nunca volvió en lavapipe, así que esos tiempos son solo la construcción de la
escena.

iced 0.13 y Slint 1.18 también compilan. iced no expone ningún hook por
dibujado (tiempos solo del árbol). El renderizador software de Slint funciona;
un temporizador de 1 ms marca el suelo en la mayoría de escenas.

### 6. Sombra barata en CPU (flag, conservado)

`ui.raster.shapes.shadow_samples` usa por defecto el recuento de Metal
(4 entonces, 8 ahora). `hillclimb --cheap-shadow` lo pone en 1. codificación de
boxes **24.0 → 13.5 ms**. Un intento con SIMD de 4 muestras / salto de interior
no superó los 24 ms sin romper la igualdad del rasterizado, así que no se
conservó en la ruta por defecto.

## Omisiones

Dioxus, Flutter, Qt Quick, widgets de GTK4, Tauri, Electron, mygo: los motivos
están en `skips` de `bench/frameworks.json`. GPUI, iced y Slint ya no se omiten.

## Dónde nanoui sigue por detrás

- **frente a la presentación de GPUI:** no medido. La brecha esperada en la
  ruta en vivo son las sombras gaussianas en CPU de nanoui (13–24 ms de
  codificación) frente a la GPU de Blade de GPUI. La CPU de fotograma ya va
  por delante.
- **frente a los springs de egui:** egui no resuelve resortes.
- **frente a Clay en boxes:** Clay emite 600 comandos planos y ninguna sombra.
- **frente a Slint en text:** los 17 ms de Slint incluyen la presentación
  software de una rejilla de texto de 300 celdas; el fotograma de nanoui es
  0.2 ms y la codificación 2.1 ms.
- **sombras en CPU:** la codificación por defecto de 4 muestras sigue en
  ~24 ms en boxes. Una GPU (ventana OpenGL/llvmpipe) o `--cheap-shadow` es la
  escalada que queda.
