% A staff and a TabStaff with string numbers.
% Written for this test suite (Apache-2.0 with the rest of the repository).
\version "2.24.0"
riff = { e,8\6 g,\6 a,4\5 <e\4 b\2>2 | d'4\2 c'\2 b\3 a\3 | e1\6 }
\score {
  <<
    \new Staff { \clef "treble_8" \riff }
    \new TabStaff \with { stringTunings = \stringTuning <e, a, d g b e'> } \riff
  >>
  \layout { }
  \midi { }
}
