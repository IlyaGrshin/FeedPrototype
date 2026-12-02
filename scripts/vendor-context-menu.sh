#!/bin/sh
# Copies the Telegram-iOS modules Packages/ContextMenu builds on, unchanged, into Packages/ContextMenu/Sources.
# The ContextMenu target itself (ContextUI + ContextControllerImpl, stripped) is a port and is not touched here:
# diff its upstream files between the old and the new commit and carry the changes over by hand (VENDORED lists them).
# Usage: scripts/vendor-context-menu.sh [path-to-Telegram-iOS]   (default: ~/Documents/GitHub/Telegram-iOS-shallow)
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TG="${1:-$HOME/Documents/GitHub/Telegram-iOS-shallow}"
S="$TG/submodules"
DST="$ROOT/Packages/ContextMenu/Sources"

rsync -a --delete "$S/ComponentFlow/Source/" "$DST/ComponentFlow/"
rsync -a --delete "$S/Components/ComponentDisplayAdapters/Sources/" "$DST/ComponentDisplayAdapters/"
rsync -a --delete --exclude 'BUILD' "$S/TelegramUI/Components/MeshTransform/MeshTransformApi/" "$DST/MeshTransformApi/"
rsync -a --delete "$S/TelegramUI/Components/MeshTransform/Sources/" "$DST/MeshTransform/"
rsync -a --delete "$S/TelegramUI/Components/GlassBackgroundComponent/Sources/" "$DST/GlassBackgroundComponent/"
rsync -a --delete --exclude 'BUILD' "$S/TelegramUI/Components/LensTransition/Bridge/" "$DST/LensTransitionRuntime/"
rsync -a --delete "$S/TelegramUI/Components/LensTransition/Sources/" "$DST/LensTransition/"

echo "Vendored the unchanged modules into $DST from $TG at $(git -C "$TG" rev-parse HEAD)"
echo "Update the commit in Packages/ContextMenu/VENDORED and re-port the ContextMenu target's changes."
