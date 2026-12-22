[English](../process-isolation.md)

# Aislamiento de sitios y de procesos

Por qué: hoy un bug en el parser, el decodificador o el script de una página
puede tumbar todo el navegador, y el código de una página puede alcanzar todo
lo que alcanza el navegador. El README de nanobrowser lo dice sin rodeos: *"Not
safe for hostile sites yet. Nothing is sandboxed: a page's scripts, parsers and
decoders share one process with everything else."* Este es el plan para
cambiarlo, por fases, cada una útil por sí sola.

Alcance: nanoui (el framework: ventanas, entrada, renderizadores) y nanobrowser
(el motor: DOM, CSS, layout, JavaScript). iOS queda fuera de la parte de
procesos: una app allí no puede lanzar procesos auxiliares para su propio
motor, así que en iOS el límite es solo el sandbox de la app (ver la matriz de
plataformas).

## Lo que es cierto hoy

- Un proceso para todo: el shell (pestañas, barra de pestañas, omnibox), cada
  página de cada pestaña, cada frame y cada worker.
  `apps/nanobrowser/src/shell/browser.zig` guarda las pestañas; cada `Tab`
  (`shell/tab.zig`) guarda una `Page` (`page.zig`).
- Hilos, no procesos: HTTP es asíncrono (`src/http.zig` envía y responde en el
  hilo principal; `http_portable.zig` ejecuta una petición en un hilo propio);
  Windows tiene un hilo de vblank; Android ejecuta la app en un hilo propio
  (`src/android/activity.zig`). `posix_spawnp` aparece una vez, para arrancar
  WebKitGTK en ventanas webview (`src/linux/webkit.zig`), nunca para nuestro
  propio motor.
- Los workers no están aislados: `Worker` corre en el hilo de la UI, un turno
  cada vez, entre los de la página (README de nanobrowser).
- El único límite entre una página y el shell es `Page.Host`
  (`apps/nanobrowser/src/page.zig`): navigate, redraw, loaded, uiContext,
  viewport, urlChanged, history, retire. Cada uno de esos ya es un mensaje; hoy
  es un puntero a función.
- Nada compartido: no hay `shm_open`, `memfd` ni `mmap` en nanoui fuera de lo
  que hacen las librerías del sistema; la página dibuja en el mismo
  `ui.Context` que el shell (`page_view.zig` abre cajas en el contexto del
  navegador).
- `src/ipc.zig` es la API página↔app de la webview (servicios vinculados,
  eventos tipados), no un transporte entre procesos.

## Qué cruza el límite

El renderizador conserva: el documento, su arena, el motor CSS, el layout, la
lista de dibujo, el mundo JavaScript, los workers de esa página, y las cookies
y el almacenamiento de la página.

El proceso del navegador conserva: la ventana y su UI nativa, la barra de
pestañas y el omnibox, los modelos de pestañas e historial, la red (en el
modelo objetivo), el portapapeles, los diálogos, y cada archivo que abrió el
usuario.

Mensajes, navegador → renderizador:
- entrada: puntero, rueda, teclas, operaciones de texto, composición IME,
  redimensionado, foco, visibilidad, zoom.
- navegación: cargar esta URL (o este HTML), parar, recargar, atrás/adelante,
  buscar.
- política: las cabeceras CSP del documento, permisos, ajustes.

Mensajes, renderizador → navegador:
- peticiones de navegación (un enlace, un formulario, una redirección,
  `window.open`), cambios de título y de URL, pushes de historial.
- frames: la lista de dibujo (o píxeles), las regiones de acierto, el estado
  del campo de texto, el cursor deseado, los diálogos pedidos (`alert`,
  `confirm`, selectores de archivos).
- red: en el modelo con sandbox, cada fetch (el renderizador no tiene socket).
- ciclo de vida: crash, cuelgue, falta de memoria.

La struct `Host` ya es esta lista. La fase 0 la convierte en datos.

## La forma

