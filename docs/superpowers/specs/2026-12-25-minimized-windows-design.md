# Minimized windows in the overview

Agreed 25 December 2026.

## Why

Liftoff shows every window on every workspace, except the ones Omarchy has minimized.
Those wait on a special workspace, which the overview leaves out. No window should be
out of its reach.

## What it does

- Minimized windows stand in a row along the bottom, above the search line, in all three
  views, labelled "Minimized". With none there is no row, and everything is where it was.
- Clicking one, or finding it by name and pressing Enter, brings it back to the workspace
  you are on and goes there. That is what Omarchy's dock does.
- Dragged out, it goes where any window can be dropped: a workspace, a number along the
  top, the +, between two workspaces. The overview stays open.
- A window dragged to the bottom is minimized. While one is held the label says "Drop here
  to minimize". With nothing minimized yet, a strip saying so takes the place of the search
  line.
- `Super + W` closes the one you point at.
- In Spread nothing can be dragged, as before.

## Ways to show them

1. **A row along the bottom (chosen).** Every one is in sight and nothing is covered. The
   workspaces are up to about a fifth smaller while it is there.
2. An extra workspace. Little to build, but floating windows keep their places when they
   are minimized, so they would lie on top of each other.
3. On the workspace each came from. That says where it was, but covers what is open there.

## How

- `lib/Layout.js` places the row and says how much room it takes from the rest. A minimized
  window has `DOWN` for its workspace.
- `HyprDesktop.qml` lists them, minimizes and restores. Omarchy moves a minimized window to
  `special:minimized` and tags it `omarchy-minimized-from-<workspace>`; the dock and the bar
  go by both, so Liftoff does the same. It does not run Omarchy's command for it, because
  that goes to the window's workspace afterwards and refuses to work without the dock.
- `Liftoff.qml` draws the row and takes clicks, keys and drags to and from it.
- The Hyprland plugin does not change.

## Left out

The Quake console, the scratchpad and other special workspaces, and a preference to hide
the row.
