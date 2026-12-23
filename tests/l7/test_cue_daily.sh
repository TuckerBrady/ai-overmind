#!/usr/bin/env bash
# tests/l7/test_cue_daily.sh -- OPS-092 section 1.2, 1.4, 1.6, 1.7: the daily
# sharpening cue. Cases D1 to D14.
. "$(cd "$(dirname "$0")" && pwd)/lib.sh"

root="$tmp/team"; mkteam "$root"
om="$root/T-Bot - The Overmind"; dev="$root/Nash - Developer"
export TARS_NOW=$NOW

# fresh N: a clean TARS home for the next case.
fresh() { TH="$tmp/th$1"; unset HOOKPATH; }

t "D1 the first turn of a seat prints the daily cue, grammar clean"
fresh 1
out=$(hook d1a "$dev"); rc=$?
expect "got: $out" test "$out" = "$DAILY"
expect "grammar" grammar_ok "$out"
expect "exit 0 (rc=$rc)" test "$rc" = 0

t "D2 the Overmind seat and a specialist each get it (the Overmind's first line is the daily cue)"
out=$(hook d2a "$om")
expect "overmind: $out" test "$(nth "$out" 1)" = "$DAILY"
expect "grammar" grammar_ok "$out"

t "D3 a second session of the same seat on the same day gets nothing"
out=$(hook d3a "$dev")
expect "got: $out" test -z "$out"

t "D4 another seat on the same day gets exactly one cue"
fresh 4
out=$(hook d4a "$dev"); out2=$(hook d4b "$om")
expect "dev: $out" test "$out" = "$DAILY"
expect "om first line: $out2" test "$(nth "$out2" 1)" = "$DAILY"
expect "om gets only one daily line" test "$(printf '%s\n' "$out2" | LC_ALL=C grep -c 'daily sharpening')" = 1

t "D5 a new local day gives a new cue, once"
fresh 5
hook d5a "$dev" >/dev/null
out=$(TARS_NOW=$(( NOW + 86400 )) hook d5a "$dev")
expect "next day: $out" test "$out" = "$DAILY"
out=$(TARS_NOW=$(( NOW + 86400 )) hook d5a "$dev")
expect "same turn again: $out" test -z "$out"
out=$(TARS_NOW=$(( NOW + 86400 )) hook d5b "$dev")
expect "second session, same new day: $out" test -z "$out"

t "D6 a working directory outside any root: no output, no claim"
fresh 6
mkdir -p "$tmp/plain"
out=$(hook d6a "$tmp/plain"); rc=$?
expect "got: $out" test -z "$out"
expect "exit 0" test "$rc" = 0
expect "no claim" test -z "$(claims '^sharpen')"

t "D7 the claim is a directory sharpen.d.<root key>.<seat key>.<YYYYMMDD>, and a second root has its own"
fresh 7
hook d7a "$dev" >/dev/null
re='^sharpen\.d\.[0-9]+-[0-9]+\.[0-9]+-[0-9]+\.20231114$'
expect "claims: $(ls "$TH/claims" 2>/dev/null)" test "$(claims "$re" | wc -l | tr -d ' ')" = 1
expect "it is a directory" test -d "$TH/claims/$(claims "$re")"
root2="$tmp/team2"; mkteam "$root2"
out=$(hook d7b "$root2/Nash - Developer")
expect "second root cue: $out" test "$out" = "$DAILY"
expect "two claims, two root keys" test "$(claims "$re" | sed 's/^sharpen\.d\.\([0-9-]*\)\..*/\1/' | sort -u | wc -l | tr -d ' ')" = 2

t "D8 the fork seam: same cue, and the date command ran"
fresh 8
mkshims "$tmp/shim8"; export SHIMLOG="$tmp/shim8.log"; : > "$SHIMLOG"
out=$(HOOKPATH="$tmp/shim8" TARS_SHARPEN_DATE=fork hook d8a "$dev")
expect "got: $out" test "$out" = "$DAILY"
expect "date seen" grep -qx date "$SHIMLOG"

t "D9 a date command that prints junk: no cue, no claim, exit 0"
fresh 9
mkshims "$tmp/shim9"; export SHIMLOG="$tmp/shim9.log"; : > "$SHIMLOG"
printf '#!/bin/sh\necho date >> "$SHIMLOG"\necho junk-output\n' > "$tmp/shim9/date"; chmod +x "$tmp/shim9/date"
out=$(HOOKPATH="$tmp/shim9" TARS_SHARPEN_DATE=fork hook d9a "$dev"); rc=$?
expect "got: $out" test -z "$out"
expect "exit 0" test "$rc" = 0
expect "no claim" test -z "$(claims '^sharpen')"
expect "the junk shim ran" grep -qx date "$SHIMLOG"

