[English](../windows-ime.md)

# El IME de Windows: por qué nunca apareció la lista de candidatos

Qué se encontró, qué sigue abierto y dónde está la evidencia de cada afirmación.
Escrito porque este terreno se recorrió varias veces sin dejar registro, y
por eso cada intento empezaba de cero.

Los símbolos son `src/windows/ime.zig` (esta nota decía antes `surface_ime.zig`, un
archivo que nunca se publicó; el IME siempre ha aterrizado en `ime.zig`).

## El síntoma

Al escribir chino con Microsoft Pinyin, los caracteres se confirmaban con Espacio (así que
el camino composición → confirmación funciona), pero:

- la lista de candidatos nunca apareció, en ninguna posición;
- tampoco se vio nunca la ventana de composición (el pinyin que se estaba escribiendo);
- el IME Doubao no podía escribir en absoluto: Shift no hacía nada, solo salían
  letras latinas.

Se llamaba tanto a `ImmSetCompositionWindow` como a `ImmSetCandidateWindow` y ambas devolvían TRUE, medido imprimiendo sus resultados. Un retorno TRUE sin ventana significa que la llamada se aceptó y se ignoró, no que se rechazara.

## Qué hacía el código, antes de esta nota

`place()` construía sus dos formas así:

    comp.style = CFS_POINT,            pt = caret
    cand.style = CFS_CANDIDATEPOS,     pt = caret + line height

`handle()` respondía a todos los mensajes `WM_IME_*` con `0` y nunca con `lp`, y
`WM_IME_SETCONTEXT` en particular se respondía con un `0` pelado en algunas revisiones
y con `lp` en otras: la corrección se hizo una vez (`bf9f447`) y luego se perdió en
un reset, por eso el síntoma volvió idéntico después de «corregirlo».

`notify()` era una función vacía. `focusGained()` abría el IME pero no miraba
en absoluto los bits `ISC_*` de `lParam`.

`WM_IME_REQUEST` estaba declarado y nunca se manejaba. `IMR_COMPOSITIONFONT` estaba
declarado como `0x000A`, que es `IMN_SETCOMPOSITIONFONT`, no un `IMR_*` en absoluto.

## Los hechos, con el origen de cada uno

1. **`CANDIDATEFORM.dwStyle` decide qué significa `ptCurrentPos`.**
   `CFS_CANDIDATEPOS` pone la *esquina superior izquierda* de la lista en `ptCurrentPos`.
   `CFS_EXCLUDE` significa "mantén la lista fuera de `rcArea`, y `ptCurrentPos` es el
   cursor". Fuente: Microsoft, `CANDIDATEFORM structure (imm.h)`.
   Ambas toman coordenadas **relativas a la esquina superior izquierda de la ventana que
   contiene la lista**: coordenadas de cliente, no de pantalla.

2. **`COMPOSITIONFORM` es la misma historia**, y tiene un estilo más que
   la forma de candidatos no tiene: `CFS_FORCE_POSITION` pone la ventana de composición
   exactamente en `ptCurrentPos` y el IME no puede ajustarla, mientras que `CFS_POINT`
   deja que el IME la mueva. Fuente: Microsoft, `COMPOSITIONFORM structure (imm.h)`.

3. **Los valores `IMR_*` no son números de mensaje.** Son el `wParam` de
   `WM_IME_REQUEST`. Comprobado contra el `win32/ui/input/ime.zig` generado de zigwin32:
   `IMR_COMPOSITIONWINDOW = 1`, `IMR_CANDIDATEWINDOW = 2`,
   `IMR_COMPOSITIONFONT = 3`, `IMR_RECONVERTSTRING = 4`,
   `IMR_CONFIRMRECONVERTSTRING = 5`, `IMR_QUERYCHARPOSITION = 6`,
   `IMR_DOCUMENTFEED = 7`.

4. **Los valores `IMN_*`** (misma fuente, y coincidiendo con el `imm.h` de Microsoft):
   `IMN_CLOSESTATUSWINDOW = 1`, `IMN_OPENSTATUSWINDOW = 2`,
   `IMN_CHANGECANDIDATE = 3`, `IMN_CLOSECANDIDATE = 4`, `IMN_OPENCANDIDATE = 5`,
   `IMN_SETCONVERSIONMODE = 6`, `IMN_SETSENTENCEMODE = 7`,
   `IMN_SETOPENSTATUS = 8`, `IMN_SETCANDIDATEPOS = 9`,
   `IMN_SETCOMPOSITIONFONT = 10`, `IMN_SETCOMPOSITIONWINDOW = 11`,
   `IMN_SETSTATUSWINDOWPOS = 12`, `IMN_GUIDELINE = 13`, `IMN_PRIVATE = 14`.

