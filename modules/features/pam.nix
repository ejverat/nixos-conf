{ ... }: {
  # Minimal PAM service for the noctalia v5 lock screen. v5 resolves the service
  # name at build time (meson option `pam_service`), and the binary this repo
  # builds uses `noctalia-lock` (modules/features/noctalia.nix) instead of the
  # package default `login`: gear5th/Debian's login stack references pam_cap and
  # pam_systemd, modules nixpkgs' pam does not ship, so the shared binary needs a
  # service that exists on both hosts. Declaring it here is what makes the same
  # binary work on chopper; on gear5th scripts/fix-pam-unix-chkpwd.sh writes the
  # equivalent file.
  flake.nixosModules.pam = { ... }: {
    security.pam.services.noctalia-lock = { };
  };

  perSystem = { pkgs, ... }: {
    # nixpkgs' pam_unix.so is compiled to exec /run/wrappers/bin/unix_chkpwd,
    # which is the setuid wrapper NixOS creates (security.wrappers). On a
    # non-NixOS host that path is missing, so any user process authenticating
    # through PAM -- e.g. the noctalia lock screen through its pam helper --
    # always rejects the password.
    #
    # This output gives scripts/fix-pam-unix-chkpwd.sh a deterministic handle on
    # the matching helper binary (same pin as the pam_unix that will run it).
    packages.linuxPam = pkgs.pam;
  };
}
