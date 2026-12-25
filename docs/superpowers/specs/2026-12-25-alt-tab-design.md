# Alt + Tab in the overview

**Replaced on 26 December 2026 by `2026-12-25-alt-tab-like-fathom-design.md`. None of this is in the code any more.**

Asked for on 25 December 2026.

## Why

Alt + Tab goes to the window used before, but shows nothing: past the second window you
are guessing, and windows on other workspaces or minimized ones are out of its reach.
The overview shows them all, and only needs a way to go through them with one hand.

## What it does

- A quick tap goes to the window used before on this workspace, and again goes back. No
  overview, nothing moves. That is what Alt + Tab did already.
- With Alt kept down for a fifth of a second the overview comes up, with the ring on the
  window it would go to. Tab goes on, Shift + Tab goes back, letting go of Alt goes there.
- The order is this workspace by last use, then this screen's others, then the minimized
  windows, and round again. A minimized one comes back to the workspace you are on.
- The one it is on is shown in front of whatever covers it.
- With Alt down the arrow keys, Enter, Esc and a click work as well. Tab goes on from
  where the arrows went. Moving the pointer changes nothing: a nudge must not decide
  where you end up.
- After Esc, letting go of Alt does nothing.
- A tap never waits for the shell, which can be busy for a moment. Until the overview has
  come, letting go of Alt is a quick tap, and the overview does not turn up afterwards.
- The pointer goes along to the window, as Hyprland's own settings have it. Otherwise the
  next touch of the mouse would give the keyboard to whatever lies under it.
- Small pinned windows, such as a dictation bubble, are left out.

## Ways to do it

1. **Quick tap without, hold with the overview (chosen).** The common case stays instant,
   and the overview comes when there is something to look for.
2. The overview at every tap. Simple, but it flashes by each time you go back and forth.
3. A small row of windows of its own, as in other systems. A second thing to draw and to
   learn, next to an overview that shows more.

## How

- `native/liftoff.lua` has the keys, because it also works when the shell does not. It
  takes the order from Hyprland, does a quick tap by itself, and otherwise tells the
  overview which window is next and when Alt is let go. A shortcut on letting go of Alt
  does not fire once another key was pressed, so it watches the key itself.
- `HyprDesktop.qml` passes that on, and tells it when the overview has come and where the
  arrow keys went. From the first of those on, the overview does the switching.
- `Liftoff.qml` shows it and goes there.
- `setup.sh off` gives Alt + Tab back to whatever had it. It loads after your own
  shortcuts, so none of your files change.
- `tests/tab.test.lua` runs the Lua with a stand-in for Hyprland.

## Left out

A preference for it, windows on other monitors, and holding Tab down to run through them.
