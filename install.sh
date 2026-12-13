#!/bin/bash
# Link the T5UID1 screen module into a stock Klipper checkout, without touching tracked files,
# so Klipper stays on a clean master that Moonraker/Fluidd can update.
# Run as the Klipper user (not root). Safe to run again.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
KLIPPER=${KLIPPER:-$(cd "$HERE/../klipper" && pwd)}
LINK=$KLIPPER/klippy/extras/t5uid1
EXCLUDE=$KLIPPER/.git/info/exclude

if [ -e "$LINK" ] && [ ! -L "$LINK" ]; then
    echo "error: $LINK is a real directory (still on the old patched branch?). Check out master first." >&2
    exit 1
fi
ln -sfn "$HERE/klippy/extras/t5uid1" "$LINK"
grep -qxF "klippy/extras/t5uid1" "$EXCLUDE" 2>/dev/null || echo "klippy/extras/t5uid1" >> "$EXCLUDE"
echo "linked $LINK -> $HERE/klippy/extras/t5uid1"
git -C "$KLIPPER" status --short
