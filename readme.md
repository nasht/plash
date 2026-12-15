# plash

Shows a website, an image or a folder slideshow on your Mac desktop. It sits above the wallpaper and below the desktop icons, on every screen, in every Space. Your real wallpaper isn't touched.

It isn't affiliated with Sindre Sorhus's macOS app [Plash](https://sindresorhus.com/plash).

## Install

Needs macOS 13 or later and Xcode or the Swift toolchain.

```sh
swift build -c release
cp .build/release/plash /usr/local/bin/   # or anywhere on your PATH
```

## Usage

```sh
plash start                          # start the menu bar app in the background
plash website https://example.com    # show a website
plash website ~/dash/index.html      # or a local page
plash image ~/Pictures/art.png       # show one image
plash folder ~/Pictures/wallpapers   # slideshow, every 5 min by default
plash set interactive on             # click and type in the website
plash set interval 60
plash status
plash quit
```

`plash run` runs the app in the terminal, and Ctrl+C stops it. The background app writes its log to `~/Library/Logs/plash.log`.

The menu bar icon has the same controls: pick a website, image or folder, toggle **Interactive website**, change the fit and the slideshow interval, skip to the next image, reload, or open the config file.

| Setting | Default | |
|---|---|---|
| `interactive` | `off` | Website takes clicks and keys. While on, the overlay covers the desktop icons so they don't take the clicks |
| `fit` | `fill` | `fill` (crop to cover), `fit` (letterbox), `stretch`, `center` (no scaling) |
| `background` | `#000000` | Colour behind `fit` and `center` |
| `interval` | `300` | Folder: seconds per image |
| `fade` | `1` | Crossfade seconds, `0` for none |
| `order` | `shuffle` | Folder: `shuffle` or `name` |
| `match-orientation` | `on` | Folder: portrait images on portrait screens, landscape on landscape |

Settings live in `~/Library/Application Support/plash/config.json`. The CLI and the menu both write to it, and the CLI tells the running app to reload it.

## How it works

plash opens one borderless window per screen at the desktop window level. The wallpaper is drawn below that level, and Finder's desktop icons are drawn one level above it. The windows let clicks through to the desktop unless the website is interactive. Screens being plugged in, unplugged, rotated or rearranged are picked up as they happen.

Websites use WebKit. A page with a transparent background lets the wallpaper show through. Images are decoded upright (EXIF applied) and scaled to fit each screen, and HEIC works too. The folder is searched recursively and rescanned after each round, so images you add are picked up.

## Test

```sh
swift test
```