t "D10 the day follows the local zone (POSIX TZ strings)"
fresh 10a
( export TZ=UTC0; hook d10a "$dev" >/dev/null )
expect "UTC: $(ls "$TH/claims")" test -n "$(claims '\.20231114$')"
fresh 10b
( export TZ=NZST-12; hook d10b "$dev" >/dev/null )
expect "NZ: $(ls "$TH/claims")" test -n "$(claims '\.20231115$')"

t "D11 TARS_SHARPEN=off: no output, no claim, no mkdir, cksum, date or find on a later turn"
fresh 11
mkshims "$tmp/shim11"; export SHIMLOG="$tmp/shim11.log"; : > "$SHIMLOG"
out=$(HOOKPATH="$tmp/shim11" TARS_SHARPEN=off hook d11a "$dev")
expect "turn 1: $out" test -z "$out"
: > "$SHIMLOG"
out=$(HOOKPATH="$tmp/shim11" TARS_SHARPEN=off hook d11a "$dev")
expect "turn 2: $out" test -z "$out"
expect "no claim" test -z "$(claims '^sharpen')"
expect "no forks: $(tr '\n' ' ' < "$SHIMLOG")" test -z "$(LC_ALL=C grep -E '^(mkdir|cksum|date|find)$' "$SHIMLOG")"

t "D12 a Sharpening: off line in WORKING_WITH suppresses the cue without consuming the claim"
fresh 12
wf="$root/WORKING_WITH_TUCKER.md"
printf '# Working with Tucker\n\n## Sharpening: off\n' > "$wf"; old "$wf"
out=$(hook d12a "$dev")
expect "off: $out" test -z "$out"
expect "no claim while off" test -z "$(claims '^sharpen')"
printf '# Working with Tucker\n' > "$wf"; old "$wf"
out=$(hook d12a "$dev")
expect "back on, same day: $out" test "$out" = "$DAILY"
for v in '# Sharpening: off' '* Sharpening:  OFF.' '_Sharpening: Off_'; do
  fresh 12v
  printf '# Working with Tucker\n\n%s\n' "$v" > "$wf"; old "$wf"
  out=$(hook d12v "$dev")
  expect "variant '$v' off: $out" test -z "$out"
done
fresh 12w
printf '# Working with Tucker\n\nSharpening: offline\n' > "$wf"; old "$wf"
out=$(hook d12w "$dev")
expect "offline is not off: $out" test "$out" = "$DAILY"
fresh 12x
{ n=0; while [ $n -lt 45 ]; do echo "line $n"; n=$(( n + 1 )); done; echo 'Sharpening: off'; } > "$wf"; old "$wf"
out=$(hook d12x "$dev")
expect "an off line past line 40 does not count: $out" test "$out" = "$DAILY"
rm -f "$wf"

t "D13 TARS_SHARPEN=on and 1 leave the cue on"
fresh 13a
out=$(TARS_SHARPEN=on hook d13a "$dev")
expect "on: $out" test "$out" = "$DAILY"
fresh 13b
out=$(TARS_SHARPEN=1 hook d13b "$dev")
expect "1: $out" test "$out" = "$DAILY"

t "D14 never blocks: unwritable TARS_HOME, junk TARS_NOW, hostile WORKING_WITH"
: > "$tmp/blocker"
TH="$tmp/blocker/x"
out=$(hook d14a "$dev"); rc=$?
expect "unwritable home exit 0 (rc=$rc)" test "$rc" = 0
expect "unwritable home grammar: $out" grammar_ok "$out"
fresh 14b
{ printf '# W\n'; printf '\001\002\377\376\000x'; head -c 1048576 /dev/zero | tr '\0' 'a'; printf '\nSharpening: off\n'; } > "$root/WORKING_WITH_HOSTILE.md"; old "$root/WORKING_WITH_HOSTILE.md"
out=$(TARS_NOW=abc hook d14b "$dev"); rc=$?
expect "junk now exit 0 (rc=$rc)" test "$rc" = 0
expect "junk now grammar: $out" grammar_ok "$out"
rm -f "$root/WORKING_WITH_HOSTILE.md"
fresh 14c
out=$(hook d14c "$tmp/does-not-exist"); rc=$?
expect "missing cwd exit 0 (rc=$rc)" test "$rc" = 0
expect "missing cwd grammar: $out" grammar_ok "$out"

finish
