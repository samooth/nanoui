[English](../native-overlays.md)

# Foco y accesibilidad en overlays nativos

Para un overlay modal dibujado dentro de una vista, mantén la capa activa y el
foco anterior en el estado de la vista. Guarda el ID estable del control que
abre antes de cambiar de capa. Usa `Context.focusNext(false)` justo antes de
construir el primer control enfocable de la nueva capa. Si una pulsación en el
fondo borra el foco, usa la misma llamada para devolver el foco de teclado al
primer control de la capa activa.

Hay tres partes independientes para dejar el fondo inactivo:

- Construye el fondo visualmente pero omite `Context.interact` para los
  controles inactivos. Una interacción que solo pone `.focusable = false` aún
  puede manejar clics del puntero y borrar el foco de teclado de la capa activa.
- Protege los manejadores de acciones y atajos del fondo, incluidas las
  acciones de accesibilidad. Un scrim también puede consumir la entrada del
  puntero por encima del fondo.
- Oculta las ramas de fondo del árbol semántico con `ui.access.hide(c, index)`.
  Ocultarlas no suprime la entrada.

Consume Escape en la capa activa antes de construir sus controles. Restaura
`Context.focus` al ID guardado y activa `Context.changed` al cerrar. Usa claves
estables entre fotogramas. Cuando los overlays se anidan, guarda un ID de foco
por capa y descarta solo la capa superior. La capa subyacente vuelve a ser
interactiva y accesible cuando se cierra la superior.

El test de overlay offscreen comprueba clics en el fondo, contención del Tab,
visibilidad semántica y restauración del foco para dos capas. El selector de
colección muestra una consulta enfocada y un atajo de teclado para cerrar. Usa
el test de overlay para aislar la interacción con el fondo.