```
browser process                     renderer process (one per site instance)
┌─────────────────────────┐  IPC   ┌──────────────────────────────┐
│ window, strip, omnibox  │◄──────►│ Page: DOM, CSS, layout, JS   │
│ tabs, history, session │  socket│ workers of that page         │
│ network, disk, clip    │  + shm │ no files, no sockets (P2+)   │
│ GPU compositor         │        │ seccomp / AppContainer / ... │
└─────────────────────────┘        └──────────────────────────────┘
```

Transporte: un socketpair (`std.posix.socketpair`, `SOCK_SEQPACKET`) para
mensajes pequeños, con prefijo de longitud; memoria compartida (`memfd_create`
+ `mmap` en Linux y Android, `shm_open` en macOS, secciones con nombre en
Windows) para los grandes: listas de dibujo, píxeles de imágenes, atlas de
glifos, buffers de entrada.

Dos formas de que el renderizador diga lo que dibujó, decididas por fase:
- **píxeles**: dibujar el área de la página con el rasterizador de CPU
  existente (`src/ui/raster.zig`) en un buffer compartido; el proceso del
  navegador lo presenta. Simple, funciona en todas partes, sin compartir GPU.
  Fase 1.
- **lista de dibujo**: serializar lo que abrió `page_view.zig` (cajas, tramos
  de texto, imágenes), y dejar que el proceso del navegador las construya y
  dibuje con el renderizador real. Más barato en batería, necesita una
  serialización estable y la separación del sistema de texto (shaping en el
  renderizador, glifos en el navegador). Fase 4.

La fase 1 elige píxeles a propósito: demuestra el límite con la menor
maquinaria, y el rasterizador de CPU ya coincide con el de Metal.

## Fases

### Fase 0: el límite, en un proceso

Objetivo: el shell y el motor hablan solo por mensajes, sin cambio de
comportamiento. Todavía sin fork.

Trabajo:
- Añadir `apps/nanobrowser/src/client.zig`: los tipos de mensaje de arriba,
  con payloads propios (respaldados por una arena por despacho), y una cola
  `Client` que el shell vacía en cada frame.
- Convertir `Page.Host` en esa cola: cada callback añade un mensaje en lugar
  de llamar al shell. El shell los trata donde trataba las llamadas.
- Añadir `Renderer` (`apps/nanobrowser/src/renderer.zig`) que posee las
  páginas de una pestaña (página, frames, workers) con
  `handle(Message) -> []Message` y ningún puntero al `Browser`. `Tab` guarda
  un `Renderer`.
- Serializar la salida del frame: una struct `Frame` con el rectángulo de la
  página, los elementos de la lista de dibujo abiertos, y las regiones de
  acierto (se le pueden pedir al contexto del Tester), para que el shell pueda
  dibujar una página que no construyó.

Tests: cada test existente del navegador pasa intacto (`zig build test` en
`apps/nanobrowser`); nuevos tests unitarios para el ida y vuelta de cada
mensaje y para el orden de la cola; un test de que la navegación de una página
nunca llama al shell directamente.

Salida: `Renderer` no tiene referencia a `Browser` y la suite pasa.

### Fase 1: un proceso renderizador

Objetivo: el motor de una pestaña corre en un proceso hijo; el navegador
sobrevive a su muerte.

Trabajo:
- Lanzar: `std.process.Child` con un socketpair y los argumentos del
  renderizador (un modo oculto: `nanobrowser --renderer=FD`), un hijo para la
  primera pestaña.
- Bucle: el proceso del navegador hace polling del socket en su bucle de
  eventos (los fd watches de nanoui existen en Linux, Windows, macOS); el
  renderizador corre su propio bucle en el lado del motor, con los timers de
  la página.
- Píxeles: el renderizador dibuja el área de la página con el rasterizador de
  CPU en un buffer compartido; el navegador lo dibuja como una caja de imagen
  bajo la barra. Las regiones de acierto y el estado del campo de texto viajan
  con ello.
