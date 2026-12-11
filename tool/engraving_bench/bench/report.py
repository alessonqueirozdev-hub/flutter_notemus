"""Aggregate per-file results into ``report.json`` and ``summary.md``."""

from __future__ import annotations

import json
from collections import Counter, defaultdict
from pathlib import Path

from . import metrics, raster

WORST = 10
# "Where to look": collisions listed per pair, and at most this many from one
# file, so that one pathological score does not fill the list.
WHERE_TOP = 20
WHERE_PER_FILE = 2
CROP_PIXELS_PER_SPACE = 10
METHODS = ("exact", "raster")
METHOD_TITLES = {
    "exact": "exact: element pairs whose ink overlaps",
    "raster": "raster: overlapping pixel regions, the scale before this release",
}


def _pct(n: int, d: int) -> str:
    return f"{100.0 * n / d:.1f}%" if d else "n/a"


def _q(values: list[float], q: float) -> float | None:
    v = sorted(x for x in values if x is not None)
    if not v:
        return None
    i = min(len(v) - 1, max(0, round(q * (len(v) - 1))))
    return v[i]


def _fmt(x, digits=2) -> str:
    if x is None:
        return "n/a"
    if isinstance(x, float):
        return f"{x:.{digits}f}"
    return str(x)


def _engine_summary(e: dict | None) -> dict:
    """Small per-file summary of one engine's result."""
    if not e:
        return {"status": "missing"}
    out = {"status": e.get("status", "missing")}
    if e.get("version"):
        out["version"] = e["version"]
    if e.get("inkError"):
        out["inkError"] = e["inkError"]
    if e.get("error"):
        out["error"] = e["error"]
    reading = e.get("reading") or {}
    measures = reading.get("measures") or 0
    out["measures"] = measures
    out["systems"] = e.get("systems")
    if e.get("lastSystemMeasures") is not None:
        out["lastSystemMeasures"] = e["lastSystemMeasures"]
    if e.get("musicHeightSp") is not None:
        out["musicHeightSp"] = e["musicHeightSp"]
    if "layoutMs" in e:
        # Pages at the bench's page format (flutter_notemus only; Verovio's
        # "pages" are the SVG pages of one tall page).
        out["pagesA4"] = e.get("pages")
        out["layoutMs"] = round(e["layoutMs"], 2)
        out["parseMs"] = round(e.get("parseMs", 0), 2)
        out["layoutMsPerMeasure"] = round(e["layoutMs"] / measures, 3) if measures else None
        out["parseLayoutMsPerMeasure"] = (
            round((e["layoutMs"] + e.get("parseMs", 0)) / measures, 3) if measures else None
        )
        out["widthSp"] = round(e["geometry"]["width"], 1) if e.get("geometry") else None
    if "loadMs" in e:
        out["loadMs"] = round(e["loadMs"], 2)
        out["layoutMsPerMeasure"] = round(e["loadMs"] / measures, 3) if measures else None
    sp = e.get("spacing")
    if sp:
        out["spacing"] = {k: sp[k] for k in ("rhoMedian", "rhoMin", "cvMedian", "nonPositive", "pairs")}
    if e.get("layoutStagesMs"):
        out["layoutStagesMs"] = {k: round(v, 2) for k, v in e["layoutStagesMs"].items()}
    if e.get("recordMs") is not None:
        out["recordMs"] = round(e["recordMs"], 2)
    if e.get("collisions") is not None:
        systems = e.get("systems") or 1
        out["collisions"] = {}
        for method, cols in e["collisions"].items():
            per_system = Counter(c["system"] for c in cols)
            layers: Counter = Counter()
            for c in cols:
                layers.update(c["pair"].split("/"))
            out["collisions"][method] = {
                "total": len(cols),
                "perSystem": round(len(cols) / systems, 3),
                "systemsWithAny": len(per_system),
                "byPair": dict(Counter(c["pair"] for c in cols).most_common()),
                "byLayer": dict(layers.most_common()),
                # Pairs whose two elements belong to different staves: the
                # ink of one staff (or its marks) running into the next
                # one's, i.e. what the vertical spacing decides.
                "crossStaff": sum(
                    1
                    for c in cols
                    if (c.get("a") or {}).get("staff") is not None
                    and (c.get("b") or {}).get("staff") is not None
                    and c["a"]["staff"] != c["b"]["staff"]
                ),
                "worstSystem": per_system.most_common(1)[0] if per_system else None,
                "sample": sorted(cols, key=lambda c: -c["area"])[:8],
            }
    return out


