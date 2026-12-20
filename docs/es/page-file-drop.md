[English](../page-file-drop.md)

# Caída de archivos en la webview (`PageOptions.file_drop`)

`PageOptions.file_drop` permite a un host Zig interceptar las caídas de
archivos del SO dirigidas a una página webview de `nanoui` (tanto ventanas
`.page` de ventana completa como vistas `Window.dockPage` acopladas en macOS y
Windows) sin depender de nombres de clase internos de Objective-C ni de parches
privados de WebView.

Para otras formas de seleccionar, leer y exportar archivos, consulta la
[matriz de compatibilidad de transferencia de archivos](file-transfer.md).

## Semántica de enrutado y opt-in

- **Por defecto (`file_drop == null`):** El comportamiento existente de
  arrastrar/soltar de la webview se conserva tal cual (eventos HTML
  `dragover`/`drop`, `DataTransfer.files`, inputs de archivo y navegación por
  defecto).
- **Opt-in (`file_drop != null`):** Al entrar o actualizarse el arrastre,
  `on_offer` devuelve un `PageDropDecision`:
  - `.host`: nanoui acepta el arrastre para el host y llama a `on_drop` una vez
    al soltar, suprimiendo el manejo por defecto de navegación/subida de la
    webview para esa caída.
  - `.webview`: nanoui reenvía el arrastre/soltado directamente a la webview
    subyacente.
  - `.reject`: nanoui rechaza el arrastre y no lo entrega a la webview ni a
    `on_drop`.
- Si `on_offer == null`, nanoui usa `.host` por defecto cuando hay al menos una
  URL `file://` y `.webview` en caso contrario.
- Cuando `on_offer` devuelve `.host` (o `.reject`), esa elección de enrutado se
  aplica de inmediato en el momento de la caída para los pasteboards síncronos
  de escritorio.

## Coordenadas, datos y propiedad

- **Coordenadas (`x`, `y`):** Puntos lógicos locales a la vista de la página,
  con origen arriba a la izquierda, independientes de la escala DPI de backing.
  Las páginas acopladas reciben coordenadas relativas a la vista de la página
  acoplada, no a la ventana nativa exterior. Ten en cuenta que el zoom de la
  página del navegador, las transformaciones CSS, los desplazamientos de scroll
  o los iframes anidados dentro del documento web no se reflejan en los puntos
  lógicos locales a la vista.
- **Datos (`urls`):** Slice prestado de cadenas de URL `file://` normalizadas
  (UTF-8 / codificadas en porcentaje; NO rutas de sistema de archivos
  decodificadas). Varios archivos y directorios se incluyen como varias
  entradas. Las caídas que no son de archivos producen un slice vacío
  (`urls.len == 0`) o se ignoran al filtrar `text/uri-list`.
- **Propiedad:** `urls` y cada cadena de URL son válidas **solo hasta que el
  callback retorna**. Las aplicaciones deben duplicar cualquier cadena que
  conserven más allá del retorno del callback y ejecutar la importación pesada
  de archivos fuera del hilo de UI. Copiar una URL no prolonga la vida del
  acceso temporal del sandbox o con ámbito de seguridad.

## Ciclo de vida y límite de seguridad del host

- **Ejecución en el hilo de UI:** Todos los callbacks `on_offer`, `on_drop` y
  `on_cancel` se ejecutan en el hilo de UI de nanoui.
- **Cancelación y navegación:** La salida del arrastre (`draggingExited` /
  `drag-leave`), el cierre de la página o la navegación de la página cancela
  cualquier oferta activa (`on_cancel`) e incrementa la época interna de
  arrastre para que las caídas obsoletas o las finalizaciones asíncronas
  retardadas de la carga útil nunca se entreguen a un documento distinto.
  `window.close()` reentrante dentro de cualquier callback de caída es seguro.
- **Límite de seguridad del host:** Las caídas consumidas por el host se
  entregan únicamente a Zig (`on_drop`). nanoui nunca inyecta rutas soltadas en
  el JavaScript de la página; las aplicaciones deciden qué metadatos saneados
  (por ejemplo nombres de archivo, recuentos o IDs de workspace) exponer por
  IPC tipado.

## Matriz de compatibilidad por plataforma

| Plataforma | `.page` de ventana completa | Página acoplada (`dockPage`) | Notas |
|---|---|---|---|
| **macOS** (`WKWebView`) | Compatible (`NSDraggingDestination`) | Compatible | Usa `NSPasteboardURLReadingFileURLsOnlyKey` (URLs `file://`). |
| **Linux** (`WebKitGTK`, GTK 3 y GTK 4) | Compatible (`GtkDropTarget` / `drag-motion`+`drag-data-received`) | — (el acoplamiento de superficie nativa aún no existe en Linux) | Normaliza `GdkFileList` (GTK 4) y `text/uri-list` (GTK 3). |
| **Windows** (`WebView2`) | Compatible (`ICoreWebView2CompositionController3` + OLE `IDropTarget`) | Compatible | Usa un HWND hijo de DirectComposition como host para el enrutado `.host` / `.webview` / `.reject` (`CF_HDROP` -> URLs `file://`). |
| **iOS** (`WKWebView` / UIKit) | Pendiente | Pendiente | UIKit usa `UIDropInteraction` / `NSItemProvider` asíncronos con promesas de archivo y ámbitos de acceso. |
| **Android** | No compatible (`.PagesUnsupported`) | No compatible | Android aún no tiene backend de página webview. |

