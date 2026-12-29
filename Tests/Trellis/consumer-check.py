"""Checks what an app needs from WinUITheme's Trellis role pack, from source.

An app's manifest (Tests/Trellis/consumers/*.txt) lists what its markup uses:

    kind button primary        a <kind element="button" name="primary"> in the pack
    component card             a <component name="card"> in the pack
    value tag kind accent      the card/tag/banner component's kind prop allows it
    class suggested            a .suggested rule in the pack's <style>
    token tr-muted             the pack's <theme-tokens> sets --tr-muted
    pair tr-a tr-a-text        both tokens are set, from a matching system
                               background/text pair (SYSTEM_PAIRS), so a
                               fill never meets the wrong text in high contrast
    kind-pair message me       a kind that sets a background also sets color
    resolves VALUE             an app's VALUE (rest of line) resolves with the
                               pack's tokens over Trellis's defaults, as
                               TRSubstituteVars does (fallbacks nest)
    resolves-bare VALUE        the same with Trellis's defaults only: under a
                               theme that doesn't set the token
    kinds-resolve              every var() in the pack's kinds resolves
    system dimTextColor        a key WinUITheme sets in the System colour list
                               (Source/Rendering/WinUIThemePalette.m)
    asset name                 a file Resources/Trellis/<name> beside the pack

Each line may end in "# note" (a "#" followed by a space; #fff is a colour). A line whose first word is "optional" is
reported but doesn't fail. Anything the pack lacks falls back to Trellis's own
fallback roles or the app's -tr-system() fallback colour: this says which,
so it can be seen without running the app. Plain Python, no Trellis needed.

Usage: python consumer-check.py <repo> <manifest>   (exit 1 when a required
       line isn't covered; --self-test checks the checker with fixtures)

Copyright (C) 2026 Daniel Boyd
Licensed under the GNU LGPL, version 2.1 or later; see COPYING.LIB.
"""
import os
import re
import sys


def load_pack(text):
    text = re.sub(r"<!--.*?-->", "", text, flags=re.S)
    kinds = set(re.findall(r'<kind element="([a-z-]+)" name="([a-z-]+)"', text))
    components = {}
    for m in re.finditer(r'<component name="([a-z-]+)"(.*?)</component>', text, re.S):
        props = {}
        for p in re.finditer(r"<prop ([^>]*)/>", m.group(2)):
            attrs = dict(re.findall(r'([a-z-]+)="([^"]*)"', p.group(1)))
            props[attrs.get("name")] = [v.strip() for v in attrs.get("values", "").split(",") if v.strip()]
        components[m.group(1)] = props
    styles = " ".join(re.findall(r"<style>(.*?)</style>", text, re.S))
    classes = set(re.findall(r"\.([A-Za-z_][A-Za-z0-9_-]*)", styles))
    return kinds, components, classes


def load_system_keys(palette_text):
    return set(re.findall(r'forKey:\s*@"([A-Za-z]+)"', palette_text))


# A fill and the text drawn on it, as WinUITheme sets them in high contrast
# (Highlight with HighlightText and so on). Tokens that pair a fill with a text
# must take both halves of one of these.
SYSTEM_PAIRS = {
    "navigationSelectionColor": "navigationSelectionTextColor",
    "highlightedTableRowBackgroundColor": "highlightedTableRowTextColor",
    "selectedTextBackgroundColor": "selectedTextColor",
    "selectedMenuItemColor": "selectedMenuItemTextColor",
    "accentColor": "accentTextColor",
    "controlColor": "buttonTextColor",
    "criticalColor": "surfaceColor",
    "criticalBackgroundColor": "criticalColor",
    "successColor": "surfaceColor",
    "successBackgroundColor": "successTextColor",
    "cautionColor": "surfaceColor",
    "cautionBackgroundColor": "cautionColor",
    "labelColor": "surfaceColor",
    "secondaryLabelColor": "surfaceColor",
    "layerBackgroundColor": "secondaryLabelColor",
    "surfaceColor": "labelColor",
}


# Trellis 6d885380's built-in --tr-* tokens (TRMarkup.m:420-435): what an
# undefined-in-the-pack var() can still find. Values don't matter here.
TRELLIS_DEFAULTS = set("""tr-font-size tr-small-font-size tr-label-font-size
tr-title-font-size tr-control-height tr-field-height tr-scroller-width tr-space-xs
tr-space-s tr-space-m tr-space-l tr-space-xl tr-radius-s tr-radius tr-radius-l
tr-text tr-surface tr-window tr-muted tr-border tr-accent tr-accent-text tr-link
tr-danger tr-error tr-success tr-sidebar tr-warning tr-warning-text tr-highlight
tr-highlight-text""".split())


