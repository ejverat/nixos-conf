{
  self,
  inputs,
  ...
}: let
  # gear5th is Debian (non-NixOS): home-manager standalone drives the whole
  # user configuration from this flake's shared home modules. System-level
  # concerns (kernel, drivers, services, boot) stay with Debian.
  system = "x86_64-linux";
  # Shared manual-import policy (allowUnfree). See modules/lib/_pkgs.nix.
  pkgs = (import ../../lib/_pkgs.nix) inputs.nixpkgs system;

  # Browsers on this host are nixpkgs packages, so they run nixpkgs' glibc, and
  # that glibc does not search Debian's /usr/lib/x86_64-linux-gnu for NSS modules
  # (nixpkgs' glibc also ignores the host's ld.so cache and preload). Debian's own
  # ssh, getent, ping and curl resolve `.local` names through apt's libnss-mdns;
  # the browsers cannot, so the `mdns4_minimal` entry in /etc/nsswitch.conf never
  # loads for them, resolution falls through to `dns`, and every `.local` name
  # fails with ERR_NAME_NOT_RESOLVED while the terminal resolves it fine.
  #
  # Exporting the store's nss-mdns on LD_LIBRARY_PATH is enough for the browser's
  # glibc to find the module; the shim below does that and then execs the packaged
  # launcher. Same technique as the arduino-ide launcher in
  # modules/features/arduino.nix.
  #
  # Measured on this host with Firefox 161.0.1 and Chromium 158.0.8127.107 over
  # the LAN, against `dietpi.local` (192.168.1.118, Transmission on 9091):
  #   packaged launcher, headless                 -> ERR_NAME_NOT_RESOLVED
  #   the same launcher with the shim's env       -> page loads (401 auth page)
  # Debian's /usr/bin/curl, /usr/bin/python3, ssh and ping resolve it either way.
  #
  # Both helpers are applied only where a browser is *installed*, never as an
  # overlay on pkgs.firefox/pkgs.chromium: nixpkgs' electron, which pkgs.slack
  # pulls in, calls `chromium.override { upstream-info = ...; }` and a
  # symlinkJoin has no `override`, so an overlay there failed evaluation for the
  # whole configuration. Every other consumer of those attributes stays intact.
  # Host-local by construction: chopper (NixOS) never imports this file, and
  # `services.avahi.nssmdns4` already wires the module for it.
  mdnssScript = bin: pkg:
    pkgs.writeShellScript "${bin}-mdnss" ''
      export LD_LIBRARY_PATH=${pkgs.lib.makeLibraryPath [pkgs.nssmdns]}''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}
      exec ${pkgs.lib.getExe' pkg bin} "$@"
    '';

  # Every install path goes through this, including the launchers whose upstream
  # package stays in the profile: `home.packages` is merged by buildEnv, which
  # merges directories and rejects a bare file (`<script> is a file and can't be
  # merged into an environment`), so the shim must live inside a `bin/` tree — the
  # join below is that tree.
  # The upstream browser with its launchers replaced by the shim, packaged as one
  # derivation so its desktop entries, icons and every other file still come from
  # upstream. Replacing the launcher instead of using `wrapProgram` is deliberate:
  # nixpkgs' firefox launcher already execs a `bin/.firefox-wrapped`, and the shim
  # keeps the real launcher address absolute, so nothing depends on `$0`'s
  # directory.
  wrapBrowser = pkg: bins:
    pkgs.symlinkJoin {
      name = "${pkg.name}-mdnss";
      paths = [pkg];
      postBuild = ''
        ${pkgs.lib.concatMapStrings (bin: ''
          rm -f "$out/bin/${bin}"
          ln -s ${mdnssScript bin pkg} "$out/bin/${bin}"
        '') bins}

        # Some upstream desktop entries name the packaged binary by absolute path
        # (Google Chrome does), and such a launch never sees the shim's
        # LD_LIBRARY_PATH. Rebuild that directory from the upstream files with the
        # paths pointed at this package's own bin, which is the shim. Rebuilt
        # rather than edited in place because the joined directory can itself be a
        # symlink into the read-only store (chromium's is), where nothing can be
        # written; the sources are read from the upstream package directly.
        if [ -d ${pkg}/share/applications ]; then
          rm -rf "$out/share/applications"
          install -d "$out/share/applications"
          for f in ${pkg}/share/applications/*.desktop; do
            [ -e "$f" ] || continue
            sed "s|${pkg}/bin/|$out/bin/|g" "$f" > "$out/share/applications/$(basename "$f")"
          done
        fi
      '';
    };

  # Host identity and minimal base. Kept inline (not a separate .nix file):
  # import-tree turns every .nix under modules/ into a flake-parts module, and
  # a home-manager module like this one would be mis-evaluated there.
  hostModule = { pkgs, lib, flakeSelf, ... }: {
    # The shared zsh module provides plugins/rc symlinks; the standalone host
    # installs the portable wrapper (it is also the login shell binary, so it
    # must stay in this profile for GC safety).
    nixosConf.zsh.wrapper =
      flakeSelf.packages.${pkgs.stdenv.hostPlatform.system}.myZshPortable;

    home.username = "ejverat";
    home.homeDirectory = "/home/ejverat";
    home.stateVersion = "26.11"; # matches the master home-manager release

    # Firefox from the nixpkgs pin (release channel, 155.0 today) — the only
    # `firefox` on this host since Debian's `firefox-esr` shim was purged.
    #
    # Host-local on purpose, not a shared flake.homeModules: chopper already
    # installs the same package system-wide (see modules/hosts/chopper), so a
    # shared module would duplicate it there. Repo policy keeps edits to
    # modules/features/* on the chopper side anyway.
    #
    # The Debian package was purged on 2026-12-07 (user decision): it owned
    # /usr/bin/firefox and /usr/lib/firefox-esr through a dpkg diversion, and
    # launching it over the profile 155 had already migrated only produced
    # Firefox's older-version dialog. What is left to care about is the profile:
    # Firefox would otherwise open the empty `default` stub instead of the real
    # default-esr one. See odd/tasks/firefox-gear5th.md.
    #
    # Precedence comes from the portable zsh (its .zshenv puts
    # ~/.nix-profile/bin ahead of /usr/bin) and from `targets.genericLinux`, which
    # puts ~/.nix-profile/share in XDG_DATA_DIRS so launchers list this package's
    # `firefox.desktop`.
    #
    # firefox is installed here, so it is replaced outright: one package, no
    # buildEnv collision and nothing that depends on PATH order. The shim only
    # changes the launcher; `firefox.desktop` and the icons still come from the
    # packaged browser.
    home.packages =
      with pkgs; [
        (wrapBrowser firefox ["firefox"])
        git
        ripgrep
      ]
      ++ [
        # chromium and google-chrome are installed by the shared home modules, which
        # keep the upstream package in the list. `hiPrio` is the documented buildEnv
        # mechanism for winning a per-file collision: this wrapped copy wins both the
        # launchers and the desktop entries, so no GUI launch can fall back to an
        # unshimmed binary, while upstream still supplies every non-colliding file.
        (lib.hiPrio (wrapBrowser pkgs.chromium ["chromium" "chromium-browser"]))
        (lib.hiPrio (wrapBrowser pkgs.google-chrome ["google-chrome" "google-chrome-stable"]))
      ];

    # Every other Nix binary on this host has the same defect the browsers were
    # measured with (nixpkgs' git failed `dietpi.local` before this change), so the
    # module path is exported for the whole session instead of wrapping tools one by
    # one. That directory holds only libnss_*.so.2, so it cannot shadow anything
    # else. Processes started by the systemd user manager do not inherit this,
    # which is why the lan-mouse unit sets it explicitly below.
    home.sessionVariables.LD_LIBRARY_PATH = lib.makeLibraryPath [pkgs.nssmdns];

    # `home.sessionVariables` only reaches shells that source the profile script
    # (and only shells started after the switch: the file guards itself with
    # `__HM_SESS_VARS_SOURCED`, so every child of a shell that already sourced an
    # older generation keeps the old environment). The systemd user manager reads
    # `environment.d` instead, which is what niri runs under here, so declaring the
    # same value there covers GUI applications started by the session. Both take
    # effect on the next login, which is why the launchers above are wrapped as
    # well: those work in the session that is already running.
    systemd.user.sessionVariables.LD_LIBRARY_PATH = lib.makeLibraryPath [pkgs.nssmdns];

    # The other side of the KVM pair: gear5th sits to the right of chopper, so
    # chopper is the peer on the left. Seeded into
    # ~/.config/lan-mouse/config.toml only when that file is missing; after that
    # lan-mouse owns the file. Both backends are pinned because niri has neither
    # an EIS server (libei) nor an InputCapture portal, which is what
    # lan-mouse's auto-detection would try first.
    nixosConf.lan-mouse.config = ''
      capture_backend = "layer-shell"
      emulation_backend = "wlroots"
      port = 4242

      [[clients]]
      position = "left"
      hostname = "chopper.local"
      activate_on_startup = true
      # Fallback for when mDNS does not answer. chopper's wlo1 address is a DHCP
      # lease, so reserve it on the router rather than letting this list drift.
      ips = ["192.168.1.166"]
    '';

    # lan-mouse's daemon is started by the systemd user manager from an absolute
    # store path, so neither the session variable above nor a wrapped launcher in
    # the profile reaches it: its own environment needs this host's Debian mDNS
    # module for `chopper.local` to resolve. The `ips` fallback in the config above
    # stays valid, it just stops being load-bearing. The unit belongs to the shared
    # lan-mouse module (chopper-owned); this only adds the variable, host-locally.
    systemd.user.services.lan-mouse.Service.Environment =
      "LD_LIBRARY_PATH=${lib.makeLibraryPath [pkgs.nssmdns]}";

    # Exposes the `home-manager` CLI in the nix profile after the first
    # activation, so later switches are `home-manager switch --flake .#gear5th`.
    programs.home-manager.enable = true;

    # Non-NixOS hosts get none of the XDG plumbing a NixOS system profile
    # provides. This is what puts `$HOME/.nix-profile/share` (and the default
    # nix profile) into XDG_DATA_DIRS, which is where GTK looks for
    # `themes/<name>` and where desktop launchers look for applications. It is
    # a hard prerequisite for `flake.homeModules.gtk` and for Nix `.desktop`
    # entries to be visible at all, and it is also what makes the profiles'
    # share dirs reach systemd user services via sessionVariables.
    #
    # It only wires `hm-session-vars.sh` into bash; the portable zsh wrapper
    # sources it as well, because zsh is this host's login shell and starts the
    # niri session.
    targets.genericLinux.enable = true;
  };
in {
  flake.homeConfigurations.gear5th = inputs.home-manager.lib.homeManagerConfiguration {
    inherit pkgs;

    # The shared feature modules (modules/features/*.nix) are evaluated in
    # home-manager's own module system, which only sees what this call injects.
    # flakeSelf gives them access to this flake's perSystem packages (the
    # wrapper-modules outputs) and flakeInputs their pinned inputs.
    extraSpecialArgs = {
      flakeSelf = self;
      flakeInputs = inputs;
    };

    modules = [
      self.homeModules.dotfiles
      self.homeModules.gh
      self.homeModules.hyprpicker
      self.homeModules.kanshi
      # Shared mouse/keyboard with chopper (software KVM over the LAN). Both
      # hosts import the same module; the per-host side of the pair is the
      # nixosConf.lan-mouse.config value set in hostModule above.
      self.homeModules.lan-mouse
      self.homeModules.chromium
      self.homeModules.google-chrome
      self.homeModules.slack
      self.homeModules.teams
      self.homeModules.neovim
      self.homeModules.wezterm
      self.homeModules.tmux
      self.homeModules.zsh
      self.homeModules.niri
      self.homeModules.noctalia
      self.homeModules.pi
      # Provider keys: sops decrypted as the user with the age identity derived
      # from ~/.ssh/id_ed25519, rendered to ~/.config/pi-provider-keys.env (the
      # portable zsh sources it) instead of chopper's root-rendered /run/secrets.
      self.homeModules.secrets
      # Nix-built pi ecosystem: gentle-pi (harness) and engram (memory). The
      # activations merge the store paths into ~/.pi/agent/settings.json, which
      # pi owns at runtime, exactly like chopper's system activations do.
      self.homeModules.gentle-pi
      self.homeModules.engram
      # Native OrcaSlicer 2.4.2 from the dedicated nixpkgs-orca pin, replacing
      # the Flatpak install that owned the print profiles.
      self.homeModules.orcaslicer
      # Seeds the vendored print presets into the app's writable data dir, only
      # when one is missing, and never overwrites what the GUI has edited.
      # Repo-side changes and GUI captures go through scripts/slicer-presets.sh.
      self.homeModules.orcaslicer-presets
      # Native PrusaSlicer from the main nixpkgs pin. No GTK module of its own
      # and no pin of its own; see the module for why both are deliberate.
      self.homeModules.prusaslicer
      # Seeds the vendored PrusaSlicer presets into the application's writable
      # config directory, only when one is missing, exactly like OrcaSlicer's.
      self.homeModules.prusaslicer-presets
      # Native FreeCAD from the main nixpkgs pin. No GTK module: FreeCAD is Qt, so
      # the global GTK theme does not apply to it. See the module.
      self.homeModules.freecad
      # Arduino IDE 2.x for the Uno attached to this host (`/dev/ttyUSB0`, CH340).
      # Cores, sketches and settings stay user-owned in ~/.arduino15, ~/Arduino
      # and ~/.config/arduino-ide. See the module.
      self.homeModules.arduino
      # Global GTK theme, so GTK applications resolve a real theme instead of
      # silently falling back to Adwaita light. Depends on the
      # targets.genericLinux in hostModule above putting the nix profile's share
      # dir into XDG_DATA_DIRS.
      self.homeModules.gtk
      hostModule
    ];
  };
}