#!/usr/bin/env python3
"""Scores how closely the theme draws on Linux against the Windows answer key.

    parity_compare.py WINDOWS_DIR LINUX_DIR REPORT_DIR [--threshold N]

Both directories hold one folder per QuirkProbe configuration, each with the
probe's pictures (CONFIG/NAME.png), as QuirkProbe -ProbeOutput writes them on
Windows (quirkprobe-matrix.yml's artifacts) and on Linux
(linux-quirkprobe.sh). Pictures are paired by CONFIG/NAME.

For each pair: a pixel differs when any channel differs by more than the
threshold (default 24 of 255, enough to ignore anti-aliasing noise). The
match is the share of pixels that don't differ; pictures of different sizes
score 0 and are listed apart, since a size difference is itself a finding.

REPORT_DIR gets report.md (worst first, then per configuration), report.json,
and diff/CONFIG/NAME.png for every pair under 100%: the Windows picture
greyed, with differing pixels in red. Text is expected to differ (Segoe UI
isn't on Linux), so a low match on text-heavy pictures needs a look, not
alarm.

Exits 0: this reports parity, it doesn't gate. With --fail-below P it exits 1
when the overall match is under P percent.
"""

import argparse
import json
import os
import struct
import sys
import zlib

try:
    from PIL import Image, ImageChops
except ImportError:  # the standard library only: slower, same results
    Image = None


def pictures(root):
    found = {}
    for config in sorted(os.listdir(root)):
        folder = os.path.join(root, config)
        if not os.path.isdir(folder):
            continue
        for name in sorted(os.listdir(folder)):
            if name.lower().endswith(".png"):
                found[(config, name[:-4])] = os.path.join(folder, name)
    return found


def read_png(path):
    """(width, height, RGBA bytes) for 8-bit RGB or RGBA PNGs, as the probe writes."""
    data = open(path, "rb").read()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError("not a PNG: " + path)
    pos, idat = 8, b""
    width = height = depth = kind = interlace = None
    while pos < len(data):
        length, chunk = struct.unpack(">I4s", data[pos:pos + 8])
        body = data[pos + 8:pos + 8 + length]
        if chunk == b"IHDR":
            width, height, depth, kind, _, _, interlace = struct.unpack(">IIBBBBB", body)
        elif chunk == b"IDAT":
            idat += body
        pos += 12 + length
    if depth != 8 or kind not in (2, 6) or interlace:
        raise ValueError("unsupported PNG (depth %s, colour type %s): %s" % (depth, kind, path))
    bpp = 3 if kind == 2 else 4
    raw = zlib.decompress(idat)
    stride = width * bpp
    out = bytearray(width * height * 4)
    prev = bytearray(stride)
    i = 0
    for y in range(height):
        f = raw[i]
        line = bytearray(raw[i + 1:i + 1 + stride])
        i += 1 + stride
        for x in range(stride):
            a = line[x - bpp] if x >= bpp else 0
            b = prev[x]
            if f == 1:
                line[x] = (line[x] + a) & 255
            elif f == 2:
                line[x] = (line[x] + b) & 255
            elif f == 3:
                line[x] = (line[x] + (a + b) // 2) & 255
            elif f == 4:
                c = prev[x - bpp] if x >= bpp else 0
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                line[x] = (line[x] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 255
        prev = line
        for x in range(width):
            o = (y * width + x) * 4
            out[o:o + 3] = line[x * bpp:x * bpp + 3]
            out[o + 3] = line[x * bpp + 3] if bpp == 4 else 255
    return width, height, out


def write_png(path, width, height, rgb):
    rows = b"".join(b"\x00" + bytes(rgb[y * width * 3:(y + 1) * width * 3]) for y in range(height))
    def chunk(kind, body):
        return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body) & 0xffffffff)
    with open(path, "wb") as out:
        out.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
                  + chunk(b"IDAT", zlib.compress(rows, 6)) + chunk(b"IEND", b""))


