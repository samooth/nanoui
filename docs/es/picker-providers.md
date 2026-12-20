[English](../picker-providers.md)

# Usar un provider con kit.picker

Usa [Collection Picker](../examples/collection-picker/main.zig) para el campo
de consulta, el retorno del foco y los roles de resultado, y
[Async Picker](../examples/picker-async/main.zig)
(`zig build run-picker-async`, `zig build test-picker-async`) para un ejemplo
ejecutable con carga, vacío, error/reintento, filas deshabilitadas, rechazo de
revisión obsoleta y guardas de composición IME. El
[fixture de provider en memoria](../src/kit/picker_tests.zig) entrega
respuestas independientes en el orden que elige el test. Ejercita consultas en
carga, vacías y fallidas, Retry, filas deshabilitadas y entrada IME.

## Sé dueño de la consulta y sus respuestas

Cuando una consulta confirmada cambia, dale a la petición una nueva revisión y
copia la consulta a almacenamiento que el provider posea. Muestra Loading
mientras está pendiente. Un callback entrega su revisión y sus resultados al
dueño de la vista en el hilo de UI. Acepta la respuesta solo si el picker sigue
abierto y la revisión coincide con la petición actual. Al aceptarla, toma
posesión de sus filas o copia las filas que la UI vaya a conservar. Libera la
lista anterior al reemplazarla y libera de inmediato una respuesta obsoleta.
Nunca retengas un slice después de devolver su almacenamiento al provider. Tras
aplicar una respuesta aceptada, pide un fotograma con `redraw()` de la ventana
anfitriona para que una vista inactiva muestre el nuevo resultado.

Una respuesta correcta puede mostrar coincidencias o No results. Una respuesta
fallida puede mostrar un error y ofrecer Retry, que inicia una nueva revisión.
Cerrar el picker invalida su revisión pendiente y devuelve el foco al
disparador. Mantén la vida útil de la petición y la cancelación en el provider o
el controlador en lugar de guardar estado de callback en el arena del fotograma.

## Dibujar y activar resultados

- Da a las filas IDs estables. Usa `reconcile` para mantener la fila resaltada
  cuando se reordenan los resultados, y `rowKey` para poner clave a una fila con
  su ID y una revisión estable de la lista para ese conjunto de resultados.
- Describe la lista de resultados como un listbox y cada fila como una opción.
  Ajusta los estados seleccionado y habilitado desde el resultado actual. La
  activación requiere una respuesta actual y una fila habilitada.
- Usa `Composition.begin` antes de dibujar la consulta y `Composition.end`
  después. Mientras la entrada pertenezca al campo de texto, deja las teclas de
  composición y edición en el campo. Enter no debe activar una fila obsoleta en
  el mismo fotograma que cambia la consulta.
- Los anuncios de selección de accesibilidad de la plataforma
  (`AXSelectedRowsChanged`, anuncios de iOS/Android, eventos de selección UIA)
  se deduplican automáticamente en
  [accessibility.md](accessibility.md#picker-selection-announcements-and-semantics).
