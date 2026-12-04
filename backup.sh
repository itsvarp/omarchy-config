#!/usr/bin/env bash
# Build the shareable config tree in files/ from this machine.
# Usage: ./backup.sh
set -euo pipefail

REPO_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
HOME_DIR="${HOME}"
DEST="$REPO_DIR/files"
PATHS_FILE="$REPO_DIR/paths.conf"
ASSETS="$REPO_DIR/assets"

EXCLUDES=(
  '--exclude=.git'
  '--exclude=*.bak'
  '--exclude=*.bak.*'
  '--exclude=*.before-restore-*'
  '--exclude=*.lock'
  '--exclude=*.log'
  '--exclude=*.tmp'
  '--exclude=*.swp'
  '--exclude=*.swo'
  '--exclude=*~'
  '--exclude=.DS_Store'
  '--exclude=cloud-*'
  '--exclude=service.json'
  '--exclude=hosts.yml'
)

[[ -f "$PATHS_FILE" ]] || { echo "error: missing $PATHS_FILE" >&2; exit 1; }

rm -rf "$DEST"
mkdir -p "$DEST"

while IFS= read -r rel; do
  [[ -z "$rel" || "$rel" == \#* ]] && continue

  src="$HOME_DIR/$rel"
  if [[ ! -e "$src" && ! -L "$src" ]]; then
    printf 'skip (missing): %s\n' "$rel"
    continue
  fi

  dst="$DEST/$rel"
  mkdir -p "$(dirname -- "$dst")"

  if [[ -d "$src" ]]; then
    mkdir -p "$dst"
    rsync -a --delete "${EXCLUDES[@]}" "$src/" "$dst/"
  else
    rsync -a "${EXCLUDES[@]}" "$src" "$dst"
  fi
done < "$PATHS_FILE"

# --- Sanitize personal / machine-specific values ---------------------------
shell_json="$DEST/.config/omarchy/shell.json"
if [[ -f "$shell_json" ]]; then
  jq '
    (.bar.layout.centerEnd // []) |= map(select(.id != "omarchy.elsewhen"))
    | (.bar.layout.tray // []) |= map(select(.id != "superwhisper.panel"))
    | (.dock.pinned // []) = [
        "folio",
        "omarchy-browser",
        "omarchy-terminal",
        "omarchy-agent",
        "omacalc",
        "omawrite",
        "cliamp",
        "Game Vibes"
      ]
  ' "$shell_json" > "$shell_json.tmp"
  mv "$shell_json.tmp" "$shell_json"
fi

bindings="$DEST/.config/hypr/bindings.lua"
if [[ -f "$bindings" ]]; then
  sed -i '/mic-mute-toggle/d; /Toggle microphone mute with top-right notification/d' "$bindings"
fi

autostart="$DEST/.config/hypr/autostart.lua"
if [[ -f "$autostart" ]]; then
  sed -i '/launch_on_start("solaar/d' "$autostart"
fi

# Replace the machine's hardware string without writing it into this public
# script. The host module is a small block in the fastfetch config.
fastfetch="$DEST/.config/fastfetch/config.jsonc"
if [[ -f "$fastfetch" ]]; then
  sed -i '/"type": "host"/,/^    }/ {
    s/"format": "[^"]*"/"format": "PC"/
    s/"key": "[^"]*"/"key": " PC"/
  }' "$fastfetch"
fi

# Keep the AGENTS.md link relative so the backup never contains a home path.
agents_link="$DEST/.config/AGENTS.md"
if [[ -L "$agents_link" ]]; then
  rm -f "$agents_link"
  ln -s ../.agents/AGENTS.md "$agents_link"
fi

# btop's generated theme link is absolute. Store it relative so it resolves
# against the current user's home on another machine.
btop_link="$DEST/.config/btop/themes/current.theme"
if [[ -L "$btop_link" ]]; then
  rm -f "$btop_link"
  ln -s ../../../.local/state/omarchy/current/theme/btop.theme "$btop_link"
fi

# Do not make every new shell depend on a Rust installation.
for rc in "$DEST/.bashrc" "$DEST/.bash_profile" "$DEST/.profile"; do
  [[ -f "$rc" ]] || continue
  sed -i 's|^\. "$HOME/.cargo/env"$|if [[ -f "$HOME/.cargo/env" ]]; then . "$HOME/.cargo/env"; fi|' "$rc"
done

# --- Appearance metadata ---------------------------------------------------
theme="$(omarchy theme current 2>/dev/null || true)"
font="$(omarchy font current 2>/dev/null || true)"
icons="$(omarchy icons current 2>/dev/null || true)"
text_size="$(omarchy display text size 2>/dev/null \
  | sed -n 's/^text size: \([0-9][0-9]*\).*/\1/p' | head -n1)"

rm -rf "$ASSETS"
mkdir -p "$ASSETS"

bg_src="$(readlink -f "$HOME_DIR/.local/state/omarchy/current/background" 2>/dev/null || true)"
bg_rel=""
if [[ -n "$bg_src" && -f "$bg_src" ]]; then
  bg_size="$(stat -c %s "$bg_src")"
  if (( bg_size <= 20 * 1024 * 1024 )); then
    ext="${bg_src##*.}"
    cp -f "$bg_src" "$ASSETS/background.$ext"
    bg_rel="assets/background.$ext"
  else
    printf 'skip (background over 20 MB): %s\n' "$bg_src"
  fi
fi

jq -n \
  --arg theme "$theme" \
  --arg font "$font" \
  --arg icons "$icons" \
  --arg text_size "$text_size" \
  --arg background "$bg_rel" \
  '{theme:$theme, font:$font, icons:$icons, text_size:$text_size, background:$background}' \
  > "$REPO_DIR/omarchy-settings.json"

# --- Leak check ------------------------------------------------------------
LEAK_RE='(ghp_[A-Za-z0-9]{20,}|gho_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|sk-[A-Za-z0-9]{20,}|AKIA[0-9A-Z]{16}|-----BEGIN [A-Z ]*PRIVATE KEY-----|[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,})'

leaks=0
if grep -rInE "$LEAK_RE" "$DEST" >/dev/null 2>&1; then
  echo "ERROR: possible secret or email address in the backup:" >&2
  grep -rInE "$LEAK_RE" "$DEST" >&2 || true
  leaks=1
fi

# The local username and git author name are personal too. Read them at run
# time so this public script never has to store them.
personal_names=("$(id -un)")
git_name="$(git -C "$REPO_DIR" config user.name 2>/dev/null || true)"
[[ -n "$git_name" ]] && personal_names+=("$git_name")

for name in "${personal_names[@]}"; do
  [[ -n "$name" ]] || continue
  if grep -rInwF -- "$name" "$DEST" >/dev/null 2>&1; then
    echo "ERROR: personal name '$name' in the backup:" >&2
    grep -rInwF -- "$name" "$DEST" >&2 || true
    leaks=1
  fi
done

# Catch home paths in regular files, except the documented /home/user example
# that ships in btop's default configuration.
home_hits="$(grep -rInE '/home/[A-Za-z0-9._-]+' "$DEST" 2>/dev/null \
  | grep -vE '/home/user([^A-Za-z0-9._-]|$)' || true)"
if [[ -n "$home_hits" ]]; then
  echo "ERROR: home path in the backup:" >&2
  printf '%s\n' "$home_hits" >&2
  leaks=1
fi

# grep does not follow symlinks, so check their targets separately.
symlink_hits="$(find "$DEST" -type l -lname '/home/*' -printf '%p -> %l\n' 2>/dev/null || true)"
if [[ -n "$symlink_hits" ]]; then
  echo "ERROR: symlink points into a home directory:" >&2
  printf '%s\n' "$symlink_hits" >&2
  leaks=1
fi
for name in "${personal_names[@]}"; do
  [[ -n "$name" ]] || continue
  name_hits="$(find "$DEST" -type l -lname "*$name*" -printf '%p -> %l\n' 2>/dev/null || true)"
  if [[ -n "$name_hits" ]]; then
    echo "ERROR: symlink target contains personal name '$name':" >&2
    printf '%s\n' "$name_hits" >&2
    leaks=1
  fi
done

if (( leaks )); then
  echo "Nothing was committed. Fix the files above and run again." >&2
  exit 1
fi

# --- Git -------------------------------------------------------------------
cd "$REPO_DIR"
if [[ ! -d .git ]]; then
  git init -b main >/dev/null
fi

git add -A

if git diff --cached --quiet; then
  echo "No changes."
else
  git commit -m "backup: $(date '+%Y-%m-%d %H:%M')" >/dev/null
  echo "Committed."
fi

if git remote get-url origin >/dev/null 2>&1; then
  git push
  echo "Pushed."
else
  echo "No origin remote; commit kept locally."
fi