def where(c: dict) -> str:
    """``m. 12, beat 2.5, staff 1`` for an exact collision (1-based measure
    index counted from the first measure of the file, pickups included)."""
    parts = []
    if c.get("measure", -1) is not None and c.get("measure", -1) >= 0:
        parts.append(f"m. {c['measure'] + 1}")
    if c.get("beat") is not None:
        parts.append(f"beat {c['beat']:g}")
    staff = (c.get("a") or {}).get("staff", -1)
    if staff is not None and staff >= 0:
        parts.append(f"staff {staff + 1}")
    parts.append(f"system {c['system'] + 1}")
    return ", ".join(parts)


def element(d: dict) -> str:
    """``note n123 (staff 2, m. 4, beat 1.5)``."""
    if not d:
        return "?"
    text = f"{d.get('kind', '?')}" + (f" `{d['id']}`" if d.get("id") else "")
    extra = []
    if d.get("part") is not None:
        extra.append(f"part {d['part'] + 1}")
    if d.get("staff", -1) >= 0:
        extra.append(f"staff {d['staff'] + 1}")
    if d.get("measure", -1) >= 0 and not d.get("near"):
        extra.append(f"m. {d['measure'] + 1}")
    if d.get("beat") is not None:
        extra.append(f"beat {d['beat']:g}")
    return text + (f" ({', '.join(extra)})" if extra else "")


def describe(c: dict) -> str:
    a, b = c["pair"].split("/")
    return f"{where(c)}: {a} of {element(c.get('a'))} x {b} of {element(c.get('b'))}, {c['area']:.2f} sp²"


def where_to_look(files: list[dict], notemus: dict) -> list[dict]:
    """The largest exact collisions of flutter_notemus, per pair, with the
    region of the system to crop for the report."""
    names = {f["id"]: f["name"] for f in files}
    by_pair: dict[str, list] = defaultdict(list)
    for fid, rec in notemus.items():
        if not rec or rec.get("status") != "ok":
            continue
        for c in (rec.get("collisions") or {}).get("exact") or []:
            by_pair[c["pair"]].append((fid, c))
    spots = []
    for a, b in metrics.PAIRS:
        pair = f"{a}/{b}"
        per_file: Counter = Counter()
        rank = 0
        for fid, c in sorted(by_pair.get(pair, []), key=lambda t: (-t[1]["area"], t[0])):
            if per_file[fid] >= WHERE_PER_FILE:
                continue
            per_file[fid] += 1
            rank += 1
            spots.append(
                {
                    "pair": pair,
                    "rank": rank,
                    "file": fid,
                    "name": names.get(fid, fid),
                    **{k: c.get(k) for k in ("system", "measure", "beat", "a", "b", "area", "x", "y", "boxA", "boxB")},
                    "cropRect": _crop_rect(notemus[fid], c),
                    "crop": f"crops/{a}-{b}/{rank:02d}.png",
                }
            )
            if rank == WHERE_TOP:
                break
    return spots


def _crop_rect(rec: dict, c: dict) -> list[float]:
    """The system around a collision: its staves plus room above and below,
    32 staff spaces wide around the overlap."""
    rows = [r for r in rec.get("staffRects") or [] if r[0] == c["system"]]
    boxes = [c["boxA"], c["boxB"]]
    top = min([r[3] for r in rows] + [b[1] for b in boxes]) - 4.0
    bottom = max([r[5] for r in rows] + [b[3] for b in boxes]) + 4.0
    if bottom - top > 70.0:
        top, bottom = c["y"] - 35.0, c["y"] + 35.0
    width = (rec.get("geometry") or {}).get("width") or (c["x"] + 16.0)
    left = max(0.0, min(c["x"] - 16.0, width - 32.0))
    return [round(left, 2), round(top, 2), round(min(width, left + 32.0), 2), round(bottom, 2)]


