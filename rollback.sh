#!/usr/bin/env bash
# Undo the most recent install, restoring the exact pre-install state.
# Usage: ./rollback.sh
set -euo pipefail

HOME_DIR="${HOME}"
STATE_ROOT="$HOME_DIR/.local/state/omarchy-config"
TX_ROOT="$STATE_ROOT/transactions"
CURRENT_FILE="$STATE_ROOT/current"

die() { echo "error: $*" >&2; exit 1; }

cleanup_empty_parents() {
  local dir="$1"

  while [[ "$dir" == "$HOME_DIR"/* && "$dir" != "$HOME_DIR" ]]; do
    rmdir -- "$dir" 2>/dev/null || break
    dir="$(dirname -- "$dir")"
  done
}

if [[ ! -d "$TX_ROOT" ]]; then
  echo "Nothing to roll back."
  exit 0
fi

TX_ID=""
if [[ -f "$CURRENT_FILE" ]]; then
  TX_ID="$(head -n1 "$CURRENT_FILE")"
  [[ -d "$TX_ROOT/$TX_ID" ]] || TX_ID=""
fi

if [[ -z "$TX_ID" ]]; then
  TX_ID="$(find "$TX_ROOT" -mindepth 1 -maxdepth 1 -type d -printf '%T@ %f\n' 2>/dev/null \
    | sort -nr | head -n1 | cut -d' ' -f2-)"
fi

if [[ -z "$TX_ID" || ! -d "$TX_ROOT/$TX_ID" ]]; then
  rmdir -- "$TX_ROOT" 2>/dev/null || true
  rmdir -- "$STATE_ROOT" 2>/dev/null || true
  echo "Nothing to roll back."
  exit 0
fi

TX_DIR="$TX_ROOT/$TX_ID"
MANIFEST="$TX_DIR/manifest.tsv"
[[ -f "$MANIFEST" ]] || die "missing manifest: $MANIFEST"

REPO_DIR=""
CLONED=0
APPEARANCE_SNAPSHOT=0
if [[ -f "$TX_DIR/meta.env" ]]; then
  # shellcheck disable=SC1090
  source "$TX_DIR/meta.env"
fi

# --- Restore every target in reverse order ---------------------------------
while IFS=$'\t' read -r kind rel; do
  [[ -n "$rel" ]] || continue

  case "$rel" in
    ""|/*|*..*) die "invalid path in manifest: $rel" ;;
  esac

  target="$HOME_DIR/$rel"

  case "$kind" in
    created_dir)
      rmdir -- "$target" 2>/dev/null || true
      ;;
    absent)
      rm -rf -- "$target"
      ;;
    present)
      backup="$TX_DIR/backup/$rel"
      [[ -e "$backup" || -L "$backup" ]] || die "missing backup: $backup"
      rm -rf -- "$target"
      mkdir -p "$(dirname -- "$target")"
      cp -a -- "$backup" "$target"
      ;;
    *)
      die "unknown manifest entry: $kind"
      ;;
  esac
done < <(tac "$MANIFEST")

# --- Restore the previous appearance ---------------------------------------
SETTINGS="$TX_DIR/previous-omarchy-settings.json"
if [[ -f "$SETTINGS" ]]; then
  theme="$(jq -r '.theme // empty' "$SETTINGS")"
  font="$(jq -r '.font // empty' "$SETTINGS")"
  icons="$(jq -r '.icons // empty' "$SETTINGS")"
  text_size="$(jq -r '.text_size // empty' "$SETTINGS")"
  gtk_factor="$(jq -r '.gtk_text_scaling_factor // empty' "$SETTINGS")"
  bg_file="$(jq -r '.background_file // empty' "$SETTINGS")"
  bg_source="$(jq -r '.background_source // empty' "$SETTINGS")"

  # Older transactions did not snapshot Omarchy's generated state, so re-apply
  # the saved choices through Omarchy itself. New transactions restore the
  # exact files and symlinks above instead.
  if [[ "$APPEARANCE_SNAPSHOT" != "1" ]]; then
    [[ -n "$theme" ]] && omarchy theme set "$theme" || true
    [[ -n "$font" ]] && omarchy font set "$font" || true
    [[ -n "$icons" ]] && omarchy icons set "$icons" || true
    [[ -n "$text_size" ]] && omarchy display text size "$text_size" || true

    if [[ -n "$bg_file" && -f "$TX_DIR/$bg_file" ]]; then
      omarchy theme bg set "$TX_DIR/$bg_file" || true
    elif [[ -n "$bg_source" && -f "$bg_source" ]]; then
      omarchy theme bg set "$bg_source" || true
    fi
  fi

  # GTK text scaling lives in dconf, not in a file we can restore.
  if [[ -n "$gtk_factor" ]]; then
    gsettings set org.gnome.desktop.interface text-scaling-factor "$gtk_factor" 2>/dev/null || true
  fi
fi

# --- Reload ----------------------------------------------------------------
if [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]]; then
  omarchy restart hyprctl >/dev/null 2>&1 || hyprctl reload >/dev/null 2>&1 || true
  omarchy restart shell >/dev/null 2>&1 || true
  omarchy restart terminal >/dev/null 2>&1 || true
fi

# --- Clean up the transaction ----------------------------------------------
rm -rf -- "$TX_DIR"

latest="$(find "$TX_ROOT" -mindepth 1 -maxdepth 1 -type d -printf '%T@ %f\n' 2>/dev/null \
  | sort -nr | head -n1 | cut -d' ' -f2-)"
if [[ -n "$latest" ]]; then
  printf '%s\n' "$latest" > "$CURRENT_FILE"
else
  rm -f "$CURRENT_FILE"
  rmdir -- "$TX_ROOT" 2>/dev/null || true
  rmdir -- "$STATE_ROOT" 2>/dev/null || true
  cleanup_empty_parents "$(dirname -- "$STATE_ROOT")"
fi

# Remove the clone only when install.sh created it. A local checkout is kept.
if [[ "${CLONED:-0}" == "1" && -n "$REPO_DIR" && "$REPO_DIR" == "$HOME_DIR"/* && "$REPO_DIR" != "$HOME_DIR" ]]; then
  cd "$HOME_DIR"
  rm -rf -- "$REPO_DIR"
  cleanup_empty_parents "$(dirname -- "$REPO_DIR")"
fi

cat <<EOF
Rolled back transaction: $TX_ID
Your previous configuration has been restored.
EOF
