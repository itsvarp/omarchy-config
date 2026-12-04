# Omarchy Config

A curated Omarchy / Hyprland desktop configuration with a transactional
installer. It applies a small set of user-facing settings and can undo every
change it makes.

The goal is to be easy to try on another Omarchy machine without installing
packages, touching personal data, or leaving the system in a half-configured
state.

## Install

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/itsvarp/omarchy-config/main/install.sh)"
```

The installer:

- clones the repo to `~/.local/share/omarchy-config` (unless run from a local
  checkout)
- snapshots every file it will touch, including Omarchy's generated theme,
  font, icon, text-size, and background state
- copies the configuration files
- applies the saved theme, font, icon set, text size, and background
- reloads Hyprland, the shell, and supported terminals

It does **not** install packages, enable services, or run project scripts. If a
theme, font, or icon set is not installed, the installer prints a warning and
leaves that choice alone; the rest of the configuration still applies.

Running the installer again updates the managed clone and creates a fresh undo
step, so it is safe to repeat.

The theme switch is run without retinting unrelated applications. The shared
shell and terminal configs are applied directly, so those are consistent with
the saved theme.

## Undo

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/itsvarp/omarchy-config/main/rollback.sh)"
```

Rollback restores the exact pre-install version of every file and directory the
installer touched, removes paths it created, restores Omarchy's previous theme,
font, icon set, text size, and background state, restores the GTK text scaling
factor, and reloads the desktop.

If the installer created the clone, rollback removes it. A local checkout is
kept.

Each install creates one undo step. Running install again and then rollback
returns to the state before the second install; run rollback again to go
further back.

Changes made after installing are discarded when rolling back, because the
point is to return to the exact pre-install state.

## What gets changed

| Area | Targets |
| --- | --- |
| Hyprland | `bindings.lua`, `autostart.lua`, `hyprsunset.conf`, `xdph.conf` |
| Omarchy shell | `shell.json`, branding, default agent and dictation |
| Terminals | foot, Alacritty, Kitty, Ghostty |
| Tools | btop, fastfetch, lazygit, Neovim, tmux, starship, fcitx5 |
| Shell | `.bashrc`, `.bash_profile`, `.profile` |
| Other | Superwhisper preferences, OpenCode config, agent instructions, MIME routing, user directories, Omarchy toggles |
| Appearance | theme, font, icon set, text size, background |

The install is file-based. It never copies a package database, never calls the
package manager, and never enables a service.

## What is intentionally excluded

- Packages, programs, and package lists
- Browser profiles, sessions, cookies, and history
- SSH/GPG keys, keyrings, tokens, and passwords
- GitHub CLI auth and OpenCode service credentials
- Superwhisper device IDs and cloud usage
- Machine-specific monitor layout and Solaar device settings
- Web app shortcuts, custom icons, and project services such as Weond/Podman
- Personal git identity and default-app choices
- Location widgets, hardware model strings, and local script paths
- Personal dock pins and web app launchers

The public copy is sanitized before every commit. Personal paths, email
addresses, device identifiers, location data, project-specific scripts, and
hardware strings are removed or replaced. The dock is reset to Omarchy's
default applications, and the autostart file no longer launches Solaar.

## Updating the configuration

From a local checkout:

```bash
./backup.sh
```

This rebuilds `files/`, sanitizes the result, refreshes the appearance
metadata, and pushes the commit. `paths.conf` controls what is included; keep
it limited to shareable settings.

## Requirements

- Omarchy with Hyprland
- `curl` and `git` for the one-command installer
- `rsync` and `jq` (present in a normal Omarchy install)

## How rollback works

Before changing anything, the installer writes a manifest and a copy of each
pre-existing target to:

```
~/.local/state/omarchy-config/transactions/<timestamp>/
```

The snapshot includes the files from `paths.conf` and the generated state
Omarchy rewrites for the theme, font, icon set, text size, and background.

Rollback reads the latest manifest, restores each target in reverse order,
removes targets that did not exist before, restores the GTK text scaling
factor, reloads the desktop, and deletes the transaction only after a
successful restore.
