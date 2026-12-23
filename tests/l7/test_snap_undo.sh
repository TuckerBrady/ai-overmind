#!/usr/bin/env bash
# tests/l7/test_snap_undo.sh -- OPS-092 section 2.7: snap, undo and runs.
# Cases N1 to N11.
. "$(cd "$(dirname "$0")" && pwd)/lib.sh"

seat="$tmp/seats/snapper"; mkdir -p "$seat"
work="$tmp/work"; mkdir -p "$work"
R=20261111
# C RUN FILE...: the guard step every write is followed by.
C() { local r=$1 f; shift; for f in "$@"; do S guard "$r" "$f" --seat "$seat" >/dev/null 2>&1; done; }
rundir() { printf '%s' "$SHARPEN_HOME/$(skey "$seat")/runs/$1"; }

t "N1 snap an existing file, change it, undo: the original bytes come back"
f="$work/n1.md"; printf 'line one\r\nline two\n\000\377binary tail' > "$f"; cp "$f" "$tmp/n1.orig"
S snap $R "$f" --seat "$seat"; rc=$?
expect "snap exits 0 (rc=$rc)" test "$rc" = 0
printf 'changed\n' > "$f"; C $R "$f"
out=$(S undo $R --seat "$seat"); rc=$?
expect "undo exits 0 (rc=$rc): $out" test "$rc" = 0
expect "bytes restored" cmp -s "$f" "$tmp/n1.orig"

t "N2 snap an absent file, create it, undo: the file is removed"
f="$work/n2.md"; rm -f "$f"
S snap 20261112 "$f" --seat "$seat"
printf 'created by the run\n' > "$f"; C 20261112 "$f"
out=$(S undo 20261112 --seat "$seat")
expect "removed: $out" test ! -e "$f"

t "N3 a second snap of the same path changes nothing; undo restores the first state"
f="$work/n3.md"; printf 'first\n' > "$f"
S snap 20261113 "$f" --seat "$seat"
printf 'second\n' > "$f"; C 20261113 "$f"
S snap 20261113 "$f" --seat "$seat"; rc=$?
expect "second snap exits 0 (rc=$rc)" test "$rc" = 0
printf 'third\n' > "$f"; C 20261113 "$f"
S undo 20261113 --seat "$seat" >/dev/null
expect "first state: $(cat "$f")" test "$(cat "$f")" = first
expect "one manifest line" test "$(wc -l < "$(rundir 20261113)/manifest" | tr -d ' ')" = 1

t "N4 snap refuses a symlink, a directory, a relative path and a .. path"
mkdir -p "$work/adir"
S snap 20261114 "$work/adir" --seat "$seat" >/dev/null 2>&1; rc=$?
expect "directory (rc=$rc)" test "$rc" = 2
printf 'x\n' > "$work/real.md"
if ln -s "$work/real.md" "$work/link.md" 2>/dev/null && [ -L "$work/link.md" ]; then
  S snap 20261114 "$work/link.md" --seat "$seat" >/dev/null 2>&1; rc=$?
  expect "symlink (rc=$rc)" test "$rc" = 2
else
  echo "  (N4: symlinks unavailable here, case skipped)"
fi
S snap 20261114 "relative/file.md" --seat "$seat" >/dev/null 2>&1; rc=$?
expect "relative (rc=$rc)" test "$rc" = 2
S snap 20261114 "$work/../work/real.md" --seat "$seat" >/dev/null 2>&1; rc=$?
expect "dot-dot (rc=$rc)" test "$rc" = 2
S snap 20261114 "$(printf '%s/tab\there.md' "$work")" --seat "$seat" >/dev/null 2>&1; rc=$?
expect "tab in the path (rc=$rc)" test "$rc" = 2

t "N5 the undo line is exact and the counts are right"
a="$work/n5a.md"; b="$work/n5b.md"; c="$work/n5c.md"
printf 'A\n' > "$a"; printf 'B\n' > "$b"; rm -f "$c"
for p in "$a" "$b" "$c"; do S snap 20261115 "$p" --seat "$seat"; done
printf 'A2\n' > "$a"; printf 'B2\n' > "$b"; printf 'C\n' > "$c"; C 20261115 "$a" "$b" "$c"
out=$(S undo 20261115 --seat "$seat"); rc=$?
expect "line: $out" test "$out" = 'Undone: restored 2 files, removed 1 created by run 20261115.'
expect "rc=$rc" test "$rc" = 0
expect "a and b are back" test "$(cat "$a")$(cat "$b")" = 'AB'
expect "c is gone" test ! -e "$c"

