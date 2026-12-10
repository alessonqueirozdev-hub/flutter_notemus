"""Verovio's reading of note onsets, for tool/mxl_integrity.dart.

    python3 -m venv .venv && .venv/bin/pip install verovio==6.4.1 lxml
    .venv/bin/python tool/mxl_integrity_verovio.py <corpus-dir> <out-dir>

For every MusicXML file (`.xml`, `.musicxml`, `.mxl`) in <corpus-dir> this
writes `<out-dir>/<stem>.json`:

    {"measures": [{"n": "1", "notes": [[onset, midi], ...]}, ...]}

one entry per `<measure>` of Verovio's MEI, in document order, where `onset`
is the note's start in quarter notes from the start of ITS measure and `midi`
is the MIDI key Verovio plays for it (key signature and accidentals applied; a
transposing part sounds transposed). Grace notes are left out.

The onset is SCORE time, walked through Verovio's MEI: each layer in order,
every element advancing by its written `@dur`/`@dots`, scaled by the
`num`/`numbase` of the tuplets around it (inside a tremolo, by `@dur.ppq`,
since its notes are written with the whole tremolo's value). That is
Verovio's reading of the file's voices, chords and tuplets. Its timemap is
performance time instead: it staggers an arpeggiated chord and delays a note
after a grace note, which would count as disagreements about the music.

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
DUR_QUARTERS = {"maxima": 32.0, "long": 16.0, "breve": 8.0}


def written_quarters(el, chord=None):
    dur = el.get("dur") or (chord.get("dur") if chord is not None else None)
    if dur is None:
        return None
    if dur in DUR_QUARTERS:
        base = DUR_QUARTERS[dur]
    elif dur.isdigit() and dur != "0":
        base = 4.0 / float(dur)
    else:
        return None
    dots = int(el.get("dots") or (chord.get("dots") if chord is not None else None) or 0)
    return base * (2.0 - 0.5**dots)


def layer_onsets(layer, per_quarter, out):
    """note id -> onset in quarters from the barline, for one layer."""

    def walk(node, t, scale, tremolo):
        for el in node:
            if not isinstance(el.tag, str) or not el.tag.startswith(MEI):
                continue
            tag = el.tag[len(MEI):]
            if tag in ("note", "rest", "chord", "space", "mRest", "mSpace"):
                if el.get("grace"):
                    continue
                if tag == "note":
                    out[el.get(XML_ID)] = t
                elif tag == "chord":
                    for n in el.iter(MEI + "note"):
                        out[n.get(XML_ID)] = t
                step = None
                if (tremolo or written_quarters(el) is None) and per_quarter and el.get("dur.ppq"):
                    step = float(el.get("dur.ppq")) / per_quarter
                if step is None:
                    step = (written_quarters(el) or 0.0) * scale
                t += step
            elif tag == "tuplet":
                num = float(el.get("num") or 1)
                numbase = float(el.get("numbase") or num)
                t = walk(el, t, scale * numbase / num, tremolo)
            elif tag in ("fTrem", "bTrem"):
                t = walk(el, t, scale, True)
            elif tag in ("beam", "ligature", "graceGrp"):
                t = walk(el, t, scale, tremolo)
        return t

    walk(layer, 0.0, 1.0, False)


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
    # The MIDI values of the notes exist once Verovio has computed the
    # performance; the timemap is the cheapest way to make it do so.
    tk.renderToTimemap()
    root = etree.fromstring(
        tk.getMEI().encode("utf-8"), parser=etree.XMLParser(huge_tree=True)
    )
    ppq = {}
    measures = []
    for el in root.iter(MEI + "staffDef", MEI + "measure"):
        if el.tag == MEI + "staffDef":
            if el.get("ppq") and el.get("n"):
                ppq[el.get("n")] = float(el.get("ppq"))
            continue
        onsets = {}
        for staff in el.iter(MEI + "staff"):
            for layer in staff.iter(MEI + "layer"):
                layer_onsets(layer, ppq.get(staff.get("n") or ""), onsets)
        notes = []
        for note in el.iter(MEI + "note"):
            q = onsets.get(note.get(XML_ID))
            if q is None:
                continue  # a grace note
            midi = tk.getMIDIValuesForElement(note.get(XML_ID)).get("pitch")
            if midi is None:
                continue
            notes.append([round(q, 4), midi])
        measures.append({"n": el.get("n"), "notes": notes})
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