def substitute_vars(value, names, depth=0):
    """Port of TRSubstituteVars: None and the missing name when a var()
    has no definition and no fallback. names maps a token to its value."""
    if "var(" not in value:
        return value, None
    if depth > 16:
        return None, "(a cycle)"
    out, i, n = [], 0, len(value)
    while i < n:
        r = value.find("var(", i)
        if r < 0:
            out.append(value[i:])
            break
        out.append(value[i:r])
        j, comma, d = r + 4, None, 1
        while j < n:
            c = value[j]
            if c == "(":
                d += 1
            elif c == ")":
                d -= 1
                if d == 0:
                    break
            elif c == "," and d == 1 and comma is None:
                comma = j
            j += 1
        if j >= n:
            return None, "(an unclosed var())"
        name = value[r + 4:comma if comma is not None else j].strip()
        rep = names.get(name[2:]) if name.startswith("--") else None
        if rep is None and comma is not None:
            rep = value[comma + 1:j].strip()
        if rep is None:
            return None, name
        rep, missing = substitute_vars(rep, names, depth + 1)
        if rep is None:
            return None, missing
        out.append(rep)
        i = j + 1
    return "".join(out), None


def system_key(value):
    m = re.match(r"\s*-tr-system\(\s*([A-Za-z]+)", value or "")
    return m.group(1) if m else None


def check(lines, pack_text, palette_text, assets):
    kinds, components, classes = load_pack(pack_text)
    token_text = " ".join(re.findall(r"<theme-tokens>(.*?)</theme-tokens>", pack_text, re.S))
    token_values = dict(re.findall(r"--(tr-[a-z0-9-]+)\s*:\s*([^;]*)", token_text))
    tokens = set(token_values)
    kind_decls = {(e, n): d for e, n, d in re.findall(
        r'<kind element="([a-z-]+)" name="([a-z-]+)">(.*?)</kind>', re.sub(r"<!--.*?-->", "", pack_text, flags=re.S), re.S)}
    keys = load_system_keys(palette_text)
    results = []
    for raw in lines:
        # A comment is "#" at the start or "#" then a space, so #fff stays a colour.
        line = re.split(r"(?:^|\s)#(?:\s|$)", raw, maxsplit=1)[0].strip()
        if not line:
            continue
        words = line.split()
        optional = words[0] == "optional"
        if optional:
            words = words[1:]
        what, args = words[0], words[1:]
        if what == "kind":
            ok = (args[0], args[1]) in kinds
            miss = "no pack rule: Trellis's own look"
        elif what == "component":
            ok = args[0] in components
            miss = "no pack component: Trellis's fallback role"
        elif what == "value":
            ok = args[2] in components.get(args[0], {}).get(args[1], [])
            miss = "not a value of the pack's prop"
        elif what == "token":
            ok = args[0] in tokens
            miss = "not in the pack's theme-tokens: Trellis's default token"
        elif what == "pair":
            fill, text = (token_values.get(a) for a in args[:2])
            if fill is None or text is None:
                ok, miss = False, "one half of the pair isn't in the pack's theme-tokens"
            else:
                ok = SYSTEM_PAIRS.get(system_key(fill)) == system_key(text) is not None
                miss = (f"mismatched: {system_key(fill)} with {system_key(text)}; "
                        "high contrast may draw the wrong text on the fill")
        elif what == "kind-pair":
            d = kind_decls.get((args[0], args[1]), "")
            has_fill = re.search(r"(^|;)\s*background(-color)?\s*:", d) is not None
            has_text = re.search(r"(^|;)\s*color\s*:", d) is not None
            ok = has_text or not has_fill
            miss = "sets a background without its text colour"
        elif what in ("resolves", "resolves-bare"):
            names = {t: "x" for t in TRELLIS_DEFAULTS}
            if what == "resolves":
                names.update(token_values)
            value = " ".join(args)
            result, missing = substitute_vars(value, names)
            ok = result is not None
            miss = (f"var(): {missing[1:-1]}" if missing and missing.startswith("(")
                    else f"var({missing}) is not defined and has no fallback") + ": Trellis won't load the document"
        elif what == "kinds-resolve":
            names = {t: "x" for t in TRELLIS_DEFAULTS}
            names.update(token_values)
            bad = [f"{e}/{k}: var({m})" for (e, k), d in sorted(kind_decls.items())
                   for r, m in [substitute_vars(d, names)] if r is None]
            ok = not bad
            miss = "undefined: " + ", ".join(bad)
        elif what == "class":
            ok = args[0] in classes
            miss = "no rule in the pack's CSS"
        elif what == "system":
            ok = args[0] in keys
            miss = "not in WinUITheme's System colours: the app's fallback shows"
        elif what == "asset":
            ok = args[0] in assets
            miss = "no such file beside the pack"
        else:
            raise SystemExit(f"unknown manifest line: {raw.strip()}")
        results.append((ok, optional, " ".join([what] + args), None if ok else miss))
    return results


