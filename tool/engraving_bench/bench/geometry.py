"""Exact collisions: overlap of real ink shapes between score elements.

The rule applied to BOTH engines (``--method exact``, the default):

* Every drawn item has an ink **layer** (the eleven categories of
  ``metrics.PAIRS``), an **owner** (the score element it belongs to: a note
  or chord with its stem, dots, accidentals and lyrics; a rest; a beam; a
  slur; a dynamic; a clef; ...) and an exact **shape**: glyph outlines, filled
  polygons, stroked polylines, or text drawn with the shared text face.
* All the ink one owner has in one layer is one **unit** (the noteheads of a
  chord, the letters of ``pp``, the lines of a beam group).
* A **collision** is a pair of units whose layers are in ``metrics.PAIRS``
  and whose shapes overlap by at least ``MIN_AREA_SP2`` square staff spaces,
  measured by rasterizing both shapes over the intersection of their boxes at
  ``RESOLUTION`` pixels per staff space. Boxes only pick the candidates; the
  count comes from the shapes.

Coordinates are staff spaces, y down. Shapes are tuples:

* ``("fill", [poly, ...])``: polygons as ``(n, 2)`` float arrays, even-odd;
* ``("stroke", poly, width, closed)``: a polyline with a stroke width;
* ``("text", x, y, runs, anchor)``: SVG text (Verovio), ``runs`` being
  ``[(text, size, font_path), ...]`` drawn one after the other from ``(x, y)``
  on the baseline, ``anchor`` the SVG ``text-anchor``.
"""

from __future__ import annotations

import math
from collections import defaultdict
from dataclasses import dataclass, field

import numpy as np
from PIL import Image, ImageDraw

from . import metrics, raster

# Pixels per staff space of the overlap test. 0.04 sp^2 is 16 px.
RESOLUTION = 20.0
# The same threshold the raster method uses (4 px at 10 px per staff space):
# two glyphs merely kissing do not count.
MIN_AREA_SP2 = 0.04
# Largest overlap window, in pixels, before the resolution is lowered.
_MAX_WINDOW_PX = 4_000_000

LAYER_INDEX = {name: i for i, name in enumerate(raster.LAYERS)}
_PAIR_INDEX = [(LAYER_INDEX[a], LAYER_INDEX[b]) for a, b in metrics.PAIRS]

# Owner rows, shared by both engines:
# [kind, id, system, staff, measureIndex (0-based, -1 unknown),
#  onsetInQuarters (None unknown), voice, grace (0/1), sourcedBeam (0/1)]
KIND, ID, SYSTEM, STAFF, MEASURE, ONSET, VOICE, GRACE, BEAMGROUP = range(9)


@dataclass
class Unit:
    layer: int
    owner: int  # index into owners, -1 when the ink has no owner
    system: int
    shapes: list = field(default_factory=list)
    boxes: list = field(default_factory=list)  # one [x0, y0, x1, y1] per shape

    @property
    def bbox(self) -> tuple[float, float, float, float]:
        b = np.asarray(self.boxes)
        return float(b[:, 0].min()), float(b[:, 1].min()), float(b[:, 2].max()), float(b[:, 3].max())


# --------------------------------------------------------------------------
# Shapes
# --------------------------------------------------------------------------


def shape_box(shape) -> list[float] | None:
    kind = shape[0]
    if kind == "fill":
        polys = [p for p in shape[1] if len(p) >= 3]
        if not polys:
            return None
        allp = np.concatenate(polys)
        return [float(allp[:, 0].min()), float(allp[:, 1].min()), float(allp[:, 0].max()), float(allp[:, 1].max())]
    if kind == "stroke":
        p, w = shape[1], shape[2] / 2
        if len(p) < 2:
            return None
        return [float(p[:, 0].min()) - w, float(p[:, 1].min()) - w, float(p[:, 0].max()) + w, float(p[:, 1].max()) + w]
    if kind == "text":
        boxes = [
            font.getbbox(text, anchor="ls")
            for x, y, text, font in _text_layout(shape, 64.0)
        ]
        placed = [
            (x + b[0] / 64.0, y + b[1] / 64.0, x + b[2] / 64.0, y + b[3] / 64.0)
            for (x, y, _t, _f), b in zip(_text_layout(shape, 64.0), boxes)
            if b[2] > b[0] and b[3] > b[1]
        ]
        if not placed:
            return None
        a = np.asarray(placed)
        return [float(a[:, 0].min()), float(a[:, 1].min()), float(a[:, 2].max()), float(a[:, 3].max())]
    raise ValueError(kind)


