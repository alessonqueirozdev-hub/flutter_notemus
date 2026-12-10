"""Rasterize a Verovio SVG page into one binary ink mask per category.

Verovio is used only as an external tool: this module reads the SVG it
produced. Nothing here comes from Verovio's source code.

The categories are the same eleven layers that the flutter_notemus runner
paints (see ``notemus_runner_test.dart``), so the collision rule in
``metrics.py`` sees the same kind of input from both engines.

The rasterizer handles the subset of SVG that Verovio emits: ``<g>`` with
``transform``, ``<use>`` of glyph outlines defined in ``<defs>``, ``<path>``,
``<polygon>``, ``<polyline>``, ``<rect>``, ``<ellipse>`` and ``<text>`` with
nested ``<tspan>``. Fills use the even-odd rule, which matches font outlines.
"""

from __future__ import annotations

import math
import re
from functools import lru_cache

import numpy as np
from lxml import etree
from PIL import Image, ImageChops, ImageDraw, ImageFont

SVG_NS = "{http://www.w3.org/2000/svg}"
XLINK_HREF = "{http://www.w3.org/1999/xlink}href"

LAYERS = (
    "notehead",
    "stem",
    "beam",
    "accidental",
    "rest",
    "articulation",
    "dynamic",
    "slur",
    "text",
    "clefkey",
    "barline",
    "harmony",
)

# Verovio class -> category. The nearest classified ancestor wins, so a flag
# (``g.flag`` inside ``g.stem``) is a stem, and the dots of a note are
# noteheads, matching what flutter_notemus paints with ``stemColor`` and
# ``noteheadColor``. ``None`` means "never painted" (staff lines, measure
# numbers, tuplets, ...).
CLASS_CATEGORY = {
    "notehead": "notehead",
    "dots": "notehead",
    "dot": "notehead",
    "ledgerLines": None,
    "stem": "stem",
    "flag": "stem",
    "beam": "beam",
    "fTrem": "beam",
    "bTrem": "beam",
    "accid": "accidental",
    "rest": "rest",
    "mRest": "rest",
    "multiRest": "rest",
    "artic": "articulation",
    "fermata": "articulation",
    "ornam": "articulation",
    "trill": "articulation",
    "mordent": "articulation",
    "turn": "articulation",
    "dynam": "dynamic",
    "hairpin": "dynamic",
    "slur": "slur",
    "tie": "slur",
    "lv": "slur",
    "syl": "text",
    "verse": "text",
    "dir": "text",
    "tempo": "text",
    "harm": "harmony",
    "reh": "text",
    "clef": "clefkey",
    "keySig": "clefkey",
    "keyAccid": "clefkey",
    "meterSig": "clefkey",
    "barLine": "barline",
    "grpSym": "barline",
    "staff": None,
    "mNum": None,
    "tuplet": None,
    "tupletNum": None,
    "tupletBracket": None,
    "octave": None,
    "pedal": None,
    "breath": None,
    "caesura": None,
    "arpeg": None,
    "label": None,
    "labelAbbr": None,
    "ending": None,
    "fing": None,
    "pgHead": None,
    "pgFoot": None,
}

_NUM = re.compile(r"[-+]?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?")
_CMD = re.compile(r"([MmLlHhVvCcSsQqTtZzAa])([^MmLlHhVvCcSsQqTtZzAa]*)")


def _matrix(transform: str | None) -> np.ndarray:
    m = np.identity(3)
    if not transform:
        return m
    for name, args in re.findall(r"(\w+)\s*\(([^)]*)\)", transform):
        v = [float(x) for x in _NUM.findall(args)]
        if name == "translate":
            t = np.array([[1, 0, v[0]], [0, 1, v[1] if len(v) > 1 else 0], [0, 0, 1]])
        elif name == "scale":
            sy = v[1] if len(v) > 1 else v[0]
            t = np.array([[v[0], 0, 0], [0, sy, 0], [0, 0, 1]])
        elif name == "matrix":
            t = np.array([[v[0], v[2], v[4]], [v[1], v[3], v[5]], [0, 0, 1]])
        elif name == "rotate":
            a = math.radians(v[0])
            r = np.array([[math.cos(a), -math.sin(a), 0], [math.sin(a), math.cos(a), 0], [0, 0, 1]])
            if len(v) == 3:
                t = (
                    np.array([[1, 0, v[1]], [0, 1, v[2]], [0, 0, 1]])
                    @ r
                    @ np.array([[1, 0, -v[1]], [0, 1, -v[2]], [0, 0, 1]])
                )
            else:
                t = r
        else:
            continue
        m = m @ t
    return m