def report(results):
    failed = 0
    for ok, optional, item, miss in results:
        if ok:
            print(f"PASS  {item}")
        elif optional:
            print(f"GAP   {item}: {miss} (optional)")
        else:
            print(f"FAIL  {item}: {miss}")
            failed += 1
    print(f"SUMMARY {sum(r[0] for r in results)} covered, "
          f"{sum(1 for r in results if not r[0] and r[1])} optional gaps, {failed} failed")
    return failed


SELF_TEST_PACK = """<components roles-version="1"><theme-tokens>--tr-muted: #616161;
  --tr-good: -tr-system(navigationSelectionColor, #eee); --tr-good-text: -tr-system(navigationSelectionTextColor, #111);
  --tr-bad: -tr-system(navigationSelectionColor, #eee); --tr-bad-text: -tr-system(textColor, #111);
  --tr-lone: -tr-system(highlightedTableRowBackgroundColor, #def)</theme-tokens>
<kind element="message" name="ok">color: var(--tr-good-text); background-color: var(--tr-good)</kind>
<kind element="message" name="plain">color: var(--tr-text)</kind>
<kind element="message" name="fill-only">background-color: var(--tr-good); padding: 8px</kind>
<kind element="message" name="text-only">font-size: 12px; color: var(--tr-good-text); border-color: red</kind><style> .tr-card { } .suggested { } </style>
<kind element="button" name="primary">-tr-theme-style: accent</kind>
<!-- <kind element="label" name="dim"/> is commented out, so not there -->
<component name="tag"><prop name="kind" type="enum" values="neutral, accent" default="neutral"/>
  <row class="tr-tag"/></component></components>"""
SELF_TEST_PALETTE = '[colors setColor: c forKey: @"windowBackgroundColor"];'


def self_test():
    good = ["kind button primary", "component tag", "value tag kind accent",
            "class suggested", "system windowBackgroundColor", "asset roles.trellis",
            "token tr-muted", "pair tr-good tr-good-text", "kind-pair message ok",
            "kind-pair message plain",
            "resolves var(--tr-good)",
            "resolves-bare var(--tr-highlight)",
            "resolves-bare var(--tr-sidebar-selected, var(--tr-highlight))",
            "resolves-bare var(--tr-a, var(--tr-b, var(--tr-c, #fff)))",
            "resolves-bare var(--tr-nope, )",
            "resolves-bare 1px solid var(--tr-x, rgb(0, 0, 0))",
            # As in Trellis, a fallback is only read when it is used:
            # --tr-good is set, so the undefined --tr-c never matters.
            "resolves var(--tr-a, var(--tr-good, var(--tr-c)))"]
    bad = ["kind label dim", "component banner", "value tag kind warning",
           "class missing-class", "system dimTextColor", "asset pencil.png",
           "token tr-sidebar", "pair tr-bad tr-bad-text", "pair tr-lone tr-lone-text",
           "kind-pair message fill-only",
           "resolves-bare var(--tr-good)",
           "resolves-bare var(--tr-sidebar-selected)",
           "resolves var(--tr-a, var(--tr-b))",
           "resolves var(--tr-a, var(--tr-b, var(--tr-c)))",
           "resolves var(--tr-unclosed",
           "kinds-resolve"]
    results = check(good, SELF_TEST_PACK, SELF_TEST_PALETTE, {"roles.trellis"})
    assert all(r[0] for r in results), results
    bad_pack = SELF_TEST_PACK.replace("</components>",
        '<kind element="message" name="broken">color: var(--tr-undefined)</kind></components>')
    results = check(bad, bad_pack, SELF_TEST_PALETTE, {"roles.trellis"})
    assert not any(r[0] for r in results), results
    results = check(["kinds-resolve"], SELF_TEST_PACK, SELF_TEST_PALETTE, set())
    assert results[0][0], results
    results = check(["optional kind label dim"], SELF_TEST_PACK, SELF_TEST_PALETTE, set())
    assert results == [(False, True, "kind label dim", "no pack rule: Trellis's own look")], results
    print("self-test: 17 known-good covered, 16 deliberately missing caught, optional reported")


def main(argv):
    if argv[1:] == ["--self-test"]:
        self_test()
        return 0
    if len(argv) != 3:
        print(__doc__)
        return 2
    repo, manifest = argv[1], argv[2]
    pack_dir = os.path.join(repo, "Resources", "Trellis")
    pack = open(os.path.join(pack_dir, "roles.trellis"), encoding="utf-8").read()
    palette = open(os.path.join(repo, "Source", "Rendering", "WinUIThemePalette.m"), encoding="utf-8").read()
    lines = open(manifest, encoding="utf-8").read().splitlines()
    return 1 if report(check(lines, pack, palette, set(os.listdir(pack_dir)))) else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
