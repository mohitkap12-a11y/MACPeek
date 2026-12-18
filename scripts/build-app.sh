#!/usr/bin/env bash
# Builds build/MacPeek.app from the SwiftPM executable. Usage: scripts/build-app.sh [version]
# Set SIGN_IDENTITY to a "Developer ID Application: ..." identity to sign with hardened runtime;
# otherwise the bundle is ad-hoc signed (fine for local use, NOT for distribution).
# SPARKLE_PUBLIC_ED_KEY is the EdDSA public key that update archives are verified against (required for signed builds;
# without it the app runs with in-app updates switched off).
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/check-toolchain.sh
VERSION="${1:-0.1.0}"
# CFBundleVersion (what Sparkle compares) must not contain a hyphen: Sparkle ignores everything after the first "-", so
# 0.4.0-beta.1, 0.4.0-beta.2 and 0.4.0 would all compare equal. 0.4.0-beta.1 -> 0.4.0b1; any other suffix loses its "-"
# and "." (0.4.0-rc1 -> 0.4.0rc1). Sparkle then orders 0.3.9 < 0.4.0b1 < 0.4.0b2 < 0.4.0rc1 < 0.4.0.
bundle_version() {
  local v="$1" base suffix
  [[ "$v" == *-* ]] || { echo "$v"; return; }
  base="${v%%-*}"; suffix="${v#*-}"
  if [[ "$suffix" =~ ^beta\.([0-9]+)$ ]]; then echo "${base}b${BASH_REMATCH[1]}"; else echo "${base}${suffix//[-.]/}"; fi
}
BUNDLE_VERSION="$(bundle_version "$VERSION")"
APP="build/MacPeek.app"
# MACPEEK_ENV=staging builds a MacPeek whose "Add to my account" and relay use the staging service
# (api.staging.macpeekapp.com), like MacPeek Remote's script; MACPEEK_API_URL sets any other address. Default: production.
case "${MACPEEK_ENV:-production}" in
  staging) DEFAULT_API="https://api.staging.macpeekapp.com" ;;
  production) DEFAULT_API="https://api.macpeekapp.com" ;;
  *) echo "MACPEEK_ENV must be staging or production" >&2; exit 1 ;;
