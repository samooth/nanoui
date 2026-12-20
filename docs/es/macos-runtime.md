[English](../macos-runtime.md)

# Arranque del runtime de macOS

El runtime de macOS precompilado aporta el manejo por defecto de señales de
pánico y depuración de NanoUI. Una app con su propia captura de fallos puede
pasar `.runtime_segfault_handler = false` a `App.create`. Esto conserva los
manejadores de señales existentes durante la creación. Las opciones de arranque
de proceso de Zig siguen controlando cualquier manejador instalado antes de
`main`.

`nanoui.Init` es la entrada de proceso mínima de Zig en macOS. Las apps que
reenvían `nanoui.std_options_debug_threaded_io` no obtienen E/S de depuración
estándar en ese host. Usa un `std.Options.logFn` propio de la app o E/S de
depuración si la app necesita el logging de la biblioteca estándar.

## Encontrar peticiones de fotograma

Define `NANOUI_DEBUG_WAKES=1` antes de crear una ventana de macOS para trazar
`Context.frameIn` y `Context.animationFrame`. La traza imprime a stderr el tipo
de petición, una dirección de retorno y el retardo solicitado. Imprime cada
dirección de retorno distinta como máximo una vez por contexto de UI y se
detiene a las 64 entradas. En compilaciones optimizadas, una llamada de cola
puede atribuir una petición a un llamador externo. Resuelve una dirección en el
proceso en ejecución con un depurador, por ejemplo `image lookup --address` en
LLDB.

Este diagnóstico muestrea las llamadas hechas mientras una vista está en
ejecución. Nunca pide un fotograma propio.

## Escala de renderizado

Una ventana de UI nativa dibuja por defecto cada píxel de su pantalla. Una
ventana cuya vista es cara de rellenar (un juego, una escena 3D, vídeo con
efectos) puede pedir menos: `.render_scale = 0.5` en las opciones de la ventana,
o `window.setRenderScale(0.5)` mientras se ejecuta, hace que el drawable de
Metal tenga la mitad del tamaño de backing en cada dirección, y el sistema lo
escala cuando muestra la ventana. El tamaño de la vista en puntos, su layout y
su entrada no cambian; el texto y las imágenes se rasterizan para el drawable
más pequeño. La escala se mantiene entre 0.25 y 1.

La capa sigue siendo opaca, así que una ventana a pantalla completa
(`setFullScreen`) aún puede mostrarse directamente en la pantalla, donde la
pantalla hace el escalado. Otros sistemas ignoran la opción y dibujan cada píxel.

## Controles AppKit embebidos

Las superficies de NanoUI admiten controles nativos de AppKit (`NSTextField`,
`NSSecureTextField`, subvistas embebidas) en dos disposiciones admitidas:

- **Subvistas anidadas (`surface.nsview.addSubview(control)`):** La superficie
  de NanoUI publica primero sus hijos `NanoUIA11yElement` renderizados, seguidos
  de `NSAccessibilityUnignoredChildren` para las subvistas nativas. Cuando el
  foco pasa a un descendiente nativo, `accessibilityFocusedUIElement` delega en
  ese responder/editor de campo en lugar de una caja de NanoUI.
- **Vistas hermanas (`parent.addSubview(surface.nsview)` y `parent.addSubview(control)`):**
  El contenedor AppKit compartido expone ambas ramas limpiamente a Accessibility.

En cualquiera de las dos disposiciones, cuando `NanoUIView` cede
`firstResponder` a un control de AppKit, se recuerda su control NanoUI enfocado
anterior (`prior_focus`) y se restaura automáticamente si `firstResponder`
vuelve a `NanoUIView` sin un cambio de foco explícito. AppKit es dueño del
responder interno y del comportamiento de edición del control nativo.

## Registros de fotogramas

Define `NANOUI_FRAMES=path.jsonl` para escribir el registro de fotogramas de
macOS. Añade nuevos registros en cada volcado. Define también
`NANOUI_FRAMES_HELD=1` para incluir vistas visibles que construyeron un
fotograma sin drawable. Estos registros llevan `held: true` y no entran en los
resúmenes de presentación.

Para un fotograma construido, `wall_t` es el instante de inicio del fotograma en
el reloj monotónico del host. `target_t` es el objetivo de presentación en
segundos, o cero cuando no se proporcionó objetivo. Los registros enviados
informan el objetivo de presentación programado y usan `presented_t` para el
instante de presentación observado por Metal. Los campos `presented_t` y
`gpu_ms` pueden seguir siendo cero cuando sus callbacks llegan después del
volcado. Usa un `presented_t` distinto de cero para el análisis de latencia de
presentación. `passes` cuenta las pasadas de la construcción final. Un
redibujado retenido comparte el `build_id` de la construcción anterior en la
misma ventana. Usa una sola ventana para una traza basada en archivo. El
registro mantiene su archivo original abierto hasta el desmontaje, aunque esa
ruta se renombre o se reemplace.
