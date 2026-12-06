# Third-Party Licenses

## Bravura Font

The Bravura font included in this package is licensed under the SIL Open Font License, Version 1.1.

Copyright (c) 2013-2024 Steinberg Media Technologies GmbH.

License text and FAQ:
- https://scripts.sil.org/OFL

## SMuFL Standard

The Standard Music Font Layout (SMuFL) specification is maintained by the W3C Music Notation Community Group and is available under the W3C Community Final Specification Agreement.

More information:
- https://www.w3.org/community/music-notation/

## MEI schema (test tool only, not distributed)

The `notemus_core` tests validate exported MEI against `mei-all.rng` of MEI
5.1, downloaded at test time from
https://github.com/music-encoding/schema (commit `57a31a8`, SHA-256 checked)
and never committed or shipped. The Music Encoding Initiative schema is
licensed under the Educational Community License, Version 2.0 (ECL-2.0).

## Verovio (external tool only, not distributed)

`packages/notemus_core/tool/verovio_check.py` loads exported MEI in the pinned
`verovio` pip package (LGPL-3.0) to check that it renders. No Verovio code is
copied, ported or linked into this package.

## OpenScore Lieder Corpus (test fixtures and measurement corpus)

Three songs of the OpenScore Lieder Corpus are committed as MuseScore test
fixtures in `packages/notemus_core/test/fixtures/musescore/`, taken unchanged
from https://github.com/OpenScore/Lieder at commit `38c5db5`
(`38c5db510224d9facdc4b08d741fc788cfb58ea8`):

| Fixture | Source path | Git blob |
| --- | --- | --- |
| `lieder_die_tanne_v3.mscx` | `scores/Paradis,_Maria_Theresia_von/12_Lieder,_1786/05_Die_Tanne_(Sieh_Doris,_wie_vom_Mond_bestrahlt_)/lc5907870.mscx` | `6fca746` |
| `lieder_die_tanne_v4.mscz` | `scores/Paradis,_Maria_Theresia_von/12_Lieder,_1786/05_Die_Tanne_(Sieh_Doris,_wie_vom_Mond_bestrahlt_)/lc5907870.mscz` | `9a3b4d5` |
| `lieder_das_wandern_v2.mscx` | `scores/Schubert,_Franz/Die_schöne_Müllerin,_D.795/01_Das_Wandern/lc5004731.mscx` | `bf2bad2` |

The rest of the corpus (320 songs, pinned in
`packages/notemus_core/tool/musescore_lieder.json`) is downloaded at run time
by `tool/musescore_lieder.py` and never committed. The OpenScore Lieder
Corpus is released under CC0 1.0 Universal
(https://github.com/OpenScore/Lieder/blob/main/LICENSE.txt).

The other MuseScore fixtures in that directory were written by hand for these
tests and are CC0 as well.

## MuseScore (file format only)

The MuseScore importer and exporter were written from the MuseScore file
format as observed in files MuseScore saves (the XML is self-describing),
using the OpenScore Lieder files above. No MuseScore source code (GPL-3.0) was
read, translated, ported or linked.


## alphaTab Guitar Pro test files (tests only)

`packages/notemus_core/test/fixtures/guitarpro/alphatab/` holds small Guitar
Pro feature files (`.gp3`, `.gp4`, `.gp5`) copied unmodified from the test data
of [alphaTab](https://github.com/CoderLine/alphaTab) (commit `9dc087c`,
`packages/alphatab/test-data/`). They are licensed under the Mozilla Public
License, v. 2.0 (https://mozilla.org/MPL/2.0/), Copyright © Daniel Kuschny and
Contributors. Only alphaTab's synthetic one-technique files are used, no song
transcriptions. No alphaTab source code was read, copied or ported: the Guitar
Pro reader in `lib/src/parsers/guitarpro/` was written from the public
description of the file format. The README in that directory lists the files.

The other Guitar Pro test inputs (`test/guitarpro/`) are built by the tests
themselves, byte by byte, and are covered by this repository's license.
