#!/bin/zsh
# A Mac build step (project.yml): puts Lima (scripts/fetch-lima.sh) in the app's Contents/Resources/lima
# and signs limactl with the app's identity, the hardened runtime and the virtualization entitlement,
# before Xcode signs the app around it (ADR 0088).
set -euo pipefail
ROOT=${SRCROOT:-${0:A:h:h}}
"$ROOT/scripts/fetch-lima.sh"
DEST="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/lima"
mkdir -p "$DEST"
rsync -a --delete "$ROOT/build/lima/" "$DEST/"
timestamp=--timestamp=none
[[ ${CONFIGURATION:-Debug} == Release ]] && timestamp=--timestamp
codesign --force --options runtime $timestamp --entitlements "$ROOT/Host/limactl.entitlements" \
  --sign "${EXPANDED_CODE_SIGN_IDENTITY:?}" "$DEST/bin/limactl"
