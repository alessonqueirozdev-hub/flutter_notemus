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