def _bezier(p0, p1, p2, p3, steps=8):
    out = []
    for i in range(1, steps + 1):
        t = i / steps
        u = 1 - t
        out.append(
            (
                u**3 * p0[0] + 3 * u * u * t * p1[0] + 3 * u * t * t * p2[0] + t**3 * p3[0],
                u**3 * p0[1] + 3 * u * u * t * p1[1] + 3 * u * t * t * p2[1] + t**3 * p3[1],
            )
        )
    return out


def parse_path(d: str) -> list[tuple[list[tuple[float, float]], bool]]:
    """Flatten an SVG path into ``(points, closed)`` subpaths."""
    subpaths: list[tuple[list[tuple[float, float]], bool]] = []
    pts: list[tuple[float, float]] = []
    x = y = sx = sy = 0.0
    last_ctrl = None
    last_cmd = ""

    def flush(closed: bool) -> None:
        nonlocal pts
        if len(pts) > 1:
            subpaths.append((pts, closed))
        pts = []

    for cmd, args in _CMD.findall(d):
        v = [float(n) for n in _NUM.findall(args)]
        rel = cmd.islower()
        c = cmd.upper()
        if c == "Z":
            flush(True)
            x, y = sx, sy
            last_cmd = c
            continue
        i = 0
        while i < len(v):
            if c == "M":
                nx, ny = v[i], v[i + 1]
                i += 2
                if rel:
                    nx += x
                    ny += y
                flush(False)
                pts = [(nx, ny)]
                sx, sy = nx, ny
                x, y = nx, ny
                last_cmd = "M"
                c = "L"  # implicit lineto for further pairs
                last_ctrl = None
                continue
            if not pts:
                pts = [(x, y)]
            if c == "L":
                nx, ny = v[i], v[i + 1]
                i += 2
                if rel:
                    nx += x
                    ny += y
                pts.append((nx, ny))
                x, y = nx, ny
                last_ctrl = None
            elif c == "H":
                nx = v[i] + (x if rel else 0)
                i += 1
                pts.append((nx, y))
                x = nx
                last_ctrl = None
            elif c == "V":
                ny = v[i] + (y if rel else 0)
                i += 1
                pts.append((x, ny))
                y = ny
                last_ctrl = None
            elif c in "CS":
                if c == "C":
                    x1, y1, x2, y2, nx, ny = v[i : i + 6]
                    i += 6
                    if rel:
                        x1 += x
                        y1 += y
                        x2 += x
                        y2 += y
                else:
                    x2, y2, nx, ny = v[i : i + 4]
                    i += 4
                    if rel:
                        x2 += x
                        y2 += y
                    if last_ctrl is not None and last_cmd in "CS":
                        x1, y1 = 2 * x - last_ctrl[0], 2 * y - last_ctrl[1]
                    else:
                        x1, y1 = x, y
                if rel:
                    nx += x
                    ny += y
                pts.extend(_bezier((x, y), (x1, y1), (x2, y2), (nx, ny)))
                last_ctrl = (x2, y2)
                x, y = nx, ny
            elif c in "QT":
                if c == "Q":
                    qx, qy, nx, ny = v[i : i + 4]
                    i += 4
                    if rel:
                        qx += x
                        qy += y
                else:
                    nx, ny = v[i : i + 2]
                    i += 2
                    if last_ctrl is not None and last_cmd in "QT":
                        qx, qy = 2 * x - last_ctrl[0], 2 * y - last_ctrl[1]
                    else:
                        qx, qy = x, y
                if rel:
                    nx += x
                    ny += y
                c1 = (x + 2 / 3 * (qx - x), y + 2 / 3 * (qy - y))
                c2 = (nx + 2 / 3 * (qx - nx), ny + 2 / 3 * (qy - ny))
                pts.extend(_bezier((x, y), c1, c2, (nx, ny)))
                last_ctrl = (qx, qy)
                x, y = nx, ny
            elif c == "A":
                # Arcs are not emitted for notation; approximate by a line.
                nx, ny = v[i + 5], v[i + 6]
                i += 7
                if rel:
                    nx += x
                    ny += y
                pts.append((nx, ny))
                x, y = nx, ny
                last_ctrl = None
            last_cmd = c
    flush(False)
    return subpaths


