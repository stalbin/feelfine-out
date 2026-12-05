"""Gör FEEL/FINE OUT-ikonerna genom att färga om FEEL/FINE-ikonerna.

Grönt blir lila, snedstrecket behåller sin brandgula färg och bakgrunden
blir mörklila. Kör: python3 tool/make_icons.py [väg till feelfine/assets]
"""
import sys
from PIL import Image

SRC = sys.argv[1] if len(sys.argv) > 1 else "/home/staffan/feelfine/assets"
DST = "assets"

# Originalfärger i FEEL/FINE-ikonen -> nya färger.
BG, DARK, BELL, WHITE, ORANGE = (0, 150, 136), (0, 77, 64), (0, 105, 92), (255, 255, 255), (255, 112, 67)

def mapping(bg, dark, bell):
    return {BG: bg, DARK: dark, BELL: bell, WHITE: WHITE, ORANGE: ORANGE}

def dist2(a, b):
    return sum((x - y) ** 2 for x, y in zip(a, b))

def recolor(path, out, cmap):
    im = Image.open(path).convert("RGBA")
    src = list(cmap.keys())
    cache = {}
    px = im.load()
    for y in range(im.height):
        for x in range(im.width):
            r, g, b, a = px[x, y]
            if a == 0:
                continue
            key = (r, g, b)
            if key not in cache:
                # Kantpixlar är blandningar av två färger: hitta paret och blandningen.
                best = None
                for i in range(len(src)):
                    for j in range(i, len(src)):
                        p, q = src[i], src[j]
                        d = [q[k] - p[k] for k in range(3)]
                        dd = sum(v * v for v in d)
                        t = 0.0 if dd == 0 else max(0.0, min(1.0, sum((key[k] - p[k]) * d[k] for k in range(3)) / dd))
                        m = tuple(p[k] + t * d[k] for k in range(3))
                        e = dist2(key, m)
                        if best is None or e < best[0]:
                            best = (e, p, q, t)
                _, p, q, t = best
                P, Q = cmap[p], cmap[q]
                cache[key] = tuple(round(P[k] + t * (Q[k] - P[k])) for k in range(3))
            px[x, y] = cache[key] + (a,)
    im.save(out)

if __name__ == "__main__":
    DARK_PURPLE = (0x38, 0x0E, 0x6B)   # bakgrund i appikonen
    INK = (0x4A, 0x14, 0x8C)           # text och konturer (Material Purple 900)
    BELL_P = (0x6A, 0x1B, 0x9A)        # klockornas insida (Purple 800)
    OUTLINE_ON_DARK = (0x18, 0x04, 0x30)
    icon_map = mapping(DARK_PURPLE, OUTLINE_ON_DARK, BELL_P)
    recolor(f"{SRC}/icon/feelfine-icon-1024.png", f"{DST}/icon/once-icon-1024.png", icon_map)
    recolor(f"{SRC}/icon/feelfine-icon-foreground.png", f"{DST}/icon/once-icon-foreground.png", icon_map)
    recolor(f"{SRC}/logo.png", f"{DST}/logo.png", mapping(DARK_PURPLE, INK, BELL_P))
    print("klart")