def _text_layout(shape, scale: float):
    """Runs of a text shape placed at ``scale`` pixels per unit: ``(x, y, text, font)``
    with x, y in units (not pixels)."""
    _kind, x0, y0, runs, anchor = shape
    fonts = [raster._font(path, int(round(size * scale))) for _t, size, path in runs]
    widths = [f.getlength(t) / scale for (t, _s, _p), f in zip(runs, fonts)]
    total = sum(widths)
    x = x0 - (total if anchor == "end" else total / 2 if anchor == "middle" else 0)
    out = []
    for (text, _s, _p), font, w in zip(runs, fonts, widths):
        out.append((x, y0, text, font))
        x += w
    return out


def _parity(polys, ox: float, oy: float, r: float, w: int, h: int) -> np.ndarray:
    """Even-odd fill of ``polys`` sampled at pixel centres: pixel (i, j) is
    ink when its centre ``(ox + (j + .5) / r, oy + (i + .5) / r)`` is inside.

    Centre sampling neither fattens nor thins a shape (PIL's polygon fill
    includes the outline, which adds about a pixel all round and turned
    near-misses into overlaps)."""
    acc = np.zeros((h, w + 1), dtype=np.int32)
    for p in polys:
        if len(p) < 3:
            continue
        q = (np.asarray(p, dtype=float) - (ox, oy)) * r
        x0, y0 = q[:, 0], q[:, 1]
        x1, y1 = np.roll(x0, -1), np.roll(y0, -1)
        # Rows whose centre i + .5 lies in [min(y0, y1), max(y0, y1)).
        first = np.clip(np.ceil(np.minimum(y0, y1) - 0.5), 0, h).astype(np.int64)
        last = np.clip(np.ceil(np.maximum(y0, y1) - 0.5), 0, h).astype(np.int64)
        counts = np.maximum(last - first, 0)
        total = int(counts.sum())
        if total == 0:
            continue
        edge = np.repeat(np.arange(len(q)), counts)
        rows = first[edge] + (np.arange(total) - np.repeat(np.cumsum(counts) - counts, counts))
        yc = rows + 0.5
        dy = y1[edge] - y0[edge]
        xc = x0[edge] + (yc - y0[edge]) * (x1[edge] - x0[edge]) / dy
        # A crossing at x toggles every pixel whose centre is right of it.
        cols = np.clip(np.ceil(xc - 0.5), 0, w).astype(np.int64)
        np.add.at(acc, (rows, cols), 1)
    return (np.cumsum(acc, axis=1)[:, :w] & 1).astype(bool)


def _segments(poly: np.ndarray, width: float, closed: bool) -> list[np.ndarray]:
    """A stroked polyline as one quad per segment (butt ends)."""
    pts = np.asarray(poly, dtype=float)
    if closed:
        pts = np.vstack([pts, pts[:1]])
    quads = []
    for a, b in zip(pts[:-1], pts[1:]):
        d = b - a
        n = math.hypot(d[0], d[1])
        if n == 0:
            continue
        off = np.array([-d[1], d[0]]) / n * (width / 2)
        quads.append(np.array([a + off, b + off, b - off, a - off]))
    return quads


def _draw(mask: np.ndarray, shape, ox: float, oy: float, r: float) -> None:
    """OR ``shape`` into ``mask``, whose pixel (0, 0) starts at (ox, oy)."""
    h, w = mask.shape
    kind = shape[0]
    if kind == "fill":
        mask |= _parity(shape[1], ox, oy, r, w, h)
    elif kind == "stroke":
        _k, p, width, closed = shape
        # A hairline still covers the pixels it crosses.
        for quad in _segments(p, max(width, 1.0 / r), closed):
            mask |= _parity([quad], ox, oy, r, w, h)
    elif kind == "text":
        img = Image.new("1", (w, h), 0)
        draw = ImageDraw.Draw(img)
        for x, y, text, font in _text_layout(shape, r):
            draw.text(((x - ox) * r, (y - oy) * r), text, font=font, fill=1, anchor="ls")
        mask |= np.array(img, dtype=bool)


