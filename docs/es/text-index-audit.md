[English](../text-index-audit.md)

# Auditoría de índices de texto

## Unidades usadas hoy

| Área | Unidad | Origen |
| --- | --- | --- |
| Búfer de texto, cursor, selección y rangos marcados | Bytes UTF-8 | `src/ui/textfield.zig`, `src/ui/input.zig` |
| Izquierda/derecha ordinarios y borrado en campos editables | Grupos de grafemas extendidos para las flechas y Delete hacia delante. Backspace elimina una secuencia de emoji, bandera o keycap completa; si no, solo el último escalar, como hacen las plataformas de Apple, Android y Chromium. Los keymaps de Emacs y Vim siguen avanzando por escalar. El cursor sigue siendo un desplazamiento en bytes. | `src/ui/textfield.zig`, `src/ui/keymap_emacs.zig`, `src/ui/keymap_vim.zig` |
| Selección con puntero en texto estático seleccionable | Grupos de grafemas extendidos y clases de caracteres Unicode. Las pruebas existentes cubren vectores de corte de Unicode 17. | `src/ui/text_selection.zig`, `src/ui/tests_text_selection.zig` |
| Desplazamientos del IME nativo | AppKit, UIKit y Windows IMM usan unidades de código UTF-16 en la frontera. GTK convierte el cursor de preedición desde puntos de código. El EditText oculto de Android conserva el span de composición, y el widget recibe el texto confirmado como UTF-8. | `src/ui/textinput.zig`, `src/ios/textinput.zig`, `src/windows/ime.zig`, `src/linux/ime.zig`, `src/android/ime.zig` |
| Layout de texto | Las posiciones de los glifos se miden en puntos. Los índices de origen en la salida de shaping de nanoui son desplazamientos en bytes UTF-8. | `src/ui/text.zig`, `src/ui/text_tt.zig`, `src/ui/text_mac.zig` |
| Contador de notas de Gallery | Bytes UTF-8 y líneas delimitadas por saltos de línea | `examples/gallery/main.zig` |

Un desplazamiento dentro de un escalar UTF-8 válido ahora se redondea hacia
abajo al aplicarse al widget editable. Los desplazamientos fuera de rango se
recortan al final. Se preserva la dirección de la selección. Esto también se
aplica a la selección en cola y a los desplazamientos de preedición.
En texto inválido, un byte de continuación suelto conserva su propio
desplazamiento en lugar de mover el cursor a un escalar anterior.

## Brechas conocidas

- Los keymaps de Emacs y Vim siguen avanzando por escalar, no por grupo de
  grafemas extendido ([UAX #29](https://www.unicode.org/reports/tr29/)).
- Un paso hacia atrás dentro de una racha de indicadores regionales cuenta
  desde el inicio de la racha para emparejar banderas: unos 0,4 ms por paso en
  4.000 banderas consecutivas (ReleaseFast). En otros casos se detiene en la
  frontera más cercana que no depende del texto anterior: unos 26 ns en ASCII y
  menos de 150 ns en rachas Hangul o Devanagari de 8.000 caracteres sin espacios.
- Ninguna prueba cubre la geometría de glifos (hit testing, colocación del
  cursor) para ligaduras o fuentes de fallback CJK por separado de la edición.
- Ninguna prueba cubre la conversión de desplazamientos del host para escalares
  de planos suplementarios en medio de una composición.