- Aislamiento de caídas: un renderizador que recibe una señal se convierte en
  una vista "page crashed" con recarga; la barra, las otras pestañas y la app
  siguen vivas.
- Primer frame de cada pestaña: al principio un renderizador por pestaña (el
  aislamiento de sitios viene después), así que una caída cuesta una pestaña.

Tests: correr la app oculta con `--nanoui-snapshot` y comparar los píxeles de
la página con la ejecución en proceso; un test de que `kill -9` en el
renderizador muestra la vista de caída y que recargar arranca uno nuevo; los
tests del servidor loopback (fetch, cookies) corren a través del renderizador.

Salida: toda la suite de nanobrowser pasa con la página en un proceso hijo;
una caída queda contenida.

### Fase 2: el sandbox

Objetivo: el renderizador puede hacer solo lo que una página necesita, y el
proceso del navegador es el único con las cosas del usuario.

Trabajo:
- La red sale del renderizador: `http.fetch` se convierte en una llamada IPC;
  la ejecuta el proceso del navegador (con las cookies de la página, la CSP
  todavía comprobada en el renderizador donde vive el documento, y otra vez
  donde se pueda).
- Los archivos salen del renderizador: el navegador lee las fuentes y las
  comparte (un archivo de fuente se mapea en solo lectura), las subidas y
  descargas pasan por él.
- Sandboxes de plataforma:
  - Linux: user namespace sin privilegios + mount namespace (sin archivos más
    que las fuentes y la shm), network namespace sin interfaces, allowlist
    `seccomp-bpf`.
  - Android: `fork` desde el hilo de la app o un proceso `:sandbox`, `seccomp`
    con el filtro del NDK, sin Java más allá de lo que el proceso necesita.
  - macOS: el sandbox de la app ya existe; un servicio XPC o un hijo forkeado
    con un perfil de sandbox más estricto, sin entitlement de red.
  - Windows: `AppContainer` (sin capacidad de red), límites de job object,
    token restringido.
- Límites: tope de espacio de direcciones, tope de tamaño de archivo, tiempo
  de CPU, número de renderizadores.

Tests: un test del renderizador de que `socket()` y `open("/etc/passwd")`
fallan (la sonda del propio sandbox, ejecutada al arrancar y registrada en el
log); una página que intenta ambas cosas y ve un error de fetch / un error de
lectura; la suite sigue pasando.

Salida: el renderizador corre bajo el sandbox en Linux (y las otras
plataformas según se vayan comprobando), con las sondas denegadas.

### Fase 3: aislamiento de sitios

Objetivo: la página de un sitio no puede leer la memoria de otro, ni siquiera
por un bug del motor.

Trabajo:
- `SiteInstance`: con clave esquema + eTLD+1 (una lista de sufijos públicos
  en el proceso del navegador), un renderizador por site instance, semántica
  process-per-site para el mismo sitio.
- Iframes de otro origen en su propio proceso (OOPIF): el documento del padre
  habla con el renderizador del hijo a través de un proxy; `postMessage` y la
  navegación pasan por el proceso del navegador; el proceso de un frame se
  elige por su URL, no por su padre.
- `BrowsingContextGroup`: qué páginas pueden hacer scripting entre sí.
- Reutilización de renderizadores, un tope (digamos 6), y reciclaje bajo
  presión de memoria.
- El shell: el título, la URL y el favicon de una pestaña ahora vienen de
  varios frames.

Tests: una página con iframes de dos orígenes loopback informa ids de proceso
distintos (un hook de test, no una API de página); una caída del iframe de otro
sitio deja vivo al padre; `window.parent` entre sitios es el proxy con las
propiedades correctas.

Salida: los frames de sitios distintos tienen procesos distintos y la suite
pasa.

### Fase 4: endurecimiento y el resto

Objetivo: la superficie de ataque restante y el coste de dibujo.

Trabajo:
- Proceso GPU (WebGL/WebGPU), un servicio de red, un proceso decodificador de
  imágenes, un servicio de fuentes: cada uno con un sandbox más pequeño que el
  del renderizador.
