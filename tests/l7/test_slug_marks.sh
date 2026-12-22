#!/usr/bin/env bash
# tests/l7/test_slug_marks.sh -- OPS-092 sections 2.0, 2.1, 2.6: the helper's
# interface, slug and memdir, and the marks. Cases U1 to U7 and K1 to K5.
. "$(cd "$(dirname "$0")" && pwd)/lib.sh"

seat="$tmp/seats/Seat One"; mkdir -p "$seat"
proj=$(projdir "$seat")

# ---------------------------------------------------------------- U: interface
t "U1 bad usage: exit 2, nothing on stdout, one usage line on stderr"
for args in "" "bogus" "snap" "snap 20261111" "undo" "guard" "slug" "slug a b" "mark extra" "last extra" "runs extra" "usage" "memdir extra" "scan extra"; do
  # shellcheck disable=SC2086
  out=$(S $args 2>"$tmp/err"); rc=$?
  expect "'$args' exits 2 (rc=$rc)" test "$rc" = 2
  expect "'$args' stdout empty: $out" test -z "$out"
  expect "'$args' one stderr line" test "$(wc -l < "$tmp/err" | tr -d ' ')" = 1
done
out=$(S slug --nope x 2>/dev/null); rc=$?
expect "an unknown option exits 2" test "$rc" = 2

t "U2 a seat path with a space, an ampersand and a quote works for slug, memdir and mark"
odd="$tmp/seats/a b&c'd"; mkdir -p "$odd"
oprj=$(projdir "$odd")
out=$(S slug "$odd"); rc=$?
expect "slug (rc=$rc): $out" test "$out" = "$(slug_of "$odd")"
out=$(S memdir --seat "$odd"); rc=$?
expect "memdir (rc=$rc): $out" test "$out" = "$oprj/memory"
S mark --seat "$odd"; rc=$?
expect "mark (rc=$rc)" test "$rc" = 0
out=$(S last --seat "$odd")
expect "last: $out" test "$out" = "$(isoat $NOW)"

t "U3 a seat path with a tab or a newline exits 2"
for bad in "$(printf 'a\tb')" "$(printf 'a\nb')"; do
  for sub in mark last memdir runs; do
    out=$(S $sub --seat "$tmp/$bad" 2>/dev/null); rc=$?
    expect "$sub with a control character (rc=$rc)" test "$rc" = 2
  done
done
out=$(S slug "$(printf 'a\tb')" 2>/dev/null); rc=$?
expect "slug with a tab (rc=$rc)" test "$rc" = 2

t "U4 run ids that are not YYYYMMDD or YYYYMMDD-N exit 2 before touching disk"
export SHARPEN_HOME="$tmp/sh_u4"
f="$tmp/u4file"; printf 'x\n' > "$f"
long=$(rep a 41)
for bad in '..' 'a/b' '' '20261111x' "$long" '2026111' '20261111-' '20261111-1234'; do
  S snap "$bad" "$f" --seat "$seat" >/dev/null 2>&1; rc=$?
  expect "snap '$bad' (rc=$rc)" test "$rc" = 2
  S undo "$bad" --seat "$seat" >/dev/null 2>&1; rc=$?
  expect "undo '$bad' (rc=$rc)" test "$rc" = 2
done
expect "no state created" test ! -e "$SHARPEN_HOME"
export SHARPEN_HOME="$tmp/sharpen"

t "U5 slug vectors"
out=$(S slug 'C:\Users\sam\Documents\Claude\AI Team\T-Bot - The Overmind')
expect "vector 1: $out" test "$out" = 'C--Users-sam-Documents-Claude-AI-Team-T-Bot---The-Overmind'
out=$(S slug '/Users/a b/Seat - One.x')
if command -v cygpath >/dev/null 2>&1; then
  expect "vector 2 through cygpath: $out" test "$out" = "$(slug_of '/Users/a b/Seat - One.x')"
  out=$(S slug /c/Users/x)
  expect "the Windows form is slugged: $out" test "$out" = 'C--Users-x'
else
  expect "vector 2: $out" test "$out" = '-Users-a-b-Seat---One-x'
fi

t "U6 memdir prints the memory path, creates nothing, and exits 1 for a missing project folder"
out=$(S memdir --seat "$seat"); rc=$?
expect "path (rc=$rc): $out" test "$out" = "$proj/memory"
expect "nothing created" test ! -e "$proj/memory"
ghost="$tmp/seats/ghost"; mkdir -p "$ghost"
out=$(S memdir --seat "$ghost" 2>/dev/null); rc=$?
expect "missing folder exits 1 (rc=$rc)" test "$rc" = 1
expect "missing folder: no output" test -z "$out"
expect "the project folder was not created" test ! -e "$SHARPEN_PROJECTS/$(slug_of "$ghost")"