def compare(windows_path, linux_path, threshold, diff_path):
    if Image is not None:
        win = Image.open(windows_path).convert("RGBA")
        lin = Image.open(linux_path).convert("RGBA")
        if win.size != lin.size:
            return {"windows_size": list(win.size), "linux_size": list(lin.size),
                    "match": 0.0, "differing": None}
        width, height = win.size
        bands = ImageChops.difference(win, lin).split()
        widest = bands[0]
        for band in bands[1:]:
            widest = ImageChops.lighter(widest, band)
        mask = widest.point(lambda v: 255 if v > threshold else 0)
        differing = mask.histogram()[255]
        if differing:
            base = win.convert("L").point(lambda v: 160 + v * 95 // 255).convert("RGB")
            base.paste((220, 0, 0), mask=mask)
            os.makedirs(os.path.dirname(diff_path), exist_ok=True)
            base.save(diff_path)
    else:
        ww, wh, win = read_png(windows_path)
        lw, lh, lin = read_png(linux_path)
        if (ww, wh) != (lw, lh):
            return {"windows_size": [ww, wh], "linux_size": [lw, lh],
                    "match": 0.0, "differing": None}
        width, height = ww, wh
        differing = 0
        out = bytearray(width * height * 3)
        for i in range(width * height):
            o = i * 4
            grey = (win[o] * 299 + win[o + 1] * 587 + win[o + 2] * 114) // 1000
            if max(abs(win[o] - lin[o]), abs(win[o + 1] - lin[o + 1]),
                   abs(win[o + 2] - lin[o + 2]), abs(win[o + 3] - lin[o + 3])) > threshold:
                differing += 1
                out[i * 3:i * 3 + 3] = b"\xdc\x00\x00"
            else:
                g = 160 + grey * 95 // 255
                out[i * 3:i * 3 + 3] = bytes((g, g, g))
        if differing:
            os.makedirs(os.path.dirname(diff_path), exist_ok=True)
            write_png(diff_path, width, height, out)
    total = width * height
    return {"windows_size": [width, height], "linux_size": [width, height],
            "match": 1.0 - differing / total if total else 1.0,
            "differing": differing}


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("windows")
    parser.add_argument("linux")
    parser.add_argument("report")
    parser.add_argument("--threshold", type=int, default=24)
    parser.add_argument("--fail-below", type=float, default=None)
    options = parser.parse_args()

    windows = pictures(options.windows)
    linux = pictures(options.linux)
    os.makedirs(options.report, exist_ok=True)

    rows = []
    for key in sorted(set(windows) & set(linux)):
        config, name = key
        result = compare(windows[key], linux[key], options.threshold,
                         os.path.join(options.report, "diff", config, name + ".png"))
        result.update({"configuration": config, "picture": name})
        rows.append(result)
    only_windows = sorted("%s/%s" % key for key in set(windows) - set(linux))
    only_linux = sorted("%s/%s" % key for key in set(linux) - set(windows))

    overall = sum(r["match"] for r in rows) / len(rows) if rows else 0.0
    configs = {}
    for r in rows:
        configs.setdefault(r["configuration"], []).append(r["match"])

    with open(os.path.join(options.report, "report.json"), "w", encoding="utf-8") as out:
        json.dump({"threshold": options.threshold, "overall": overall, "pairs": rows,
                   "only_windows": only_windows, "only_linux": only_linux}, out, indent=1)

    lines = ["# Linux parity", "",
             "**Overall match: %.1f%%** over %d picture pairs (a pixel differs past %d/255)."
             % (overall * 100, len(rows), options.threshold), "",
             "| Configuration | Pairs | Match |", "|---|---|---|"]
    for config in sorted(configs):
        scores = configs[config]
        lines.append("| %s | %d | %.1f%% |" % (config, len(scores), 100 * sum(scores) / len(scores)))
    sized = [r for r in rows if r["differing"] is None]
    if sized:
        lines += ["", "## Different sizes (%d)" % len(sized), "",
                  "| Picture | Windows | Linux |", "|---|---|---|"]
        for r in sized:
            lines.append("| %s/%s | %dx%d | %dx%d |" % (r["configuration"], r["picture"],
                         r["windows_size"][0], r["windows_size"][1],
                         r["linux_size"][0], r["linux_size"][1]))
    worst = sorted((r for r in rows if r["differing"]), key=lambda r: r["match"])[:40]
    if worst:
        lines += ["", "## Furthest from Windows (up to 40)", "",
                  "| Picture | Match | Differing px |", "|---|---|---|"]
        for r in worst:
            lines.append("| %s/%s | %.1f%% | %d |" % (r["configuration"], r["picture"],
                                                    100 * r["match"], r["differing"]))
    for title, names in (("Only on Windows", only_windows), ("Only on Linux", only_linux)):
        if names:
            lines += ["", "## %s (%d)" % (title, len(names)), ""]
            lines += ["- " + n for n in names[:60]]
            if len(names) > 60:
                lines.append("- ... and %d more (report.json)" % (len(names) - 60))
    with open(os.path.join(options.report, "report.md"), "w", encoding="utf-8") as out:
        out.write("\n".join(lines) + "\n")
    print("\n".join(lines[:6 + len(configs)]))

    if options.fail_below is not None and overall * 100 < options.fail_below:
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
