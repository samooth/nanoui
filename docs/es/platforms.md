[English](../platforms.md)

# Plataformas

nanoui carga lo que cada plataforma tiene en vez de enlazarlo, así que cada
plataforma compila desde cualquier máquina (iOS desde un Mac con Xcode, por su
SDK; Android con el SDK y el NDK de Android). En un Mac, `zig build
-Dtarget=x86_64-linux-gnu` o `-Dtarget=x86_64-windows-gnu` produce un binario de
Linux o de Windows.

| | macOS | iOS | Android | Linux | Windows |
|---|---|---|---|---|---|
| ventanas, entrada, temporizadores | AppKit | UIKit: pantallas unas sobre otras, touch, teclados | NativeActivity: pantallas unas sobre otras, touch, teclados, Back | GTK 4, o si no GTK 3 (cargado con `dlopen`); las ventanas `layer_shell` son superficies de capa de Wayland (gtk4-layer-shell) | Win32 |
| texto | CoreText | CoreText | el lector TrueType de nanoui, las fuentes de Android | el lector TrueType de nanoui (`src/ui/tt/`) | lo mismo |
| renderizado | Metal | Metal | OpenGL ES 3; CPU sin él | OpenGL en un GtkGLArea: GL 3.3 de escritorio u OpenGL ES 3, lo que dé GTK; el renderizador de CPU cuando GTK no da contexto GL, o con `NANOUI_RENDERER=cpu` | CPU, mostrado por Direct3D 11 (una swap chain flip de DXGI; GDI sin ella) |
| iconos | SF Symbols | SF Symbols | iconos de línea dibujados por nanoui (`src/ui/icons.zig`) | los mismos | los mismos |
| SVG (`ui.svg`) | dibujado por nanoui (`src/ui/svg.zig`) | lo mismo | lo mismo | lo mismo | lo mismo |
| páginas (webview) | WKWebView | todavía no | todavía no | WebKitGTK (cargado con `dlopen`; [docs](linux-pages.md)) | WebView2 |
| menús | la barra de menús | los atajos de un teclado | los atajos de un teclado | aceleradores | aceleradores |
| HTTP (`nanoui.http`) | NSURLSession | NSURLSession | http-zig, con los nombres resueltos por Android | [http-zig](https://github.com/justrach/http-zig): HTTP/2 sobre TLS, un hilo por petición | lo mismo |
| métodos de entrada que componen texto | NSTextInputClient: texto marcado, el texto alrededor del caret, el menú de edición | UITextInput: texto marcado (pinyin), autocorrección, ⌘C ⌘X ⌘V | todavía no: un teclado en pantalla escribe teclas | el método de entrada de GTK, su preedit | todavía no: solo lo que llega como `WM_CHAR` |
| accesibilidad | VoiceOver: el mismo árbol que iOS (`ui.access`): controles, texto, encabezados, cajas que aceptan clics, `nanoui.kit`; anuncios, Aumentar contraste | VoiceOver: controles, texto, encabezados, cajas que aceptan clics (`ui.access`); Tamaño de texto dinámico, Aumentar contraste | todavía no | todavía no | todavía no |

El renderizador de CPU coincide píxel a píxel con el de Metal, y un test los
compara; otros comparan el renderizador de OpenGL con el de CPU, con OpenGL 3.3
y con OpenGL ES 3, en un contexto sin ventana. En Linux una ventana de UI
nativa dibuja con OpenGL en un GtkGLArea cuando GTK da contexto; cuando no
puede (sin GPU, una pantalla remota), la ventana cambia el área GL por un área
de dibujo y sigue con el renderizador de CPU: lento antes que nada
(`Surface.fallbackToCpu`, desde un idle, nunca dentro de la señal del área).
`NANOUI_RENDERER=cpu` pide explícitamente el renderizador de CPU (una ventana
con forma también lo usa, para leer su forma).
`zig build test -Dportable=true` ejecuta el texto y el renderizador de Linux y
Windows en un Mac. Linux también se prueba en un contenedor
(`tools/linux.Dockerfile`: GTK 3 y 4, WebKitGTK, fuentes, una pantalla virtual).

En Linux nanoui carga GTK 4 cuando está instalado y GTK 3 si no;
`NANOUI_GTK=3` pide GTK 3. Ambos funcionan igual: los controladores de eventos,
la función de dibujo, el portapapeles y los diálogos de GTK 4 sustituyen a las
señales de evento y llamadas bloqueantes de GTK 3 (`src/linux/surface_gtk4.zig`).
Una ventana hecha con `layer_shell` no es una ventana entre ventanas sino una
superficie de capa de Wayland — un panel, una barra o un lanzador, en una capa
por encima (o por debajo) de ellas, colocada por sus anchors — mediante
gtk4-layer-shell, instalado aparte, que nanoui carga antes que GTK 4 para que el
shim de libwayland de la librería sea el que encuentran las búsquedas de
símbolos (`Options.layer_shell`, `src/linux/gtk.zig`).
En Windows, los frames llegan a la pantalla a través de un dispositivo Direct3D 11 (hardware, o WARP si no)
y una swap chain flip-sequential, así que redimensionar sigue siendo fluido y el contenido
sigue anclado (`src/windows/d3d.zig`).

## Frames desde otros hilos

Una vista muestra estado que hacen otros hilos (un worker, un decodificador,
la salida de un proceso). Los frames se dibujan con la entrada y mientras algo
anima, así que un hilo con algo nuevo pide uno en vez de sondear:

```zig
c.requestFrameFromAnyThread();
```

Es seguro desde cualquier hilo mientras la ventana está abierta, y sin
cerrojos: muchas peticiones antes de que el frame corra son un solo frame,
dibujado en el siguiente refresco de la pantalla. El frame lee entonces el
último estado (una instantánea que el productor cambia de forma atómica), en
vez de que la vista consuma un elemento por petición. Pedir en cada cambio es
el patrón; un temporizador que redibuja para ver si algo cambió dibuja lo
mismo una y otra vez. En Linux la petición es una fuente idle de GLib (ella
misma segura entre hilos), y despierta un bucle de GLib que estuviera
bloqueado.

## Empotrar en otro proceso

`App.run` toma el bucle de eventos de la plataforma para la app. Un proceso
que ya tiene un bucle propio (un servidor, un agente, un test) lo conserva:

- `nanoui.runFor(seconds)` corre el bucle de la plataforma un rato y vuelve:
  las ventanas hechas antes siguen recibiendo entrada, timers y respuestas.
- `ui.Tester` corre una vista sin ventana alguna (frames, entrada e
  instantáneas en memoria), para tests y renders headless.
- `--nanoui-snapshot` dibuja la primera ventana nativa fuera de pantalla, sin
  display, y termina.

Así un proceso headless puede hacer su ventana oculta, conservar su bucle y
llamar a `runFor` entre trozos de su propio trabajo; un worker con estado para
la vista pide un frame como arriba.

## iOS

<p align="center"><img src="../images/ios-gallery.gif" width="300" alt="La gallery de ejemplo en un iPhone en el simulador de iOS: páginas apiladas desde una lista, botones, toggles, una lista de tareas escrita, una lista de 10 000 filas filtrada, springs y Liquid Glass"></p>

La gallery en un iPhone ([MP4](../images/ios-gallery.mp4)). Es la misma vista
en Zig que en el Mac. Cuando la ventana es estrecha muestra sus páginas como una lista
y apila cada una. La app reprodujo esto ella misma:

```sh
xcrun simctl launch booted dev.nanoui.gallery "--nanoui-play=tap:Tasks;tap:Something to do;type:Record a demo;tap:Add"
xcrun simctl io booted recordVideo demo.mov
```

`--nanoui-play` toma los mismos pasos que `--nanoui-script` (tap, type, key,
scroll, wait) y los reproduce en la app en marcha al ritmo de una persona, con un
punto donde aterriza cada dedo. También funciona en macOS. El simulador puede grabar
su pantalla pero no puede tocar, así que esta es la forma de hacer vídeos de demo.

La UI nativa corre en iOS con el renderizador y el texto del Mac, Metal y CoreText;
`src/ios/` los pone sobre UIKit. La primera ventana llena la pantalla, y
las ventanas mostradas después la cubren hasta que se cierran u ocultan; una ventana sobre
otra necesita su propia forma de cerrarse (no hay swipe hacia abajo). Un dedo es el
puntero: pulsa y arrastra, y hace scroll sobre lo que mueve hacia arriba o abajo,
con fling como las scroll views de iOS. Dos dedos hacen pinch: su separación y
movimiento llegan a la vista como `input.zoom` e `input.pan` (el pinch de un trackpad
lo hace en el Mac). Mantener sobre texto selecciona su palabra, con manijas, la
lupa y el menú de edición. Las teclas y atajos de un teclado físico funcionan como en
el Mac, las teclas mantenidas se repiten, y un campo de texto enfocado muestra el teclado
en pantalla. Las vistas se disponen dentro del área segura, libres de la barra de estado,
el indicador de inicio y el teclado; una ventana creada con `.full_bleed = true`
ocupa toda la pantalla y mantiene su contenido despejado por sí misma con
`ui.div(c).safeArea()`.

```sh
zig build $(sh tools/ios/zig-lib.sh) -Dtarget=aarch64-ios-simulator               # zig-out/ios/Counter.app, Gallery.app
zig build $(sh tools/ios/zig-lib.sh) run-gallery -Dtarget=aarch64-ios-simulator   # in the booted Simulator
zig build $(sh tools/ios/zig-lib.sh) run-gallery -Dtarget=aarch64-ios-simulator --watch   # again on every save
```

Con `--watch`, cada guardado compila la app, la instala y la vuelve a lanzar
en el simulador en unos segundos, con su salida en la misma terminal.
Un build de release (`-Doptimize=ReleaseSmall`) se despoja de sus símbolos
locales al empaquetarse: el contador pesa unos 300 KB, la gallery unos
500 KB, con el renderizador, el texto y los widgets dentro.

Necesitas Xcode para el SDK de iOS. El std de Zig 0.17.0 no puede compilar
programas para iOS tal como se distribuye: considera iOS un sistema que puede
reemplazar su imagen de proceso (`std.process.can_replace`). `tools/ios/zig-lib.sh`
rehace la carpeta lib de Zig a partir de enlaces a ella, con esa línea
corregida, e imprime el flag `--zig-lib` que la usa (nada, una vez Zig
esté corregido), que va primero después de `zig build`.

Dispositivos, firma, iconos de app, extensiones y versiones de iOS están en
[docs/ios.md](ios.md).

Windows también muestra páginas, en WKWebView, con el mismo IPC tipado que el del Mac.
WebKit se carga con la primera página, así que una app sin ninguna no paga por él.

En un iPad, una app compilada con `.multiple_windows` puede tener varias ventanas
unas junto a otras ([docs/ios.md](ios.md#ipad-windows)).

## Android

<p align="center"><img src="../images/android-gallery.png" width="720" alt="La gallery de ejemplo en un teléfono Android en el emulador: sus páginas como lista, la lista de tareas escrita con el teclado en pantalla arriba, y la lista en modo oscuro"></p>

La UI nativa corre en Android con el texto y el renderizador de Linux, el lector
TrueType de nanoui sobre las fuentes de Android y OpenGL ES 3 (o la CPU), sobre la
NativeActivity del NDK (`src/android/`). No hay Java propio de nanoui: el
`main` de la app corre en un hilo propio con un looper, y las clases de Java se
llaman por JNI donde Android no tiene interfaz C (el portapapeles, enlaces,
diálogos, el teclado en pantalla, los insets). Como en iOS, la primera ventana
llena la pantalla y las ventanas mostradas después la cubren; un dedo pulsa,
hace scroll y fling, dos hacen pinch, y las vistas se disponen libres de las barras,
el notch y el teclado. Back es Escape para la vista de la ventana superior
primero (un menú, un sheet o una página se cierran), luego cierra la ventana superior, y
en la última manda la app a segundo plano. Un ratón hace hover, clic
y scroll; el modo oscuro, la rotación y la densidad siguen al sistema.

```sh
zig build -Dtarget=aarch64-linux-android               # zig-out/android/Counter.apk, Gallery.apk
sh tools/android/emulator.sh                           # an emulator without a window
zig build run-gallery -Dtarget=aarch64-linux-android   # installed and run there (or on a phone), its log here
```

Lo que necesitas, el build.zig de una app, y lo que aún no está:
[docs/android.md](android.md).
