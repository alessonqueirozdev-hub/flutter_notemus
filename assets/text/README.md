# Text face (Edwin)

The four `Edwin-*.otf` files are the **Edwin** text family by MuseScore
Limited, licensed under the **SIL Open Font License 1.1** (`OFL.txt`, the
`LICENSE.txt` of the source folder, renamed). `FONTLOG.txt` is the font's own
log, kept with it as the OFL asks. The files are unmodified and the Reserved
Font Name "Edwin" is retained.

Source: https://github.com/musescore/MuseScore/tree/c66993b7c9674ad35a05a30b685b04edb3471c07/fonts/edwin
(the last commit touching that folder, Edwin version 0.54).

| File | Bytes | SHA-256 |
| --- | ---: | --- |
| `Edwin-Roman.otf` | 120 408 | `edf9bddcdf7a62d0d799151d863556cf5e0958ad0a01e9f1d46afbaaa5a36e1c` |
| `Edwin-Italic.otf` | 122 520 | `07fb34383b545f162603513798d11fd27382a562d512535ac652a32ffbc8692f` |
| `Edwin-Bold.otf` | 121 404 | `3cb6aebf02120af63c4b49cce8e653fb77e584961425a181485b77c6ad38d81c` |
| `Edwin-BdIta.otf` | 123 632 | `611c3974acb6d23f60e1214b543475436da9849c44cd839a04b75b19c042d0f1` |

`pubspec.yaml` declares them as the `Edwin` family (regular, italic, bold,
bold italic); a Flutter app registers it as `packages/flutter_notemus/Edwin`
(`kBundledTextFontFamily`), the first family of the text chain
`kMusicTextFontFallback`: every string the package draws is in Edwin unless
the app injects its own face with `MusicTextFont.use`.
Only the font files come from MuseScore; no MuseScore code is used.
