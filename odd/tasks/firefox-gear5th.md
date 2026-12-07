# Feature: Firefox from Nix on gear5th

## Goal

Install Firefox through Nix on gear5th (`pkgs.firefox` 155.0 from the `nixpkgs`
pin) and make it reuse the existing 1.1 GB profile `itgl3jre.default-esr`,
instead of running the Debian `firefox-esr` 153.8.0esr shim at `/usr/bin/firefox`.
Debian's package stays installed; it simply stops being the `firefox` that
resolves in the session.

## Context discovered

**Where Firefox came from before this change** (the question that opened the
task): Debian 13 trixie, `firefox-esr` 153.8.0esr-1~deb13u1 from
`deb.debian.org` + `security.debian.org`. Debian publishes no `firefox` release
package (`apt-cache policy firefox` → `Candidate: (none)`), so the `firefox-esr`
package owns `/usr/bin/firefox` through a dpkg diversion and that shim execs
`firefox-esr`. No Flatpak and no snap Firefox exist on this machine; the
home-manager profile had no `firefox`. `/nix/store/*-firefox-155.0` was already
realised, but as part of **chopper's** system closure
(`nixos-system-chopper-26.11.20260902.3ed67ec`), never gear5th's.

**Versions at the current pin** (`flake.lock` nixpkgs `3e41b24a`, evaluated):

| Attribute | Version |
| --- | --- |
| `pkgs.firefox` | **155.0** |
| `pkgs.firefox-esr` | 153.1.0esr |

The Nix ESR is *older* than Debian's security-updated 153.8.0esr, so the release
channel is the only version worth adopting here.

**Why the profile does not carry over by itself.** `~/.mozilla/firefox/profiles.ini`
registers the real profile as `[Install3B6073811A6ABF12] Default=itgl3jre.default-esr
Locked=1`; the only profile marked `Default=1` is `jvyjaomj.default`, an **8 KB
stub** that contains nothing but `times.json`. A new install (different binary
path → different install hash) matches no `[Install…]` section, so Firefox falls
back to the profile marked `Default=1`: the empty stub. Warning "your profile is
in use by another installation" or silently-empty bookmarks is exactly the
failure this feature must prevent, and it is why the migration is explicit.

**Forward migration is one-way in practice.** `compatibility.ini` currently reads
`LastVersion=153.8.0_20261117185949/20261117185949`,
`LastPlatformDir=/usr/lib/firefox-esr`. After 155 opens the profile, Debian's ESR
reopening it warns about an older version and offers a new profile. Not a
corruption risk for 155 (forward migration is supported), but it is a real
friction to document.

**The wrapper does not touch the profile.** The store wrapper at
`.../firefox-155.0/bin/firefox` only assembles `LD_LIBRARY_PATH`; the string
`profile` appears nowhere in it. So the package uses the standard `~/.mozilla`.

**Precedence is already in our favour.** The portable zsh `.zshenv` (ZDOTDIR in
the store) prepends `$HOME/.nix-profile/bin` and sources `hm-session-vars.sh`, and
`targets.genericLinux.enable = true` puts `~/.nix-profile/share` in
`XDG_DATA_DIRS`. A Nix `firefox` therefore wins over `/usr/bin/firefox` in the
shell and in the niri session, and the Nix `firefox.desktop`
(`Exec=firefox --name firefox %U`) resolves through that same session PATH.

## Specs

- **S1.** On gear5th, `firefox` resolves to the Nix package: `command -v firefox`
  is under `/nix/store` (via `~/.nix-profile/bin`) and `firefox --version` reports
  `Mozilla Firefox 155.0`.
- **S2.** The existing profile `itgl3jre.default-esr` (1.1 GB, bookmarks, logins,
  add-ons) is reused, not replaced, and a full backup of `~/.mozilla/firefox`
  exists **before** the first 155 launch. Exact user-selected wording:
  `Agrega pkgs.firefox 155 y lo apunta a tu perfil real de 1.1 GB (respaldo previo del perfil).`
