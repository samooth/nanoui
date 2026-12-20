[English](../linux-pages.md)

# Páginas web en Linux

Las mismas páginas que macOS muestra en WKWebView, en WebKitGTK. La API pública
no cambia: `content = .{ .page = ... }`, `app.bind`, `nanoui.Event` y
`/nanoui.js` son iguales en todas las plataformas.

Ver [navegación de páginas y política de peticiones](../page-navigation.md) para
el alcance del backend.

## Qué necesitas

**WebKitGTK 2.40 o posterior**, en tiempo de ejecución. En tiempo de
compilación no se enlaza nada: `src/linux/webkit.zig` lo carga con `dlopen`,
igual que `src/linux/gtk.zig` carga GTK, así que los binarios de Linux siguen
compilándose desde cualquier máquina.

```sh
sudo apt install libwebkit2gtk-4.1-0   # Debian, Ubuntu (GTK 3)
sudo apt install libwebkitgtk-6.0-4    # or, for GTK 4
sudo dnf install webkit2gtk4.1         # Fedora
sudo pacman -S webkit2gtk-4.1          # Arch
```

Una máquina sin él sigue abriendo la ventana, con un aviso nativo que dice qué
instalar. `nui doctor` dice si puede encontrar uno.

## Qué GTK

Un WebKitGTK está compilado para un GTK, y dos GTK en un mismo proceso abortan.
Así que GTK arranca con la primera ventana, no con `App.create`, y una página
tiene la primera palabra:

| Primera ventana | WebKitGTK | GTK |
|---|---|---|
| una página | 6.0, donde [su sandbox puede arrancar](#el-sandbox) | 4 |
| una página | 4.1, si no 4.0 (no hay 6.0 usable, o `NANOUI_GTK=3`) | 3 |
| una página | ninguno usable | 4, si no 3, mostrando el aviso |
| UI nativa | | 4, si no 3 |

GTK no puede cambiar una vez cargado. Entonces estas muestran el aviso salvo
que el WebKitGTK del GTK cargado esté instalado, y `NANOUI_GTK=3` es la salida
donde solo hay 4.1:

- una ventana de página creada después de una nativa;
- una ventana de página creada después de `App.after`, `App.onMain` o un watch
  de proceso o de archivo, que cargan GTK para el bucle de GLib. Crea la
  ventana primero.

## El sandbox

WebKitGTK 6.0 ejecuta siempre su proceso web en bubblewrap (`bwrap`). Donde
bubblewrap no puede ejecutarse, 2.52 no deja la página en blanco: aborta toda
la app. Ubuntu 24.04 restringe los namespaces de usuario sin privilegios con
AppArmor (`kernel.apparmor_restrict_unprivileged_userns=1`), y un runner de
GitHub Actions estándar, que tiene ese ajuste y ningún perfil AppArmor para
bwrap, cae de esta manera.

Así que antes de elegir 6.0, nanoui ejecuta la comprobación que el propio
WebKit ejecuta en un contenedor:
`bwrap --ro-bind / / --proc /proc --dev /dev --unshare-all true`. Si bwrap lo
rechaza:

- con 4.1 o 4.0 instalados, la página toma ese, y GTK 3. **WebKitGTK 4.x tal
  como lo usa nanoui no tiene sandbox de proceso en absoluto**, con o sin esta
  comprobación, así que la página de la app se ejecuta sin sandbox: una razón
  más para mostrar solo páginas en las que confíes.
- con solo 6.0, la ventana muestra un aviso que dice que instales 4.1, como
  hace cuando no hay ningún WebKitGTK instalado.

La comprobación se salta donde WebKit no usa bubblewrap: bajo Flatpak o Snap,
en un contenedor Podman, o con `WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS`
definido. nanoui nunca define esa variable por sí mismo; es para tests, o para
un usuario que lo haya decidido. Un sistema también puede dejar pasar bwrap
con su propio perfil AppArmor, y entonces 6.0 se ejecuta con sandbox como de
costumbre.

## Cómo se sirve una página

Como en macOS, las páginas viven en **`nanoui://localhost`**, respondidas desde
la tabla de assets de la app. El esquema se registra como seguro y con CORS
habilitado, así que los scripts de módulo, `fetch` y `crypto.subtle`
funcionan. El bridge (`src/bridge.js`) es el mismo archivo: WebKitGTK tiene los
`window.webkit.messageHandlers` de WKWebView.

Cada app tiene su propio perfil, `$XDG_DATA_HOME/<app>/webkit` y
`$XDG_CACHE_HOME/<app>/webkit`, porque todas las apps nanoui comparten el mismo
origen y si no compartirían su almacenamiento. Una ejecución oculta
(`--nanoui-hidden`, `--nanoui-eval`) no guarda nada.

## Descargas

`PageOptions.download` funciona como en macOS: `should_download` puede
rechazar una descarga, `decide_destination` elige una ruta ahora o más tarde, y
`on_complete` recibe exactamente un resultado terminado, fallido o cancelado
por cada descarga que la app aceptó, incluidas las canceladas al cerrarse la
ventana. Navegar la página no cancela una descarga. WebKitGTK escribe en un
directorio de staging junto al destino, y un archivo existente solo se
reemplaza cuando la transferencia ha terminado. Un cuerpo que acaba antes de su
`Content-Length`, que WebKitGTK informa como terminado, se informa como fallido
y no reemplaza nada.

En WebKitGTK la política se pregunta una vez ha llegado la respuesta (así tiene
el nombre de archivo sugerido, el tipo MIME y la longitud). `is_main_frame` es
false para un adjunto que cargó un subframe; una descarga que inicia un subframe
con `<a download>` informa true, ya que WebKitGTK no dice de qué frame vino.
Como WKWebView, una página que acepta descargas guarda una respuesta que su
frame principal no puede mostrar, cosa que WebKitGTK por sí solo ignora; la de
un subframe se sigue ignorando, así que un frame de terceros no puede iniciar
una descarga de esa manera. Sin `PageOptions.download` nanoui no conecta nada,
y WebKitGTK guarda las descargas él mismo en la carpeta Descargas del usuario.

Una descarga cuyo `download-started` llega justo después de cerrarse su ventana
(mientras WebKit aún conserva la vista de la página cerrada) se intercepta y se
cancela mediante un guardián de huérfanos con referencia débil en la sesión o el
contexto, evitando que WebKitGTK guarde archivos sin seguimiento en la carpeta
Descargas.

## Lo que aún no está

- Una página y UI nativa en la misma ventana. Como en Windows, las páginas
  reciben toda su ventana.
- Los aceleradores de menú de la app mientras una página tiene el teclado:
  solo llegan a la UI nativa. Las teclas propias de la página, copiar y pegar,
  funcionan.
- `title_bar = .hidden` y `.popover`, que las ventanas nativas en Linux
  tampoco tienen.
- Un límite a quién puede llamar a la app. Una página de la web puede llamar a
  sus servicios vinculados, como puede en macOS y Windows: muestra solo
  páginas en las que confíes con ellos.

## Comprobar una página sin ventana

```sh
xvfb-run -a zig-out/bin/hello --nanoui-wait=20 \
  --nanoui-eval='nanoui.log(document.title); nanoui.window.close()'
```

`--nanoui-eval` se ejecuta cuando el DOM de la página está listo y
`nanoui.log` imprime a stderr. La app sale cuando la página cierra su última
ventana, o tras `--nanoui-wait` segundos (5 por defecto).