5. **`ISC_*` en el `lParam` de `WM_IME_SETCONTEXT`** dice cuál de las ventanas propias
   del IME puede dibujar el sistema: `ISC_SHOWUICOMPOSITIONWINDOW = 0x80000000`,
   `ISC_SHOWUICANDIDATEWINDOW = 1`, `ISC_SHOWUIALLCANDIDATEWINDOW = 0xF`,
   `ISC_SHOWUIGUIDELINE = 0x40000000`. Una app que dibuja la composición ella misma
   limpia el bit de composición y la dibuja; una app que no lo hace debe dejar los
   bits en paz y dejar que `DefWindowProc` vea el mensaje.

6. **`ImmSetCandidateWindow` "provoca que se envíe un comando
   `IMN_SETCANDIDATEPOS`".** Fuente: Microsoft, `ImmSetCandidateWindow function (imm.h)`.
   Así que un `WM_IME_NOTIFY` que responde `0` sin dejar que se ejecute el manejo por
   defecto puede deshacer la colocación que se acaba de hacer.

7. **TSF es un framework distinto, no un IMM32 más nuevo.** Un IME construido sobre TSF
   (Microsoft Pinyin desde Windows 8, y Doubao) informa de su lista de candidatos
   mediante `ITfUIElementSink` y pregunta a `ITextStoreACP::GetTextExt` dónde
   ponerla. Acepta `ImmSetCandidateWindow` y la ignora, que es exactamente lo
   medido. Un almacén de texto TSF es la única manera de colocar la lista de un IME
   TSF, pero también es una superficie grande (ciclo de vida COM, callbacks entre
   hilos, ABI de vtable), y un primer intento bloqueó la ventana al primer clic
   en un campo. Ver «Qué salió mal con TSF» abajo.

## Los errores encontrados, en el orden en que se corrigieron

- [ ] **`IMR_COMPOSITIONFONT` era `0x000A`.** Debería ser `3`. Nada lo leía todavía,
      así que nada se rompió por ello, pero el primer manejador que lo hiciera habría
      comparado contra el número equivocado y habría coincidido con nada en silencio.
      (`src/windows/win32.zig`)
- [ ] **`CANDIDATEFORM.style` era `CFS_CANDIDATEPOS`,** que fija la esquina de la lista
      a un punto que el IME aún puede ajustar. `CFS_EXCLUDE` con el cursor
      como punto de interés y la línea del cursor como área a evitar es lo que
      usa un editor de texto.
- [ ] **`WM_IME_SETCONTEXT` no devolvía `lParam`.** Los bits `ISC_*` se
      limpiaban, lo que le dice al sistema que la app dibuja la ventana de composición:
      no lo hace. *(Superado: el código publicado limpia exactamente
      `ISC_SHOWUICOMPOSITIONWINDOW` y deja que `DefWindowProc` vea el resto,
      porque nanoui **sí** dibuja la composición, subrayada, en su propio
      campo: `clearCompositionBit` de `ime.zig`.)*
- [ ] **`WM_IME_NOTIFY` estaba vacío.** Se ignoraban `IMN_OPENCANDIDATE`,
      `IMN_CHANGECANDIDATE`, `IMN_SETCANDIDATEPOS` y
      `IMN_SETCOMPOSITIONWINDOW`, así que nunca se sabía de una lista que se abría
      y nunca se corregía una posición que el IME elegía.
      *(Superado: el `notify` publicado recoloca en
      `IMN_OPENCANDIDATE`/`IMN_CHANGECANDIDATE` e ignora
      `IMN_SETCANDIDATEPOS`/`IMN_SETCOMPOSITIONWINDOW` a propósito: esos dos
      llegan de forma síncrona desde dentro de `ImmSetCandidateWindow`/
      `ImmSetCompositionWindow`, y responderles con otra colocación es
      el cuelgue.)*
- [ ] **`WM_IME_REQUEST` no se manejaba.** `IMR_CANDIDATEWINDOW` es una pregunta
      directa del IME — "dame un `CANDIDATEFORM` para esta lista" — y
      no responder nada hace que un IME moderno caiga a una posición por defecto o
      se rinda.
- [ ] **Las dos ventanas se colocaban en una sola función sin manera de distinguir cuál
      era cuál.** `place()` escribía ambas formas cada vez, así que un `WM_IME_NOTIFY`
      para una de ellas no se podía responder sin tocar la otra.

