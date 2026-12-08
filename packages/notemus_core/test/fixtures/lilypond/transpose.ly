% \transpose, \fixed, key transposition and an instrument transposition.
% Written for this test suite (Apache-2.0 with the rest of the repository).
\version "2.24.0"
melody = \relative c'' { c4 d e f | g1 }
\score {
  <<
    \new Staff \with { instrumentName = "Clarinet in B-flat" } {
      \transposition bes
      \key c \major \time 4/4
      \transpose c d \melody
    }
    \new Staff {
      \clef bass \key f \major
      \fixed c { f4 g a bes | c'1 }
    }
  >>
  \layout { }
  \midi { }
}
