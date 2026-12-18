#!/bin/zsh
# Renders Servera.dmg's background (docs/mac.md) from tools/mac/dmg-background.html with headless
# Chrome at 1x and 2x, and joins them into Mac/DMG/background.tiff. CHROME overrides the browser.
set -euo pipefail
ROOT=${0:A:h:h:h}
chrome="${CHROME:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}"
tmp=$(mktemp -d)
for scale in 1 2; do
  "$chrome" --headless=new --disable-gpu --hide-scrollbars --allow-file-access-from-files \
    --default-background-color=00000000 --force-device-scale-factor=$scale --window-size=600,380 --screenshot="$tmp/bg-$scale.png" \
    "file://$ROOT/tools/mac/dmg-background.html?theme=auto" >/dev/null 2>&1
done
tiffutil -cathidpicheck "$tmp/bg-1.png" "$tmp/bg-2.png" -out "$ROOT/Mac/DMG/background.tiff" >/dev/null
rm -rf "$tmp"
print "Mac/DMG/background.tiff"
