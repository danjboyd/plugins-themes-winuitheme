"""Audits every fill in WinUITheme's Trellis role pack: the text drawn on it
(set in the same rule or kind, else inherited --tr-text) and its WCAG
contrast in light, dark, forced high contrast light (White) and dark
(Black). Palette values from WinUIThemePalette.m (default blue accent).
Computed from source; nothing rendered.

Usage: python pack-contrast.py Resources/Trellis/roles.trellis   (exit 1 below 4.5:1)

Not modelled: fills whose colour Trellis defines (the --tr-avatar-N set,
from Trellis newer than 6d885380) and GrayText.

Copyright (C) 2026 Daniel Boyd
Licensed under the GNU LGPL, version 2.1 or later; see COPYING.LIB.
"""
import re
import sys


def rgb(r, g, b):
    return f"{r:02X}{g:02X}{b:02X}"


def lum(h):
    c = [int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)]
    c = [x / 12.92 if x <= 0.03928 else ((x + 0.055) / 1.055) ** 2.4 for x in c]
    return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]


def ratio(a, b):
    la, lb = lum(a), lum(b)
    return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)


# System colour keys, per scheme (WinUIThemePalette.m). HC: Window,
# WindowText, Highlight, HighlightText of Windows' "Desert"-free defaults:
# High Contrast White (#FFFFFF/#000000, Highlight #37006E/#FFFFFF) and
# High Contrast Black (#000000/#FFFFFF, Highlight #1AEBFF/#000000).
LIGHT = dict(text=rgb(22, 22, 22), secondaryLabelColor=rgb(84, 84, 84), windowBackgroundColor=rgb(243, 243, 243),
             surfaceColor=rgb(250, 250, 251), layerBackgroundColor=rgb(249, 249, 249),
             textBoxBackgroundColor=rgb(252, 252, 252), navigationSelectionColor=rgb(234, 234, 234),
             navigationSelectionTextColor=rgb(22, 22, 22), navigationSelectionMarkColor="005FB8",
             highlightedTableRowBackgroundColor=rgb(232, 242, 255), highlightedTableRowTextColor=rgb(22, 22, 22),
             accentColor="005FB8", accentTextColor="FFFFFF", criticalColor=rgb(196, 43, 28),
             criticalBackgroundColor=rgb(253, 231, 233), successColor=rgb(15, 123, 15),
             successBackgroundColor=rgb(223, 246, 221), cautionColor=rgb(157, 93, 0),
             cautionBackgroundColor=rgb(255, 244, 206), separatorColor=rgb(226, 226, 226),
             controlColor=rgb(243, 243, 243), buttonTextColor=rgb(22, 22, 22),
             labelColor=rgb(22, 22, 22), successTextColor=rgb(15, 123, 15))
DARK = dict(text=rgb(245, 245, 245), secondaryLabelColor=rgb(198, 198, 198), windowBackgroundColor=rgb(32, 32, 32),
            surfaceColor=rgb(42, 42, 42), layerBackgroundColor=rgb(40, 40, 40),
            textBoxBackgroundColor=rgb(45, 45, 45), navigationSelectionColor=rgb(45, 45, 45),
            navigationSelectionTextColor=rgb(245, 245, 245), navigationSelectionMarkColor="60CDFF",
            highlightedTableRowBackgroundColor=rgb(40, 73, 110), highlightedTableRowTextColor=rgb(245, 245, 245),
            accentColor="60CDFF", accentTextColor="000000", criticalColor=rgb(255, 153, 164),
            criticalBackgroundColor=rgb(68, 39, 38), successColor=rgb(108, 203, 95),
            successBackgroundColor=rgb(57, 61, 27), cautionColor=rgb(252, 225, 0),
            cautionBackgroundColor=rgb(67, 53, 25), separatorColor=rgb(66, 66, 66),
            controlColor=rgb(45, 45, 45), buttonTextColor=rgb(245, 245, 245),
            labelColor=rgb(245, 245, 245), successTextColor=rgb(108, 203, 95))


def hc(window, ink, highlight, highlight_text):
    d = {k: window for k in LIGHT}
    d.update(text=ink, secondaryLabelColor=ink, navigationSelectionColor=highlight,
             navigationSelectionTextColor=highlight_text, navigationSelectionMarkColor=highlight_text,
             highlightedTableRowBackgroundColor=highlight, highlightedTableRowTextColor=highlight_text,
             accentColor=highlight, accentTextColor=highlight_text, criticalColor=ink, successColor=ink,
             cautionColor=ink, separatorColor=ink, buttonTextColor=ink,
             labelColor=ink, successTextColor=ink)
    return d


SCHEMES = {"light": LIGHT, "dark": DARK,
           "hc-white": hc("FFFFFF", "000000", "37006E", "FFFFFF"),
           "hc-black": hc("000000", "FFFFFF", "1AEBFF", "000000")}

