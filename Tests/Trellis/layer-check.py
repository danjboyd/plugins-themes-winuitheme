"""Checks the WinUITheme role pack's layers in Trellis's pack-check pictures.

WinUI draws cards, settings groups and list rows on a layer a step lighter
than the window (CardBackgroundFillColorDefault), and an InfoBar's severity
as a tinted fill.  This reads the settings and dashboard screens of the pack
gallery and fails if a settings card is the page's colour, or if the success
and error InfoBars aren't tinted.  Points are in the 900 and 1280 px renders
of the pinned Trellis gallery; plain Python, no imaging library.

Usage: python layer-check.py <pack-check png folder>

Copyright (C) 2026 Daniel Boyd
Licensed under the GNU LGPL, version 2.1 or later; see COPYING.LIB.
"""
import os
import struct
import sys
import zlib


def load(path):
    data = open(path, 'rb').read()
    i, idat = 8, b''
    while i < len(data):
        n, kind = struct.unpack('>I4s', data[i:i + 8])
        chunk = data[i + 8:i + 8 + n]
        i += 12 + n
        if kind == b'IHDR':
            w, h, depth, ctype = struct.unpack('>IIBB', chunk[:10])
        elif kind == b'IDAT':
            idat += chunk
    bpp = {2: 3, 6: 4}[ctype]
    raw = zlib.decompress(idat)
    stride = w * bpp
    rows, prev, o = [], bytearray(stride), 0
    for _ in range(h):
        f = raw[o]
        r = bytearray(raw[o + 1:o + 1 + stride])
        o += 1 + stride
        for x in range(stride):
            a = r[x - bpp] if x >= bpp else 0
            u = prev[x]
            c = prev[x - bpp] if x >= bpp else 0
            if f == 1:
                r[x] = (r[x] + a) & 255
            elif f == 2:
                r[x] = (r[x] + u) & 255
            elif f == 3:
                r[x] = (r[x] + (a + u) // 2) & 255
            elif f == 4:
                pa, pb, pc = abs(u - c), abs(a - c), abs(a + u - 2 * c)
                r[x] = (r[x] + (a if pa <= pb and pa <= pc else u if pb <= pc else c)) & 255
        rows.append(r)
        prev = r

    def px(x, y):
        return tuple(rows[y][x * bpp:x * bpp + 3])
    return px


def lum(c):
    return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]


def main(folder):
    failed = []

    def check(ok, what):
        print(('ok    ' if ok else 'FAIL  ') + what)
        if not ok:
            failed.append(what)

    for look in ('light', 'dark'):
        path = os.path.join(folder, 'settings-%s-900.png' % look)
        if not os.path.exists(path):
            check(False, '%s is missing' % path)
            continue
        px = load(path)
        page, card = px(100, 300), px(400, 110)
        check(lum(card) - lum(page) >= 3,
              'settings card is a layer above the page (%s): page #%02X%02X%02X, card #%02X%02X%02X'
              % ((look,) + page + card))

        path = os.path.join(folder, 'dashboard-%s-1280.png' % look)
        if not os.path.exists(path):
            check(False, '%s is missing' % path)
            continue
        px = load(path)
        ok_fill, err_fill = px(700, 136), px(700, 253)
        check(ok_fill[1] > ok_fill[0] and ok_fill[1] > ok_fill[2] + 6,
              'success InfoBar has its green fill (%s): #%02X%02X%02X' % ((look,) + ok_fill))
        check(err_fill[0] > err_fill[1] + 6,
              'error InfoBar has its red fill (%s): #%02X%02X%02X' % ((look,) + err_fill))
    return 1 if failed else 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1]))
