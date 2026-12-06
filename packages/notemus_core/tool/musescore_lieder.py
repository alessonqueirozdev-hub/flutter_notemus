#!/usr/bin/env python3
"""Downloads the pinned OpenScore Lieder corpus for tool/musescore_corpus.dart.

    python3 tool/musescore_lieder.py fetch <dir> [--fast] [--bench <dir>]

For every song of tool/musescore_lieder.json it writes, into <dir>,
`<stem>.mscx` (MuseScore 2/3), `<stem>.mscz` (MuseScore 4) and `<stem>.mxl`
(MusicXML of the same revision), all from OpenScore/Lieder at the pinned commit
and checked against their git blob hashes. With --bench it also writes the
engraving bench's MusicXML of the same songs (an older revision, from When in
Rome) into a second directory, for `--mxl <dir>`:

    dart run tool/musescore_corpus.dart <dir>                 # same revision
    dart run tool/musescore_corpus.dart <dir> --mxl <bench>   # bench MusicXML

The scores are CC0 (https://github.com/OpenScore/Lieder/blob/main/LICENSE.txt).
They are never committed: delete <dir> when done.
"""

import hashlib
import json
import os
import sys
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
RAW = "https://raw.githubusercontent.com/{repo}/{commit}/{path}"


def git_blob(data: bytes) -> str:
    return hashlib.sha1(b"blob %d\0" % len(data) + data).hexdigest()


def get(url: str) -> bytes:
    with urllib.request.urlopen(url, timeout=60) as response:
        return response.read()


def main(argv):
    if len(argv) < 3 or argv[1] != "fetch":
        print(__doc__)
        return 64
    out = argv[2]
    fast = "--fast" in argv
    bench_dir = argv[argv.index("--bench") + 1] if "--bench" in argv else None
    manifest = json.load(open(os.path.join(HERE, "musescore_lieder.json")))
    lieder = manifest["sources"]["lieder"]
    os.makedirs(out, exist_ok=True)
    jobs = []
    for entry in manifest["files"]:
        if fast and not entry["fast"]:
            continue
        for ext in ("mscx", "mscz", "mxl"):
            if ext in entry:
                url = RAW.format(
                    repo=lieder["repo"],
                    commit=lieder["commit"],
                    path=urllib.parse.quote(entry[ext]["path"]),
                )
                jobs.append((url, os.path.join(out, f"{entry['stem']}.{ext}"),
                             ("git", entry[ext]["git_blob"])))
        if bench_dir:
            os.makedirs(bench_dir, exist_ok=True)
            bench = json.load(open(os.path.join(
                HERE, manifest["sources"]["bench"]["manifest"])))["sources"]["lieder"]
            url = RAW.format(
                repo=bench["repo"],
                commit=bench["commit"],
                path=urllib.parse.quote(entry["bench_mxl"]["path"]),
            )
            jobs.append((url, os.path.join(bench_dir, f"{entry['stem']}.mxl"),
                         ("sha256", entry["bench_mxl"]["sha256"])))

    def fetch(job):
        url, path, (kind, expected) = job
        if os.path.exists(path):
            return None
        data = get(url)
        actual = git_blob(data) if kind == "git" else hashlib.sha256(data).hexdigest()
        if actual != expected:
            return f"{path}: {kind} mismatch"
        with open(path, "wb") as f:
            f.write(data)
        return None

    with ThreadPoolExecutor(8) as pool:
        errors = [e for e in pool.map(fetch, jobs) if e]
    for e in errors:
        print(e, file=sys.stderr)
    print(f"{len(jobs) - len(errors)} files in {out}")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
