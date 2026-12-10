"""Per-file work: the Verovio side, and the analysis of the notemus output.

``python -m bench.worker verovio <entry.json> <out.json>`` runs Verovio on one
file in its own process, so a crash or a hang costs one file, not the run.
"""

from __future__ import annotations

import base64
import json
import re
import sys
import time
from pathlib import Path

import numpy as np
from lxml import etree

from . import geometry, metrics, raster

HERE = Path(__file__).resolve().parent.parent
REPO = HERE.parent.parent
MUSIC_FONT = str(REPO / "assets" / "smufl" / "Bravura.otf")

PIXELS_PER_SPACE = 10.0
# Verovio page: 2100 tenths of a mm wide with 50 + 50 margins leaves 2000,
# i.e. 20000 definition units = 111.1 staff spaces of 180 units. flutter_notemus
# gets the same 111.1 staff spaces as its available width.
PAGE_WIDTH_SP = 111.1
# The height of the same A4 page with 5 mm margins (287 mm at 1.8 mm per
# staff space), for the page count: flutter_notemus plans its systems onto
# pages this tall with `PagePlanner` and the default `PageFormat` gaps.
PAGE_HEIGHT_SP = 159.4
VEROVIO_OPTIONS = {
    "font": "Bravura",
    "breaks": "auto",
    "header": "none",
    "footer": "none",
    "pageWidth": 2100,
    "pageHeight": 60000,
    "pageMarginLeft": 50,
    "pageMarginRight": 50,
    "adjustPageHeight": True,
    "xmlIdSeed": 1,
}

MEI = "{http://www.music-encoding.org/ns/mei}"
XML_ID = "{http://www.w3.org/XML/1998/namespace}id"
SVG = "{http://www.w3.org/2000/svg}"
_STEP = {"c": 0, "d": 2, "e": 4, "f": 5, "g": 7, "a": 9, "b": 11}
_ACCID = {"s": 1, "f": -1, "ss": 2, "x": 2, "ff": -2, "n": 0, "xs": 3, "ts": 3, "tf": -3, "nf": -1, "ns": 1}
# Quarter tones, rounded half away from zero like `Pitch.midiNumber` in Dart.
_ACCID.update({"1qs": 1, "1qf": -1, "3qs": 2, "3qf": -2, "sd": 1, "su": 2, "fu": -1, "fd": -2, "nu": 1, "nd": -1})
_TRANSLATE = re.compile(r"translate\(\s*([-\d.]+)[ ,]+([-\d.]+)")


def _dur_dots(el, parent_chord):
    dur = el.get("dur") or (parent_chord.get("dur") if parent_chord is not None else None) or "?"
    dots = el.get("dots") or (parent_chord.get("dots") if parent_chord is not None else None) or "0"
    return dur, dots


_DUR_QUARTERS = {"maxima": 32.0, "long": 16.0, "breve": 8.0}


def _quarters(el, chord=None) -> float:
    dur = el.get("dur") or (chord.get("dur") if chord is not None else None)
    if dur is None:
        return 0.0
    base = _DUR_QUARTERS.get(dur) or (4.0 / float(dur) if dur.isdigit() and dur != "0" else 0.0)
    dots = int(el.get("dots") or (chord.get("dots") if chord is not None else None) or 0)
    return base * (2.0 - 0.5**dots)


