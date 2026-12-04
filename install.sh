#!/usr/bin/env bash
# One-command installer:
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/itsvarp/omarchy-config/main/install.sh)"
#
# Clones the repo into ~/.local/share/omarchy-config (unless run from a local
# checkout), then applies the config transactionally.
set -euo pipefail

REPO_URL="https://github.com/itsvarp/omarchy-config.git"
TARGET="${OMARCHY_CONFIG_DIR:-$HOME/.local/share/omarchy-config}"
CLONED=0

SCRIPT_DIR=""
if [[ -n "${BASH_SOURCE[0]:-}" && -f "${BASH_SOURCE[0]}" ]]; then
  SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
fi

if [[ -n "$SCRIPT_DIR" && -f "$SCRIPT_DIR/apply.sh" && -d "$SCRIPT_DIR/files" ]]; then
  REPO_DIR="$SCRIPT_DIR"
elif [[ -d "$TARGET/.git" ]]; then
  echo "==> Updating $TARGET"
  git -C "$TARGET" fetch --quiet origin main
  if ! git -C "$TARGET" merge --ff-only FETCH_HEAD; then
    # The managed checkout has no local work of its own. If upstream history
    # was rewritten, move it to the fetched revision instead of leaving the
    # installer stuck. Refuse if there are real local changes.
    if [[ -n "$(git -C "$TARGET" status --porcelain)" ]]; then
      echo "error: $TARGET has local changes that block an update." >&2
      echo "Commit, stash or remove them, or set OMARCHY_CONFIG_DIR." >&2
      exit 1
    fi
    echo "==> Upstream history changed; resetting the managed checkout"
    git -C "$TARGET" reset --hard FETCH_HEAD
  fi
  REPO_DIR="$TARGET"
elif [[ -e "$TARGET" ]]; then
  echo "error: $TARGET exists but is not a git checkout" >&2
  echo "Move it or set OMARCHY_CONFIG_DIR to another path." >&2
  exit 1
else
  echo "==> Cloning into $TARGET"
  git clone "$REPO_URL" "$TARGET"
  REPO_DIR="$TARGET"
  CLONED=1
fi

export OMARCHY_CONFIG_REPO="$REPO_DIR"
export OMARCHY_CONFIG_CLONED="$CLONED"

exec bash "$REPO_DIR/apply.sh"
