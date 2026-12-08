% Lyrics with \lyricsto and \addlyrics, repeats with alternatives,
% tuplets, grace notes and articulations.
% Written for this test suite (Apache-2.0 with the rest of the repository).
\version "2.24.0"
\header { title = "Song" poet = "Anonymous" }
tune = \relative c' {
  \time 2/4
  \repeat volta 2 {
    c8-. d-. e4-> | \tuplet 3/2 { f8( e d) } c4 |
  }
  \alternative {
    { \grace d8 e4 d | }
    { \acciaccatura f8 e4 c\fermata | }
  }
  \tempo "Allegro" 4 = 132
  g'4\trill \mark \default g | c,2 \bar "|."
}
words = \lyricmode {
  Twin -- kle, twin -- kle lit -- tle star, how I won -- der what you are,
  ah, ah!
}
music = <<
  \new Staff \new Voice = "tune" \tune
  \new Lyrics \lyricsto "tune" \words
>>
\score { \music \layout { } }
\score { \unfoldRepeats \music \midi { } }
