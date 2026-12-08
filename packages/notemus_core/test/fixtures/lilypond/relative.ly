% Relative octave entry, duration carry-over, chords and q.
% Written for this test suite (Apache-2.0 with the rest of the repository).
\version "2.24.0"
\header {
  title = "Relative"
  composer = "The flutter_notemus authors"
}

\relative c' {
  \clef treble \key g \major \time 3/4
  d4 g b | d2. | c8 b a g fis e | d2 r4 |
  <g b d>4 q q | <fis a d>2. |
  g,4 b' g, | c'2 c,4 | \relative { c'' d e } c2. \bar "|."
}
