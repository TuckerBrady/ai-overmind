#!/usr/bin/env bash
# tests/l7/test_cue_quiet.sh -- OPS-092 section 1.5: a quiet turn costs nothing.
# Cases Q1 to Q4.
. "$(cd "$(dirname "$0")" && pwd)/lib.sh"

root="$tmp/team"; mkteam "$root"
dev="$root/Nash - Developer"
export TARS_NOW=$NOW

t "Q1 the second turn of a day touches no claim and leaves the cache alone"
TH="$tmp/th1"
hook q1 "$dev" >/dev/null
sd="$TH/sessions/q1/sharpday"
expect "cache written: $(cat "$sd" 2>/dev/null)" test "$(cat "$sd" 2>/dev/null)" = 20231114
rm -rf "$TH"/claims/sharpen.*
out=$(hook q1 "$dev")
expect "no cue: $out" test -z "$out"
expect "no claim attempted" test -z "$(claims '^sharpen')"
expect "cache unchanged" test "$(cat "$sd")" = 20231114

t "Q1 the cache is written even when another session won the claim"
hook q1b "$dev" >/dev/null
hook q1c "$dev" >/dev/null
expect "cache of the loser: $(cat "$TH/sessions/q1c/sharpday" 2>/dev/null)" test "$(cat "$TH/sessions/q1c/sharpday" 2>/dev/null)" = 20231114

t "Q2 a quiet second turn runs no mkdir, cksum, date or find"
TH="$tmp/th2"
mkshims "$tmp/shim2"; export SHIMLOG="$tmp/shim2.log"; : > "$SHIMLOG"
HOOKPATH="$tmp/shim2" hook q2 "$dev" >/dev/null
: > "$SHIMLOG"
out=$(HOOKPATH="$tmp/shim2" hook q2 "$dev")
expect "quiet: $out" test -z "$out"
expect "forks: $(tr '\n' ' ' < "$SHIMLOG")" test -z "$(LC_ALL=C grep -E '^(mkdir|cksum|date|find)$' "$SHIMLOG")"
limit=2; [ "${BASH_VERSINFO[0]}" -lt 5 ] && limit=3
expect "within the perf limit" test "$(wc -l < "$SHIMLOG" | tr -d ' ')" -le "$limit"

t "Q3 the fork path: two turns 10 s apart run date at most once"
TH="$tmp/th3"
mkshims "$tmp/shim3"; export SHIMLOG="$tmp/shim3.log"; : > "$SHIMLOG"
HOOKPATH="$tmp/shim3" TARS_SHARPEN_DATE=fork hook q3 "$dev" >/dev/null
HOOKPATH="$tmp/shim3" TARS_SHARPEN_DATE=fork TARS_NOW=$(( NOW + 10 )) hook q3 "$dev" >/dev/null
n=$(LC_ALL=C grep -cx date "$SHIMLOG")
expect "date calls: $n" test "$n" -le 1

t "Q4 the fork path: a turn 601 s later runs date once"
: > "$SHIMLOG"
out=$(HOOKPATH="$tmp/shim3" TARS_SHARPEN_DATE=fork TARS_NOW=$(( NOW + 601 )) hook q3 "$dev")
n=$(LC_ALL=C grep -cx date "$SHIMLOG")
expect "date calls: $n" test "$n" = 1
expect "the same day: no cue ($out)" test -z "$out"

finish