def write(
    out_dir: Path, manifest: dict, files: list[dict], notemus: dict, verovio: dict, run: dict, spots: list[dict] | None = None
) -> dict:
    out_dir.mkdir(parents=True, exist_ok=True)
    records = []
    for f in files:
        n, v = notemus.get(f["id"]), verovio.get(f["id"])
        rec = {
            "id": f["id"],
            "name": f["name"],
            "source": f["source"],
            "notemus": _engine_summary(n),
            "verovio": _engine_summary(v),
        }
        if n and v and n.get("reading") and v.get("reading"):
            rec["fidelity"] = metrics.fidelity(n["reading"], v["reading"])
        records.append(rec)

    summary = summarise(records, run)
    report = {
        "run": run,
        "summary": summary,
        "sources": manifest["sources"],
        "whereToLook": spots or [],
        "files": records,
    }
    (out_dir / "report.json").write_text(json.dumps(report, indent=1, ensure_ascii=False))
    (out_dir / "summary.md").write_text(markdown(report))
    return report


def summarise(records: list[dict], run: dict) -> dict:
    s: dict = {}
    for engine in ("notemus", "verovio"):
        statuses = Counter(r[engine]["status"] for r in records)
        s[f"{engine}Status"] = dict(statuses)

    both = [r for r in records if r["notemus"]["status"] == "ok" and r["verovio"]["status"] == "ok"]
    s["bothOk"] = len(both)

    fid = [r for r in records if "fidelity" in r]
    s["fidelity"] = {
        "files": len(fid),
        "meanAgreement": round(sum(r["fidelity"]["agreement"] for r in fid) / len(fid), 4) if fid else None,
        "perfectFiles": sum(1 for r in fid if r["fidelity"]["agreement"] == 1.0),
        "measureCountEqual": sum(1 for r in fid if r["fidelity"]["measures"][0] == r["fidelity"]["measures"][1]),
        "notes": [sum(r["fidelity"]["notes"][0] for r in fid), sum(r["fidelity"]["notes"][1] for r in fid)],
        "rests": [sum(r["fidelity"]["rests"][0] for r in fid), sum(r["fidelity"]["rests"][1] for r in fid)],
        "graces": [sum(r["fidelity"]["graces"][0] for r in fid), sum(r["fidelity"]["graces"][1] for r in fid)],
        "measures": [sum(r["fidelity"]["measures"][0] for r in fid), sum(r["fidelity"]["measures"][1] for r in fid)],
    }

    for engine in ("notemus", "verovio"):
        s[f"{engine}Collisions"] = {}
        for method in METHODS:
            ink = [
                r
                for r in both
                if method in (r["notemus"].get("collisions") or {}) and method in (r["verovio"].get("collisions") or {})
            ]
            if not ink:
                continue
            cols = [r[engine]["collisions"][method] for r in ink]
            total = sum(c["total"] for c in cols)
            systems = sum(r[engine]["systems"] or 0 for r in ink)
            with_any = sum(c["systemsWithAny"] for c in cols)
            pairs: Counter = Counter()
            layers: Counter = Counter()
            for c in cols:
                pairs.update(c["byPair"])
                layers.update(c.get("byLayer") or {})
            s[f"{engine}Collisions"][method] = {
                "files": len(ink),
                "total": total,
                "systems": systems,
                "perSystem": round(total / systems, 3) if systems else None,
                "systemsWithAny": with_any,
                "systemsWithAnyPct": round(100.0 * with_any / systems, 1) if systems else None,
                "filesWithNone": sum(1 for c in cols if c["total"] == 0),
                "crossStaff": sum(c.get("crossStaff") or 0 for c in cols),
                "byPair": dict(pairs.most_common()),
                "byLayer": dict(layers.most_common()),
            }
        sp = [r[engine]["spacing"] for r in both if r[engine].get("spacing")]
        s[f"{engine}Spacing"] = {
            "files": len(sp),
            "rhoMedian": _q([x["rhoMedian"] for x in sp], 0.5),
            "rhoP10": _q([x["rhoMedian"] for x in sp], 0.1),
            "cvMedian": _q([x["cvMedian"] for x in sp], 0.5),
            "nonPositive": sum(x["nonPositive"] for x in sp),
            "pairs": sum(x["pairs"] for x in sp),
        }
        speed = [r[engine]["layoutMsPerMeasure"] for r in records if r[engine].get("layoutMsPerMeasure")]
        both_speed = [
            r[engine].get("parseLayoutMsPerMeasure") or r[engine].get("layoutMsPerMeasure")
            for r in records
            if r[engine].get("layoutMsPerMeasure")
        ]
        s[f"{engine}Speed"] = {
            "files": len(speed),
            "msPerMeasureMedian": _q(speed, 0.5),
            "msPerMeasureP90": _q(speed, 0.9),
            "parseLayoutMsPerMeasureMedian": _q(both_speed, 0.5),
            "parseLayoutMsPerMeasureP90": _q(both_speed, 0.9),
        }
    stages: Counter = Counter()
    for r in records:
        stages.update(r["notemus"].get("layoutStagesMs") or {})
    s["notemusLayoutStagesMs"] = {k: round(v, 1) for k, v in stages.items()}
    s["notemusRecordMs"] = round(sum(r["notemus"].get("recordMs") or 0 for r in records), 1)
    ratios = [
        r["notemus"]["systems"] / r["verovio"]["systems"]
        for r in both
        if r["notemus"].get("systems") and r["verovio"].get("systems")
    ]
    s["systems"] = {
        "files": len(ratios),
        "notemus": sum(r["notemus"]["systems"] or 0 for r in both),
        "verovio": sum(r["verovio"]["systems"] or 0 for r in both),
        "ratioMedian": _q(ratios, 0.5),
        "ratioP90": _q(ratios, 0.9),
        "widthMedian": _q([r["notemus"].get("widthSp") for r in both if r["notemus"].get("widthSp")], 0.5),
        "overflowFiles": sum(
            1 for r in both if (r["notemus"].get("widthSp") or 0) > run["pageWidthSp"] * 1.02
        ),
    }
    heights = [
        r
        for r in both
        if r["notemus"].get("musicHeightSp") is not None and r["verovio"].get("musicHeightSp") is not None
    ]
    s["vertical"] = {
        "files": len(heights),
        "notemusPages": sum(r["notemus"].get("pagesA4") or 0 for r in both),
        "notemusHeightSp": round(sum(r["notemus"]["musicHeightSp"] for r in heights), 1),
        "verovioHeightSp": round(sum(r["verovio"]["musicHeightSp"] for r in heights), 1),
        "heightRatioMedian": _q(
            [
                r["notemus"]["musicHeightSp"] / r["verovio"]["musicHeightSp"]
                for r in heights
                if r["verovio"]["musicHeightSp"] > 0
            ],
            0.5,
        ),
    }
    return s