# Trellis 6d885380 defaults, for tokens the pack doesn't set.
TRELLIS = {"tr-text": "text", "tr-surface": "windowBackgroundColor", "tr-window": "windowBackgroundColor",
           "tr-muted": None, "tr-border": "separatorColor", "tr-accent": "accentColor",
           "tr-accent-text": "accentTextColor", "tr-link": "accentColor", "tr-highlight": "accentColor",
           "tr-highlight-text": "accentTextColor", "tr-sidebar": "windowBackgroundColor"}
DECORATIVE = re.compile(r"-(pill|mark|track|dot|divider|separator|ring|bar|thumb|line|stroke|icon|glyph)\b", re.I)
# The text drawn on a fill by a child element's own rule: the fill's
# selector, and the child rule that colours its text (from the components).
CHILD_TEXT = {".tr-badge": ".tr-badge-label", ".tr-nav-item-badge": ".tr-nav-item-badge-label",
              ".tr-nav-item-selected-yes": ".tr-nav-item-selected-yes .tr-nav-item-title",
              ".tr-person-picture": ".tr-person-initials"}


def main(path):
    text = open(path, encoding="utf-8").read()
    body = re.sub(r"<!--.*?-->", "", text, flags=re.S)
    tokens = dict(re.findall(r"--(tr-[a-z0-9-]+)\s*:\s*([^;<]*)", " ".join(re.findall(r"<theme-tokens>(.*?)</theme-tokens>", body, re.S))))

    def key_of(token):
        v = tokens.get(token)
        if v:
            m = re.match(r"\s*-tr-system\(\s*([A-Za-z]+)", v)
            if m:
                return m.group(1)
            m = re.match(r"\s*var\(--(tr-[a-z0-9-]+)", v)
            if m:
                return key_of(m.group(1))
            return None
        if token == "tr-muted":
            return "GrayText"
        return TRELLIS.get(token)

    def colour(value):
        m = re.search(r"var\(--(tr-[a-z0-9-]+)", value or "")
        return key_of(m.group(1)) if m else None

    blocks = [(f"kind {e}/{n}", d) for e, n, d in re.findall(r'<kind element="([a-z-]+)" name="([a-z-]+)">(.*?)</kind>', body, re.S)]
    for style in re.findall(r"<style>(.*?)</style>", body, re.S):
        style = re.sub(r"/\*.*?\*/", "", style, flags=re.S)
        blocks += [(sel.strip(), decl) for sel, decl in re.findall(r"([^{}]+)\{([^{}]*)\}", style)]

    worst = []
    print(f"{'fill (selector)':58} {'text':28} " + " ".join(f"{s:>9}" for s in SCHEMES))
    for sel, decl in blocks:
        fill = re.search(r"(?:^|;)\s*background(?:-color)?\s*:\s*([^;]+)", decl)
        if not fill:
            continue
        fkey = colour(fill.group(1))
        if fkey is None:
            print(f"{sel[:58]:58} (fill not a pack colour: {fill.group(1).strip()[:30]})")
            continue
        ink = re.search(r"(?:^|;)\s*color\s*:\s*([^;]+)", decl)
        how_tail = "" if ink else " (inherited)"
        if not ink and sel in CHILD_TEXT:
            child = dict((a.strip(), b) for a, b in blocks).get(CHILD_TEXT[sel], "")
            ink = re.search(r"(?:^|;)\s*color\s*:\s*([^;]+)", child)
            how_tail = f" (on {CHILD_TEXT[sel].split()[-1]})"
        ikey = colour(ink.group(1)) if ink else "text"
        how = (ikey or "?") + how_tail
        if DECORATIVE.search(sel) and not ink:
            print(f"{sel[:58]:58} {'(decorative, no text)':28}")
            continue
        if ikey == "GrayText" or ikey is None:
            print(f"{sel[:58]:58} {how:28} (text colour not modelled)")
            continue
        cells = []
        for name, s in SCHEMES.items():
            r = ratio(s[ikey], s[fkey])
            cells.append(f"{r:8.2f}{'!' if r < 4.5 else ' '}")
            if r < 4.5:
                worst.append((round(r, 2), name, sel, ikey, fkey))
        print(f"{sel[:58]:58} {how[:28]:28} " + " ".join(cells))
    # Token pairs the pack sets for Trellis to use (its state colours):
    # each fill token against the text token that goes on it.
    for fill_token in sorted(t for t in tokens if t.startswith("tr-state-") and not t.endswith("-text")):
        text_token = fill_token + "-text"
        fkey, ikey = key_of(fill_token), key_of(text_token)
        label = f"--{fill_token}"
        if text_token not in tokens or fkey is None or ikey is None:
            print(f"{label[:58]:58} (no -text pair, or not a system colour)")
            worst.append((0.0, "-", label, ikey, fkey))
            continue
        cells = []
        for name, s in SCHEMES.items():
            r = ratio(s[ikey], s[fkey])
            cells.append(f"{r:8.2f}{'!' if r < 4.5 else ' '}")
            if r < 4.5:
                worst.append((round(r, 2), name, label, ikey, fkey))
        print(f"{label[:58]:58} {('--' + text_token)[:28]:28} " + " ".join(cells))
    print(f"\nbelow 4.5:1: {len(worst)}")
    for w in sorted(worst):
        print("  ", w)
    return 1 if worst else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
