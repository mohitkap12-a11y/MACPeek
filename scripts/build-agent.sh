#!/usr/bin/env bash
# Builds the headless agent for release: dist/macpeek-agent-macos.tar.gz (one universal binary, arm64 + x86_64, like
# the app) and its .sha256. Usage: scripts/build-agent.sh <version>
#
# SIGN_IDENTITY: a "Developer ID Application: ..." identity, signed with the hardened runtime and a secure timestamp
# (required for releases: install.sh and `macpeek-agent update` refuse a binary not signed by the team). Without it the
# binary is ad-hoc signed, for local testing only. Notarize the zip this writes (dist/macpeek-agent-notarize.zip) with
# notarytool; a bare binary cannot be stapled, so Gatekeeper checks the ticket online, which curl downloads skip anyway.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${1:?usage: scripts/build-agent.sh <version>}"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?$ ]] || { echo "error: version must look like 1.2.3 or 1.2.3-beta.1" >&2; exit 1; }

BUILD_FILE="Sources/MacPeekAgent/AgentBuild.swift"
cp "$BUILD_FILE" "$BUILD_FILE.orig"
trap 'mv "$BUILD_FILE.orig" "$BUILD_FILE"' EXIT
sed -i '' "s/static let version = \"development\"/static let version = \"${VERSION}\"/" "$BUILD_FILE"
grep -q "static let version = \"${VERSION}\"" "$BUILD_FILE" || { echo "error: could not set the version in $BUILD_FILE" >&2; exit 1; }

swift build -c release --product macpeek-agent --arch arm64 --arch x86_64
BIN="$(swift build -c release --product macpeek-agent --arch arm64 --arch x86_64 --show-bin-path)/macpeek-agent"

mkdir -p dist/agent
cp "$BIN" dist/agent/macpeek-agent
chmod 755 dist/agent/macpeek-agent
if [[ -n "${SIGN_IDENTITY:-}" ]]; then
  codesign --force --options runtime --timestamp --identifier app.macpeek.agent --sign "$SIGN_IDENTITY" dist/agent/macpeek-agent
else
  echo "warning: SIGN_IDENTITY not set; ad-hoc signing (not for distribution)" >&2
  codesign --force --identifier app.macpeek.agent --sign - dist/agent/macpeek-agent
fi
codesign --verify --strict --verbose=2 dist/agent/macpeek-agent
lipo -info dist/agent/macpeek-agent
dist/agent/macpeek-agent version

(cd dist/agent && ditto -c -k --keepParent macpeek-agent ../macpeek-agent-notarize.zip)
tar -C dist/agent -czf dist/macpeek-agent-macos.tar.gz macpeek-agent
cp dist/macpeek-agent-macos.tar.gz "dist/macpeek-agent-${VERSION}-macos.tar.gz"
(cd dist && shasum -a 256 macpeek-agent-macos.tar.gz | awk '{print $1}' > macpeek-agent-macos.tar.gz.sha256)
echo "Built dist/macpeek-agent-macos.tar.gz ($(cat dist/macpeek-agent-macos.tar.gz.sha256))"