def _mask(unit: Unit, window, r: float, size) -> tuple[np.ndarray, list[float] | None]:
    """The unit's ink inside ``window`` and the box of the shapes that reach it."""
    x0, y0, x1, y1 = window
    mask = np.zeros((size[1], size[0]), dtype=bool)
    touched = None
    for shape, b in zip(unit.shapes, unit.boxes):
        if b[0] >= x1 or b[2] <= x0 or b[1] >= y1 or b[3] <= y0:
            continue
        _draw(mask, shape, x0, y0, r)
        touched = list(b) if touched is None else [min(touched[0], b[0]), min(touched[1], b[1]), max(touched[2], b[2]), max(touched[3], b[3])]
    return mask, touched


def overlap(a: Unit, b: Unit) -> dict | None:
    """Overlap of two units' ink: area (sp^2), centroid, and the boxes of the
    shapes involved; None when it is below the threshold."""
    ax0, ay0, ax1, ay1 = a.bbox
    bx0, by0, bx1, by1 = b.bbox
    x0, y0, x1, y1 = max(ax0, bx0), max(ay0, by0), min(ax1, bx1), min(ay1, by1)
    if x1 <= x0 or y1 <= y0:
        return None
    r = RESOLUTION
    while (x1 - x0) * (y1 - y0) * r * r > _MAX_WINDOW_PX and r > 5:
        r /= 2
    size = (int(math.ceil((x1 - x0) * r)) + 1, int(math.ceil((y1 - y0) * r)) + 1)
    window = (x0, y0, x1, y1)
    ma, box_a = _mask(a, window, r, size)
    if not ma.any():
        return None
    mb, box_b = _mask(b, window, r, size)
    inter = ma & mb
    n = int(inter.sum())
    area = n / (r * r)
    if area < MIN_AREA_SP2:
        return None
    ys, xs = np.nonzero(inter)
    return {
        "area": round(area, 3),
        "x": round(x0 + (xs.mean() + 0.5) / r, 2),
        "y": round(y0 + (ys.mean() + 0.5) / r, 2),
        "boxA": [round(v, 2) for v in box_a],
        "boxB": [round(v, 2) for v in box_b],
    }


# --------------------------------------------------------------------------
# Candidates and the rule
# --------------------------------------------------------------------------


def _box_pairs(boxes: np.ndarray, layers: np.ndarray, I: np.ndarray, J: np.ndarray, same: bool):
    for la, lb in _PAIR_INDEX:
        sides = [(I, J)] if same else [(I, J), (J, I)]
        for P, Q in sides:
            A = P[layers[P] == la]
            B = Q[layers[Q] == lb]
            if len(A) == 0 or len(B) == 0:
                continue
            ba, bb = boxes[A], boxes[B]
            hit = (
                (ba[:, None, 0] < bb[None, :, 2])
                & (bb[None, :, 0] < ba[:, None, 2])
                & (ba[:, None, 1] < bb[None, :, 3])
                & (bb[None, :, 1] < ba[:, None, 3])
            )
            for i, j in zip(*np.nonzero(hit)):
                yield int(A[i]), int(B[j])


def candidates(units: list[Unit]):
    """Unit pairs whose layers are in PAIRS and whose boxes overlap, within a
    system or between neighbouring systems."""
    if not units:
        return
    boxes = np.array([u.bbox for u in units])
    layers = np.array([u.layer for u in units])
    by_system: dict[int, list[int]] = defaultdict(list)
    for i, u in enumerate(units):
        by_system[u.system].append(i)
    keys = sorted(by_system)
    groups = {k: np.array(v) for k, v in by_system.items()}
    for n, k in enumerate(keys):
        yield from _box_pairs(boxes, layers, groups[k], groups[k], True)
        if n + 1 < len(keys) and keys[n + 1] == k + 1:
            yield from _box_pairs(boxes, layers, groups[k], groups[k + 1], False)
    if -1 in groups:
        for k in keys:
            if k != -1:
                yield from _box_pairs(boxes, layers, groups[-1], groups[k], False)


