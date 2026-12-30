---
name: foray-theme
description: Designs a theme for Foray, a Mac launcher, as a folder of files, covering the launcher's colours, an icon, a heading font and a living scene drawn by a Metal shader. Use when the user wants Foray to look different, asks for a new theme, or wants to change, share or fix one. Not for other Foray settings or its code.
---

# Design a Foray theme

A theme is a folder. Foray shows it the moment it is saved, and again after every change, so the user can watch you work.

`~/Library/Application Support/Foray/Settings/Themes/<id>/`

| File | What it is |
| --- | --- |
| `theme.json` | Name, colours for a dark and a light Mac, corner sizes. The only file that is required |
| `scene.metal` | One function that draws the living picture in the first run, Settings and updates |
| `icon.png` or `icon.svg` | The theme's icon, 512 x 512, a rounded square with about 50 px of clear margin |
| `mark.svg` | A one-colour mark for the launcher's corner, 30 x 30. Only its shape is used |
| `heading.ttf` or `.otf` | A font for headings and for `word()` in the scene. Only one the user may share, such as an OFL font, with its licence beside it |

## Make one

```sh
F=/Applications/Foray.app/Contents/MacOS/Foray
$F --new-theme rainy-day                        # a complete working example to change
$F --check-theme rainy-day /tmp/rainy-day       # what is wrong, contrast, graphics time, and pictures
```

1. **Ask or decide what it is about.** One idea the user would recognise in any single frame. "Foray" means a quick trip out and
   back, so a scene where something leaves and returns fits well. A palette alone is a weak theme.
2. Start from `--new-theme` and replace everything: colours, scene, icon, mark, name, line and author. Nothing of the example should be left.
3. Run `--check-theme` and **look at the pictures**. `gallery-dark` and `gallery-light` show nearly everything at once, as Tab on the
   theme does in Foray. Then `panel-*-search`, `run-light-*` and `run-dark-*` (the scene above real text), `scene-pointer` (the pointer
   right of the middle) and `icon-*`. The number in `scene-first-50` is the progress; those at 50 and 100 are just after an event. Say what is wrong with them, fix it, and look again, at least three times. It shows no window and takes no focus.
4. Tell the user to type `theme` in Foray, move to it, press Tab to see everything and Return to use it. Or set `"theme": "rainy-day"` in `../local.json`.

A mistake never breaks Foray: a folder it can't read is left out, and one broken halfway through an edit keeps its last good version.

## Colours

`#rrggbb` or `#rrggbbaa`. Each of `dark` and `light` needs these:

| Key | Where it shows |
| --- | --- |
| `tint` | The launcher's ground, laid over the blurred desktop. Below about `cc` alpha, text gets hard to read over some desktops |
| `ink`, `dim` | Names; and everything secondary |
| `hair`, `key` | Thin lines; the small keys in the bottom line |
| `selection` | One or more colours of the chosen row, left to right, or top to bottom with `"selectionVertical": true` |
| `accent` | The text cursor and the dot for news. Used sparingly |

Optional: `selectionEdge`, `selectionGlow`, `selectedInk`, `selectedDim` (for a selection too strong for `ink` and `dim`), `rim` (a list,
the 1 pt edge from top to bottom), `sheen` (a colour that fades down from the top). Beside them: `radius` (6 to 28), `selectionRadius`
(0 to 19), `restAfter` (seconds, below).

Main buttons are filled with the first `selection` colour, solid, and written on in white or a dark ink, whichever reads better.

Keep text at a contrast of 4.5 or more. The checker measures it over a black and a white desktop. Give the light version as much care as the dark one.

## The scene

```metal
float3 scene(float2 p, constant Scene &s, texture2d<float> text)   // p in points from the top left; return 0 to 1
```

| Value | Meaning |
| --- | --- |
| `s.size`, `s.scale` | `float2`, `float`. Points, and pixels per point. It is shown wide (760 x 320), small (480 x 300) and at other sizes |
| `s.progress`, `s.speed` | 0 to 1 through the first run, or the real progress of a download; and how fast it is changing, per second, 0 at rest. **Something must visibly travel with it** |
| `s.event` | Seconds since something was found or finished, 1000 if nothing was. The moment to celebrate briefly |
| `s.pointer` | `float2`, in points, far away when the pointer is elsewhere |
| `s.time`, `s.hour` | Seconds running; the user's hour of the day, 0 to 24 |
| `s.place` | `int`: `FIRST_RUN`, `UPDATE` or `PREVIEW` |
| `s.accent` | `float4`: the accent colour the user chose for their Mac. For a scene that should follow it, as Classic's does |
| `s.word` | How much of the width of its box `word()` fills, 0 to 1. 0 when there is no word |
| `s.dark` | `int`: 1 on a dark Mac. A scene may stay dark on both |

Ready to use: `hash(p)`, `noise(p)`, `grain(p, s)` (fixed film grain, about -0.5 to 0.5), and `word(text, uv)`, the typed or found word as
0 to 1 for `uv` from 0 to 1 in a 4:1 box. There are no other textures, files or passes, and no network.
Your own functions and `constant` tables may stand above `scene`. Metal's own names, such as `half`, can't be variables. All values not marked
otherwise are `float`.

- Same values, same picture. Nothing is remembered between frames.
- It rests: `restAfter` seconds after the last event it stops, so it must look good standing still. With Reduce Motion it is only ever still.
- Under 3 ms a frame. Other programs using the graphics chip make it read higher: run the checker three times and go by the lowest. Prefer closed formulas to loops, and never loop without a small fixed end. Above 12 ms Foray switches the scene off.
- On `FIRST_RUN` and `UPDATE` text stands right below the scene, on the solid `tint`. Leave the bottom third calm. Either fade it to
  that colour yourself, for dark and for light, or let it end like a framed picture, on purpose.

## What a theme can't do

It can't move, delay or animate the launcher, change its font or layout, run code outside the shader, or reach the network or files.
Speed is what Foray is for.

## Share it

Zip the folder. To install one, unzip it into `Themes`. Read `theme.json` and `scene.metal` from someone else before installing, as with
any file. To offer it to everyone, open a pull request that adds the folder to `Resources/Themes` in https://github.com/gradigit/foray,
with only work and fonts you may give away under the MIT licence or the OFL.
