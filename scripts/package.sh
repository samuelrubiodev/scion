#!/bin/sh
# Packages bin/ as a release, with one top-level folder (as the CI expects):
#   scripts/package.sh 0.1.0                  -> out/scion-0.1.0-windows-x64.zip
#   scripts/package.sh 0.1.0 --linux          -> out/scion-0.1.0-linux-x86_64.tar.xz (the native Linux host)
#   scripts/package.sh 0.1.0 --allow-partial  -> out/scion-0.1.0-partial-windows-x64.zip when Metal/Swift are missing
# The host binaries are stripped in the package (bin/ keeps its symbols for debugging and profiling).
set -e
cd "$(dirname "$0")/.."
V=${1:?usage: scripts/package.sh VERSION [--linux] [--allow-partial]}
shift
LINUX=0 PARTIAL=0
for a in "$@"; do
  case $a in
    --linux) LINUX=1;;
    --allow-partial) PARTIAL=1;;
    *) echo "unknown option: $a" >&2; exit 1;;
  esac
done
if [ "$LINUX" = 1 ]; then
  SUF=linux-x86_64 CORE="scion" OPT="scion-metal.so scion-msl.so"
else
  SUF=windows-x64 CORE="scion.exe scionw.exe" OPT="scion-metal.dll scion-msl.dll"
fi
for f in $CORE lib/libSystem.B.dylib; do
  [ -f "bin/$f" ] || { echo "bin/$f is missing (docs/building.md)" >&2; exit 1; }
done
MISSING=""
for f in $OPT lib/libswiftCore.dylib; do
  [ -f "bin/$f" ] || MISSING="$MISSING $f"
done
if [ -n "$MISSING" ] && [ "$PARTIAL" != 1 ]; then
  for f in $MISSING; do echo "bin/$f is missing (docs/building.md)" >&2; done
  exit 1
fi
if [ -n "$MISSING" ]; then N="scion-$V-partial-$SUF"; else N="scion-$V-$SUF"; fi
S="out/package/$N"
rm -rf out/package; mkdir -p "$S"
PRESENT_HOST=""
for f in $CORE $OPT; do
  if [ -f "bin/$f" ]; then
    cp "bin/$f" "$S/"
    PRESENT_HOST="$PRESENT_HOST $f"
  fi
done
if [ -n "$PRESENT_HOST" ]; then
  if [ "$LINUX" = 1 ]; then (cd "$S" && strip $PRESENT_HOST); else (cd "$S" && x86_64-w64-mingw32-strip $PRESENT_HOST); fi
fi
cp -R bin/lib "$S/"
cp -R README.md LICENSE THIRD_PARTY_NOTICES.md CHANGELOG.md licenses "$S/"
if [ -n "$MISSING" ]; then
  {
    echo "PARTIAL BUILD: this archive is missing optional/heavy components and is not a full release."
    echo "Missing components:"
    for f in $MISSING; do echo "  - bin/$f"; done
  } > "$S/MISSING_COMPONENTS.txt"
fi
if [ "$LINUX" = 1 ]; then
  (cd out/package && rm -f "../$N.tar.xz" && tar cf - "$N" | xz -9 -T0 > "../$N.tar.xz")
  echo "out/$N.tar.xz"
else
  (cd out/package && rm -f "../$N.zip" && zip -qr9 "../$N.zip" "$N")
  echo "out/$N.zip"
fi
