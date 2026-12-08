{ ... }: {
	perSystem = { pkgs, ... }: {
		# noctalia resolves its PAM service at build time (meson option `pam_service`,
		# declared in meson_options.txt with value `login`), so the service name is part
		# of the binary and not of the session environment: v4's NOCTALIA_PAM_SERVICE
		# no longer exists. The package default `login` only works where the login
		# stack's modules exist: NixOS' generated /etc/pam.d/login uses modules nixpkgs'
		# pam ships, while gear5th/Debian's stack also references pam_cap and
		# pam_systemd. Both hosts therefore use the minimal `noctalia-lock` service:
		# declared on chopper by flake.nixosModules.pam (modules/features/pam.nix) and
		# written on gear5th by scripts/fix-pam-unix-chkpwd.sh.
		packages.noctaliaLock = pkgs.noctalia.overrideAttrs (old: {
			mesonFlags = (old.mesonFlags or []) ++ ["-Dpam_service=noctalia-lock"];
		});
	};

	# Portable user layer (non-NixOS hosts): install noctalia v5 and supervise it.
	# The declarative config is TOML under ~/.config/noctalia/ and the GUI writes
	# runtime state to ~/.local/state/noctalia/settings.toml. The v4 settings file
	# (modules/features/noctalia.json) is archived as
	# modules/features/noctalia-v4-settings.json: kept as reference only, not a
	# source of configuration, and not convertible mechanically to v5 TOML.
	flake.homeModules.noctalia = { pkgs, flakeSelf, lib, ... }: let
		# The shared lock-screen binary, built with the `noctalia-lock` PAM service;
		# see the PAM note in the perSystem block above.
		noctalia = flakeSelf.packages.${pkgs.stdenv.hostPlatform.system}.noctaliaLock;

		# Relaunches the shell niri spawned after it dies (Restart=always keeps it
		# going, bounded by systemd's start limit). Owning the FIRST launch would
		# change niri.service and make a live switch restart the compositor.
		noctaliaSupervisor = pkgs.writeShellScript "noctalia-supervisor" ''
			sleep 5
			# Anchored to the exact store path on purpose: a loose `bin/noctalia`
			# pattern could match an unrelated process and leave the shell dead
			# forever, since a false match reads as "still alive".
			until ! ${pkgs.procps}/bin/pgrep -f "^${lib.getExe noctalia}" >/dev/null 2>&1; do sleep 3; done
			exec "${lib.getExe noctalia}"
		'';
	in {
		home.packages = [ noctalia ];

		# Revives the shell after a crash. The first copy still comes from niri's
		# spawn-at-startup (see noctaliaSupervisor above); this unit never races the
		# compositor into a second bar.
		systemd.user.services.noctalia = {
			Unit = {
				Description = "Noctalia shell supervisor";
				After = [ "graphical-session.target" ];
				PartOf = [ "graphical-session.target" ];
			};
			Service = {
				ExecStart = "${noctaliaSupervisor}";
				Restart = "always";
				RestartSec = "2s";
			};
			Install.WantedBy = [ "graphical-session.target" ];
		};
	};
}
