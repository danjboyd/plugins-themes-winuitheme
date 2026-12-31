"""Fails if a role in WinUITheme's pack lacks a prop or slot that Trellis's
own pack gives it. A page that uses one doesn't load under the theme
(alpha14: list-row slot="detail" kept AIManager's Needs you from opening).

usage: python role-interface-check.py THEME_ROLES TRELLIS_ROLES [...]
"""
import re
import sys


def parse(path):
    text = open(path, encoding="utf-8").read()
    roles = {}
    for m in re.finditer(r'<component name="([^"]+)"(.*?)</component>', text, re.S):
        body = m.group(2)
        props = {}
        for p in re.finditer(r'<prop\s+([^>]*?)/?>', body):
            attrs = dict(re.findall(r'([\w-]+)="([^"]*)"', p.group(1)))
            props[attrs.get("name")] = attrs
        slots = set(re.findall(r'<slot\s+name="([^"]+)"', body))
        if re.search(r'<slot\s*/>', body):
            slots.add("(default)")
        roles[m.group(1)] = (props, slots)
    return roles


def main():
    theme = parse(sys.argv[1])
    failures = 0
    for ref in sys.argv[2:]:
        trellis = parse(ref)
        if not trellis:
            print(f"FAIL {ref}: no roles found")
            failures += 1
            continue
        for name, (tprops, tslots) in sorted(trellis.items()):
            if name not in theme:
                continue  # Trellis's fallback draws a role the pack leaves out.
            props, slots = theme[name]
            for p in sorted(set(tprops) - set(props)):
                print(f"FAIL {name}: no prop {p!r} (Trellis: {ref})")
                failures += 1
            for s in sorted(tslots - slots):
                print(f"FAIL {name}: no slot {s!r} (Trellis: {ref})")
                failures += 1
            for p in sorted(set(tprops) & set(props)):
                want = tprops[p].get("values")
                have = props[p].get("values")
                if want and have:
                    missing = [v.strip() for v in want.split(",") if v.strip() not in [h.strip() for h in have.split(",")]]
                    if missing:
                        print(f"FAIL {name}: prop {p!r} lacks values {missing} (Trellis: {ref})")
                        failures += 1
        shared = sorted(set(trellis) & set(theme))
        print(f"checked {len(shared)} roles against {ref}")
    print("PASS" if failures == 0 else f"{failures} failure(s)")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
