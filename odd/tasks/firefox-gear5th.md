# Feature: Firefox from Nix on gear5th

## Goal

Install Firefox through Nix on gear5th (`pkgs.firefox` 155.0 from the `nixpkgs`
pin) and make it reuse the existing 1.1 GB profile `itgl3jre.default-esr`,
instead of running the Debian `firefox-esr` 153.8.0esr shim at `/usr/bin/firefox`.
That shim's package was later purged (2026-12-07, S3), so the Nix package is now
the only `firefox` on the host.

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
- **S3.** *(rewritten 2026-12-07 after a requirement change, L16)* Debian's
  `firefox-esr` is **removed**: `dpkg -l firefox-esr` reports `un`,
  `/usr/bin/firefox` (the diversion shim), `/usr/bin/firefox-esr` and
  `/usr/lib/firefox-esr` no longer exist, and no `firefox-esr.desktop` entry can
  offer an older Firefox over the migrated profile. The user runs the purge
  themselves (`sudo` needs their password); the simulation removed one package
  with no cascade before running it.
- **S4.** The change does not edit any shared module (`modules/features/*`) and
  does not modify chopper. Repo policy, `docs/gear5th-support.md` §8:
  `Do not push, merge, or change shared modules from gear5th.` The package goes in
  gear5th's inline host module, following README's
  `Keep host-specific HM modules inline in each host's default.nix`.
- **S5.** `docs/gear5th.md` documents where Firefox comes from on this host, which
  profile it uses, and how to roll back to the Debian ESR.
- **S6.** *(added 2026-12-07, L13-L14)* Nix Firefox 155 is the default browser for
  `text/html`, `text/xml`, `application/xhtml+xml` and
  `x-scheme-handler/{http,https,about,unknown}`: all seven resolve to
  `firefox.desktop` and `xdg-settings get default-web-browser` answers
  `firefox.desktop`.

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
- **The Debian ESR is purged** (user decision, L14/L16). Keeping it stopped being
  a fallback the moment 155 migrated the profile forward, and its launcher entry
  was a trap: the only Firefox a launcher offered was the one that shows the
  older-version dialog. The purge removes the binary, the diversion and the entry,
  and frees ~294 MB.
- **The default web browser association was repainted** to the Nix entry
  (L13-L14) after it had been recorded as out of scope. It lives in
  `~/.config/mimeapps.list`, which home-manager does not manage here, so it
  survives `home-manager switch`; the previous registry is kept at
  `~/.config/mimeapps.list.bak-20261207-114021`.

## Risk

`Risk: item 1 (forward migration of a 1.1 GB browser profile)` — the change makes
Firefox 155 open `itgl3jre.default-esr` in place, and Firefox upgrades that profile
forward on first use. Bookmarks, 374 saved logins, add-ons and history live there,
and Debian's ESR 153 cannot come back cleanly afterwards. Mitigations: the full
`~/.mozilla` copy taken before the first launch, both registry files preserved, the
empty-stub trap closed before anything ran, and the invariants re-measured
identical after the migration.

Because item 1 applies, the ODD verification rule asks for an independent verifier.
The package's admission gate declined the launch because no `Risk: item N` line was
part of the change record at that moment, and its own continuation is inline
verification: the focused checks were therefore run by the author, and **no
independent verifier verdict exists for this change**. The `Risk: item 1` line
above is part of the record, added when the record was corrected — not a retry of
the gate.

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
- **T5** (S3, S6, inline, commit `docs(gear5th): record the ESR purge and the default
  browser`): repaint the seven associations, purge the Debian package (by the user,
  with `sudo`), and correct `docs/gear5th.md` plus the host-module comment, which
  both still said the Debian package stays installed.

## Verification evidence

Observed (S1, S3, S4) — all of it **before** the 2026-12-07 purge, except where
noted:

- `nix flake check` (checks `gear5th-eval` and `chopper-eval`) → exit 0.
- `home-manager switch --flake ~/nixos-conf#gear5th` → exit 0;
  `~/.nix-profile/bin/firefox` →
  `/nix/store/fiyk9nlkf31hqg3kn7aip8gjq1ghc80q-firefox-155.0/bin/firefox` (the same
  store path chopper already had, so nothing was compiled).
- `command -v firefox` → `/home/ejverat/.nix-profile/bin/firefox`; `firefox --version`
  → `Mozilla Firefox 155.0`.
- `firefox-esr --version` still `Mozilla Firefox 153.8.0esr`; `/usr/bin/firefox`
  still present and `dpkg -l firefox-esr` unchanged (S3). *This was the pre-purge
  state, preserved as history: S3 was rewritten and L19 records the purge.*
- Profile baseline before migration: 708 bookmarks, 60 505 visits, 374 logins,
  18 entries in `addons.json`, 20 items in `extensions/`, 1.1 GB total.
- Guard applied: `profiles.ini` carries `Default=1` on `default-esr` instead of
  the empty `default` stub; the two `.ini` files were copied to
  `~/.mozilla-pre-nix-guard-20261207-093220` first and the diff is exactly those
  two lines.

Observed (S2), 2026-12-07:

- Full backup taken before the first launch: `~/.mozilla.backup-20261207-093832`
  (1.1 GB, includes `profiles.ini` and `installs.ini`). The two registry files were
  also copied to `~/.mozilla-pre-nix-guard-20261207-093220` before the guard edit.
- The user closed Firefox; its stale lock (dead PID 40132) was removed, then
  `firefox -P default-esr` migrated the real profile in place: `compatibility.ini`
  → `LastVersion=155.0_20260826195058`,
  `LastPlatformDir=/nix/store/…-firefox-155.0/lib/firefox`. The lock is held by that
  process (`lock -> 127.0.1.1:+47287`), while `jvyjaomj.default` has no
  `compatibility.ini` and no lock: the stub was never used.
- Invariants identical to the baseline: 708 bookmarks, 60 505 visits, 374 logins,
  18 `addons.json` entries, 20 items in `extensions/`, 1.1 GB.
- **Correction to an expectation recorded earlier in this document:** Firefox
  writes **no** `[Install…]` section for this build. `installs.ini` is still
  byte-identical to its 2025-06-26 state and `profiles.ini` holds only the
  pre-existing Debian section, so routing to `default-esr` rests permanently on the
  `Default=1` guard rather than on a binding written at first launch.
- Plain-launch routing verified in an isolated `HOME` (`mktemp -d`, same binary,
  same `.ini` files, `--headless`): the profile initialized was
  `itgl3jre.default-esr` (40 files) and `jvyjaomj.default` stayed empty (0 files).
- Commit `6527335` plus this docs commit; nothing pushed (repo policy: the push
  belongs on the chopper side).

## Commit identities

- [x] `feat(gear5th): install Firefox from nixpkgs` — `6527335`
- [x] `docs(gear5th): record Nix Firefox and its profile`
- [x] `docs(odd): record the Firefox migration risk and verification`
- [x] `docs(odd): record the native assessment outcome`
- [x] `docs(gear5th): record the ESR purge and the default browser`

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
- L6: T1/T2 delivered — commit `6527335`, `nix flake check` exit 0, `home-manager
  switch` exit 0, `command -v firefox` → `/home/ejverat/.nix-profile/bin/firefox`,
  `firefox --version` → `Mozilla Firefox 155.0`, Debian ESR 153.8.0esr intact.
  The store path was the one chopper already had, so nothing was compiled.
- L7: `profiles.ini` guard applied (`Default=1` moved from the empty `default` stub
  to `default-esr`), with both registry files copied to
  `~/.mozilla-pre-nix-guard-20261207-093220` first.
- L8: user closed Firefox; the stale lock of the dead ESR process was removed; full
  backup `~/.mozilla.backup-20261207-093832`; the first 155 launch migrated
  `itgl3jre.default-esr` in place with every baseline invariant intact and the stub
  untouched.
