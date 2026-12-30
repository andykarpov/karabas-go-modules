#!/usr/bin/env python3
"""The reference of kg_panel_scaler: the numbers of its modes, the picture it must give, a test picture.

panel_ref.py numbers                          check HTOT / LINES / DELAY / RING of the modes of the cores
panel_ref.py test W H out.hex                 a test picture: a one pixel frame, noise, gradients, text-like lines
panel_ref.py png in.png out.hex               a PNG as the input (needs Pillow)
panel_ref.py check W H BITS in.hex out.txt    the panel frames of the testbench against the model
panel_ref.py topng out.txt out.png            the last frame as a PNG (Pillow)
"""
import random
import sys

BAYER = [[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]]
# name, pixel clock MHz, line, visible, lines, visible, HTOT, LINES, DELAY, RING, BANK_AW
MODES = [
    ("menu 800x600", 40.0, 1056, 800, 628, 600, 2062, 804, 6000, 2, 11),
    ("boardtest 800x600", 450 / 11, 1056, 800, 628, 600, 2016, 804, 5920, 2, 11),
    ("menu 640x480", 25.0, 800, 640, 525, 480, 2074, 810, 11000, 12, 13),
]


def numbers():
    bad = 0
    for name, mhz, ht, w, vt, h, htot, lines, delay, ring, aw in MODES:
        t = ht * 100 / mhz
        vis = w * 100 / mhz
        total = t * vt
        rest = total - htot * lines
        early = late = 1e9
        for y in range(768):
            n = y * h // 768
            start = delay + y * htot                       # clocks after pixel 0 of line 0 of the core
            nxt = min(n + 1, h - 1)
            early = min(early, start + 1024 - (nxt * t + vis))  # the next line is written before it is read
            early = min(early, start - nxt * t)
            late = min(late, (n + 2 * ring) * t - start)   # and this one is not written over yet
        ok = 772 <= lines <= 812 and 0 <= rest < htot and early > 200 and late > 200 and ring * w <= 1 << aw
        bad += not ok
        print("%-18s T %.1f frame %.0f: %d lines of %d + %.0f; reserve %.0f clocks to the write, %.0f to the next one%s"
              % (name, t, total, lines, htot, rest, early, late, "" if ok else "  ERROR"))
    print("panel_ref numbers: %d errors" % bad)
    return bad


def to6(v, d):
    return min((v + d) >> 4, 63)


def model(px, w, h, bits):
    if bits == 8:
        src = [[[(c << 2) | (c >> 6) for c in p] for p in row] for row in px]
    else:
        src = [[[(lambda q: (q << 4) | (q >> 2))(to6(c << 2, BAYER[y & 3][x & 3])) for c in p]
                for x, p in enumerate(row)] for y, row in enumerate(px)]
    step = 25 if w == 800 else 20
    out = []
    for y in range(768):
        n, f = divmod(y * step, 32)
        if n >= h - 1:
            n, f = h - 1, 0
        a = src[n]
        b = src[min(n + 1, h - 1)]
        col = [[a[x][c] + (((b[x][c] - a[x][c]) * f + 16) >> 5) for c in range(3)] for x in range(w)]
        for x in range(1024):
            m, g = divmod(x * step, 32)
            if m >= w - 1:
                m, g = w - 1, 0
            p, q = col[m], col[min(m + 1, w - 1)]
            d = BAYER[y & 3][(x + 1) & 3]
            v = [to6(p[c] + (((q[c] - p[c]) * g + 16) >> 5), d) for c in range(3)]
            out.append(v[0] << 12 | v[1] << 6 | v[2])
    return out


def test_picture(w, h):
    rnd = random.Random(1)
    px = []
    for y in range(h):
        row = []
        for x in range(w):
            if x in (0, w - 1) or y in (0, h - 1):
                p = (255, 255, 255)
            elif y < h // 4:
                p = tuple(rnd.randrange(256) for _ in range(3))
            elif y < h // 2:
                p = (x * 255 // w, 255 - x * 255 // w, y & 255)
            elif y < 3 * h // 4:
                p = (255, 255, 255) if (x ^ y) & 1 else (0, 0, 0)
            else:
                p = (rnd.choice((0, 255)),) * 3
            row.append(p)
        px.append(row)
    return px


def save_hex(px, name):
    with open(name, "w") as f:
        for row in px:
            for p in row:
                f.write("%02x%02x%02x\n" % tuple(p))


def frames(name):
    fr = []
    for line in open(name):
        if line.startswith("frame"):
            fr.append([])
        elif fr:
            fr[-1].append(int(line, 16) if "x" not in line else -1)
    return [f for f in fr if len(f) == 1024 * 768]


def main():
    a = sys.argv
    if a[1] == "numbers":
        return 1 if numbers() else 0
    if a[1] == "test":
        save_hex(test_picture(int(a[2]), int(a[3])), a[4])
    elif a[1] == "png":
        from PIL import Image
        im = Image.open(a[2]).convert("RGB")
        d = list(im.getdata())
        save_hex([d[y * im.width:(y + 1) * im.width] for y in range(im.height)], a[3])
    elif a[1] == "topng":
        from PIL import Image
        im = Image.new("RGB", (1024, 768))
        im.putdata([tuple(((v >> s & 63) << 2 | (v >> s & 63) >> 4) for s in (12, 6, 0)) for v in frames(a[2])[-1]])
        im.save(a[3])
    elif a[1] == "check":
        w, h = int(a[2]), int(a[3])
        d = [int(x, 16) for x in open(a[5]).read().split()]
        px = [[(v >> 16, v >> 8 & 255, v & 255) for v in d[y * w:(y + 1) * w]] for y in range(h)]
        want = model(px, w, h, int(a[4]))
        fr = frames(a[6])
        err = 0 if fr else 1
        for i, f in enumerate(fr):
            bad = [k for k in range(len(want)) if f[k] != want[k]]
            err += len(bad)
            if bad:
                k = bad[0]
                print("ERROR frame %d: %d pixels, the first x %d y %d: %05x, not %05x" % (i, len(bad), k % 1024, k // 1024, f[k], want[k]))
        print("panel_ref %sx%s %s bits, %d frames: %d errors" % (a[2], a[3], a[4], len(fr), err))
        return 1 if err else 0
    return 0


sys.exit(main())
