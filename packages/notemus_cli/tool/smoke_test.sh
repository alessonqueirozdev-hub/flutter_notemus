#!/usr/bin/env bash
# Runs every notemus command on the test fixtures and checks exit codes and
# output. Usage, from packages/notemus_cli:
#
#   tool/smoke_test.sh <notemus executable>    # e.g. a `dart compile exe` binary
#   tool/smoke_test.sh "dart run bin/notemus.dart"
#
# CI runs it on the compiled binary of every platform the release builds.
set -u

notemus="${1:?usage: tool/smoke_test.sh <notemus executable>}"
# On Windows runners the path arrives as D:\a\_temp\notemus.exe; Git Bash
# runs it more reliably in its own /d/a/_temp/notemus.exe form.
if [ -f "$notemus" ] && command -v cygpath > /dev/null 2>&1; then
  notemus="$(cygpath -u "$notemus")"
fi
fixtures=test/fixtures
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
failures=0

# expect <exit code> <description> <command...>
expect() {
  local want="$1" what="$2"
  shift 2
  "$@" >"$out/stdout" 2>"$out/stderr"
  local got=$?
  if [ "$got" -ne "$want" ]; then
    echo "FAIL: $what: exit $got, expected $want"
    sed 's/^/  stderr: /' "$out/stderr" | head -20
    failures=$((failures + 1))
  else
    echo "ok:   $what"
  fi
}

# contains <file> <text> <description>
contains() {
  if grep -qF -- "$2" "$1"; then
    echo "ok:   $3"
  else
    echo "FAIL: $3: \"$2\" not in output"
    head -20 "$1" | sed 's/^/  output: /'
    failures=$((failures + 1))
  fi
}

# $notemus is split on purpose, so "dart run bin/notemus.dart" works.
# shellcheck disable=SC2086
n() { $notemus "$@"; }

expect 0 "--version" n --version
contains "$out/stdout" "notemus " "--version prints the version"
expect 0 "--help" n --help
contains "$out/stdout" "timeline" "--help lists the commands"
expect 64 "unknown command" n frobnicate

expect 0 "info" n info "$fixtures/repeats.musicxml"
contains "$out/stdout" "Title:      Repeat Study" "info shows the title"
contains "$out/stdout" "9 played bars" "info unfolds the repeats"
expect 0 "info --json" n info --json "$fixtures/tab.gp"
contains "$out/stdout" '"capo": 2' "info --json shows the tab capo"
expect 66 "info on a missing file" n info "$fixtures/missing.xml"

expect 0 "convert to MEI" n convert -q "$fixtures/repeats.musicxml" "$out/score.mei"
contains "$out/score.mei" "<mei" "convert writes MEI"
expect 0 "convert ABC tune 2 to stdout" n convert "$fixtures/tunes.abc" - --tune 2 --to musicxml
contains "$out/stdout" "Second Tune" "convert --tune picks the tune"
expect 0 "convert to Guitar Pro" n convert -q "$fixtures/tab.musicxml" "$out/tab.gp"
expect 0 "convert to MuseScore" n convert -q "$fixtures/repeats.musicxml" "$out/score.mscz"
expect 0 "convert to kern" n convert -q "$fixtures/repeats.musicxml" "$out/score.krn"

expect 0 "timeline --csv" n timeline --csv "$fixtures/repeats.musicxml"
contains "$out/stdout" "time,measure,pass,beat,pitch" "timeline --csv has its header"
expect 0 "timeline --json" n timeline --json --bpm 60 "$fixtures/tunes.abc"

expect 0 "midi" n midi "$fixtures/repeats.musicxml" "$out/score.mid"
if [ "$(head -c 4 "$out/score.mid")" = "MThd" ]; then
  echo "ok:   midi writes a Standard MIDI File"
else
  echo "FAIL: midi output does not start with MThd"
  failures=$((failures + 1))
fi

expect 0 "validate (clean)" n validate "$fixtures/repeats.musicxml" "$fixtures/tab.gp"
expect 1 "validate (warnings)" n validate "$fixtures/warns.abc"
expect 2 "validate (errors)" n validate "$fixtures/broken.musicxml"
expect 2 "validate (directory)" n validate "$fixtures"

expect 69 "render svg (not available yet)" n render "$fixtures/tab.musicxml" "$out/x.svg"
expect 0 "formats" n formats

if [ "$failures" -ne 0 ]; then
  echo "$failures smoke check(s) failed."
  exit 1
fi
echo "All smoke checks passed."
