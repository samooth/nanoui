[English](../secure-windows.md)

# Ventanas seguras, y por dónde puede ir un secreto

## Mantener una ventana fuera de las capturas

`WindowOptions.secure = true` pide al sistema que mantenga lo que muestra una
ventana fuera de las capturas de pantalla y las grabaciones:

| | qué hace | qué no hace |
|---|---|---|
| Android | `FLAG_SECURE` en la ventana de la activity: ni capturas, ni grabación de pantalla, y una miniatura en blanco en recientes | es el flag de la activity, así que una vez puesto permanece toda la vida de la app |
| Windows | `SetWindowDisplayAffinity(hwnd, WDA_EXCLUDEFROMCAPTURE)` (Windows 10 2004+): una captura no muestra nada de la ventana; donde eso no es compatible, `WDA_MONITOR` la muestra en negro | nada en un sistema anterior a Windows 10 |
| macOS | `NSWindow.sharingType = none`: las capturas de ventana la omiten | una grabación de toda la pantalla aún puede mostrar lo que dibuja el compositor |
| iOS | nada: no se puede impedir una captura | la detección (`UIScreen.isCaptured`) todavía no está implementada |
| Linux | nada: sin garantía | X11 y un compositor pueden capturar cualquier cosa |

Así que en Linux e iOS es una petición con la que la app debe seguir teniendo
cuidado, y en todas las plataformas protege los píxeles, no las salidas de la
propia app.

Una captura headless (`--nanoui-snapshot`) de una ventana segura se rechaza:
escribiría justamente los píxeles que la ventana mantiene fuera de las capturas.
`--nanoui-snapshot-insecure` permite hacer una igualmente (un desarrollador que
lo pide dos veces).

## Las otras vías de salida

Un campo de contraseña se redacta en todas estas vías, según lo comprobado:

- **Texto dibujado**: puntos, nunca el valor (`textfield.zig`).
- **Accesibilidad**: el valor registrado para un campo de contraseña está vacío
  (`textfield.zig`), y las capas de plataforma redactan por el flag `password`:
  macOS (`a11y.zig`), iOS (`access_model.zig`), Android (`access.zig`),
  Windows (`automation_model.zig`). `axdump` lee ese valor de plataforma.
- **Portapapeles**: copiar y cortar se niegan en un campo de contraseña
  (`textfield.zig`, `text_services.zig`), y el pasteboard de servicios de macOS y
  la subcadena con atributos también se niegan.
- **El log de operaciones de texto** (`NANOUI_TEXT_LOG`): solo el nombre de la
  operación para un campo de contraseña.
- **`frame_log`**: sus registros son tiempos y cuentas; no existe ningún campo
  de texto.
- **Capturas** (`--nanoui-snapshot`): pintan lo que pinta la ventana, puntos
  incluidos; una ventana segura no impide una captura en proceso, que es una
  herramienta de desarrollo de la propia app.
- **`focused_text`**: texto plano por diseño (lo necesita el método de entrada);
  cada consumidor comprueba `focused_password`.

Una app que maneja seeds o códigos de un solo uso debería seguir tratando el
proceso como el límite de confianza: nada de esto detiene a un depurador ni a un
core dump.
