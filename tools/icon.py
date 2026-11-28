"""Draws Lumen's app icon (light, dark and tinted) into the asset catalog.

Run: python3 tools/icon.py
"""
import math
import pathlib

from PIL import Image, ImageChops, ImageDraw, ImageFilter

S = 2048  # drawn at 2x, then downsampled for smooth edges
OUT = pathlib.Path(__file__).resolve().parent.parent / "Lumen/Assets.xcassets/AppIcon.appiconset"


def lerp(a, b, t):
    return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(len(a)))


def diagonal_gradient(c1, c2):
    small = Image.new("RGB", (256, 256))
    px = small.load()
    for y in range(256):
        for x in range(256):
            t = (x + y) / 510
            t = t * t * (3 - 2 * t)
            px[x, y] = lerp(c1, c2, t)
    return small.resize((S, S), Image.BICUBIC)


def radial(color, center, radius, strength):
    layer = Image.new("RGBA", (S, S), color + (0,))
    mask = Image.new("L", (S, S), 0)
    d = ImageDraw.Draw(mask)
    cx, cy = center
    for i in range(60, 0, -1):
        r = radius * i / 60
        a = int(255 * strength * (1 - i / 60) ** 1.6)
        d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=a)
    layer.putalpha(mask)
    return layer


def rounded_triangle(cx, cy, size, radius):
    """Points of a play triangle with rounded corners."""
    h = size * math.sqrt(3) / 2
    pts = [(cx - h / 3, cy - size / 2), (cx - h / 3, cy + size / 2), (cx + 2 * h / 3, cy)]
    out = []
    for i in range(3):
        p0, p1, p2 = pts[i - 1], pts[i], pts[(i + 1) % 3]
        v1 = (p0[0] - p1[0], p0[1] - p1[1])
        v2 = (p2[0] - p1[0], p2[1] - p1[1])
        l1, l2 = math.hypot(*v1), math.hypot(*v2)
        a = (p1[0] + v1[0] / l1 * radius, p1[1] + v1[1] / l1 * radius)
        b = (p1[0] + v2[0] / l2 * radius, p1[1] + v2[1] / l2 * radius)
        for k in range(13):
            t = k / 12
            x = (1 - t) ** 2 * a[0] + 2 * (1 - t) * t * p1[0] + t ** 2 * b[0]
            y = (1 - t) ** 2 * a[1] + 2 * (1 - t) * t * p1[1] + t ** 2 * b[1]
            out.append((x, y))
    return out


def lens(base, rim_alpha, fill_alpha, highlight_alpha):
    """A glass disc: soft fill, bright rim and a curved specular highlight."""
    c = S / 2
    r = S * 0.33
    glass = Image.new("RGBA", (S, S), (255, 255, 255, 0))
    d = ImageDraw.Draw(glass)
    d.ellipse([c - r, c - r, c + r, c + r], fill=(255, 255, 255, fill_alpha))
    rim = Image.new("RGBA", (S, S), (255, 255, 255, 0))
    ImageDraw.Draw(rim).ellipse([c - r, c - r, c + r, c + r], outline=(255, 255, 255, rim_alpha), width=int(S * 0.012))
    rim = rim.filter(ImageFilter.GaussianBlur(S * 0.002))
    spec = Image.new("RGBA", (S, S), (255, 255, 255, 0))
    ImageDraw.Draw(spec).arc([c - r * 0.86, c - r * 0.86, c + r * 0.86, c + r * 0.86], 200, 285,
                             fill=(255, 255, 255, highlight_alpha), width=int(S * 0.03))
    spec = spec.filter(ImageFilter.GaussianBlur(S * 0.008))
    shadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).ellipse([c - r, c - r + S * 0.03, c + r, c + r + S * 0.03], fill=(20, 0, 40, 90))
    shadow = shadow.filter(ImageFilter.GaussianBlur(S * 0.04))
    out = Image.alpha_composite(base, shadow)
    out = Image.alpha_composite(out, glass)
    out = Image.alpha_composite(out, rim)
    return Image.alpha_composite(out, spec)


def play(base, fill_top, fill_bottom):
    c = S / 2
    tri = rounded_triangle(c + S * 0.012, c, S * 0.3, S * 0.045)
    mask = Image.new("L", (S, S), 0)
    ImageDraw.Draw(mask).polygon(tri, fill=255)
    grad = Image.new("RGBA", (S, S))
    gd = ImageDraw.Draw(grad)
    for y in range(S):
        gd.line([(0, y), (S, y)], fill=lerp(fill_top, fill_bottom, y / S))
    shadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    shadow.paste((40, 0, 60, 110), mask=mask.filter(ImageFilter.GaussianBlur(S * 0.02)))
    shadow = ImageChops.offset(shadow, 0, int(S * 0.018))
    out = Image.alpha_composite(base, shadow)
    grad.putalpha(mask)
    return Image.alpha_composite(out, grad)


def light():
    base = diagonal_gradient((58, 22, 140), (255, 62, 110)).convert("RGBA")
    base = Image.alpha_composite(base, radial((255, 170, 120), (S * 0.78, S * 0.82), S * 0.6, 0.55))
    base = Image.alpha_composite(base, radial((120, 140, 255), (S * 0.18, S * 0.15), S * 0.55, 0.5))
    base = lens(base, rim_alpha=150, fill_alpha=46, highlight_alpha=170)
    return play(base, (255, 255, 255, 255), (255, 226, 236, 255))


def dark():
    base = diagonal_gradient((14, 12, 24), (30, 14, 34)).convert("RGBA")
    base = Image.alpha_composite(base, radial((255, 60, 110), (S * 0.5, S * 0.55), S * 0.5, 0.35))
    base = lens(base, rim_alpha=110, fill_alpha=22, highlight_alpha=120)
    return play(base, (255, 120, 150, 255), (190, 90, 255, 255))


def tinted():
    base = Image.new("RGBA", (S, S), (0, 0, 0, 255))
    base = lens(base, rim_alpha=120, fill_alpha=30, highlight_alpha=130)
    return play(base, (255, 255, 255, 255), (220, 220, 220, 255))


def save(img, name):
    img.convert("RGB").resize((1024, 1024), Image.LANCZOS).save(OUT / name, optimize=True)


if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True)
    save(light(), "AppIcon-1024.png")
    save(dark(), "AppIcon-dark-1024.png")
    save(tinted(), "AppIcon-tinted-1024.png")
    print("wrote", sorted(p.name for p in OUT.glob("*.png")))
