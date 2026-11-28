"""Renders Buff Master's custom textures into media/ as 32-bit TGA.

All art is drawn white/grey so the add-on can tint it with SetVertexColor
(rank metal for the shield, purple for the trophy, blue/green for arrows).
Run from the add-on folder:  python design/make_textures.py
New texture files need a full game restart, not just /reload.
"""
import os
from PIL import Image, ImageDraw, ImageFilter

SS = 4  # supersampling factor
OUT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "media")


def canvas(size):
    return Image.new("RGBA", (size * SS, size * SS), (0, 0, 0, 0))


def save(img, size, name):
    img = img.resize((size, size), Image.LANCZOS)
    os.makedirs(OUT, exist_ok=True)
    img.save(os.path.join(OUT, name), compression=None)


def shield_points(w, h, inset):
    """Heater shield outline: gently curved top, straight sides, pointed base."""
    pts = []
    left, right, top, bottom = inset, w - inset, inset, h - inset
    cx = w / 2
    # Top edge dips slightly in the middle.
    for i in range(21):
        t = i / 20
        x = left + (right - left) * t
        y = top + (h * 0.04) * (1 - (2 * t - 1) ** 2)
        pts.append((x, y))
    # Right side straight, then a curve to the point.
    side_end = top + (bottom - top) * 0.45
    pts.append((right, side_end))
    for i in range(1, 31):
        t = i / 30
        # Quadratic bezier from (right, side_end) via (right, bottom-ish) to (cx, bottom)
        p0, p1, p2 = (right, side_end), (right - (right - cx) * 0.05, bottom - (bottom - side_end) * 0.25), (cx, bottom)
        x = (1 - t) ** 2 * p0[0] + 2 * (1 - t) * t * p1[0] + t ** 2 * p2[0]
        y = (1 - t) ** 2 * p0[1] + 2 * (1 - t) * t * p1[1] + t ** 2 * p2[1]
        pts.append((x, y))
    # Mirror back up the left side.
    mirrored = [(w - x, y) for (x, y) in reversed(pts[21:])]
    return pts + mirrored[1:]


def vertical_gradient(size, top, bottom):
    g = Image.new("L", (1, size))
    for y in range(size):
        t = y / (size - 1)
        g.putpixel((0, y), int(top + (bottom - top) * t))
    return g.resize((size, size))


def shield():
    size = 128
    S = size * SS
    img = canvas(size)

    def mask(inset):
        m = Image.new("L", (S, S), 0)
        ImageDraw.Draw(m).polygon(shield_points(S, S, inset), fill=255)
        return m

    outer, rim, face = mask(2 * SS), mask(9 * SS), mask(14 * SS)

    # Dark outline.
    img.paste((40, 40, 40, 255), (0, 0), outer)
    # Rim: bright metal, lighter at the top.
    rim_col = Image.merge("RGBA", [vertical_gradient(S, 255, 150)] * 3 + [Image.new("L", (S, S), 255)])
    img.paste(rim_col, (0, 0), rim)
    # Thin dark groove between rim and face.
    groove = mask(12 * SS)
    img.paste((70, 70, 70, 255), (0, 0), groove)
    # Face: diagonal sheen from top-left.
    face_l = Image.new("L", (S, S))
    px = face_l.load()
    for y in range(S):
        for x in range(0, S, 1):
            t = (x * 0.4 + y) / (S * 1.4)
            px[x, y] = int(235 - 95 * t)
    face_col = Image.merge("RGBA", [face_l] * 3 + [Image.new("L", (S, S), 255)])
    img.paste(face_col, (0, 0), face)
    # Soft highlight blob near the upper left of the face.
    hl = Image.new("L", (S, S), 0)
    ImageDraw.Draw(hl).ellipse((S * 0.22, S * 0.14, S * 0.55, S * 0.42), fill=90)
    hl = hl.filter(ImageFilter.GaussianBlur(S * 0.05))
    hl = Image.composite(hl, Image.new("L", (S, S), 0), face)
    white = Image.new("RGBA", (S, S), (255, 255, 255, 255))
    img = Image.composite(white, img, hl)
    save(img, size, "shield.tga")


def trophy():
    size = 64
    S = size * SS
    img = canvas(size)
    d = ImageDraw.Draw(img)
    u = S / 64
    dark, body, light = (60, 60, 60, 255), (215, 215, 215, 255), (255, 255, 255, 255)
    # Handles (rings either side of the cup).
    w = int(4 * u)
    d.ellipse((6 * u, 12 * u, 24 * u, 32 * u), outline=dark, width=w + int(3 * u))
    d.ellipse((40 * u, 12 * u, 58 * u, 32 * u), outline=dark, width=w + int(3 * u))
    d.ellipse((7.5 * u, 13.5 * u, 22.5 * u, 30.5 * u), outline=body, width=w)
    d.ellipse((41.5 * u, 13.5 * u, 56.5 * u, 30.5 * u), outline=body, width=w)
    # Cup: flat rim, rounded bowl.
    d.rounded_rectangle((14 * u, 6 * u, 50 * u, 12 * u), radius=2 * u, fill=dark)
    d.chord((14 * u, -12 * u, 50 * u, 42 * u), 0, 180, fill=dark)
    d.rectangle((14 * u, 8 * u, 50 * u, 16 * u), fill=dark)
    d.chord((16.5 * u, -10 * u, 47.5 * u, 39.5 * u), 0, 180, fill=body)
    d.rectangle((16.5 * u, 8.5 * u, 47.5 * u, 16 * u), fill=body)
    d.rounded_rectangle((15.5 * u, 7 * u, 48.5 * u, 11 * u), radius=1.5 * u, fill=light)
    # Sheen down the left of the bowl.
    d.rounded_rectangle((21 * u, 13 * u, 25 * u, 30 * u), radius=2 * u, fill=light)
    # Stem and base.
    d.polygon([(28 * u, 38 * u), (36 * u, 38 * u), (34 * u, 48 * u), (30 * u, 48 * u)], fill=dark)
    d.polygon([(29.5 * u, 38 * u), (34.5 * u, 38 * u), (33 * u, 47 * u), (31 * u, 47 * u)], fill=body)
    d.rounded_rectangle((20 * u, 47 * u, 44 * u, 53 * u), radius=2 * u, fill=dark)
    d.rounded_rectangle((21.5 * u, 48.5 * u, 42.5 * u, 51.5 * u), radius=1 * u, fill=body)
    d.rounded_rectangle((16 * u, 53 * u, 48 * u, 60 * u), radius=2 * u, fill=dark)
    d.rounded_rectangle((17.5 * u, 54.5 * u, 46.5 * u, 58.5 * u), radius=1.5 * u, fill=light)
    save(img, size, "trophy.tga")


def arrow():
    size = 32
    S = size * SS
    img = canvas(size)
    d = ImageDraw.Draw(img)
    u = S / 32
    # Shaft + head, pointing right.
    d.polygon([(4 * u, 12.5 * u), (17 * u, 12.5 * u), (17 * u, 6 * u), (29 * u, 16 * u),
               (17 * u, 26 * u), (17 * u, 19.5 * u), (4 * u, 19.5 * u)], fill=(255, 255, 255, 255))
    save(img, size, "arrow.tga")


if __name__ == "__main__":
    shield()
    trophy()
    arrow()
    print("wrote", OUT)
