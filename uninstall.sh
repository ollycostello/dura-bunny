#!/bin/bash
# Stops and removes dura-bunny, its settings and its log, puts lid sleep
# back to normal, and cancels the daily wake if available hours set one. Run with sudo.
set -eu
[ "$(id -u)" = 0 ] || { echo "Run with sudo: sudo ./uninstall.sh" >&2; exit 1; }

LABEL=com.ollycostello.dura-bunny

launchctl bootout "system/$LABEL" 2>/dev/null || true
launchctl enable "system/$LABEL" 2>/dev/null || true
pmset -a disablesleep 0
# Cancel the daily wake if available hours set one.
if grep -q '^AVAILABLE_FROM=' "/Library/Application Support/dura-bunny/settings" 2>/dev/null; then pmset repeat cancel; fi
rm -f /usr/local/bin/dura-bunny "/Library/LaunchDaemons/$LABEL.plist" /var/run/dura-bunny.state /var/log/dura-bunny.log
rm -rf "/Library/Application Support/dura-bunny"
echo "dura-bunny is removed and lid sleep is back to normal."
