# Alt + Tab the way Fathom does it

Asked for on 25 December 2026. Replaces `2026-12-25-alt-tab-design.md`.

**State: built.**

## What it does

- Every window on every workspace and screen, by when it was last used, as a stack of live
  cards that recede, with the depth gauge and the map of workspaces. As in Fathom: Tab and
  Shift + Tab go round, arrows, wheel, 1 to 9, Home, End and Page keys, typing filters,
  Space keeps it open, Enter or a click picks, Esc clears the filter or closes.
- A quick tap goes to the window used before, on any workspace, and shows nothing. The view
  comes after 90 ms. Letting go of Alt goes to the card in front.

Different on purpose:

- Small pinned windows, such as a dictation bubble, are left out.
- Minimized windows come last, say "minimized", and come back to the workspace in use.
- From an empty workspace the first one is the window used last.
- `show-scratchpads` and `open-on-single` in `[fathom]` do nothing: a tap would have to know
  them too, and it does not ask the shell.

Better than in Fathom 0.3.7:

- The wheel works while Alt is down. Qt turns it by a quarter then, and Fathom's handler
  waits for up and down only. Also a notch of a mouse is one window, not a quarter of one.

## How

- `fathom/` is Fathom 0.3.7 (`e8d31e1`) in its own layout (`src`, `i18n`, `LICENSE`), so a
  newer version is easy to compare. Only `Fathom.qml` (the controller), `FieldSurface.qml`,
  `FieldView.qml` and the two catalogs differ. Out: its global shortcuts, IPC, shell hooks,
  benchmark (`FrameProbe.qml`, `Stats.js`), and its own requests to Hyprland.
- `native/liftoff.lua` has the keys, says which windows there are and in what order, and does
  all the switching, so a tap never waits for the shell and both go by the same order. It
  tells the shell `liftoffswitch,<turn>,<what>[,<address>…]`; the file explains each. A name
  of its own, so an older shell or Lua file ignores the other.
- The shell answers `here(turn)` when the view is up, `over(turn)` when it closed, and
  `land(turn, address)` for a pick. The number keeps a late answer from touching the next turn.
- `land` waits, looking every 5 ms, until neither the view nor the overview holds the
  keyboard, then brings back a minimized window, raises, and focuses last: with `no_warps`,
  raising a window focuses whatever is under the pointer.
- A submap is on from `here` until Alt goes up, `over`, or the file loads without the view.
  It is reset in the key hook, before Hyprland looks at the shortcuts.
- If the file loads while the view is up, it takes that over as its turn (`join`), as does Tab
  when the view was kept open with Space.
- Only the Lua file says that Alt went up. The view does not listen for it as well, or a late
  one could end the next turn.
- The overview: `show` closes it as usual underneath, `tap` at once. Both clear `chosen` and
  `going`, or it would pull the focus back. Opening it cancels the view.
- The wallpaper comes from `Wallpaper.qml` with the overview's decode size, so it is there at
  once instead of being decoded each time.
- Nobody may leave the view loaded: called for and then nothing for a second, or its screen
  unplugged, and it closes.
- Layer `liftoff-tab`, with Fathom's rule: no animation, blur, `ignore_alpha = 0.3`.

The view's window is made at every press, as in Fathom, and is seen after about 120 ms (90 of
them on purpose). Kept standing by like the overview's it was 100, for some 50 MB of graphics
memory, no blur, and a second window to move along between screens. Drawing it too faintly to
see during the 90 ms gained nothing.

## Checked in a hidden desktop, Hyprland 0.57.2

- Push-to-talk on right Alt starts and stops as it should with the submap reset in the key
  hook, and `Alt + Space` does not fire while it is on. Without a submap it does.
- A window opened out of sight is last in the focus history, not -1.
- On an empty workspace `hl.get_active_window()` is nil.
- A tab behind another in its group is not `hidden`, and `hl.dsp.focus` brings it up.
- Focusing a window under an open special workspace closes that one.
- Hyprland does not answer when a picture is asked for of a window that has just closed.
  See below.

## A window that closes under its live card

Each card asks for a new picture some 30 times a second. Asked for one of a window that closed
a millisecond ago, Hyprland 0.57.2 only writes a line in its log. The shell hears of the
closing next and gives back the picture that was never made, and for that Hyprland cuts it
off (`invalid object`): bar, notifications, everything goes, until Omarchy starts the shell
again. The overview has the same pictures, and Fathom too.

So the Hyprland plugin keeps a closed window until every program has given back its handle for
it, and for a second at most (`native/Closed.hpp`). Asked for a picture of it, Hyprland says no,
which the shell can take. Nothing else notices: a closed window ends after 10 ms, where it took
1 to 3. Meanwhile it takes part in nothing, being unmapped and off Hyprland's lists.

With windows closing at a random moment of the view, two at a time, the shell went down in 9 of
116 tries before and in none of 123 after; held up for an instant meanwhile, in 6 of 37 and in
none of 42. Hyprland has it fixed for the version after 0.57.2, and this can go then. Without
the plugin the danger is there as before.

## Tests

`tests/tab.test.lua` for the keys, the order, the turns and the landing, `tests/view.test.sh`
for the view, both without a desktop, and `native/tests` for how long a closed window is kept.
The rest was tried in a hidden desktop: all of the above, letting go at about the moment it
comes up, a shell that hangs, two screens, groups, the console, fullscreen windows, what
programs see of the keys, and a small program that asks for pictures of closed windows.