def measure_onsets(measure, ppq: dict[str, float] | None = None) -> dict[str, float]:
    """Onset of every note, chord note and rest, in quarters from the bar line.

    Score time, computed from written durations: Verovio's timemap is
    performance time (it staggers arpeggiated chords), which would split one
    chord into several onset columns.
    """
    onsets: dict[str, float] = {}
    ppq = ppq or {}

    def walk(node, t: float, scale: float, per_quarter: float | None) -> float:
        for el in node:
            if not isinstance(el.tag, str):
                continue
            tag = el.tag[len(MEI) :] if el.tag.startswith(MEI) else el.tag
            if tag in ("note", "rest", "mRest", "space", "chord", "mSpace", "multiRest"):
                if el.get("grace"):
                    continue
                onsets[el.get(XML_ID)] = t
                if tag == "chord":
                    for n in el.iter(f"{MEI}note"):
                        onsets[n.get(XML_ID)] = t
                # `dur.ppq` is the sounding length (tuplets and measured
                # tremolos included); `dur` is only the written value.
                if per_quarter and el.get("dur.ppq"):
                    t += float(el.get("dur.ppq")) / per_quarter
                else:
                    t += _quarters(el) * scale
            elif tag == "tuplet":
                num = float(el.get("num") or 1)
                numbase = float(el.get("numbase") or num)
                t = walk(el, t, scale * numbase / num, per_quarter)
            elif tag in ("beam", "bTrem", "fTrem", "ligature"):
                t = walk(el, t, scale, per_quarter)
        return t

    for staff in measure.iter(f"{MEI}staff"):
        per_quarter = ppq.get(staff.get("n") or "")
        for layer in staff.iter(f"{MEI}layer"):
            walk(layer, 0.0, 1.0, per_quarter)
    return onsets


def read_mei(mei_text: str) -> tuple[dict, dict, set, dict]:
    """Verovio's reading, in the same shape as the notemus runner's ``reading``."""
    root = etree.fromstring(mei_text.encode("utf-8"), parser=etree.XMLParser(huge_tree=True))
    per_measure = []
    measure_index = {}
    graces = set()
    notes = rests = grace_count = 0
    staves = 0
    for sd in root.iter(f"{MEI}staffDef"):
        staves += 1
    onsets: dict[str, float] = {}
    ppq: dict[str, float] = {}
    for measure in root.iter(f"{MEI}staffDef", f"{MEI}measure"):
        if measure.tag == f"{MEI}staffDef":
            if measure.get("ppq") and measure.get("n"):
                ppq[measure.get("n")] = float(measure.get("ppq"))
            continue
        measure_index[measure.get(XML_ID)] = len(measure_index)
        onsets.update(measure_onsets(measure, ppq))
        bucket = {"n": [], "r": 0, "g": 0}
        for el in measure.iter(f"{MEI}note", f"{MEI}rest", f"{MEI}mRest", f"{MEI}multiRest"):
            tag = el.tag[len(MEI) :]
            if tag != "note":
                rests += 1
                bucket["r"] += 1
                continue
            chord = el.getparent() if el.getparent().tag == f"{MEI}chord" else None
            if el.get("grace") or (chord is not None and chord.get("grace")):
                grace_count += 1
                bucket["g"] += 1
                graces.add(el.get(XML_ID))
                continue
            pname = el.get("pname")
            if not pname:
                continue
            octave = int(el.get("oct.ges") or el.get("oct") or 4)
            accid_el = el.find(f"{MEI}accid")
            accid = el.get("accid.ges") or el.get("accid")
            if accid is None and accid_el is not None:
                accid = accid_el.get("accid.ges") or accid_el.get("accid")
            alter = _ACCID.get(accid or "n", 0)
            midi = (octave + 1) * 12 + _STEP[pname] + alter
            dur, dots = _dur_dots(el, chord)
            notes += 1
            bucket["n"].append(f"{midi}:{dur}:{dots}")
        per_measure.append(bucket)
    staff_count = max(
        (len(list(m.iter(f"{MEI}staff"))) for m in root.iter(f"{MEI}measure")), default=staves
    )
    reading = {
        "measures": len(per_measure),
        "staves": staff_count,
        "notes": notes,
        "rests": rests,
        "graces": grace_count,
        "perMeasure": per_measure,
    }
    return reading, measure_index, graces, onsets


def _first_use_x(g) -> float | None:
    for use in g.iter(f"{SVG}use"):
        m = _TRANSLATE.search(use.get("transform", ""))
        if m:
            return float(m.group(1))
        if use.get("x") is not None:
            return float(use.get("x"))
    return None


