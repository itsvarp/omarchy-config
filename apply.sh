#!/usr/bin/env bash
# Apply the configuration transactionally.
# Every target is snapshotted before it is changed, so rollback.sh can restore
# the exact pre-install state.
set -euo pipefail

REPO_DIR="${OMARCHY_CONFIG_REPO:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)}"
HOME_DIR="${HOME}"
STATE_ROOT="$HOME_DIR/.local/state/omarchy-config"
TX_ROOT="$STATE_ROOT/transactions"
TX_ID="$(date '+%Y%m%d-%H%M%S')-$$"
TX_DIR="$TX_ROOT/$TX_ID"
BACKUP_DIR="$TX_DIR/backup"
MANIFEST="$TX_DIR/manifest.tsv"

# Files and directories Omarchy rewrites when the theme, font, icon set, text
# size or background changes. They are not shared with the repo, but they are
# part of the transaction so rollback can restore them exactly.
APPEARANCE_PATHS=(
  ".config/omarchy/shell.toml"
  ".config/fontconfig"
  ".local/state/omarchy/current"
  ".local/state/omarchy/theme-backgrounds"
  ".local/share/icons/hicolor/scalable/apps"
)

die() { echo "error: $*" >&2; exit 1; }

command -v omarchy >/dev/null || die "Omarchy is required"
command -v rsync >/dev/null || die "rsync is required"
command -v jq >/dev/null || die "jq is required"
[[ -d "$REPO_DIR/files" ]] || die "missing $REPO_DIR/files"
[[ -f "$REPO_DIR/paths.conf" ]] || die "missing $REPO_DIR/paths.conf"

mkdir -p "$BACKUP_DIR" "$TX_ROOT"
: > "$MANIFEST"

# --- Save the current appearance -------------------------------------------
prev_theme="$(omarchy theme current 2>/dev/null || true)"
prev_font="$(omarchy font current 2>/dev/null || true)"
prev_icons="$(omarchy icons current 2>/dev/null || true)"
prev_text_size="$(omarchy display text size 2>/dev/null \
  | sed -n 's/^text size: \([0-9][0-9]*\).*/\1/p' | head -n1)"
prev_gtk_factor="$(gsettings get org.gnome.desktop.interface text-scaling-factor 2>/dev/null || true)"

prev_bg_src="$(readlink -f "$HOME_DIR/.local/state/omarchy/current/background" 2>/dev/null || true)"
prev_bg_file=""
if [[ -n "$prev_bg_src" && -f "$prev_bg_src" ]]; then
  ext="${prev_bg_src##*.}"
  prev_bg_file="previous-background.$ext"
  cp -f "$prev_bg_src" "$TX_DIR/$prev_bg_file"
fi

jq -n \
  --arg theme "$prev_theme" \
  --arg font "$prev_font" \
  --arg icons "$prev_icons" \
  --arg text_size "$prev_text_size" \
  --arg gtk_text_scaling_factor "$prev_gtk_factor" \
  --arg background_file "$prev_bg_file" \
  --arg background_source "$prev_bg_src" \
  '{theme:$theme, font:$font, icons:$icons, text_size:$text_size, gtk_text_scaling_factor:$gtk_text_scaling_factor, background_file:$background_file, background_source:$background_source}' \
  > "$TX_DIR/previous-omarchy-settings.json"

cat > "$TX_DIR/meta.env" <<EOF
REPO_DIR=$(printf '%q' "$REPO_DIR")
CLONED=${OMARCHY_CONFIG_CLONED:-0}
APPEARANCE_SNAPSHOT=1
CREATED_AT=$(date -Is)
EOF

# Record the transaction before touching anything so a failed install is undoable.
printf '%s\n' "$TX_ID" > "$STATE_ROOT/current"

trap 'echo "Install failed. Undo with: bash \"$REPO_DIR/rollback.sh\"" >&2' ERR