t "N6 an unknown run exits 1; a second undo says so and exits 0"
out=$(S undo 20250101 --seat "$seat" 2>/dev/null); rc=$?
expect "unknown: rc=$rc" test "$rc" = 1
expect "unknown line: $out" test "$out" = 'No such run: 20250101.'
out=$(S undo 20261115 --seat "$seat"); rc=$?
expect "again: rc=$rc" test "$rc" = 0
expect "again line: $out" test "$out" = 'Run 20261115 was already undone.'

t "N7 a tampered manifest: relative and .. paths are skipped and counted"
f="$work/n7.md"; printf 'keep\n' > "$f"
S snap 20261116 "$f" --seat "$seat"
printf 'changed\n' > "$f"; C 20261116 "$f"
mf="$(rundir 20261116)/manifest"
printf 'existed\t7\trelative/evil.md\nabsent\t8\t%s/../escape.md\n' "$work" >> "$mf"
printf 'precious\n' > "$tmp/escape.md"
out=$(S undo 20261116 --seat "$seat"); rc=$?
expect "rc=$rc" test "$rc" = 0
case $out in 'Undone: restored 1 files, removed 0 created by run 20261116'*skipped\ 2*) pass ;; *) fail "line: $out" ;; esac
expect "the real entry was restored" test "$(cat "$f")" = keep
expect "the .. target was not touched" test -f "$tmp/escape.md"
expect "no relative file appeared" test ! -e "$work/relative/evil.md"

t "N8 runs lists newest first with kept and undone"
out=$(S runs --seat "$seat")
first=$(nth "$out" 1)
expect "newest first: $(printf '%s\n' "$out" | tr '\n' '|')" test "$first" = '20261116 3 files undone'
f="$work/n8.md"; printf 'x\n' > "$f"
S snap 20261116-2 "$f" --seat "$seat"
S snap 20261116-10 "$f" --seat "$seat"
out=$(S runs --seat "$seat")
expect "suffix order: $(printf '%s\n' "$out" | head -3 | tr '\n' '|')" test "$(printf '%s\n' "$out" | head -3 | tr '\n' ' ')" = '20261116-10 1 files kept 20261116-2 1 files kept 20261116 3 files undone '
out=$(S runs --seat "$tmp/seats/nobody")
expect "no runs: prints nothing" test -z "$out"

t "N9 a path with spaces and an ampersand round-trips"
f="$work/with space & amp's.md"; printf 'spaced\n' > "$f"
S snap 20261117 "$f" --seat "$seat"; rc=$?
printf 'other\n' > "$f"; C 20261117 "$f"
S undo 20261117 --seat "$seat" >/dev/null
expect "snap rc=$rc, content: $(cat "$f")" test "$(cat "$f")" = spaced

t "N10 undo with a run id like ../x exits 2"
out=$(S undo '../x' --seat "$seat" 2>/dev/null); rc=$?
expect "rc=$rc" test "$rc" = 2
expect "stdout empty" test -z "$out"

t "N11 snap prunes run folders older than 90 days; undo never does"
oldrun="$(rundir 20250101)"; mkdir -p "$oldrun"; printf 'existed\t1\t/x\n' > "$oldrun/manifest"
age_days "$oldrun" 100
S undo 20261117 --seat "$seat" >/dev/null
expect "undo left the old run" test -d "$oldrun"
f="$work/n11.md"; printf 'y\n' > "$f"
S snap 20261118 "$f" --seat "$seat"
expect "snap pruned the old run" test ! -e "$oldrun"
expect "the new run is there" test -d "$(rundir 20261118)"

t "N12 undo RUN FILE puts back only that file and leaves the run open (v1.1, 3.3e)"
fa="$work/n12a.md"; fb="$work/n12b.md"; printf 'a0\n' > "$fa"; printf 'b0\n' > "$fb"
S snap 20261119 "$fa" --seat "$seat"; S snap 20261119 "$fb" --seat "$seat"
printf 'a1\n' > "$fa"; printf 'b1\n' > "$fb"; C 20261119 "$fa" "$fb"
out=$(S undo 20261119 "$fb" --seat "$seat"); rc=$?
expect "rc=$rc: $out" test "$rc" = 0 -a "$out" = 'Put back 1 file as it was before run 20261119.'
expect "b restored" test "$(cat "$fb")" = b0
expect "a kept" test "$(cat "$fa")" = a1
expect "run not marked undone" test ! -e "$(rundir 20261119)/undone"
out=$(S undo 20261119 "$work/other.md" --seat "$seat"); rc=$?
expect "a file the run never snapped: rc=$rc $out" test "$rc" = 1
out=$(S undo 20261119 --seat "$seat")
expect "a full undo still works after: $out" test "$(cat "$fa")" = a0

finish
