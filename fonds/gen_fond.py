#!/usr/bin/env python3
"""Génère un fond d'écran original façon « pluie de code » en couleurs néon.

Usage : python3 gen_fond.py <dossier_sortie>
Produit : matrix-neon.png (fond) et verrouillage.png (version floutée et assombrie).
"""
import math
import random
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

W, H = 3840, 2400  # 16:10, mis à l'échelle sans perte sur 1920x1200 / 1920x1080
SEED = 35
FONT = "/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf"
GLYPHS = "0123456789ABCDEF<>{}[]/=;:$#*+-_|01010101"

# Dégradé néon de gauche à droite : cyan -> violet -> magenta
NEON = [(0, 240, 255), (60, 140, 255), (138, 43, 255), (214, 40, 240), (255, 43, 160)]


def lerp(a, b, t):
    return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3))


def neon_at(x_ratio):
    pos = x_ratio * (len(NEON) - 1)
    i = min(int(pos), len(NEON) - 2)
    return lerp(NEON[i], NEON[i + 1], pos - i)


def main(out_dir: Path):
    random.seed(SEED)
    out_dir.mkdir(parents=True, exist_ok=True)

    bg = Image.new("RGB", (W, H))
    px = ImageDraw.Draw(bg)
    for y in range(H):
        px.line([(0, y), (W, y)], fill=lerp((4, 2, 16), (16, 3, 34), y / H))

    glyph_layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    draw = ImageDraw.Draw(glyph_layer)

    for size, density, alpha_max in ((20, 0.75, 150), (32, 0.6, 230), (50, 0.4, 255)):
        font = ImageFont.truetype(FONT, size)
        step = int(size * 0.95)
        for x in range(0, W, step):
            if random.random() > density:
                continue
            color = neon_at(x / W)
            length = random.randint(8, 42)
            head_y = random.randint(-H // 4, H + H // 4)
            for k in range(length):
                y = head_y - k * step
                if y < -step or y > H:
                    continue
                if k == 0:
                    c, a = lerp(color, (255, 255, 255), 0.75), alpha_max
                else:
                    fade = (1 - k / length) ** 1.1
                    c, a = color, int(alpha_max * fade * random.uniform(0.6, 1.0))
                draw.text((x, y), random.choice(GLYPHS), font=font, fill=(*c, a))

    bg = bg.convert("RGBA")
    for radius in (40, 18, 8):          # bloom large + halo serré = effet néon
        glow = glyph_layer.filter(ImageFilter.GaussianBlur(radius))
        bg.alpha_composite(glow)
        bg.alpha_composite(glow)
    bg.alpha_composite(glyph_layer)

    over = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    od = ImageDraw.Draw(over)
    hy = int(H * 0.78)
    for i in range(40):
        a = int(120 * math.exp(-i / 8))
        od.line([(0, hy + i), (W, hy + i)], fill=(255, 43, 214, a))
        od.line([(0, hy - i), (W, hy - i)], fill=(0, 240, 255, a // 2))
    bg.alpha_composite(over.filter(ImageFilter.GaussianBlur(6)))

    vign = Image.new("L", (W, H), 0)
    vd = ImageDraw.Draw(vign)
    for r in range(60):
        vd.ellipse(
            [-W * 0.25 + r * 18, -H * 0.25 + r * 12, W * 1.25 - r * 18, H * 1.25 - r * 12],
            fill=int(255 * r / 60),
        )
    vign = vign.filter(ImageFilter.GaussianBlur(120))
    bg = Image.composite(bg, Image.new("RGBA", (W, H), (2, 0, 8, 255)), vign)

    final = bg.convert("RGB")
    final.save(out_dir / "matrix-neon.png", optimize=True)

    lock = final.filter(ImageFilter.GaussianBlur(28))
    lock = Image.blend(lock, Image.new("RGB", (W, H), (0, 0, 0)), 0.45)
    lock.save(out_dir / "verrouillage.png", optimize=True)


if __name__ == "__main__":
    main(Path(sys.argv[1] if len(sys.argv) > 1 else "."))
