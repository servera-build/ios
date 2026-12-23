#!/bin/zsh
# Builds the Mac app for distribution outside the App Store (docs/mac.md): a Release archive signed
# with the team's Developer ID, notarized by Apple and stapled, then a signed, notarized and stapled
# Servera.dmg. Nothing is uploaded to App Store Connect.
#
# Notarization needs App Store Connect API credentials, from either
#   NOTARY_PROFILE   a keychain profile made once with `xcrun notarytool store-credentials`, or
#   NOTARY_KEY       the path of an AuthKey_<id>.p8, with NOTARY_KEY_ID and NOTARY_ISSUER.
# SKIP_NOTARIZE=1 builds and signs only.
#
# Usage: scripts/mac-release.sh [output dir, default build/mac-release]
set -euo pipefail

ROOT=${0:A:h:h}
OUT=${1:-$ROOT/build/mac-release}
TEAM=PDC2FEBG96
IDENTITY="Developer ID Application"
APP_NAME=Servera

cd "$ROOT"
VERSION=$(sed -nE 's/^ *MAC_MARKETING_VERSION: *"?([0-9.]+)"?.*/\1/p' project.yml | head -1)
[[ -s appcast/notes/$VERSION.md ]] || { print -u2 "Write appcast/notes/$VERSION.md first: the app shows it before it updates."; exit 1; }
rm -rf "$OUT"
mkdir -p "$OUT"

step() { print -P "%F{cyan}==>%f $*" }

notary_args() {
  if [[ -n ${NOTARY_PROFILE:-} ]]; then
    print -- --keychain-profile "$NOTARY_PROFILE"
  elif [[ -n ${NOTARY_KEY:-} && -n ${NOTARY_KEY_ID:-} && -n ${NOTARY_ISSUER:-} ]]; then
    print -- --key "$NOTARY_KEY" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER"
  else
    print -u2 "Set NOTARY_PROFILE, or NOTARY_KEY, NOTARY_KEY_ID and NOTARY_ISSUER (or SKIP_NOTARIZE=1)."
    exit 1
  fi
}

notarize() {
  local file=$1
  step "Notarizing ${file:t}"
  local result
  result=$(xcrun notarytool submit "$file" ${(z)$(notary_args)} --wait --output-format json)
  print -- "$result" > "$OUT/notary-${file:t}.json"
  local id=$(print -- "$result" | /usr/bin/python3 -c 'import json,sys; print(json.load(sys.stdin)["id"])')
  local notary_status=$(print -- "$result" | /usr/bin/python3 -c 'import json,sys; print(json.load(sys.stdin)["status"])')
  if [[ $notary_status != Accepted ]]; then
    print -u2 "Notarization of ${file:t}: $notary_status"
    xcrun notarytool log "$id" ${(z)$(notary_args)} "$OUT/notary-${file:t}.log" || true
    cat "$OUT/notary-${file:t}.log" >&2 || true
    exit 1
  fi
  xcrun notarytool log "$id" ${(z)$(notary_args)} "$OUT/notary-${file:t}.log" >/dev/null || true
}

step "Generating the project"
xcodegen generate >/dev/null

step "Archiving (Release)"
xcodebuild -project Servera.xcodeproj -scheme ServeraMac -configuration Release \
  -destination 'generic/platform=macOS' -archivePath "$OUT/$APP_NAME.xcarchive" \
  -derivedDataPath "$ROOT/build/mac-release-derived" archive -quiet

step "Exporting with Developer ID"
cat > "$OUT/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>developer-id</string>
  <key>destination</key><string>export</string>
  <key>teamID</key><string>$TEAM</string>
  <key>signingStyle</key><string>manual</string>
  <key>signingCertificate</key><string>$IDENTITY</string>
  <key>provisioningProfiles</key>
  <dict>
    <key>build.servera.mac</key><string>Servera Mac Developer ID</string>
    <key>build.servera.mac.notifications</key><string>Servera Mac Notifications Developer ID</string>
  </dict>
</dict>
</plist>
PLIST
xcodebuild -exportArchive -archivePath "$OUT/$APP_NAME.xcarchive" -exportPath "$OUT/export" \
  -exportOptionsPlist "$OUT/ExportOptions.plist" -quiet
APP="$OUT/export/$APP_NAME.app"

step "Checking the signature"
codesign --verify --deep --strict --verbose=2 "$APP"
codesign -dv --verbose=2 "$APP" 2>&1 | grep -E "Authority=Developer ID Application|flags=.*runtime" >/dev/null \
  || { print -u2 "The app is not signed with Developer ID and the hardened runtime."; exit 1; }
if codesign -d --entitlements - --xml "$APP" 2>/dev/null | grep -q "get-task-allow"; then
  print -u2 "The app carries get-task-allow: notarization would refuse it."; exit 1
fi

if [[ -z ${SKIP_NOTARIZE:-} ]]; then
  ditto -c -k --keepParent "$APP" "$OUT/$APP_NAME.zip"
  notarize "$OUT/$APP_NAME.zip"
  step "Stapling the app"
  xcrun stapler staple "$APP"
  rm "$OUT/$APP_NAME.zip"
fi

step "Making the disk image"
# dmgbuild writes the window's layout (the app, an arrow, Applications) without scripting Finder.
DMGBUILD_VENV="$ROOT/build/dmgbuild-venv"
if [[ ! -x $DMGBUILD_VENV/bin/dmgbuild ]]; then
  /usr/bin/python3 -m venv "$DMGBUILD_VENV"
  "$DMGBUILD_VENV/bin/pip" install -q dmgbuild==1.6.5
fi
"$DMGBUILD_VENV/bin/dmgbuild" -s scripts/dmg-settings.py -D app="$APP" -D background="$ROOT/Mac/DMG/background.tiff" \
  "$APP_NAME" "$OUT/$APP_NAME.dmg" >/dev/null 2>&1 || { print -u2 "dmgbuild failed"; exit 1; }
codesign --sign "$IDENTITY" --timestamp "$OUT/$APP_NAME.dmg"

if [[ -z ${SKIP_NOTARIZE:-} ]]; then
  notarize "$OUT/$APP_NAME.dmg"
  step "Stapling the disk image"
  xcrun stapler staple "$OUT/$APP_NAME.dmg"
  step "Gatekeeper"
  spctl -a -vvv -t install "$OUT/$APP_NAME.dmg"
  spctl -a -vvv -t exec "$APP"
fi

step "Done: $OUT/$APP_NAME.dmg"
