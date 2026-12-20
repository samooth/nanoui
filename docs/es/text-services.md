[English](../text-services.md)

# Servicios de texto nativos para vistas de texto personalizadas

Los editores de texto personalizados (búferes de terminal, documentos enriquecidos, vistas de código) que dibujan
su propio texto en lugar de usar `ui.textField` o `ui.textArea` pueden optar por
métodos de entrada nativos, corrección ortográfica, autocorrección, el menú contextual del sistema, Look Up,
AppKit Services y Writing Tools a través de `ui.FocusedText` y
`ui.text_services`.

## 1. El contrato por fotograma

En cada fotograma, mientras un editor personalizado tiene el foco de teclado (`it.focused`), publica una
instantánea en `c.focused_text`:

- `id`: id de la caja enfocable de `c.interact(..., .{ .focusable = true, .text = true })`.
- `text`: instantánea del fotograma en UTF-8 (`c.alloc().dupe(...)`).
- `anchor`, `caret`, `marked`: desplazamientos en bytes UTF-8 dentro de `text`.
- `caret_rect`: rectángulo del cursor en puntos de vista (`h > 0`).
- `services`: `ui.text_services.Callbacks`:
  - `rect_for_range`: asigna un `ByteRange` UTF-8 solicitado a un `RangeRect` en puntos de vista.
  - `index_for_point`: asigna una coordenada en puntos de vista a un desplazamiento en bytes UTF-8.
  - `revision`: se incrementa monótonamente en cada mutación del búfer para que las ediciones
    asíncronas tardías contra una instantánea antigua se rechacen limpiamente.
  - `capabilities`: `ui.text_services.Capabilities` (`editable`, `password`,
    `spelling`, `autocorrect`, `lookup`, `services`, `writing_tools`).

Consume `c.input.opsFor(id)` en cada fotograma, incluido `TextOp.replace_range`. Usa
`ui.text_services.applyToList` (o `validateReplacement`) para imponer la revisión,
la frontera de rango/UTF-8 y las comprobaciones de `expected_text`.

## 2. Rebanadas

1. **Ortografía, autocorrección y reemplazos por rango (`NSSpellChecker`, `TextOp.replace_range`)**:
   - `NSSpellChecker` identifica errores ortográficos y ofrece sugerencias en el menú
     contextual nativo (`applySpellingSuggestion:`).
   - Las sugerencias aceptadas llevan `.expected_revision` y `.expected_text` para que
     las acciones obsoletas no hagan nada.
2. **Menú contextual, Look Up y Services (`NSServicesMenuRequestor`)**:
   - `text_services.contextMenuSpec` resuelve las selecciones activas o la palabra
     clicada (mediante `wordAt`) con recorte de selecciones obsoletas.
   - macOS expone `"Look Up \"<word>\""` (`showDefinitionForAttributedString:atPoint:`)
     y `validRequestorForSendType:returnType:`, `writeSelectionToPasteboard:types:`
     y `readSelectionFromPasteboard:`.
3. **Writing Tools (`NSWritingToolsCoordinator`, macOS 15.2+)**:
   - Se adjunta dinámicamente mediante `objc.classOpt("NSWritingToolsCoordinator")` para que
     las versiones anteriores de macOS sigan funcionando sin cambios.
   - `text_services.WritingToolsSession` hace seguimiento de `context_id`, `scope_range`,
     `revision` y la identidad del foco, llamando automáticamente a `stopWritingTools`
     si el foco se va, el búfer cambia externamente o el foco pasa a
     un campo de contraseña.

## 3. Exclusiones para contraseñas y comportamiento multiplataforma

- Establecer `c.focused_password = true` o `capabilities.password = true` bloquea
  `attributedSubstringForProposedRange:`, `characterIndexForPoint:`, la corrección
  ortográfica, Look Up, Cut/Copy, `NSServicesMenuRequestor`, y establece
  `preferredBehavior = .none` (`-1`) en `NSWritingToolsCoordinator`.
- Todos los tipos del contrato, `Capabilities`, `ByteRange`, `validateReplacement`,
  `applyToList`, `contextMenuSpec` y `WritingToolsSession` viven en
  `src/ui/text_services.zig`, independiente de la plataforma, y se prueban en cada target.
- Consulta `examples/custom-editor/main.zig` (`zig build test-custom-editor`) para un
  fixture ejecutable de editor personalizado público.
