[English](../git-hooks.md)

# Hooks de Git

Instala los hooks nativos de Git del repositorio con Git 2.31+, un shell POSIX
y tar (Git Bash en Windows proporciona ambos), y Zig 0.17.0:

```sh
sh tools/install-hooks.sh
```

La instalación es local a este clon e idempotente. Fija `core.hooksPath` en
`.githooks`. Si ya hay configurada una ruta de hooks, o hay un hook ejecutable
en el directorio de hooks por defecto de Git, la instalación se detiene y lo
conserva. En ese caso, llama a los hooks del repositorio desde tus hooks
existentes. Al encadenar pre-push, pásale sus argumentos originales y su stdin.

- **Pre-commit** comprueba toda la instantánea preparada (staged), incluidos
  los archivos preparados parcialmente y el índice alternativo de Git que usan
  los commits parciales. Los cambios no preparados y los archivos sin
  seguimiento no afectan a la comprobación.
- **Pre-push** comprueba cada punta de commit empujada, incluidas las ramas y
  las etiquetas que apuntan a commits. Los árboles idénticos se comprueban una
  vez. Las eliminaciones de refs y las etiquetas que apuntan a objetos que no
  son commits se saltan. Los commits intermedios no se comprueban por
  separado.

Ambos ejecutan `zig fmt --check src build.zig build.zig.zon examples tools` y el
comprobador de 600 líneas del repositorio en un checkout temporal aislado.
Solo se incluyen los archivos con seguimiento del repositorio padre; los
árboles de trabajo de submódulos inicializados quedan excluidos, como en el
checkout de CI. Nada se formatea ni se vuelve a preparar automáticamente. El
checkout temporal se elimina tanto si hay éxito como si hay fallo; Zig puede
poblar su caché global normal del compilador. La exportación de la instantánea
usa blobs crudos de Git: los filtros de checkout y la conversión de fin de
línea no se ejecutan, y los atributos de exportación no pueden omitir ni
reescribir archivos con seguimiento. Los usuarios de Windows pueden mantener
`core.autocrlf=true`: las comprobaciones leen los bytes del repositorio
independientemente de la configuración de checkout.

Corrige el formato en el árbol de trabajo con `zig fmt` y vuelve a preparar los
cambios previstos. Divide los archivos de más de 600 líneas por
responsabilidad. Antes de empujar, haz commit de las correcciones: el hook de
push comprueba el contenido comprometido, no las correcciones locales. Las
pruebas completas y las compilaciones por plataforma se quedan en CI.

Ejecuta las mismas comprobaciones a mano:

```sh
sh tools/check-snapshot.sh --staged
sh tools/check-snapshot.sh HEAD
sh tools/test-hooks.sh
```

CI usa el mismo comprobador sobre `HEAD` y prueba los hooks en repos
desechables. Los hooks requieren instalación y se pueden saltar
(`git commit --no-verify`, `git push --no-verify`), así que CI sigue siendo el
punto de cumplimiento compartido.

Para desinstalar esta configuración, verifica primero que
`git config --local --get core.hooksPath` imprime `.githooks`, y luego ejecuta
`git config --local --unset core.hooksPath`. Si encadenaste estas
comprobaciones en tus propios hooks, elimina esas llamadas en su lugar.
