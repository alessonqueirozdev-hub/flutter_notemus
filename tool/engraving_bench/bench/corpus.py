"""Corpus manifest: pinned sources, per-file SHA-256, fetch and verify.

``python -m bench.corpus pin``   rebuilds ``corpus/manifest.json`` from the
                                 pinned commits in ``SOURCES`` (needs network).
``python -m bench.corpus fetch`` downloads the files listed in the manifest
                                 into the work directory and checks each hash.

The corpus itself is never committed; only the manifest is.
"""

from __future__ import annotations

import argparse
import concurrent.futures as cf
import hashlib
import json
import os
import sys
import time
import urllib.parse
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent.parent
MANIFEST = HERE / "corpus" / "manifest.json"

SOURCES = {
    "lieder": {
        "title": "OpenScore Lieder Corpus (MusicXML conversion in When in Rome)",
        "repo": "MarkGotham/When-in-Rome",
        "commit": "1c61fe41b8c2910296d7d2bcbf6476c7c1f2fe35",
        "prefix": "Corpus/OpenScore-LiederCorpus/",
        "suffixes": (".mxl",),
        "license": "CC0-1.0",
        "license_note": (
            "The scores are the OpenScore Lieder Corpus, released under CC0 "
            "(https://github.com/OpenScore/Lieder/blob/main/LICENSE.txt). "
            "When in Rome converted them from MuseScore to compressed MusicXML; "
            "its own CC BY-SA 4.0 covers its analyses and code, not the scores, "
            "and a format conversion adds no authorship. The files are "
            "downloaded at run time and never committed."
        ),
        "license_url": "https://github.com/OpenScore/Lieder/blob/main/LICENSE.txt",
    },
    "lilypond": {
        "title": "Unofficial MusicXML test suite (LilyPond)",
        "repo": "lilypond/lilypond",
        "commit": "7fcf8038a1d338a5508bbf2f3ed8e7cabcd50b70",
        "prefix": "input/regression/musicxml/",
        "suffixes": (".xml", ".mxl", ".musicxml"),
        "license": "MIT",
        "license_note": (
            "Reinhold Kainhofer's unofficial MusicXML test suite, distributed "
            "with LilyPond under the MIT license (see "
            "input/regression/musicxml/00-Introduction.itexi, 'License of the "
            "test suite'). Downloaded at run time and never committed."
        ),
        "license_url": (
            "https://github.com/lilypond/lilypond/blob/"
            "7fcf8038a1d338a5508bbf2f3ed8e7cabcd50b70/input/regression/"
            "musicxml/00-Introduction.itexi"
        ),
    },
}

# Considered and left out: the music21 corpus mixes licences per collection
# (several are "free for non-commercial use" or unstated), and When in Rome's
# string quartets come from DCMLab's ABC corpus (CC BY-NC-SA).

# Every Nth Lieder file (sorted by path) and these LilyPond tests form the fast
# subset used on pushes. Chosen to cover piano+voice, lyrics, tuplets, chords,
# grace notes, multi-voice and multi-part writing.
FAST_LIEDER_STRIDE = 20
FAST_LILYPOND = {
    "01a-Pitches-Pitches.xml",
    "03a-Rhythm-Durations.xml",
    "11a-TimeSignatures.xml",
    "13a-KeySignatures.xml",
    "21a-Chord-Basic.xml",
    "22a-Noteheads.xml",
    "23a-Tuplets.xml",
    "24a-GraceNotes.xml",
    "32a-Notations.xml",
    "33a-Spanners.xml",
    "41a-MultiParts-Partorder.xml",
    "43a-PianoStaff.xml",
    "46a-Barlines.xml",
    "61a-Lyrics.xml",
}


def _github(url: str) -> bytes:
    req = urllib.request.Request(url, headers={"User-Agent": "notemus-engraving-bench"})
    token = os.environ.get("GITHUB_TOKEN") or os.environ.get("GH_TOKEN")
    if token and "api.github.com" in url:
        req.add_header("Authorization", f"Bearer {token}")
    for attempt in range(5):
        try:
            with urllib.request.urlopen(req, timeout=60) as resp:
                return resp.read()
        except Exception:  # noqa: BLE001 - retried, then re-raised
            if attempt == 4:
                raise
            time.sleep(2 * (attempt + 1))
    raise AssertionError


