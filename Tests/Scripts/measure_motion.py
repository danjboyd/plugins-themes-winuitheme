"""Compares the motion Record-Motion.ps1 recorded in WinUI 3 and the theme.

Each recording is the screen around one control, frame by frame, as the
pointer enters, presses, lets go or leaves. A frame's progress is how far it
is from the first frame towards the last: 0 before the change, 1 once it has
settled. WinUI starts its animations a frame or so after the input, where
the theme draws at once, so the two are lined up at their best match before
they're compared: "apart" is the area between the two curves, in ms (a fade
over 83ms against a change at once is about 20), and "starts" is how much
later the theme's runs.

usage: measure_motion.py DIRECTORY [--report MD]

The exit code is the number of changes whose timing is out of tolerance.
"""

import argparse
import os
import re
import statistics
import struct
import sys

from PIL import Image

APART_TOLERANCE = 14    # ms between the curves, lined up
SHIFT_MOST = 100        # ms either way that lining up may move them
MOVED = 0.03            # progress that counts as having started
VISIBLE = 3             # a channel's change that counts as visible
STRIP = [0, 17, 33, 50, 67, 83, 117, 167, 250, 400]


def load(path):
    with open(path, "rb") as f:
        width, height, count = struct.unpack("<iii", f.read(12))
        times, frames = [], []
        for _ in range(count):
            times.append(struct.unpack("<d", f.read(8))[0])
            frames.append(f.read(width * height * 4))
    return width, height, times, frames


