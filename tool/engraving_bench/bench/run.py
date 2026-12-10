"""Engraving benchmark driver: flutter_notemus against Verovio.

    python -m bench.run [--fast] [--method exact|raster|both] [--limit N] [--jobs K] [--shards S]

Run from ``tool/engraving_bench``. See README.md.
"""

from __future__ import annotations

import argparse
import concurrent.futures as cf
import json
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from pathlib import Path

from . import corpus, report, worker

HERE = Path(__file__).resolve().parent.parent
REPO = HERE.parent.parent
RUNNER = "tool/engraving_bench/notemus_runner_test.dart"
# Vertical spacing the notemus side is laid out with: "adaptive" (the
# library's default) or "fixed" (`VerticalSpacing.fixed()`, the fixed gaps
# used before), set by --vertical.
VERTICAL = "adaptive"
TEXT_FONT_CANDIDATES = (
    "/usr/share/fonts/truetype/dejavu/DejaVuSerif.ttf",
    "/usr/share/fonts/dejavu/DejaVuSerif.ttf",
    "/Library/Fonts/DejaVuSerif.ttf",
)


def log(message: str) -> None:
    print(f"[bench {time.strftime('%H:%M:%S')}] {message}", flush=True)


def text_font(explicit: str | None) -> str:
    for path in (explicit, *TEXT_FONT_CANDIDATES):
        if path and Path(path).exists():
            return path
    sys.exit("No DejaVu Serif found; pass --text-font (both engines must share one text face).")


# --------------------------------------------------------------------------
# Verovio
# --------------------------------------------------------------------------


def verovio_phase(files, work: Path, jobs: int, timeout: float, methods: tuple[str, ...], font: str) -> dict:
    out_dir = work / "verovio"
    out_dir.mkdir(parents=True, exist_ok=True)

    def one(entry):
        entry_path = out_dir / f"{entry['id']}.in.json"
        out_path = out_dir / f"{entry['id']}.json"
        entry_path.write_text(json.dumps({**entry, "methods": list(methods), "textFont": font}))
        try:
            proc = subprocess.run(
                [sys.executable, "-m", "bench.worker", "verovio", str(entry_path), str(out_path)],
                cwd=HERE,
                capture_output=True,
                text=True,
                timeout=timeout,
            )
            if proc.returncode != 0 or not out_path.exists():
                tail = (proc.stderr or proc.stdout).strip().splitlines()[-1:] or ["?"]
                # A Python traceback is a bug in this harness; a signal is Verovio dying.
                status = "harness_error" if proc.returncode > 0 else "crash"
                return {"id": entry["id"], "status": status, "error": tail[0][:300]}
            return json.loads(out_path.read_text())
        except subprocess.TimeoutExpired:
            return {"id": entry["id"], "status": "timeout"}
        finally:
            entry_path.unlink(missing_ok=True)

    results = {}
    with cf.ThreadPoolExecutor(jobs) as pool:
        for n, result in enumerate(pool.map(one, files), 1):
            results[result["id"]] = result
            if n % 25 == 0 or n == len(files):
                log(f"verovio {n}/{len(files)}")
    return results


# --------------------------------------------------------------------------
# flutter_notemus
# --------------------------------------------------------------------------


def _flutter() -> str:
    found = shutil.which("flutter")
    if found:
        return found
    local = Path.home() / ".local" / "flutter" / "bin" / "flutter"
    if local.exists():
        return str(local)
    sys.exit("flutter not found on PATH")


def _read_lines(path: Path, offset: int) -> tuple[list[dict], int]:
    if not path.exists():
        return [], offset
    with path.open("rb") as fh:
        fh.seek(offset)
        chunk = fh.read()
    end = chunk.rfind(b"\n")
    if end < 0:
        return [], offset
    lines = [json.loads(l) for l in chunk[: end + 1].splitlines() if l.strip()]
    return lines, offset + end + 1


