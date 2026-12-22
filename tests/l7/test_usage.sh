#!/usr/bin/env bash
# tests/l7/test_usage.sh -- OPS-092 section 2.9: the per-seat usage table the
# monthly run reads. Cases V1 to V5.
. "$(cd "$(dirname "$0")" && pwd)/lib.sh"

root="$tmp/team"
mkdir -p "$root/Alpha - One" "$root/Beta - Two" "$root/Gamma - Three" "$root/_Team" "$root/No Boot Here"
for d in "Alpha - One" "Beta - Two" "Gamma - Three" "_Team"; do printf '# BOOT\n' > "$root/$d/BOOT.md"; done
printf 'x\n' > "$root/stray-file.md"
DAY=86400
D() { isoat $(( NOW - $1 )); }          # D SECONDS_AGO

# Alpha: two sessions with messages in the window, one outside, filter cases.
a=$(projdir "$root/Alpha - One")
ul "$a/s1.jsonl" "$(D 3600)" 'alpha one'
ul "$a/s1.jsonl" "$(D 7200)" 'alpha two'
tool "$a/s1.jsonl" "$(D 60)"
ul "$a/s1.jsonl" "$(D 50)" 'a peer note' ',"origin":{"kind":"peer"}'
ul "$a/s1.jsonl" "$(D 40)" '<system-reminder>x'
ul "$a/s1.jsonl" "$(D 30)" 'meta' ',"isMeta":true'
ul "$a/s2.jsonl" "$(D $(( 5 * DAY )))" 'alpha five days ago'
ul "$a/old.jsonl" "$(D $(( 40 * DAY )))" 'alpha long ago'
asst "$a/s3.jsonl" "$(D 100)"
# Beta: one session, newest message 2 days ago.
b=$(projdir "$root/Beta - Two")
ul "$b/s1.jsonl" "$(D $(( 2 * DAY )))" 'beta newest'
ul "$b/s1.jsonl" "$(D $(( 3 * DAY )))" 'beta older'
# Gamma has no project folder at all.

t "V1 three seats, no _Team, no folder without BOOT.md, sorted, tab-separated"
out=$(S usage --root "$root" 2>/dev/null); rc=$?
expect "rc=$rc" test "$rc" = 0
expect "three lines: $out" test "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" = 3
expect "sorted by name" test "$(printf '%s\n' "$out" | cut -f1 | tr '\n' '|')" = 'Alpha - One|Beta - Two|Gamma - Three|'
expect "four tab-separated fields" test "$(printf '%s\n' "$out" | awk -F'\t' 'NF != 4' | wc -l | tr -d ' ')" = 0

t "V2 the counts use the scan filter and the window"
line=$(printf '%s\n' "$out" | LC_ALL=C grep '^Alpha')
expect "alpha: $line" test "$line" = "Alpha - One${tab}2${tab}3${tab}$(isoat $(( NOW - 3600 )) | cut -c1-10)"
out7=$(S usage --root "$root" --days 7 2>/dev/null)
line=$(printf '%s\n' "$out7" | LC_ALL=C grep '^Alpha')
expect "alpha 7 days: $line" test "$line" = "Alpha - One${tab}2${tab}3${tab}2023-11-14"
out1=$(S usage --root "$root" --days 1 2>/dev/null)
line=$(printf '%s\n' "$out1" | LC_ALL=C grep '^Alpha')
expect "alpha 1 day: $line" test "$line" = "Alpha - One${tab}1${tab}2${tab}2023-11-14"
out60=$(S usage --root "$root" --days 60 2>/dev/null)
line=$(printf '%s\n' "$out60" | LC_ALL=C grep '^Alpha')
expect "alpha 60 days (the old file counts): $line" test "$line" = "Alpha - One${tab}3${tab}4${tab}2023-11-14"

t "V3 last active is the date of the newest qualifying message"
line=$(printf '%s\n' "$out" | LC_ALL=C grep '^Beta')
expect "beta: $line" test "$line" = "Beta - Two${tab}1${tab}2${tab}2023-11-12"

t "V4 a seat with no project folder prints zeros and a dash, and does not fail"
line=$(printf '%s\n' "$out" | LC_ALL=C grep '^Gamma')
expect "gamma: $line" test "$line" = "Gamma - Three${tab}0${tab}0${tab}-"
expect "the project folder was not created" test ! -e "$SHARPEN_PROJECTS/$(slug_of "$root/Gamma - Three")"

t "V5 a bad --days exits 2; the limits are accepted"
for bad in 0 367 x -1 '' 1.5; do
  S usage --root "$root" --days "$bad" >/dev/null 2>&1; rc=$?
  expect "days '$bad' (rc=$rc)" test "$rc" = 2
done
for good in 1 366; do
  S usage --root "$root" --days "$good" >/dev/null 2>&1; rc=$?
  expect "days $good (rc=$rc)" test "$rc" = 0
done
S usage >/dev/null 2>&1; rc=$?
expect "no --root (rc=$rc)" test "$rc" = 2

finish
