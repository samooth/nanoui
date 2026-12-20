[English](../android.md)

# Android

Cómo compila nanoui para Android, qué necesita una app y qué falta todavía.
La visión general está en el [README](../README.md#android).

Necesitas el SDK de Android con su NDK, las build tools y la plataforma de
Android 16 (API 36; Android Studio las instala, y `ANDROID_HOME`, `ANDROID_NDK_HOME`
indican dónde si están en otro sitio) y Java, para firmar. La compilación enlaza la
biblioteca C del NDK, ya que Zig no tiene ninguna para Android. Una app es una
biblioteca que NativeActivity carga, en un APK firmado con la clave de depuración
(o un `.keystore`):

```zig
const android = @import("nanoui").android;
const lib = android.library(b, .{ .name = "notes", .root_module = mod, .nanoui = nanoui_module });
const apk = android.apk(b, lib, .{ .name = "Notes", .id = "com.example.notes" });
```

## Iconos del launcher

Pon `icon` a un PNG para un icono de launcher de mapa de bits. Para usar la
máscara adaptativa del launcher, proporciona capas PNG de primer plano y de
fondo a tamaño completo:

```zig
const apk = android.apk(b, lib, .{
    .name = "Notes",
    .id = "com.example.notes",
    .icon = b.path("icon.png"),
    .adaptive_icon = .{
        .foreground = b.path("icon-foreground.png"),
        .background = b.path("icon-background.png"),
        .monochrome = b.path("icon-monochrome.png"),
    },
});
```

Android selecciona las capas adaptativas desde API 26. El PNG monocromo
opcional aporta la máscara alpha para los launchers con temas desde API 33.
Proporciona el respaldo de mapa de bits cuando el SDK mínimo es inferior a 26.
Centra el arte dentro del [área segura del icono adaptativo](https://developer.android.com/develop/ui/compose/system/icon_design_adaptive) de Android.

Las apps se ejecutan en Android 10 (API 29) y posteriores; `-Dtarget=x86_64-linux-android`
compila para emuladores x86 y Chromebooks. Una compilación de release de la gallery
(`-Doptimize=ReleaseSmall`) ocupa unos 730 KB. Los argumentos llegan a una
compilación depurable (un APK de debug) como extras del intent (`run-*` los pasa, y
las variables `NANOUI_*`); una compilación de release los ignora, ya que cualquier app
podría enviarlos, y lo indica en el log. Lo que imprime va a `adb logcat -s nanoui`,
y `--nanoui-snapshot` también funciona en un dispositivo, en una ruta de la app
(`adb shell run-as` la lee). La std de Zig 0.17.0 dispone `struct sigaction`
como glibc y busca nombres de host en /etc/resolv.conf, y ninguna de las dos cosas
encaja con Android: nanoui traduce la primera y consulta al resolver de Android en su lugar.

Todavía no: páginas, accesibilidad TalkBack, más de tres botones en un mensaje y la animación del Back predictivo. Consulta la [hoja de ruta de Android](roadmap.md#android) y los [benchmarks](benchmarks.md#android).

## Actividad de la app

Configura `App.Options.on_activity = .{ .ctx = &state, .func = activityChanged }`
para recibir `nanoui.MobileActivity` en el hilo de la app durante `App.run`. La
primera llamada da el estado actual de la Activity. Los callbacks de inicio y parada
de Android impulsan las transiciones, así que un cambio de foco de ventana deja el
estado intacto. Mantén vivo el contexto del callback durante `run`.

Compila `mobile-activity` para Android, manda el ejemplo a Home y vuelve a abrirlo.
Su historial de actividad y `adb logcat -s nanoui` muestran las transiciones.

## Feedback de interacción

`nanoui.haptics.selection`, `impact` y `notify` solicitan feedback de interacción
desde la vista de la Activity. Android respeta el ajuste de feedback táctil del
sistema y no necesita permiso de vibración para estas llamadas. La plataforma
aporta el efecto y puede no reproducir nada en dispositivos sin háptica.

Para comprobar el feedback en un móvil, compila con `zig build -Dtarget=aarch64-linux-android`
e instala `zig-out/android/Basics.apk`. Activa el feedback táctil del sistema y
toca Select, Light, Medium, Heavy, Done, Warning y Error en Basics. El contador
de toques debería avanzar y el móvil debería aportar los efectos que soporta.
Desactiva el feedback táctil del sistema y repite. El contador debería seguir
avanzando sin respuesta táctil. Anota el dispositivo, el nivel de API de Android y el
resultado para cada ajuste. Si hay un móvil con API 29 disponible, repite allí para
probar los efectos de respaldo de la plataforma.

## Escala de pantalla

El layout está en puntos: el tamaño de la ventana y los insets del sistema se dividen
por la densidad de la pantalla (`densityDpi / 160`). Los frames se rasterizan a esa
densidad, limitada a `max_render_scale` píxeles por punto (1.75, en
`src/android/surface.zig`), y el sistema escala el frame hasta el
panel. En un móvil de 400 dpi la UI se dibuja a 1.75× en lugar de 2.5×, lo que
reduce el tiempo de relleno de la GPU mientras el layout conserva sus puntos. El texto y
el antialiasing se rasterizan a la misma escala limitada, así que se mantienen
proporcionales; el renderer de CPU, sin GPU que lo escale, dibuja a la densidad
completa.

`NANOUI_DEBUG=1` también registra en las compilaciones de debug el desglose de tiempos
de cada frame (build, layout, paint, luego sync, draw y swap alrededor del present), que es
cómo se miden los costes por frame en el dispositivo.

## Selector de documentos

La NativeActivity estándar no puede recibir el resultado de un selector de documentos.
Una app puede aportar `dev.nanoui.android.NanoUIActivity` o una subclase mediante
la opción `activity` de `android.apk`. El código fuente de la app gestiona el provider e
implementa el siguiente contrato de clase:

```java
public boolean nanouiOpenDocument(String[] extensions, long maxBytes);
public String nanouiTakeDocument();
private static native void nanouiDocumentAnswered();
```

`nanouiOpenDocument` encola un selector de documentos del sistema en el hilo de UI
de Android y devuelve false si no puede iniciarlo. La activity copia el archivo
seleccionado en un staging privado dentro del límite de bytes indicado y comprueba su tipo
contra las extensiones. Una lista vacía permite cualquier tipo de archivo. Llama a
`nanouiDocumentAnswered` tras publicar un
resultado. Un selector ya en curso rechaza peticiones anidadas.
`nanouiTakeDocument` consume un resultado: null mientras está pendiente, una cadena
vacía para cancelar, una ruta de staging absoluta en caso de éxito, o el estado
`:too_large`, `:unsupported`, `:unavailable` o `:failed`.

Llama a `dialog.open` en el hilo de la app, fuera de un frame de vista. Devuelve una
ruta de staging. Tras leer la copia, elimínala junto con su carpeta de staging y
libera las rutas con `dialog.freePaths`. La activity es dueña de las copias
inacabadas y de la limpieza al destruirse. Este punto de entrada es para un archivo.

## Lecturas de documentos con scope

Para archivos grandes que deberían transmitirse directamente desde el provider sin una
copia temporal completa en caché, llama a `dialog.readDocumentForWindow(owner, options)` en
el hilo de la app mientras `owner` se muestra. `options.on_chunk` se ejecuta en un hilo
trabajador y devuelve `false` para detenerse antes; `options.on_complete` se ejecuta una vez en
el hilo de la app tras cerrarse la concesión del descriptor de archivo, incluido al cerrar la
ventana o desbordar `max_bytes`. Aporta los hooks de `NanoUIActivity`:

```java
public boolean nanouiOpenScopedDocument(String[] extensions, int serial);
public void nanouiCancelScopedDocument(int serial);
private static native void nanouiScopedDocumentAnswered(int serial, int fd);
```

Abre `ACTION_OPEN_DOCUMENT`, obtén un `ParcelFileDescriptor` de solo lectura con
`getContentResolver().openFileDescriptor(uri, "r")`, separa su FD entero con
`detachFd()` y pásalo a `nanouiScopedDocumentAnswered(serial, fd)` (o
`-1` si se cancela, `-2` si falla). NanoUI toma la propiedad de `fd`, sondea la
cancelación junto a las lecturas y lo cierra una vez antes de invocar
`on_complete`.

## Compartir texto

Llama a `nanoui.shell.shareTextForWindow(window, text, ctx, done)` desde el hilo de la
app cuando se muestra una ventana. Mantén vivo el contexto del callback hasta la
finalización, incluso a través de `on_close`. Aporta
`dev.nanoui.android.NanoUIActivity` o una subclase mediante la opción `activity` de `android.apk`.
La Activity implementa estos hooks:

```java
public boolean nanouiShareText(String text, int serial);
public void nanouiCancelShare(int serial);
private static native void nanouiShareAnswered(int serial, int result);
```

La Activity encola el compartir en su hilo de UI y devuelve true si lo acepta.
Usa un intent `ACTION_SEND` con tipo MIME `text/plain` y `EXTRA_TEXT`,
envuelto con `Intent.createChooser`. Conserva el request code y su serial
hasta que el chooser regrese. Informa 1 cuando Android confirma la selección del destino,
0 cuando el chooser regresa sin una selección confirmada y 2 cuando
falla la presentación. Entrega una respuesta por serial. Un callback de elección por sí solo
no cubre Back ni el descarte. Informa la selección solo cuando la plataforma
aporta ese resultado.

`nanouiCancelShare` retira una petición en cola o termina la activity del chooser
para su request code correspondiente. El lado Zig informa del cierre del owner
e ignora los resultados tardíos. Prueba con un owner visible, texto no ASCII, Back,
un destino seleccionado y cerrando el owner mientras hay un chooser pendiente.

## Accesibilidad para una Activity personalizada

Una app con su propio proveedor de accesibilidad de Android puede adjuntar un host con
`nanoui.android.access.setHost(app, host)` en el hilo de la app. La NativeActivity
estándar deja este host sin definir. Un host aporta un contexto opaco,
un callback `enabled` que indica si necesita el árbol y un
callback `publish`. Usa
`nanoui.android.access.refresh()` cuando cambie el estado del servicio.

El snapshot usa los elementos de accesibilidad existentes de NanoUI, en orden
de lectura, y sus coordenadas de layout en puntos. Multiplica por la escala
proporcionada para obtener coordenadas en píxeles de Android y luego traslada del contenido de la Activity
a coordenadas de pantalla según sea necesario. Copia cualquier dato que se conserve más allá del
callback. El provider es dueño de los nodos virtuales de Android, el foco y los anuncios.
Los callbacks se ejecutan en el hilo de la app de NanoUI. Encola las acciones de forma asíncrona y
evita llamadas síncronas que cambien la vista o el host. Elimina
el host antes de destruir su contexto.

Reenvía una acción de accesibilidad con
`nanoui.android.access.request(snapshot.window, element.id, action)`.
Esto puede ejecutarse en el hilo de Android. Una petición en cola se comprueba contra el
árbol visible actual antes de entregarse. Un snapshot con ID de ventana cero
limpia los nodos publicados previamente y reinicia con un ID de ventana nuevo si
se vuelve a habilitar, descartando acciones obsoletas de IDs de ventana antiguos. Además de la
activación (`.activate` en botones, toggles, filas, opciones y `.text_field`)
y los pasos ajustables (`.increment`, `.decrement`), los elementos `.text_field` enfocados
exponen `snapshot.selection` en offsets UTF-16 (omitido cuando
`element.password` está activo) y soportan `.set_selection`, `.paste`, `.select_all`,
y —para campos que no son de contraseña— `.copy` y `.cut`, cancelando con cuidado la
composición de IME activa para que las ediciones y la selección nunca se sobrescriban. Para
listboxes de selector, `snapshot.announcement` y `snapshot.selected_option` publican como
mucho un anuncio deduplicado cuando la `.option` activa cambia entre
frames (sin duplicar entre revisiones de filtro que preservan la misma
opción activa).

## Menú de edición

En una pantalla táctil nanoui decide cuándo se muestra el menú de edición, como hacen las text
views de UIKit (`src/ui/tap_menu.zig`): tras una pulsación larga que selecciona una palabra, tras
soltar un tirador, al tocar la selección (un segundo toque lo oculta), al
tocar donde ya está el caret y tras Select All. El menú en sí es
de la app: NativeActivity no tiene vista desde la que iniciar un `ActionMode`. Un
`dev.nanoui.android.NanoUIActivity` aportado por la app (ver arriba) lo muestra
implementando:

```java
public void nanouiShowEditMenu(int serial, int left, int top, int right, int bottom, int items);
public void nanouiHideEditMenu();
private static native void nanouiEditMenuAction(int serial, int item);
private static native void nanouiEditMenuGone(int serial);
```

nanoui llama a `nanouiShowEditMenu` y `nanouiHideEditMenu` en el hilo de la
app; la activity los traslada al hilo de UI de Android. El rect es a lo que
apunta el menú, en píxeles de ventana: la selección o el caret. `items`
es un conjunto de bits: 1 Cut, 2 Copy, 4 Paste, 8 Select All. Un
`ActionMode` flotante (`ActionMode.TYPE_FLOATING`, con `onGetContentRect` dando
el rect) se sitúa junto a la selección en lugar de encima. La activity puede
omitir Paste cuando el portapapeles está vacío.

Un elemento elegido llama a `nanouiEditMenuAction` con el serial del menú y el
elemento: 1 Cut, 2 Copy, 3 Paste, 4 Select All. nanoui lo ejecuta como el comando
de texto de ese nombre. El final de cada menú, elegido, descartado o reemplazado, llama
a `nanouiEditMenuGone` con su serial, de modo que cuando se va un menú antiguo el nuevo
permanece. Ambos pueden llamarse desde cualquier hilo. nanoui los enlaza la primera vez
que muestra un menú; una activity sin estos métodos no muestra ninguno, y la selección
táctil funciona como antes.
