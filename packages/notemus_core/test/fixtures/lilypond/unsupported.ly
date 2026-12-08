% What lies outside the supported subset: read with warnings, never run.
% Written for this test suite (Apache-2.0 with the rest of the repository).
\version "2.24.0"
\include "articulate.ly"
#(set-global-staff-size 18)
#(define (my-function x) (* x 2))
\paper { indent = 0 }
music = {
  \override NoteHead.color = #red
  c'4 $(make-music 'SkipEvent) d' \someUnknownCommand e' f'
  \once \override Stem.direction = #UP
  g'1
}
\score { \music \layout { } }
