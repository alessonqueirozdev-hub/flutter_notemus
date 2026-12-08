% Chord names, figured bass and a Dynamics context.
% Written for this test suite (Apache-2.0 with the rest of the repository).
\version "2.24.0"
\score {
  <<
    \new ChordNames \chordmode { c2 f:maj7 c g:7 | a1:m | d2:m7 g:7/b | c1 }
    \new Staff \relative c'' { \time 4/4 e2 a | c1 | f,2 d | c1 \bar "|." }
    \new Dynamics { s2\p s\< | s1 | s1\f | s1 }
    \new Staff { \clef bass c2 f | a,1 | d2 b, | c1 }
    \new FiguredBass \figuremode { <5>2 <6 4> | <6>1 | <7>2 <6 5> | <5>1 }
  >>
  \layout { }
}
