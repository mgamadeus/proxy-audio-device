# The app icon

A volume knob with a green arc on dark glass ("variant B"; the owner chose it from three on 2026-12-13).

| File | |
|---|---|
| `pegel-b.svg`, `pegel-b-1024.png` | the icon, 1024×1024, transparent background, on the macOS grid (shape 824 px, 100 px margin, shadow in the file) |
| `pegel-b-small.svg` | a simplified drawing for 16 and 32 px: wider arc, stronger pointer, knob without rim |
| `Pegel.iconset/` | the ten PNGs from 16 to 1024 px; 16 and 32 px from the small drawing, the rest from the normal one |
| `Pegel.icns` | built from the iconset; `make-app.sh` copies it into the bundle (`CFBundleIconFile`) |
| `pegel-b-menu.svg`, `pegel-b-menu-18/-36/-54.png` | the same mark for the menu bar, black on transparent, 18×18 pt at 1x/2x/3x, meant as a template image. **Not used**: the menu bar shows the system's speaker symbol, which tells level and mute |

Colours: arc `#2FA878` → `#8CECC4`, pointer `#40BF8C`, surface `#343D3A` → `#111614`.

After changing a drawing, render the PNGs of the iconset anew and rebuild the icon:

    iconutil -c icns Pegel.iconset -o Pegel.icns

The drawings were generated in another project whose sources no longer exist; these files are the source.