- Memoria compartida para la lista de dibujo y las imágenes; texto con shaping
  en el renderizador, glifos en el navegador (o un servicio de fuentes).
- Mitigaciones de la clase Spectre: el aislamiento de sitios es la base;
  bloqueo de lectura entre orígenes, filtrado tipo `CORB`, timers acotados,
  políticas `Cross-Origin-Opener` y `-Embedder` donde el motor las conozca.
- Detección de cuelgues: un renderizador que deja de responder se mata y se
  recarga.
- Fuzzing: el parser, CSS, los decodificadores y el deserializador de IPC (un
  fuzzer por mensaje), con un corpus en el repo.
- Informes de caída: una ruta local de minidumps, sin red por defecto.

Salida: la tabla de aislamiento de abajo se comprueba en cada plataforma, con
tests.

## Matriz de plataformas

| | separación de procesos | sandbox | notas |
|---|---|---|---|
| Linux | sí | user ns + seccomp | la referencia, comprobada en el contenedor |
| macOS | sí | sandbox de la app + perfil | servicio XPC o hijo forkeado |
| Windows | sí | AppContainer + job | `CreateProcess`, shm con nombre |
| Android | sí | seccomp + SELinux | el modelo de hilos de la app ya existe |
| iOS | no | solo el sandbox de la app | sin procesos hijos para un motor propio |

## Alternativas consideradas

- **Hilos con un contexto JS por pestaña**: sin límite de memoria; un bug de
  Zig en el motor sigue siendo fatal. Rechazado como límite de seguridad,
  mantenido como el modelo de hoy hasta la fase 1.
- **Un renderizador WASM dentro de un runtime WASM** (el motor compilado a
  wasm, el runtime aportando el sandbox): un límite seguro en memoria gratis,
  pero el motor necesita hilos, fuentes y la GPU, y el port sería un segundo
  motor. No rechazado para mirarlo más adelante; no es este plan.
- **Una webview**: WebKit/Chromium ya hacen todo esto, pero entonces el motor
  no es nuestro, que es el punto de nanobrowser.
- **Procesos por pestaña sin aislamiento de sitios**: útil (fase 1) pero un
  iframe de otro sitio en la misma pestaña sigue compartiendo memoria. No
  basta.

## Qué no es esto

- No es una promesa de que el motor se vuelva seguro para operar con el banco:
  el sandbox limita a qué puede llegar un bug; la corrección del propio motor
  es el resto, y el fuzzing es parte de ello.
- No mueve el proceso de UI dentro del sandbox: el proceso del navegador
  conserva los archivos del usuario y la ventana, como hacen los navegadores.
- iOS sigue en proceso: su sandbox es el límite.

## En qué punto está

- **Fase 0, hecha** (`6da2644`): `Page.Host` envía `client.Message`s (navigate,
  redraw, loaded, url changed, history); el navegador los guarda en una cola
  que copia lo que llevan, la vacía en cada frame y después de cada tarea de
  script; `Renderer` posee la página de una pestaña; `Tab` es el lado del
  navegador. Las consultas que aún vuelven (`uiContext`, `viewport`) y el
  traspaso de la página (`retire`) están nombrados en `page.zig`, para irse
  cuando el motor sea dueño de su texto y de sus páginas.