def notemus_shard(shard_no, files, work: Path, timeout: float, methods: tuple[str, ...], font: str, analyse, keep, crops=False):
    """Run one shard of files through ``flutter test``, restarting after a hang or crash.

    With ``crops`` the files carry ``crops`` lists and the runner paints them
    instead of benchmarking."""
    shard_dir = work / "notemus" / (f"crops{shard_no}" if crops else f"shard{shard_no}")
    masks = shard_dir / "masks"
    items = shard_dir / "items"
    masks.mkdir(parents=True, exist_ok=True)
    items.mkdir(parents=True, exist_ok=True)
    method = "both" if len(methods) == 2 else methods[0] if methods else "none"
    remaining = list(files)
    results = {}
    futures = []
    attempt = 0
    while remaining:
        attempt += 1
        out = shard_dir / f"out{attempt}.jsonl"
        out.unlink(missing_ok=True)  # the runner appends; never read a previous run's lines
        config = shard_dir / f"config{attempt}.json"
        config.write_text(
            json.dumps(
                {
                    "mode": "crops" if crops else "bench",
                    "files": [
                        {"id": f["id"], "path": f["local"], **({"crops": f["crops"]} if crops else {})}
                        for f in remaining
                    ],
                    "out": str(out),
                    "method": method,
                    "masksDir": str(masks) if "raster" in methods else None,
                    "itemsDir": str(items) if "exact" in methods else None,
                    "cropPixelsPerSpace": report.CROP_PIXELS_PER_SPACE,
                    "staffSpace": 10.0,
                    "pageWidthSp": worker.PAGE_WIDTH_SP,
                    "pixelsPerSpace": worker.PIXELS_PER_SPACE,
                    "textFont": font,
                    "maxBandPx": 4096,
                    "verticalSpacing": VERTICAL,
                    "pageHeightSp": worker.PAGE_HEIGHT_SP,
                }
            )
        )
        log_file = (shard_dir / f"flutter{attempt}.log").open("w")
        proc = subprocess.Popen(
            [_flutter(), "test", "--no-pub", RUNNER, f"--dart-define=BENCH_CONFIG={config}", "-r", "expanded"],
            cwd=REPO,
            stdout=log_file,
            stderr=subprocess.STDOUT,
            start_new_session=True,
        )
        offset = 0
        current = None
        started = time.monotonic()
        boot_deadline = started + 600  # compiling the runner can be slow on a cold cache
        progressed = False
        while True:
            exited = proc.poll() is not None
            lines, offset = _read_lines(out, offset)
            for line in lines:
                if line["event"] == "start":
                    current = (line["id"], time.monotonic())
                else:
                    current = None
                    progressed = True
                    results[line["id"]] = None
                    futures.append(analyse(line, keep))
                    remaining = [f for f in remaining if f["id"] != line["id"]]
            if exited:
                break
            now = time.monotonic()
            if current and now - current[1] > timeout:
                os.killpg(proc.pid, signal.SIGKILL)
                proc.wait()
                results[current[0]] = {"id": current[0], "status": "timeout"}
                remaining = [f for f in remaining if f["id"] != current[0]]
                current = None
                progressed = True
                break
            if current is None and not progressed and now > boot_deadline:
                os.killpg(proc.pid, signal.SIGKILL)
                proc.wait()
                break
            time.sleep(0.5)
        log_file.close()
        if current is not None:
            # The process died in the middle of a file.
            results[current[0]] = {"id": current[0], "status": "crash"}
            remaining = [f for f in remaining if f["id"] != current[0]]
            progressed = True
        if remaining and not progressed:
            tail = (shard_dir / f"flutter{attempt}.log").read_text(errors="replace")[-2000:]
            log(f"shard {shard_no}: flutter test made no progress; last output:\n{tail}")
            for f in remaining:
                results[f["id"]] = {"id": f["id"], "status": "harness_error"}
            remaining = []
    for future in futures:
        result = future.result()
        results[result["id"]] = result
    return results


def notemus_phase(files, work: Path, shards: int, jobs: int, timeout: float, methods: tuple[str, ...], font: str, keep: bool):
    ordered = sorted(files, key=lambda f: -f.get("bytes", 0))
    buckets = [ordered[i::shards] for i in range(shards)]
    results = {}
    with cf.ProcessPoolExecutor(max(1, jobs - shards)) as analysis:

        def analyse(line, keep_masks):
            return analysis.submit(worker.analyse_notemus, line, keep_masks)

        with cf.ThreadPoolExecutor(shards) as pool:
            jobs_ = [
                pool.submit(notemus_shard, i, b, work, timeout, methods, font, analyse, keep)
                for i, b in enumerate(buckets)
                if b
            ]
            for job in cf.as_completed(jobs_):
                results.update(job.result())
                log(f"notemus: {len(results)}/{len(files)} files")
    return results


class _Done:
    """A finished future for lines that need no analysis (crop pass)."""

    def __init__(self, value):
        self.value = value

    def result(self):
        return self.value


def crops_phase(spots: list[dict], files: list[dict], work: Path, out_dir: Path, timeout: float, font: str) -> int:
    """Paints the "where to look" pictures with one ``flutter test`` process."""
    by_file: dict[str, list] = {}
    for spot in spots:
        crop_path = out_dir / spot["crop"]
        crop_path.parent.mkdir(parents=True, exist_ok=True)
        by_file.setdefault(spot["file"], []).append(
            {"out": str(crop_path), "rect": spot["cropRect"], "marks": [spot["boxA"], spot["boxB"]]}
        )
    entries = [{**f, "crops": by_file[f["id"]]} for f in files if f["id"] in by_file]
    if not entries:
        return 0
    results = notemus_shard(
        0, entries, work, timeout * 4, (), font, lambda line, keep: _Done(line), False, crops=True
    )
    return sum(r.get("crops", 0) for r in results.values() if r)


