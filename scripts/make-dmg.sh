#!/usr/bin/env bash
# Creates dist/MacPeek-<version>.dmg and its SHA-256 from build/MacPeek.app.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${1:?usage: make-dmg.sh <version>}"
APP="build/MacPeek.app"
DMG="dist/MacPeek-${VERSION}.dmg"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

mkdir -p dist
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
# hdiutil sometimes fails with "Resource busy" on CI runners (the disk image daemon is still busy): try a few times.
for attempt in 1 2 3 4 5; do
  if hdiutil create -volname "MacPeek" -srcfolder "$STAGE" -ov -format UDZO "$DMG"; then break; fi
  [[ $attempt -lt 5 ]] || { echo "error: hdiutil create failed $attempt times" >&2; exit 1; }
  echo "hdiutil create failed (attempt $attempt); trying again in $((attempt * 5)) s" >&2
  rm -f "$DMG"
  sleep $((attempt * 5))
done
if [[ -n "${SIGN_IDENTITY:-}" ]]; then codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"; fi
(cd dist && shasum -a 256 "MacPeek-${VERSION}.dmg" > SHA256SUMS)
echo "Created $DMG"; cat dist/SHA256SUMS
