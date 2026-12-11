"""Metrics shared by both engines. One implementation, applied to both.

* ``collisions``: ink overlap between categories that must not touch.
* ``spacing``: how horizontal space follows duration, per system.
* ``fidelity``: what one engine read compared with the other.
"""

from __future__ import annotations

import math
from collections import Counter

import numpy as np

# Pairs of ink categories that must never overlap. Staff lines, ledger lines,
# measure numbers, tuplets and octave lines are not painted at all. Pairs that
# legitimately touch (notehead/stem, stem/beam, stem/flag, slur over a stem)
# are absent on purpose.
PAIRS = (
    ("accidental", "notehead"),
    ("accidental", "stem"),
    ("accidental", "beam"),
    ("accidental", "rest"),
    ("accidental", "articulation"),
    ("accidental", "dynamic"),
    ("accidental", "slur"),
    ("accidental", "text"),
    ("accidental", "clefkey"),
    ("accidental", "barline"),
    ("notehead", "rest"),
    ("notehead", "beam"),
    ("notehead", "articulation"),
    ("notehead", "dynamic"),
    ("notehead", "slur"),
    ("notehead", "text"),
    ("notehead", "clefkey"),
    ("notehead", "barline"),
    ("stem", "rest"),
    ("stem", "articulation"),
    ("stem", "dynamic"),
    ("stem", "text"),
    ("stem", "clefkey"),
    ("beam", "rest"),
    ("beam", "articulation"),
    ("beam", "dynamic"),
    ("beam", "text"),
    ("beam", "clefkey"),
    ("rest", "articulation"),
    ("rest", "dynamic"),
    ("rest", "slur"),
    ("rest", "text"),
    ("rest", "clefkey"),
    ("rest", "barline"),
    ("articulation", "dynamic"),
    ("articulation", "slur"),
    ("articulation", "text"),
    ("dynamic", "slur"),
    ("dynamic", "text"),
    ("dynamic", "clefkey"),
    ("dynamic", "barline"),
    ("slur", "text"),
    ("text", "clefkey"),
    ("text", "barline"),
    # Chord symbols (Verovio `harm`, flutter_notemus `ChordSymbol`): a layer of
    # their own, so the lead-sheet line can be judged apart from the text.
    ("harmony", "notehead"),
    ("harmony", "stem"),
    ("harmony", "beam"),
    ("harmony", "accidental"),
    ("harmony", "rest"),
    ("harmony", "articulation"),
    ("harmony", "dynamic"),
    ("harmony", "slur"),
    ("harmony", "text"),
    ("harmony", "clefkey"),
    ("harmony", "barline"),
)

# A collision is a connected region of overlapping ink of at least this many
# pixels. At 10 px per staff space that is 0.04 square staff spaces: two
# glyphs merely kissing at an anti-aliased edge do not count.
MIN_AREA_PX = 4


def _components(mask: np.ndarray) -> list[tuple[int, float, float]]:
    """8-connected components of a sparse boolean mask: (area, cy, cx)."""
    coords = np.argwhere(mask)
    if len(coords) == 0:
        return []
    remaining = {(int(y), int(x)) for y, x in coords}
    out = []
    while remaining:
        seed = remaining.pop()
        stack = [seed]
        area = 0
        sy = sx = 0
        while stack:
            y, x = stack.pop()
            area += 1
            sy += y
            sx += x
            for dy in (-1, 0, 1):
                for dx in (-1, 0, 1):
                    n = (y + dy, x + dx)
                    if n in remaining:
                        remaining.remove(n)
                        stack.append(n)
        out.append((area, sy / area, sx / area))
    return out


def system_of(y: float, systems: list[tuple[float, float]]) -> int:
    """Index of the system whose staff span [top, bottom] is nearest to y."""
    best, best_d = 0, math.inf
    for i, (top, bottom) in enumerate(systems):
        d = 0.0 if top <= y <= bottom else min(abs(y - top), abs(y - bottom))
        if d < best_d:
            best, best_d = i, d
    return best


def collisions(
    masks: dict[str, np.ndarray],
    systems: list[tuple[float, float]],
    pixels_per_space: float,
    system_offset: int = 0,
) -> list[dict]:
    """Every overlap between categories in ``PAIRS``.

    ``systems`` gives each system's staff span in pixels (top of the first
    staff, bottom of the last), in the same coordinates as the masks.
    """
    found = []
    shape = None
    for m in masks.values():
        shape = m.shape if shape is None else (min(shape[0], m.shape[0]), min(shape[1], m.shape[1]))
    if shape is None:
        return found
    for a, b in PAIRS:
        if a not in masks or b not in masks:
            continue
        inter = masks[a][: shape[0], : shape[1]] & masks[b][: shape[0], : shape[1]]
        if inter.sum() < MIN_AREA_PX:
            continue
        for area, cy, cx in _components(inter):
            if area < MIN_AREA_PX:
                continue
            found.append(
                {
                    "pair": f"{a}/{b}",
                    "system": system_offset + (system_of(cy, systems) if systems else 0),
                    "x": round(cx / pixels_per_space, 2),
                    "y": round(cy / pixels_per_space, 2),
                    "area": round(area / pixels_per_space**2, 3),
                }
            )
    return found