## Archivos preparados de salida en macOS

Activa `PageOptions.file_drag = true`. En el manejador de la app de confianza
para una pulsación, captura `Window.pageFileDragGesture()` antes de diferir
cualquier trabajo. Pasa ese gesto a `Window.startPageFileDrag(offer)` en el hilo
principal mientras la pulsación sigue viva. Captura el gesto también en el hilo
principal. Las páginas acopladas usan `Page.fileDragGesture` y
`Page.startFileDrag`. La oferta incluye un token del llamador, de 1 a 64 rutas
absolutas a archivos regulares preparados y un callback terminal. El array
puede liberarse cuando la llamada retorna. Mantén el contenido de los archivos
en almacenamiento de la aplicación para que un receptor pueda leerlos tras
aceptar, tras el callback o tras salir la app.

La llamada devuelve un error si el gesto ha terminado o cambiado, si la oferta
no es válida o si no se puede iniciar una sesión. Una página viva recibe un
único resultado terminal por un arrastre iniciado. Cerrar la página desacopla el
callback mientras AppKit puede continuar su sesión nativa. Un resultado de copia
significa que el receptor aceptó la oferta. Mantén una acción Guardar accesible
por teclado para los mismos archivos preparados.

### Aceptación de Finder en macOS

En una sesión de escritorio desechable, compila la fuente de prueba y dale dos
archivos fuera de la carpeta receptora. La fuente deja ambos archivos en su
sitio tras salir.

```sh
zig build page-drag
fixture=$(mktemp -d)
mkdir "$fixture/received"
printf 'first export\n' > "$fixture/first export.txt"
printf 'second export\n' > "$fixture/第二 export.txt"
open "$fixture/received"
zig-out/bin/page-drag "$fixture/first export.txt" "$fixture/第二 export.txt" 2>&1 | tee "$fixture/session.log"
```

1. Arrastra **Drag both files to Finder** a la carpeta receptora. Espera un
   resultado `copied`. Compara ambos archivos recibidos con los originales
   usando `cmp`. Confirma que los originales siguen legibles después de que la
   fuente salga en el paso 4. Para demostrar que un receptor difiere su primera
   lectura hasta la salida de la fuente, usa un receptor que espere
   explícitamente esa salida.
2. Elimina las dos copias de la carpeta receptora. Repite el arrastre y pulsa
   Escape antes de soltar. Espera un resultado `cancelled`, una carpeta
   receptora vacía y ambos originales intactos.
3. Usa **Test released gesture**. Inicia el arrastre y suelta el ratón enseguida,
   antes del traspaso retardado. Espera `NoFileDragGesture`, sin línea `started`
   ni `ended` para ese intento. Un arrastre nuevo posterior debería funcionar.
4. Cierra la fuente y verifica que ambos originales siguen legibles. Relanza
   con `--keep-alive` después de las dos rutas de archivo y escribe esta
   ejecución en un log aparte. Usa **Drag and close source**. Espera que la
   ventana se cierre tras el inicio de la sesión, sin callback terminal a la
   página cerrada. Completa o cancela el arrastre nativo, detén el fixture desde
   su terminal con Ctrl+C y comprueba de nuevo ambos originales.

## Aceptación entrante de WebView2

Ejecuta `zig build run-page-drop` en una sesión de escritorio de Windows con el
runtime de WebView2. Usa un archivo desechable y realiza el mismo arrastre para
cada ruta. El fixture muestra contadores separados de host y navegador. Usa
**Refresh host counts** tras un arrastre que acabe fuera de la página.

| Prueba | Esperado con interceptación del host |
| --- | --- |
| Ruta host, soltar sobre la página | El host ofrece y exactamente una caída host. Ninguna caída del navegador. |
| Ruta navegador, soltar sobre la página | Exactamente una caída del navegador. Ninguna caída host. |
| Ruta reject, soltar sobre la página | Ningún contador de caídas cambia. |
| Ruta host, arrastrar fuera o cancelar | Una cancelación host. Ninguna caída. |
| Ruta host, navegar o cerrar mientras se pasa por encima | La oferta antigua termina. Una suelta nunca debe llegar al documento antiguo. |

Cuando `PageOptions.file_drop != null` en Windows, NanoUI aloja la página
mediante `ICoreWebView2Environment3::CreateCoreWebView2CompositionController`
sobre un HWND hijo de DirectComposition registrado con `RegisterDragDrop`,
interceptando ofertas OLE `IDropTarget` para el enrutado `.host` / `.webview` /
`.reject` y reenviando los arrastres `.webview` vía
`ICoreWebView2CompositionController3`. Las páginas con `file_drop == null`
conservan el controlador con ventana estándar. La cualificación automatizada de
Evergreen se ejecuta bajo `NANOUI_TEST_WEBVIEW2_DROP=1`
(`src/windows/tests_webview2_drop.zig`).
