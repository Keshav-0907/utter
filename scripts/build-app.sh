#!/bin/bash
# Builds build/Utter.app. Usage: scripts/build-app.sh [--run]
# Set UTTER_SIGN_IDENTITY to choose a signing identity; with none available the app is ad-hoc signed.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
APP=build/Utter.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/Utter "$APP/Contents/MacOS/Utter"
cp Resources/Info.plist "$APP/Contents/Info.plist"
mkdir -p "$APP/Contents/Resources"
# Release builds pass their version and build number in (both from the CI run number).
if [ -n "${UTTER_BUILD_NUMBER:-}" ]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $UTTER_BUILD_NUMBER" "$APP/Contents/Info.plist"
fi
if [ -n "${UTTER_VERSION:-}" ]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $UTTER_VERSION" "$APP/Contents/Info.plist"
fi

# MLX looks for its compiled Metal shaders in a resource bundle with this exact name.
[ -f .build/metallib/mlx.metallib ] || scripts/build-metallib.sh
mkdir -p "$APP/Contents/Resources/mlx-swift_Cmlx.bundle"
cp .build/metallib/mlx.metallib "$APP/Contents/Resources/mlx-swift_Cmlx.bundle/default.metallib"
# Resource bundles of the Swift packages we depend on.
for bundle in .build/release/*.bundle; do
    [ -d "$bundle" ] && cp -R "$bundle" "$APP/Contents/Resources/"
done
mkdir -p "$APP/Contents/Resources"
[ -f Resources/AppIcon.icns ] || swift scripts/make-icon.swift
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# A stable signing identity keeps macOS permission grants across rebuilds.
# Ad-hoc signing works too, but permissions must be re-granted after every build.
# Prefer the release certificate: local builds and GitHub releases then count as the same app,
# so switching between them keeps Accessibility. Any other identity makes macOS drop it.
if [ -z "${UTTER_SIGN_IDENTITY:-}" ] && security find-identity -v -p codesigning | grep -q '"Utter Release Signing"'; then
    UTTER_SIGN_IDENTITY="Utter Release Signing"
elif [ -z "${UTTER_SIGN_IDENTITY:-}" ]; then
    echo "warning: 'Utter Release Signing' is not in your keychain; this build will lose Accessibility when you switch to or from a release build." >&2
fi
IDENTITY="${UTTER_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development|Developer ID Application/ {print $2; exit}')}"
if [ -n "$IDENTITY" ]; then
    codesign --force --sign "$IDENTITY" "$APP"
    echo "Signed with: $IDENTITY"
else
    codesign --force --sign - "$APP"
    echo "Ad-hoc signed (no signing identity found)"
fi

echo "Built $APP"
if [ "${1:-}" = "--run" ]; then
    pkill -x Utter 2>/dev/null || true
    # Opening the new copy while the old one is still quitting fails with error -600.
    for _ in $(seq 1 50); do pgrep -x Utter >/dev/null || break; sleep 0.1; done
    # Install where Spotlight and Launchpad can find it.
    rm -rf /Applications/Utter.app
    cp -R "$APP" /Applications/Utter.app
    # Right after the copy, Launch Services may not have registered the new bundle yet and
    # `open` fails with error -600; try again for a few seconds.
    for _ in $(seq 1 10); do open /Applications/Utter.app 2>/dev/null && break; sleep 1; done
    pgrep -x Utter >/dev/null || echo "Could not launch Utter; open it from /Applications."
fi
