# gear5th — Debian host

Disaster-recovery runbook: rebuild this machine from a fresh Debian install.
Everything user-level is in this repo; the system layer stays Debian on purpose.
When something breaks instead of being rebuilt, go to
`docs/gear5th-support.md` (the failure catalog written for an AI agent).

## What this host is

- Debian 13 (x86_64-linux), user `ejverat` with `sudo`, AMD RX 580 (amdgpu).
- Nix from the Determinate installer. **No NixOS here.**
- User configuration: home-manager standalone, `homeConfigurations.gear5th`,
  importing the same `flake.homeModules.*` as chopper (`docs/chopper.md`).
- System: Debian owns kernel, GPU drivers, firmware, systemd services and GDM.
- Session: GDM starts niri from a session file; niri then runs the systemd user
  unit `niri.service`. The login shell is the portable zsh wrapper at the
  **stable** path `~/.nix-profile/bin/zsh`.
- Secrets: sops-nix in user mode, age identity = `~/.ssh/id_ed25519`, rendered to
  `~/.config/pi-provider-keys.env` (0400) and sourced from `zshenv`.

## Before you wipe (back these up)

| What | Path | Why |
|------|------|-----|
| SSH user key | `~/.ssh/id_ed25519` (+ `.pub`) | it *is* this host's sops age identity |
| pi runtime | `~/.pi/` | agent settings, `mcp.json`, `npm/`, sessions, gentle-ai profiles |
| optional | `~/.local/state/noctalia/settings.toml` | noctalia v5 runtime state; home-manager does not manage it, so a backup is optional |

`~/.dotfiles` is **not** needed any more: home-manager materializes it from the
repo (the manual checkout is retired).

## Fresh install, in order

### 0. Base Debian packages

```sh
sudo apt update && sudo apt install -y curl xz-utils git build-essential xclip
```

### 1. Nix

```sh
curl --proto '=https' --tlsv1.2 -sSf -L https://install.determinate.systems/nix | sh -s -- install
. /nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh   # or open a new shell
```

### 2. Repo, home-manager and the session

```sh
git clone https://github.com/ejverat/nixos-conf.git ~/nixos-conf
cd ~/nixos-conf
./scripts/bootstrap-gear5th.sh --dm
```

`--dm` enables GDM plus its niri session file and the PAM helper the lock screen
needs. The script also builds and activates the home-manager configuration,
registers the wrapper in `/etc/shells`, sets it as the login shell and verifies
the managed symlinks. It asks before every `sudo` step (`--yes` runs headless,
and `--tty` keeps the display managers disabled and starts niri from tty1
instead).

If the username is not `ejverat`, edit `modules/hosts/gear5th/default.nix`
(`home.username`, `home.homeDirectory`) first.

### 3. Debian system layer (apt + systemd)

```sh
./scripts/debian-system-services.sh           # firmware, bluetooth, audio, printers, tools
./scripts/debian-system-services.sh --check   # read-only report of the same
```

### 4. Non-NixOS integrations (sudo, idempotent, safe to re-run)

```sh
./scripts/fix-opengl-driver.sh     # recreates the /run/opengl-driver tree nixpkgs' libgbm + glvnd expect
./scripts/fix-pam-unix-chkpwd.sh   # setuid helper the lock screen needs on Debian
./scripts/seed-gentle-profiles.sh  # gentle-profile script + model-routing profiles
```

`fix-opengl-driver.sh` resolves the mesa package from the flake, so run it after
the configuration has been built (step 2 does that). All three are idempotent;
re-run `fix-opengl-driver.sh` after nixpkgs lock updates, because store hashes
change.

### 5. Secrets

`.sops.yaml` lists this host's SSH key as an age recipient.

- Restored `~/.ssh/id_ed25519` from a backup → nothing to do.
- New key → derive its recipient and add it from a host that can still decrypt
  (chopper):

```sh
# on gear5th
nix run nixpkgs#ssh-to-age -- -i ~/.ssh/id_ed25519.pub      # → age1…

# add that age1… to .sops.yaml (keys + creation_rules), commit, push, then:
cd ~/nixos-conf && git pull && sops-updatekeys secrets/secrets.yaml
```

