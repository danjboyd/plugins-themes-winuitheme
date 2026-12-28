"""Checks what an app needs from WinUITheme's Trellis role pack, from source.

An app's manifest (Tests/Trellis/consumers/*.txt) lists what its markup uses:

    kind button primary        a <kind element="button" name="primary"> in the pack
    component card             a <component name="card"> in the pack
    value tag kind accent      the card/tag/banner component's kind prop allows it
    class suggested            a .suggested rule in the pack's <style>
    token tr-muted             the pack's <theme-tokens> sets --tr-muted
    system dimTextColor        a key WinUITheme sets in the System colour list
                               (Source/Rendering/WinUIThemePalette.m)
    asset name                 a file Resources/Trellis/<name> beside the pack

Each line may end in "# note". A line whose first word is "optional" is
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


def check(lines, pack_text, palette_text, assets):
    kinds, components, classes = load_pack(pack_text)
    token_text = " ".join(re.findall(r"<theme-tokens>(.*?)</theme-tokens>", pack_text, re.S))
    tokens = set(re.findall(r"--(tr-[a-z0-9-]+)\s*:", token_text))
    keys = load_system_keys(palette_text)
    results = []
    for raw in lines:
        line = raw.split("#", 1)[0].strip()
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


SELF_TEST_PACK = """<components roles-version="1"><theme-tokens>--tr-muted: #616161</theme-tokens><style> .tr-card { } .suggested { } </style>
<kind element="button" name="primary">-tr-theme-style: accent</kind>
<!-- <kind element="label" name="dim"/> is commented out, so not there -->
<component name="tag"><prop name="kind" type="enum" values="neutral, accent" default="neutral"/>
  <row class="tr-tag"/></component></components>"""
SELF_TEST_PALETTE = '[colors setColor: c forKey: @"windowBackgroundColor"];'


def self_test():
    good = ["kind button primary", "component tag", "value tag kind accent",
            "class suggested", "system windowBackgroundColor", "asset roles.trellis",
            "token tr-muted"]
    bad = ["kind label dim", "component banner", "value tag kind warning",
           "class missing-class", "system dimTextColor", "asset pencil.png",
           "token tr-sidebar"]
    results = check(good, SELF_TEST_PACK, SELF_TEST_PALETTE, {"roles.trellis"})
    assert all(r[0] for r in results), results
    results = check(bad, SELF_TEST_PACK, SELF_TEST_PALETTE, {"roles.trellis"})
    assert not any(r[0] for r in results), results
    results = check(["optional kind label dim"], SELF_TEST_PACK, SELF_TEST_PALETTE, set())
    assert results == [(False, True, "kind label dim", "no pack rule: Trellis's own look")], results
    print("self-test: 7 known-good covered, 7 deliberately missing caught, optional reported")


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
