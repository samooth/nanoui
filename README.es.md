[English](README.md)

<p align="center">
  <img src="docs/images/nano-transparent.png" alt="Nano, el ratón de campo artesano de nanoui, con una chaqueta azul de taller y una ventana de app en miniatura en las manos" width="280">
</p>

<h1 align="center">nanoui</h1>

<p align="center">Apps de escritorio y móviles en Zig, con UI nativa dibujada en la GPU o un frontend web.</p>

<p align="center"><sub>Conoce a Nano. <a href="docs/images/nano-transparent.png">PNG transparente</a> · <a href="docs/images/nano-paper.png">Ilustración original en papel</a></sub></p>

<p align="center">¿Quieres verlo en uso? <a href="https://github.com/justrach/nanoterm"><strong>nanoterm</strong></a> es un terminal con un agente de código, <a href="https://github.com/justrach/nanomon"><strong>nanomon</strong></a> un monitor de actividad, <a href="https://github.com/justrach/nanostudio"><strong>nanostudio</strong></a> un grabador de pantalla, <a href="https://github.com/justrach/nanofly"><strong>nanofly</strong></a> un rastreador de vuelos en vivo, <a href="https://github.com/gstohl/nanomail"><strong>nanomail</strong></a> un cliente de correo JMAP, <a href="https://github.com/justrach/nanolight"><strong>nanolight</strong></a> un lanzador multiplataforma, <a href="https://github.com/justrach/nanodocs"><strong>nanodocs</strong></a> un estudio de Markdown y HTML con estante para agentes, <a href="apps/nanobrowser"><strong>nanobrowser</strong></a> un motor de navegador en Zig, y <a href="apps/nanocua"><strong>nanocua</strong></a> una app MCP de computer use.</p>

<p align="center">
  <img alt="macOS · iOS · Android · Linux · Windows" src="https://img.shields.io/badge/macOS%20·%20iOS%20·%20Android%20·%20Linux%20·%20Windows-555">
  <img alt="Apps de unos 0.7 MB" src="https://img.shields.io/badge/apps-~0.7%20MB-44cc11">
  <img alt="Una dependencia, el http-zig del propio autor, solo en Linux y Windows" src="https://img.shields.io/badge/dependencies-1%20(own)-44cc11">
  <img alt="Hecho en Zig 0.17" src="https://img.shields.io/badge/built%20in-Zig%200.17-f7a41d?logo=zig&logoColor=white">
  <img alt="MIT" src="https://img.shields.io/badge/license-MIT-blue">
  <a href="https://discord.gg/EmTpv7rmTA"><img alt="Discord" src="https://img.shields.io/badge/Discord-nanoui-5865F2?logo=discord&logoColor=white"></a>
</p>

<p align="center">
  <a href="#empezar">Empezar</a> ·
  <a href="#ui-nativa">UI nativa</a> ·
  <a href="#páginas-web">Páginas web</a> ·
  <a href="#probar-sin-ventana">Testing</a> ·
  <a href="#plataformas">Plataformas</a> ·
  <a href="#apps">Apps</a> ·
  <a href="#rendimiento">Rendimiento</a> ·
  <a href="#créditos">Créditos</a> ·
  <a href="https://discord.gg/EmTpv7rmTA">Discord</a>
</p>

<p align="center">
  <img src="docs/images/nanomon-window.png" alt="nanomon, hecho con nanoui: la vista general en Codegraff Light, con gráficos de celdas de CPU, memoria, GPU, disco y red" width="760">
</p>

Cada ventana muestra uno de dos tipos de interfaz:

- **UI nativa**, escrita solo en Zig y dibujada por nanoui: sin HTML, sin
  JavaScript, sin webview. Tiene layout flexbox, texto en un atlas de glifos,
  animaciones y vistas que puedes testear sin ventana. En macOS e iOS dibuja
  con Metal y CoreText, en una sola draw call instanciada por frame; en Linux y
  Android con OpenGL (o su renderizador de CPU); en Windows con Direct3D 11.
- **Una página web** en la webview del sistema (WKWebView en macOS e iOS,
  WebView2 en Windows, WebKitGTK en Linux). El frontend llama a Zig a través
  de un cliente JavaScript generado desde tus tipos de Zig, con
  declaraciones TypeScript.