### 6. Verify

```sh
systemctl --user status sops-nix --no-pager | head -3
ls -l ~/.config/pi-provider-keys.env                 # 0400, rendered by sops
zsh -ic 'echo ${DEEPSEEK_API_KEY:+set}'              # set
pi auth check --provider opencode-go --json          # {"status":"ready",…}
command -v gentle-profile && gentle-profile current  # model routing
ls -l ~/.dotfiles/home/.zshrc ~/.config/wezterm/wezterm.lua
getent passwd "$USER" | cut -d: -f7                  # /home/ejverat/.nix-profile/bin/zsh
echo "$XDG_SESSION_TYPE"                             # inside the session: wayland
```

### 7. Shared mouse and keyboard (lan-mouse)

Both hosts run niri, and niri has neither a libei/EIS server nor the
RemoteDesktop/InputCapture portal, so lan-mouse with its `layer-shell` capture and
`wlroots` emulation backends is the only working option here. The binary comes
from nixpkgs through the shared `flake.homeModules.lan-mouse`; **nothing is
installed with apt**. lan-mouse is **not in Debian** — `deskflow` is, and that is
the one that cannot work on niri.

The daemon runs as the systemd user unit `lan-mouse.service`, bound to
`graphical-session.target`:

```sh
systemctl --user status lan-mouse.service --no-pager
```

Two things the flake cannot do for you:

1. If a host firewall runs on this machine (nftables/ufw), allow **UDP 4242**.
   The flake only opens that port on chopper.
2. First-run authorization is interactive: open `lan-mouse`, compare the peer's
   fingerprint (`aa:bb:cc:…`, shown in the General section of the peer) and click
   **Authorize** on the receiving side. lan-mouse then persists the fingerprint
   into `~/.config/lan-mouse/config.toml`, which is why that file is seeded once
   and never managed by Nix.

mDNS on Debian needs avahi + libnss-mdns, but that module only reaches Debian's
own glibc: every Nix package here (lan-mouse, the browsers) runs nixpkgs' glibc,
which does not search `/usr/lib/x86_64-linux-gnu`, so this check can pass while a
Nix-packaged peer still cannot resolve `.local`:

```sh
getent hosts chopper.local
```

`modules/hosts/gear5th/default.nix` puts `pkgs.nssmdns` on `LD_LIBRARY_PATH` for
the session, for the systemd user manager and for the lan-mouse unit, and the
browser launchers carry it themselves. The session half only applies to shells
started after that switch, so re-login after changing it.

If that fails, the `ips` list in the config is the fallback, and both hosts'
addresses are DHCP leases that should be reserved on the router.

**`Mod` is the Super key** (niri: `config.input.mod_key.unwrap_or(ModKey::Super)`
on a TTY session, and this config does not override it). One limitation to expect:
while you drive this machine from chopper's keyboard, **gear5th's own niri
shortcuts do not fire** — niri ignores keys injected through the virtual keyboard
(niri#403), so `Mod+…` falls through to the window. Shortcuts the application
handles itself are unaffected; for compositor actions, use gear5th's own keyboard.

There is no clipboard sharing: lan-mouse does not implement it.

## Firefox on this host

`firefox` comes from the flake's nixpkgs pin (`pkgs.firefox`, release channel —
155.0 today), installed by the gear5th host module. It is the only Firefox here:
Debian's `firefox-esr` (153.8.0esr, which owned `/usr/bin/firefox` through a dpkg
diversion into `/usr/lib/firefox-esr/firefox-esr`) was purged on 2026-12-07, because
the only Firefox a launcher could offer was that older build, and launching it over
the migrated profile produces the older-version dialog. The Nix package is what the
session runs because the portable zsh puts `~/.nix-profile/bin` ahead of
`/usr/bin`, and `targets.genericLinux` puts `~/.nix-profile/share` in
`XDG_DATA_DIRS`, so launchers list its `firefox.desktop`:

