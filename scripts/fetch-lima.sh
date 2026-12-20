#!/bin/zsh
# Lima for Servera Host (ADR 0088 in servera-build/servera): limactl for Apple Silicon and Intel in one
# binary, its templates, and the Linux guest agents, from Lima's own release, checked against the
# SHA-256 sums pinned here. The result is in build/lima, which the Mac app's build copies into
# Contents/Resources/lima and signs. Downloads are cached in ~/Library/Caches/servera-build.
#
#   scripts/fetch-lima.sh          # once; the Mac build runs it when build/lima is missing
set -euo pipefail

VERSION=2.3.1
typeset -A SUMS=(
  arm64  79d2b6c357cfd1c4a93ead440d7f545c5b5e159d1c2090c4a2b418cfa4198bc1
  x86_64 56a2c9f6a78267d333ebd48da3e254898dc5dce81eb16757e8908404de909baf
)

ROOT=${0:A:h:h}
OUT=$ROOT/build/lima
CACHE=$HOME/Library/Caches/servera-build/lima-$VERSION
[[ -x $OUT/bin/limactl && $(cat $OUT/VERSION 2>/dev/null) == $VERSION ]] && exit 0

mkdir -p $CACHE
for arch in arm64 x86_64; do
  tgz=$CACHE/lima-$VERSION-Darwin-$arch.tar.gz
  if [[ ! -f $tgz ]] || [[ $(shasum -a 256 $tgz | cut -d' ' -f1) != ${SUMS[$arch]} ]]; then
    print "Fetching Lima $VERSION for $arch"
    curl -fsSL --retry 3 -o $tgz.part https://github.com/lima-vm/lima/releases/download/v$VERSION/lima-$VERSION-Darwin-$arch.tar.gz
    mv $tgz.part $tgz
  fi
  [[ $(shasum -a 256 $tgz | cut -d' ' -f1) == ${SUMS[$arch]} ]] || { print -u2 "lima-$VERSION-Darwin-$arch.tar.gz: checksum mismatch"; exit 1 }
  rm -rf $CACHE/$arch && mkdir -p $CACHE/$arch && tar -xzf $tgz -C $CACHE/$arch
done

rm -rf $OUT && mkdir -p $OUT/bin $OUT/share/lima
lipo -create $CACHE/arm64/bin/limactl $CACHE/x86_64/bin/limactl -output $OUT/bin/limactl
chmod 755 $OUT/bin/limactl
cp -R $CACHE/arm64/share/lima/templates $OUT/share/lima/
# The VM runs the Mac's own architecture: the Linux guest agent of each.
cp $CACHE/arm64/share/lima/lima-guestagent.Linux-aarch64.gz $CACHE/x86_64/share/lima/lima-guestagent.Linux-x86_64.gz $OUT/share/lima/
cp $CACHE/arm64/share/doc/lima/LICENSE $OUT/LICENSE 2>/dev/null || cp $CACHE/arm64/LICENSE $OUT/LICENSE 2>/dev/null || true
print $VERSION > $OUT/VERSION
print "Lima $VERSION in $OUT ($(du -sh $OUT | cut -f1))"