ensure_dir() {
  local dir="$1"
  local missing=()
  local d

  while [[ "$dir" != "$HOME_DIR" && ! -d "$dir" ]]; do
    case "$dir" in
      "$HOME_DIR"/*) ;;
      *) die "refusing to create directory outside HOME: $dir" ;;
    esac
    missing+=("$dir")
    dir="$(dirname -- "$dir")"
  done

  for ((i = ${#missing[@]} - 1; i >= 0; i--)); do
    d="${missing[$i]}"
    mkdir -p -- "$d"
    printf 'created_dir\t%s\n' "${d#"$HOME_DIR"/}" >> "$MANIFEST"
  done
}

snapshot() {
  local rel="$1"

  case "$rel" in
    ""|/*|*..*) die "invalid path: $rel" ;;
  esac

  local src="$HOME_DIR/$rel"
  local dst="$BACKUP_DIR/$rel"

  if [[ -e "$src" || -L "$src" ]]; then
    mkdir -p "$(dirname -- "$dst")"
    cp -a -- "$src" "$dst"
    printf 'present\t%s\n' "$rel" >> "$MANIFEST"
  else
    printf 'absent\t%s\n' "$rel" >> "$MANIFEST"
  fi
}

snapshot_path() {
  ensure_dir "$(dirname -- "$HOME_DIR/$1")"
  snapshot "$1"
}

# A symlink is restored by rollback, but Omarchy's own commands would write
# through it and change the file or directory it points at. Replace the link
# with a copy of its current contents first, so only the copy is modified.
detach_symlink() {
  local rel="$1"
  local path="$HOME_DIR/$rel"
  local target

  [[ -L "$path" ]] || return 0
  target="$(readlink -f -- "$path" 2>/dev/null || true)"
  rm -f -- "$path"

  if [[ -n "$target" && -d "$target" ]]; then
    mkdir -p -- "$path"
    cp -a -- "$target/." "$path/"
  elif [[ -n "$target" && -f "$target" ]]; then
    cp -a -- "$target" "$path"
  fi
}

# Snapshot the appearance state first, so directories it creates are recorded
# before any shared file is applied.
for rel in "${APPEARANCE_PATHS[@]}"; do
  snapshot_path "$rel"
  detach_symlink "$rel"
done

# --- Apply files -----------------------------------------------------------
while IFS= read -r rel; do
  [[ -z "$rel" || "$rel" == \#* ]] && continue

  src="$REPO_DIR/files/$rel"
  if [[ ! -e "$src" && ! -L "$src" ]]; then
    printf 'skip (not in backup): %s\n' "$rel"
    continue
  fi

  target="$HOME_DIR/$rel"
  if [[ -e "$target" && ! -L "$target" ]]; then
    if [[ -d "$src" && ! -d "$target" ]] || [[ ! -d "$src" && -d "$target" ]]; then
      die "cannot apply $rel: target and backup are different types"
    fi
  fi

  snapshot_path "$rel"

  # Write a fresh file or directory instead of following a pre-existing
  # symlink. This keeps the link's target untouched; rollback restores the
  # link itself from the snapshot.
  if [[ -L "$target" ]]; then
    rm -f -- "$target"
  fi

  if [[ -d "$src" ]]; then
    mkdir -p "$target"
    rsync -a "$src/" "$target/"
  else
    cp -a -- "$src" "$target"
  fi
done < "$REPO_DIR/paths.conf"

# --- Apply appearance ------------------------------------------------------
echo "==> Applying Omarchy appearance"
if [[ -f "$REPO_DIR/omarchy-settings.json" ]]; then
  theme="$(jq -r '.theme // empty' "$REPO_DIR/omarchy-settings.json")"
  font="$(jq -r '.font // empty' "$REPO_DIR/omarchy-settings.json")"
  icons="$(jq -r '.icons // empty' "$REPO_DIR/omarchy-settings.json")"
  text_size="$(jq -r '.text_size // empty' "$REPO_DIR/omarchy-settings.json")"
  bg="$(jq -r '.background // empty' "$REPO_DIR/omarchy-settings.json")"

  # Headless mode keeps the theme switch from retinting unrelated app configs.
  # The shared terminal and shell configs are already in place, and the shell
  # is restarted below.
  if [[ -n "$theme" ]]; then
    if ! OMARCHY_THEME_HEADLESS=1 omarchy theme set "$theme"; then
      printf 'warning: could not apply theme: %s\n' "$theme" >&2
    fi
  fi
  if [[ -n "$font" ]]; then
    if ! OMARCHY_FONT_HEADLESS=1 omarchy font set "$font"; then
      printf 'warning: could not apply font: %s\n' "$font" >&2
    fi
  fi
  if [[ -n "$icons" ]]; then
    if ! omarchy icons set "$icons"; then
      printf 'warning: could not apply icon set: %s\n' "$icons" >&2
    fi
  fi
  if [[ -n "$text_size" ]]; then
    if ! omarchy display text size "$text_size"; then
      printf 'warning: could not apply text size: %s\n' "$text_size" >&2
    fi
  fi
  if [[ -n "$bg" && -f "$REPO_DIR/$bg" ]]; then
    if ! omarchy theme bg set "$REPO_DIR/$bg"; then
      printf 'warning: could not apply background\n' >&2
    fi
  fi
fi

# --- Reload ----------------------------------------------------------------
if [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]]; then
  omarchy restart hyprctl >/dev/null 2>&1 || hyprctl reload >/dev/null 2>&1 || true
  omarchy restart shell >/dev/null 2>&1 || true
  omarchy restart terminal >/dev/null 2>&1 || true
fi

cat <<EOF

Installed.

Undo everything:
  bash "$REPO_DIR/rollback.sh"

Transaction: $TX_DIR
EOF
