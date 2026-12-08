% Variables, \\ voices, \partial, ties, slurs, beams, dynamics.
% Written for this test suite (Apache-2.0 with the rest of the repository).
\version "2.24.0"
\language "english"
global = { \key d \major \time 4/4 \partial 4 }
upper = \relative c'' {
  \global
  a4 | d4( cs b a) | g8[ fs e d] e2~ | e4 r <<
    { fs8\< g a b | a1\! }
    \\
    { d,4 d | cs1 }
  >> \bar "|."
}
lower = \relative c {
  \clef bass \global
  r4 | d1\p | g,2 a | d4 r d2~ | d1 |
}
\score {
  \new PianoStaff \with { instrumentName = "Piano" } <<
    \new Staff = "up" \upper
    \new Staff = "down" \lower
  >>
  \layout { }
  \midi { }
}