def _apply(m: np.ndarray, pts) -> list[tuple[float, float]]:
    a = np.asarray(pts, dtype=float)
    xs = m[0, 0] * a[:, 0] + m[0, 1] * a[:, 1] + m[0, 2]
    ys = m[1, 0] * a[:, 0] + m[1, 1] * a[:, 1] + m[1, 2]
    return list(zip(xs.tolist(), ys.tolist()))


class Canvas:
    """One binary mask per layer of one page."""

    def __init__(self, width: int, height: int):
        self.size = (width, height)
        self.layers = {name: Image.new("1", self.size, 0) for name in LAYERS}
        self.draw = {name: ImageDraw.Draw(img) for name, img in self.layers.items()}

    def fill_evenodd(self, layer: str, polygons: list[list[tuple[float, float]]]) -> None:
        polygons = [p for p in polygons if len(p) >= 3]
        if not polygons:
            return
        if len(polygons) == 1:
            self.draw[layer].polygon(polygons[0], fill=1)
            return
        xs = [x for p in polygons for x, _ in p]
        ys = [y for p in polygons for _, y in p]
        x0, y0 = int(math.floor(min(xs))), int(math.floor(min(ys)))
        x1, y1 = int(math.ceil(max(xs))) + 1, int(math.ceil(max(ys))) + 1
        if x1 <= x0 or y1 <= y0:
            return
        acc = Image.new("1", (x1 - x0, y1 - y0), 0)
        for p in polygons:
            one = Image.new("1", acc.size, 0)
            ImageDraw.Draw(one).polygon([(x - x0, y - y0) for x, y in p], fill=1)
            acc = ImageChops.logical_xor(acc, one)
        self.layers[layer].paste(1, (x0, y0), acc)

    def stroke(self, layer: str, pts: list[tuple[float, float]], width: float, closed: bool) -> None:
        if len(pts) < 2:
            return
        w = max(1, int(round(width)))
        if closed:
            pts = pts + [pts[0]]
        self.draw[layer].line(pts, fill=1, width=w, joint="curve")

    def text(self, layer: str, shape) -> None:
        _kind, x0, y0, runs, anchor = shape
        fonts = [_font(path, int(round(size))) for _t, size, path in runs]
        total = sum(f.getlength(t) for (t, _s, _p), f in zip(runs, fonts))
        x = x0 - (total if anchor == "end" else total / 2 if anchor == "middle" else 0)
        draw = self.draw[layer]
        for (text, _size, _path), font in zip(runs, fonts):
            draw.text((x, y0), text, font=font, fill=1, anchor="ls")
            x += font.getlength(text)

    def add(self, layer: str, shape) -> None:
        """Draws one shape of the walker (see ``geometry`` for the format)."""
        kind = shape[0]
        if kind == "fill":
            self.fill_evenodd(layer, [_tuples(p) for p in shape[1]])
        elif kind == "stroke":
            self.stroke(layer, _tuples(shape[1]), shape[2], shape[3])
        else:
            self.text(layer, shape)

    def masks(self) -> dict[str, np.ndarray]:
        return {name: np.array(img, dtype=bool) for name, img in self.layers.items()}


