#!/usr/bin/env python3
"""Reads the sidebar motion trace (BETTERLINK_TRACE=1, `MotionTrace`) and
prints, per configuration and direction, how smooth each show and hide was.

    scripts/motion-report.py <motion folder> [--per-slide out.csv] [--markdown]

The folder is `motion/` in betterlink's settings folder (BETTERLINK_HOME):
slides.csv, frames.csv, ticks.csv, sends.csv. A configuration is a slide's
label (the runner writes `motion/label`) and variant.

Every number is per slide, then averaged over the slides of a configuration
(`max` columns are the worst slide's). Display frames are the panel display's
refreshes, from its display link:

- frames: refreshes from the press until the slide is over.
- panel err: how far the panel's revealed edge is from the curve's inner
  edge at that refresh's target time (pt, mean and max).
- stalls / doubles: refreshes where the curve moved (> 0.5 pt) and the panel
  didn't; refreshes where the panel moved more than 1.5 times the curve's step.
- b cadence: ms between the browser's seam edge changes (mean, max).
- b lag: how far the browser's seam edge is from the curve (pt, mean, max).
- gap / overlap: the desktop seen between panel and browser / the panel over
  the browser, worst pt and pt x frames.
- far: how far the browser's far edge moved from where it should stay (pt);
  far in: toward the sidebar (what the far edge covered shows), far out: away
  from it (past the screen's edge for a window that fills it); far in f: frames in.
- tick: a slide tick's length, ms p50/p95/max; ax: its time in Accessibility.
- step err: how far the panel's step at a refresh is from the curve's step (pt, mean).
- ticks/frame: the usual number of slide ticks between two refreshes; no tick:
  refreshes with none; uneven: refreshes with a count other than the usual.
- missed: refreshes the trace's own display link missed (gaps over 1.5x).
- latency: a glide call's return to its frame being seen, ms p50 / p95.

The panel's edge is what betterlink had set when the refresh's callback ran
(it shows at that refresh or the next); the browser's is what the window
server had then. Both are sampled in the same callback.
"""
import csv
import statistics as st
import sys
from collections import defaultdict
from pathlib import Path


def rows(path):
    if not path.exists():
        return []
    with path.open() as f:
        return list(csv.DictReader(f))


def fl(x, d=0.0):
    try:
        return float(x)
    except (TypeError, ValueError):
        return d


def pct(xs, p):
    if not xs:
        return 0.0
    xs = sorted(xs)
    k = (len(xs) - 1) * p / 100
    lo, hi = int(k), min(int(k) + 1, len(xs) - 1)
    return xs[lo] + (xs[hi] - xs[lo]) * (k - lo)


def mean(xs):
    return st.mean(xs) if xs else 0.0