def _rank(values: list[float]) -> list[float]:
    order = sorted(range(len(values)), key=lambda i: values[i])
    ranks = [0.0] * len(values)
    i = 0
    while i < len(order):
        j = i
        while j + 1 < len(order) and values[order[j + 1]] == values[order[i]]:
            j += 1
        for k in range(i, j + 1):
            ranks[order[k]] = (i + j) / 2.0
        i = j + 1
    return ranks


def spearman(xs: list[float], ys: list[float]) -> float | None:
    if len(xs) < 3:
        return None
    rx, ry = _rank(xs), _rank(ys)
    mx, my = sum(rx) / len(rx), sum(ry) / len(ry)
    sxy = sum((a - mx) * (b - my) for a, b in zip(rx, ry))
    sxx = sum((a - mx) ** 2 for a in rx)
    syy = sum((b - my) ** 2 for b in ry)
    if sxx == 0 or syy == 0:
        return None
    return sxy / math.sqrt(sxx * syy)


def spacing(rows: list[list[float]]) -> dict:
    """Spacing quality from ``[system, staff, measure, onset_q, x_sp, kind]`` rows.

    Within each measure, events are merged into onset columns (x = leftmost
    event). Consecutive columns give a (duration, distance) pair. Per system:

    * ``rho``: Spearman correlation between duration and distance (1.0 means
      longer notes always get more room). Undefined when every pair in the
      system has the same duration.
    * ``cv``: for pairs of equal duration, the coefficient of variation of
      their distances (0.0 means equal durations get equal room).
    """
    by_system: dict[int, dict[int, dict[float, float]]] = {}
    for system, _staff, measure, onset, x, _kind in rows:
        if measure is None or measure < 0:
            continue
        cols = by_system.setdefault(int(system), {}).setdefault(int(measure), {})
        key = round(float(onset), 4)
        cols[key] = min(cols.get(key, math.inf), float(x))
    systems = []
    for system in sorted(by_system):
        durations, distances = [], []
        for measure, cols in by_system[system].items():
            onsets = sorted(cols)
            for a, b in zip(onsets, onsets[1:]):
                dt, dx = b - a, cols[b] - cols[a]
                if dt > 0:
                    durations.append(round(dt, 4))
                    distances.append(dx)
        rho = spearman(durations, distances) if len(set(durations)) >= 2 else None
        groups: dict[float, list[float]] = {}
        for d, x in zip(durations, distances):
            groups.setdefault(d, []).append(x)
        cvs = []
        for xs in groups.values():
            if len(xs) >= 3:
                mean = sum(xs) / len(xs)
                if mean > 0:
                    sd = math.sqrt(sum((x - mean) ** 2 for x in xs) / len(xs))
                    cvs.append(sd / mean)
        negative = sum(1 for x in distances if x <= 0.05)
        systems.append(
            {
                "system": system,
                "pairs": len(durations),
                "rho": None if rho is None else round(rho, 4),
                "cv": round(sum(cvs) / len(cvs), 4) if cvs else None,
                "nonPositive": negative,
            }
        )
    rhos = [s["rho"] for s in systems if s["rho"] is not None]
    cvs = [s["cv"] for s in systems if s["cv"] is not None]
    return {
        "systems": systems,
        "rhoMedian": _median(rhos),
        "rhoMin": min(rhos) if rhos else None,
        "cvMedian": _median(cvs),
        "nonPositive": sum(s["nonPositive"] for s in systems),
        "pairs": sum(s["pairs"] for s in systems),
    }


def _median(values: list[float]) -> float | None:
    if not values:
        return None
    v = sorted(values)
    n = len(v)
    return v[n // 2] if n % 2 else (v[n // 2 - 1] + v[n // 2]) / 2


def fidelity(ours: dict, theirs: dict) -> dict:
    """Compare two readings: ``{"measures", "notes", "rests", "graces", "perMeasure"}``.

    ``perMeasure`` is a list of ``{"n": ["midi:dur:dots", ...], "r": int, "g": int}``.
    Measures are matched by index. ``agreement`` is the share of note tokens
    (pitch + written duration) that match, over the larger of the two counts.
    """
    a, b = ours["perMeasure"], theirs["perMeasure"]
    matched = total = 0
    rest_matched = rest_total = 0
    bad = []
    for i in range(max(len(a), len(b))):
        na = Counter(a[i]["n"]) if i < len(a) else Counter()
        nb = Counter(b[i]["n"]) if i < len(b) else Counter()
        m = sum((na & nb).values())
        t = max(sum(na.values()), sum(nb.values()))
        matched += m
        total += t
        ra = a[i]["r"] if i < len(a) else 0
        rb = b[i]["r"] if i < len(b) else 0
        rest_matched += min(ra, rb)
        rest_total += max(ra, rb)
        if m < t or ra != rb:
            bad.append(
                {
                    "measure": i,
                    "onlyOurs": sorted((na - nb).elements())[:6],
                    "onlyTheirs": sorted((nb - na).elements())[:6],
                    "rests": [ra, rb],
                }
            )
    return {
        "measures": [ours["measures"], theirs["measures"]],
        "notes": [ours["notes"], theirs["notes"]],
        "rests": [ours["rests"], theirs["rests"]],
        "graces": [ours["graces"], theirs["graces"]],
        "agreement": round(matched / total, 4) if total else 1.0,
        "restAgreement": round(rest_matched / rest_total, 4) if rest_total else 1.0,
        "badMeasures": len(bad),
        "firstBad": bad[:5],
    }
