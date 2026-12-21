#!/bin/sh
# Build mtile: compile, sign, wrap in an .app bundle, install both.
#
# The re-sign matters. Rebuilding to the same path leaves the kernel holding a
# code-signature (cdhash) for the *previous* contents, and the fresh binary then
# either hangs in dyld at launch or dies with SIGKILL. Signing after every build
# keeps the on-disk signature and the contents in agreement.
#
# The .app bundle matters more. A bare executable has no CFBundleIdentifier, so
# TCC cannot identify it and attributes its Accessibility grant to whatever
# launched it — the terminal. That is why a terminal-started mtile worked while
# the launchd one sat forever at "waiting for permission": it was borrowing the
# terminal's permission, not holding its own. Inside a signed .app bundle mtile
# gets a real identity, appears in System Settings under its own name, and keeps
# the grant across logins with no terminal involved.
set -e
cd "$(dirname "$0")/.."

CONFIG="${1:-release}"
APP_DEST="$HOME/Applications/mtile.app"
CLI_DEST="/opt/homebrew/bin/mtile"

swift build -c "$CONFIG"

BIN=".build/$CONFIG/mtile"
codesign --force --sign - --identifier mtile "$BIN"

APP=".build/$CONFIG/mtile.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/mtile"
cp Scripts/Info.plist "$APP/Contents/Info.plist"

# A freshly-created bundle directory sometimes picks up a com.apple.FinderInfo
# xattr — Finder/Spotlight can set it on a just-mkdir'd folder asynchronously,
# so it can reappear between clearing it and signing — which codesign refuses
# to sign ("resource fork, Finder information, or similar detritus not
# allowed"). Retry once after clearing again if the first attempt hits that.
# Private temp file (mktemp), not a fixed name in the world-writable /tmp.
SIGN_ERR=$(mktemp)
xattr -cr "$APP"
if ! codesign --force --deep --sign - --identifier com.mtile.app "$APP" 2>"$SIGN_ERR"; then
    cat "$SIGN_ERR" >&2
    echo "codesign failed, likely the FinderInfo race above — clearing xattrs and retrying once" >&2
    sleep 1
    xattr -cr "$APP"
    codesign --force --deep --sign - --identifier com.mtile.app "$APP"
fi
rm -f "$SIGN_ERR"

# Install. Both destinations are replaced rather than overwritten in place: an
# in-place write keeps the old inode, and with it the kernel's cached cdhash.
mkdir -p "$(dirname "$APP_DEST")"
rm -rf "$APP_DEST"
cp -R "$APP" "$APP_DEST"

rm -f "$CLI_DEST"
cp "$BIN" "$CLI_DEST"
codesign --force --sign - --identifier mtile "$CLI_DEST"

echo "installed: $APP_DEST   (the agent runs this one — it owns the Accessibility grant)"
echo "installed: $CLI_DEST   (CLI subcommands: list-displays, init-config)"