- L9: expectation corrected — Firefox registers no install section for this build,
  so the guard is the permanent routing mechanism, not a first-launch convenience.
  Confirmed with a plain launch in an isolated `HOME`.
- L10: independent-verifier launch refused by the package admission gate
  (`gentle-ai-verify` requires the change to declare `Risk: item N`); the gate names
  inline verification as the continuation, so the focused checks were run by the
  author and the record now carries the `Risk: item 1` line. No verifier verdict
  exists for this change; the human can ask for one now that the risk is declared.
- L11: inline verification re-run after the docs commit, all passing: S1
  `command -v firefox` → `~/.nix-profile/bin/firefox` → store `firefox-155.0`,
  `--version` → 155.0, declaration present once in the host module; S2 backup 1.1 GB
  with profile, both registries and `places.sqlite`/`key4.db`/`logins.json`,
  `compatibility.ini` → 155.0 + store platform dir, lock held by the 155 process,
  stub still only `times.json`, invariants 708/60 505, 374 logins, 18 add-ons,
  20 extension dirs (non-immutable `places.sqlite` read fails with "database is
  locked" while Firefox runs — expected, the immutable read is the one used);
  S3 `/usr/bin/firefox` 118 bytes, `firefox-esr --version` → 153.8.0esr, package
  `153.8.0esr-1~deb13u1`, diversion intact; S4 two local commits over `7dae35c`, only
  the three files, zero `modules/features/*` or chopper paths, nothing pushed, tree
  clean; S5 `installs.ini` has zero `Install` entries, `Default=1` on `[Profile0]`,
  and the docs state the guard, the backup path and the no-`Install` fact.
- L12: native assessment of the committed range (`7dae35c…HEAD`, `committedOnly`)
  returned `risk: medium`, `reviewDue: false` (`under_budget`), `rddLine: on`, and a
  plan of `writerSelfVerification` with no independent verifier, so no native review
  was started for this candidate. The assessment was not escalated; the author's
  inline checks are the verification of record.
- L13 (verbatim): `Pushea, tambien quiero que ahora 155 sea el default`
- L14 (verbatim): `Si adelante, quiero que firefox 155 sea tambien default de esos dos tipos, hay que desinstalar el firefox de apt?`
- L15 (verbatim): `Cerre firefox y quize lanzarlo usando Mod+B, pero marco una advertencia por tener un perfil old, me daba opcion de quitar o crear perfil nuevo.`
- L16 (verbatim): `Listo, ya lo desinstale`
- L17: L13's two requests applied: branch pushed (`origin/feat/firefox-nix-gear5th`
  = `bf38412`), and the seven associations repainted to `firefox.desktop` with the
  previous registry copied to `~/.config/mimeapps.list.bak-20261207-114021`.
- L18: L15's dialog diagnosed. `journalctl --user -b` showed niri itself spawning
  the Debian browser — `Started app-niri-firefox\x2desr-3323.scope`, 521 ms CPU and
  202 MB peak over 6 s, then an XWayland satellite spawn — over the profile 155 had
  already migrated. `niri msg action spawn -- firefox` proved the same session
  resolves `firefox` to the 155 binary and opens the real profile, so the culprit
  was the launcher entry, not a keybind; `odd/tasks/niri-keybindings.md` (read
  afterwards) already recorded that `~/.config/niri/config.kdl` is a leftover the
  wrapper's `NIRI_CONFIG` ignores. That dead file was renamed
  `config.kdl.stale-20261207` with the user's agreement, and the effective config
  was re-validated as unchanged.
- L19: L16 verified: `dpkg -l firefox-esr` → `un`, zero installed firefox packages,
  no diversion, `/usr/bin/firefox`, `/usr/bin/firefox-esr` and `/usr/lib/firefox-esr`
  gone, zero Firefox entries left in `/usr/share/applications`; `firefox --version`
  → 155.0, all seven associations still `firefox.desktop`, and the profile unchanged
  (708 bookmarks, 60 595 visits, 374 logins, `LastVersion=155.0`).
