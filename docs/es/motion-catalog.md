[English](../motion-catalog.md)

# Presets de Motion y efectos reutilizables

`ui.motion.catalog` añade presets con nombre de duración/curva sobre los canales
de animación interrumpibles que nanoui ya tiene. Nada cambia hasta que una
aplicación se adhiere. Los presets provienen de la UI de escritorio de Harness;
se pueden usar sin Harness, sin su motor y sin un reloj global de proceso.

```zig
const ui = @import("nanoui").ui;

fn view(_: *State, c: *ui.Context) void {
    const entry = ui.motion.menuIn(c);
    const menu = ui.div(c).column().motion(entry);
    defer menu.end();
    ui.text(c, "Choose a folder", .{});
}
```

Da a los elementos repetidos identidades estables de `ui.key` antes de pedir su
movimiento. `fadeIn`, `settleDown`, `fadeQuick`, `menuIn`, `dialogIn` y
`splashOut` producen fotogramas de la capa de pintado; no crean un segundo motor
de animación. `menuOut` acepta un progreso de cierre normalizado propiedad del
llamador para que un remontaje no pueda reiniciar la línea temporal de salida.

## Presets

Un `MotionSpec` contiene `duration_ms`, `delay_ms` y `curve`. `transition()`
devuelve una transición normal de nanoui; `animate(initial, target)` incluye el
retardo. `total()` informa de los segundos incluido el retardo, y `progress()`
mapea el progreso normalizado de toda la línea temporal a través del retardo y
la curva de easing. `scaled(factor)` es una ayuda de medición explícita, no una
anulación por variable de entorno.

Los presets incluyen fundidos, menús, diálogos, redimensionado, movimiento de
pestañas, colapso, chevrones, deslizamientos de scroll, fundidos de hover y
fases repetidas de loader.

## Hover y loaders

`hoverT` se invierte desde el valor actual y se reinicia tras el desmontaje.
`revealT` conserva su progreso entre pintados omitidos; llama a `resetReveal`
al limpiar ese estado retenido. `hoverBlend` interpola colores con alfa
premultiplicado.

`pulseLease` programa el siguiente fotograma solo mientras la llama un loader
montado. Sus opciones `active` y `slow` reducen la frecuencia de actualización
cosmética; no queda ningún hilo de polling tras el desmontaje. `pulseDelta` usa
el reloj del Context, mientras que `phaseAt` acepta un reloj transcurrido
compartido para sincronizar entre ventanas.

`ui.motion.effects` también expone cálculos puros de pulso, escalonado, onda de
matriz, rebote del borde al redimensionar, interpolación de color y preferencia
de movimiento reducido. Estas funciones no leen el estado de la aplicación ni
programan fotogramas.

## Movimiento reducido

Tanto `Context.reduced_motion` como el flag heredado `reduce_motion` asientan
las entradas inmediatamente, incluido su retardo inicial. Cambiar un canal ya
en movimiento a `.instant` también lo asienta cuando el objetivo no cambia. Los
helpers de loader no programan fotogramas cosméticos mientras el movimiento
está reducido.

Las regresiones de estos comportamientos viven en
`src/ui/motion/tests_reduced_motion.zig`; el catálogo y los efectos puros se
ejercitan en `tests_catalog.zig` y `effects_test.zig`. Ejecútalos con el resto
del toolkit:

```sh
zig build test --release=safe -j1
zig build test --release=safe -j1 -Dportable=true
```
