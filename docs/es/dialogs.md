[English](../dialogs.md)

# Tiempos de vida de diálogos, filtros y prompts seguros

nanoui ofrece diálogos modales síncronos del sistema (`nanoui.dialog.open`, `save`, `message`, `prompt`), estado de sesión compartido propiedad de la ventana (`nanoui.dialog_session.Session`) y sheets asíncronos de macOS propiedad de la ventana (`openSheet`, `saveSheet`, `promptSheet`, `cancelForWindow`).

## Tiempos de vida: modal frente a asíncrono propiedad de la ventana

- **Llama fuera de la construcción de la vista:** Nunca bloquees un callback de frame en un bucle de eventos modal. Dispara los diálogos desde un handler de botón/menú o prográmalos con `App.soon` (obligatorio en macOS/iOS cuando se invoca desde una acción de vista).
- **Diálogos modales:** `dialog.open`, `dialog.save` y `dialog.message` ejecutan un bucle modal en el hilo principal y regresan directamente. En Linux, `openForWindow` y `saveForWindow` atan un diálogo modal `GtkFileChooserNative` (`ChooserWait`) a una `Window` viva para que cerrar la ventana envíe `GTK_RESPONSE_CANCEL`; los choosers de GTK 4 difieren `gtk_native_dialog_destroy` durante `chooser_release_ms` (`2000ms`) para evitar carreras de liberación en la path-bar de GTK.
- **Ciclo de vida asíncrono propiedad de la ventana (`dialog_session.Session`):**
  - **Single-flight por owner:** Iniciar un segundo diálogo mientras uno está activo devuelve `error.DialogBusy`. Iniciar uno tras `ownerClosed()` devuelve `error.OwnerClosed`.
  - **Tokens monótonos:** Cada `begin*` incrementa un token de generación `u64`. Los bloques de finalización del SO o los handlers asíncronos con tokens obsoletos se ignoran.
  - **Cancelación exactamente una vez:** `Session.cancel` y `Session.ownerClosed` pasan `active = .none` *antes* de invocar el callback, así que Escape, Cancel, el descarte del sheet o el cierre de la ventana propietaria entregan `.cancelled` como mucho una vez.
- **Sheets de macOS (`dialog_sheet.zig`):** `openSheet`, `saveSheet` y `promptSheet` adjuntan un sheet de AppKit a `Window.nswindow`, duplican los grupos `Filter` en una arena propiedad de la petición durante la vida del sheet y enganchan `Window.teardown()` vía `ownerClosed(win)` para que cerrar la ventana descarte el sheet y desacople los callbacks tardíos del SO de forma segura.

## Coincidencia de filtros con extensiones compuestas

Las APIs del SO de extensión única, como `allowedContentTypes` de `NSOpenPanel` (`UTType` a partir de `pathExtension`), solo inspeccionan el último segmento tras el punto (`gz` en lugar de `tsv.gz`). nanoui normaliza la coincidencia compuesta entre backends:

- **Helper compartido (`dialog_types.matchesExtension` / `matchesFilter`):** Coincide con sufijos completos sin distinguir mayúsculas tras `.` (`"sample.tsv.gz"` y `"DATA.TSV.GZ"` coinciden con `"tsv.gz"`; `"notes.txt.gz"`, `"sample-tsv.gz"` y `"sample.tsv.gz.txt"` no). Las listas de extensiones vacías coinciden con todos los archivos.
- **macOS (`dialog_filters.zig`):** Cuando algún grupo incluye un sufijo compuesto (`std.mem.indexOfScalar(u8, ext, '.') != null`), el accesorio del panel instala un `NSOpenSavePanelDelegate` (`panel:shouldEnableURL:`) que mantiene los directorios navegables y valida los sufijos compuestos contra `lastPathComponent` mientras sigue comprobando la conformidad de `UTType` para extensiones únicas.
- **Linux GTK (`linux/dialog.zig`):** Construye entradas `GtkFileFilter` a partir de `dialog_types.groups` usando `dialog_types.gtkCaseInsensitivePattern` (p. ej., `*.[tT][sS][vV].[gG][zZ]` y `"*"` para grupos catch-all).
- **Windows (`windows/dialog.zig`):** Formatea patrones delimitados por punto y coma (`*.tsv.gz;*.tar.gz`) mediante `dialog_types.windowsFilter` para `IFileOpenDialog` y `OPENFILENAMEW`.

## Prompts de entrada seguros

`PromptOptions.secure = true` aplica defensa en profundidad para secretos tanto en sheets/modales de AppKit como en diálogos de UI nativa de nanoui (`examples/gallery/dialogs.zig`):

1. **Renderizado enmascarado y redacción de accesibilidad:** macOS usa `NSSecureTextField` (y la UI nativa usa `ui.textField` con `.password = true`), que dibuja viñetas, ignora el texto `initial` precargado y excluye el secreto en claro de los valores de accesibilidad (`accessibilityValue` / `ui.access.Element.value`).
2. **Sin registro ni eco de secretos:** Las lecturas de estado registran solo resúmenes redactados (p. ej., longitud en bytes) y nunca imprimen ni retienen secretos en claro.
3. **Puesta a cero explícita:** `dialog_session.wipe` (`std.crypto.secureZero`), `FinishPrompt`/`FinishPromptWiped`, `wipeField` en macOS y `dialogs.State.wipePrompt` ponen a cero los búferes temporales y de edición inmediatamente después de la entrega o la cancelación.

## Recetas de la Gallery

Abre la página **Dialog** en `examples/gallery` (`examples/gallery/dialogs.zig`) para recetas ejecutables que cubren open, save, multiselección, filtrado compuesto `.tsv.gz`, cancelación y el prompt seguro propiedad de la ventana.
