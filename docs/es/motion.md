[English](../motion.md)

# ui.motion

Animación declarativa e interrumpible para la UI nativa de nanoui. En cada
fotograma dices dónde debería estar una caja (su objetivo) y cómo llegar hasta
ahí (un resorte o un tween). Motion recuerda dónde está. Un objetivo que cambia
a mitad de camino se toma desde ahí; un resorte conserva su velocidad.

El modelo sigue a [gpui-motion](https://github.com/1bye/gpui-motion) (MIT) y
[Motion](https://motion.dev) (solo ideas, sin código copiado): objetivos
dirigidos por estado, resortes en forma cerrada, layout FLIP, presencia,
arrastre, valores ligados al scroll y texto escalonado. El estado vive en el
`Context` por id de caja. No se asigna nada por fotograma en la ruta caliente
una vez que el almacén tiene sus ranuras, y solo se piden fotogramas mientras
algo se mueve.

## Reducir movimiento

`ui.motion.frame` se asienta de inmediato cuando `Context.reduced_motion` o
`Context.reduce_motion` están activos. Una transición de layout activa también
se asienta en su destino en el siguiente fotograma.

`Context.animate` es un interpolador escalar de bajo nivel. Sigue suavizando
sin tener en cuenta el ajuste del sistema, así que los llamadores eligen la
política. Para que la posición de un drawer respete Reduce Motion
automáticamente, anima su objetivo `x` con un fotograma declarativo:

```zig
const drawer = ui.motion.frame(c, .{
    .target = .{ .x = if (open) 0 else -240 },
    .transition = .{ .spring = ui.motion.Spring.snappy },
});
const panel = ui.div(c).motion(drawer);
defer panel.end();
```

Elige por separado si un cambio de opacidad se suaviza o surte efecto de
inmediato. Para una animación de opacidad propiedad del drawer, añade un
objetivo `opacity` al mismo fotograma y seguirá la misma política.

## Objetivos

`x`, `y`, `scale`, `opacity`, `width`, `height`, `radius`, `background`. Lo que
un objetivo deja en null se deja como está. `hover` y `press` se superponen al
objetivo mientras el puntero está encima o presionando la caja.

```zig
const f = ui.motion.frame(c, .{
    .target = .{ .width = if (open) 320 else 180, .background = if (open) th.accent else th.surface },
    .initial = .{ .y = 12, .opacity = 0 },
    .press = .{ .scale = 0.96 },
    .hover = .{ .y = -2 },
    .transition = .{ .spring = ui.motion.Spring.bouncy },
});
const card = ui.div(c).control().motion(f);
```

## Resortes y tweens

```zig
.{ .spring = .{ .stiffness = 240, .damping = 26, .mass = 1 } }
.{ .spring = ui.motion.Spring.snappy } // also .gentle, .bouncy
.{ .spring = ui.motion.Spring.visual(0.4, 0.15) } // 90% in 0.4s
.{ .tween = .{ .duration = 0.3, .ease = .ease_out } }
.instant
```

El resorte se resuelve exactamente (subamortiguado, críticamente amortiguado y
sobreamortiguado). El valor en cualquier instante es el mismo sin importar cómo
cayeron los fotogramas.

## Presencia

```zig
if (ui.motion.present(c, "toast", show, .{
    .initial = .{ .y = 24, .opacity = 0 },
    .exit = .{ .y = 24, .opacity = 0 },
})) |f| { ... }
```

La caja sigue dibujándose hasta que su salida se asienta, y entonces `present`
devuelve null.

## Layout y elementos compartidos

`.layout = true` desliza una caja cuando flexbox la mueve (una reordenación de
lista). `share(c, "chip", show, m)` hace lo mismo entre padres: una clave, un
lugar donde se dibujó por última vez, FLIP hasta donde está ahora.

## Arrastre y snap

```zig
const d = ui.motion.drag(c, .{
    .min = .{ 0, 0 },
    .max = .{ 280, 0 },
    .axis = .x,
    .snap = &.{ .{ 0, 0 }, .{ 140, 0 }, .{ 280, 0 } },
    .elasticity = 0.18,
    .momentum = true,
});
const knob = ui.div(c).control().motion(d.frame());
```

Mientras se presiona, la caja sigue al puntero (con efecto goma más allá de los
bordes). Al soltar, conserva su velocidad y salta con resorte al snap o a la
rejilla más cercana.

## Valores ligados al scroll

Cada caja con scroll registra `scroll_max` (no solo las de `follow_end`).

```zig
const p = ui.motion.scroll.of(c, scroller_id); // 0..1
const w = ui.motion.scroll.value(c, "bar", scroller_id, .{ 0, 200 }, .instant);
const y = ui.motion.scroll.remap(p, .{ 0, 1 }, .{ 0, 40 }, true);
```

`inView(viewport, item)` es la fracción del elemento que se solapa.

## Texto escalonado

```zig
ui.motion.letters(c, "nanoui in motion", .{ .size = 22 }, .{
    .unit = .letters, // or .words, .whole
    .enter = .{ .y = 12, .opacity = 0 },
    .stagger_each = 0.03,
});
```

## Números y keyframes

```zig
const n = ui.motion.number(c, "count", value, .{ .tween = .{ .duration = 0.8 } });
const pulse = ui.motion.keyframes(c, .{
    .values = &.{ .{ .scale = 1 }, .{ .scale = 1.6 }, .{ .scale = 1 } },
    .duration = 1.6,
    .repeat = null,
});
```

## Tick

`Context.animationFrame` solo está activo mientras un canal se mueve. Una app
inactiva no dibuja nada. El tick no espera a la lógica de la app: cada canal se
muestrea desde el reloj independientemente de la vista que declaró el objetivo.

## Extensión: clips vectoriales

La reproducción vectorial al estilo Lottie / Rive no está en esta capa. Los
keyframes cubren poses de cajas; un reproductor de clips posterior puede
manejar los mismos canales `Target` desde un archivo de animación parseado.

## Tinta electrónica

Dos flags deciden si el movimiento se ejecuta: `Context.reduced_motion`, lo que
dice el sistema (el ajuste de animaciones de Android, Reduce Motion de iOS), y
`Context.reduce_motion`, que pone la app. Cada helper de movimiento respeta uno
u otro. `ui.eink.quiet(c)` activa el de la app, para una pantalla cuyo refresco
es lento y cuyos píxeles desvanecidos quedan como fantasmas.

`ui.eink.theme(base)` es el resto del perfil: tinta sobre papel. Texto y bordes
negros sobre blanco, sin sombras, un acento que se lee como negro y texto
atenuado lo bastante oscuro para verse en una pantalla que no puede permitirse
grises.

## Demos

La página Motion de la gallery (`examples/gallery/motion.zig`) y
`src/ui/tests_motion.zig` / `tests_motion_more.zig`.
