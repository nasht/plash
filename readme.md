# plash

A wallpaper slideshow you run from the command line. Point it at a folder and it shows a different image on every screen, with a crossfade between images. It works on Linux, macOS and Windows.

This is a new tool. It shares only a name with Sindre Sorhus's closed-source macOS app Plash.

## Install

```sh
uv tool install .        # or: pipx install .  /  pip install .
```

## Usage

```sh
plash ~/Pictures/wallpapers                  # change images every 5 min, 1 s crossfade, fill
plash ~/Pictures -i 60 -f 2.5 -m fit --bg '#111'
plash ~/Pictures --once                      # set one round and exit
```

| Option | Default | |
|---|---|---|
| `-i, --interval` | `300` | Seconds each image is shown |
| `-f, --fade` | `1` | Crossfade length in seconds (`0` turns it off) |
| `-m, --fit` | `fill` | `fill` (crop to cover), `fit` (letterbox), `stretch`, `center` (no scaling), `tile` |
| `--bg` | `black` | Background colour behind `fit`, `center` and `tile` |
| `--order` | `shuffle` | `shuffle` or `name` |
| `--any-orientation` | off | By default, portrait screens get portrait images and landscape screens get landscape images |

The folder is searched recursively and rescanned after each round, so images you add are picked up. Images are rotated according to their EXIF data. If no image matches a screen's orientation, plash uses any image.

## How it sets the wallpaper

| Platform | Backend | Crossfade |
|---|---|---|
| macOS | NSWorkspace, one image per screen | stepped frames |
| Windows | one image spanned across all monitors | stepped frames |
| GNOME | `gsettings`, spanned | stepped frames |
| Wayland (Hyprland, Sway, …) | [`swww`](https://github.com/LGFae/swww), one image per output | native |
| Wayland without swww | `swaybg` | none, hard cut |
| X11 | `feh`, spanned | stepped frames |

KDE Plasma is not supported yet.

## Test

```sh
python test_plash.py
```
