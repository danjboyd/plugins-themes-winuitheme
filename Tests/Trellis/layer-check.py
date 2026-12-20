"""Checks the WinUITheme role pack's layers and sizes in Trellis's pack-check pictures.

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

    # High contrast has no layer or severity fills (they're the window
    # colour), so cards and InfoBars must keep their stroke to show.
    path = os.path.join(folder, 'settings-contrast-900.png')
    if os.path.exists(path):
        px = load(path)
        page, rule = px(100, 300), px(400, 73)
        check(rule != page, 'settings card keeps its stroke in high contrast: #%02X%02X%02X' % rule)
    else:
        print('note  no high-contrast pictures')
    path = os.path.join(folder, 'dashboard-contrast-1280.png')
    if os.path.exists(path):
        px = load(path)
        page = px(5, 600)
        edge = [px(12, y) for y in range(118, 152)]
        check(any(c != page for c in edge), 'success InfoBar keeps its stroke in high contrast')

    # Measured sizes (light, 1x), against WinUI's numbers: a 32 px Button
    # and TextBox, a 40 px NavigationView item pitch (36 + 4), SettingsCard
    # rows 64 px apart, and 8 px card corners.
    def edges(px, x, y0, y1, bg):
        """Top and bottom rows at column x where the colour isn't bg."""
        ys = [y for y in range(y0, y1) if px(x, y) != bg]
        return (ys[0], ys[-1]) if ys else (None, None)

    path = os.path.join(folder, 'every-role-light-900.png')
    if os.path.exists(path):
        px = load(path)
        page = px(10, 10)
        top, bottom = edges(px, 40, 88, 134, page)
        check(top is not None and bottom - top + 1 == 32,
              'primary Button is 32 px tall: %s' % (None if top is None else bottom - top + 1))
        top, bottom = edges(px, 400, 128, 174, page)
        check(top is not None and bottom - top + 1 == 32,
              'search TextBox is 32 px tall: %s' % (None if top is None else bottom - top + 1))
    path = os.path.join(folder, 'settings-light-900.png')
    if os.path.exists(path):
        px = load(path)
        page, line = px(100, 300), px(400, 73)
        rules = [y for y in range(70, 335) if px(400, y) == line]
        gaps = [b - a for a, b in zip(rules, rules[1:])]
        check(len(gaps) == 4 and all(63 <= g <= 65 for g in gaps),
              'SettingsCard rows are 64 px apart: %s' % gaps)
        corner, inside = px(168, 74), px(176, 82)
        check(corner == page and inside != page,
              'settings card has rounded corners: corner #%02X%02X%02X' % corner)
        # A ComboBox is as tall as a Button: 32 px.
        card = px(400, 110)
        top, bottom = edges(px, 660, 80, 130, card)
        check(top is not None and bottom - top + 1 == 32,
              'ComboBox in a SettingsCard is 32 px tall: %s' % (None if top is None else bottom - top + 1))
    path = os.path.join(folder, 'sidebar-list-detail-light-1280.png')
    if os.path.exists(path):
        px = load(path)
        page = px(100, 400)
        top, bottom = edges(px, 100, 40, 95, page)
        check(top is not None and 36 <= bottom - top + 1 <= 40,
              'selected NavigationView item is 36-40 px tall: %s' % (None if top is None else bottom - top + 1))

    # WinUI's type ramp, by cap height (about 0.7 of the size in Segoe UI):
    # Title 28 (19-20), Subtitle 20 (14), Body and BodyStrong 14 (10),
    # Caption 12 (8-9), from the every-role picture's samples.
    def cap_height(px, x0, x1, y0, y1, page):
        ys = [y for y in range(y0, y1)
              if any(abs(lum(px(x, y)) - lum(page)) > 60 for x in range(x0, x1))]
        return ys[-1] - ys[0] + 1 if ys else None

    path = os.path.join(folder, 'every-role-light-900.png')
    if os.path.exists(path):
        px = load(path)
        page = px(10, 10)
        for what, box, lo, hi in (('Title (28)', (24, 36, 200, 245), 19, 20),
                                  ('Subtitle (20)', (24, 34, 250, 280), 13, 15),
                                  ('BodyStrong (14)', (24, 34, 285, 305), 9, 11),
                                  ('Body (14)', (24, 34, 313, 333), 9, 11),
                                  ('Caption (12)', (24, 34, 340, 358), 8, 9)):
            h = cap_height(px, *box, page)
            check(h is not None and lo <= h <= hi,
                  '%s has its cap height, %d-%d px: %s' % (what, lo, hi, h))

    # Windows 11's content layer: the pane beside the NavigationView sits
    # on LayerFillColorDefault (#F9F9F9 / #282828) over the Mica window
    # (#F3F3F3 / #202020), set off by a hairline. High contrast has none.
    for look in ('light', 'dark'):
        path = os.path.join(folder, 'sidebar-list-detail-%s-1280.png' % look)
        if not os.path.exists(path):
            continue
        px = load(path)
        window, layer = px(100, 400), px(600, 600)
        check(lum(layer) - lum(window) >= 3,
              'content pane is a layer beside the NavigationView (%s): window #%02X%02X%02X, layer #%02X%02X%02X'
              % ((look,) + window + layer))

    # ContentDialog's Close button is a standard Button, like Secondary: a
    # fill off the footer band (light, dark) or a stroke (high contrast).
    # Trellis's gallery has the dialog from 815aece5 on; earlier pins skip.
    # The 340 px dialog is centred in the 900 px render: its footer's
    # buttons share 304-596, the third (Close) from x 504.
    for look in ('light', 'dark', 'contrast'):
        path = os.path.join(folder, 'content-dialog-%s-900.png' % look)
        if not os.path.exists(path):
            continue
        px = load(path)
        if look == 'contrast':
            # Each button's left stroke, found within a few pixels of where
            # its box starts (the footer's buttons round to whole pixels).
            def edge(x0):
                return min((px(x, 231) for x in range(x0 - 3, x0 + 4)), key=lum)
            second, close = edge(404), edge(504)
            check(lum(close) < 128 and lum(second) < 128,
                  'ContentDialog\'s Close button has a Button\'s stroke (contrast): secondary edge #%02X%02X%02X, close edge #%02X%02X%02X'
                  % (second + close))
        else:
            band, second, close = px(300, 258), px(420, 222), px(520, 222)
            check(abs(lum(close) - lum(band)) >= 3 and abs(lum(close) - lum(second)) < 3,
                  'ContentDialog\'s Close button is a Button like Secondary (%s): footer #%02X%02X%02X, secondary #%02X%02X%02X, close #%02X%02X%02X'
                  % ((look,) + band + second + close))

    # SettingsCard's header icon is 20 px with 20 px before the title
    # (HeaderIconMaxSize, HeaderIconMargin): the title starts 40 px after
    # the icon's box. The gallery has row icons from 815aece5 on.
    path = os.path.join(folder, 'settings-light-900.png')
    if os.path.exists(path):
        px = load(path)
        ys = range(92, 116)
        icon = [x for x in range(178, 212) if any(lum(px(x, y)) < 128 for y in ys)]
        title = [x for x in range(212, 260) if any(lum(px(x, y)) < 128 for y in range(92, 104))]
        if icon and title:
            gap = title[0] - icon[0]
            check(38 <= gap <= 42,
                  'settings row icon and title are SettingsCard\'s 20 + 20 px: icon from x %d, title from x %d (%d px, 38-42)'
                  % (icon[0], title[0], gap))

    # The selected NavigationView item's text must stand off its fill in
    # every look; in high contrast the fill was once the text colour.
    for look in ('light', 'dark', 'contrast'):
        path = os.path.join(folder, 'sidebar-list-detail-%s-1280.png' % look)
        if not os.path.exists(path):
            continue
        px = load(path)
        fill = px(140, 60)
        text = max(abs(lum(px(x, y)) - lum(fill)) for x in range(24, 80) for y in range(58, 78))
        check(text > 100, 'selected NavigationView item\'s text stands off its fill (%s): fill #%02X%02X%02X, contrast %d'
              % ((look,) + fill + (text,)))
    return 1 if failed else 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1]))
