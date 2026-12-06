"""Load MEI or Humdrum files in Verovio and report the ones it cannot render
cleanly.

    python3 -m venv .venv && .venv/bin/pip install verovio==6.4.1
    .venv/bin/python tool/verovio_check.py <dir-with-.mei-or-.krn-files>

Verovio (LGPL) is used only as an external tool, through its pinned pip
package, to check MeiExporter's and KernExporter's output (the Humdrum files
go through Verovio's own Humdrum reader): every file must load, lay out and
render every page to SVG without an error in Verovio's log. Warnings are
counted and listed by message, since many of them are about the music itself
(an overfull bar, say) and not about the encoding.

Exit status 1 when any file fails.
"""

import collections
import json
import os
import pathlib
import re
import subprocess
import sys
import tempfile

import verovio


def check(path: pathlib.Path):
    # Verovio logs to stderr; capture it at the file-descriptor level.
    with tempfile.TemporaryFile(mode="w+b") as capture:
        saved = os.dup(2)
        os.dup2(capture.fileno(), 2)
        try:
            tk = verovio.toolkit()
            tk.setOptions(
                {"breaks": "auto", "pageWidth": 2100, "adjustPageHeight": True}
            )
            ok = tk.loadData(path.read_text(encoding="utf-8"))
            pages = tk.getPageCount() if ok else 0
            svg_ok = ok and pages > 0
            for page in range(1, pages + 1):
                svg_ok = svg_ok and "<svg" in tk.renderToSVG(page)
        finally:
            sys.stderr.flush()
            os.dup2(saved, 2)
            os.close(saved)
        capture.seek(0)
        log = capture.read().decode("utf-8", "replace")
    # The Humdrum reader reports its errors as "Error: ..." lines.
    errors = [
        l
        for l in log.splitlines()
        if l.startswith("[Error]") or l.startswith("Error")
    ]
    warnings = [l for l in log.splitlines() if l.startswith("[Warning]")]
    return svg_ok and not errors, pages, errors, warnings


def check_isolated(path: pathlib.Path):
    """[check] in a child process, so that a crash inside Verovio (it has
    segfaulted on some inputs) fails one file instead of the whole run."""
    child = subprocess.run(
        [sys.executable, __file__, "--one", str(path)],
        capture_output=True,
        text=True,
        timeout=600,
    )
    if child.returncode != 0:
        return False, 0, [f"Verovio crashed (exit {child.returncode})"], []
    good, pages, errors, warnings = json.loads(child.stdout)
    return good, pages, errors, warnings


def main() -> int:
    verovio.enableLog(verovio.LOG_WARNING)
    if sys.argv[1] == "--one":
        print(json.dumps(check(pathlib.Path(sys.argv[2]))))
        return 0
    folder = pathlib.Path(sys.argv[1])
    files = sorted([*folder.glob("*.mei"), *folder.glob("*.krn")])
    failed = []
    warning_kinds = collections.Counter()
    for f in files:
        good, pages, errors, warnings = check_isolated(f)
        for w in warnings:
            # Group by message, without the ids and numbers in it.
            warning_kinds[re.sub(r"'[^']*'|\d+", "#", w)[:110]] += 1
        if not good:
            failed.append((f.name, pages, errors[:3]))
    print(f"Verovio {verovio.toolkit().getVersion()}")
    print(f"files: {len(files)}, rendered without error: {len(files) - len(failed)}")
    for name, pages, errors in failed:
        print(f"FAIL {name} (pages={pages}): {errors}")
    if warning_kinds:
        print("warnings:")
        for kind, count in warning_kinds.most_common(20):
            print(f"  {count:5d}  {kind}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
