[English](../ios.md)

# iOS

Cómo compila una app para un iPhone o iPad, y qué va en su bundle. La visión
general está en el [README](../../README.md#ios).

## Dispositivos

`-Dtarget=aarch64-ios` compila para dispositivos: firma la app con tu equipo
(Xcode, o `codesign` y un perfil de aprovisionamiento) e instálala con
`xcrun devicectl`. Zig compila el programa de un dispositivo y el enlazador de
Apple (`xcrun clang`) lo enlaza: un iPhone rechaza un programa que enlaza Zig
0.17.0, antes de ejecutarlo y sin informe de crash.

## Probar un documento desde Archivos

Usa una app fuente separada para comprobar la apertura de un documento a
través del selector nativo de Archivos. El helper copia el bundle de Simulador
que proporciones, habilita su carpeta Documents en Archivos y lo instala bajo
un bundle ID específico del fixture en el Simulador de prueba seleccionado.

```sh
zig build $(sh tools/ios/zig-lib.sh) -Dtarget=aarch64-ios-simulator
sh tools/ios/seed-files-provider.sh "$SIMULATOR_UDID" zig-out/ios/Counter.app
```

En la app bajo prueba, elige **Browse → On My iPhone → NanoUI Files Fixture →
provider-fixture.txt**. En iPad la ubicación es **On My iPad**. El archivo
contiene 16 MiB de bytes ASCII `Z` y su CRC32 es `c99c9cf8`.

Elimina la app fuente y su archivo fixture cuando termines.

```sh
xcrun simctl uninstall "$SIMULATOR_UDID" dev.nanoui.fixture.files-source
```

## Bundles

Una app se empaqueta en su propio build.zig:

```zig
const bundle = @import("nanoui").ios.app(b, exe, .{ .name = "Notes", .id = "com.example.notes" });
```

Una app que crea su propio bundle toma su programa de `ios.executable(b, exe)`.

Lo que tiene una app que se distribuye va en las mismas opciones:

| Opción | Qué hace |
| --- | --- |
| `.info` | Más cosas de Info.plist, como XML: esquemas de URL, modos en segundo plano, descripciones de uso |
| `.assets`, `.app_icon` | Un catálogo de assets, compilado con actool: el icono y `Assets.car` |
| `.resources` | Archivos por su nombre en el bundle: fuentes, sonidos, un manifiesto de privacidad |
| `.extensions` | Carpetas para `PlugIns/`: widgets, extensiones de compartir |
| `.watch` | La carpeta de una app Watch para `Watch/` |
| `.entitlements` | Firmados dentro: push, grupos de keychain, grupos de apps |
| `.sign` | Una identidad y un perfil de aprovisionamiento, para un dispositivo |

nanoui no dibuja widgets ni esferas de Watch: lo hace SwiftUI, así que
compílalos con Xcode y pasa las carpetas que genere. Los bundles anidados con
una firma buena la conservan, ya que Xcode les dio sus propios perfiles y
entitlements; la app se firma al final, alrededor de ellos. Sin `.sign`, un
bundle que necesita firma recibe una ad hoc, que es todo lo que pide el
Simulador.

```sh
zig build $(sh tools/ios/zig-lib.sh) test-bundle -Dtarget=aarch64-ios-simulator
```

comprueba cada opción en el fixture de `tools/ios/fixture`.

## Elegir un Simulador para la aceptación nativa

Cuando hay más de un Simulador arrancado, fija `NANOUI_SIMULATOR_DEVICE` al
UDID del dispositivo reservado para la prueba. Los pasos `run-*` usan ese
dispositivo tanto para instalar como para lanzar.

```sh
xcrun simctl list devices booted
fixture_udid="paste-the-fixture-device-UDID"
NANOUI_SIMULATOR_DEVICE="$fixture_udid" zig build $(sh tools/ios/zig-lib.sh) run-counter -Dtarget=aarch64-ios-simulator
```

Con la variable sin definir, el wrapper resuelve `booted` una vez y usa ese
Simulador durante toda la ejecución. Un valor vacío se rechaza antes de que el
wrapper instale nada.

## Versiones de iOS

Zig 0.17 hace de iOS 18 lo mínimo en lo que corre una app salvo que el target
indique otra cosa, y el Info.plist de la app lo sigue. nanoui corre en iOS 15 y
posterior: `-Dtarget=aarch64-ios.15.0` (o `aarch64-ios.15.0-simulator`) llega
a esos dispositivos.

## Actividad de la app

Fija `App.Options.on_activity = .{ .ctx = &state, .func = activityChanged }`
para recibir `nanoui.MobileActivity` en el hilo de la app durante `App.run`.
La primera llamada da el estado inicial de la escena. La app pasa a segundo
plano cuando sale su última escena en primer plano. Mantén vivo el contexto
del callback durante `run` y usa los estados para dirigir trabajo propio de la
app, como los checkpoints.

Compila `mobile-activity` para el Simulador y manda el ejemplo a Home, luego
vuelve a abrirlo. Su historial de actividad debería añadir un evento de
segundo plano y un evento de primer plano.

## Ventanas de iPad

Con `.multiple_windows = true` en `ios.app`, una persona puede abrir varias
ventanas de la app, y la app también puede abrirlas:

```zig
_ = try app.newWindow(.{ .title = "Notes", .own_scene = true, .content = .{ .view = view } });
app.onNewWindow(&state, makeWindow); // the system's New Window, or a window restored
```

La primera escena muestra la pila de ventanas de la app, como hace un
teléfono. Cualquier otra muestra una ventana, creada con `.own_scene`. En un
teléfono, una ventana que pide su propia escena va a la pila como cualquier
otra, así que el mismo código corre en ambos.

Cerrar la ventana en la UI del sistema la cierra en la app, a través de
`on_close`. Los diálogos se presentan en la escena activa y `⌘W` cierra la
ventana de la escena enfocada (o la ventana apilada superior en la primera
escena).

## Compartir texto

Llama a `nanoui.shell.shareTextForWindow(window, text, ctx, done)` en el hilo
principal, fuera de un frame de vista. La ventana visible presenta una hoja de
compartir del sistema y UIKit posee una copia del texto UTF-8. Solo puede haber
una hoja pendiente por ventana. La llamada devuelve un error si no puede
empezar y llama a `done` una vez en el hilo principal tras un inicio correcto.

El resultado es `.completed` cuando UIKit informa de que la actividad se
completó, `.dismissed` cuando informa de que no hubo finalización, `.failed`
cuando informa de un error, o `.owner_closed` cuando se cierra la ventana que
presenta o se desconecta su escena. Mantén válido el contexto del callback
hasta ese resultado, incluso a través del callback `on_close` de la ventana.

Usa el fixture de aceptación de compartir en un Simulador desechable:

```sh
zig build $(sh tools/ios/zig-lib.sh) run-ios-share-acceptance -Dtarget=aarch64-ios-simulator -- --owner-close
```

La ejecución automatizada observa una hoja de compartir nativa, cierra su
propietario y espera una finalización `.owner_closed` en el hilo principal.
Ejecútala sin `--owner-close` para descartar la hoja y repite con una acción de
compartir. En iPad, verifica que la hoja se ancla a la vista que la presenta.

## Abrir URLs

`nanoui.shell.openUrl` entrega una URL al sistema y vuelve antes de que iOS
haya dicho si alguna app la tomó: true solo significa que la URL estaba bien
formada. `nanoui.shell.openUrlResult` espera la respuesta:

```zig
nanoui.shell.openUrlResult("mailto:hi@example.com", &state, mailOpened);

fn mailOpened(ctx: ?*anyopaque, opened: bool) void {
    const state: *State = @ptrCast(@alignCast(ctx.?));
    if (!opened) state.copyAddressInstead(); // no mail app
}
```

`done` se llama una vez, en el hilo principal: en iOS después de que vuelva la
llamada, desde el completion handler de UIKit (antes, para una URL mal
formada). En las otras plataformas `done` recibe lo que devuelve `openUrl`,
antes de que vuelva `openUrlResult`: en Android false cuando ninguna app toma
el intent, en Linux si `xdg-open` arrancó. `ctx` es de quien llama y debe
sobrevivir a la llamada a `done`.

## Símbolos de depuración de release

Usa `ios.appWithSymbols` para obtener el bundle y su dSYM opcional. Instala el
bundle como siempre y archiva el dSYM junto a cada release distribuido. Para
un ejecutable ensamblado por separado, `ios.program` devuelve el binario y los
símbolos. Las compilaciones debug no devuelven dSYM separado.

Mantén activada la información de depuración en el módulo del programa al pedir
un dSYM. La compilación recoge los símbolos del programa enlazado antes de
eliminarlos (stripping). `test-ios-symbols` comprueba que el dSYM tiene
información de depuración y el mismo UUID que el ejecutable del bundle. Usa un
modo de optimización release para esa comprobación.

## Temporizadores propiedad de la ventana

En iOS y macOS, `try window.after(ms, context, callback)` programa un callback
de un solo disparo en la cola principal. Retén el `Window.Timer` devuelto para
llamar a `timer.cancel()` en el hilo principal. Una cancelación correcta libera
de inmediato el contexto prestado. La ventana también cancela todos los
callbacks pendientes antes de llamar a su manejador de cierre. Ocultar una
ventana deja sus temporizadores programados. Un callback que ya ha empezado se
ejecuta hasta el final. Usa el planificador existente a nivel de app para el
trabajo que pertenece a la vida de la app.

## Edición de texto accesible

En iOS 18.1 y posterior, un campo o área de texto NanoUI enfocado y no seguro
expone su responder de teclado a través del `accessibilityTextInputResponder`
de UIKit (sincronizado tras `keys.syncFocus`, para que el responder
`UITextInput` ya sea `firstResponder` cuando se publica
`UIAccessibilityLayoutChangedNotification`). Cada elemento publica su
`accessibilityLabel`, su `accessibilityValue` actual, un `accessibilityHint`
por defecto habilitado/seguro (`"Text field. Double tap to edit."` o
`"Secure text field. Double tap to edit."`), y `accessibilityActivate`. Los
campos seguros (`password = true`) conservan la activación y omiten
`accessibilityValue` y `accessibilityTextInputResponder`.

**Divergencia respecto a `UITextField` / `UITextView` estándar:** UIKit no
expone un trait de accesibilidad editable público (`UIAccessibilityTraits`),
así que XCTest informa los controles `UIAccessibilityElement` de renderizado
propio como `.other` en lugar de `.textField` / `.secureTextField`. Localiza
los campos NanoUI propios por `accessibilityLabel`, mientras que los controles
estándar de UIKit informan los tipos privados de elemento de automatización de
UIKit. Ver [accessibility.md](../accessibility.md) para el contrato completo
de accesibilidad multiplataforma.

## Leer documentos de proveedores en su sitio

Llama a `dialog.readDocumentForWindow` desde `App.soon` con un propietario
visible, un límite de bytes, y callbacks de trozo y de finalización. El
selector del sistema selecciona un documento. El lector mantiene el ámbito de
seguridad durante la lectura coordinada y lo libera antes de llamar a la
finalización en el hilo principal. El `dialog.open` existente basado en rutas
sigue soportando documentos copiados.

Los trozos se prestan durante el callback del hilo de trabajo. Devuelve false
para dejar de leer. Cerrar el propietario pide la cancelación, y la
finalización corre después de que haya vuelto cualquier E/S de proveedor ya en
curso. El lector copia la lista de extensiones. Mantén válido el contexto del
callback hasta la finalización, incluso tras cerrar el propietario. El límite
de bytes se aplica al documento completo. Si una petición aceptada no puede
presentar el selector, la finalización informa `.failed`. Descartar un
selector abierto o cerrar su propietario informa `.cancelled`.

Usa el fixture de aceptación de proveedores en un Simulador desechable:

```sh
zig build $(sh tools/ios/zig-lib.sh) run-ios-provider-acceptance -Dtarget=aarch64-ios-simulator -- --close-picker
```

Esto comprueba que aparece el selector real y que informa una cancelación
cuando se cierra su propietario. Ejecuta sin `--close-picker` para elegir un
archivo de proveedor. Para un archivo de más de 1 KiB, usa la opción de 128 MiB
y compara el recuento de bytes y el CRC32 informados con el origen. Elige el
mismo archivo con la opción de 1 KiB y espera `too_large` cuando su tamaño se
conoce antes de leer.