- **Fase 1, empezada** (`3d7daea`, `3fedae2`): los mensajes se codifican con un
  id de renderizador y se decodifican sin el emisor; `transport.zig` mueve
  mensajes enmarcados por un par de sockets (POSIX, close-on-exec); y el
  binario tiene un modo renderizador oculto: `--renderer-ping` lo lanza como
  hijo cuyo stdin es un extremo del par, le envía una navegación serializada y
  lee la respuesta que devuelve. El motor de la página ahora corre en el hijo,
  en un frame de nanoui offscreen (`ui.Tester`, sin ventana): una página
  `data:` se parsea, se calcula su layout y se dibuja allí, y el mensaje
  "loaded" de la propia página lleva su título de vuelta al padre. El frame
  va por memoria compartida y sigue a la ventana (un seqlock en su cabecera,
  el mapeo se conserva mientras quepa: el renderizador redimensiona la vista
  sin remapear), y el cuerpo de un formulario cruza con su navegación. La red
  del renderizador va al navegador: `fetch.zig` manda la petición por el
  canal, el proceso navegador la hace con nanoui.http (tiene la red) y la
  respuesta vuelve al callback que la pidió. Los ficheros cruzan igual
  (`files.zig`): un documento `file://` lo lee el navegador, que tiene los
  ficheros del usuario, y sus bytes vuelven en trozos que el canal puede
  llevar; las URLs `data:` se quedan en el renderizador, que las decodifica
  él mismo. Las fuentes también cruzan: el navegador manda los ficheros
  instalados que tiene, el renderizador los registra por su ruta y deja de
  mirar el disco (`font_share.zig`); en los sistemas de Apple CoreText sirve
  las fuentes y no cruza nada.
- **El sandbox, en Linux** (`sandbox.zig`): el renderizador hace unshare de un
  user namespace propio (con un mount y un network namespace que le
  pertenecen), hace chroot a una raíz vacía e instala un filtro seccomp que
  rechaza los sockets. Está limitado a 2 GiB de espacio de direcciones, 1 MiB
  escritos a un fichero y una hora de CPU (topes, no presupuestos), y el
  navegador corre seis renderizadores a la vez: más allá, el motor de una
  pestaña se queda en proceso. Un probe al arrancar comprueba que `socket()`
  y `open("/etc/passwd")` fallen y lee los límites de vuelta, registrando qué
  quedó abierto; donde no se permite `unshare` (un contenedor cerrado), el
  renderizador lo dice y corre sin sandbox en vez de no correr. El ping y sus
  páginas siguen dibujando: el canal, el frame y las fuentes están abiertos
  antes de cerrar la puerta.
- **Fase 3, empezada**: un sitio es su esquema y su dominio registrable
  (eTLD+1), con un subconjunto de la lista de sufijos públicos (`site.zig`), y
  un renderizador sirve un solo sitio: una pestaña que navega a otro sitio
  recibe un proceso nuevo, y el viejo, con la página del sitio anterior, se
  aparca para otra pestaña de ese sitio (su página se resetea a una en
  blanco antes, y solo se toma cuando esa página en blanco ha cargado, para
  que nada de la pestaña vieja llegue después): se guardan dos, más se
  paran. Un iframe de otro sitio también se separa (OOPIF): su renderizador
  pide al navegador un proceso para él (`frame_create`, con dónde está;
  `frame_rect` según el layout lo mueve; `frame_destroy` cuando se va), el
  navegador arranca uno para el sitio del frame, dibuja sus píxeles sobre la
  página en el rectángulo que el padre indica y enruta ahí el puntero y el
  teclado (el frame más profundo bajo ellos se los queda); el renderizador
  del iframe se para con su pestaña o cuando el frame se va, y cuenta para el
  mismo tope. Las fuentes van ahora a cada renderizador que el navegador
  arranca, pestaña o frame: el sandbox se las esconde del disco. Aún no:
  grupos de contextos de navegación, dos pestañas compartiendo un
  renderizador a la vez, ni `window.parent` y `postMessage` a través del
  proceso de un frame (el `parent` del hijo aún es él mismo); un frame se
  dibuja sobre el contenido de su padre, no en su orden z.

## Tamaño aproximado

Fase 0: días. Fase 1: una o dos semanas para píxeles por shm en Linux, más el
trabajo de transporte por plataforma. Fase 2: una semana por plataforma para
el sandbox, después de que la red salga del renderizador. Fase 3: semanas: el
modelo de site instance toca cada navegación y cada frame. Fase 4: nunca del
todo terminada, como van los navegadores.