def analyse(path):
    width, height, times, frames = load(path)
    first, last = frames[0], frames[-1]
    # Only the bytes that end up different (alpha is always one of the same);
    # in a large picture, those of a pixel in every few.
    thin = 4 * max(1, width * height // 25000)
    moved = [i + c for i in range(0, len(first), thin) for c in range(3) if first[i + c] != last[i + c]]
    result = {"size": (width, height), "times": times, "frames": frames,
              "peak": max((abs(first[i] - last[i]) for i in moved), default=0)}
    if result["peak"] < VISIBLE:
        result["changes"] = False
        return result
    result["changes"] = True
    whole = sum((last[i] - first[i]) ** 2 for i in moved)
    progress = [sum((f[i] - first[i]) * (last[i] - first[i]) for i in moved) / whole for f in frames]
    start = next(k for k, p in enumerate(progress) if abs(p) > MOVED)
    # The change began somewhere between this frame and the one before.
    begin = times[max(start - 1, 1)] if start > 1 else 0.0
    result.update(progress=progress, begin=begin, answer=times[start], first_step=progress[start])

    def reach(level):
        """When progress last crosses the level, between the frames around it."""
        for k in range(len(progress) - 1, 0, -1):
            if progress[k - 1] < level <= progress[k]:
                span = progress[k] - progress[k - 1]
                part = (level - progress[k - 1]) / span if span else 1.0
                before = max(times[k - 1], begin)
                return before + part * (times[k] - before) - begin
        return 0.0

    result.update(half=reach(0.5), most=reach(0.9), settled=reach(0.99),
                  steps=len({f for f in frames}) - 1)
    return result


def mean_curve(runs):
    """Progress at each 4ms, averaged over the repeats: each joins the
    moments its picture changed."""
    lines = []
    for run in runs:
        points = [(0.0, 0.0)]
        for k in range(1, len(run["frames"])):
            if run["frames"][k] != run["frames"][k - 1]:
                # Still until the frame before.
                if run["times"][k - 1] > points[-1][0]:
                    points.append((run["times"][k - 1], run["progress"][k - 1]))
                points.append((max(run["times"][k], 0.0), run["progress"][k]))
        lines.append(points)

    def at(points, t):
        for (t0, p0), (t1, p1) in zip(points, points[1:]):
            if t <= t1:
                return p0 + (p1 - p0) * (t - t0) / (t1 - t0) if t1 > t0 else p1
        return points[-1][1]

    return [sum(at(points, 4.0 * n) for points in lines) / len(lines) for n in range(125)]


def compare(reference, theme):
    """(ms between the curves at their best match, ms the theme's is later)"""
    a, b = mean_curve(reference), mean_curve(theme)
    best = None
    for shift in range(-SHIFT_MOST // 4, SHIFT_MOST // 4 + 1):
        area = 0.0
        for n in range(-25, 125):
            other = n + shift
            va = 0.0 if n < 0 else a[min(n, 124)]
            vb = 0.0 if other < 0 else b[min(other, 124)]
            area += abs(va - vb) * 4.0
        if best is None or area < best[0]:
            best = (area, shift * 4)
    return best


def strip(result, scale=2):
    """The frames at the STRIP's moments, side by side."""
    width, height = result["size"]
    sheet = Image.new("RGB", ((width * scale + 6) * len(STRIP), height * scale), (128, 128, 128))
    begin = result.get("begin", 0.0)
    for n, moment in enumerate(STRIP):
        index = 0
        for k, t in enumerate(result["times"]):
            if t <= begin + moment:
                index = k
        image = Image.frombytes("RGB", (width, height), result["frames"][index], "raw", "BGRX")
        sheet.paste(image.resize((width * scale, height * scale), Image.NEAREST), (n * (width * scale + 6), 0))
    return sheet


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("directory")
    parser.add_argument("--report")
    options = parser.parse_args()

    recordings = {}
    for name in sorted(os.listdir(options.directory)):
        match = re.match(r"(reference|theme)--(.+)--(\d-\w+)--(\d+)\.frames$", name)
        if match:
            app, control, phase, _ = match.groups()
            recordings.setdefault((control, phase), {}).setdefault(app, []).append(
                analyse(os.path.join(options.directory, name)))
    if not recordings:
        sys.exit("no recordings in " + options.directory)

    off = 0
    frame_gaps = []
    lines = ["# Motion against WinUI 3", "",
             "Times in ms, WinUI 3 / the theme, counted from when the control starts to change. "
             "Medians of the repeats. Apart: between the two curves once lined up; starts: "
             "how much later the theme's runs.", "",
             "| Control | Change | Half way | 90% | Settled | Distinct frames | Apart | Starts | |",
             "| --- | --- | --- | --- | --- | --- | --- | --- | --- |"]
    for (control, phase), apps in sorted(recordings.items()):
        row = {}
        for app in ("reference", "theme"):
            runs = apps.get(app, [])
            for run in runs:
                frame_gaps += [b - a for a, b in zip(run["times"][1:], run["times"][2:])]
            changing = [r for r in runs if r["changes"]]
            # A change most of the repeats show.
            if runs and len(changing) * 2 > len(runs):
                row[app] = {k: statistics.median(r[k] for r in changing)
                            for k in ("half", "most", "settled", "steps")}
                row[app]["runs"] = changing
        if not row:
            lines.append(f"| {control} | {phase} | | | | | | | nothing changes in either |")
        elif len(row) == 1:
            off += 1
            lines.append(f"| {control} | {phase} | | | | | | | **changes only in "
                         f"{'WinUI 3' if 'reference' in row else 'the theme'}** |")
        else:
            a, b = row["reference"], row["theme"]
            apart, later = compare(a["runs"], b["runs"])
            bad = apart > APART_TOLERANCE
            off += bad
            cells = " | ".join(f"{a[k]:.0f} / {b[k]:.0f}" for k in ("half", "most", "settled", "steps"))
            lines.append(f"| {control} | {phase} | {cells} | {apart:.0f} | {later:+d} | {'**off**' if bad else 'ok'} |")
        if "reference" in apps and "theme" in apps:
            top, bottom = (strip(apps[app][0], 1 if apps[app][0]["size"][0] > 300 else 2)
                           for app in ("reference", "theme"))
            sheet = Image.new("RGB", (max(top.width, bottom.width), top.height + bottom.height + 6), (128, 128, 128))
            sheet.paste(top, (0, 0))
            sheet.paste(bottom, (0, top.height + 6))
            sheet.save(os.path.join(options.directory, f"strip-{control}-{phase}.png"))
    gap = statistics.median(frame_gaps)
    worst = sorted(frame_gaps)[int(len(frame_gaps) * 0.95)]
    lines += ["", f"Recorded a frame every {gap:.1f} ms (95% within {worst:.1f} ms).",
              "", f"{off} change(s) differ from WinUI 3."]
    text = "\n".join(lines) + "\n"
    print(text)
    if options.report:
        with open(options.report, "w", encoding="utf-8") as f:
            f.write(text)
    sys.exit(min(off, 250))


if __name__ == "__main__":
    main()
