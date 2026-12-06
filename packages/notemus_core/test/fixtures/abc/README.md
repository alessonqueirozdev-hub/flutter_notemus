# ABC fixtures

Public-domain melodies, transcribed for this test suite (CC0-1.0); sources in
[`THIRD_PARTY_LICENSES.md`](../../../../../THIRD_PARTY_LICENSES.md). Each one
is read, written and read again by `test/abc_round_trip_test.dart`, which
expects the same model both times and no warnings.

| File | What it exercises |
| --- | --- |
| `twinkle.abc` | `L:1/4`, tempo, three `w:` lines |
| `ode_to_joy.abc` | tempo text, repeat, dotted rhythm, line breaks |
| `frere_jacques.abc` | two voices on two staves (`%%score [V1 \| V2]`), names, lyrics per voice |
| `amazing_grace.abc` | pickup bar, ties, two verses, melismas (`_`) |
| `drunken_sailor.abc` | Dorian key, chord symbols, first and second endings, fermata |
| `greensleeves.abc` | 6/8, broken rhythm, accidentals to the bar line, pickups |
| `old_hundredth.abc` | four voices on two staves (`%%score {(S A) \| (T B)}`), `X:100` |
| `kitchen_sink.abc` | every decoration, tuplet form, grace note, chord, slur, bar line, inline field |