t "U7 the state key is the slug, or 80 characters plus the cksum when the slug is over 100"
deep="$tmp/seats/$(rep d 120)"; mkdir -p "$deep"
S mark --seat "$deep"
sl=$(slug_of "$deep")
ck=$(printf '%s' "$sl" | cksum | cut -d' ' -f1)
expect "long key: $(ls "$SHARPEN_HOME")" test -d "$SHARPEN_HOME/${sl:0:80}-$ck"
expect "short key" test -d "$SHARPEN_HOME/$(skey "$odd")"

# ---------------------------------------------------------------- K: marks
t "K1 scan then mark: the last mark is the scan's start time"
export SHARPEN_HOME="$tmp/sh_k"
ks="$tmp/seats/k"; mkdir -p "$ks"; kp=$(projdir "$ks")
ul "$kp/a.jsonl" "$(isoat $(( NOW - 3600 )))" 'hello'
SHARPEN_NOW=$NOW S scan --seat "$ks" >/dev/null 2>&1
SHARPEN_NOW=$(( NOW + 500 )) S mark --seat "$ks"; rc=$?
expect "mark exits 0 and prints nothing (rc=$rc)" test "$rc" = 0
out=$(S last --seat "$ks")
expect "last: $out" test "$out" = "$(isoat $NOW)"

t "K2 mark with no scan writes now"
k2="$tmp/seats/k2"; mkdir -p "$k2"
out=$(SHARPEN_NOW=$(( NOW + 77 )) S mark --seat "$k2")
expect "mark prints nothing: $out" test -z "$out"
out=$(S last --seat "$k2")
expect "last: $out" test "$out" = "$(isoat $(( NOW + 77 )))"

t "K3 last with no mark exits 1 and prints nothing"
k3="$tmp/seats/k3"; mkdir -p "$k3"
out=$(S last --seat "$k3"); rc=$?
expect "rc=$rc" test "$rc" = 1
expect "empty: $out" test -z "$out"

t "K4 the default since: now minus 24 hours without a mark, the mark with one"
k4="$tmp/seats/k4"; mkdir -p "$k4"; p4=$(projdir "$k4")
ul "$p4/a.jsonl" "$(isoat $(( NOW - 90000 )))" 'older than a day'
ul "$p4/a.jsonl" "$(isoat $(( NOW - 82800 )))" 'within a day'
ul "$p4/a.jsonl" "$(isoat $(( NOW - 600 )))" 'recent'
out=$(S scan --seat "$k4" 2>/dev/null)
expect "no mark: $out" test "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" = 2
case $out in *'older than a day'*) fail "kept the old one" ;; *) pass ;; esac
for off in 300 1000; do
  k4m="$tmp/seats/k4m$off"; mkdir -p "$k4m"; p4m=$(projdir "$k4m")
  cp "$p4/a.jsonl" "$p4m/a.jsonl"
  SHARPEN_NOW=$(( NOW - off )) S mark --seat "$k4m"
  out=$(S scan --seat "$k4m" 2>/dev/null)
  if [ "$off" = 300 ]; then
    expect "with a mark at now-300: $out" test -z "$out"
  else
    expect "with a mark at now-1000: $out" test "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" = 1
  fi
done

t "K5 undo leaves the last mark untouched"
k5="$tmp/seats/k5"; mkdir -p "$k5"
SHARPEN_NOW=$(( NOW + 5 )) S mark --seat "$k5"
before=$(S last --seat "$k5")
af="$tmp/k5file"; printf 'one\n' > "$af"
SHARPEN_NOW=$(( NOW + 99 )) S snap 20261111 "$af" --seat "$k5"
printf 'two\n' > "$af"
SHARPEN_NOW=$(( NOW + 99 )) S undo 20261111 --seat "$k5" >/dev/null
expect "last unchanged: $(S last --seat "$k5")" test "$(S last --seat "$k5")" = "$before"

t "K6 a scan with an explicit --since records no mark (v1.1: the monthly look back)"
k6="$tmp/seats/k6"; mkdir -p "$k6"; p6=$(projdir "$k6")
ul "$p6/a.jsonl" "$(isoat $(( NOW - 3600 )))" 'hello'
SHARPEN_NOW=$(( NOW + 5 )) S mark --seat "$k6"
before=$(S last --seat "$k6")
out=$(S scan --seat "$k6" --since "$(isoat $(( NOW - 30 * 86400 )))" 2>/dev/null)
expect "the look back still reads the chat: $out" test -n "$out"
expect "no pending file after the scan" test ! -e "$SHARPEN_HOME/$(slug_of "$k6")/pending"
expect "last unchanged" test "$(S last --seat "$k6")" = "$before"

finish