- **S3.** Debian's `firefox-esr` remains installed and untouched by this change
  (no `apt purge`): `/usr/bin/firefox` and `/usr/lib/firefox-esr/firefox-esr`
  still exist and `firefox-esr --version` still reports 153.8.0esr.
- **S4.** The change does not edit any shared module (`modules/features/*`) and
  does not modify chopper. Repo policy, `docs/gear5th-support.md` §8:
  `Do not push, merge, or change shared modules from gear5th.` The package goes in
  gear5th's inline host module, following README's
  `Keep host-specific HM modules inline in each host's default.nix`.
- **S5.** `docs/gear5th.md` documents where Firefox comes from on this host, which
  profile it uses, and how to roll back to the Debian ESR.

## Decisions

- **Host-local, not a shared `flake.homeModules.firefox`.** chopper already
  installs the same `pkgs.firefox` system-wide
  (`modules/hosts/chopper/configuration.nix:205`), so a shared module would add a
  duplicate install there and contradict S4. The package joins `git` and
  `ripgrep` in gear5th's `hostModule`.
- **Release channel (155.0), not `firefox-esr`**: the Nix ESR is older than the
  Debian one, so adopting it would be a downgrade with no benefit.
- **Reuse the existing profile instead of creating a new one** (user's choice):
  the 1.1 GB profile holds the real user state.
- **Debian ESR is left installed** as a fallback; removing it is a separate
  system decision the user has not made.
- **Out of scope (needs its own decision)**: changing the default web browser
  association (`xdg.mimeApps` / `xdg-settings`). That changes which application
  opens links from other programs, which the user has not asked for.

## Tasks

- **T1** (S1-S5, inline, commit `feat(gear5th): install Firefox from nixpkgs`):
  add `firefox` to `home.packages` in `modules/hosts/gear5th/default.nix`.
- **T2** (S1, inline, same commit): `nix flake check`, then build and activate the
  gear5th configuration with `home-manager switch --flake ~/nixos-conf#gear5th`.
- **T3** (S2, inline, machine state, no commit): back up `~/.mozilla/firefox`, then
  bind the new install to `default-esr` on first launch and verify bookmarks and
  add-ons are present.
- **T4** (S5, inline, commit `docs(gear5th): record Nix Firefox and its profile`):
  documented in `docs/gear5th.md`.

## Verification evidence

- `nix flake check` (checks `gear5th-eval` and `chopper-eval`) → exit 0.
- `command -v firefox` → `/home/ejverat/.nix-profile/bin/firefox`; `firefox --version`
  → `Mozilla Firefox 155.0`.
- `~/.mozilla/firefox/profiles.ini` shows the new install section pointing at
  `itgl3jre.default-esr`; the profile keeps its size and `places.sqlite` bookmark
  count.
- `firefox-esr --version` still `Mozilla Firefox 153.8.0esr`; `/usr/bin/firefox`
  still present (S3).
- `git diff --stat` touches only `modules/hosts/gear5th/default.nix` and
  `docs/gear5th.md` (S4).

## Commit identities

- [ ] `feat(gear5th): install Firefox from nixpkgs`
- [ ] `docs(gear5th): record Nix Firefox and its profile`

## Log

- L1 (verbatim): `En este equipo de donde proviene la instalacion de Firefox?`
- L2 (verbatim): `Si evalualo`
- L3 (user's selection, verbatim): `Nix Firefox 155 migrando a default-esr` —
  `Agrega pkgs.firefox 155 y lo apunta a tu perfil real de 1.1 GB (respaldo previo del perfil).`
- L4: baseline Firefox source established as Debian `firefox-esr` 153.8.0esr by
  dpkg diversion (`/usr/bin/firefox` → `firefox-esr`), with no Flatpak, snap or
  Nix Firefox present on gear5th.
- L5: design corrected to a host-local package after reading the gear5th-side
  policy in `docs/gear5th-support.md` §8 that forbids changing
  `modules/features/*` from gear5th.