def spacing_rows(svg_text, system_offset, measure_index, graces, onsets, staff_space_units):
    root = etree.fromstring(svg_text.encode("utf-8"), parser=etree.XMLParser(huge_tree=True))
    rows = []
    system_no = system_offset
    for system in root.iter(f"{SVG}g"):
        if "system" not in (system.get("class") or "").split():
            continue
        for measure in system.iter(f"{SVG}g"):
            if "measure" not in (measure.get("class") or "").split():
                continue
            mi = measure_index.get(measure.get("id"), -1)
            staff_no = -1
            for staff in measure:
                if "staff" not in (staff.get("class") or "").split():
                    continue
                staff_no += 1
                for g in staff.iter(f"{SVG}g"):
                    classes = (g.get("class") or "").split()
                    if "note" in classes:
                        kind = 0
                        head = next(
                            (h for h in g if "notehead" in (h.get("class") or "").split()), None
                        )
                        x = _first_use_x(head) if head is not None else None
                    elif "rest" in classes or "mRest" in classes:
                        kind = 2
                        x = _first_use_x(g)
                    else:
                        continue
                    gid = g.get("id")
                    if gid in graces or gid not in onsets or x is None:
                        continue
                    rows.append(
                        [system_no, staff_no, mi, onsets[gid], round(x / staff_space_units, 4), kind]
                    )
        system_no += 1
    return rows, system_no


def run_verovio(entry: dict, methods: tuple[str, ...], text_font: str) -> dict:
    """Verovio on one file. ``methods`` are the collision methods to apply
    (``exact``, ``raster``), empty for none."""
    import verovio

    out = {"id": entry["id"]}
    tk = verovio.toolkit()
    tk.setOptions(VEROVIO_OPTIONS)
    out["version"] = tk.getVersion()
    data = Path(entry["local"]).read_bytes()
    start = time.perf_counter()
    try:
        if data[:2] == b"PK":
            ok = tk.loadZipDataBase64(base64.b64encode(data).decode("ascii"))
        else:
            text = data.decode("utf-16") if data[:2] in (b"\xff\xfe", b"\xfe\xff") else data.decode("utf-8", "replace")
            ok = tk.loadData(text)
    except Exception as error:  # noqa: BLE001
        out.update(status="error", error=f"{type(error).__name__}: {error}"[:400])
        return out
    out["loadMs"] = (time.perf_counter() - start) * 1000
    if not ok:
        out["status"] = "load_failed"
        return out
    pages = tk.getPageCount()
    start = time.perf_counter()
    svgs = [tk.renderToSVG(p) for p in range(1, pages + 1)]
    out["svgMs"] = (time.perf_counter() - start) * 1000
    reading, measure_index, graces, onsets = read_mei(tk.getMEI())
    out["reading"] = reading
    rows = []
    systems = 0
    raster_cols: list | None = [] if "raster" in methods else None
    for svg in svgs:
        ssu = raster._staff_space_units(
            etree.fromstring(svg.encode("utf-8"), parser=etree.XMLParser(huge_tree=True))
        ) or 180.0
        page_rows, next_system = spacing_rows(svg, systems, measure_index, graces, onsets, ssu)
        rows.extend(page_rows)
        if raster_cols is not None:
            try:
                page = raster.rasterize_page(svg, PIXELS_PER_SPACE, text_font, MUSIC_FONT)
                spans = []
                for system in page["systems"]:
                    staves = system["staves"]
                    if staves:
                        spans.append((min(t for t, _ in staves), max(b for _, b in staves)))
                raster_cols.extend(metrics.collisions(page["masks"], spans, PIXELS_PER_SPACE, systems))
            except Exception as error:  # noqa: BLE001 - a rasterizer bug is ours, not Verovio's
                out["inkError"] = f"raster: {type(error).__name__}: {error}"[:300]
                raster_cols = None
        systems = next_system
    out["systems"] = systems
    out["pages"] = pages
    out["musicHeightSp"] = music_height(svgs)
    out["spacing"] = metrics.spacing(rows)
    collisions = {}
    if raster_cols is not None:
        collisions["raster"] = raster_cols
    if "exact" in methods:
        start = time.perf_counter()
        try:
            units, owners, staves = geometry.verovio_units(svgs, text_font, MUSIC_FONT, measure_index, onsets, graces)
            collisions["exact"] = geometry.collisions(units, owners, staves)
        except Exception as error:  # noqa: BLE001
            out["inkError"] = f"exact: {type(error).__name__}: {error}"[:300]
        out["exactMs"] = (time.perf_counter() - start) * 1000
    if methods:
        out["collisions"] = collisions
    out["status"] = "ok"
    return out


