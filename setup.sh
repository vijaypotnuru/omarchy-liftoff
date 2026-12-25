#!/bin/bash
# Gives three fingers up and Alt + Tab to Liftoff.
#   ./setup.sh on    build the Hyprland plugin and set the swipe and the keys
#   ./setup.sh off   give them back
# None of your own config files are edited: both live in a file of their own
# among Omarchy's toggles, which Hyprland reads at login and at every reload.
set -euo pipefail

here=$(dirname "$(realpath "$0")")
data="${XDG_DATA_HOME:-$HOME/.local/share}/liftoff"
toggle="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy/toggles/hypr/liftoff.lua"

case "${1:-}" in
on)
  mkdir -p "$data" "$(dirname "$toggle")"
  # The same plugin again can stay as it is. The Lua file is no part of it.
  same=$([[ -f $data/loaded ]] && diff -rq -x liftoff.lua "$here/native" "$data/native" >/dev/null 2>&1 && echo yes || true)
  install -m755 "$here/native/load.sh" "$data/load.sh"
  if [[ -z $same ]]; then
    rm -rf "$data/native"
    cp -r "$here/native" "$data/native" # to build again after a Hyprland update
    "$data/load.sh" unload || echo "The previous Liftoff plugin would not unload; log out and in to finish the update."
    rm -f "$data"/liftoff*.so
  fi
  cp "$here/native/liftoff.lua" "$toggle"
  hyprctl reload >/dev/null
  if "$data/load.sh"; then echo "Ready. Swipe up with three fingers, and the overview follows them. Or press Alt + Tab and keep Alt down."
  else echo "Ready. Swipe up with three fingers, or press Alt + Tab and keep Alt down. It opens in one motion: the Hyprland plugin did not load. $data/build.log says how building it went."; fi
  ;;
off)
  rm -f "$toggle"
  if [[ -d $data ]]; then install -m755 "$here/native/load.sh" "$data/load.sh"; "$data/load.sh" unload || true; fi
  hyprctl reload >/dev/null
  rm -rf "$data/native"
  rm -f "$data"/liftoff*.so "$data/load.sh" "$data/build.log" "$data/loaded"
  rmdir "$data" 2>/dev/null || true
  echo "Three fingers up and Alt + Tab are back to what they were."
  ;;
*) echo "Usage: ./setup.sh on|off"; exit 1 ;;
esac
