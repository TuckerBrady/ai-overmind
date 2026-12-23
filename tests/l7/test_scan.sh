#!/usr/bin/env bash
# tests/l7/test_scan.sh -- OPS-092 sections 2.2 and 2.4: which transcripts scan
# reads, the line format, ordering, the window and the bounds. Cases S1 to S13.
. "$(cd "$(dirname "$0")" && pwd)/lib.sh"

# newseat NAME: a seat folder and its (empty) transcript folder in $P.
newseat() { SEAT="$tmp/seats/$1"; mkdir -p "$SEAT"; P=$(projdir "$SEAT"); }
T0=$(isoat $(( NOW - 7200 )))     # two hours before NOW
nlines() { if [ -z "$1" ]; then echo 0; else printf '%s\n' "$1" | wc -l | tr -d ' '; fi; }

t "S1 a missing folder exits 1 with a stderr line; an empty folder exits 0 and prints nothing"
SEAT="$tmp/seats/s1"; mkdir -p "$SEAT"
out=$(S scan --seat "$SEAT" 2>"$tmp/err"); rc=$?
expect "missing: rc=$rc" test "$rc" = 1
expect "missing: stderr says something" test -s "$tmp/err"
expect "missing: stdout empty" test -z "$out"
P=$(projdir "$SEAT")
out=$(S scan --seat "$SEAT" 2>/dev/null); rc=$?
expect "empty: rc=$rc" test "$rc" = 0
expect "empty: stdout empty" test -z "$out"
mkdir -p "$tmp/d1"
out=$(S scan --dir "$tmp/d1" 2>/dev/null); rc=$?
expect "--dir on an empty folder: rc=$rc" test "$rc" = 0
out=$(S scan --dir "$tmp/nope" 2>/dev/null); rc=$?
expect "--dir missing: rc=$rc" test "$rc" = 1

t "S2 --seat with --dir exits 2"
out=$(S scan --seat "$SEAT" --dir "$tmp/d1" 2>/dev/null); rc=$?
expect "rc=$rc" test "$rc" = 2
expect "stdout empty" test -z "$out"

t "S3 a bad --since exits 2"
for bad in '2023-11-14' '2023-11-14T22:13:20' '2023-11-14 22:13:20Z' 'x' '2023-11-14T22:13:20.5Z' '' '2023-1-14T22:13:20Z' '2023-11-14T22:13:20Zjunk'; do
  S scan --seat "$SEAT" --since "$bad" >/dev/null 2>&1; rc=$?
  expect "since '$bad' (rc=$rc)" test "$rc" = 2
done
S scan --seat "$SEAT" --since 2023-11-14T22:13:20Z >/dev/null 2>&1; rc=$?
expect "a good since (rc=$rc)" test "$rc" = 0

t "S4 the line format: timestamp, a space, the text; \\n stays an escape, \\\" becomes a quote, \\\\ and \\u pass through"
newseat s4
ul "$P/a.jsonl" "$T0" 'hello\nworld \"q\" back\\slash café tab\there'
out=$(S scan --seat "$SEAT" 2>/dev/null)
want="$T0"' hello\nworld "q" back\\slash café tab\there'
expect "got: $out" test "$out" = "$want"
expect "one line only" test "$(nlines "$out")" = 1

t "S5 two files out of order are merged ascending, stable across files"
newseat s5
ul "$P/b.jsonl" "$(isoat $(( NOW - 3000 )))" 'third'
ul "$P/a.jsonl" "$(isoat $(( NOW - 5000 )))" 'first'
ul "$P/b.jsonl" "$(isoat $(( NOW - 4000 )))" 'second'
ul "$P/a.jsonl" "$(isoat $(( NOW - 2000 )))" 'fourth'
out=$(S scan --seat "$SEAT" 2>/dev/null)
words=$(printf '%s\n' "$out" | sed 's/^[^ ]* //' | tr '\n' ' ')
expect "order: $words" test "$words" = 'first second third fourth '

t "S6 a message at exactly --since is kept, one second before is dropped"
newseat s6
since=$(isoat $(( NOW - 1000 )))
ul "$P/a.jsonl" "$(isoat $(( NOW - 1001 )))" 'before'
ul "$P/a.jsonl" "$since" 'exact'
ul "$P/a.jsonl" "$(isoat $(( NOW - 999 )))" 'after'
out=$(S scan --seat "$SEAT" --since "$since" 2>/dev/null)
words=$(printf '%s\n' "$out" | sed 's/^[^ ]* //' | tr '\n' ' ')
expect "kept: $words" test "$words" = 'exact after '

t "S7 a file whose mtime is 40 days old is not read; a fresh one is"
newseat s7
real=$(date +%s)
ul "$P/fresh.jsonl" "$(isoat $(( real - 600 )))" 'fresh one'
ul "$P/stale.jsonl" "$(isoat $(( real - 600 )))" 'stale one'
age_days "$P/stale.jsonl" 40
out=$(SHARPEN_NOW=$real S scan --seat "$SEAT" 2>"$tmp/err")
expect "only the fresh file: $out" test "$(nlines "$out")" = 1
case $out in *'fresh one'*) pass ;; *) fail "fresh missing: $out" ;; esac
expect "summary counts one file: $(cat "$tmp/err")" grep -q '^sharpen: 1 files, ' "$tmp/err"

