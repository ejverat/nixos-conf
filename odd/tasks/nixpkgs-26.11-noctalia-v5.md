# nixpkgs 26.11 + noctalia v5 (chopper y gear5th)

El pin principal del flake quedó en un snapshot pre-release de 26.11 (2026-09-02) y ya no
construye con el release actual: `noctalia-shell` fue eliminado de nixpkgs y `sops-nix` usa un
builder de Go que nixpkgs ya retiró. Migramos el pin a la rama estable `nixos-26.11` y noctalia
a v5 en ambos hosts (chopper = NixOS, gear5th = Debian + home-manager standalone).

## Specs

S1. El input `nixpkgs` del flake apunta a `github:NixOS/nixpkgs/nixos-26.11` (rama estable
publicada el 2026-12-03; el canal `channels.nixos.org/nixos-26.11` publica exactamente
`dd3cfcafd3168dacca0c76edcb40f60247041ade`, el rev ya verificado). El input `home-manager`
apunta a `github:nix-community/home-manager/release-26.11` (rama estable correspondiente). El
resto de los inputs conserva su rol: `flake-parts`, `import-tree`, `wrapper-modules`,
`opencode`, `claude-code`, `antigravity-nix`, `mermaid-rs-renderer`, `sops-nix` y los pines
dedicados `nixpkgs-pi`, `nixpkgs-orca` y `nixpkgs-pnpm`.

S2. `sops-nix` sube a una revisión que use `buildGoModule` genérico; la revisión fijada hoy
(2026-09-09) falla con `error: Go 1.25 is end-of-life, and 'buildGo125Module' has been removed.
Please use a newer builder version.` La revisión verificada como buena es
`c60841d57ffe90c58b845298e873b63cca15afdd` (2026-12-05) o posterior.

S3. noctalia es v5 (`pkgs.noctalia`, 5.6.0 o superior) en ambos hosts. Se elimina el uso del
wrapper `inputs.wrapper-modules.wrappers.noctalia-shell` y el paquete `packages.myNoctalia`; no
se añade ningún pin dedicado para noctalia. El binario es `pkgs.noctalia` (`mainProgram =
"noctalia"`), no `noctalia-shell`.

S4. Todos los atajos de niri invocan la CLI v5 `noctalia msg <comando>`, no la forma v4
`noctalia ipc call ...`. Equivalencias verificadas contra el binario 5.6.0 construido desde
nixos-26.11 y contra la documentación upstream:

| Atajo niri | v4 (actual) | v5 (nuevo) |
|---|---|---|
| Mod+D | `launcher toggle` | `panel-toggle launcher` |
| Mod+B | `launcher clipboard` | `panel-toggle clipboard` |
| Mod+A | `controlCenter toggle` | `panel-toggle control-center` |
| Mod+N | `notifications toggleHistory` | `panel-toggle control-center notifications` (a confirmar en sesión) |
| Mod+Shift+N | `notifications toggleDND` | `notification-dnd-toggle` |
| Mod+Shift+B | `bar toggle` | `bar-toggle` |
| Mod+Shift+D | `darkMode toggle` | `theme-mode-toggle` |
| Mod+Shift+T | `idleInhibitor toggle` | `caffeine-toggle` |
| Mod+Shift+M | `media toggle` | `media toggle` |
| Mod+Alt+B | `bluetooth togglePanel` | `bluetooth-toggle` (a confirmar: v4 abría panel, v5 alterna radio) |
| Mod+Alt+N | `network togglePanel` | `wifi-toggle` (a confirmar: v4 abría panel, v5 alterna radio) |
| Mod+Alt+C | `calendar toggle` | `panel-toggle control-center calendar` (verificado) |
| Super+Alt+L | `lockScreen lock` | `session lock` |
| Mod+Shift+X | `sessionMenu toggle` | `panel-toggle session` |
| Mod+Shift+S | `plugin:screen-toolkit toggle` | `screenshot-region` |
| XF86AudioPlay | `media playPause` | `media toggle` |
| XF86AudioStop | `media stop` | `media stop` |
| XF86AudioPrev | `media previous` | `media previous` |
| XF86AudioNext | `media next` | `media next` |
| XF86MonBrightnessUp | `brightness increase` | `brightness-up` |
| XF86MonBrightnessDown | `brightness decrease` | `brightness-down` |

