{ self, inputs, ... }:
{

	flake.nixosModules.niri = { config, pkgs, lib, ... }: {
		programs.niri = {
			enable = true;
			package = self.packages.${pkgs.stdenv.hostPlatform.system}.myNiri;
		};
		# noctalia's BrightnessService shells out to brightnessctl for the
		# internal panel, and the XF86MonBrightness binds go through noctalia.
		environment.systemPackages = [ pkgs.brightnessctl ];
	};

	# Portable user layer (non-NixOS hosts): install the same config-baked niri
	# package into the user profile. No display manager on Debian can load
	# nix-store wayland sessions, so the portable zsh wrapper starts it from
	# tty1 (see myZshPortable). GPU/DRM vs the Debian kernel drivers is the
	# early validation area on gear5th.
	flake.homeModules.niri = { pkgs, flakeSelf, ... }: {
		home.packages = [
			flakeSelf.packages.${pkgs.stdenv.hostPlatform.system}.myNiri
			# The wrapper config enables xwayland-satellite, which execs
			# `Xwayland` from PATH. On NixOS the system profile provides it;
			# on a standalone session there is no system profile, so bring it
			# explicitly or X11 apps (wezterm with enable_wayland=false)
			# silently get no Xwayland.
			pkgs.xwayland
			# noctalia's BrightnessService shells out to brightnessctl for the
			# internal panel, and the XF86MonBrightness binds go through noctalia.
			pkgs.brightnessctl
			# GL drivers for the /run/opengl-driver tree that nixpkgs' libgbm
			# and libglvnd look for (scripts/fix-opengl-driver.sh points the
			# tree here). On NixOS this comes from the system profile; in the
			# profile it is also the GC root that keeps the drivers alive.
			pkgs.mesa
		];

		# Display-manager path (scripts/install-niri-session.sh registers the
		# GDM session): niri-session starts the systemd user unit `niri.service`
		# and waits for it. The unit ships with the package (ExecStart points at
		# the config-baked wrapper) and must live in the user manager's search
		# path, which ~/.config/systemd/user is.
		xdg.configFile."systemd/user/niri.service".source =
			"${flakeSelf.packages.${pkgs.stdenv.hostPlatform.system}.myNiri}/share/systemd/user/niri.service";
		xdg.configFile."systemd/user/niri-shutdown.target".source =
			"${flakeSelf.packages.${pkgs.stdenv.hostPlatform.system}.myNiri}/share/systemd/user/niri-shutdown.target";

		# A `home-manager switch` must never restart the running compositor.
		#
		# The unit above is a symlink to the config-baked package unit, so any
		# rebuild that moves the niri wrapper (a changed keybind, a changed
		# spawn-at-startup, a moved noctalia path) changes ExecStart. Home Manager
		# applies unit changes with sd-switch, whose default for an active changed
		# service is stop-start; because niri.service is bound to the session
		# (`BindsTo=graphical-session.target`), that stopped the compositor and the
		# whole session, dropping the user to a tty (incidents recorded in
		# odd/tasks/gear5th-session-gtk.md and odd/tasks/session-safe-switch.md).
		#
		# sd-switch 0.6.4 reads `[Unit] X-SwitchMethod=` from the NEW unit file
		# (src/lib.rs calls new_unit_file.switch_method()) and also merges a
		# `<unit>.d/*.conf` drop-in that lives next to it (src/unit_file.rs
		# collect_overrides). `keep-old` means "leave the active unit alone", which
		# is the only correct method for a compositor: it cannot be hot-swapped,
		# and the new wrapper takes effect at the next session start.
		#
		# The drop-in lands in the generation's home-files, exactly the directory
		# sd-switch diffs; the unit itself stays a symlink to the package, so
		# upstream's unit definition is never duplicated or forked. Real systemd
		# also reads this drop-in and ignores the unknown key, the same way it
		# ignores the directives Home Manager writes into its own units.
		#
		# Written as one escaped line on purpose: Nix's indented-string stripping
		# counts only spaces, so a `''` block here would ship the leading tabs into
		# the unit fragment.
		xdg.configFile."systemd/user/niri.service.d/overrides.conf".text =
			"[Unit]\nX-SwitchMethod=keep-old\n";
	};

	perSystem = { config, pkgs, lib, self', ... }: 
	let
		# niri's hotkey overlay prints the raw command of a spawn bind, and every
		# command here is an absolute store path. spawnSh attaches the title the
		# overlay should show instead of the path; a null title keeps the bind out
		# of the overlay, which is a content-sized dialog with no scroll and no
		# room for every bind on the 768px laptop panel.
		spawnSh = title: cmd: (_: {
			props.hotkey-overlay-title = title;
			content."spawn-sh" = cmd;
		});
		# Same, for the binds that must keep working on the lock screen. A null
		# title hides the bind from the hotkey overlay instead of titling it.
		spawnShLocked = title: cmd: (_: {
			props = {
				hotkey-overlay-title = title;
				allow-when-locked = true;
			};
			content."spawn-sh" = cmd;
		});
		terminalCmd = lib.getExe pkgs.wezterm;

		# The noctalia binary both hosts use. It is built with the minimal
		# `noctalia-lock` PAM service (modules/features/noctalia.nix): the package
		# default (`login`) only works where the login stack's modules exist, which is
		# not the case on gear5th/Debian, where that stack references pam_cap and
		# pam_systemd -- modules nixpkgs' pam does not ship.
		noctaliaCmd = lib.getExe self'.packages.noctaliaLock;
		# Every panel, launcher and OSD lives behind noctalia's IPC, so the binds
		# below stay one line each and share the exact same executable path. v5 uses
		# `noctalia msg <command>`; the v4 `noctalia ipc call ...` form is gone.
		noctaliaIpc = call: "${noctaliaCmd} msg ${call}";
	in
	{
		# Flake-level handle on the GL drivers package the /run/opengl-driver
		# tree must point to on non-NixOS hosts. Resolving it as an output is
		# deterministic (no closure walking) and always matches the pin that
		# also built libgbm/libglvnd for this host:
		#   nix eval --raw .#packages.x86_64-linux.mesaDrivers.outPath
		packages.mesaDrivers = pkgs.mesa;

		packages.myNiri = inputs.wrapper-modules.wrappers.niri.wrap {
			inherit pkgs;
			settings = {

        prefer-no-csd = (_: {});

        spawn-at-startup = [
					noctaliaCmd
				];

        input = {

          keyboard = {
            xkb.layout = "us,latam";
            xkb.options = "grp:win_space_toggle,compose:ralt,ctrl:nocaps";
          };

          touchpad = {
            natural-scroll = (_: {});
            tap = (_: {});
          };

          mouse = {
            accel-profile = "flat";
          };

        };

        layout = {
          gaps = 4;

          focus-ring = {
            width = 2;
          };
        };

        workspaces = let
          settings = {layout.gaps = 5;};
        in {
          "w0" = settings;
          "w1" = settings;
          "w2" = settings;
          "w3" = settings;
          "w4" = settings;
          "w5" = settings;
          "w6" = settings;
          "w7" = settings;
          "w8" = settings;
          "w9" = settings;
        };

        binds = {
          # Shell: launcher, panels and the on-screen displays.
          "Mod+Shift+Slash".show-hotkey-overlay = (_: {});
          "Mod+D" = spawnSh "Run an application" (noctaliaIpc "panel-toggle launcher");
          "Mod+B" = spawnSh "Clipboard history" (noctaliaIpc "panel-toggle clipboard");
          "Mod+A" = spawnSh "Control center" (noctaliaIpc "panel-toggle control-center");
          # v5 has no notifications panel (the panel id list is in the comment on
          # Mod+Alt+C below): this opens the control center on its notifications tab.
          "Mod+N" = spawnSh "Notification history" (noctaliaIpc "panel-toggle control-center notifications");
          "Mod+Shift+N" = spawnSh "Toggle do not disturb" (noctaliaIpc "notification-dnd-toggle");
          "Mod+Shift+B" = spawnSh "Toggle the bar" (noctaliaIpc "bar-toggle");
          "Mod+Shift+D" = spawnSh "Toggle dark mode" (noctaliaIpc "theme-mode-toggle");
          "Mod+Shift+T" = spawnSh "Toggle the idle inhibitor" (noctaliaIpc "caffeine-toggle");
          "Mod+Shift+M" = spawnSh "Media player panel" (noctaliaIpc "media toggle");
          # These three panels stay out of the hotkey overlay (null title): the
          # control center on Mod+A already exposes bluetooth, network and the
          # calendar, and the overlay has no room for them on the 768px panel.
          # v4 opened the bluetooth panel; v5 has no such panel, so this toggles the
          # radio instead.
          "Mod+Alt+B" = spawnSh null (noctaliaIpc "bluetooth-toggle");
          # v4 opened the network panel; v5 has no such panel, so this toggles wifi.
          "Mod+Alt+N" = spawnSh null (noctaliaIpc "wifi-toggle");
          # v5 has no calendar panel: the panel id list from the binary is
          # clipboard, control-center, launcher, polkit, session, setup-wizard,
          # test, tray-drawer, wallpaper. The calendar is a control-center tab, and
          # upstream's clock widget uses exactly this command for its left click.
          "Mod+Alt+C" = spawnSh null (noctaliaIpc "panel-toggle control-center calendar");

          # Session: lock, log out, monitors and the shortcut inhibitor.
          "Super+Alt+L" = spawnSh "Lock the screen" (noctaliaIpc "session lock");
          "Mod+Shift+X" = spawnSh "Session menu" (noctaliaIpc "panel-toggle session");
          "Mod+Shift+E".quit = (_: {});
          "Ctrl+Alt+Delete".quit = (_: {});
          "Mod+Shift+P".power-off-monitors = (_: {});
          "Mod+Escape" = _: {
            # Keep working while a client inhibits shortcuts (games, VMs).
            props.allow-inhibiting = false;
            content.toggle-keyboard-shortcuts-inhibit = (_: {});
          };

          # Capture: niri's region UI plus noctalia's screen toolkit.
          "Print".screenshot = (_: {});
          "Ctrl+Print".screenshot-screen = (_: {});
          "Alt+Print".screenshot-window = (_: {});
          "Mod+Shift+S" = spawnSh "Screenshot and annotation tools" (noctaliaIpc "screenshot-region");

          # Accessibility: screen reader, usable from the lock screen.
          "Super+Alt+S" = spawnShLocked "Toggle the screen reader: orca" "pkill orca || exec orca";

          "Mod+Return" = spawnSh "Open a terminal: wezterm" terminalCmd;

          # Windows: sizing, tiling and floating.
          "Mod+Q".close-window = {};
          "Mod+F".maximize-column = {};
          "Mod+M".maximize-window-to-edges = {};
          "Mod+Ctrl+F".expand-column-to-available-width = {};
          "Mod+G".fullscreen-window = {};
          "Mod+Shift+G".toggle-windowed-fullscreen = {};
          "Mod+C".center-column = {};
          "Mod+Ctrl+C".center-visible-columns = {};
          "Mod+W".toggle-column-tabbed-display = {};

          # Floating: Mod+V is niri's default, Mod+Shift+F stays as the
          # previous alias so the old muscle memory keeps working.
          "Mod+V".toggle-window-floating = {};
          "Mod+Shift+F".toggle-window-floating = {};
          "Mod+Shift+V".switch-focus-between-floating-and-tiling = {};

          # Column surgery: consume a window into the column, expel it out.
          "Mod+BracketLeft".consume-or-expel-window-left = {};
          "Mod+BracketRight".consume-or-expel-window-right = {};
          "Mod+Comma".consume-window-into-column = {};
          "Mod+Period".expel-window-from-column = {};

          "Mod+H".focus-column-left = {};
          "Mod+L".focus-column-right = {};
          "Mod+K".focus-window-up = {};
          "Mod+J".focus-window-down = {};

          "Mod+Left".focus-column-left = {};
          "Mod+Right".focus-column-right = {};
          "Mod+Up".focus-window-up = {};
          "Mod+Down".focus-window-down = {};

          "Mod+Shift+H".move-column-left = {};
          "Mod+Shift+L".move-column-right = {};
          "Mod+Shift+K".move-window-up = {};
          "Mod+Shift+J".move-window-down = {};

          "Mod+Home".focus-column-first = {};
          "Mod+End".focus-column-last = {};
          "Mod+Ctrl+Home".move-column-to-first = {};
          "Mod+Ctrl+End".move-column-to-last = {};

          "Mod+1".focus-workspace = "w0";
          "Mod+2".focus-workspace = "w1";
          "Mod+3".focus-workspace = "w2";
          "Mod+4".focus-workspace = "w3";
          "Mod+5".focus-workspace = "w4";
          "Mod+6".focus-workspace = "w5";
          "Mod+7".focus-workspace = "w6";
          "Mod+8".focus-workspace = "w7";
          "Mod+9".focus-workspace = "w8";
          "Mod+0".focus-workspace = "w9";

          "Mod+Shift+1".move-column-to-workspace = "w0";
          "Mod+Shift+2".move-column-to-workspace = "w1";
          "Mod+Shift+3".move-column-to-workspace = "w2";
          "Mod+Shift+4".move-column-to-workspace = "w3";
          "Mod+Shift+5".move-column-to-workspace = "w4";
          "Mod+Shift+6".move-column-to-workspace = "w5";
          "Mod+Shift+7".move-column-to-workspace = "w6";
          "Mod+Shift+8".move-column-to-workspace = "w7";
          "Mod+Shift+9".move-column-to-workspace = "w8";
          "Mod+Shift+0".move-column-to-workspace = "w9";

          # Workspaces beyond the number keys: the wheel used to be the only
          # way to change workspace, and nothing could move a column there.
          "Mod+Tab".focus-workspace-previous = (_: {});
          "Mod+Grave".focus-window-previous = (_: {});
          "Mod+Ctrl+U".move-column-to-workspace-down = (_: {});
          "Mod+Ctrl+I".move-column-to-workspace-up = (_: {});
          "Mod+Shift+U".move-workspace-down = (_: {});
          "Mod+Shift+I".move-workspace-up = (_: {});
          "Mod+Ctrl+Shift+U".move-window-to-workspace-down = (_: {});
          "Mod+Ctrl+Shift+I".move-window-to-workspace-up = (_: {});

          # Overview: the zoomed-out workspace view, also reachable from the
          # touchpad gesture and the top-left hot corner.
          "Mod+O" = _: {
            props.repeat = false;
            content.toggle-overview = (_: {});
          };

          # Monitors. kanshi drives the two-output profiles, so these need
          # explicit keys; Mod+Shift+HLJK and Mod+Alt+L are already taken by
          # move-window and the lock screen.
          "Mod+Alt+Left".focus-monitor-left = (_: {});
          "Mod+Alt+Right".focus-monitor-right = (_: {});
          "Mod+Alt+Up".focus-monitor-up = (_: {});
          "Mod+Alt+Down".focus-monitor-down = (_: {});
          "Mod+Alt+Shift+Left".move-column-to-monitor-left = (_: {});
          "Mod+Alt+Shift+Right".move-column-to-monitor-right = (_: {});
          "Mod+Alt+Shift+Up".move-column-to-monitor-up = (_: {});
          "Mod+Alt+Shift+Down".move-column-to-monitor-down = (_: {});
          "Mod+Alt+Comma".move-workspace-to-monitor-previous = (_: {});
          "Mod+Alt+Period".move-workspace-to-monitor-next = (_: {});

          # Media keys. Audio stays on wpctl so the -l 1.4 sink cap survives;
          # the transport keys use noctalia's MPRIS service, which needs no
          # external player binary. All of them must work while locked.
          # A null hotkey-overlay-title keeps them out of the overlay: the keys
          # are printed on the keyboard, and the overlay is a content-sized,
          # unscrollable dialog (10 rows is the difference between fitting and
          # being cut off on the 768px laptop panel).
          "XF86AudioRaiseVolume" = spawnShLocked null "wpctl set-volume -l 1.4 @DEFAULT_AUDIO_SINK@ 5%+";
          "XF86AudioLowerVolume" = spawnShLocked null "wpctl set-volume -l 1.4 @DEFAULT_AUDIO_SINK@ 5%-";
          "XF86AudioMute" = spawnShLocked null "wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle";
          "XF86AudioMicMute" = spawnShLocked null "wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle";
          # v5 dropped v4's `media playPause`; `media toggle` is its replacement and
          # the key already toggled, so its behaviour is unchanged.
          "XF86AudioPlay" = spawnShLocked null (noctaliaIpc "media toggle");
          "XF86AudioStop" = spawnShLocked null (noctaliaIpc "media stop");
          "XF86AudioPrev" = spawnShLocked null (noctaliaIpc "media previous");
          "XF86AudioNext" = spawnShLocked null (noctaliaIpc "media next");

          # Brightness goes through noctalia for the on-screen display, which
          # makes brightnessctl a dependency of this config (see the packages
          # in both host layers).
          "XF86MonBrightnessUp" = spawnShLocked null (noctaliaIpc "brightness-up");
          "XF86MonBrightnessDown" = spawnShLocked null (noctaliaIpc "brightness-down");

          # Sizing: 5% steps on the familiar keys, 10% steps on niri's defaults.
          "Mod+Ctrl+H".set-column-width = "-5%";
          "Mod+Ctrl+L".set-column-width = "+5%";
          "Mod+Ctrl+J".set-window-height = "-5%";
          "Mod+Ctrl+K".set-window-height = "+5%";
          "Mod+Minus".set-column-width = "-10%";
          "Mod+Equal".set-column-width = "+10%";
          "Mod+Shift+Minus".set-window-height = "-10%";
          "Mod+Shift+Equal".set-window-height = "+10%";
          "Mod+R".switch-preset-column-width = {};
          "Mod+Shift+R".switch-preset-column-width-back = {};
          "Mod+Ctrl+Shift+R".switch-preset-window-height = {};
          "Mod+Ctrl+R".reset-window-height = {};

          # Wheel: niri's default cooldown keeps one fast scroll from
          # jumping several columns or workspaces.
          "Mod+WheelScrollDown" = _: {
            props.cooldown-ms = 150;
            content.focus-column-left = (_: {});
          };
          "Mod+WheelScrollUp" = _: {
            props.cooldown-ms = 150;
            content.focus-column-right = (_: {});
          };
          "Mod+Ctrl+WheelScrollDown" = _: {
            props.cooldown-ms = 150;
            content.focus-workspace-down = (_: {});
          };
          "Mod+Ctrl+WheelScrollUp" = _: {
            props.cooldown-ms = 150;
            content.focus-workspace-up = (_: {});
          };
        };

        xwayland-satellite.path = lib.getExe pkgs.xwayland-satellite;
      };
    };
  };

}
