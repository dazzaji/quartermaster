#!/bin/sh
# Stops the widget and removes its login item. Leaves this folder, which holds your policy and dates, for you to delete.
cd "$(dirname "$0")"; HERE=$(pwd); L=local.usage-widget
launchctl bootout "gui/$(id -u)/$L" 2>/dev/null
pkill -f "$HERE/Usage Widget.app/Contents/MacOS/UsageWidget"
rm -f "$HOME/Library/LaunchAgents/$L.plist"
echo "Usage Widget is stopped and will not start again. To remove everything, put $HERE in the Trash."
