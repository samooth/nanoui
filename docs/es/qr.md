[English](../qr.md)

# Códigos QR

`ui.qr(c, text, .{})` dibuja `text` como un código QR. El codificador es
`src/ui/qr.zig`, el widget `src/ui/qr_draw.zig`, las tablas de la especificación
`src/ui/qr_tables.zig`.

## Qué admite

- **Modo byte**, versiones 1 a 40, los cuatro niveles de corrección de errores
  (L, M, Q, H): se elige el símbolo más pequeño que contiene el texto.
- **UTF-8 se declara** (ECI 26) cuando el texto no es ASCII, para que un lector
  muestre "contraseña" tal como se escribió en vez de leer sus bytes como
  Latin-1. Cuesta doce bits, así que `capacity` (que no los cuenta) es una cifra
  para ASCII.
- Todas las partes de la especificación: los datos con su terminador y su
  relleno, la corrección de errores Reed-Solomon sobre GF(2^8) con los bloques
  intercalados, los patrones finder, separador, timing y alignment, la
  información de formato y de versión (BCH), y las ocho máscaras puntuadas con
  las cuatro reglas de penalización de la especificación, aplicando la mejor.
- El codificador se verifica contra una implementación de referencia en las
  versiones 1, 2, 5 y 17 (matrices exactas, y las cuatro reglas de penalización
  por separado), y un símbolo dibujado se decodifica de vuelta a su texto con
  `zbarimg`.

## Dibujo

- Un QR se lee oscuro sobre claro, así que el widget dibuja **módulos negros
  sobre una hoja blanca por defecto, sea cual sea el tema de la app**. `color` y
  `background` en `Options` lo sobrescriben, para un lector que se sabe que
  acepta un símbolo invertido.
- Los módulos son puntos enteros cuando el tamaño lo permite: un módulo de un
  pelo no es un módulo.
- Una racha de módulos oscuros que continúa en la fila siguiente se convierte
  en un rectángulo más alto (una caja por rectángulo, no por módulo).
- `qr` devuelve false cuando el texto no cabe en un símbolo: `qr.capacity(level)`
  dice cuántos bytes caben (2953 en L, 2331 en M, 1663 en Q, 1273 en H). Un
  secreto más largo necesita varios símbolos (structured append) u otra vía;
  eso no está implementado.

## Conservar la matriz

Codificar cuesta lo que cuesta, y un widget se reconstruye en cada evento.
`draw(c, &matrix, opts)` dibuja una `Matrix` ya codificada, que una app puede
conservar entre frames:

```zig
const m = try ui.qr_mod.encode(text, .m);   // una vez
// cada frame:
ui.qr_mod.draw(c, &m, .{ .size = 200 });
```

Un widget no puede guardarla en `Context.state`: eso guarda como mucho 48 bytes
(`context_hooks.zig`), y una matriz de versión 40 ocupa unos 4 KB.
