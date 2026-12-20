[English](../kit-timeline.md)

# Filas de timeline

`nanoui.kit.timelineItem(c, opts) ui.Div` abre una fila horizontal a todo el
ancho con un raíl conector decorativo y un punto. Dibuja después contenido
nativo normal y llama a `end()`. El componente no selecciona elementos, no
recorta contenido, no gestiona la entrada ni pide frames de animación.

```zig
const kit = nanoui.kit;
const ui = nanoui.ui;

const list = ui.div(c).column().wFull(); // No gap: the rails join.
defer list.end();
for (events, 0..) |event, i| {
    ui.key(c, event.id);
    const item = kit.timelineItem(c, .{
        .first = i == 0,
        .last = i + 1 == events.len,
        .selected = selected == i,
    });
    defer item.end();
    const body = ui.div(c).column().grow().gap(4);
    defer body.end();
    ui.text(c, event.title, .{});
    ui.text(c, event.detail, .{ .size = 12, .color = c.theme.muted });
}
```

`kit.TimelineItemOptions`:

| Campo | Por defecto | Significado |
| --- | --- | --- |
| `height: f32` | `56` | Altura fija de la fila en puntos, limitada a un mínimo de 8. |
| `first: bool` | `false` | Omite el conector por encima del punto. |
| `last: bool` | `false` | Omite el conector por debajo del punto. |
| `color: ?ui.Color` | `null` | Color del punto, por defecto el primario del tema. Los conectores usan el 35% de su opacidad. |
| `selected: bool` | `false` | Tinte de fondo estático al 8% de la opacidad del punto; sin comportamiento de selección. |

El raíl mide 24 puntos de ancho, seguidos de un hueco de 8 puntos. Su punto
circular de 8 puntos se centra verticalmente en la altura configurada. Fija
`first` y `last` a la vez para un único elemento aislado. Para una lista
parcial o virtualizada, marca solo los extremos reales, no los límites de la
página visible o cargada. Usa `ui.key`s estables para las filas repetidas.

El contenido es dueño de su maquetación e interacción. Una columna que crece
usa el ancho restante; usa ajuste o truncado según haga falta, y elige una
altura que le vaya bien. Coloca los controles en el contenido, o adopta tú
mismo los métodos de interacción `Div` normales de la fila devuelta. Mantén la
altura configurada al estilizar la fila devuelta para que la geometría de sus
conectores siga alineada.

Los fixtures sintéticos fuera de pantalla de `src/kit/tests_timeline.zig`
cubren apariencia clara y oscura, conectores de extremos, alturas y colores
personalizados, tinte de selección, desbordamiento, paso del puntero,
controles nativos y quietud en reposo. Guardan
`nanoui-kit-timeline-{light,dark}.png` en `.zig-cache/tmp`, usando `ui.Tester`
sin mostrar ventanas.
