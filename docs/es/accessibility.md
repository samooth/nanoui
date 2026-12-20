[English](../accessibility.md)

# Semántica de accesibilidad

NanoUI dibuja vistas personalizadas directamente en cada plataforma y publica un
árbol de accesibilidad explícito (`src/ui/access.zig`) para lectores de pantalla y
clientes de automatización.

## Propiedad de documentos editables (`expose_controls`)

Cuando un editor de documentos personalizado dibuja controles inline (como checkboxes
de tareas, botones o listas anidadas) junto a texto editable:

- Describe la caja del editor con `.role = .text_field`, `.label`, `.value`
  y `.expose_controls = true`.
- El editor es dueño de su contenido de texto plano (`text` / `value` / `FocusedText`).
  Los nodos `.text` descendientes planos y no interactivos dentro de ese subárbol se
  omiten del árbol de accesibilidad para que las tecnologías de asistencia no
  anuncien el texto del cuerpo dos veces.
- Los descendientes inline descritos explícitamente o interactivos (como un
  `checkbox` de tarea, un `button` o un `listbox` anidado) permanecen en orden de lectura después
  del elemento del editor y conservan la semántica de activación/toggle única.
- Poner `.password = true` anula `.expose_controls`: todo el subárbol
  permanece sellado y el valor del campo y el text responder se redactan.

## Anuncios y semántica de selección del picker

El estado central del picker (`kit.picker`) se mantiene independiente de la plataforma. Los puentes de plataforma
observan los elementos `.listbox` y `.option` publicados a través de
`src/ui/access_selection.zig`:

- Las revisiones de filtrado que reconstruyen los IDs de `picker.rowKey` conservando la
  opción resaltada emiten cero anuncios duplicados.
- Mover la opción activa (Up/Down del teclado o el respaldo del filtrado sobre una
  fila superviviente distinta) produce un anuncio (`"<label>, <pos> of <n>"`
  más `", dimmed"` cuando está deshabilitada):
  - **macOS (`NSAccessibility`):** `AXList` expone `AXRows`,
    `AXSelectedRows`, `AXSelectedChildren`, `AXIndex` en cada `AXRow`,
    `AXLinkedUIElements` desde el campo de consulta, `AXSelectedRowsChanged` /
    `AXSelectedChildrenChanged` y un único anuncio de VoiceOver.
  - **iOS (`UIAccessibility`):** `UIAccessibilityContainerTypeList` contiene las
    opciones con rasgos de selección y publica una
    `UIAccessibilityAnnouncementNotification` por cada transición de selección.
  - **Android (`android.access`):** `Snapshot.announcement` y
    `Snapshot.selected_option` exponen un anuncio deduplicado por cada movimiento
    a los hosts de AccessibilityService personalizados.
  - **Windows (UI Automation):** `List` (`ISelectionProvider`) y `ListItem`
    (`ISelectionItemProvider`, `PositionInSet`, `SizeOfSet`) emiten
    `UIA_SelectionItem_ElementSelectedEventId` una vez por movimiento activo.
