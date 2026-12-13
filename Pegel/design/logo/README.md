# The app icon and the menu bar mark

A volume knob with a green arc on dark glass (the owner chose it from three drafts on 2026-12-13).

| File | |
|---|---|
| `Pegel.icon/` | **the source of the app icon**, in the format of Apple's Icon Composer: `icon.json` (the fill of the plate, the groups, their shadow and gloss) and `Assets/` with one SVG per layer (`arc`, `knob`, `pointer`), each on a 1024×1024 canvas **without** plate, margin or shadow |
| `pegel-b.svg`, `pegel-b-1024.png` | the first complete drawing with its own plate, margin and shadow. For pictures (a README, a web page), **not for the app**: see below |
| `pegel-b-menu.svg` | the mark for the menu bar, 18×18 pt. The app draws it in code (`MenuBarIcon` in `DeviceStyle.swift`) so that the arc follows the level; this file is the reference for the geometry |

Colours: arc `#2FA878` → `#8CECC4`, pointer `#40BF8C`, plate `#343D3A` → `#111614`.

## Why not an .icns

Since macOS 26 the system draws the shape of an app icon itself. A classic `.icns` that brings its own
rounded plate, margin and shadow is treated as a foreign picture: Launchpad and the Dock put it, shrunk,
onto a grey plate of their own (seen here: the knob small and doubled inside a light frame). The first
delivery of this icon was such an `.icns` and looked wrong for that reason.

What the system wants is a `.icon` package: flat layers that fill the canvas, the plate's colour as a
value in `icon.json`. `make-app.sh` hands it to `actool`, which writes `Assets.car` (named in Info.plist
as `CFBundleIconName`) and, on its own, a `Pegel.icns` for systems before macOS 26.

## Changing it

- Edit the layer SVGs or `icon.json` by hand, or open `Pegel.icon` in Icon Composer (inside Xcode:
  Open Developer Tool › Icon Composer).
- Draw shapes as **filled paths**, not as strokes: a stroked open arc came out of `actool` with a faint
  line between its ends. Gradients in the SVG are kept.
- The gloss on the arc is switched off (`"specular": false` for its group); the knob keeps it.
- Look at the result without installing: compile as `make-app.sh` does and view the `Pegel.icns` it writes
  (`iconutil -c iconset Pegel.icns -o out.iconset`).
