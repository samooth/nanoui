[English](README.md)

# nanobrowser

Un navegador web sobre [nanoui](../../README.md), con motor propio: ni WebKit, ni
Blink, ni Gecko, y nada de C. Su parser HTML, la cascada CSS, el layout, la lista de
dibujo y el motor de JavaScript están escritos en Zig, y se ve como
[browse](https://github.com/justrach/browse): las pestañas y la página son toda la
ventana.

```sh
cd apps/nanobrowser
zig build -Doptimize=ReleaseFast
zig-out/bin/nanobrowser https://en.wikipedia.org/wiki/Bird

# Sin ventana, como lo usan los tests y los agentes:
zig-out/bin/nanobrowser --nanoui-snapshot=/tmp/bird.png --nanoui-wait=8 https://en.wikipedia.org/wiki/Bird

zig build test                     # la app, los motores, los bindings web
zig test src/js/tests.zig          # los tests del motor de JavaScript (desde esta carpeta)
NANOBROWSER_LOG=1 zig-out/bin/...  # la consola de la página en stderr
```

| Tecla | |
|---|---|
| ⌘L | Ir a algún sitio: una dirección va allí, cualquier otra cosa se busca con el motor elegido en el campo (Google, DuckDuckGo o Brave) |
| ⌘K | Buscar una pestaña |
| ⌘S | Ocultar las pestañas |
| ⌘D | Dos páginas lado a lado; ⇧⌘D duplica la pestaña |
| ⌘T, ⌘W, ⇧⌘T | Pestaña nueva, cerrarla, recuperarla |
| ⇧⌘W | Cerrar la ventana |
| ⌘[, ⌘], ⌘R | Atrás, adelante, recargar |
| ⌘F, ⌘G, ⇧⌘G | Buscar en la página |

## Qué es

Ejecuta aplicaciones JavaScript, no toda la web: las apps de React y Vue arrancan,
toman clics y teclado, y se actualizan. No es un navegador para fiarse de él con una
cuenta bancaria.

- **Todavía no es seguro para sitios hostiles.** Nada está en sandbox: los scripts,
  parsers y decodificadores de una página comparten un proceso con todo lo demás, en
  un lenguaje sin seguridad de memoria. Las respuestas CORS se comprueban al leerlas,
  y una petición cross-origin que no es simple se consulta antes (un preflight); CSP
  se aplica a lo que carga el navegador (scripts, estilos, imágenes, fuentes,
  conexiones, frames, workers, `<base>` y destinos de formularios), las violaciones se
  reportan donde la política lo dice, y `'strict-dynamic'` confía en lo que crea un
  script de confianza; la integridad de subrecursos se comprueba en scripts y hojas de
  estilo, no en scripts de módulo. Los shaders WebGL llegan al driver OpenGL sin
  validación de ANGLE; el limitado traductor WGSL-a-Metal no es un validador WebGPU
  completo.
- **Se guarda poco.** `localStorage` y el historial viven lo que el proceso. En los
  sistemas de Apple el cliente HTTP del sistema también guarda cookies y una caché
  propia en disco, así que un sitio puede recordar lo que decidió sobre este
  navegador entre ejecuciones.
- **El soporte de muros anti-bot es incompleto.** La demo de reCAPTCHA ya carga su
  desafío de imágenes tras marcar la casilla en tests de ventana oculta, incluidas las
  peticiones del frame del desafío y de recarga. La enumeración de propiedades entre
  frames conserva las no enumerables en vez de corromper el prototipo del iframe del
  desafío. Las transiciones CSS de los iframes también avanzan y piden frames: una
  regresión de píxeles comprueba que las casillas atenuadas se vuelven visibles tras
  reemplazar la imagen, y luego vuelven a reposo. Completar un desafío y la aceptación
  en la página de bloqueo de búsqueda de Google siguen sin verificar. Turnstile aún se
  para en sus scripts.
- **Dice que es Chrome.** El user agent es la cadena de Chrome, con la versión en
  `chrome_major` (`src/page.zig`) y ningún nombre nuestro, así que los sitios no
  pueden distinguirlo por ahí, y hay que subirla a medida que Chrome avanza. No pasa
  los muros de arriba: Google paró a este navegador con y sin nuestro nombre, y
  también a Chromium headless.
- **Las sugerencias salen de la máquina.** Lo que se escribe en el campo de dirección
  va al motor elegido mientras se escribe, en cuanto deja de parecer una dirección.
  Una dirección nunca se envía.
- **Lento en sitios grandes.** Sin JIT, y un script que inserta reglas CSS reestiliza
  la página entera. Una página pesada como GitHub tarda muchos segundos en asentarse.

En macOS, los canvas pueden dibujar con implementaciones acotadas y offscreen de
[WebGL 1/2](src/gl/README.md) y [WebGPU](src/gpu/SUBSET.md). Ejecutan shaders reales y
exponen la lectura de resultados, no las APIs completas ni su conformidad; las
plataformas sin soporte no devuelven contexto GPU. WebGPU incluye una pequeña
gramática WGSL, buffers de cómputo y almacenamiento, y dibujo de triángulos. Ambas
implementaciones corren de forma síncrona y pueden bloquear el hilo de la UI.

Ausentes: `WebSocket`, service workers, `indexedDB`, WebRTC, vídeo y audio, dibujo en
canvas 2D (los contextos 2D existen y no dibujan nada), WebP y AVIF fuera de los
sistemas de Apple, `contenteditable`, texto bidireccional y escrituras complejas fuera
de los sistemas de Apple.

Un `Worker` corre en el hilo de la UI, un turno cada vez entre los de su página: los
scripts ven lo que esperan de uno, pero un cálculo largo ahí deja la ventana parada.
`importScripts` solo encuentra lo que el script del worker nombra literalmente.

## Comparación con Chromium

`node tools/compare.mjs --out DIR URL...` dibuja cada página aquí y en Chromium
headless al mismo tamaño y con el mismo user agent, y escribe una imagen lado a lado
y un informe de las cajas que difieren mientras su padre no. `NANOBROWSER_DUMP`,
`NANOBROWSER_EVAL` y `NANOBROWSER_LOG` son lo que lee, y funcionan solos.

## Paridad con Ladybird

`tools/parity/` ejecuta lo que publica Ladybird, en las mismas revisiones, y
`report.py` pone los resultados junto a los suyos test a test. `zig build
test262-host` es el motor solo para tc39/test262 (`test262.mjs`). `wpt_container.sh`
ejecuta los tests de testharness de WPT en un contenedor Linux a través de una
ventana oculta (`wpt_run.py`), y `reftest.py` una muestra de sus reftests y
crashtests, más a lo bruto que wptrunner. No hay WebDriver, así que los tests que
necesitan entrada simulada no pueden pasar.

| Suite | nanobrowser | Ladybird |
|---|---:|---:|
| test262 | 72.4% | 98.8% |
| Submétricas WPT | 13.9% | 96.3% |
| Submétricas WPT, sin encoding, wasm y crypto | 38.3% | 90.1% |

## Cómo está organizado

```
src/html/    el tokenizador y la construcción del árbol de WHATWG, codificaciones
src/css/     selectores, la cascada, cada propiedad, var() y calc()
src/layout/  bloque, inline, float, flex, grid, tabla, posicionados
src/paint/   la lista de dibujo, dibujada con las cajas de nanoui; controles de formulario
src/js/      el motor de JavaScript: parser, VM de bytecode, GC, built-ins, RegExp (js.zig es su API)
src/web/     el DOM y las APIs web que ven los scripts, el bucle de eventos, la carga de scripts
src/gl/      contextos CGL offscreen, traducción GLSL y validación de dibujo WebGL
src/gpu/     recursos y comandos de Metal, y el compilador acotado WGSL-a-Metal
src/shell/   las pestañas, el campo, el buscador
src/page*.zig, loader.zig   un documento: fetching, frames, entrada
```

Lo que le da el framework: ventanas, texto, los renderers GPU y CPU, HTTP e imágenes.
