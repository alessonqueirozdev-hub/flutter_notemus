"""Aggregate per-file results into ``report.json`` and ``summary.md``."""

from __future__ import annotations

import json
from collections import Counter
from pathlib import Path

from . import metrics

WORST = 10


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
    if "layoutMs" in e:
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
    if e.get("collisions") is not None:
        cols = e["collisions"]
        systems = e.get("systems") or 1
        per_system = Counter(c["system"] for c in cols)
        out["collisions"] = {
            "total": len(cols),
            "perSystem": round(len(cols) / systems, 3),
            "systemsWithAny": len(per_system),
            "byPair": dict(Counter(c["pair"] for c in cols).most_common()),
            "worstSystem": per_system.most_common(1)[0] if per_system else None,
            "sample": sorted(cols, key=lambda c: -c["area"])[:8],
        }
    return out


def write(out_dir: Path, manifest: dict, files: list[dict], notemus: dict, verovio: dict, run: dict) -> dict:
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
    report = {"run": run, "summary": summary, "sources": manifest["sources"], "files": records}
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
        ink = [r for r in both if "collisions" in r[engine]]
        total = sum(r[engine]["collisions"]["total"] for r in ink)
        systems = sum(r[engine]["systems"] or 0 for r in ink)
        with_any = sum(r[engine]["collisions"]["systemsWithAny"] for r in ink)
        pairs: Counter = Counter()
        for r in ink:
            pairs.update(r[engine]["collisions"]["byPair"])
        s[f"{engine}Collisions"] = {
            "files": len(ink),
            "total": total,
            "systems": systems,
            "perSystem": round(total / systems, 3) if systems else None,
            "systemsWithAny": with_any,
            "systemsWithAnyPct": round(100.0 * with_any / systems, 1) if systems else None,
            "filesWithNone": sum(1 for r in ink if r[engine]["collisions"]["total"] == 0),
            "byPair": dict(pairs.most_common()),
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
    ink = [r for r in both if "collisions" in r["notemus"] and "collisions" in r["verovio"]]
    ink.sort(key=lambda r: -(r["notemus"]["collisions"]["perSystem"] - r["verovio"]["collisions"]["perSystem"]))
    w["Collisions: most per system (flutter_notemus minus Verovio)"] = [
        (
            _name(r),
            f"{r['notemus']['collisions']['perSystem']:.1f}/system vs {r['verovio']['collisions']['perSystem']:.1f}; "
            f"top pairs: {', '.join(f'{k} {v}' for k, v in list(r['notemus']['collisions']['byPair'].items())[:3])}",
        )
        for r in ink[:WORST]
    ]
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
    nc, vc = s["notemusCollisions"], s["verovioCollisions"]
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
        f"| Collisions per system | {_fmt(nc['perSystem'])} | {_fmt(vc['perSystem'])} |",
        f"| Systems with at least one collision | {_fmt(nc['systemsWithAnyPct'], 1)}% | {_fmt(vc['systemsWithAnyPct'], 1)}% |",
        f"| Files with no collision | {nc['filesWithNone']}/{nc['files']} | {vc['filesWithNone']}/{vc['files']} |",
        f"| Spacing: duration/space rank correlation (median file) | {_fmt(nsp['rhoMedian'])} | {_fmt(vsp['rhoMedian'])} |",
        f"| Spacing: same duration, unequal space (median CV) | {_fmt(nsp['cvMedian'], 3)} | {_fmt(vsp['cvMedian'], 3)} |",
        f"| Onset columns at or left of the previous one | {nsp['nonPositive']} of {nsp['pairs']} | {vsp['nonPositive']} of {vsp['pairs']} |",
        f"| Systems, same page width (total) | {s['systems']['notemus']} | {s['systems']['verovio']} |",
        f"| Files whose music is wider than the page (> 102%) | {s['systems']['overflowFiles']} "
        f"(median width {_fmt(s['systems'].get('widthMedian'), 1)} sp) | n/a |",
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
        "## Collisions by category pair",
        "",
        "| Pair | flutter_notemus | Verovio |",
        "|---|---:|---:|",
    ]
    pairs = sorted(set(nc["byPair"]) | set(vc["byPair"]), key=lambda p: -nc["byPair"].get(p, 0))
    for p in pairs:
        lines.append(f"| {p} | {nc['byPair'].get(p, 0)} | {vc['byPair'].get(p, 0)} |")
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