Estado de los cuatro atajos que se marcaron "a confirmar" (resuelto el 2026-12-08, en la primera
sesión v5 y con evidencia del propio binario): el historial de notificaciones (
`panel-toggle control-center notifications`) funciona; el calendario no tenía un panel propio
—el binario lista los ids disponibles (`clipboard, control-center, launcher, polkit, session,
setup-wizard, test, tray-drawer, wallpaper`) y `example.toml` declara `[control_center.calendar]`
como pestaña— así que pasa a `panel-toggle control-center calendar`, que es además el comando que
la documentación upstream del widget de reloj usa para su clic izquierdo; bluetooth y red
conservan `bluetooth-toggle` y `wifi-toggle`, que existen pero alternan la radio en vez de abrir
un panel, porque v5 no ofrece panel para ellos.

S5. PAM: la v5 resuelve el servicio PAM en tiempo de compilación (opción meson `pam_service`,
declarada en `meson_options.txt` con valor por defecto `login`), así que el nombre del servicio
es parte del binario y no del entorno de sesión: la variable `NOCTALIA_PAM_SERVICE` de v4 ya no
existe (v5 solo lee `NOCTALIA_PAM_HELPER_PATH`). Los dos hosts usan el mismo binario construido
con el servicio mínimo `noctalia-lock` (`pkgs.noctalia` con `-Dpam_service=noctalia-lock` en
`packages.noctaliaLock`), porque el valor por defecto `login` solo funciona donde existen los
módulos del stack de login: el de NixOS usa módulos que el pam de nixpkgs sí trae, y el de
gear5th/Debian referencia además `pam_cap` y `pam_systemd`, que no trae (el motivo por el que el
repo mantiene el servicio mínimo). Para que ese binario pueda desbloquear en chopper, el servicio
se declara de forma nativa: `security.pam.services.noctalia-lock = { }` en
`modules/features/pam.nix` (`flake.nixosModules.pam`, importado por chopper). En gear5th lo sigue
escribiendo `scripts/fix-pam-unix-chkpwd.sh`, ahora como requisito del binario y no como opción.
El helper `noctalia-pam-helper` requiere `unix_chkpwd` con setuid, que en chopper ya existe
(`/run/wrappers/bin/unix_chkpwd`).

S6. La configuración declarativa de v5 es TOML en `~/.config/noctalia/config.toml`, y lo que la
GUI guarda vive en `~/.local/state/noctalia/settings.toml` (estado runtime, no declarativo).
`modules/features/noctalia.json` (634 líneas, formato v4: `settings.json` con claves
`appLauncher`, `bar`, ...) no es convertible mecánicamente a v5: queda archivado como referencia
y se retira el script `sync-noctalia` y su alias, que apuntaban al esquema v4. v5 arranca con sus
valores por defecto; el reajuste se hace en la GUI de v5.

S7. gear5th (Debian, home-manager standalone) queda sobre las versiones nuevas: su `pkgs` viene
del mismo input `nixpkgs` (S1), `homeConfigurations.gear5th.activationPackage` debe evaluar y
construir, y sus módulos compartidos (`flake.homeModules.*`, incluido `niri` y `noctalia`) deben
funcionar con el pin nuevo. No se migran a versiones nuevas los pines dedicados: `nixpkgs-orca`
(al que apunta `orcaslicer`), `nixpkgs-pi` (pi/gentle-pi) y `nixpkgs-pnpm` conservan su rol.

S8. `system.autoUpgrade` se desactiva (`system.autoUpgrade.enable = false`) por decisión del
usuario: hoy la unidad semanal muere con `error: file 'nixos-config' was not found in the Nix
search path` porque el sistema es flake-based y no está fijado `system.autoUpgrade.flake`; en
lugar de autoactualizar, la actualización queda como paso deliberado y documentado en
`docs/chopper.md`: `nix flake update nixpkgs home-manager sops-nix`, `nix flake check` y
`sudo nixos-rebuild switch --flake .#chopper`.

