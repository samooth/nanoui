[English](../desktop-parity.md)

# Controles opcionales de renderizado de escritorio

Las aplicaciones que comparten un diseño con otro renderizador pueden elegir
convenciones explícitas de texto y de maquetación sin cambiar los valores por
defecto de nanoui.

```zig
c.pixel_snap = true;
c.pixel_snap_text = false;
c.keyboard_hides_hover = true;
c.text.wrap_rule = .glyph_positions;
c.text.glyph_snap = .half_toward_zero;
c.text.baseline_rule = .glyph_box;
```

- `pixel_snap` redondea los bordes absolutos de las cajas a la rejilla de
  píxeles del dispositivo antes de guardar los rectángulos de pintura y de
  hit testing. Los bordes compartidos siguen compartidos. Los empates a medio
  píxel se redondean hacia cero. `pixel_snap_text` controla por separado la
  medición del texto; desactivarlo conserva las alturas de línea fraccionarias
  pedidas explícitamente.
- `keyboard_hides_hover` suprime el hover del puntero tras operaciones de
  teclado o de texto hasta que se reanude la actividad del puntero. Conserva
  el comportamiento de hover de los ancestros y no mueve el foco de teclado.
- `wrap_rule = .glyph_positions` usa las posiciones de glifo del párrafo
  modelado para el ajuste de líneas de CoreText. El valor por defecto sigue
  siendo el divisor de líneas nativo de CoreText. El texto portable ya corta
  por posiciones de glifo. Siguen funcionando los párrafos vacíos, los límites
  UTF-8, los tramos con estilo y el tracking.
- `baseline_rule = .glyph_box` centra el ascenso y el descenso en la altura de
  línea pedida; `.font_line` conserva la convención normal del interlineado de
  la fuente.
- `glyph_snap = .half_toward_zero` selecciona la cuantización correspondiente
  de la línea base y de la fase de glifo en espacio de dispositivo. `.nearest`
  conserva la colocación normal de nanoui.

## Tema

Fija `c.theme_chosen` a `ui.Theme.light`, `ui.Theme.dark_theme` o `null` (el
sistema) en la vista; un cambio se resuelve en el mismo frame. La opción
`theme` de una ventana tiene precedencia. La barra de título sigue en macOS y
Windows; en Linux pertenece al tema de decoración del escritorio, que ninguna
app puede fijar por ventana.

## Estilos de texto

`TextStyle.system_font` evita la fuente proporcional del tema para una etiqueta
con estilo de sistema. El texto monoespaciado conserva la familia mono
configurada. Las cachés nativas y portables de fuente/maquetación distinguen
las dos peticiones.

`TextStyle.span_box` da a los tramos resaltados un fondo basado en la línea:

```zig
ui.richText(c, "Match", spans, .{
    .size = 13,
    .line_height = 20,
    .span_box = .{ .pad_x = 1, .inset_y = 1.5, .radius = 3 },
});
```

Sin `span_box`, los fondos conservan la forma existente ajustada a los glifos.

`TextFieldOptions.weight` y `TextFieldOptions.mono` seleccionan la fuente del
campo para el texto, el placeholder, la sugerencia, el ajuste, la selección y
la geometría del cursor. Los valores por defecto siguen siendo texto
proporcional regular.

## Maquetación y renderizado fuera de pantalla

Los campos multilínea dependen del ancho de la maquetación anterior. Piden un
frame de seguimiento cuando cambia su tamaño maquetado, de modo que el ajuste
y los controles anclados se asientan sin depender de una animación de foco
ajena. Los tamaños sin cambios no programan frames.

`Tester.render` limpia con el tema en vivo resuelto de la vista, incluidos los
fondos transparentes, en lugar de con sus opciones iniciales de test.

## Ayuda retardada

`Div.tooltip(text, options)` y `Div.tooltipWith(state, draw, options)` adjuntan
una ayuda contenida en la ventana a un control. Las opciones incluyen retardo,
padding, ancho, estilo de texto, fondo, borde y sombras. Un hijo decorativo
puede tener su propio hint sin quedarse con el objetivo de clic de su padre.
Pulsar descarta el hint; la modalidad de teclado puede ocultarlo hasta que el
puntero se reanude.

Los hints programan un frame para el retardo restante en lugar de hacer
polling. El contenido personalizado se maqueta fuera del flujo normal de su
propietario. `Tester.hoverText`, `tooltipText` y `tooltipRect` permiten
comprobaciones de interacción fuera de pantalla.

## Atajos globales

En macOS (Carbon `RegisterEventHotKey`) y Windows (`RegisterHotKey`), llama a
`app.registerGlobalShortcut` en el hilo de la app/principal con un
`ui.Shortcut` cualificado y un callback. Usa Command (macOS), Control, Alt o
Shift para cualificar la tecla. El callback se ejecuta en el hilo de la
app/principal incluso cuando las ventanas de la aplicación no tienen el foco.
Las apps en modo oculto (`--nanoui-hidden`) rechazan el registro con
`error.GlobalShortcutsUnavailable`; los acordes duplicados o reservados por el
sistema devuelven `error.ShortcutUnavailable`.

Mantén vivo el contexto del callback hasta `app.unregisterGlobalShortcut` o
hasta que la app se destruya (lo que desregistra automáticamente los acordes
restantes), y conserva una ruta dentro de la ventana a la misma acción.

Linux (GTK / portales de Wayland), iOS y Android no exponen una API uniforme de
teclas de acceso rápido globales independiente de la ventana y devuelven
`error.GlobalShortcutsUnsupported`.

## Automatización de UI de Windows

Las ventanas nativas de NanoUI exponen sus controles accesibles a Windows UI
Automation en el hilo de UI de la ventana (`UseComThreading | ServerSideProvider`):

- **Controles y jerarquía:** botones y botones de menú (`Invoke`), campos y
  áreas de texto (`Value`, `Text` y `TextRange` con rangos UTF-16, rectángulos
  de cursor/selección y redacción de valor/texto con `IsPassword`),
  checkboxes y switches (`Toggle`), sliders (`RangeValue`), indicadores de
  progreso (`Value` y `RangeValue` determinado), enlaces
  (`Hyperlink`/`Invoke`), texto estático (`Text`) y listboxes/opciones
  (`List` / `ListItem` con navegación padre-hijo y `Selection`,
  `SelectionItem`, `PositionInSet` y `SizeOfSet`).
- **Eventos de foco y selección:** el proveedor lanza
  `UIA_AutomationFocusChangedEventId` en las transiciones de foco y
  `UIA_SelectionItem_ElementSelectedEventId` cuando cambia una opción de un
  selector.
- **Ciclo de vida:** las acciones encoladas Invoke, Toggle, Select, SetValue,
  SetSelection y Range step se comprueban contra el árbol más reciente y se
  rechazan con estados de deshabilitado o de elemento no disponible si el
  elemento está deshabilitado, se ha eliminado o su ventana se ha cerrado.