# --------------------------------------------------------------------------


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--fast", action="store_true", help="only the fast subset (35 files)")
    parser.add_argument("--limit", type=int, help="only the first N selected files")
    parser.add_argument("--only", help="files whose name contains this text")
    parser.add_argument("--jobs", type=int, default=os.cpu_count() or 2)
    parser.add_argument("--shards", type=int, default=0, help="parallel flutter test processes (default jobs/2, max 4)")
    parser.add_argument("--timeout", type=float, default=180.0, help="per-file timeout, seconds")
    parser.add_argument(
        "--method",
        choices=("exact", "raster", "both"),
        default="exact",
        help="collision method: exact shapes from the display list (default), the old themed-layer "
        "rasters (kept for one release), or both",
    )
    parser.add_argument("--no-ink", action="store_true", help="skip the collision metric (much faster)")
    parser.add_argument("--no-crops", action="store_true", help="skip the 'where to look' pictures")
    parser.add_argument("--work", default=str(HERE / "work"))
    parser.add_argument("--out", help="report directory (default <work>/report)")
    parser.add_argument("--text-font")
    parser.add_argument("--keep", action="store_true", help="keep the notemus item files and ink masks")
    parser.add_argument(
        "--vertical",
        choices=("adaptive", "fixed"),
        default="adaptive",
        help="flutter_notemus' vertical spacing: adaptive (the default) or the fixed gaps used before",
    )
    args = parser.parse_args()
    global VERTICAL
    VERTICAL = args.vertical

    work = Path(args.work).resolve()
    out_dir = Path(args.out).resolve() if args.out else work / "report"
    font = text_font(args.text_font)
    shards = args.shards or max(1, min(4, args.jobs // 2))
    manifest = corpus.load_manifest()
    selected = corpus.select(manifest, args.fast, args.limit, args.only)
    log(f"{len(selected)} files selected ({'fast subset' if args.fast else 'full corpus'})")
    files = corpus.fetch(manifest, selected, work / "corpus")
    log("corpus fetched and verified")

    methods: tuple[str, ...] = () if args.no_ink else ("exact", "raster") if args.method == "both" else (args.method,)

    started = time.time()
    verovio = verovio_phase(files, work, args.jobs, args.timeout, methods, font)
    verovio_seconds = time.time() - started
    started = time.time()
    notemus = notemus_phase(files, work, shards, args.jobs, args.timeout, methods, font, args.keep)
    notemus_seconds = time.time() - started

    spots = report.where_to_look(files, notemus) if "exact" in methods else []
    crops_seconds = 0.0
    if spots and not args.no_crops:
        started = time.time()
        if out_dir.exists():
            shutil.rmtree(out_dir / "crops", ignore_errors=True)
        painted = crops_phase(spots, files, work, out_dir, args.timeout, font)
        crops_seconds = time.time() - started
        log(f"{painted} crops painted")
        for spot in spots:
            if not (out_dir / spot["crop"]).exists():
                spot["crop"] = None
    else:
        for spot in spots:
            spot["crop"] = None

    run_info = {
        "mode": "fast" if args.fast else "full",
        "files": len(files),
        "limit": args.limit,
        "only": args.only,
        "ink": not args.no_ink,
        "methods": list(methods),
        "jobs": args.jobs,
        "shards": shards,
        "timeoutSeconds": args.timeout,
        "verovioSeconds": round(verovio_seconds, 1),
        "notemusSeconds": round(notemus_seconds, 1),
        "cropsSeconds": round(crops_seconds, 1),
        "pixelsPerSpace": worker.PIXELS_PER_SPACE,
        "pageWidthSp": worker.PAGE_WIDTH_SP,
        "pageHeightSp": worker.PAGE_HEIGHT_SP,
        "verticalSpacing": VERTICAL,
        "verovioOptions": worker.VEROVIO_OPTIONS,
        "textFont": Path(font).name,
        "date": time.strftime("%Y-%m-%d"),
        "commit": subprocess.run(
            ["git", "rev-parse", "--short", "HEAD"], cwd=REPO, capture_output=True, text=True
        ).stdout.strip(),
        "python": sys.version.split()[0],
    }
    report.write(out_dir, manifest, files, notemus, verovio, run_info, spots)
    log(f"report written to {out_dir}")


if __name__ == "__main__":
    main()