def analyse(slide, frames, ticks, sends):
    left = slide["side"] == "left"
    fps = fl(slide["fps"]) or 60
    period = 1 / fps
    hidden_far = fl(slide["hidden_max"]) if left else fl(slide["hidden_min"])
    shown_far = fl(slide["shown_max"]) if left else fl(slide["shown_min"])
    far0 = (hidden_far + shown_far) / 2
    frames = sorted(frames, key=lambda r: fl(r["t"]))
    sliding = [r for r in frames if r["sliding"] == "1"]
    out = {"frames": len(sliding)}
    if len(sliding) < 2:
        return None
    started = fl(slide["started"])
    out["dur_ms"] = (fl(sliding[-1]["t"]) - started) * 1000

    def bedge(r):
        return fl(r["b_min"]) if left else fl(r["b_max"])

    def bfar(r):
        return fl(r["b_max"]) if left else fl(r["b_min"])

    errs, step_errs, stalls, doubles = [], [], 0, 0
    lags, gaps, overs = [], [], []
    prev = None
    for r in sliding:
        inner = fl(r["inner"])
        reveal = fl(r["reveal"], inner) if r["reveal"] != "" else inner
        errs.append(abs(reveal - inner))
        lags.append(abs(bedge(r) - inner))
        # Left: the panel covers up to `reveal`, the browser starts at its min x. Right: mirrored.
        d = (bedge(r) - reveal) if left else (reveal - bedge(r))
        gaps.append(max(d, 0))
        overs.append(max(-d, 0))
        if prev is not None:
            ideal = abs(inner - prev[0])
            got = abs(reveal - prev[1])
            step_errs.append(abs(got - ideal))
            if ideal > 0.5 and got < 0.25:
                stalls += 1
            if ideal > 1 and got > 1.5 * ideal:
                doubles += 1
        prev = (inner, reveal)
    out.update(err_mean=mean(errs), err_max=max(errs), step_err=mean(step_errs), stalls=stalls, doubles=doubles,
               lag_mean=mean(lags), lag_max=max(lags),
               gap_max=max(gaps), gap_ptf=sum(gaps), gap_frames=sum(1 for g in gaps if g > 0.5),
               over_max=max(overs), over_ptf=sum(overs), over_frames=sum(1 for o in overs if o > 0.5))
    # Far edge: over the whole record, the trailing frames too.
    out["far_max"] = max(abs(bfar(r) - far0) for r in frames)
    # Signed: in (toward the sidebar, uncovering what is beyond the far edge) and out (away from it; past the
    # screen's edge for a window that fills it, where nobody sees it).
    sign = -1 if left else 1  # left: the far edge is maxX, in is smaller; right: minX, in is larger
    moves = [(bfar(r) - far0) * sign for r in frames]
    out["far_in"] = max([m for m in moves if m > 0], default=0.0)
    out["far_out"] = max([-m for m in moves if m < 0], default=0.0)
    out["far_in_frames"] = sum(1 for m in moves if m > 0.5)
    # Browser cadence: times its seam edge changed, from the press to the record's end.
    changes, last = [], None
    for r in frames:
        e = bedge(r)
        if last is not None and abs(e - last) > 0.5:
            changes.append(fl(r["t"]))
        last = e
    iv = [(b - a) * 1000 for a, b in zip(changes, changes[1:])]
    out.update(b_moves=len(changes), cad_mean=mean(iv), cad_max=max(iv) if iv else 0.0)
    # Settled: the browser's last change after the press.
    out["b_settle_ms"] = (changes[-1] - started) * 1000 if changes else 0.0
    # Ticks.
    tl = [(fl(t["end"]) - fl(t["start"])) * 1000 for t in ticks]
    ax = [fl(t["ax_ms"]) for t in ticks]
    out.update(tick_p50=pct(tl, 50), tick_p95=pct(tl, 95), tick_max=max(tl) if tl else 0.0,
               ax_p50=pct(ax, 50), ax_p95=pct(ax, 95), ax_max=max(ax) if ax else 0.0, ticks=len(ticks))
    # Ticks per refresh while sliding: each refresh interval (previous t, this t].
    # Uneven: refreshes whose count differs from the usual count (2 for a 120 Hz timer on a 60 Hz display).
    starts = sorted(fl(t["start"]) for t in ticks)
    counts = [sum(1 for s in starts if fl(a["t"]) < s <= fl(b["t"])) for a, b in zip(sliding, sliding[1:])]
    usual = st.median(counts) if counts else 0
    out.update(no_tick=sum(1 for n in counts if n == 0), uneven=sum(1 for n in counts if n != usual), tpf=usual)
    ts = [fl(r["ts"]) for r in frames]
    out["missed"] = sum(1 for a, b in zip(ts, ts[1:]) if b - a > 1.5 * period)
    # Latency: a glide's size or position call, to the first refresh whose browser seam edge is within 1 pt of its frame's.
    lat = []
    for s in sends:
        if s["call"] == "read" or s["edge"] == "":
            continue
        e, back = fl(s["edge"]), fl(s["back"])
        for r in frames:
            if fl(r["t"]) >= back and abs(bedge(r) - e) <= 1:
                lat.append((fl(r["t"]) - back) * 1000)
                break
    out.update(lat_p50=pct(lat, 50), lat_p95=pct(lat, 95), sends=sum(1 for s in sends if s["call"] != "read"))
    return out


