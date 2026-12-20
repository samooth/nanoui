[English](../file-transfer.md)

# Selección y transferencia de archivos entre hosts

Elige el punto de entrada según dónde ocurra la interacción. Los widgets
nativos, las páginas embebidas y el host de navegador independiente tienen
acceso distinto al selector del sistema, al sistema de archivos y a la sesión
de arrastre.

| Capacidad | macOS | Windows | Linux | iOS | Android | Navegador independiente |
| --- | --- | --- | --- | --- | --- | --- |
| `dialog.open` nativo | Archivos y carpetas | Archivos y carpetas | Archivos y carpetas | Archivos copiados al sandbox, carpetas abiertas en su sitio | Un archivo copiado a la caché de la app con NanoUIActivity | Usa el selector del DOM |
| `dialog.save` | El panel del sistema devuelve una ruta | El panel del sistema devuelve una ruta | El selector de GTK devuelve una ruta | Destino local de la app | Destino local de la app | Usa una descarga gestionada por el navegador |
| `file_picker` con lectura acotada de un solo archivo | `open` | `open` | `open` | Pendiente | Pendiente | `bind` en un botón semántico |
| Soltar archivos entrantes sobre una vista nativa | `Context.acceptDrop` / `dropAt` | `Context.acceptDrop` / `dropAt` | Pendiente | Pendiente | Pendiente | Eventos DOM en la página anfitriona |
| Intercepción del host sobre una página embebida | WKWebView | WebView2 | WebKitGTK | Se necesita soporte del proveedor de UIKit | Sin backend de página embebida | Ver los eventos DOM de arriba |
| Arrastre de archivos preparados desde una página embebida | WKWebView, solo copia | Pendiente | Pendiente | Pendiente | Sin backend de página embebida | Descarga gestionada por el navegador |
| `PageOptions.download` | WKWebView | WebView2 | WebKitGTK | WKWebView | Sin backend de página embebida | Descarga gestionada por el navegador |

La tabla describe los puntos de entrada de NanoUI. La entrada de archivos y el
comportamiento de descarga que gestiona directamente un motor web son algo
aparte de la intercepción del host de NanoUI. Ver la
[guía de drop de páginas](../page-file-drop.md) y la
[guía del host de navegador](../../tools/web/README.md#app-integration).

## Cómo elegir una vía de transferencia

- Para importaciones pequeñas usa el selector acotado donde exista. Valida
  siempre el contenido tras la selección. En escritorio, una ruta nativa
  también permite a la app abrir un archivo mediante el lector en streaming
  de Zig. Copiar una ruta o una cadena de URL de archivo no amplía el permiso
  de acceso.
- En una integración JavaScript de navegador, [#307][browser-stream] añade un
  resultado `File` comprobado por tamaño para lecturas incrementales con
  `File.stream()`. Quien llama se encarga de cancelar el stream tras la
  selección.
- Haz streaming de documentos grandes de proveedores bajo una lectura con
  ámbito. Los selectores de archivos móviles actuales copian los archivos
  seleccionados. Tanto en iOS (`NSFileCoordinator` / URLs con ámbito de
  seguridad) como en Android (`NanoUIActivity` con descriptores de proveedor
  separados y cancelación basada en polling), `dialog.readDocumentForWindow`
  hace streaming por trozos bajo el permiso original sin hacer otra copia
  temporal completa, con limpieza de asignaciones de iOS en
  [#308][ios-cleanup] en el selector basado en rutas.
- Mantén disponible una acción de importar o Guardar accesible por teclado al
  añadir arrastrar y soltar. Una copia saliente correcta informa de la
  aceptación de la oferta. Mantén el archivo preparado disponible para un
  receptor que lo abra más tarde. [#275][prepared-drag] sigue este contrato y
  la aceptación de Finder.
- Usa `PageOptions.download` para las descargas interceptadas de WKWebView,
  WebKitGTK y WebView2. El motor escribe en un directorio de staging junto al
  destino elegido, y un archivo existente solo se reemplaza cuando la
  transferencia termina, de modo que sobrevive a fallos y cancelaciones
  ([#293][replacement]). Devolver `false` desde `should_download` cancela
  antes de elegir destino y no invoca `on_complete`. WKWebView y WebKitGTK
  conservan las descargas pendientes o activas a través de la navegación
  posterior de la página; WebView2 cancela las descargas pendientes y en curso
  al navegar. Las diferencias de WebKitGTK están en la
  [guía de páginas en Linux](linux-pages.md#descargas). El evento de descarga
  de WebView2 no identifica el frame que la inicia, así que su petición
  informa `is_main_frame = false` para todas las descargas. Si el runtime no
  puede registrar el hook de descarga para una página opt-in, la página
  informa de un error de carga.

## Trabajo de paridad

- **Lecturas de proveedores y entrada de archivos.** Demuestra que el
  selector existente puede entregar una selección grande bajo su permiso
  original. Prueba la cancelación, las lecturas acotadas y la liberación del
  permiso exactamente una vez. Comprueba por separado los descriptores de
  lectura de Android que son streams y el acceso coordinado de iOS. Mantén la
  API existente de ruta copiada para los consumidores que necesitan una ruta
  local.
- **Soltar archivos entrantes.** Verifica que un único soltado lo consume el
  host, se reenvía al motor o se rechaza. La intercepción del host de WebView2,
  la navegación y la cancelación al cerrar el propietario se cualifican con
  `NANOUI_TEST_WEBVIEW2_DROP=1`. Prueba el traspaso asíncrono de proveedores
  móviles contra el mismo contrato de propiedad.
- **Arrastres salientes.** Termina el fixture de Finder en [#304][finder]
  antes de extender el contrato de archivos preparados más allá de AppKit.
  Verifica que la aplicación receptora puede abrir los archivos tras la
  aceptación, y prueba Escape y el cierre.
- **Descargas y exportación.** Cualifica el reemplazo en WKWebView con
  [#303][download-fix]. WebKitGTK y WebView2 tienen adaptadores separados que
  comparten el mismo contrato de staging. La exportación de proveedores
  móviles y las descargas gestionadas por el navegador necesitan sus propios
  contratos de destino.

[scoped-reads]: https://github.com/justrach/nanoui/issues/278
[prepared-drag]: https://github.com/justrach/nanoui/issues/275
[replacement]: https://github.com/justrach/nanoui/issues/293
[finder]: https://github.com/justrach/nanoui/pull/304
[download-fix]: https://github.com/justrach/nanoui/pull/303

[browser-stream]: https://github.com/justrach/nanoui/pull/307
[ios-cleanup]: https://github.com/justrach/nanoui/pull/308