esac
API_URL="${MACPEEK_API_URL:-$DEFAULT_API}"
# It is written into Info.plist with sed: allow only a plain service address (no query, no characters sed or XML treat
# specially), and refuse anything else rather than build an app with a broken one.
[[ "$API_URL" =~ ^https?://[A-Za-z0-9.-]+(:[0-9]+)?/?$ ]] || { echo "error: MACPEEK_API_URL must be a plain address like https://api.example.com" >&2; exit 1; }

swift build -c release --arch arm64 --arch x86_64
BIN_DIR="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"
BIN="$BIN_DIR/MacPeek"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks" "$APP/Contents/Library/LaunchDaemons"
cp "$BIN" "$APP/Contents/MacOS/MacPeek"
# The admin-installs helper (docs/admin-installs.md): bundled, but registered with launchd only when the person turns on
# Settings ▸ Remote Management ▸ Allow admin installs and an administrator approves it. Off by default.
HELPER="$BIN_DIR/macpeek-admin-helper"
[[ -x "$HELPER" ]] || { echo "error: macpeek-admin-helper was not built ($HELPER)" >&2; exit 1; }
cp "$HELPER" "$APP/Contents/MacOS/macpeek-admin-helper"
cp Resources/LaunchDaemons/app.macpeek.MacPeek.admin.plist "$APP/Contents/Library/LaunchDaemons/"
plutil -lint "$APP/Contents/Library/LaunchDaemons/app.macpeek.MacPeek.admin.plist" >/dev/null

# Sparkle (in-app updates) is a dynamic framework: bundle it and let the executable find it in Contents/Frameworks.
SPARKLE_FW="$(find "$BIN_DIR" .build/artifacts -type d -name Sparkle.framework -not -path '*ios*' -not -path '*maccatalyst*' 2>/dev/null | head -1 || true)"
if [[ -z "$SPARKLE_FW" ]]; then
  echo "error: Sparkle.framework not found after the build (looked in $BIN_DIR and .build/artifacts)" >&2
  exit 1
fi
ditto "$SPARKLE_FW" "$APP/Contents/Frameworks/Sparkle.framework"
# MacPeek is not sandboxed, so Sparkle's sandbox-only XPC helpers are not needed.
rm -rf "$APP/Contents/Frameworks/Sparkle.framework/Versions/B/XPCServices" "$APP/Contents/Frameworks/Sparkle.framework/XPCServices"
EXE="$APP/Contents/MacOS/MacPeek"
# Read otool's whole output (grep -c, not grep -q): with pipefail, grep -q stops at the first match, otool dies of
# SIGPIPE (exit 141) and the pipeline reads as "not found" even though the rpath is there.
has_frameworks_rpath() { otool -l "$EXE" | grep -c '@executable_path/../Frameworks' >/dev/null; }
if ! has_frameworks_rpath; then
  install_name_tool -add_rpath "@executable_path/../Frameworks" "$EXE"
fi
has_frameworks_rpath || { echo "error: rpath to Contents/Frameworks is missing; the app would not find Sparkle" >&2; exit 1; }
# App icon: drop a 1024x1024 PNG at Resources/AppIcon.png and it is converted to AppIcon.icns here.
if [[ -f Resources/AppIcon.png ]]; then
  ICON_TMP="$(mktemp -d)"; trap 'rm -rf "$ICON_TMP"' EXIT
  ICONSET="$ICON_TMP/AppIcon.iconset"; mkdir -p "$ICONSET"
  for s in 16 32 128 256 512; do
    sips -z $s $s Resources/AppIcon.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
    sips -z $((s*2)) $((s*2)) Resources/AppIcon.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
elif [[ -n "${SIGN_IDENTITY:-}" ]]; then
  echo "error: Resources/AppIcon.png (1024x1024) is required for a signed/release build" >&2
  exit 1
else
  echo "warning: Resources/AppIcon.png missing — app will have the generic icon" >&2
fi
# The pictures of the MacPeek Remote introduction (Sources/MacPeek/Remote/RemoteIntroView.swift reads them from the bundle).
cp Resources/RemoteIntro/RemoteIntro-*.heic "$APP/Contents/Resources/"
if [[ -n "${SIGN_IDENTITY:-}" && -z "${SPARKLE_PUBLIC_ED_KEY:-}" ]]; then
  echo "error: SPARKLE_PUBLIC_ED_KEY is required for a signed/release build (see docs/release.md, Sparkle setup)" >&2
  exit 1
fi
sed -e "s/__BUNDLE_VERSION__/${BUNDLE_VERSION}/g" -e "s/__VERSION__/${VERSION}/g" -e "s#__API_URL__#${API_URL}#g" -e "s#__SPARKLE_PUBLIC_ED_KEY__#${SPARKLE_PUBLIC_ED_KEY:-__SPARKLE_PUBLIC_ED_KEY__}#" \
  Resources/Info.plist > "$APP/Contents/Info.plist"

FW="$APP/Contents/Frameworks/Sparkle.framework"
if [[ -n "${SIGN_IDENTITY:-}" ]]; then
  # Sign inside-out (helpers, then the framework, then the app) so notarization accepts every nested binary.
  # Locate the helpers wherever this Sparkle version keeps them, and refuse to continue if either is missing.
  AUTOUPDATE="$(find "$FW" -type f -name Autoupdate | head -1)"
  UPDATER_APP="$(find "$FW" -type d -name Updater.app | head -1)"
  [[ -n "$AUTOUPDATE" && -n "$UPDATER_APP" ]] || { echo "error: Sparkle's Autoupdate/Updater.app not found in $FW" >&2; exit 1; }
  codesign --force --timestamp --options runtime --sign "$SIGN_IDENTITY" "$AUTOUPDATE"
  codesign --force --timestamp --options runtime --sign "$SIGN_IDENTITY" "$UPDATER_APP"
  codesign --force --timestamp --options runtime --sign "$SIGN_IDENTITY" "$FW"
  # The helper checks that whoever connects is MacPeek signed by this same team, so both carry the same identity.
  codesign --force --timestamp --options runtime --identifier app.macpeek.MacPeek.admin-helper \
    --sign "$SIGN_IDENTITY" "$APP/Contents/MacOS/macpeek-admin-helper"
  codesign --force --timestamp --options runtime \
    --entitlements Resources/MacPeek.entitlements \
    --sign "$SIGN_IDENTITY" "$APP"
else
  echo "warning: SIGN_IDENTITY not set — ad-hoc signing (not distributable)" >&2
  codesign --force --sign - --deep "$APP"
fi
codesign --verify --strict --verbose=2 "$APP"
echo "Built $APP ($VERSION) for $API_URL"
