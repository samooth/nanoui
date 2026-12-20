[English](../windows-pages.md)

# Páginas web en Windows

Las mismas páginas que macOS muestra en WKWebView, en WebView2 de Microsoft Edge. La
API pública no cambia: `content = .{ .page = ... }`, `app.bind`,
`nanoui.Event` y `/nanoui.js` son iguales en ambos.

Consulta [navegación de páginas y política de peticiones](page-navigation.md) para el alcance del backend.

## Qué necesitas

- El **WebView2 Evergreen Runtime**. Windows 11 lo trae; Windows 10 normalmente
  también (Edge lo instala). Una máquina sin él abre la ventana con un
  aviso nativo y un enlace a la página de descarga en lugar de fallar.
- **`WebView2Loader.dll`**, junto al ejecutable. `zig build` lo instala
  allí desde el SDK de WebView2 para la arquitectura del target (`-Dwebview2=sdk`,
  lo predeterminado). Si se deja el valor por defecto, una compilación que no encuentra ningún SDK no instala
  nada y no dice nada (una app sin páginas no lo necesita, y una página
  entonces muestra el aviso); pasado explícitamente, `-Dwebview2=sdk` avisa. Para usar
  una copia propia, `-Dwebview2=<folder>`; para compilar sin él,
  `-Dwebview2=none`.

El SDK se encuentra en la caché de NuGet (`%USERPROFILE%\.nuget\packages\
microsoft.web.webview2\<version>\build\native\x64`, o `~/.nuget/...` al
compilar cruzado desde macOS o Linux): basta con instalar una vez el paquete
`Microsoft.Web.WebView2` con cualquier cliente NuGet. La carpeta es la del target:
`x64` para `x86_64`, `arm64` para `aarch64`, `x86` para `x86`.
`-Dwebview2-sdk=<build/native/<arch>>` nombra una directamente.

No se enlaza nada en tiempo de compilación: `src/windows/webview2.zig` carga el loader
con `LoadLibraryW` y llama a cada interfaz COM a través de su vtable, igual que
`ui/d3d11_glue.zig` llama a Direct3D. Eso mantiene las dos ABI de Windows —
la `-gnu` por defecto de Zig y `-msvc` — compilando de la misma forma. El
`WebView2LoaderStatic.lib` del SDK no puede hacer esto: es C++ de MSVC y su CRT estática,
que no se enlazará en un binario `-gnu`.

## Cómo se sirve una página

WKWebView recibe un esquema personalizado (`nanoui://localhost`). Chromium necesita uno que
conozca, así que las páginas de Windows viven en **`https://nanoui.local`**, y cada petición
a él la responde `WebView2WebResourceRequested` desde la tabla de assets de la app:
la misma tabla, el mismo `/nanoui.js`. Ambos orígenes son el `origin` de
`page.zig`; una página que usa URLs relativas no necesita cambios.

El puente es un solo archivo para ambos (`src/bridge.js`): publica mediante
`chrome.webview.postMessage` cuando la página lo tiene, y mediante
`window.webkit.messageHandlers` en caso contrario.

## Cambiar entre páginas

Una página no puede navegar el webview fuera de sí misma sin perder el
puente que hizo la llamada, así que lo hace la app:

```zig
.content = .{ .page = .{
    .url = "/",
    .assets = &assets,
    .pages = &.{
        .{ .title = "Local page", .url = "/" },
        .{ .title = "WebView2 docs", .url = "https://learn.microsoft.com/microsoft-edge/webview2/" },
    },
} },
```

`pages` pone una barra en la esquina de **cada** documento que muestra la ventana — el
de la propia app y cualquier página remota — con un botón por entrada y la actual
marcada. `window.setPageUrl(url)` y `window.showPage(i)` hacen lo mismo desde Zig.

Una URL absoluta `http(s)://` se carga tal cual; cualquier otra cosa es una ruta en
los assets de la app.

## Lo que aún no está

- Una página y UI nativa en la misma ventana. `Content` es una u otra;
  las páginas reciben toda su ventana.
- Métodos de entrada que componen texto: el teclado en pantalla escribe lo que
  da `WM_CHAR`.
- La carpeta de perfil es `%LOCALAPPDATA%\<app>\WebView2`, o
  `NANOUI_WEBVIEW_PROFILE`. Si esa carpeta no se puede crear (una ejecución desde un
  directorio donde Windows deniega escrituras), se usa el valor por defecto del propio runtime
  en lugar de hacer fallar la ventana.
- **Diferencias de `PageOptions.download`**: Devolver `false` desde
  `should_download` cancela antes de `decide_destination` sin invocar
  `on_complete` (igual que WKWebView y WebKitGTK). Navegar la página de WebView2
  cancela limpiamente cualquier descarga interceptada pendiente o en curso y mantiene
  intactos los archivos existentes, mientras que WKWebView y WebKitGTK permiten que las transferencias
  continúen a través de la navegación. Si el runtime carece de APIs de descarga, la
  página opt-in desmonta su controlador y reporta `on_load_error`.

## Comprobar una página sin ventana

```sh
zig-out/bin/hello --nanoui-eval='nanoui.log(document.title)' --nanoui-wait=6
```

`--nanoui-eval` se ejecuta cuando termina la navegación de la página, y `nanoui.log`
imprime a stderr. `--nanoui-hidden` mantiene la ventana fuera de la pantalla.
