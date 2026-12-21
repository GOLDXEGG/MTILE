#!/bin/sh
# Uninstall mtile: everything Scripts/build.sh and the menu bar put on the system.
#   ./Scripts/uninstall.sh        ask before each step (incl. whether to keep config.json)
#   ./Scripts/uninstall.sh --yes  no questions; keeps ~/.config/mtile
#   ./Scripts/uninstall.sh --all  no questions; removes ~/.config/mtile too
set -e

LABEL="com.mtile.agent"
BUNDLE_ID="com.mtile.app"
AGENT="$HOME/Library/LaunchAgents/$LABEL.plist"
APP="$HOME/Applications/mtile.app"
CLI="/opt/homebrew/bin/mtile"
LOGS="$HOME/Library/Logs/mtile"
CONFIG="$HOME/.config/mtile"

YES=0; ALL=0
case "$1" in
    --yes) YES=1 ;;
    --all) YES=1; ALL=1 ;;
esac

ask() {   # ask "question" -> 0 on y
    [ "$YES" = 1 ] && return 0
    printf '%s [y/N] ' "$1"
    read -r a
    [ "$a" = "y" ] || [ "$a" = "Y" ]
}

echo "mtile をアンインストールします。"
ask "続けますか？" || { echo "やめました。"; exit 0; }

# 1. LaunchAgent first, so launchd does not bring mtile back after it is stopped.
launchctl bootout "gui/$(id -u)/$LABEL" >/dev/null 2>&1 || true
if [ -f "$AGENT" ]; then
    rm -f "$AGENT"
    echo "削除: $AGENT"
fi

# 2. Stop any running copy (SIGTERM; mtile exits 0 on it).
pkill -x mtile 2>/dev/null && sleep 1 || true
pkill -9 -x mtile 2>/dev/null || true

# 3. The app bundle and the CLI copy.
for p in "$APP" "$CLI"; do
    if [ -e "$p" ]; then
        rm -rf "${p:?}"
        echo "削除: $p"
    fi
done

# 4. Accessibility grant and logs.
tccutil reset Accessibility "$BUNDLE_ID" >/dev/null 2>&1 || true
if [ -d "$LOGS" ]; then
    rm -rf "${LOGS:?}"
    echo "削除: $LOGS"
fi

# 5. Settings (config.json, imported menu bar icon).
if [ -d "$CONFIG" ]; then
    if [ "$ALL" = 1 ] || { [ "$YES" = 0 ] && ask "設定（$CONFIG）も削除しますか？"; }; then
        rm -rf "${CONFIG:?}"
        echo "削除: $CONFIG"
    else
        echo "残しました: $CONFIG"
    fi
fi

echo "アンインストールしました。"
