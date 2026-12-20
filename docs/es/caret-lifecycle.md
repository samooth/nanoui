[English](../caret-lifecycle.md)

# Ciclo de vida del caret

Un campo de texto guarda su fase de parpadeo en su estado de edición. La entrada inicia una fase
visible completa de 500 ms; el siguiente borde de medio segundo es el único frame que
el caret solicita. Mover un campo conserva su estado de edición y su fase.

Un campo sin foco, una ventana host inactiva o una selección no vacía no tienen
caret visible y no programan ningún frame de caret. La reactivación inicia una nueva fase
visible completa. La composición de IME y el caret de bloque de Vim permanecen sólidos sin
redibujados periódicos; terminar la composición reinicia el parpadeo.

`Input.window_active` es estado persistente del host, no un borde de evento.
`clearEdges` no debe reiniciarlo. Los hosts de macOS, Windows y GTK lo actualizan a partir de
la activación de ventana y cancelan o reemplazan los temporizadores de frame reemplazados. El
flag existente `Context.window_focused` se sigue respetando.

Los campos sin decoración no animan un borde de foco invisible. Un campo multilínea
usa el mismo ciclo de vida que un campo de una línea, apoyándose en el arreglo existente
de recorte y parpadeo del caret sin decoración en lugar de implementarlo dos veces.

`tests_caret_activity.zig` ejercita campos offscreen sintéticos, incluidos
reactivación, selección, composición y bloques de Vim. Sus guards permiten que los
mismos tests se ejecuten contra la API anterior. `caret.zig` prueba el reloj puro
por separado; ninguno de estos tests lee datos de la aplicación ni maneja una
ventana real.
