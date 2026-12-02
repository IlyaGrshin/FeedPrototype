#!/bin/sh
# Copies Telegram-iOS's Display framework and the modules it depends on into Packages/Display/Sources,
# laid out the way SwiftPM wants them (sources at the target root, public headers under include/).
# Usage: scripts/vendor-display.sh [path-to-Telegram-iOS]   (default: ~/Documents/GitHub/Telegram-iOS-shallow)
# See Packages/Display/README.md for what the package is and what was changed after copying.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TG="${1:-$HOME/Documents/GitHub/Telegram-iOS-shallow}"
S="$TG/submodules"
DST="$ROOT/Packages/Display/Sources"

mkdir -p "$DST"

# AsyncDisplayKit: Telegram's slimmed fork (MINIMAL_ASDK), Objective-C++; public headers already sit in
# PublicHeaders/AsyncDisplayKit, private ones next to the sources.
rsync -a --delete --exclude 'BUILD' "$S/AsyncDisplayKit/Source/" "$DST/AsyncDisplayKit/"

# ObjCRuntimeUtils, UIKitRuntimeUtils: Source/<Module>/*.{h,m} → sources at the root, headers in include/<Module>.
for m in ObjCRuntimeUtils UIKitRuntimeUtils; do
    mkdir -p "$DST/$m/include/$m"
    cp "$S/$m/Source/$m/"*.m "$DST/$m/"
    cp "$S/$m/Source/$m/"*.h "$DST/$m/include/$m/"
done

# AppBundle: Sources/AppBundle/AppBundle.m + PublicHeaders/AppBundle/AppBundle.h.
mkdir -p "$DST/AppBundle/include"
cp "$S/AppBundle/Sources/AppBundle/"*.m "$DST/AppBundle/"
rsync -a "$S/AppBundle/PublicHeaders/" "$DST/AppBundle/include/"

# Swift modules.
rsync -a --delete "$S/SSignalKit/SwiftSignalKit/Source/" "$DST/SwiftSignalKit/"
rsync -a --delete "$S/Markdown/Source/" "$DST/Markdown/"
rsync -a --delete "$S/Display/Source/" "$DST/Display/"

printf 'Telegram-iOS %s (%s)\n' "$(git -C "$TG" rev-parse HEAD)" "$(git -C "$TG" branch --show-current)" > "$ROOT/Packages/Display/VENDORED"
echo "Vendored into $DST from $TG"
