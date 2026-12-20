[English](../haptics.md)

# Háptica

`nanoui.haptics` reproduce el clic físico que dan las apps nativas cuando algo
encaja: el borde de una ventana que se encuentra con una guía, un divisor que
llega a un tope, un slider que avanza un paso, un elemento arrastrado sobre un
objetivo de soltado. Una sola llamada en todas las plataformas:

```zig
nanoui.haptics.perform(.alignment, .{});           // snapped to a guide or a drop target
nanoui.haptics.perform(.level_change, .{});        // a discrete step
nanoui.haptics.perform(.generic, .{ .timing = .now });
```

| Plataforma | Qué lo reproduce |
| --- | --- |
| macOS | El `NSHapticFeedbackManager.defaultPerformer` de AppKit, `performFeedbackPattern:performanceTime:` con el patrón tal cual. El trackpad Force Touch hace clic; un ratón, o un trackpad sin Force Touch, no hace nada. |
| iOS | Los generadores de feedback de UIKit: `UIImpactFeedbackGenerator` (rigid) para `alignment`, `UISelectionFeedbackGenerator` para `level_change`, `UIImpactFeedbackGenerator` (light) para `generic`. |
| Android | El feedback de la vista de la ventana (`performHapticFeedback`): un clic para `alignment`, un tick para `level_change`. |
| Windows, Linux | Nada. Las llamadas compilan y retornan. |

Core Haptics (`CHHapticEngine`) no se usa: en el Mac reproduce mandos de juego,
no el trackpad, y los generadores de UIKit ya cubren los toques que nanoui pide
en iOS.

- **Momento** (`.default`, `.now`, `.draw_completed`) es el
  `NSHapticFeedbackPerformanceTime` de AppKit: por defecto el trackpad espera
  al siguiente ciclo de dibujo, así que el clic y el encaje en pantalla se
  sienten juntos. Otras plataformas lo reproducen de inmediato.
- **Hilos:** llama desde cualquier hilo; AppKit y UIKit se llaman en el
  principal. Una llamada nunca bloquea, y una clase o método que el SO no
  tenga se omite, no provoca un crash.
- **La configuración del usuario** manda: el «Force Click and haptic feedback»
  del Mac (Ajustes del Sistema › Trackpad), el System Haptics de iOS y el
  feedback táctil de Android silencian el hardware sin que la app haga nada.
- **La configuración de la app:** `nanoui.haptics.setEnabled(false)` silencia
  todas las llamadas (`perform`, `impact`, `selection`, `notify`), para una
  preferencia.
- **`prepare()`** al empezar un arrastre despierta el motor de UIKit, para que
  el primer toque no llegue tarde. En el resto no hace nada.

`impact`, `selection` y `notify` siguen siendo, por nombre, los tres
generadores de UIKit (iOS y Android; nada en escritorio).

## Una vez por encaje

Un háptico por frame es un zumbido. `Detents`, `Steps` y `Zones` dicen cuándo
un arrastre ha encajado, así que se reproduce una vez al encajar, no mientras
descansa ahí, y no otra vez hasta que el valor se ha alejado un margen (un
puntero que tiembla en un borde se queda callado). Un frame que no es un
arrastre (un muelle asentándose, una tecla, un valor que fijó la app) nunca
encaja, y el primer valor tras `reset` es donde empieza el arrastre.

```zig
const stops = [_]f32{ 1.0 / 3.0, 0.5, 2.0 / 3.0 };
// Pressed on the divider:
landing.reset();
nanoui.haptics.prepare();
// Each frame of the drag:
if (landing.update(fraction, &stops, .{ .radius = 0.03, .hysteresis = 0.01 }, .drag)) |_|
    nanoui.haptics.perform(.alignment, .{});
```

- `Detents.update(value, targets, .{ .radius, .hysteresis }, input)`: un valor
  a menos de `radius` de un objetivo está sobre él, y sigue sobre él hasta
  estar a `radius + hysteresis` o claramente más cerca de un vecino. Un tope
  final es un objetivo de radio 0 en el límite.
- `Steps.update(value, edges, hysteresis, input)`: las ranuras se dividen en
  `edges` ascendentes (una pestaña reordenada entre los puntos medios de sus
  vecinas). Muestra `at` como la ranura, para que la imagen y el clic cambien
  juntos.
- `Zones.update(point, rects, hysteresis, input)`: objetivos de soltado.

Cada uno devuelve el índice en el que se acaba de encajar, o null. Son valores
simples sin código de plataforma, probados en `src/basics/tests_detents.zig`.

La contención es parte del diseño: nada de háptico para un clic (el trackpad ya
hizo clic), un hover, el desplazamiento o un arrastre continuo sin nada sobre lo
que encajar. `examples/basics` tiene un slider cuyos topes hacen clic cuando el
mando encaja en ellos.