COLS = [
    ("n", "slides", "{:.0f}"), ("frames", "frames", "{:.1f}"), ("dur_ms", "dur ms", "{:.0f}"),
    ("err_mean", "panel err", "{:.1f}"), ("err_max", "err max", "{:.1f}"), ("step_err", "step err", "{:.2f}"),
    ("stalls", "stalls", "{:.2f}"), ("doubles", "doubles", "{:.2f}"),
    ("cad_mean", "b cad ms", "{:.1f}"), ("cad_max", "b cad max", "{:.1f}"), ("b_moves", "b moves", "{:.1f}"),
    ("lag_mean", "b lag", "{:.1f}"), ("lag_max", "b lag max", "{:.1f}"),
    ("gap_max", "gap max", "{:.1f}"), ("gap_ptf", "gap pt*f", "{:.1f}"),
    ("over_max", "over max", "{:.1f}"), ("over_ptf", "over pt*f", "{:.1f}"),
    ("far_max", "far", "{:.1f}"), ("far_in", "far in", "{:.1f}"), ("far_out", "far out", "{:.1f}"), ("far_in_frames", "far in f", "{:.2f}"), ("b_settle_ms", "b settle ms", "{:.0f}"),
    ("tick_p50", "tick p50", "{:.2f}"), ("tick_p95", "tick p95", "{:.2f}"), ("tick_max", "tick max", "{:.1f}"),
    ("ax_p95", "ax p95", "{:.2f}"),
    ("tpf", "ticks/frame", "{:.1f}"), ("no_tick", "no tick", "{:.2f}"), ("uneven", "uneven", "{:.2f}"), ("missed", "missed", "{:.2f}"),
    ("lat_p50", "lat p50", "{:.1f}"), ("lat_p95", "lat p95", "{:.1f}"),
]
# Worst over the slides, not the mean.
WORST = {"err_max", "lag_max", "gap_max", "over_max", "far_max", "far_in", "far_out", "tick_max", "cad_max"}


def main(argv):
    if len(argv) < 2:
        print(__doc__)
        return 2
    d = Path(argv[1])
    slides = rows(d / "slides.csv")
    by = defaultdict(lambda: defaultdict(list))
    for name in ("frames", "ticks", "sends"):
        for r in rows(d / f"{name}.csv"):
            by[name][r["slide"]].append(r)
    per = []
    for s in slides:
        a = analyse(s, by["frames"][s["slide"]], by["ticks"][s["slide"]], by["sends"][s["slide"]])
        if a:
            per.append((s, a))
    if "--per-slide" in argv:
        path = argv[argv.index("--per-slide") + 1]
        keys = list(per[0][1].keys()) if per else []
        with open(path, "w", newline="") as f:
            w = csv.writer(f)
            w.writerow(["slide", "label", "variant", "dir", "side"] + keys)
            for s, a in per:
                w.writerow([s["slide"], s["label"], s["variant"], s["dir"], s["side"]] + [f"{a[k]:.3f}" for k in keys])
    groups = defaultdict(list)
    for s, a in per:
        groups[(s["label"] or "-", s["variant"], s["dir"])].append(a)
    md = "--markdown" in argv
    head = ["config", "variant", "dir"] + [c[1] for c in COLS]
    if md:
        print("| " + " | ".join(head) + " |")
        print("|" + "---|" * len(head))
    else:
        print("\t".join(head))
    for (label, variant, direction), xs in sorted(groups.items()):
        vals = []
        for key, _, fmt in COLS:
            if key == "n":
                v = len(xs)
            elif key in WORST:
                v = max(x[key] for x in xs)
            else:
                v = mean([x[key] for x in xs])
            vals.append(fmt.format(v))
        line = [label, variant, direction] + vals
        print(("| " + " | ".join(line) + " |") if md else "\t".join(line))
    meta = slides[0] if slides else {}
    if meta:
        print(f"\nfps {meta['fps']}, macOS {meta['macos']}, screen width {meta['screen_w']} pt", file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
