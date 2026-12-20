[English](../shared-view-hosts.md)

# Ejecutar una vista en dos hosts

[Counter](../examples/counter/main.zig) define su estado y su vista una sola vez.
Una ventana de escritorio y el montaje en el navegador toman ambos el mismo
`ui.View.init(&state, Counter.view)`. La rama del host se queda en `main`.

## Escritorio

```sh
zig build counter
zig-out/bin/counter --nanoui-snapshot=zig-out/counter.png --nanoui-script='click:Increment'
```

La rama de escritorio crea la app, adjunta la vista a una ventana y ejecuta
el bucle de la app. Mantén el estado vivo hasta que el bucle retorne. La
ventana es dueña de su tamaño, del foco de entrada y de los eventos de cierre.

## Navegador

```sh
zig build web-demo
node tools/web/serve.mjs
```

Abre `/index.html` en la dirección de loopback que imprime el servidor, por
ejemplo `http://127.0.0.1:8080/index.html`. La rama del navegador registra las
fuentes incluidas, monta la misma vista en el canvas y luego ejecuta el host
web. El shell de JavaScript programa los fotogramas, redimensiona el canvas y
reenvía la entrada. Un gesto del usuario puede dar el foco al canvas. Al
reemplazar una instancia embebida, llama al `destroy()` del runtime antes de
descartar su canvas o los listeners del host.

Mantén las acciones nativas de ventana en la rama de escritorio. Por ejemplo,
una vista puede exponer Reset en ambos hosts porque solo cambia estado. Un
menú del sistema nativo o el cierre de ventana pertenecen al host de
escritorio; el shell del navegador es dueño de su navegación y desmontaje
correspondientes.

Ejecuta `node tools/web/browser.mjs` tras instalar las dependencias de prueba
del navegador para ejercitar el contador WASM compilado. Comprueba el despacho
de clics, el comportamiento de fotogramas en reposo, el redimensionado, la
recuperación del renderizador y el desmontaje.

## Capacidades del navegador

| Capacidad | Responsable |
| --- | --- |
| Entrada de puntero, rueda, pellizco y teclado | Un canvas del documento conecta los listeners a través del host del navegador. Un worker offscreen recibe estos eventos de la página que transfirió el canvas. |
| Árbol de accesibilidad y composición de texto | El host del documento proyecta los controles semánticos en el DOM. Un canvas offscreen no tiene documento que pueda ser dueño de estos controles. |
| Selección de archivos | El host del documento puede abrir el selector del navegador. El puente de Zig lee bytes acotados y los llamadores de JavaScript pueden leer el archivo seleccionado de forma incremental. Una selección del selector no proporciona una ruta nativa del sistema de archivos. |
| Portapapeles, arrastre de archivos externos y persistencia | El editor semántico gestiona los eventos de portapapeles de los campos de texto. El acceso general al portapapeles, el arrastre de archivos externos y la persistencia de la aplicación pertenecen a la página que embebe; [capabilities.js](../src/web/capabilities.js) proporciona helpers opt-in explícitos (`bindFileDrop`, `createClipboard`, `createStorage`) que imponen límites de tamaño/cuota y comprobaciones de gesto del usuario sin tocar rutas del sistema de archivos. |

Los fixtures del navegador ejercitan por separado los hosts de página y de worker:
- `node tools/web/browser.mjs`: renderizado del contador, comportamiento de fotogramas en reposo, redimensionado, pérdida de dispositivo y ciclo de vida del canvas del Worker.
- `node tools/web/picker_browser.mjs`: composición IME de `collection-picker`, semántica ARIA de listbox/combobox, portapapeles del editor con ámbito y selector de archivos acotado (`WebGPU` + `Canvas 2D`).
- `node tools/web/capabilities_browser.mjs`: [capabilities_probe.zig](../tools/web/capabilities_probe.zig) verificando `bindFileDrop` acotado, `createClipboard` condicionado a gesto, `createStorage` con comprobación de cuota entre recargas y no-propiedad desde el Worker (`WebGPU` + `Canvas 2D`). Pasar entrada de puntero en un worker no establece que sea dueño de un destino de teclado del DOM, de la composición de texto, del portapapeles, del almacenamiento ni de un diálogo de archivos.
