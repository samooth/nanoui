[English](../wrapping-rows.md)

# Filas con ajuste

Añade `.wrapRows(row_gap)` a una fila de NanoUI para ajustar sus hijos al
ancho disponible. El `.gap()` existente controla el espacio entre elementos
de la misma línea.

```zig
const actions = ui.div(c).row().wFull().gap(8).wrapRows(6);
defer actions.end();
_ = ui.button(c, "Copy", .{ .focusable = true });
_ = ui.button(c, "Export", .{ .focusable = true });
_ = ui.button(c, "Share", .{ .focusable = true });
```

Los elementos conservan el orden de origen y el orden de tabulación. La
justificación, la alineación en el eje transversal y el crecimiento se
aplican por línea. Un hijo de ancho de relleno ocupa su propia línea. Un
hijo de ancho fijo más ancho que la fila conserva su anchura en su propia
línea. Usa recorte o una restricción de ancho si el hijo necesita quedarse
dentro de la fila. El desplazamiento horizontal usa el layout ordinario de
una sola línea.