def _tuples(a: np.ndarray) -> list[tuple[float, float]]:
    return list(zip(a[:, 0].tolist(), a[:, 1].tolist()))


@lru_cache(maxsize=64)
def _font(path: str, size: int) -> ImageFont.FreeTypeFont:
    # BASIC layout: raqm fails on some strings and shaping does not matter here.
    return ImageFont.truetype(path, max(1, size), layout_engine=ImageFont.Layout.BASIC)


def _category(classes: list[str], inherited: str | None | bool) -> str | None | bool:
    """Category of an element given its classes and the one inherited.

    ``False`` means "nothing classified yet" (distinct from ``None`` =
    deliberately unpainted).
    """
    for c in classes:
        if c in CLASS_CATEGORY:
            return CLASS_CATEGORY[c]
    return inherited


def _category(classes: list[str], inherited: str | None | bool) -> str | None | bool:
    """Category of an element given its classes and the one inherited.

    ``False`` means "nothing classified yet" (distinct from ``None`` =
    deliberately unpainted).
    """
    for c in classes:
        if c in CLASS_CATEGORY:
            return CLASS_CATEGORY[c]
    return inherited


# Verovio classes that make a score element own the ink drawn inside it, for
# the exact method (``geometry.py``). Everything inside a note (notehead,
# stem, flag, dots, accidentals, articulations, lyrics) belongs to the note,
# and a note inside a chord to the chord, the way flutter_notemus draws them
# inside one element scope.
OWNER_CLASSES = {
    "note",
    "chord",
    "rest",
    "mRest",
    "multiRest",
    "clef",
    "keySig",
    "meterSig",
    "barLine",
    "beam",
    "fTrem",
    "bTrem",
    "slur",
    "tie",
    "lv",
    "dynam",
    "hairpin",
    "dir",
    "tempo",
    "harm",
    "reh",
    "fermata",
    "trill",
    "mordent",
    "turn",
    "ornam",
    "grpSym",
}


def _page_root(svg_text: str):
    root = etree.fromstring(svg_text.encode("utf-8"), parser=etree.XMLParser(huge_tree=True))
    inner = root.find(f"{SVG_NS}svg")
    if inner is None:
        inner = root
    return root, inner


def _glyph_defs(root) -> dict[str, list[np.ndarray]]:
    glyphs: dict[str, list[np.ndarray]] = {}
    for g in root.iter(f"{SVG_NS}g"):
        gid = g.get("id")
        parent = g.getparent()
        if gid and parent is not None and parent.tag == f"{SVG_NS}defs":
            polys = []
            for path in g.iter(f"{SVG_NS}path"):
                m = _matrix(path.get("transform"))
                for pts, _closed in parse_path(path.get("d", "")):
                    polys.append(_apply(m, pts))
            glyphs[gid] = polys
    return glyphs


def walk_page(svg_text: str, text_font: str, music_font: str, units_per_pixel: float | None, y_offset: float = 0.0) -> dict:
    """Every classified shape of one Verovio page.

    Coordinates are pixels at ``1 / units_per_pixel`` pixels per staff space
    when given (``rasterize_page``), staff spaces otherwise, with
    ``y_offset`` added. Returns ``{"shapes": [(layer, owner, system, shape)],
    "owners": [(kind, id, system, staff, measure_id)], "systems": [...],
    "size": (w, h)}``; ``systems`` lists each ``g.system`` with its staves'
    vertical spans and rectangles.
    """
    root, inner = _page_root(svg_text)
    vb = [float(x) for x in _NUM.findall(inner.get("viewBox", "0 0 21000 29700"))]
    # Verovio's definition scale: one staff space is 2 * unit * 10 = 180 units
    # with the default unit of 9. Measured from the staff lines below rather
    # than assumed.
    staff_space_units = _staff_space_units(inner) or 180.0
    k = (1.0 / units_per_pixel if units_per_pixel else 1.0) / staff_space_units
    base = np.array([[k, 0, -vb[0] * k], [0, k, -vb[1] * k + y_offset], [0, 0, 1]])
    walker = _Walker(_glyph_defs(root), text_font, music_font)
    walker.walk(inner, base, False, (-1, None, -1, -1, ""))
    return {
        "shapes": walker.shapes,
        "owners": walker.owners,
        "systems": walker.systems,
        "size": (int(math.ceil(vb[2] * k)) + 1, int(math.ceil(vb[3] * k)) + 1),
    }


