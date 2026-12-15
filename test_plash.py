"""Self-check: python test_plash.py"""
import tempfile
from pathlib import Path

from PIL import Image

import plash

d = Path(tempfile.mkdtemp())
Image.new("RGB", (400, 200), "red").save(d / "land.jpg")
Image.new("RGB", (200, 400), "blue").save(d / "port.png")
exif = Image.Exif(); exif[0x0112] = 6  # stored landscape, displays portrait
Image.new("RGB", (400, 200), "green").save(d / "rot.jpg", exif=exif)
(d / "notes.txt").write_text("ignored")

assert plash.is_portrait(d / "port.png") and plash.is_portrait(d / "rot.jpg") and not plash.is_portrait(d / "land.jpg")

for fit in plash.FIT_MODES:
    assert plash.render(d / "land.jpg", 300, 500, fit, "black").size == (300, 500), fit
assert plash.render(d / "land.jpg", 800, 800, "fit", "white").getpixel((0, 0)) == (255, 255, 255)
assert plash.render(d / "land.jpg", 800, 800, "tile", "white").getpixel((799, 799))[0] > 200  # tiled red

deck = plash.Deck(d, shuffle=False)
picks = [deck.next(True) for _ in range(4)]
assert {p.name for p in picks} == {"port.png", "rot.jpg"}, picks
assert deck.next(False).name == "land.jpg"
assert len(plash.Deck(d, False).scan()) == 3

s = [plash.Screen("a", 0, 0, 100, 50), plash.Screen("b", 100, -20, 50, 100)]
c = plash.span(s, [Image.new("RGB", (x.w, x.h), "red") for x in s], "black")
assert c.size == (150, 100)
print("ok")