Las apps son un único binario. Nada hace polling, así que una app inactiva no consume CPU.

## Empezar

```sh
git clone --recursive https://github.com/justrach/nanoui
cd nanoui
zig build run-gallery    # the native UI tour
zig build run-hello      # the webview example
zig build test           # unit and widget tests
```

Necesitas Zig 0.17.0, más el SDK de macOS en un Mac (Xcode o las Command Line
Tools). Las apps de Linux necesitan GTK 3, y WebKitGTK para páginas web, solo en tiempo de ejecución.

`--recursive` también descarga las apps, que viven en sus propios repositorios
como submódulos bajo `apps/`. Para descargarlas después de un clon normal,
ejecuta `git submodule update --init`.

### Una app nueva: `nui`

`nui` crea, compila de forma cruzada y verifica apps nanoui sin abrir una
ventana, tanto para personas como para agentes de código. Todos los comandos
admiten `--json`; consulta [docs/cli.md](docs/es/cli.md).

```sh
sh tools/install-nui.sh --from-source   # or `zig build nui` into zig-out/bin
nui start my-app                        # templates: `--template native | kit | page`
cd my-app
nui check --lines                       # zig fmt --check, <= 600 lines/file, build & tests
nui build --target linux --release      # also windows, ios-sim, android, web
nui snapshot --out shot.png --script "click:Increment"   # offscreen PNG, no window
nui run                                 # open the app's window
nui doctor                              # Zig 0.17, GTK 4/3, iOS/Android toolchains
```

`nui start` fija nanoui en el release con el que vino `nui` (`--nanoui REF`
para otro, `--local PATH` para un checkout local). Para añadir nanoui a mano en su lugar:

```sh
zig fetch --save git+https://github.com/justrach/nanoui#v0.15.0
```

