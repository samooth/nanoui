[English](../page-navigation.md)

# Navegación de página y política de peticiones

Usa `PageOptions.defer_initial_load` cuando la primera URL dependa del estado
de la app. Cuando ese estado esté listo, llama a `loadPageRequest` con el
destino y cualquier cabecera para esa carga. Las cabeceras están acotadas a esa
navegación y se eliminan en una redirección entre orígenes. Usa `setPageUrl`
para cargas posteriores que no necesiten cabeceras.

Los backends de webview exponen distintos controles de política.

| Backend | Controles públicos | Alcance |
| --- | --- | --- |
| WKWebView en macOS e iOS | `navigation_policy` y `configure` (`WKContentRuleList`) | `navigation_policy` filtra acciones de marco principal, redirección (`is_redirect`), submarco (`!is_main_frame`) y ventana nueva (`is_new_window`) mientras mantiene activas las cabeceras acotadas, las descargas y los hooks de error de carga de NanoUI. `configure` también puede adjuntar reglas de contenido de WebKit. |
| WebView2 | `navigation_policy` y `allow_request` | `navigation_policy` filtra peticiones de marco principal (`NavigationStarting`), submarco (`FrameNavigationStarting`), redirección (`is_redirect`) y ventana nueva (`NewWindowRequested`). `allow_request` filtra peticiones de recursos de todos los marcos (bloquea si falta `ICoreWebView2_22`; los WebSockets lo esquivan). |
| WebKitGTK | `navigation_policy` y `allow_request` | `navigation_policy` filtra decisiones de política de navegación (`decision_type == 0`, incluidas las redirecciones vía `webkit_navigation_action_is_redirect`) y de ventana nueva (`is_new_window`) junto a `allow_request` y `download`. |

Las URLs de recursos internas de la app (`nanoui://localhost/...`) siempre
esquivan `navigation_policy`. Devuelve `.cancel` para bloquear la navegación;
cerrar la ventana dentro de `navigation_policy.decide` es seguro en todos los
backends.

Para WKWebView, usa `navigation_policy` (y las reglas de contenido de
`configure`) en vez de reemplazar `WKNavigationDelegate` directamente, para que
las cabeceras acotadas, las descargas y los callbacks de error de NanoUI sigan
intactos.

## IPC tipado de confianza

`Call.page` y `Call.label` identifican la instancia de página de NanoUI,
mientras que `Call.url` y `Call.origin()` llevan la URL/origen del documento
emisor en los backends que informan de las URLs de marco (WKWebView
`frameInfo.request.URL`, WebView2 `Source`, con `Page.queue.current_url` como
respaldo cuando no se informa ninguna). Protege los métodos sensibles usando
tanto `call.label` como `call.origin()`:

```zig
const AuthService = struct {
    trusted_origin: []const u8,

    pub fn getToken(self: *AuthService, call: *nanoui.Call) ![]const u8 {
        if (!std.mem.eql(u8, call.label, "auth-host") or
            !std.mem.eql(u8, call.origin(), self.trusted_origin))
        {
            return error.UnauthorizedOrigin;
        }
        return "session-ok";
    }
};
```