def music_height(svgs: list[str]) -> float | None:
    """Top line of the first staff to the bottom line of the last, in staff
    spaces, summed over pages (one page with the bench's options)."""
    total = 0.0
    for svg in svgs:
        root = etree.fromstring(svg.encode("utf-8"), parser=etree.XMLParser(huge_tree=True))
        ssu = raster._staff_space_units(root)
        if not ssu:
            return None
        ys = []
        for g in root.iter(f"{SVG}g"):
            if "staff" not in (g.get("class") or "").split():
                continue
            for p in g.findall(f"{SVG}path"):
                m = re.findall(r"-?\d+(?:\.\d+)?", p.get("d", ""))
                if len(m) >= 2:
                    ys.append(float(m[1]))
        if not ys:
            return None
        total += (max(ys) - min(ys)) / ssu
    return round(total, 2)


def read_mask(path: str) -> np.ndarray:
    """Read a ``.mask`` file written by the notemus runner (see ``paintLayer``)."""
    raw = Path(path).read_bytes()
    if raw[:4] != b"NMSK":
        raise ValueError(f"{path} is not a mask file")
    width, height = np.frombuffer(raw[4:12], dtype="<u4")
    bits = np.frombuffer(raw[12:], dtype=np.uint8).reshape(int(height), -1)
    return np.unpackbits(bits, axis=1)[:, : int(width)].astype(bool)


def system_spans(record: dict, pixels_per_space: float) -> list[tuple[float, float]]:
    """Each system's staff span in pixels (top line of its first staff to the
    bottom line of its last), from the per-system staff rectangles the
    runner read off the display list."""
    rects = record.get("staffRects") or []
    spans = []
    for s in range(record["systems"]):
        ys = [(r[3], r[5]) for r in rects if r[0] == s]
        if ys:
            spans.append((min(a for a, _ in ys) * pixels_per_space, max(b for _, b in ys) * pixels_per_space))
    if len(spans) == record["systems"]:
        return spans
    # No staff lines recorded (a paint error, or tablature only): the uniform
    # layout every five-line score uses.
    geo = record["geometry"]
    spans = []
    for s in range(record["systems"]):
        first = geo["topInset"] + s * geo["systemBlock"] + 5.0
        last = first + (geo["staves"] - 1) * geo["staffGap"]
        spans.append(((first - 2.0) * pixels_per_space, (last + 2.0) * pixels_per_space))
    return spans


def analyse_notemus(record: dict, keep: bool = False) -> dict:
    """Collisions and spacing for one ``done`` line of the notemus runner."""
    out = {k: v for k, v in record.items() if k not in ("spacing", "layers", "event", "items")}
    if record.get("spacing") is not None:
        out["spacing"] = metrics.spacing(record["spacing"])
    collisions = {}
    items = record.get("items")
    if items:
        start = time.perf_counter()
        try:
            data = json.loads(Path(items).read_text())
            units, owners = geometry.notemus_units(data)
            collisions["exact"] = geometry.collisions(units, owners, data["staves"], record.get("staffParts"))
        except Exception as error:  # noqa: BLE001 - a bug in this harness
            out["inkError"] = f"exact: {type(error).__name__}: {error}"[:300]
        out["exactMs"] = (time.perf_counter() - start) * 1000
        if not keep:
            Path(items).unlink(missing_ok=True)
    layers = record.get("layers")
    if layers:
        p = record["geometry"]["pixelsPerSpace"]
        masks = {name: read_mask(path) for name, path in layers.items()}
        collisions["raster"] = metrics.collisions(masks, system_spans(record, p), p)
        if not keep:
            for path in layers.values():
                Path(path).unlink(missing_ok=True)
    if items or layers:
        out["collisions"] = collisions
    return out


def main() -> None:
    command, entry_path, out_path = sys.argv[1:4]
    entry = json.loads(Path(entry_path).read_text())
    if command == "verovio":
        result = run_verovio(entry, tuple(entry.get("methods", ("exact",))), entry["textFont"])
    else:
        raise SystemExit(f"unknown command {command}")
    Path(out_path).write_text(json.dumps(result))


if __name__ == "__main__":
    main()
