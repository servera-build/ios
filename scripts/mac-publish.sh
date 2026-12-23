#!/bin/zsh
# Publishes a notarized Mac build (docs/mac.md): a GitHub release `mac-v<version>-<build>` with
# Servera.dmg, then the build at the top of appcast/mac.xml, which every installed app reads
# through Sparkle. Run after scripts/mac-release.sh.
#
# What is new is written beforehand in appcast/notes/<version>.md, a list whose entries begin with
# their gist in bold. The release shows it, and so does the app's update window, from the appcast.
#
# The appcast item carries the DMG's EdDSA signature. sign_update reads the private key from
# SPARKLE_KEY (default ~/.servera-sparkle/servera-mac.ed25519, exported with
# `generate_keys --account servera-mac -x`), or else the login Keychain (account servera-mac).
# The key never enters the repository.
#
#   SPARKLE_BIN  folder with Sparkle's sign_update (default ~/.servera-sparkle/bin)
#
# Usage: scripts/mac-publish.sh [release dir, default build/mac-release]
set -euo pipefail

ROOT=${0:A:h:h}
OUT=${1:-$ROOT/build/mac-release}
REPO=servera-build/ios
DMG="$OUT/Servera.dmg"
APP="$OUT/export/Servera.app"
SIGN="${SPARKLE_BIN:-$HOME/.servera-sparkle/bin}/sign_update"
# The exported key, when there is one: the Keychain asks before a copy of sign_update reads it.
[[ -z ${SPARKLE_KEY:-} && -f $HOME/.servera-sparkle/servera-mac.ed25519 ]] && SPARKLE_KEY=$HOME/.servera-sparkle/servera-mac.ed25519

step() { print -P "%F{cyan}==>%f $*" }

cd "$ROOT"
[[ -f $DMG && -d $APP ]] || { print -u2 "No release in $OUT: run scripts/mac-release.sh first."; exit 1; }
spctl -a -t install "$DMG" 2>/dev/null || { print -u2 "$DMG is not notarized: Gatekeeper refuses it."; exit 1; }
[[ -z $(git status --porcelain appcast) ]] || { print -u2 "appcast/ has uncommitted changes."; exit 1; }

plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$APP/Contents/Info.plist" }
VERSION=$(plist CFBundleShortVersionString)
BUILD=$(plist CFBundleVersion)
MIN_OS=$(plist LSMinimumSystemVersion)
TAG="mac-v$VERSION-$BUILD"
WHATS_NEW="appcast/notes/$VERSION.md"
[[ -s $WHATS_NEW ]] || { print -u2 "$WHATS_NEW is missing: the app shows it before it updates."; exit 1; }
URL="https://github.com/$REPO/releases/download/$TAG/Servera.dmg"

step "Signing $TAG for Sparkle"
if [[ -n ${SPARKLE_KEY:-} ]]; then
  ATTRS=$("$SIGN" --ed-key-file "$SPARKLE_KEY" "$DMG")
else
  ATTRS=$("$SIGN" --account servera-mac "$DMG")
fi
SIGNATURE=$(print -- "$ATTRS" | sed -n 's/.*sparkle:edSignature="\([^"]*\)".*/\1/p')
LENGTH=$(print -- "$ATTRS" | sed -n 's/.*length="\([^"]*\)".*/\1/p')
[[ -n $SIGNATURE && -n $LENGTH ]] || { print -u2 "sign_update gave no signature: $ATTRS"; exit 1; }

step "Releasing $TAG on GitHub"
NOTES="Servera for Mac $VERSION ($BUILD). Open Servera.dmg and drag Servera to Applications; macOS $MIN_OS or later. Installed apps offer it by themselves.

$(<$WHATS_NEW)"
if gh release view "$TAG" -R "$REPO" >/dev/null 2>&1; then
  gh release upload "$TAG" "$DMG" -R "$REPO" --clobber
else
  gh release create "$TAG" "$DMG" -R "$REPO" --title "Servera for Mac $VERSION ($BUILD)" --notes "$NOTES" --latest
fi
curl -fsIL "$URL" >/dev/null || { print -u2 "$URL does not download."; exit 1; }

step "Adding $TAG to appcast/mac.xml"
mkdir -p appcast
/usr/bin/python3 - "$VERSION" "$BUILD" "$MIN_OS" "$URL" "$SIGNATURE" "$LENGTH" "$TAG" "$WHATS_NEW" <<'PY'
import sys, os, email.utils
from xml.sax.saxutils import escape
version, build, min_os, url, sig, length, tag, notes = sys.argv[1:]
notes = open(notes).read().strip().replace("]]>", "]]]]><![CDATA[>")
path = "appcast/mac.xml"
item = f"""    <item>
      <title>Servera {escape(version)} ({escape(build)})</title>
      <pubDate>{email.utils.formatdate(usegmt=True)}</pubDate>
      <sparkle:version>{escape(build)}</sparkle:version>
      <sparkle:shortVersionString>{escape(version)}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>{escape(min_os)}</sparkle:minimumSystemVersion>
      <sparkle:fullReleaseNotesLink>https://github.com/servera-build/ios/releases/tag/{escape(tag)}</sparkle:fullReleaseNotesLink>
      <description sparkle:descriptionFormat="markdown"><![CDATA[{notes}]]></description>
      <enclosure url="{escape(url)}" length="{escape(length)}" type="application/octet-stream" sparkle:edSignature="{escape(sig)}"/>
    </item>
"""
head = """<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Servera for Mac</title>
    <link>https://github.com/servera-build/ios/releases</link>
    <language>en</language>
"""
tail = "  </channel>\n</rss>\n"
items = ""
if os.path.exists(path):
    text = open(path).read()
    start = text.find("    <item>")
    end = text.rfind("  </channel>")
    if start != -1:
        old = text[start:end]
        # One item per build: publishing a build again replaces it.
        kept = [b for b in old.split("    <item>\n") if b and f"<sparkle:version>{build}</sparkle:version>" not in b]
        items = "".join("    <item>\n" + b for b in kept)
open(path, "w").write(head + item + items + tail)
PY

git add appcast/mac.xml
git commit -q -m "Offer Servera for Mac $VERSION ($BUILD) to installed apps"
git push -q
step "Done: $URL"