t "S8 only *.jsonl directly inside the seat's folder; a sibling slug folder is ignored"
newseat s8
ul "$P/a.jsonl" "$T0" 'mine'
printf 'not a transcript\n' > "$P/notes.txt"
mkdir -p "$P/sub"; ul "$P/sub/deep.jsonl" "$T0" 'too deep'
sib="$tmp/seats/s8-2"; mkdir -p "$sib"; sp=$(projdir "$sib")
ul "$sp/a.jsonl" "$T0" 'sibling'
out=$(S scan --seat "$SEAT" 2>"$tmp/err")
expect "only mine: $out" test "$(nlines "$out")" = 1
case $out in *mine*) pass ;; *) fail "mine missing" ;; esac
expect "one file read: $(cat "$tmp/err")" grep -q '^sharpen: 1 files, 1 messages, ' "$tmp/err"
out=$(S scan --dir "$sp" 2>/dev/null)
case $out in *sibling*) pass ;; *) fail "--dir missed its file: $out" ;; esac

t "S9 the stderr summary line has a fixed format"
newseat s9
ul "$P/a.jsonl" "$T0" 'one'
ul "$P/a.jsonl" "$T0" 'two'
S scan --seat "$SEAT" >/dev/null 2>"$tmp/err"
expect "summary: $(cat "$tmp/err")" grep -Eq '^sharpen: [0-9]+ files, [0-9]+ messages, [0-9]+ redactions$' "$tmp/err"
expect "2 messages" grep -q '^sharpen: 1 files, 2 messages, 0 redactions$' "$tmp/err"

t "S10 a 5000-byte message is cut at 2000 bytes plus ...[cut]"
newseat s10
body=$(rep 'abcd ' 1000)
ul "$P/a.jsonl" "$T0" "$body"
out=$(S scan --seat "$SEAT" 2>/dev/null)
text=${out#* }
expect "length ${#text}" test "${#text}" = 2008
expect "ends with the marker" test "${text: -8}" = '...[cut]'
expect "starts with the message" test "${text:0:10}" = 'abcd abcd '
short=$(rep 'abcd ' 400)   # 2000 bytes exactly: not cut
newseat s10b; ul "$P/a.jsonl" "$T0" "$short"
out=$(S scan --seat "$SEAT" 2>/dev/null); text=${out#* }
expect "2000 bytes is not cut (${#text})" test "${#text}" = 2000

t "S11 a multibyte character straddling byte 2000 is dropped whole, never split"
# last_before_marker FILE: the hex of the byte just before the ...[cut] marker.
last_before_marker() { od -An -tx1 -v "$1" | tr -s ' \n' '  ' | awk '{ print $(NF-9) }'; }
for kind in 2 3 4; do
  newseat "s11-$kind"
  case $kind in 2) ch=$(printf '\303\251') ;; 3) ch=$(printf '\342\202\254') ;; 4) ch=$(printf '\360\237\230\200') ;; esac
  # Put the character so that its first byte is byte 2000 (kind 2), 1999, or 1998.
  pad=$(( 2000 - kind ))
  [ "$kind" = 2 ] && pad=1999
  [ "$kind" = 3 ] && pad=1998
  [ "$kind" = 4 ] && pad=1997
  filler=$(rep 'a b ' 600); filler=${filler:0:$pad}
  ul "$P/a.jsonl" "$T0" "${filler}${ch}${ch} trailing words here"
  S scan --seat "$SEAT" > "$tmp/s11.out" 2>/dev/null
  b=$(last_before_marker "$tmp/s11.out")
  case $b in [0-7][0-9a-f]) pass ;; *) fail "kind $kind: byte before the marker is 0x$b" ;; esac
  expect "kind $kind: ends with the marker" grep -q '\.\.\.\[cut\]$' "$tmp/s11.out"
done

t "S12 400 KiB of messages: stdout at most 262144 bytes, ends on a newline, stderr names the cut, the pending mark follows"
newseat s12
LC_ALL=C awk -v out="$P/a.jsonl" 'BEGIN {
  w = ""; for (i = 0; i < 300; i++) w = w "lorem ipsum "
  for (i = 0; i < 260; i++) {
    s = 20 * 3600 + 16 * 60 + 40 + i * 20
    printf "{\"isSidechain\":false,\"type\":\"user\",\"message\":{\"role\":\"user\",\"content\":\"%d %s\"},\"uuid\":\"u\",\"timestamp\":\"2023-11-14T%02d:%02d:%02dZ\"}\n", i, w, int(s / 3600), int(s % 3600 / 60), s % 60 > out
  }
}'
S scan --seat "$SEAT" > "$tmp/s12.out" 2> "$tmp/s12.err"; rc=$?
size=$(wc -c < "$tmp/s12.out" | tr -d ' ')
expect "size $size" test "$size" -le 262144
expect "size $size is close to the cap" test "$size" -gt 250000
expect "ends on a newline" test "$(tail -c 1 "$tmp/s12.out" | od -An -c | tr -d ' ')" = '\n'
lastts=$(tail -n 1 "$tmp/s12.out" | cut -d' ' -f1)
expect "stderr: $(cat "$tmp/s12.err")" grep -qxF "sharpen: truncated at $lastts" "$tmp/s12.err"
S mark --seat "$SEAT"
expect "pending mark became the last printed timestamp ($(S last --seat "$SEAT") vs $lastts)" test "$(S last --seat "$SEAT")" = "$lastts"

t "S13 empty and whitespace-only messages are dropped"
newseat s13
ul "$P/a.jsonl" "$T0" ''
ul "$P/a.jsonl" "$T0" '   '
ul "$P/a.jsonl" "$T0" '\n\n'
ul "$P/a.jsonl" "$T0" ' \t \r\n '
ul "$P/a.jsonl" "$T0" 'real'
out=$(S scan --seat "$SEAT" 2>/dev/null)
expect "only the real one: $out" test "$out" = "$T0 real"

finish