def _nearest_event(events, system: int, staff: int, x: float):
    best, best_d = None, math.inf
    for ex, estaff, measure, onset in events.get(system, ()):
        d = abs(ex - x) + (0 if staff < 0 or estaff == staff else 1000)
        if d < best_d:
            best, best_d = (measure, onset), d
    return best


def _nearest_staff(staves, system: int, y: float) -> int:
    best, best_d = -1, math.inf
    for s, staff, _x0, y0, _x1, y1 in staves:
        if s != system:
            continue
        d = 0.0 if y0 <= y <= y1 else min(abs(y - y0), abs(y - y1))
        if d < best_d:
            best, best_d = staff, d
    return best


def collisions(units: list[Unit], owners: list, staves: list, staff_parts: list | None = None) -> list[dict]:
    """Every collision between ``units``, with both owners located.

    ``staves`` are ``[system, staff, x0, y0, x1, y1]`` rows, used to place ink
    whose owner has no staff (slurs, dynamics, measure-level Verovio events)
    and the location of owners without a measure.
    """
    events: dict[int, list] = defaultdict(list)
    for u in units:
        if u.owner < 0:
            continue
        o = owners[u.owner]
        if o[KIND] in ("note", "chord", "rest") and o[MEASURE] >= 0 and o[ONSET] is not None and u.layer in (
            LAYER_INDEX["notehead"],
            LAYER_INDEX["rest"],
        ):
            events[o[SYSTEM]].append((u.bbox[0], o[STAFF], o[MEASURE], o[ONSET]))

    def describe(owner: int, system: int, x: float, y: float) -> dict:
        if owner < 0:
            staff = _nearest_staff(staves, system, y)
            ev = _nearest_event(events, system, staff, x)
            return {"kind": "?", "id": None, "staff": staff, "measure": ev[0] if ev else -1, "beat": None}
        o = owners[owner]
        staff = o[STAFF] if o[STAFF] >= 0 else _nearest_staff(staves, system, y)
        measure, onset = o[MEASURE], o[ONSET]
        out = {"kind": o[KIND], "id": o[ID], "staff": staff}
        if measure < 0:
            ev = _nearest_event(events, system, staff, x)
            measure = ev[0] if ev else -1
            out["near"] = True
            onset = None
        out["measure"] = measure
        out["beat"] = None if onset is None else round(onset + 1, 3)
        if staff_parts and 0 <= staff < len(staff_parts):
            out["part"], out["partStaff"] = staff_parts[staff]
        return out

    found = []
    for i, j in candidates(units):
        a, b = units[i], units[j]
        hit = overlap(a, b)
        if hit is None:
            continue
        system = a.system if a.system >= 0 else b.system
        da = describe(a.owner, system, hit["x"], hit["y"])
        db = describe(b.owner, system, hit["x"], hit["y"])
        loc = da if not da.get("near") and da["measure"] >= 0 else db if db["measure"] >= 0 else da
        found.append(
            {
                "pair": f"{raster.LAYERS[a.layer]}/{raster.LAYERS[b.layer]}",
                "system": system,
                "measure": loc["measure"],
                "beat": loc.get("beat"),
                "a": da,
                "b": db,
                **hit,
            }
        )
    return found


# --------------------------------------------------------------------------
# flutter_notemus: the runner's item file
# --------------------------------------------------------------------------


