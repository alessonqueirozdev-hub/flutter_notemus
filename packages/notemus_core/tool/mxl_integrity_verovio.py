"""Verovio's reading of note onsets, for tool/mxl_integrity.dart.

    python3 -m venv .venv && .venv/bin/pip install verovio==6.4.1 lxml
    .venv/bin/python tool/mxl_integrity_verovio.py <corpus-dir> <out-dir>

For every MusicXML file (`.xml`, `.musicxml`, `.mxl`) in <corpus-dir> this
writes `<out-dir>/<stem>.json`:

    {"measures": [{"n": "1", "notes": [[onset, midi], ...]}, ...]}

one entry per `<measure>` of Verovio's MEI, in document order, where `onset`
is the note's start in quarter notes from the start of ITS measure (taken from
Verovio's timemap: the note's `qstamp` minus the measure's) and `midi` is the
MIDI key Verovio plays for it (key signature and accidentals applied; a
transposing part sounds transposed). Grace notes are left out. Files Verovio cannot load get `{"error": ...}`.

Verovio (LGPL) is used only as an external program through its pinned pip
package, as a second reader of the same files; no Verovio code is copied.
Each file is read in a child process, so a crash in Verovio costs one file.
"""

import base64
import json
import multiprocessing
import pathlib
import sys

MEI = "{http://www.music-encoding.org/ns/mei}"
XML_ID = "{http://www.w3.org/XML/1998/namespace}id"
def read(path: pathlib.Path) -> dict:
    import verovio
    from lxml import etree

    verovio.enableLog(verovio.LOG_OFF)
    tk = verovio.toolkit()
    tk.setOptions({"breaks": "none"})
    data = path.read_bytes()
    if path.suffix == ".mxl":
        ok = tk.loadZipDataBase64(base64.b64encode(data).decode("ascii"))
    else:
        ok = tk.loadData(data.decode("utf-8", errors="replace"))
    if not ok:
        return {"error": "verovio could not load the file"}
    onsets = {}
    measure_start = {}
    for event in tk.renderToTimemap({"includeMeasures": True}):
        q = float(event["qstamp"])
        if "measureOn" in event:
            measure_start[event["measureOn"]] = q
        for note_id in event.get("on", []):
            onsets.setdefault(note_id, q)
    root = etree.fromstring(tk.getMEI().encode("utf-8"))
    measures = []
    for measure in root.iter(MEI + "measure"):
        start = measure_start.get(measure.get(XML_ID))
        notes = []
        for note in measure.iter(MEI + "note"):
            parent = note.getparent()
            grace = note.get("grace") or (
                parent is not None and parent.tag == MEI + "chord" and parent.get("grace")
            )
            if grace:
                continue
            q = onsets.get(note.get(XML_ID))
            midi = tk.getMIDIValuesForElement(note.get(XML_ID)).get("pitch")
            if q is None or start is None or midi is None:
                continue
            notes.append([round(q - start, 4), midi])
        measures.append({"n": measure.get("n"), "notes": notes})
    return {"measures": measures}


def one(args):
    path, out_dir = args
    target = out_dir / (path.stem + ".json")
    if target.exists():
        return
    with multiprocessing.Pool(1) as pool:
        try:
            result = pool.apply_async(read, (path,)).get(timeout=300)
        except Exception as error:  # crash, timeout or Verovio error
            result = {"error": f"{type(error).__name__}: {error}"}
    target.write_text(json.dumps(result))


def main() -> None:
    corpus = pathlib.Path(sys.argv[1])
    out_dir = pathlib.Path(sys.argv[2])
    out_dir.mkdir(parents=True, exist_ok=True)
    files = sorted(
        p for p in corpus.iterdir() if p.suffix in (".xml", ".musicxml", ".mxl")
    )
    jobs = int(sys.argv[3]) if len(sys.argv) > 3 else 3
    # Each job forks one more child per file (see `one`), hence the pool of
    # threads rather than processes here.
    from concurrent.futures import ThreadPoolExecutor

    with ThreadPoolExecutor(jobs) as pool:
        list(pool.map(one, [(p, out_dir) for p in files]))
    print(f"{len(files)} files read into {out_dir}")


if __name__ == "__main__":
    main()