## Lo que ya estaba bien, y no necesita tocarse

- **La cadena de composición se dibuja en el campo, subrayada.**
  `textfield.zig` pinta una línea bajo `e.marked` (el rango marcado), así que
  el pinyin que se escribe se ve donde se confirmará. Por eso "escribir funciona"
  era cierto incluso sin lista de candidatos: el texto está, la lista no.
- **`WM_CHAR` se ignora mientras se compone** (`if (self.ime_composing) return;`),
  que es lo que impidió que el pinyin se insertara dos veces. Quitar o reordenar
  eso es como vuelve "sa d'sa d'萨达".
- **`GCS_RESULTSTR` se inserta sin un `.unmark` previo**, porque `.insert`
  ya reemplaza el rango marcado. Desmarcar primero añade en lugar de
  reemplazar, que es el mismo error de texto duplicado por otra vía.
- **El rectángulo del cursor está en puntos de cliente, escalado por `self.scale`** — el mismo
  espacio que quiere IMM32. No es una coordenada de pantalla y no debe convertirse a
  una: `CANDIDATEFORM` y `COMPOSITIONFORM` son ambos relativos a la ventana.
- **D3D11 renderiza en este mismo `HWND`** (`CreateSwapChainForHwnd`), así que no hay
  ventana hija entre el IME y el bucle de mensajes.
- **Se llama a `TranslateMessage`** en ambos bucles de mensajes (`app.zig`, `loop.zig`),
  que es lo que genera el despacho de `WM_CHAR`/`WM_IME_*` en primer lugar.

## Qué salió mal con TSF, para que no se repita

El primer almacén de texto se escribió de una vez, ~1700 líneas, y se activó por
defecto. Hacer clic en un campo congelaba la ventana. Las causas, en orden de certeza:

1. `SetText` llamaba a `notifyTextChange` en el sink desde el que se llamaba. TSF
   responde a un cambio de texto pidiendo un lock, `RequestLock` se lo concedía
   de forma síncrona, `OnLockGranted` escribía otra vez → recursión sin límite en el hilo
   de UI. Un almacén no debe reportar al IME su propia escritura.
2. `RequestLock` concedía el lock desde dentro de la llamada sin guarda de
   reentrada, así que incluso sin (1) una petición anidada recursaba.
3. `replaceRange` tomaba su slice del búfer antes de `ensureUnusedCapacity`,
   que puede moverlo: un use-after-free en cada escritura.

Cualquier intento futuro debe: estar desactivado por defecto, poder cambiarse en
tiempo de ejecución, reportar solo las ediciones de la propia app al sink,
protegerse contra la reentrada y verificarse en un campo en el que se hace clic
antes de escribir.

## El cuelgue: encontrado, y no era TSF

La ventana se congeló al primer clic en un campo **después de las correcciones de
IMM32 de arriba**, sin nada de código TSF en la compilación. La causa está en la propia
documentación de Microsoft de `ImmSetCandidateWindow`:

> Esta función provoca que se envíe un comando `IMN_SETCANDIDATEPOS`.

y lo mismo vale para `ImmSetCompositionWindow` e `IMN_SETCOMPOSITIONWINDOW`.
Ambas notificaciones se entregan **de forma síncrona, a esta ventana, en este
hilo**, desde dentro de la llamada `Imm*Set*Window`. Un manejador de `WM_IME_NOTIFY` que
responda a esas dos colocando la ventana otra vez es, por tanto:

    frame() → placeWindows() → ImmSetCandidateWindow()
            → IMN_SETCANDIDATEPOS → notify() → placeCandidateWindow()
            → ImmSetCandidateWindow() → IMN_SETCANDIDATEPOS → …

una recursión sin límite en el hilo de UI. La ventana deja de bombear mensajes, así que
nada responde y hay que matarla. Las instantáneas headless nunca lo ven: no
ejecutan un bucle de mensajes real, así que `WM_IME_NOTIFY` nunca se entrega y la
recursión no puede empezar. **Por eso todas las comprobaciones offscreen pasaban
mientras la ventana real se congelaba.**

Es la segunda vez que este proyecto sufre reentrada desde un callback del IME:
el intento TSF murió de la misma forma (`SetText` → `OnTextChange` → `RequestLock`
→ `OnLockGranted` → `SetText`). La regla que hay que mantener:

> **Una notificación que un IME envía desde dentro de una llamada nunca debe volver
> a llamar a esa misma función.**

## Qué se cambió en esta rama, y cómo se comprueba cada cosa

