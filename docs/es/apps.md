[English](../apps.md)

# Apps

## [nanoterm](https://github.com/justrach/nanoterm) y [nanomon](https://github.com/justrach/nanomon)

<p align="center">
  <a href="https://github.com/justrach/nanoterm"><img src="../images/nanoterm-light.png" width="48%" alt="nanoterm: la respuesta de un agente con un visual nativo"></a>
  <a href="https://github.com/justrach/nanomon"><img src="../images/nanomon-dark.png" width="48%" alt="nanomon: la vista general con las sugerencias de graff"></a>
</p>

- **[nanoterm](https://github.com/justrach/nanoterm):** un terminal de bloques, al estilo de Warp, con un agente de código (graff o Claude Code) sobre ACP. Tiene visuales nativos, un lanzador con ⌘P, y sesiones SSH en las que el agente trabaja en el host remoto.
- **[nanomon](https://github.com/justrach/nanomon):** un monitor de actividad en colores Codegraff, con gráficos de celdas de CPU, memoria, GPU, disco y red. Puedes cerrar varios procesos a la vez, y una burbuja de graff sugiere qué cerrar.

## [nanostudio](https://github.com/justrach/nanostudio) y [nanofly](https://github.com/justrach/nanofly)

<p align="center">
  <a href="https://github.com/justrach/nanostudio"><img src="../images/nanostudio-dark.png" width="58%" alt="nanostudio: el editor con un zoom en la timeline"></a>
  <a href="https://github.com/justrach/nanofly"><img src="../images/nanofly.png" width="32%" alt="nanofly: Singapur a San Francisco sobre el Pacífico, con el radar del tiempo, y la tarjeta del vuelo en un panel de vidrio"></a>
</p>

- **[nanostudio](https://github.com/justrach/nanostudio):** un grabador y editor de pantalla. Graba una pantalla o una ventana con su sonido, y luego hace zoom donde hiciste clic. Puedes recortar, acelerar y adornar la toma, y exportarla. Cada frame, de vista previa o de exportación, es una vista de nanoui.
- **[nanofly](https://github.com/justrach/nanofly):** vuelos en vivo, en un mapa, para iPhone (y el Mac), al estilo de Flighty. Encuentra la ruta de un vuelo, la sigue con datos ADS-B abiertos, y dice cuándo aterriza con el reloj de cada aeropuerto y el tiempo allí. Su mapa, dibujado por `ui.canvas`, tiene el lado nocturno, el radar del tiempo y los aviones alrededor; puedes hacerle pinch, y su tarjeta es un panel de Liquid Glass que arrastras entre tres alturas.

## [nanomail](https://github.com/gstohl/nanomail) y [nanolight](https://github.com/justrach/nanolight)

<p align="center">
  <a href="https://github.com/gstohl/nanomail"><img src="../images/nanomail-dark.png" width="48%" alt="nanomail: un mensaje con enlaces e imagen, buzones compartidos en el sidebar"></a>
  <a href="https://github.com/justrach/nanolight"><img src="../images/nanolight.jpg" width="48%" alt="Nanolight: su panel ha encontrado Safari a partir de 'saf'"></a>
</p>

- **[nanomail](https://github.com/gstohl/nanomail):** un cliente de correo JMAP para macOS e iOS. Muestra correo enriquecido con enlaces e imágenes, cargando imágenes de la web solo cuando lo pides. El correo nuevo llega por push, y los buzones que otros comparten contigo aparecen con lo que puedes hacer en ellos. Inicia sesión con contraseña, token, u OAuth en el navegador.
- **[nanolight](https://github.com/justrach/nanolight):** un lanzador para Mac, Windows y Linux. Encuentra apps mientras escribes (también por iniciales y errores de tipografía), hace cálculo, y completa búsquedas de Google en línea, mostrando los resultados en su propio panel. Ejecuta extensiones de Raycast y comandos de script, y a una fila de distancia pregunta a Grok o busca en X.

## [nanodocs](https://github.com/justrach/nanodocs), [nanobrowser](../../apps/nanobrowser) y [nanocua](../../apps/nanocua)

<p align="center">
  <a href="https://github.com/justrach/nanodocs"><img src="../images/nanodocs-light.png" width="48%" alt="nanodocs en modo Paper: renderizando el README de nanoui de forma nativa en la GPU con cápsulas de Liquid Glass"></a>
  <a href="https://github.com/justrach/nanodocs"><img src="../images/nanodocs-dark.png" width="48%" alt="nanodocs en modo Dark: renderizando un informe HTML de un agente desde .nanoui/shelf/ con el inspector .env de Discord abierto"></a>
</p>

- **[nanodocs](https://github.com/justrach/nanodocs):** un estudio nativo de Markdown (`.md`) y HTML (`.html`) en GPU con estante de artefactos para agentes (`.nanoui/shelf/`), con cápsulas de Liquid Glass, paletas de papel cálido y obsidiana, redimensionado en vivo a 120 Hz sincronizado con transacciones, y un inspector de servidores de Discord con `.env`.
- **[nanobrowser](../../apps/nanobrowser):** un navegador web sobre nanoui con un motor propio en Zig — sin WebKit, sin Blink, sin Gecko y sin C (WHATWG HTML, cascada CSS, layout de bloque/flex/grid/tabla, display list, y una VM de JavaScript de bytecode).
- **[nanocua](../../apps/nanocua):** deja que los agentes de código vean y usen apps en tu Mac en segundo plano a través del árbol de accesibilidad y un servidor MCP, con un panel de control nativo de nanoui y un interruptor de parada (**⌃⌥⌘.**).

Descárgalas para macOS: [nanoterm](https://github.com/justrach/nanoterm/releases/latest/download/nanoterm-macos-arm64.dmg) · [nanomon](https://github.com/justrach/nanomon/releases/latest/download/nanomon-macos-arm64.dmg) · [nanostudio](https://github.com/justrach/nanostudio/releases/latest/download/nanostudio-macos-arm64.dmg) · [nanolight](https://github.com/justrach/nanolight/releases/latest/download/nanolight-macos-arm64.dmg). nanomail y nanodocs se compilan desde el código (`zig build`). Viven en `apps/` como submódulos; usa `--fork=../..` para compilar una contra un checkout local.
