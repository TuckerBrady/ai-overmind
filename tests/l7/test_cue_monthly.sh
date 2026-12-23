#!/usr/bin/env bash
# tests/l7/test_cue_monthly.sh -- OPS-092 section 1.3: the monthly sharpening
# cue. Cases M1 to M6.
. "$(cd "$(dirname "$0")" && pwd)/lib.sh"

root="$tmp/team"; mkteam "$root"
om="$root/T-Bot - The Overmind"; dev="$root/Nash - Developer"
export TARS_NOW=$NOW
DAY=86400

t "M1 the Overmind's first turn of a month: the daily line, then the monthly line"
TH="$tmp/th1"
out=$(hook m1a "$om")
expect "line 1: $out" test "$(nth "$out" 1)" = "$DAILY"
expect "line 2: $out" test "$(nth "$out" 2)" = "$MONTHLY"
expect "exactly two lines" test "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" = 2
expect "grammar" grammar_ok "$out"
re='^sharpen\.m\.[0-9]+-[0-9]+\.202311$'
expect "claim sharpen.m.<root key>.YYYYMM: $(ls "$TH/claims")" test -d "$TH/claims/$(claims "$re")"

t "M2 a specialist never gets it and never consumes it"
TH="$tmp/th2"
out=$(hook m2a "$dev")
expect "specialist: $out" test "$out" = "$DAILY"
expect "no monthly claim from a specialist" test -z "$(claims '^sharpen\.m\.')"
out=$(hook m2b "$om")
expect "the Overmind still gets it: $out" test "$(nth "$out" 2)" = "$MONTHLY"

t "M3 a second Overmind session in the same month, next day: the daily cue only"
out=$(TARS_NOW=$(( NOW + DAY )) hook m2c "$om")
expect "got: $out" test "$out" = "$DAILY"

t "M4 the next month: the monthly cue again"
out=$(TARS_NOW=$(( NOW + 31 * DAY )) hook m2c "$om")
expect "line 2: $out" test "$(nth "$out" 2)" = "$MONTHLY"
expect "claims for two months" test "$(claims '^sharpen\.m\.' | wc -l | tr -d ' ')" = 2

t "M5 the monthly claim survives the 7-day prune"
TH="$tmp/th5"
hook m5a "$om" >/dev/null
mc="$TH/claims/$(claims '^sharpen\.m\.')"
age_days "$mc" 10
out=$(TARS_NOW=$(( NOW + DAY )) hook m5b "$om")
expect "no monthly: $out" test "$out" = "$DAILY"
expect "claim still there" test -d "$mc"

t "M6 a monthly claim older than 62 days is pruned and the month is offered again"
TH="$tmp/th6"
hook m6a "$om" >/dev/null
mc="$TH/claims/$(claims '^sharpen\.m\.')"
age_days "$mc" 70
out=$(hook m6b "$om")
expect "re-offered: $out" test "$out" = "$MONTHLY"
expect "claim re-made" test -d "$mc"

finish
