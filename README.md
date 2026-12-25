<p align="center">
  <img src="assets/hero.webp" alt="Liftoff: every window on every workspace, one swipe away">
</p>

A live window overview for [Omarchy](https://omarchy.org). Swipe up with three fingers and your desktop lifts away under them, to show every window on every workspace. Click one and you are there.

It is drawn in your own theme, font and wallpaper, and works with the keyboard too.

<p align="center">
  <img src="assets/demo.webp" alt="The trackpad gestures as they happen: three fingers up to see every window, a click to go to one, a drag to put a window beside another, three fingers down to go back">
</p>

## Install

```bash
omarchy plugin add https://github.com/vijaypotnuru/omarchy-liftoff.git --enable
~/.config/omarchy/plugins/itskaitou.liftoff/setup.sh on
```

`setup.sh` builds a small Hyprland plugin (it needs `cmake` and a C++ compiler) and gives Liftoff the three-finger swipe up and `Alt + Tab`. On a stock Omarchy that swipe opens the console, which stays on `Super + backtick`. None of your Hyprland config is edited, and `setup.sh off` gives both back to whatever had them. If the plugin cannot be built, the swipe still opens the overview, in one motion.

### No trackpad?

Open it with a key or a mouse button instead. Put either line, or both, in `~/.config/hypr/bindings.lua`:

```lua
o.bind("SUPER + D", "Liftoff", hl.dsp.global("liftoff:toggle"))
o.bind("SUPER + mouse:274", "Liftoff", hl.dsp.global("liftoff:toggle"))
```

The first is `Super + D`, the second is `Super` and a middle click. Do the same again to close it. With it open, the mouse wheel moves sideways a column at a time.

## Use

| In the overview | |
|---|---|
| Click a window | go to it |
| Drag a window | move it to another workspace, onto the side of a tile you drop it on, or beside another tile on its own. Between two, it gets a new one there; on the + or anywhere else, one at the end; on a number along the top, that one |
| Drag a window up to the numbers | pick a layout for its workspace, see [Snap layouts](#snap-layouts) |
| Drag a workspace | by the title bar that comes up when you point above it, or its wallpaper: swap it with another, or drop it on a number along the top to give it that one |
| Click a minimized window, in the row along the bottom | bring it back to the workspace you are on |
| Drag a window down there | minimize it. Drag one out to put it on a workspace |
| Two fingers up on a workspace | close everything on it, as does × on its title bar |
| `Super + W` | close the window you point at |
| `Super + Shift + 1` to `0` | move the window you point at to that workspace |
| Two fingers sideways | go along a column at a time, with more workspaces than fit |
| Type | find a window, Enter goes to it |
| Arrows, Enter | choose with the keyboard |
| Click a number along the top, or `1` to `9` | go to that workspace, empty or not |
| Swipe down, Esc | go back |

### Snap layouts

As in Windows 11. Drag a window up towards the numbers and four layouts come up below them: halves, wide left (two thirds and one), thirds and quarters. Drop it on a spot and it goes there, on the workspace it is on. Then the next spot offers your other windows, from any workspace of this screen and the minimized ones too.

| While a spot is offered | |
|---|---|
| Click a window, or arrows and Enter | put it there, and go on to the next spot |
| Type | only windows that match |
| Esc, or a click beside them | leave it at that. Other windows of that workspace take the spots that are left, one each. With none, they stay empty |

With every spot filled, windows of that workspace that got none move together to the first free one. A spot stays empty until a window opens on that workspace, or leaves it.

These are ordinary tiles, so you can resize and move them as always.

### Alt + Tab

Tap it to go to the window you used before, on whatever workspace that is, and again to go back. Keep `Alt` down and your windows come up as a stack of live cards, the last used in front and older ones further back, with a map of your workspaces below. Let go of `Alt` to go to the one in front. This is [Fathom](https://github.com/mtolhuys/fathom) by Maarten Tolhuijs, built into Liftoff.

| With `Alt` down | |
|---|---|
| `Tab`, `Shift + Tab` | one window further, one back. Keep `Tab` down to run through them |
| `↓` and `↑`, mouse wheel | the same, up to the last and the first |
| `→` and `←`, `1` to `9` | the next or previous workspace, or that one |
| `Home`, `End`, `Page Up`, `Page Down` | the first, the last, five at a time |
| Type | only windows that match |
| `Enter`, or click a window, on the map too | go there at once |
| `Space` | keep it open without `Alt` |
| Esc, or click beside the windows | leave everything as it was. Esc first clears what you typed |

Minimized windows come last, and come back to the workspace you are on.

## Make it yours

**Preferences**, bottom right, has three views, following your fingers or snapping open, how far your fingers travel, and window names on or off.

| Grid | Strip | Spread |
|---|---|---|
| ![Grid](assets/grid.webp) | ![Strip](assets/strip.webp) | ![Spread](assets/spread.webp) |
| Every workspace, side by side | This workspace large, the rest above | Every window on its own |

## Good to know

- Pictures of your windows stay in memory and are never saved or sent anywhere.
- It stands by, unseen, so a swipe starts at once. That costs some memory and no CPU, and it steps aside while something is fullscreen.
- The Hyprland plugin only fits the Hyprland it was built for. After an update it is built again at the next login.
- After `omarchy plugin update`, run `setup.sh on` again, then log out and in to get the new version.
- Windows are asked to close, so one with unsaved work can still ask you first.
- Minimized windows are the ones Omarchy minimizes with `Super + M`, so its dock has the same ones.
- `Super + W` and `Super + Shift +` a number are whatever keys do that for you. In the overview they need the Hyprland plugin.
- Dropping a window on a certain side of a tile is for the dwindle layout, and needs the Hyprland plugin. Without it the window goes wherever Hyprland puts it.
- Snap layouts are for the dwindle layout too, and need the Hyprland plugin. On a workspace where Omarchy floats every window, they do not come up.
- With three of the four quarters filled, the window next to the empty one takes its room. Tiles can leave room along the edges, but not in a corner.
- Without `preserve_split`, which Omarchy sets, Hyprland cuts tiles its own way. Then only the layouts come up that agree with it on your screen.
- `Super` + drag works too, the way it does on the desktop. That also needs the Hyprland plugin.
- It opens on the screen in use and shows that screen's workspaces.
- Small pinned windows, such as a dictation bubble, are not among those `Alt + Tab` goes through.
- You do not need the Fathom plugin for `Alt + Tab`. What you set for it in a `[fathom]` section of `~/.config/omarchy/shell.toml` counts here too, except for `show-scratchpads` and `open-on-single`.
- With Hyprland 0.57 the whole shell can go down when a window closes just as its live picture is taken, in the overview or in `Alt + Tab`. The Hyprland plugin prevents that, and Hyprland has it fixed for its next version.
- Tested on Hyprland 0.57.2.

## Remove

```bash
~/.config/omarchy/plugins/itskaitou.liftoff/setup.sh off
omarchy plugin remove itskaitou.liftoff
```

## Work on it

`tools/try.sh on` puts the last commit on your desktop, `off` takes it away.

```bash
node --test tests/lib.test.mjs
lua tests/tab.test.lua
lua tests/snap.test.lua
tests/view.test.sh
tests/overview.test.sh
cmake -S native -B build && cmake --build build && ctest --test-dir build
```

MIT licensed. The folder `fathom` is Maarten Tolhuijs's work, MIT licensed as well, with changes noted at the top of its files. The pictures show the Pistachio theme, and a wallpaper from Omarchy's Tokyo Night.