def _name(r: dict) -> str:
    return f"`{r['name']}`"


def worst_lists(records: list[dict], run: dict) -> dict[str, list[tuple[str, str]]]:
    both = [r for r in records if r["notemus"]["status"] == "ok" and r["verovio"]["status"] == "ok"]
    w: dict[str, list[tuple[str, str]]] = {}
    failed = [r for r in records if r["notemus"]["status"] != "ok"]
    w["Robustness: files flutter_notemus could not engrave"] = [
        (_name(r), f"{r['notemus']['status']}: {r['notemus'].get('error', '')[:140]}") for r in failed[:WORST * 2]
    ]
    fid = sorted(
        (r for r in records if "fidelity" in r),
        key=lambda r: (r["fidelity"]["agreement"], -r["fidelity"]["badMeasures"]),
    )
    w["Reading fidelity: lowest pitch/duration agreement with Verovio"] = [
        (
            _name(r),
            f"agreement {r['fidelity']['agreement']:.3f}; {r['fidelity']['badMeasures']} measures differ; measures {r['fidelity']['measures'][0]} vs "
            f"{r['fidelity']['measures'][1]}; notes {r['fidelity']['notes'][0]} vs {r['fidelity']['notes'][1]}; "
            f"first bad: {json.dumps(r['fidelity']['firstBad'][:1], ensure_ascii=False)[:160]}",
        )
        for r in fid[:WORST]
        if r["fidelity"]["agreement"] < 1.0 or r["fidelity"]["badMeasures"]
    ]
    method = next(
        (m for m in METHODS if any(m in (r["notemus"].get("collisions") or {}) for r in both)),
        None,
    )
    ink = [
        r
        for r in both
        if method
        and method in (r["notemus"].get("collisions") or {})
        and method in (r["verovio"].get("collisions") or {})
    ]

    def per_system(r, engine):
        return r[engine]["collisions"][method]["perSystem"]

    ink.sort(key=lambda r: -(per_system(r, "notemus") - per_system(r, "verovio")))
    rows = []
    for r in ink[:WORST]:
        c = r["notemus"]["collisions"][method]
        detail = (
            f"{c['perSystem']:.1f}/system vs {per_system(r, 'verovio'):.1f}; "
            f"top pairs: {', '.join(f'{k} {v}' for k, v in list(c['byPair'].items())[:3])}"
        )
        if method == "exact":
            detail += "".join(f"\n  - {describe(x)}" for x in c["sample"][:3])
        rows.append((_name(r), detail))
    w[f"Collisions ({method}): most per system (flutter_notemus minus Verovio), largest overlaps"] = rows
    sp = [r for r in both if (r["notemus"].get("spacing") or {}).get("rhoMedian") is not None]
    sp.sort(key=lambda r: r["notemus"]["spacing"]["rhoMedian"])
    w["Spacing: weakest duration/space correlation"] = [
        (
            _name(r),
            f"rho {r['notemus']['spacing']['rhoMedian']:.2f} vs Verovio "
            f"{_fmt((r['verovio'].get('spacing') or {}).get('rhoMedian'))}; "
            f"non-positive gaps {r['notemus']['spacing']['nonPositive']}",
        )
        for r in sp[:WORST]
    ]
    sysr = [r for r in both if r["notemus"].get("systems") and r["verovio"].get("systems")]
    sysr.sort(key=lambda r: -(r["notemus"]["systems"] / r["verovio"]["systems"]))
    w["System count: most systems relative to Verovio (same page width)"] = [
        (
            _name(r),
            f"{r['notemus']['systems']} vs {r['verovio']['systems']} systems; content width "
            f"{r['notemus'].get('widthSp')} sp for a {run['pageWidthSp']} sp page",
        )
        for r in sysr[:WORST]
    ]
    speed = [r for r in records if r["notemus"].get("layoutMsPerMeasure")]
    speed.sort(key=lambda r: -r["notemus"]["layoutMsPerMeasure"])
    w["Speed: slowest layout per measure"] = [
        (
            _name(r),
            f"{r['notemus']['layoutMsPerMeasure']:.1f} ms/measure ({r['notemus']['measures']} measures) vs Verovio "
            f"{_fmt(r['verovio'].get('layoutMsPerMeasure'))}",
        )
        for r in speed[:WORST]
    ]
    return w


