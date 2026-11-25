{ ... }: let
  # Arduino IDE 2.3.10 as nixpkgs ships it: the upstream AppImage running inside
  # a bwrap FHS environment (`pkgs.arduino-ide`). It brings its own `arduino-cli`,
  # language server and Java toolchain, so no FHS wrapper is written here.
  #
  # FOUR defects of that environment were observed on gear5th; each is repaired
  # in the wrapper below instead of in nixpkgs:
  #
  # 1. EPIPE on stdout. Launched from a graphical launcher, the launcher owns the
  #    read end of the app's stdout and exits immediately, so the pipe is closed.
  #    The IDE backend keeps logging through `console.*` in the Electron main
  #    process, the write fails, and the uncaught `Error: write EPIPE` produces the
  #    "A JavaScript error occurred in the main process" dialog instead of a
  #    usable IDE. Reproduced with `gtk-launch arduino-ide` (the exact path the
  #    desktop entry uses); opening it from a terminal worked, which is why this
  #    only showed up from the launcher. Fixed by pointing stdout/stderr at a log
  #    file, which also keeps the crash evidence the terminal used to show.
  #
  # 2. `spawn ps ENOENT`. Inside the bwrap env `/bin` is a symlink to `/usr/bin`,
  #    and that `usr/bin` has no `ps`; the rootfs's own `bin/ps` (procps 4.0.4) is
  #    shadowed by the symlink. The IDE uses `ps` for process-group bookkeeping and
  #    on the quit path, so the shutdown throws before finishing and leaves a
  #    windowless process behind. A leftover process then makes every later launch
  #    look dead, because the new invocation only talks to the old instance.
  #    Fixed by putting `procps` on PATH (the /nix store is bind-mounted, so the
  #    nix-built `ps` is reachable from inside the env).
  #
  # 3. `libxkbfile.so.1` missing, so the native keymap module fails to load
  #    (`Cannot read properties of null (reading 'getKeyMap')`) and keyboard layout
  #    detection is dead. Fixed by adding `libxkbfile` to LD_LIBRARY_PATH.
  #
  # 4. Silent death when the launcher execs the binary directly. The packaged
  #    `bin/arduino-ide` is a bwrap script, and the sandbox is set up with
  #    `--die-with-parent`, so it dies as soon as its parent goes away. A launcher
  #    that hands the binary to a short-lived process (niri's own spawn path does:
  #    the process it starts is left as the scope leader and the intermediate
  #    exits immediately) therefore kills the IDE before it prints a single line:
  #    the window never appears, the log is empty, and nothing else reports the
  #    failure. Reproduced with `niri msg action spawn -- arduino-ide` (0
  #    processes, 0-byte log) while `niri msg action spawn-sh -- arduino-ide`
  #    worked. Fixed by running the packaged launcher as a CHILD of this script
  #    instead of `exec`-ing it, so a live parent always exists, and by logging a
  #    launch banner with the exit code, so a silent death is diagnosable.
  #
  # `share` is kept as a symlink to the package's own tree so the launcher entry
  # and the icon still exist; the desktop file's `Exec=arduino-ide %U` resolves
  # through PATH to this wrapper.
  #
  # The classic `pkgs.arduino` (1.8.19, built from source) is deliberately NOT
  # installed: it is the retired 1.x IDE, and its board and library managers were
  # superseded by the 2.x UI. One IDE, not two.
  #
  # Runtime state stays user-owned, so nothing is modelled with `home.file`:
  #   ~/.arduino15            board cores, downloaded tools, package index
  #   ~/Arduino               sketches
  #   ~/.arduinoIDE           the bundled arduino-cli config
  #   ~/.config/arduino-ide   app settings
  #   ~/.local/state/arduino-ide/arduino-ide.log   stdout/stderr of the app
  # The AVR core (`arduino:avr` 1.8.6, which carries `avrdude` and the Uno's
  # `optiboot` bootloader) is already installed for this user; the Board Manager
  # fetches any other core on demand, so the first use of a new board needs network.
  #
  # USB access is a system-layer concern and Debian already solves it: the ATmega
  # and CH340 ports are root:dialout with a logind ACL for the seat user, so
  # `ejverat` can open `/dev/ttyUSB0` and `/dev/ttyACM0` without extra udev rules.
  # If a future device node ever arrives without that ACL, the fix is
  # `sudo usermod -aG dialout ejverat` plus a re-login, not a repo change.
  #
  # Wayland: the AppImage is Electron and runs through XWayland (present in the
  # niri session, `DISPLAY=:0`), which is why no `ELECTRON_OZONE_PLATFORM_HINT`
  # wrapper is added. Forcing native Wayland on Electron is per-version fragile,
  # and the IDE has no wayland-specific behaviour worth it.
  # The launcher script the desktop entry ends up running. Written with
  # `writeShellScript` so it is a store file with a real shebang, and runs the
  # packaged launcher as a CHILD (no `exec`) instead of replacing itself: see the
  # note about the bwrap parent in the header comment.
  arduinoLaunch = pkgs:
    pkgs.writeShellScript "arduino-ide-launch" ''
      export PATH=${pkgs.lib.makeBinPath [pkgs.procps]}:$PATH
      export LD_LIBRARY_PATH=${pkgs.lib.makeLibraryPath [pkgs.xorg.libxkbfile]}''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}

      state="''${XDG_STATE_HOME:-$HOME/.local/state}/arduino-ide"
      mkdir -p "$state" || exit 1
      exec >>"$state/arduino-ide.log" 2>&1

      printf '=== %s launch: %s\n' "$(date -Is)" "$*"
      ${pkgs.arduino-ide}/bin/arduino-ide "$@"
      rc=$?
      printf '=== %s exit: %s\n' "$(date -Is)" "$rc"
      exit "$rc"
    '';

  arduinoIde = pkgs:
    pkgs.runCommandLocal "arduino-ide-${pkgs.arduino-ide.version}-launcher" {} ''
      mkdir -p $out/bin
      ln -s ${arduinoLaunch pkgs} $out/bin/arduino-ide
      ln -s ${pkgs.arduino-ide}/share $out/share
    '';
in {
  # gear5th carries the board: it is the host with `/dev/ttyUSB0` attached (a
  # CH340 USB-serial bridge, i.e. an Uno clone with the 16U2 replaced by the
  # cheaper QinHeng chip), so the shared user layer installs the IDE there.
  flake.homeModules.arduino = { pkgs, ... }: {
    home.packages = [(arduinoIde pkgs)];
  };

  # Exported for chopper so the other host can opt in later without moving the
  # package definition. Not registered there: the board lives on gear5th.
  flake.nixosModules.arduino = { pkgs, ... }: {
    environment.systemPackages = [(arduinoIde pkgs)];
  };
}
