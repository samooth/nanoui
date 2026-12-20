[English](../declarative-authoring.md)

# Experimento de autoría declarativa

Este experimento comparó el builder de Zig existente con una pequeña descripción
externa del mismo contador interactivo. La descripción se bajaba
directamente a `ui.column`, `ui.row`, `ui.textf`, `ui.key` y `ui.button`.
Métodos tipados sobre el estado Zig existente gestionaban todos los eventos. El convertidor
vivía fuera de la compilación del toolkit.

| | Builder de Zig | Descripción externa |
| --- | --- | --- |
| Definición de la vista | 8 sentencias en el cuerpo de la vista | 6 declaraciones más los métodos de evento en Zig |
| Identidad de los controles | Del call site del builder o de claves Zig explícitas | Claves explícitas copiadas a `ui.key` |
| Widget no soportado | Error de Zig en la llamada al builder | Error del convertidor en la declaración fuente |
| Método de evento ausente | Error de Zig en la llamada escrita | Error de Zig contra el código generado |

Las dos versiones produjeron snapshots offscreen idénticos byte a byte tras hacer clic en
**Increment**. Una declaración no soportada se reportó en
`authoring.prototype:3`. Un método de evento ausente seguía siendo rechazado por Zig,
pero el diagnóstico apuntaba a la llamada generada. El mismo pequeño programa
seguía necesitando métodos de evento y ajustes de estilo en Zig o en el convertidor.

El builder existente sigue siendo el punto de entrada. Un frontend externo
necesitaría diagnósticos de Zig con mapeo de origen y evidencia de una vista
más grande y repetida antes de poder evaluar su coste de tooling. El convertidor y el
contador desechables están disponibles en el [commit del prototipo](https://github.com/MarkusSagen/nanoui/commit/1f7716647d36faeffaadae776e3449f081ad1080).