def rasterize_page(svg_text: str, pixels_per_space: float, text_font: str, music_font: str) -> dict:
    """Return ``{"masks": {layer: bool array}, "systems": [...], "size": (w, h)}``.

    ``systems`` lists each ``g.system`` in page order with its staff middle
    lines in pixels, used to attribute collisions to systems.
    """
    page = walk_page(svg_text, text_font, music_font, 1.0 / pixels_per_space)
    canvas = Canvas(*page["size"])
    for layer, _owner, _system, shape in page["shapes"]:
        canvas.add(layer, shape)
    return {"masks": canvas.masks(), "systems": page["systems"], "size": page["size"]}


def _staff_space_units(inner) -> float | None:
    for g in inner.iter(f"{SVG_NS}g"):
        if "staff" in (g.get("class") or "").split():
            ys = []
            for p in g.findall(f"{SVG_NS}path"):
                m = _NUM.findall(p.get("d", ""))
                if len(m) >= 2:
                    ys.append(float(m[1]))
            ys = sorted(set(ys))
            if len(ys) >= 2:
                return (ys[-1] - ys[0]) / (len(ys) - 1)
    return None


class _Walker:
    """Walks a Verovio page, classifying every drawable element.

    The context tuple is ``(system, measure_id, staff, owner, owner_kind)``.
    """

    def __init__(self, glyphs, text_font, music_font):
        self.glyphs = glyphs
        self.text_font = text_font
        self.music_font = music_font
        self.shapes: list = []
        self.owners: list = []
        self.systems: list[dict] = []

    def walk(self, node, m, cat, ctx):
        for child in node:
            tag = child.tag if isinstance(child.tag, str) else ""
            if not tag.startswith(SVG_NS):
                continue
            name = tag[len(SVG_NS) :]
            if name in ("defs", "style", "desc", "title"):
                continue
            classes = (child.get("class") or "").split()
            if "placeholder" in classes or child.get("visibility") == "hidden":
                continue
            cm = m @ _matrix(child.get("transform"))
            ccat = _category(classes, cat)
            if name == "g":
                self.walk(child, cm, ccat, self._enter(child, classes, cm, ctx))
                continue
            if name == "svg":
                self.walk(child, cm, ccat, ctx)
                continue
            if not isinstance(ccat, str):
                continue  # unclassified or deliberately unpainted
            for shape in self._shapes(name, child, cm):
                self.shapes.append((ccat, ctx[3], ctx[0], shape))

    def _enter(self, g, classes, m, ctx):
        system, measure, staff, owner, owner_kind = ctx
        if "system" in classes:
            self.systems.append({"staves": [], "staffRects": []})
            system = len(self.systems) - 1
        if "measure" in classes:
            measure = g.get("id")
            staff = -1
        if "staff" in classes:
            parent = g.getparent()
            staff = [c for c in parent if "staff" in (c.get("class") or "").split()].index(g)
            if self.systems:
                pts = []
                for p in g.findall(f"{SVG_NS}path"):
                    for sub, _ in parse_path(p.get("d", "")):
                        pts.append(_apply(m, sub))
                if pts:
                    a = np.concatenate(pts)
                    self.systems[-1]["staves"].append((float(a[:, 1].min()), float(a[:, 1].max())))
                    self.systems[-1]["staffRects"].append(
                        (float(a[:, 0].min()), float(a[:, 1].min()), float(a[:, 0].max()), float(a[:, 1].max()))
                    )
        kind = next((c for c in classes if c in OWNER_CLASSES), None)
        if kind and g.get("id") and not (kind == "note" and owner_kind == "chord"):
            self.owners.append((kind, g.get("id"), system, staff, measure))
            owner, owner_kind = len(self.owners) - 1, kind
        return (system, measure, staff, owner, owner_kind)

    def _shapes(self, name, el, m):
        if name == "use":
            href = el.get(XLINK_HREF) or el.get("href") or ""
            polys = self.glyphs.get(href.lstrip("#"))
            if not polys:
                return
            x = float(el.get("x", 0) or 0)
            y = float(el.get("y", 0) or 0)
            um = m @ np.array([[1, 0, x], [0, 1, y], [0, 0, 1]])
            yield ("fill", [_apply_np(um, p) for p in polys])
            return
        fill = el.get("fill") != "none"
        sw = _stroke_width(el, m)
        if name == "path":
            subpaths = parse_path(el.get("d", ""))
            polys = [_apply_np(m, pts) for pts, _ in subpaths]
            if fill:
                yield ("fill", polys)
            if sw > 0:
                for (_pts, closed), p in zip(subpaths, polys):
                    yield ("stroke", p, sw, closed)
        elif name in ("polygon", "polyline"):
            v = [float(n) for n in _NUM.findall(el.get("points", ""))]
            if len(v) < 4:
                return
            pts = _apply_np(m, list(zip(v[0::2], v[1::2])))
            if fill:
                yield ("fill", [pts])
            if sw > 0:
                yield ("stroke", pts, sw, name == "polygon")
        elif name == "rect":
            x, y = float(el.get("x", 0)), float(el.get("y", 0))
            w, h = float(el.get("width", 0)), float(el.get("height", 0))
            yield ("fill", [_apply_np(m, [(x, y), (x + w, y), (x + w, y + h), (x, y + h)])])
        elif name == "ellipse" or name == "circle":
            cx, cy = float(el.get("cx", 0)), float(el.get("cy", 0))
            rx = float(el.get("rx", el.get("r", 0)))
            ry = float(el.get("ry", el.get("r", 0)))
            pts = [(cx + rx * math.cos(t), cy + ry * math.sin(t)) for t in np.linspace(0, 2 * math.pi, 16, endpoint=False)]
            yield ("fill", [_apply_np(m, pts)])
        elif name == "text":
            shape = self._text(el, m)
            if shape is not None:
                yield shape

    def _text(self, el, m):
        runs = []

        def collect(node, size, family):
            fs = node.get("font-size")
            if fs:
                size = float(_NUM.findall(fs)[0])
            family = node.get("font-family") or family
            if node.text and node.text.strip():
                runs.append((node.text, size, family))
            for child in node:
                collect(child, size, family)
                if child.tail and child.tail.strip():
                    runs.append((child.tail, size, family))

        collect(el, 0.0, "")
        runs = [r for r in runs if r[1] > 0]
        if not runs:
            return None
        scale = math.sqrt(abs(np.linalg.det(m[:2, :2])))
        x0, y0 = _apply(m, [(float(el.get("x", 0) or 0), float(el.get("y", 0) or 0))])[0]
        placed = [
            (
                text,
                size * scale,
                self.music_font if ("Bravura" in family or "Leipzig" in family) else self.text_font,
            )
            for text, size, family in runs
        ]
        return ("text", x0, y0, placed, el.get("text-anchor", "start"))


def _apply_np(m: np.ndarray, pts) -> np.ndarray:
    a = np.asarray(pts, dtype=float).reshape(-1, 2)
    return np.stack([m[0, 0] * a[:, 0] + m[0, 1] * a[:, 1] + m[0, 2], m[1, 0] * a[:, 0] + m[1, 1] * a[:, 1] + m[1, 2]], axis=1)


def _stroke_width(el, m) -> float:
    sw = el.get("stroke-width")
    if sw is None:
        return 0.0
    scale = math.sqrt(abs(np.linalg.det(m[:2, :2])))
    return float(_NUM.findall(sw)[0]) * scale