def markdown(report: dict) -> str:
    run, s, records = report["run"], report["summary"], report["files"]
    n_files = len(records)
    ns, vs = s["notemusStatus"], s["verovioStatus"]
    nc_all, vc_all = s["notemusCollisions"], s["verovioCollisions"]
    methods = [m for m in METHODS if m in nc_all and m in vc_all]
    nsp, vsp = s["notemusSpacing"], s["verovioSpacing"]
    nspd, vspd = s["notemusSpeed"], s["verovioSpeed"]
    f = s["fidelity"]
    lines = [
        "# Engraving benchmark: flutter_notemus vs Verovio",
        "",
        f"Run {run['date']} on `{run['commit']}`, {run['mode']} corpus ({n_files} files), "
        f"{run['pixelsPerSpace']:g} px per staff space, page width {run['pageWidthSp']} staff spaces, "
        f"Verovio {next((r['verovio'].get('version') for r in records if r['verovio'].get('version')), '?')}.",
        "",
        "## Headline",
        "",
        "| Metric | flutter_notemus | Verovio |",
        "|---|---:|---:|",
        f"| Files engraved without error | {ns.get('ok', 0)}/{n_files} ({_pct(ns.get('ok', 0), n_files)}) | "
        f"{vs.get('ok', 0)}/{n_files} ({_pct(vs.get('ok', 0), n_files)}) |",
        f"| Note agreement with the other engine's reading (pitch + written duration) | "
        f"{_fmt(f['meanAgreement'], 4)} mean over {f['files']} files | reference |",
        f"| Files read identically (every note) | {f['perfectFiles']}/{f['files']} | reference |",
        f"| Same measure count | {f['measureCountEqual']}/{f['files']} | reference |",
        *[
            row
            for m in methods
            for row in (
                f"| Collisions per system ({METHOD_TITLES[m]}) | {_fmt(nc_all[m]['perSystem'])} | "
                f"{_fmt(vc_all[m]['perSystem'])} |",
                f"| Systems with at least one collision ({m}) | {_fmt(nc_all[m]['systemsWithAnyPct'], 1)}% | "
                f"{_fmt(vc_all[m]['systemsWithAnyPct'], 1)}% |",
                f"| Files with no collision ({m}) | {nc_all[m]['filesWithNone']}/{nc_all[m]['files']} | "
                f"{vc_all[m]['filesWithNone']}/{vc_all[m]['files']} |",
                f"| Collisions between elements of two different staves ({m}) | "
                f"{nc_all[m].get('crossStaff', 'n/a')} | {vc_all[m].get('crossStaff', 'n/a')} |",
            )
        ],
        f"| Spacing: duration/space rank correlation (median file) | {_fmt(nsp['rhoMedian'])} | {_fmt(vsp['rhoMedian'])} |",
        f"| Spacing: same duration, unequal space (median CV) | {_fmt(nsp['cvMedian'], 3)} | {_fmt(vsp['cvMedian'], 3)} |",
        f"| Onset columns at or left of the previous one | {nsp['nonPositive']} of {nsp['pairs']} | {vsp['nonPositive']} of {vsp['pairs']} |",
        f"| Systems, same page width (total) | {s['systems']['notemus']} | {s['systems']['verovio']} |",
        f"| Files whose music is wider than the page (> 102%) | {s['systems']['overflowFiles']} "
        f"(median width {_fmt(s['systems'].get('widthMedian'), 1)} sp) | n/a |",
        f"| Pages at the same page format (A4-equivalent, {run.get('pageHeightSp', '?')} sp tall; "
        f"vertical spacing {run.get('verticalSpacing', 'fixed')}) | {s.get('vertical', {}).get('notemusPages', '?')} | n/a |",
        f"| Music height, first top line to last bottom line (total sp, {s.get('vertical', {}).get('files', 0)} files) | "
        f"{_fmt(s.get('vertical', {}).get('notemusHeightSp'), 1)} | {_fmt(s.get('vertical', {}).get('verovioHeightSp'), 1)} |",
        f"| Layout time per measure, median (p90) | {_fmt(nspd['msPerMeasureMedian'])} ms ({_fmt(nspd['msPerMeasureP90'])}) | "
        "see next row |",
        f"| Parse + layout time per measure, median (p90) | {_fmt(nspd.get('parseLayoutMsPerMeasureMedian'))} ms "
        f"({_fmt(nspd.get('parseLayoutMsPerMeasureP90'))}) | "
        f"{_fmt(vspd['msPerMeasureMedian'])} ms ({_fmt(vspd['msPerMeasureP90'])}) |",
        "",
        "Collisions, spacing and system counts are computed over the "
        f"{s['bothOk']} files both engines engraved. Reading fidelity uses every file both engines could read.",
        "",
        "## Robustness",
        "",
        "| Outcome | flutter_notemus | Verovio |",
        "|---|---:|---:|",
    ]
    for status in sorted(set(ns) | set(vs)):
        lines.append(f"| {status} | {ns.get(status, 0)} | {vs.get(status, 0)} |")
    lines += [
        "",
        "## Reading fidelity",
        "",
        "| Count (files both read) | flutter_notemus | Verovio |",
        "|---|---:|---:|",
        f"| Measures | {f['measures'][0]} | {f['measures'][1]} |",
        f"| Notes | {f['notes'][0]} | {f['notes'][1]} |",
        f"| Rests | {f['rests'][0]} | {f['rests'][1]} |",
        f"| Grace notes | {f['graces'][0]} | {f['graces'][1]} |",
        "",
    ]
    if methods:
        head = " | ".join(f"notemus {m} | Verovio {m}" for m in methods)
        rule = "|".join("---:|---:" for _ in methods)
        lines += [
            "## Collisions by category",
            "",
            "Each collision counts once for each of its two categories.",
            "",
            f"| Category | {head} |",
            f"|---|{rule}|",
        ]
        first = methods[0]
        for layer in sorted(raster.LAYERS, key=lambda x: -nc_all[first]["byLayer"].get(x, 0)):
            cells = " | ".join(
                f"{nc_all[m]['byLayer'].get(layer, 0)} | {vc_all[m]['byLayer'].get(layer, 0)}" for m in methods
            )
            lines.append(f"| {layer} | {cells} |")
        lines += [
            "",
            "## Collisions by category pair",
            "",
            f"| Pair | {head} |",
            f"|---|{rule}|",
        ]
        pairs = sorted(
            {p for m in methods for p in (*nc_all[m]["byPair"], *vc_all[m]["byPair"])},
            key=lambda p: -nc_all[first]["byPair"].get(p, 0),
        )
        for p in pairs:
            cells = " | ".join(f"{nc_all[m]['byPair'].get(p, 0)} | {vc_all[m]['byPair'].get(p, 0)}" for m in methods)
            lines.append(f"| {p} | {cells} |")
    stages = s.get("notemusLayoutStagesMs") or {}
    total = sum(stages.values())
    if total:
        lines += [
            "",
            "## Where flutter_notemus' layout time goes",
            "",
            "Sum over every file, from `GrandStaffPainter.layoutTimings`. The display-list recording "
            f"that every measurement reads took {s.get('notemusRecordMs', 0) / 1000:.1f} s in all.",
            "",
            "| Stage | Time (s) | Share |",
            "|---|---:|---:|",
        ]
        for stage, ms in sorted(stages.items(), key=lambda kv: -kv[1]):
            lines.append(f"| {stage} | {ms / 1000:.1f} | {_pct(ms, total)} |")
    spots = report.get("whereToLook") or []
    if spots:
        lines += [
            "",
            "## Where to look",
            "",
            f"The largest exact overlaps of flutter_notemus, up to {WHERE_TOP} per pair and {WHERE_PER_FILE} per file, "
            "largest first. Measures are 1-based indices from the first measure of the file (pickups count), "
            "beats are quarter notes from the barline plus one. In each picture (system region, "
            f"{CROP_PIXELS_PER_SPACE} px per staff space) the first element is outlined in red, the second in blue. "
            "`near` locations come from the closest note, for elements that span several beats.",
        ]
        by_pair: dict[str, list] = defaultdict(list)
        for spot in spots:
            by_pair[spot["pair"]].append(spot)
        for pair, rows in sorted(by_pair.items(), key=lambda kv: -nc_all.get("exact", {}).get("byPair", {}).get(kv[0], 0)):
            lines += ["", f"### {pair} ({nc_all.get('exact', {}).get('byPair', {}).get(pair, 0)} in all)", ""]
            for spot in rows:
                pic = f" [picture]({spot['crop']})" if spot.get("crop") else ""
                lines.append(f"{spot['rank']}. {_name(spot)}, {describe(spot)}.{pic}")
    lines += ["", "## Worst offenders", ""]
    for title, rows in worst_lists(records, run).items():
        lines += [f"### {title}", ""]
        if not rows:
            lines += ["None.", ""]
            continue
        for name, detail in rows:
            lines.append(f"- {name}: {detail}")
        lines.append("")
    lines += ["## Corpus", ""]
    for key, src in report["sources"].items():
        count = sum(1 for r in records if r["source"] == key)
        lines.append(
            f"- **{src['title']}**: {count} files, `{src['repo']}` at `{src['commit'][:12]}`, "
            f"licence {src['license']} ({src['license_url']}). {src['license_note']}"
        )
    lines += [
        "",
        f"Timings: Verovio phase {run['verovioSeconds']} s, flutter_notemus phase {run['notemusSeconds']} s "
        f"({run['shards']} parallel `flutter test` processes, {run['jobs']} jobs).",
        "",
    ]
    return "\n".join(lines)


if __name__ == "__main__":
    import sys

    path = Path(sys.argv[1])
    data = json.loads((path / "report.json").read_text())
    (path / "summary.md").write_text(markdown(data))
