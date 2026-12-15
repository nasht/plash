"""plash: rotate wallpapers from a local folder across every screen, with crossfade."""

import argparse
import json
import os
import random
import shutil
import subprocess
import sys
import tempfile
import time
from dataclasses import dataclass
from pathlib import Path

from PIL import Image, ImageOps

EXTS = {".jpg", ".jpeg", ".png", ".webp", ".bmp", ".gif", ".tif", ".tiff"}
FIT_MODES = ("fill", "fit", "stretch", "center", "tile")
FPS = 10  # crossfade frames/second for backends without a native transition
CACHE = Path(tempfile.gettempdir()) / "plash"


@dataclass(frozen=True)
class Screen:
    name: str
    x: int
    y: int
    w: int
    h: int

    @property
    def portrait(self):
        return self.h > self.w


def sh(*cmd):
    return subprocess.run(cmd, check=True, capture_output=True, text=True).stdout


# ---------- screens ----------

def detect_screens():
    if sys.platform == "darwin":
        from AppKit import NSScreen
        out = []
        for i, s in enumerate(NSScreen.screens()):
            f, k = s.frame(), s.backingScaleFactor()
            out.append(Screen(str(i), int(f.origin.x * k), int(f.origin.y * k),
                              int(f.size.width * k), int(f.size.height * k)))
        return out
    if os.environ.get("HYPRLAND_INSTANCE_SIGNATURE"):
        out = []
        for m in json.loads(sh("hyprctl", "monitors", "-j")):
            w, h = m["width"], m["height"]
            if m["transform"] % 2:  # 90/270 rotation (incl. flipped variants)
                w, h = h, w
            out.append(Screen(m["name"], m["x"], m["y"], w, h))
        return out
    if os.environ.get("SWAYSOCK"):
        return [Screen(o["name"], o["rect"]["x"], o["rect"]["y"],
                       round(o["rect"]["width"] * o["scale"]), round(o["rect"]["height"] * o["scale"]))
                for o in json.loads(sh("swaymsg", "-t", "get_outputs", "-r")) if o.get("active")]
    if sys.platform == "win32":
        import ctypes
        ctypes.windll.shcore.SetProcessDpiAwareness(2)  # real pixels, not scaled
    from screeninfo import get_monitors
    return [Screen(m.name or str(i), m.x, m.y, m.width, m.height) for i, m in enumerate(get_monitors())]


# ---------- images ----------

def is_portrait(path):
    with Image.open(path) as img:
        w, h = img.size
        if img.getexif().get(0x0112, 1) in (5, 6, 7, 8):  # EXIF says rotate 90/270
            w, h = h, w
    return h > w


class Deck:
    """Cycles through the folder; each screen draws the next image matching its orientation."""

    def __init__(self, folder, shuffle):
        self.folder, self.shuffle, self.queue, self._portrait = Path(folder), shuffle, [], {}

    def scan(self):
        files = sorted(p for p in self.folder.rglob("*") if p.suffix.lower() in EXTS and p.is_file())
        if self.shuffle:
            random.shuffle(files)
        return files

    def portrait(self, p):
        if p not in self._portrait:
            try:
                self._portrait[p] = is_portrait(p)
            except OSError:
                self._portrait[p] = None  # unreadable: never matches, still usable as a last resort
        return self._portrait[p]

    def next(self, want_portrait=None):
        for _ in range(2):  # current round, then one fresh round (picks up new files)
            for i, p in enumerate(self.queue):
                if want_portrait is None or self.portrait(p) == want_portrait:
                    return self.queue.pop(i)
            self.queue += self.scan()
        if not self.queue:
            sys.exit(f"plash: no images found in {self.folder}")
        return self.queue.pop(0)  # no image of that orientation exists: use anything