def raw_url(source: dict, path: str) -> str:
    return (
        f"https://raw.githubusercontent.com/{source['repo']}/{source['commit']}/"
        + urllib.parse.quote(path)
    )


def file_id(source_key: str, path: str) -> str:
    return f"{source_key}-{hashlib.sha1(path.encode()).hexdigest()[:10]}"


def pin() -> None:
    entries = []
    for key, source in SOURCES.items():
        tree = json.loads(
            _github(
                f"https://api.github.com/repos/{source['repo']}/git/trees/"
                f"{source['commit']}?recursive=1"
            )
        )
        if tree.get("truncated"):
            sys.exit(f"tree of {source['repo']} is truncated")
        paths = sorted(
            e["path"]
            for e in tree["tree"]
            if e["type"] == "blob"
            and e["path"].startswith(source["prefix"])
            and e["path"].endswith(source["suffixes"])
        )
        for index, path in enumerate(paths):
            name = path[len(source["prefix"]) :]
            if key == "lieder":
                fast = index % FAST_LIEDER_STRIDE == 0
                name = name.rsplit("/score.mxl", 1)[0]
            else:
                fast = name in FAST_LILYPOND
            entries.append(
                {"id": file_id(key, path), "source": key, "path": path, "name": name, "fast": fast}
            )

    def digest(entry):
        data = _github(raw_url(SOURCES[entry["source"]], entry["path"]))
        return entry["id"], hashlib.sha256(data).hexdigest(), len(data)

    with cf.ThreadPoolExecutor(16) as pool:
        hashes = {i: (h, n) for i, h, n in pool.map(digest, entries)}
    for entry in entries:
        entry["sha256"], entry["bytes"] = hashes[entry["id"]]
    manifest = {
        "sources": {
            k: {kk: vv for kk, vv in v.items() if kk not in ("suffixes",)} for k, v in SOURCES.items()
        },
        "files": entries,
    }
    MANIFEST.parent.mkdir(parents=True, exist_ok=True)
    MANIFEST.write_text(json.dumps(manifest, indent=1, ensure_ascii=False) + "\n")
    print(f"pinned {len(entries)} files ({sum(e['fast'] for e in entries)} in the fast subset)")


def load_manifest() -> dict:
    return json.loads(MANIFEST.read_text())


def select(manifest: dict, fast: bool, limit: int | None, only: str | None) -> list[dict]:
    files = [f for f in manifest["files"] if (f["fast"] or not fast)]
    if only:
        files = [f for f in files if only in f["name"] or only == f["id"]]
    if limit:
        files = files[:limit]
    return files


def suffix(entry: dict) -> str:
    return Path(entry["path"]).suffix


def fetch(manifest: dict, files: list[dict], corpus_dir: Path) -> list[dict]:
    """Download missing files, verify every hash, return the entries with ``local``."""
    corpus_dir.mkdir(parents=True, exist_ok=True)

    def one(entry):
        local = corpus_dir / f"{entry['id']}{suffix(entry)}"
        if not local.exists() or hashlib.sha256(local.read_bytes()).hexdigest() != entry["sha256"]:
            data = _github(raw_url(manifest["sources"][entry["source"]], entry["path"]))
            if hashlib.sha256(data).hexdigest() != entry["sha256"]:
                raise RuntimeError(f"checksum mismatch for {entry['path']}")
            local.write_bytes(data)
        return {**entry, "local": str(local)}

    with cf.ThreadPoolExecutor(16) as pool:
        return list(pool.map(one, files))


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("command", choices=["pin", "fetch"])
    parser.add_argument("--fast", action="store_true")
    parser.add_argument("--work", default=str(HERE / "work"))
    args = parser.parse_args()
    if args.command == "pin":
        pin()
    else:
        manifest = load_manifest()
        got = fetch(manifest, select(manifest, args.fast, None, None), Path(args.work) / "corpus")
        print(f"{len(got)} files verified in {Path(args.work) / 'corpus'}")


if __name__ == "__main__":
    main()
