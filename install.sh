#!/bin/bash
# Installs dura-bunny and starts it. Run with sudo. Re-running upgrades the
# script and plist but keeps your apps list and settings.
set -eu
[ "$(id -u)" = 0 ] || { echo "Run with sudo: sudo ./install.sh" >&2; exit 1; }
cd "$(dirname "$0")"

LABEL=com.ollycostello.dura-bunny
CONF_DIR="/Library/Application Support/dura-bunny"

launchctl bootout "system/$LABEL" 2>/dev/null || true

install -d -o root -g wheel -m 755 /usr/local/bin "$CONF_DIR"
install -o root -g wheel -m 755 dura-bunny /usr/local/bin/dura-bunny
install -o root -g wheel -m 644 "$LABEL.plist" "/Library/LaunchDaemons/$LABEL.plist"
for f in apps settings; do
	[ -f "$CONF_DIR/$f" ] || install -o root -g wheel -m 644 "defaults/$f" "$CONF_DIR/$f"
done

launchctl enable "system/$LABEL"
launchctl bootstrap system "/Library/LaunchDaemons/$LABEL.plist"
echo "dura-bunny is installed, running, and set to start when the Mac starts."
echo "Turn that off with: sudo dura-bunny autostart off"
