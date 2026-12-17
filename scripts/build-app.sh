#!/bin/bash
# Builds build/TopShelf.app from source.
#
#   ./scripts/build-app.sh            build
#   ./scripts/build-app.sh --install  build, copy to /Applications, relaunch
#
# Needs only the Xcode Command Line Tools (xcode-select --install).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

APP="$ROOT/build/TopShelf.app"
VENDOR="$ROOT/build/vendor"

# System-wide now-playing support. Pinned to a known-good commit; bump the hash
# to pick up fixes after a macOS update (https://github.com/ungive/mediaremote-adapter).
ADAPTER_REPO="https://github.com/ungive/mediaremote-adapter.git"
ADAPTER_COMMIT="9e9dcbe4f05e322a35e818c256b3e960c3a74f28"

# Signing identity. "-" means ad-hoc: fine for trying things, but macOS then
# treats every build as a new app and forgets its privacy permissions.
# CI sets SIGN_IDENTITY (a certificate hash) and SIGN_KEYCHAIN from the
# SIGNING_P12 secret so releases keep one stable identity. Locally you can use
# the name of any code-signing certificate in your keychain.
#
# On your own Mac, run ./scripts/make-signing-cert.sh --install once; the
# certificate it creates is picked up here automatically.
if [ -z "${SIGN_IDENTITY:-}" ]; then
    SIGN_IDENTITY="$(security find-identity -p codesigning 2>/dev/null | awk '/TopShelf Local Signing/ {print $2; exit}')"
    if [ -z "$SIGN_IDENTITY" ]; then
        SIGN_IDENTITY="-"
        echo "note: no signing certificate found, so this build is ad-hoc signed and macOS" >&2
        echo "      will ask for its permissions again. See scripts/make-signing-cert.sh." >&2
    fi
fi
SIGN_ARGS=(--force --sign "$SIGN_IDENTITY")
if [ -n "${SIGN_KEYCHAIN:-}" ]; then
    SIGN_ARGS+=(--keychain "$SIGN_KEYCHAIN")
fi

echo "==> Compiling TopShelf"
swift build -c release
BIN="$(swift build -c release --show-bin-path)"

echo "==> Building the now-playing adapter"
ADAPTER_SRC="$VENDOR/mediaremote-adapter"
if [ ! -f "$ADAPTER_SRC/.topshelf-$ADAPTER_COMMIT" ]; then
    rm -rf "$ADAPTER_SRC"
    mkdir -p "$ADAPTER_SRC"
    git -C "$ADAPTER_SRC" init -q
    git -C "$ADAPTER_SRC" remote add origin "$ADAPTER_REPO"
    git -C "$ADAPTER_SRC" fetch -q --depth 1 origin "$ADAPTER_COMMIT"
    git -C "$ADAPTER_SRC" checkout -q FETCH_HEAD
    touch "$ADAPTER_SRC/.topshelf-$ADAPTER_COMMIT"
fi

FRAMEWORK="$VENDOR/MediaRemoteAdapter.framework"
rm -rf "$FRAMEWORK"
mkdir -p "$FRAMEWORK/Versions/A/Resources"
# Same sources and flags as the adapter's own CMakeLists.txt, without needing CMake.
clang -dynamiclib -fobjc-arc -fvisibility=default \
    -arch arm64 -arch x86_64 -mmacosx-version-min=11.0 \
    -I "$ADAPTER_SRC/include" -I "$ADAPTER_SRC/src" \
    "$ADAPTER_SRC"/src/adapter/*.m "$ADAPTER_SRC"/src/private/*.m "$ADAPTER_SRC"/src/utility/*.m \
    -framework Foundation -framework AppKit -framework UniformTypeIdentifiers \
    -install_name @rpath/MediaRemoteAdapter.framework/Versions/A/MediaRemoteAdapter \
    -o "$FRAMEWORK/Versions/A/MediaRemoteAdapter"
cat > "$FRAMEWORK/Versions/A/Resources/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>MediaRemoteAdapter</string>
    <key>CFBundleIdentifier</key><string>com.vandenbe.MediaRemoteAdapter</string>
    <key>CFBundleName</key><string>MediaRemoteAdapter</string>
    <key>CFBundlePackageType</key><string>FMWK</string>
    <key>CFBundleShortVersionString</key><string>0.1</string>
    <key>CFBundleVersion</key><string>0.1.0</string>
</dict>
</plist>
PLIST
ln -s A "$FRAMEWORK/Versions/Current"
ln -s Versions/Current/MediaRemoteAdapter "$FRAMEWORK/MediaRemoteAdapter"
ln -s Versions/Current/Resources "$FRAMEWORK/Resources"

echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Frameworks" "$APP/Contents/Resources"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
# Build stamp for the in-app updater (Support/Updater.swift): which commit this
# is, when it was built (seconds since 1970), and which GitHub repo to ask for
# newer builds. A build newer than the repo's latest release is never offered
# an update. CI provides GITHUB_SHA and GITHUB_REPOSITORY; locally they come from git.
STAMP_COMMIT="${GITHUB_SHA:-$(git -C "$ROOT" rev-parse HEAD 2>/dev/null || true)}"
STAMP_REPO="${GITHUB_REPOSITORY:-$(git -C "$ROOT" config --get remote.origin.url 2>/dev/null | sed -E 's#^.*github\.com[:/]##; s#\.git$##' || true)}"
PLIST="$APP/Contents/Info.plist"
[ -n "$STAMP_COMMIT" ] && /usr/libexec/PlistBuddy -c "Add :TopShelfCommit string $STAMP_COMMIT" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :TopShelfBuildTime string $(date -u +%s)" "$PLIST"
case "$STAMP_REPO" in
    */*) /usr/libexec/PlistBuddy -c "Add :TopShelfRepository string $STAMP_REPO" "$PLIST" ;;
esac
# App icon, made by scripts/make-icon.sh: Assets.car for macOS 26+, AppIcon.icns for older.
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cp "$ROOT/Resources/Assets.car" "$APP/Contents/Resources/Assets.car"
cp "$BIN/TopShelf" "$APP/Contents/MacOS/TopShelf"
cp "$BIN/topshelf-hook" "$APP/Contents/Helpers/topshelf-hook"
cp -R "$FRAMEWORK" "$APP/Contents/Frameworks/"
cp "$ADAPTER_SRC/bin/mediaremote-adapter.pl" "$APP/Contents/Resources/mediaremote-adapter.pl"
# Its BSD 3-Clause license asks that the notice travel with every copy of the app.
cp "$ADAPTER_SRC/LICENSE" "$APP/Contents/Resources/MediaRemoteAdapter-LICENSE.txt"
cp "$ADAPTER_SRC/LICENSE" "$APP/Contents/Resources/MediaRemoteAdapter-LICENSE.txt"

echo "==> Signing ($SIGN_IDENTITY)"
codesign "${SIGN_ARGS[@]}" "$APP/Contents/Frameworks/MediaRemoteAdapter.framework"
codesign "${SIGN_ARGS[@]}" "$APP/Contents/Helpers/topshelf-hook"
codesign "${SIGN_ARGS[@]}" "$APP"
# What macOS uses to recognise the app when it remembers a permission.
codesign -d -r- "$APP" 2>&1 | sed -n 's/^designated => /    identity: /p'

echo "==> Built $APP"

if [ "${1:-}" = "--install" ]; then
    pkill -x TopShelf 2>/dev/null || true
    rm -rf /Applications/TopShelf.app
    cp -R "$APP" /Applications/TopShelf.app
    open /Applications/TopShelf.app
    echo "==> Installed to /Applications and launched"
fi