Los releases se etiquetan `vMAJOR.MINOR.PATCH`, igual que los de mygo, y cada
uno se lista en [Releases](https://github.com/justrach/nanoui/releases) con lo
que cambió. Mientras nanoui esté en 0.x, un release minor puede cambiar la API;
uno patch no.

## UI nativa

```zig
const Counter = struct {
    n: i64 = 0,

    fn view(s: *Counter, c: *ui.Context) void {
        const col = ui.div(c).column().sizeFull().center().gap(16);
        defer col.end();
        ui.textf(c, .{ .size = 56, .weight = .bold }, "{d}", .{s.n});
        if (ui.button(c, "Increment", .{ .variant = .primary }).clicked) s.n += 1;
    }
};

pub fn main(init: std.process.Init) !void {
    const app = try nanoui.App.create(init, .{ .name = "Counter" });
    defer app.destroy();
    var state: Counter = .{};
    _ = try app.newWindow(.{ .title = "Counter", .content = .{ .view = .init(&state, Counter.view) } });
    try app.run();
}
```

<p align="center">
  <img src="docs/images/gallery-dark.png" alt="La gallery de nanoui: botones, toggles, sliders y un campo de texto, dibujados por nanoui" width="640">
  <br><sub>La gallery de ejemplo, <code>zig build run-gallery</code>.</sub>
</p>

Las vistas son de modo inmediato: una función de tu estado, ejecutada en cada
evento. Los widgets responden con el layout del frame anterior. Cuando una
interacción cambia el estado, el frame se construye de nuevo antes de
dibujarse, así que la pantalla nunca va por detrás del estado.

<details>
<summary>Qué hay en el toolkit</summary>

- **Layout:** filas, columnas, tarjetas y scroll views, con grow, shrink,
  posicionamiento absoluto y tamaños máximos de flexbox.
- **Elementos:** cadenas de métodos al estilo GPUI, como
  `ui.div(c).row().gap(8).bg(...)`.
- **Listas:** una lista virtualizada (`ui.list`) que solo construye las filas visibles.
- **Texto:** ajuste de línea, monoespaciado, pesos, spans enriquecidos y texto
  seleccionable. Las líneas largas pueden truncarse con puntos suspensivos o
  desvanecerse (`.truncate`). Las fuentes incluidas pueden registrarse por
  familia (`ui.registerFont`). Las vistas pueden fijar familias de respaldo
  con `View.withFontDefaults`. Los temas y estilos de texto pueden sobrescribirlas.
- **Controles:** botones, checkboxes, toggles, sliders, barras de progreso,
  controles segmentados, badges y campos de texto (IME en macOS, iOS y Linux).
- **Imágenes:** se decodifican una vez y se empaquetan en un atlas.
- **SVG:** iconos y marcas desde archivos SVG (`ui.svg`), dibujados por nanoui
  a la densidad de la pantalla en todas las plataformas y tintados para seguir
  el tema: paths, formas, rellenos, trazos, transformaciones y estilos heredados.
- **Aspecto:** temas claro y oscuro que siguen al sistema, animaciones
  suavizadas, sombras gaussianas y Liquid Glass.
- **Puntero:** hover que sigue a los ancestros como el `:hover` de CSS, dobles
  clics, y seguimiento del puntero para gráficos (`c.wants_moves`).

</details>

### Liquid Glass

`.glass(.{})` llena una caja con Liquid Glass, el material de macOS 26 en
adelante, en lugar de un fondo. Lo que se pintó debajo de la caja se ve a
través: escarchado, curvado cerca de sus bordes como a través del borde de una
lente, e iluminado a lo largo de un borde finísimo. Eso incluye el contenido que
hace scroll bajo una barra de herramientas colocada encima con `absolute()`.

```zig
const bar = ui.div(c).absolute().offset(20, 20).w(420).h(56).row().itemsCenter().px(16).rounded(28).glass(.{});
defer bar.end();
ui.text(c, "On glass", .{ .weight = .semibold });
ui.spacer(c);
// A prominent button: glass tinted with the accent.
const tap = ui.div(c).px(16).py(8).rounded(16).glass(.{ .tint = th.accent }).control();
defer tap.end();
ui.text(c, "Tap", .{ .color = th.accent_text });
```

El vidrio normal escarcha y aclara lo que se ve a través, o lo oscurece en modo
oscuro, para que el texto encima se lea sobre cualquier cosa. `.style = .clear`
apenas lo escarcha, para vidrio sobre fotos y vídeo. nanoui dibuja el vidrio él
mismo, siguiendo el plugin de glass de mygo y sus mediciones de
`NSGlassEffectView` de AppKit. Cada panel promedia y desenfoca lo que hay debajo,
luego lo sombrea en la GPU, y el renderizador de CPU calcula los mismos píxeles.
Se ve igual en Linux y Windows, y un test comprueba que los dos renderizadores coinciden.

`.glass(.{ .style = .sidebar })` añade desenfoque progresivo arriba y abajo y un
reflejo sutil del contenido a su derecha. Pinta primero el contenido,
extendiéndolo bajo el sidebar, y luego superpón el panel y sus controles.
`blur` fija el desenfoque máximo (8 puntos), `edge_blur` su distancia de
desvanecimiento (64 puntos; 0 para desenfoque uniforme), y `reflection` su
intensidad (0–1, por defecto 0.16; 0 lo desactiva). La página Glass de la Gallery lo demuestra.

<p align="center">
  <img src="docs/images/gallery-glass.png" alt="Una barra de herramientas de Liquid Glass sobre tarjetas de colores, con un botón tintado y un panel de vidrio claro" width="640">
  <br><sub>La página Glass de la gallery.</sub>
</p>

### Movimiento

`ui.motion` anima cajas como lo hace gpui-motion: en cada frame dices dónde
debería estar una caja, y motion la lleva hasta allí.

- **Transiciones:** un spring, o un tween con una curva de easing.
- **Interrumpible:** un destino que cambia a mitad se toma desde donde está la
  caja, y un spring conserva su velocidad.
- **Presencia:** las cajas entran desde `initial`, y salen hacia `exit` antes
  de eliminarse.
- **Gestos:** `hover` y `press` también son destinos.
- **Listas:** los elementos pueden escalonarse.
- **Animación de layout:** las cajas que el layout mueve planean hasta su nueva posición.
- **Elementos compartidos:** cajas que comparten una clave planean entre padres (`share`).
- **Arrastrar y snap:** una caja sigue al puntero y luego salta con spring a un punto; [haptics](docs/es/haptics.md) hace clic al aterrizar.
- **Valores ligados al scroll:** el progreso de un scroller impulsa otro número.
- **Texto animado:** letras o palabras entran, escalonadas.
- **Keyframes:** se repiten en bucle, o van y vuelven.

Motion guarda su estado en el contexto del frame, por caja, así que no hay
objetos que mantener. Solo dibuja frames mientras algo se mueve, y salta
directo al final cuando el sistema pide movimiento reducido.

```zig
const f = ui.motion.frame(c, .{
    .target = .{ .width = if (open) 320 else 180, .background = if (open) th.accent else th.surface },
    .initial = .{ .y = 12, .opacity = 0 },
    .press = .{ .scale = 0.96 },
    .transition = .{ .spring = ui.motion.Spring.bouncy },
});
const card = ui.div(c).p(16).control().motion(f);
defer card.end();
if (card.clicked()) open = !open;

// A toast that comes and goes: drawn while it shows, and while it leaves.
if (ui.motion.present(c, "toast", saved, .{ .initial = .{ .y = 24, .opacity = 0 }, .exit = .{ .opacity = 0 } })) |t| {
    const toast = ui.div(c).px(16).py(12).rounded(12).bg(th.text).motion(t);
    defer toast.end();
    ui.text(c, "Saved", .{ .color = th.background });
}
```

<p align="center">
  <img src="docs/images/gallery-motion.png" alt="La página Motion de la gallery: una tarjeta, un contador, una lista escalonada, easings y un toast" width="640">
  <br><sub>La página Motion de la gallery.</sub>
</p>

### Kit

`nanoui.kit` es un conjunto de componentes inspirados en GPUI Kit, dibujados
por nanoui y movidos por `ui.motion`:

- **Botones** en sus variantes (primary, danger, ghost, outline, link, …) y
  tamaños, con iconos, loading y tooltips.
- **Display:** tags, badges, avatares y pilas de ellos, alerts, skeletons,
  spinners, barras y anillos de progreso, y [filas de timeline](docs/es/kit-timeline.md)
  con un raíl decorativo junto a contenido nativo normal.
- **Overlays:** tooltips, popovers, menús, diálogos, sheets y toasts. Se abren
  en capas sobre la página, van donde caben, y se cierran con Escape o un clic
  fuera.
- **Navegación:** tabs cuyo marcador se desliza, breadcrumbs, paginación, y
  acordeones que se abren a la altura de su contenido.
- **Formularios:** grupos de radio, selects por los que puedes moverte con las
  flechas, inputs numéricos, y campos con etiqueta, hints y errores.

```zig
const kit = nanoui.kit;

if (kit.button(c, "Delete", .{ .variant = .danger, .icon = "trash" }).clicked) confirm = true;
if (kit.dialog(c, "confirm", &confirm, .{ .title = "Delete project?", .ok = "Delete", .ok_variant = .danger })) |d| {
    ui.text(c, "Its files and history go too.", .{});
    if (d.end() == .ok) toaster.push(.{ .status = .danger, .title = "Deleted" });
}
_ = kit.tabs(c, &.{ "Overview", "Activity", "Settings" }, &tab, .{ .variant = .segmented });
toaster.view(c); // last: toasts over everything
```

Los overlays se componen de dos propiedades nuevas de caja: `layer` dibuja una
caja por encima de la página y sin recortar, y `fixed` la coloca desde la
esquina de la ventana. `Context.state` guarda el estado pequeño de un widget
entre frames.

<p align="center">
  <img src="docs/images/gallery-kit.png" alt="La página Kit de la gallery: botones en todas sus variantes y tamaños, tags, avatares, alerts, progreso" width="640">
  <br><sub>La página Kit de la gallery.</sub>
</p>

## Páginas web

```zig
const Greeter = struct {
    pub const nanoui_params = .{ .greet = .{"name"} };

    pub fn greet(_: *Greeter, call: *nanoui.Call, name: []const u8) ![]const u8 {
        return std.fmt.allocPrint(call.arena, "Hello, {s}!", .{name});
    }
};

const Tick = nanoui.Event("tick", struct { uptime: u64 });

// in main:
try app.bind(&greeter);
try app.registerEvent(Tick);
_ = try app.newWindow(.{ .title = "Hello", .content = .{ .page = .{ .url = "/", .assets = &assets } } });
```

```js
import { Greeter, onTick } from "/nanoui.js"; // generated, served by the app

document.body.textContent = await Greeter.greet("Ada");
onTick(({ uptime }) => console.log(uptime));
```

`zig build gen` escribe `nanoui.d.ts`:

```ts
export declare const Greeter: { greet(name: string): Promise<string> };
export declare function onTick(listener: (payload: TickPayload) => void): () => void;
```

Los métodos pueden devolver uniones de error; un error rechaza la promesa de la
página con el nombre del error. Los assets se sirven desde el esquema
`nanoui://localhost/`. Los elementos con estilo `--app-region: drag` mueven ventanas sin marco.

[Opciones de arranque del runtime de macOS](docs/es/macos-runtime.md) · [Una vista en escritorio y en el navegador](docs/es/shared-view-hosts.md)

## Probar sin ventana

```zig
var t: ui.Tester = undefined;
try t.init(gpa, .init(&state, Counter.view), .{});
defer t.deinit();
try t.clickText("Increment");
try std.testing.expect(t.hasText("1"));
try t.screenshot("/tmp/counter.png"); // rendered offscreen by the Metal renderer
```

Las apps reales también se ejecutan sin ventana:

```sh
zig-out/bin/gallery --nanoui-snapshot=shot.png --nanoui-script="click:Tasks;type:Hi;key:enter"
zig-out/bin/hello --nanoui-eval='nanoui.call("Greeter.greet","Ada").then(v => { nanoui.log(v); nanoui.window.close() })'
```

Usa `--nanoui-eval-visible=JS` cuando un fixture de página de escritorio
necesite la presentación normal de la ventana. Los flags explícitos
`--nanoui-hidden`, de snapshot y de generación siguen ocultándola.

`--nanoui-wait=SECONDS` ejecuta primero el bucle de eventos, dibujando la vista
mientras avanza, para que lo que una app carga mientras dibuja (imágenes, los
tiles de un mapa, respuestas) ya esté en el snapshot.

## Plataformas

Cada plataforma, y lo que necesita: [docs/platforms.md](docs/es/platforms.md).

## Apps

Las apps construidas sobre nanoui: [docs/apps.md](docs/es/apps.md).

## Rendimiento

El rendimiento se mide sin ventana con [`hillclimb/`](hillclimb/README.md): las mismas escenas renderizadas a través de los frames propios de cada framework y del renderizador Metal offscreen en un Apple M3 Ultra (medianas por frame en ms; menos es mejor).

| escena | CPU por frame nanoui | CPU por frame mygo | GPU nanoui | GPU mygo |
|---|---:|---:|---:|---:|
| cajas (600 cajas con sombra) | 0.061 | 0.301 | 0.140 | 1.616 |
| texto (300 etiquetas cambiantes) | 0.108 | 0.418 | 0.065 | 0.056 |
| scroll (columna de 1000 filas) | 0.315 | 2.076 | 0.055 | 0.122 |
| lista (lista virtual de 100 000 filas) | 0.060 | 0.367 | 0.046 | 0.045 |
| dashboard (12 tarjetas) | 0.015 | 0.087 | 0.098 | 0.295 |

Los binarios de release pesan unos 0.7 MB en nanoui y 11.8 MB en mygo. El IPC (5000 llamadas secuenciales de la página al código nativo) tardó 493 ms con nanoui y 528 ms con mygo.

Las mediciones multiplataforma de `v0.14.7` (macOS, iOS, iPadOS, CPU/Android y Linux) y el trabajo próximo están en [docs/benchmarks.md](docs/es/benchmarks.md) y [docs/roadmap.md](docs/es/roadmap.md).

### Tiempos de compilación

Una app de contador cada uno, con las cachés de compilación vacías, en el mismo M3 Ultra (`sh tools/buildperf.sh` lo mide de nuevo: el `examples/counter-native` de mygo con Go 1.27.1, el de nanoui desde `nui start` con Zig 0.17.0; las descargas de red no se cronometran):

| | mygo | nanoui |
|---|---:|---:|
| compilación en frío | 4.4 s | 6.3 s (una segunda app, con la caché global de Zig caliente: 4.8 s) |
| recompilación sin cambios | 0.28 s | 0.12 s |
| recompilación tras editar una línea | 0.55 s | 0.56 s |
| caché de compilación en disco | 182 MB | 97 MB |
| programa | 14 MB | 4 MB Debug, 0.7 MB ReleaseFast (11 s), 0.4 MB ReleaseSmall (6.7 s) |

`build.zig` compila el runtime no genérico de nanoui (`src/rt.zig`: renderizador, shaping de texto, layout, pintado, backend de plataforma) una vez en `libnanoui-rt.a`, así que editar la app solo recompila la diminuta raíz de la app y reenlaza en ~0.56 s.

## Desarrollo

Activa la comprobación local de formato y de límite de líneas con `sh tools/install-hooks.sh`.
Los hooks comprueban snapshots preparados/enviados sin volver a prepararlos; consulta [Hooks de Git](docs/es/git-hooks.md).

```sh
zig build lines                                                       # the 600-line limit, enforced
zig build test-bin -Dtarget=aarch64-linux-gnu --prefix zig-out/linux  # Linux tests, for the container
cd lean-proofs && lake build && lake exe nanoui-spec-report           # Lean 4 formal proofs (lifecycle, resize, scroll, build split)
cd hillclimb && zig build run -- --label "change"                     # benchmarks against mygo and history
sh tools/version.sh 0.2.1                                             # set the version for a release
```

Para publicar un release, fija la versión, haz commit y sube su tag (`git tag v0.2.1 && git push origin v0.2.1`). El workflow de release comprueba que el tag coincide con `build.zig.zon`, ejecuta los tests y abre el release de GitHub. Las reglas para trabajar aquí, a mano o con un agente, están en [AGENTS.md](AGENTS.md).

nanoui es un subconjunto de lo que ofrecen los frameworks completos. Las páginas funcionan en macOS, Windows y Linux por ahora, la accesibilidad solo está en iOS y en los controles nativos de macOS, todavía no hay notificaciones, canales ni plugins, y el empaquetado es solo para iOS y Android. Las apps se actualizan solas desde los releases de GitHub en macOS, incluso reiniciándose sin verse (`nanoui.Updater`). Los métodos enlazados se ejecutan en el hilo principal.

## Licencia

nanoui está bajo la [licencia MIT](LICENSE). El material de mygo (MIT),
GPUI (Apache 2.0), gpui-motion (MIT) y GPUI Kit (Apache 2.0) conserva sus
propios avisos; consulta los [avisos de terceros](THIRD_PARTY_NOTICES.md).
`apps/nanocua` conserva la licencia de CodeGraff, no MIT.

## Créditos

nanoui se apoya en estos proyectos:

- **[mygo](https://github.com/egoist/mygo)** de [egoist](https://github.com/egoist):
  nanoui empezó como un port de su núcleo a Zig, y conserva su arquitectura. Es
  decir:
  - el runtime de Objective-C llamado directamente, con clases en runtime para
    delegates;
  - un outbox por lotes (una evaluación por vuelta del bucle principal), eventos retenidos;
  - un cliente tipado y generado, y UI nativa dibujada por el framework;
  - Liquid Glass dibujado por sus propios renderizadores, portado del plugin de glass de mygo.
- **[GPUI](https://github.com/zed-industries/zed/tree/main/crates/gpui)** de
  [Zed Industries](https://zed.dev). De GPUI, nanoui toma:
  - elementos estilizados con cadenas de métodos, y la `uniform_list` virtualizada;
  - layouts cacheados entre frames, con glifos rasterizados una vez en un atlas;
  - sombras gaussianas;
  - su idea general de una UI nativa rápida dibujada en GPU.
- **[gpui-motion](https://github.com/1bye/gpui-motion)** de
  [1keep](https://github.com/1bye): `ui.motion` sigue su modelo y API. Eso
  cubre destinos interrumpibles, presencia, keyframes, stagger, animación de
  layout, sus springs exactos y sus curvas de easing.
- **[GPUI Kit](https://github.com/longbridge/gpui-component)** de [Longbridge](https://github.com/longbridge): `nanoui.kit` sigue sus componentes, sus variantes y sus nombres.
<p align="center"><sub>Hecho en Zig 0.17 · <a href="https://discord.gg/EmTpv7rmTA">Discord</a> · <a href="AGENTS.md">AGENTS.md</a> · <a href="docs/es/benchmarks.md">benchmarks</a> · <a href="docs/es/roadmap.md">hoja de ruta</a> · <a href="LICENSE">MIT</a> · <a href="THIRD_PARTY_NOTICES.md">avisos de terceros</a></sub></p>

El experimental [objetivo canvas WebGPU](tools/web/README.md) compila para wasm32-wasi.