S9. La documentación que describe versiones, comandos y flujos afectados queda al día:
`docs/chopper.md`, `docs/gear5th.md`, `docs/gear5th-support.md` (menciones a `settings.json`,
`sync-noctalia`, unidad `noctalia-shell`, `/etc/pam.d/noctalia-lock`) y `README.md`.

S10. Verificación obligatoria antes de dar el trabajo por cerrado: `nix flake check` en verde,
construcción de `nixosConfigurations.chopper` y de `homeConfigurations.gear5th` con los pines
nuevos, y arranque del sistema nuevo con `nixos-rebuild boot` + reinicio. Los efectos que solo se
observan en sesión gráfica (atajos de niri, panel de noctalia, lockscreen con PAM) se verifican
en la primera sesión v5 y se reportan como verificados o pendientes, nunca como aprobados por
haber construido.

## Tasks

- T1 (S1, S2) Bump de `flake.nix` y `flake.lock`: nixpkgs a nixos-26.11, home-manager a
  release-26.11, sops-nix a una revisión con `buildGoModule`. Route: writer. Commit: 1.
- T2 (S3, S6) Migrar noctalia a v5: `modules/features/noctalia.nix` usa `pkgs.noctalia`, retira
  el wrapper y `sync-noctalia`, archiva `noctalia.json` y adapta el supervisor de gear5th.
  Route: writer. Commit: 1.
- T3 (S4) Reescribir los atajos de `modules/features/niri.nix` a `noctalia msg`. Route: writer.
  Commit: 2.
- T9 (S5, S6) Un solo binario con el servicio `noctalia-lock` (`packages.noctaliaLock`) usado por
  ambos hosts, más `security.pam.services.noctalia-lock = { }` declarado en
  `modules/features/pam.nix` e importado por chopper; corregir el chequeo obsoleto de
  `scripts/bootstrap-gear5th.sh:188` y los comentarios/referencias v4 de
  `scripts/fix-pam-unix-chkpwd.sh` y `docs/gear5th-support.md`. Route: writer. Commit: 2.
- T5 (S7) Verificar gear5th con los pines nuevos (`homeConfigurations.gear5th`). Route: inline +
  verifier. Commit: 3.
- T6 (S8) `system.autoUpgrade`: fijar `flake` o desactivar, con la decisión registrada. Route:
  writer. Commit: 3.
- T7 (S9) Documentación al día. Route: writer (con T2/T3/T5). Commits: 1-3.
- T8 (S10) Verificación final: `nix flake check`, builds de ambos hosts, `nixos-rebuild boot` y
  reinicio; dejando explícito qué solo se puede verificar en sesión gráfica. Route: inline.

## Log

- L1 (usuario): "Hay alguna actualizacion de nixos a la que me recomiendes actualizar este
  equipo?"
- L2 (usuario, autorización): "si preparalo asi, migra a v5 de noctalia, considera tambien que
  para gear5th tambien se requiere migrar a versiones nuevas."
- L3 (evidencia medida, sonda en copia temporal en /tmp, sin tocar el repo): pin actual
  `3ed67ec` (2026-09-02, `26.11.20260902.3ed67ec`, "Zokor"); destino `dd3cfca` (2026-12-03) que
  es el rev publicado por el canal `nixos-26.11`. Con el pin nuevo el eval del sistema falla en
  `noctalia-shell` y en `buildGo125Module`; con `sops-nix` al día y noctalia resuelto, evalúa
  limpio: 576 derivaciones locales + 2426 rutas a descargar (4.9 GiB). Kernel en uso 7.2.2 →
  7.3.7; NVIDIA 595.99.02 → 620.73.04; nix 2.34.8 → 2.35.6; firefox 155.0 → 161.0.1.
- L4 (evidencia del inventario IPC v5): `noctalia msg --help` del binario 5.6.0 construido desde
  nixos-26.11 (`/nix/store/4mp14nqqvyqpw2zvh91lhlvrh55jfibk-noctalia-5.6.0/bin/noctalia`) y las
  páginas `docs/user/ipc/*` de `noctalia-dev/noctalia`. Confirmado: `panel-toggle`, `bar-toggle`,
  `notification-dnd-toggle`, `theme-mode-toggle`, `caffeine-toggle`, `media *`, `brightness-up/down`,
  `session lock`, `screenshot-region`. No documentado: ids de panel para historial de
  notificaciones, bluetooth, red y calendario (S4, "a confirmar").
