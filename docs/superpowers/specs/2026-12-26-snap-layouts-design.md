# Snap layouts in the overview

Agreed 26 December 2026, from a wireframe of two screens.

## Why

Windows 11 divides the screen by dropping a window on a small picture of a layout, and then
asks what goes in the rest. In Hyprland exact thirds or quarters take several shortcuts and a
resize. The overview can already drag windows, so it can have the same.

## What it does

- A window dragged up to the numbers brings up a bar below them with four layouts: Halves,
  Wide left (two thirds and one third), Thirds, Quarters. The numbers and the workspaces take
  a window as before: the bar only answers where it is, and goes once the pointer is below it.
- Dropped on a spot, the window goes there on its own workspace. A minimized one comes to the
  workspace in use.
- The workspace is then shown as large as life, and the next spot offers the other windows:
  those of that workspace first, minimized ones last. Click, or arrows and Enter, or type.
- Esc stops there. With the last spot filled, or no window left, it ends by itself. Either
  way you are on that workspace.

## Tiles, not floating windows

Windows puts snapped windows at a place and leaves the others behind them. Floating windows
would do that in Hyprland, with exact sizes and no plugin. But a new window opens as a tile,
under them and out of sight, and none of the shortcuts for tiles work on them. So a snap
layout is made of ordinary tiles. That leaves three questions.

**Exact thirds and quarters.** The dwindle layout cuts a tile in two for each window that
comes. The native plugin's `place()` already picks the tile and the side. The share is
`dwindle:default_split_ratio`, read at that moment, so `native/liftoff.lua` sets it for each
step and puts it back. Thirds are a cut at 1/3 and then one at 1/2 of the rest. The plugin
itself does not change, so nothing has to be built again.

**Windows that got no spot.** In a tiled layout nothing is behind anything. Until every spot
is taken they fill the ones that are left. After that they move, together, to the first free
workspace. With all ten in use they share the last spot.

**Empty spots.** Tiles always fill the workspace. A workspace rule with a large outer gap
keeps room free along an edge, and it goes as soon as a window comes or leaves there. In a
corner, with three of four quarters filled, there is no such gap: the neighbour takes the room.
The next spot to fill is therefore always one beside the others.

## How

- `lib/Snap.js` has the layouts, which spot is next, and the steps to get there. Pure geometry.
- `native/liftoff.lua` takes the steps and keeps room free.
- `HyprDesktop.qml` says where snap layouts can be used and passes the plan on.
- `Liftoff.qml` draws the bar and the filling, and takes drags, clicks and keys. Every step is
  done on the desktop at once, so it can be left at any of them.

## Left out

Shortcuts for snapping without the overview, layouts of your own, and remembering which
windows were snapped together.
