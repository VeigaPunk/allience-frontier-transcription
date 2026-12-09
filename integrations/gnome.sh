#!/usr/bin/env bash
# GNOME: create a custom shortcut "AFT toggle" on Pause.
# Review before running; it appends to your existing custom keybindings.
set -euo pipefail
base=/org/gnome/settings-daemon/plugins/media-keys
path=$base/custom-keybindings/aft/
list=$(gsettings get org.gnome.settings-daemon.plugins.media-keys custom-keybindings)
if [[ $list != *"'$path'"* ]]; then
  if [[ $list == "@as []" || $list == "[]" ]]; then list="['$path']"; else list="${list%]}, '$path']"; fi
  gsettings set org.gnome.settings-daemon.plugins.media-keys custom-keybindings "$list"
fi
schema=org.gnome.settings-daemon.plugins.media-keys.custom-keybinding:$path
gsettings set "$schema" name 'AFT toggle'
gsettings set "$schema" command 'aft toggle'
gsettings set "$schema" binding 'Pause'
echo "GNOME shortcut set: Pause -> aft toggle"