- L5 (sonda de snooping previa, sin cambios): el repo usa overlays de `antigravity-nix` y
  `claude-code`, y `boot.kernelPackages = pkgs.linuxPackages_latest`; parte del trabajo local de
  build viene de ahí. Observación sin acción: el comentario del pin `nixpkgs-orca` (dice que el
  pin principal trae orca-slicer 2.3.2) ya es falso, el principal trae 2.4.2; revisar ese pin es
  trabajo aparte, no forma parte de esta migración.
- L6 (verificación independiente de T1-T3, 2026-12-08): S1, S2, S3, S4 y las partes
  noctalia/v4 de S9 verificadas. Evidencia reproducida: drv de chopper
  `zf6qy50hhw1y71ky1b11vxsrksfmvpjh-nixos-system-chopper-26.11.20261205.c8885d2.drv`, drv de
  gear5th `3dad4vhlid96xwn9vijfspbwlzh8vv6j-home-manager-generation.drv`, `nix flake check` con
  "all checks passed!", dry-run con 575 derivaciones locales y 2393 rutas a descargar (4.9 GiB),
  y `noctalia-shell-4.7.7` ausente del cierre con `noctalia-5.6.0` presente. S6 NO se cumple:
  `scripts/bootstrap-gear5th.sh:188` todavía comprueba `~/.config/noctalia/settings.json`. Otras
  referencias v4 pendientes: `scripts/fix-pam-unix-chkpwd.sh:27,87-96,114`,
  `modules/hosts/chopper/configuration.nix:105-106`, `docs/gear5th-support.md:379`,
  `modules/features/pam.nix:6`. Hallazgo de riesgo: el `noctalia-pam-helper` del binario 5.6.0
  contiene el literal `login` y no lee `NOCTALIA_PAM_SERVICE`; en gear5th el stack `login` de
  Debian referencia módulos que el pam de nixpkgs no trae, así que unificar en `login` habría
  roto el desbloqueo en gear5th.
- L7 (decisión derivada de L6): se reescribe S5 para no unificar en `login`, y se añade T9; T4
  queda absorbida por T9.
- L15 (2026-12-08, después de la primera sesión v5): el usuario publicó la rama y añadió desde
  gear5th `eed847c fix(noctalia): skip the icon cache test that flakes on coarse timestamps`, que
  excluye el test `icon_resolver_cache` con el `disabledTests` de meson en `packages.noctaliaLock`.
  Verificado que alcanza a chopper: es el mismo paquete que lanza el wrapper de niri, así que la
  derivación del sistema cambia (`1dirqfihn…` → `2b9qn97i…`) y el próximo switch de chopper
  recompilará noctalia (~25 min, medidos), sin cambio de comportamiento porque la exclusión es solo
  de la fase de check; a cambio chopper deja de arrastrar el flake de reloj grueso que podía hacer
  fallar ese build. El commit de Firefox en `main` (`365198e`) es host-local de gear5th y no afecta
  a chopper. `eed847c` se integró en la rama local con merge limpio (`149c4fe`) y se publicó:
  `origin/feat/nixpkgs-26.11-noctalia-v5` = `149c4fe`.
- L14 (revisión nativa, 2026-12-08): lineage `review-4e6a31c6fa639d70`, tier high, cuatro lentes
  (risk, resilience, readability, reliability) sobre el rango commiteado `main..HEAD` — 15
  archivos, 1767 líneas —; resultado **approved** y autoridad quemada
  (`gentle-ai.review-acknowledged/v1`). Seis hallazgos **no bloqueantes**, ninguno abrió corrección:
  R2-001 y R2-002 (comentarios obsoletos en `niri.nix:177` y `:187` después de confirmarse los
  atajos), R2-003 (`docs/gear5th-support.md:385`, aclarar que el archivo de servicio es requisito),
  R3-001 y R4-media-command-collapse (`niri.nix:328`, la equivalencia de `media toggle` con el
  `playPause` de v4) y R4-supervisor-liveness-probe (`noctalia.nix:33`, la sonda `pgrep` del
  supervisor, demasiado laxa para una comprobación de vida). Los seis se corrigen o documentan como
  trabajo posterior en la misma rama. La entrega sigue la política ordinaria del repositorio:
  merge, push y PR son decisión del usuario.
