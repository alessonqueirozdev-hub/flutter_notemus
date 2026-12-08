# Fuzz regressions

Minimized inputs that once crashed, hung or exhausted an importer. Each one is
replayed through every entry point of its format by `../regressions_test.dart`,
and pinned down by a focused test in `../importer_hardening_test.dart`.

| File | Found as | Root cause and fix |
| --- | --- | --- |
| `musicxml/sound_tempo_nan.musicxml` | `UnsupportedError` (Infinity or NaN toInt) | `_asInt`/`_asDouble` passed NaN and ±Infinity through; they now return null for non-finite values and beyond ±2^31 |
| `musicxml/alter_nan.musicxml` | `UnsupportedError` in `MidiMapper` | same; `Pitch.midiNumber` also ignores a non-finite alter |
| `musicxml/forward_huge.musicxml` | hang, then 250 M `Space` objects | `<forward>` padding is capped at 64 whole notes, with a warning |
| `musicxml/staves_huge.musicxml` | hang (one pass per declared staff) | `ImportLimits.maxStaves` |
| `musicxml/meter_zero_beat_type.musicxml` | `UnsupportedError` in `MidiMapper` (infinite bar) | meters and tuplet ratios must have both terms in 1..1024; otherwise dropped or read as 1:1, with a warning |
| `musicxml/tuplet_zero_actual.musicxml` | `UnsupportedError` in the exporter | same |
| `musicxml/dots_thousands.musicxml` | time per note grows with the dot count (found by review) | dots clamped to 8; `MusicDuration.absoluteValue` is O(1) |
| `musicxml/double_doctype.musicxml` | `XmlNodeTypeException` | non-format `XmlException`s become `FormatException` |
| `musicxml/no_root_element.musicxml` | `StateError` (found by review) | an XML document without a root element is a `FormatException` |
| `mei/dots_huge.mei` | hang (2^63 iterations) | see `dots` above |
| `mei/meter_zero_unit.mei`, `mei/tuplet_zero_num.mei` | `UnsupportedError` in `MidiMapper` | see meters and tuplets above |
| `mei/staves_300.mei` | time × staff count | `ImportLimits.maxStaves` |
| `json/dots_huge.json` | hang | see `dots` above |
| `json/pitch_string_*.json` | `ArgumentError` from `Pitch.fromString` | converted to `FormatException` |
| `json/meter_zero_denominator.json`, `json/tuplet_zero_ratio.json`, `json/alter_nan_string.json` | `UnsupportedError` in `MidiMapper` | see above |
| `json/tuplets_nested_600.json` | recursion depth (limit) | `ImportLimits.maxNestingDepth` |
| `simplejson/*.simple.json` | `TypeError` (13 distinct unchecked casts) | typed access; wrong types are `FormatException` |
| `gabc/*.gabc` | hang (quadratic regex backtracking) | tokens, text tags and fusions are scanned linearly |
| `mxl/bomb_lying_header.mxl` | 8 MiB inflated from 8 KiB, header claims 100 B | entries are inflated under `maxEntryBytes` and `maxCompressionRatio` |
| `mxl/declared_size_huge.mxl` | — (limit) | refused from the header before inflating |
| `mxl/rootfile_escapes.mxl`, `mxl/encrypted_entry.mxl`, `mxl/corrupt_deflate.mxl` | — (contract) | `FormatException` |
| `lilypond/unterminated_scheme_brace.ly` | hang | the Scheme skipper did not step over a brace inside an unterminated `#(`; it now does, and the expression is a `FormatException` |
| `lilypond/stray_fingering.ly`, `lilypond/chord_fingering_at_end.ly` | `RangeError` | a fingering with no note read past the end of the input; the position is no longer moved twice |
| `lilypond/long_note_many_bars.ly`, `lilypond/tuplet_stretches_note.ly`, `lilypond/trill_on_huge_note.ly` | amplification (thousands of bars or MIDI events from a few bytes) | a note or rest longer than 16 whole notes is a `FormatException`; bars are bounded by the input length; tuplet terms must lie in 1..1024 |
| `lilypond/repeat_unfold_chord_names.ly`, `lilypond/unfold_doubles_round_trip.ly` | hang, amplification | every step of the walk (and every note a trill will play) counts against a budget of a few events per input character |

Add a new one by copying the minimized input written by `tool/fuzz.dart`
into the folder of its format (the extension picks the targets).