Una corrección a la vez, cada una con la razón por la que se cree que es un error. Nada
de esto es una reescritura; todo el cambio es IMM32 más constantes.

1. **`IMR_COMPOSITIONFONT` 0x000A → 3**, y declarados `IMR_COMPOSITIONWINDOW` (1) e
   `IMR_CANDIDATEWINDOW` (2). Comprobado contra el `win32/ui/input/ime.zig` generado
   de zigwin32. *Comprobación:* los valores se leen de un binding generado, no de memoria.
2. **`CFS_CANDIDATEPOS` → `CFS_EXCLUDE`**, con el cursor como punto de
   interés y su línea como área a evitar. Microsoft documenta el primero como
   "pon la esquina de la lista aquí, sujeto a ajuste" y el segundo como "mantén
   la lista fuera de esta área", que es lo que quiere un editor. *Comprobación:* una lista
   que aparece ahora tiene una línea bajo la que situarse.
3. **`CFS_POINT` → `CFS_FORCE_POSITION`** para la ventana de composición, para que el IME
   no pueda moverla lejos del cursor. *Comprobación:* diferencia documentada entre los
   dos estilos.
4. **`WM_IME_SETCONTEXT` devuelve `null`** para que `DefWindowProc` vea los bits `ISC_*`.
   Responder 0 los limpiaba, lo que dice "la app dibuja estas ventanas". *Comprobación:*
   la app no dibuja ninguna.
5. **`WM_IME_NOTIFY` implementado** (estaba vacío): `IMN_OPENCANDIDATE`,
   `IMN_CHANGECANDIDATE`, `IMN_SETCANDIDATEPOS` colocan la lista;
   `IMN_SETCOMPOSITIONWINDOW` coloca la composición; `IMN_CLOSECANDIDATE`
   redibuja. *Comprobación:* está documentado que `ImmSetCandidateWindow` envía
   `IMN_SETCANDIDATEPOS`, así que este es el bucle que mantiene la colocación.
6. **`WM_IME_REQUEST` manejado** para `IMR_CANDIDATEWINDOW` y
   `IMR_COMPOSITIONWINDOW`: el IME hace una pregunta directa y una respuesta `0` significa
   "sin posición". *Comprobación:* son las dos únicas consultas que afectan a la colocación;
   el resto (reconversión, document feed) son para editores que las soportan.
7. **`WM_IME_CHAR` manejado.** Algunos IME confirman texto a través de él en lugar de
   `WM_CHAR`, y nada escuchaba. *Comprobación:* su wParam es una unidad UTF-16, lo mismo
   que ya acepta `char()`.
8. **El IME ya no se abre a la fuerza** en `WM_IME_SETCONTEXT`. `ImmSetOpenStatus`
   en cada cambio de foco anula el estado de Shift del usuario y es una explicación
   de que un IME basado en TSF (Doubao) se niegue a componer. *Comprobación:* Shift y la
   barra de tareas son dueños de ese estado, no la app.
9. **`IMN_SETCANDIDATEPOS` y `IMN_SETCOMPOSITIONWINDOW` no colocan nada.**
   Son el eco de `ImmSetCandidateWindow`/`ImmSetCompositionWindow` y
   manejarlos colocando es el cuelgue descrito arriba. Esta es la corrección que
   más importa: sin ella la app es inutilizable; con ella se puede probar el resto.
   *Comprobación:* el grafo de llamadas no tiene ciclo: `place()` se alcanza desde un
   fotograma, un mensaje de composición o `IMN_OPENCANDIDATE`/`IMN_CHANGECANDIDATE`, y las
   notificaciones que levantan esas llamadas están en la rama ignorada.

El orden importa si hay que revertir alguna de estas: 9 primero (una ventana congelada
hace imposible cualquier otra comprobación), luego 1 y 2 (colocación), luego 4–6 (los
mensajes que llevan la colocación), luego 7 (texto), luego 8 (estado). Revierte 8
primero si un IME deja de componer del todo, y 2/3 primero si las ventanas están en el
lugar equivocado.

## Cómo se verifica esto

Nada de esto se puede confirmar leyendo. Las comprobaciones que funcionan:

- `gallery --nanoui-snapshot=out.png --nanoui-script=click:Tasks;at:X,Y;type:ni`
  renderiza offscreen, recibe entrada y muestra si el campo tomó el texto.
  Las coordenadas son puntos: una ventana de 900x640 a 2x renderiza 1800x1280.
- Una ejecución real con Microsoft Pinyin y con Doubao, escribiendo y observando la
  lista. No hay sustituto para esta.