```sh
command -v firefox      # → /home/ejverat/.nix-profile/bin/firefox
firefox --version       # → Mozilla Firefox 155.0
dpkg -l firefox-esr     # → un  (purged 2026-12-07)
```

The Nix `firefox-esr` was not adopted either: at the same pin it is 153.1.0esr,
older than the Debian security build was, so that would have been a downgrade.

**Profiles.** Both installations read `/home/ejverat/.mozilla/firefox`. The real
user state lives in `itgl3jre.default-esr` (1.1 GB, registered under
`[Install3B6073811A6ABF12] Locked=1`); `Default=1` used to sit on the empty stub
`jvyjaomj.default`. An installation whose binary path differs — which is every Nix
build, whose store path changes on each nixpkgs update — matches no `[Install…]`
section, and Firefox does **not** create one for this build: it falls back to the
profile marked `Default=1`. That fallback is the whole routing mechanism, so the
`Default=1` marker is load-bearing, not cosmetic:

```sh
# both observed on 2026-12-07, from a migrated 1.1 GB profile
readlink ~/.mozilla/firefox/itgl3jre.default-esr/lock   # → 127.0.1.1:<pid of 155>
grep LastVersion ~/.mozilla/firefox/itgl3jre.default-esr/compatibility.ini
# LastVersion=155.0_...
grep -A2 '^\[' ~/.mozilla/firefox/installs.ini        # no entry for the Nix build
```

If bookmarks ever look empty, check the two commands above before concluding
anything is lost: the profile that was used is what the lock and `LastVersion`
name. Rescuing means pointing `Default=1` back at `default-esr`, and the original
registry files are saved in `~/.mozilla-pre-nix-guard-20261207-093220`. The
migration itself is done: the first 155 launch moved the profile forward in place.

**The migration is one-way in practice.** Once a release Firefox opens the
profile, Firefox has upgraded it forward; opening the same profile afterwards with
an ESR 153.8 warns about an older version and offers a new profile. That is
supported behaviour, not corruption, but it is why nothing older may open this
profile — the reason the Debian package and its launcher entry were removed.

**Rollback** now means reinstalling the old browser, because the profile is
already forward: `sudo apt install firefox-esr`, which will warn about the newer
profile and offer a fresh one. A full copy of `~/.mozilla` taken before the first
155 launch is kept at `~/.mozilla.backup-20261207-093832`.

**Default web browser.** Since 2026-12-07 `xdg-settings get default-web-browser`
answers `firefox.desktop`, and `text/html`, `text/xml`, `application/xhtml+xml` and
`x-scheme-handler/{http,https,about,unknown}` all point at the Nix entry. The
registry is `~/.config/mimeapps.list`, which home-manager does not manage here (no
`xdg.mimeApps` in this repo), so the association survives `home-manager switch`;
the previous file is kept at `~/.config/mimeapps.list.bak-20261207-114021`.

## What is deliberately not in Nix here

- Kernel, GPU drivers, firmware, display manager and systemd system services:
  apt plus `scripts/debian-system-services.sh`.
- Docker and Ollama: that script prints the commands, they are installed by hand.
- `~/.dotfiles`, shell rc edits and PATH hacks: retired, home-manager owns them.

## If something breaks

- `docs/gear5th-support.md` — failure catalog per symptom (GDM/niri session,
  GPU and `/run/opengl-driver`, PAM lock, pi on PATH, noctalia, wezterm and
  XWayland, tmux clipboard, nvim toolchain) plus the reporting contract.
- `./scripts/diag-gear5th.sh` — read-only fact dump (sockets, GPU, seat, DRM,
  PAM paths, baked store paths in the zsh plugins).
- Rollback: `home-manager generations` lists the previous generations and their
  store paths (each one contains an `activate` script you can run), or simply
  re-run the switch from an earlier commit of this repo.

## Related

- `docs/chopper.md` — the NixOS host, sharing every `flake.homeModules.*`.
- `README.md` — repo layout, the `--dm` bootstrap, roadmap.