def render(path, w, h, fit, bg):
    with Image.open(path) as src:
        img = ImageOps.exif_transpose(src).convert("RGB")
    if fit == "fill":
        return ImageOps.fit(img, (w, h), Image.LANCZOS)
    if fit == "stretch":
        return img.resize((w, h), Image.LANCZOS)
    canvas = Image.new("RGB", (w, h), bg)
    if fit == "tile":
        for x in range(0, w, img.width):
            for y in range(0, h, img.height):
                canvas.paste(img, (x, y))
        return canvas
    if fit == "fit":
        img = ImageOps.contain(img, (w, h), Image.LANCZOS)
    canvas.paste(img, ((w - img.width) // 2, (h - img.height) // 2))  # "center" crops if larger
    return canvas


def span(screens, images, bg):
    """One image covering the whole virtual desktop, for OSes that only take a single spanned wallpaper."""
    x0, y0 = min(s.x for s in screens), min(s.y for s in screens)
    canvas = Image.new("RGB", (max(s.x + s.w for s in screens) - x0, max(s.y + s.h for s in screens) - y0), bg)
    for s, img in zip(screens, images):
        canvas.paste(img, (s.x - x0, s.y - y0))
    return canvas


class Writer:
    """Unique file per frame: macOS and GNOME ignore a wallpaper change if the path is unchanged."""

    def __init__(self):
        CACHE.mkdir(exist_ok=True)
        self.n, self.files = 0, []

    def __call__(self, img):
        self.n += 1
        path = CACHE / f"{os.getpid()}-{self.n}.jpg"
        img.save(path, quality=95)
        self.files.append(path)
        while len(self.files) > 3 * 8:  # keep recent frames; OS may still be reading them
            self.files.pop(0).unlink(missing_ok=True)
        return str(path)


# ---------- backends: set(screens, images, fade) ----------

class Swww:
    native_fade = True

    def __init__(self):
        if subprocess.run(["swww", "query"], capture_output=True).returncode:
            subprocess.Popen(["swww-daemon"], start_new_session=True)
            time.sleep(1)
        self.write = Writer()

    def set(self, screens, images, fade):
        for s, img in zip(screens, images):
            sh("swww", "img", "-o", s.name, self.write(img), "--resize", "no",
               "--transition-type", "fade", "--transition-duration", str(fade or 0.001))


class Swaybg:
    native_fade = True  # shortcut: hard cut, swaybg can't fade without flicker; install swww for crossfade

    def __init__(self):
        print("plash: swww not found, using swaybg without crossfade", file=sys.stderr)
        self.write, self.procs = Writer(), {}

    def set(self, screens, images, fade):
        for s, img in zip(screens, images):
            old = self.procs.get(s.name)
            self.procs[s.name] = subprocess.Popen(["swaybg", "-o", s.name, "-i", self.write(img), "-m", "fill"])
            if old:
                time.sleep(0.3)  # let the new surface map before removing the old one
                old.terminate()


class Mac:
    native_fade = False

    def __init__(self):
        self.write = Writer()

    def set(self, screens, images, fade):
        from AppKit import NSScreen, NSWorkspace
        from Foundation import NSURL
        ws, ns = NSWorkspace.sharedWorkspace(), NSScreen.screens()
        for s, img in zip(screens, images):
            ws.setDesktopImageURL_forScreen_options_error_(NSURL.fileURLWithPath_(self.write(img)),
                                                           ns[int(s.name)], {}, None)


class Windows:
    native_fade = False

    def __init__(self):
        import winreg
        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, r"Control Panel\Desktop", 0, winreg.KEY_SET_VALUE) as k:
            winreg.SetValueEx(k, "WallpaperStyle", 0, winreg.REG_SZ, "22")  # span across monitors
            winreg.SetValueEx(k, "TileWallpaper", 0, winreg.REG_SZ, "0")
        self.write, self.bg = Writer(), "black"

    def set(self, screens, images, fade):
        import ctypes
        ctypes.windll.user32.SystemParametersInfoW(20, 0, self.write(span(screens, images, self.bg)), 3)


class Gnome:
    native_fade = False

    def __init__(self):
        sh("gsettings", "set", "org.gnome.desktop.background", "picture-options", "spanned")
        self.write, self.bg = Writer(), "black"

    def set(self, screens, images, fade):
        uri = "file://" + self.write(span(screens, images, self.bg))
        for key in ("picture-uri", "picture-uri-dark"):
            subprocess.run(["gsettings", "set", "org.gnome.desktop.background", key, uri], capture_output=True)


class Feh:
    native_fade = False

    def __init__(self):
        self.write, self.bg = Writer(), "black"

    def set(self, screens, images, fade):
        sh("feh", "--no-fehbg", "--no-xinerama", "--bg-fill", self.write(span(screens, images, self.bg)))


def pick_backend():
    if sys.platform == "darwin":
        return Mac()
    if sys.platform == "win32":
        return Windows()
    if "GNOME" in os.environ.get("XDG_CURRENT_DESKTOP", ""):
        return Gnome()
    if os.environ.get("WAYLAND_DISPLAY"):
        if shutil.which("swww"):
            return Swww()
        if shutil.which("swaybg"):
            return Swaybg()
        sys.exit("plash: on Wayland, install swww (recommended) or swaybg")
    if shutil.which("feh"):
        return Feh()
    # shortcut: no KDE Plasma backend; add one via plasma-apply-wallpaperimage if needed
    sys.exit("plash: no supported wallpaper setter found (install feh on X11)")


# ---------- main ----------

def main(argv=None):
    ap = argparse.ArgumentParser(prog="plash", description="Wallpaper slideshow from a local folder, on every screen.")
    ap.add_argument("folder", help="folder of images (searched recursively)")
    ap.add_argument("-i", "--interval", type=float, default=300, help="seconds each image is shown (default 300)")
    ap.add_argument("-f", "--fade", type=float, default=1.0, help="crossfade seconds, 0 to disable (default 1)")
    ap.add_argument("-m", "--fit", choices=FIT_MODES, default="fill", help="how images fit the screen (default fill)")
    ap.add_argument("--bg", default="black", help="background colour for fit/center/tile (default black)")
    ap.add_argument("--order", choices=("shuffle", "name"), default="shuffle")
    ap.add_argument("--any-orientation", action="store_true",
                    help="don't match portrait images to portrait screens")
    ap.add_argument("--once", action="store_true", help="set one round of wallpapers and exit")
    a = ap.parse_args(argv)
    if not Path(a.folder).is_dir():
        ap.error(f"not a folder: {a.folder}")

    screens = detect_screens()
    backend = pick_backend()
    backend.bg = a.bg
    deck = Deck(a.folder, a.order == "shuffle")
    print(f"plash: {len(screens)} screen(s): " + ", ".join(f"{s.name} {s.w}x{s.h}" for s in screens))

    prev = None
    while True:
        paths = [deck.next(None if a.any_orientation else s.portrait) for s in screens]
        new = [render(p, s.w, s.h, a.fit, a.bg) for p, s in zip(paths, screens)]
        for s, p in zip(screens, paths):
            print(f"  {s.name}: {p}")
        if prev and a.fade > 0 and not backend.native_fade:
            steps = max(1, round(a.fade * FPS))
            for i in range(1, steps):
                t = time.monotonic()
                backend.set(screens, [Image.blend(o, n, i / steps) for o, n in zip(prev, new)], a.fade)
                time.sleep(max(0, a.fade / steps - (time.monotonic() - t)))
        backend.set(screens, new, a.fade)
        prev = new
        if a.once:
            return
        time.sleep(a.interval)


def cli():
    try:
        main()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    cli()