- L13 (cierre, 2026-12-08): el usuario confirma en sesión que todos los atajos funcionan, con la
  corrección del calendario aplicada. T8 queda cerrada: `nix flake check` en verde, configuración
  de chopper y home de gear5th evaluadas y construidas, sistema nuevo arrancado y comportamiento en
  sesión verificado (lockscreen, paneles y los veintiún atajos de noctalia). Nada pendiente de
  verificación; la rama queda lista para que el usuario decida merge, push o PR.
- L12 (prueba en sesión, 2026-12-08, reportada por el usuario): "El unico atajo que no funciono es
  el del calendario". El resto de la migración quedó bien en la sesión v5: lockscreen, paneles y los
  otros tres atajos. Se reabre T3 para corregir solo esa fila de S4: la causa no era el id de un
  panel sino la forma del comando, porque el calendario es una pestaña del centro de control
  (`[control_center.calendar]` en `example.toml`, y `panel-toggle control-center calendar` en la
  documentación del widget de reloj). `Mod+Alt+C` pasa a esa forma.
- L11 (evidencia del artefacto compilado, 2026-12-08): el binario construido con el servicio PAM
  horneado es `/nix/store/b1w7mn21cd8z9k7fz2mwv4mdmpdyb6j7-noctalia-5.6.0` y su
  `libexec/noctalia/noctalia-pam-helper` contiene la cadena `noctalia-lock` (comprobado con
  `strings`), no el `login` del paquete por defecto. El wrapper que lo lanza es
  `/nix/store/hjzm97jfjd10hbij6pwjgg9g16mf6xsr-niri-26.04`, y `nix flake check` vuelve a pasar
  sobre el árbol final. Queda verificado todo lo verificable sin sesión gráfica; el arranque y las
  pruebas en sesión siguen en T8.
- L10 (decisión del usuario, 2026-12-08): ante la pregunta de T6 eligió "Desactivarlo y dejar la
  actualización manual". Se implementa S8 con `system.autoUpgrade.enable = false` y el flujo manual
  documentado en `docs/chopper.md`.
- L9 (commits y verificación, 2026-12-08): unidad 1 en `d2c822f` (flake, noctalia v5, atajos de
  niri, docs), 384 líneas; unidad 2 en `0471e4e` (PAM con un solo binario y servicio declarado,
  scripts y docs); unidad 3 en `a491b4d` (autoUpgrade off y flujo manual documentado, T6/S8).
  Total de la rama: 467 líneas, por encima del límite de revisión de ~400 líneas, cruzado aquí:
  lo que siga se entrega como rebanada aparte (la verificación final T8 no añade archivos, solo
  evidencia).
  T5 verificado con dry-run de `homeConfigurations.gear5th.activationPackage`: 59 derivaciones
  locales y 719 rutas de descarga (1.5 GiB), sin errores de evaluación. En el camino quedó
  constancia de que el pin de nixpkgs trae un alias eliminado (`pkgs.kanidm`), que solo se fuerza
  al volcar `security.pam.services.*` y no afecta a la construcción del sistema (el drv del
  toplevel y el de gear5th evalúan bien); es un problema latente de nixpkgs, no de este repo.
- L8 (diseño final de T9): se descarta construir dos binarios (uno por host) porque obligaba a
  parametrizar por host el wrapper de niri, que es código compartido. En su lugar, un solo binario
  con `pam_service=noctalia-lock` para ambos hosts y el servicio mínimo declarado en NixOS
  (`security.pam.services.noctalia-lock = { }` en `modules/features/pam.nix`, importado por
  chopper). Verificado que el sistema y el home de gear5th siguen evaluando
  (`nixos-system-chopper-26.11.20261205.c8885d2.drv` y
  `home-manager-generation.drv`), y que la entrada existe en el árbol de `/etc` del sistema
  (`...-pam.d/noctalia-lock`). No verificado: el contenido exacto del archivo generado y el
  desbloqueo real, que solo se prueban en la primera sesión; el camino de recuperación es una TTY
  (`/etc/pam.d/login` intacto) más `nixos-rebuild --rollback switch`.
