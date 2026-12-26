{ ... }: {
  # Local music library player (GTK4/libadwaita). It is native on Wayland,
  # which is why it was chosen over the Qt alternatives on this niri desktop.
  #
  # Three names for the same thing, and they do not match, so the naming is
  # spelled out here: the nixpkgs attribute is `gapless`, the executable and
  # upstream project are `g4music`, and the launcher/desktop entry shows
  # "Gapless" (com.github.neithern.g4music.desktop, Exec=g4music).
  #
  # MPRIS is implemented upstream (README: "Supports MPRIS control."), which is
  # what makes the player appear in noctalia's media panel.
  #
  # Only the binary is declarative: the library folder list and the settings
  # live in the user's home (GSettings/dconf), so ~/Music is pointed at once
  # from the interface, not from this module.
  #
  # playerctl is bundled on purpose. It speaks MPRIS over D-Bus, the same
  # interface noctalia's media panel uses (niri.nix binds Mod+Shift+M to
  # `noctaliaIpc "media toggle"`), so it is both the objective check that the
  # player is reachable (`playerctl -l` while playing) and the tool for future
  # keybind-free control from the terminal.
  flake.nixosModules.gapless = { pkgs, ... }: {
    environment.systemPackages = [
      pkgs.gapless
      pkgs.playerctl
    ];
  };
}