def notemus_units(data: dict) -> tuple[list[Unit], list]:
    """Units from the runner's ``<itemsDir>/<id>.json``."""
    owners = data["owners"]
    outlines = {k: [np.asarray(p, dtype=float).reshape(-1, 2) for p in v] for k, v in data["outlines"].items()}
    shapes = []  # (layer, owner, shape, box)
    for item in data["items"]:
        layer = LAYER_INDEX[item["l"]]
        owner = item["o"]
        if "g" in item:
            key, a, b, c, d, e, f = item["g"]
            m = np.array([[a, c], [b, d]])
            polys = [p @ m.T + (e, f) for p in outlines.get(key, [])]
            shape = ("fill", polys)
        elif "p" in item:
            shape = ("fill", [np.asarray(p, dtype=float).reshape(-1, 2) for p in item["p"]])
        else:
            width, closed, pts = item["s"]
            shape = ("stroke", np.asarray(pts, dtype=float).reshape(-1, 2), width, bool(closed))
        box = shape_box(shape)
        if box is not None:
            shapes.append((layer, owner, shape, box))

    # A beam painter draws the stems of its group: give each such stem to the
    # note or chord whose notehead it stands on, so stems are owned the same
    # way on both engines (Verovio puts the stem inside the note).
    stem, head = LAYER_INDEX["stem"], LAYER_INDEX["notehead"]
    heads: dict[tuple[int, int], list] = defaultdict(list)
    for layer, owner, _shape, box in shapes:
        if layer == head and owners[owner][KIND] in ("note", "chord"):
            o = owners[owner]
            heads[(o[SYSTEM], o[STAFF])].append((box, owner))
    fixed = []
    for layer, owner, shape, box in shapes:
        if layer == stem and owners[owner][KIND] == "beam":
            o = owners[owner]
            x = (box[0] + box[2]) / 2
            best, best_d = None, 0.35
            for hb, ho in heads.get((o[SYSTEM], o[STAFF]), ()):
                dx = max(hb[0] - x, x - hb[2], 0.0)
                if dx > best_d or box[1] > hb[3] + 0.5 or box[3] < hb[1] - 0.5:
                    continue
                if best is None or dx < best_d:
                    best, best_d = ho, dx
            if best is not None:
                owner = best
        fixed.append((layer, owner, shape, box))

    units: dict[tuple, Unit] = {}
    loose = []
    for n, (layer, owner, shape, box) in enumerate(fixed):
        o = owners[owner]
        # A beam scope without a group (the simple-beam pass) or the
        # cross-staff wrapper holds several beams: keep its shapes apart.
        if o[KIND] == "beam" and not o[BEAMGROUP]:
            key = ("loose", n)
        else:
            key = (owner, layer)
        unit = units.get(key)
        if unit is None:
            unit = units[key] = Unit(layer, owner, o[SYSTEM])
            loose.append(unit)
        unit.shapes.append(shape)
        unit.boxes.append(box)
    return loose, owners


# --------------------------------------------------------------------------
# Verovio: the SVG, through raster.py's walker
# --------------------------------------------------------------------------


def verovio_units(svg_pages: list[str], text_font: str, music_font: str, measure_index: dict, onsets: dict, graces: set):
    """Units, owners and staff rectangles of Verovio's pages, in staff spaces.

    Pages are stacked 10,000 staff spaces apart so that systems of different
    pages never meet."""
    owners: list = []
    staves: list = []
    units: dict[tuple, Unit] = {}
    ordered: list[Unit] = []
    system_offset = 0
    for page_no, svg in enumerate(svg_pages):
        page = raster.walk_page(
            svg, text_font, music_font, units_per_pixel=None, y_offset=page_no * 10000.0
        )
        local_owner: dict[int, int] = {}
        for o in page["owners"]:
            kind, gid, system, staff, measure_id = o
            local_owner[len(local_owner)] = len(owners)
            owners.append(
                [
                    kind,
                    gid,
                    system + system_offset,
                    staff,
                    measure_index.get(measure_id, -1),
                    onsets.get(gid) if kind in ("note", "chord", "rest", "mRest") else None,
                    None,
                    1 if gid in graces else 0,
                    1 if kind == "beam" else 0,
                ]
            )
        for s, sys_info in enumerate(page["systems"]):
            for staff, (x0, y0, x1, y1) in enumerate(sys_info["staffRects"]):
                staves.append([s + system_offset, staff, x0, y0, x1, y1])
        for n, (layer, owner, system, shape) in enumerate(page["shapes"]):
            box = shape_box(shape)
            if box is None:
                continue
            gowner = local_owner[owner] if owner >= 0 else -1
            key = (gowner, layer) if gowner >= 0 else ("loose", page_no, n)
            unit = units.get(key)
            if unit is None:
                unit = units[key] = Unit(LAYER_INDEX[layer], gowner, system + system_offset)
                ordered.append(unit)
            unit.shapes.append(shape)
            unit.boxes.append(box)
        system_offset += len(page["systems"])
    return ordered, owners, staves
