#!/usr/bin/env bash
# tests/l7/test_exclusive.sh -- one winner even when mkdir is not exclusive.
# uutils mkdir (Ubuntu 26.04) checks, then creates, and without -p still says
# success when the folder appeared in between. The stand-in mkdir here gives
# the losing caller that answer every time, so the race is forced on any
# platform. Cases X1 to X5.
. "$(cd "$(dirname "$0")" && pwd)/lib.sh"

real=$(command -v mkdir) realmv=$(command -v mv)
mkdir -p "$tmp/racy" "$tmp/slow" "$tmp/alloc"
# Without -p: a folder that is there reads as made by this call.
printf '#!/bin/sh\nfor a; do last=$a; [ "$a" = -p ] && exec "%s" "$@"; done\n"%s" "$@" 2>/dev/null && exit 0\n[ -d "$last" ]\n' "$real" "$real" > "$tmp/racy/mkdir"
# The first mv raises a flag and dawdles, so its caller sits inside its lock.
printf '#!/bin/sh\n[ -e "$FLAG" ] || { : > "$FLAG"; sleep 3; }\nexec "%s" "$@"\n' "$realmv" > "$tmp/slow/mv"
chmod +x "$tmp/racy/mkdir" "$tmp/slow/mv"
holding() { local n=0; while [ ! -e "$1" ] && [ $n -lt 100 ]; do sleep 0.1; n=$(( n + 1 )); done; [ -e "$1" ]; }
brief() { printf 'TYPE: SELF-HANDOFF\nSEAT: %s\nMISSION: %s\nWRITTEN: %s\n\nbody\n' "$2" "$3" "$4" > "$1"; }

t "X1 two placements on one seat: the second waits, no brief is lost"
s="$tmp/x1"; mkdir -p "$s"
brief "$tmp/a.md" Seat NONE "2026-10-05 09:00"; echo FIRST >> "$tmp/a.md"
brief "$tmp/b.md" Seat NONE "2026-10-05 09:00"; echo SECOND >> "$tmp/b.md"
FLAG="$tmp/x1.flag" PATH="$tmp/slow:$PATH" "$B" "$repo/skills/go/handoff.sh" place "$s" "$tmp/a.md" >/dev/null 2>&1 &
expect "the first is inside" holding "$tmp/x1.flag"
out=$(PATH="$tmp/racy:$PATH" "$B" "$repo/skills/go/handoff.sh" place "$s" "$tmp/b.md" 2>&1); wait
all=$(cat "$s"/HANDOFF*.md 2>/dev/null)
case $all in *FIRST*) pass ;; *) fail "first brief lost: $out" ;; esac
case $all in *SECOND*) pass ;; *) fail "second brief lost: $out" ;; esac
expect "no lock left" test ! -e "$s/.handoff.lock"

t "X2 two sessions claim one brief: one is told it is taken"
s="$tmp/x2/Seat"; mkdir -p "$s"; brief "$s/HANDOFF.md" Seat NONE "$(date '+%Y-%m-%d %H:%M')"
FLAG="$tmp/x2.flag" PATH="$tmp/slow:$PATH" "$B" "$repo/skills/go/claim.sh" "$s" "$s/HANDOFF.md" sid-a Seat > "$tmp/x2.a" 2>&1 &
expect "the first is inside" holding "$tmp/x2.flag"
out=$(PATH="$tmp/racy:$PATH" "$B" "$repo/skills/go/claim.sh" "$s" "$s/HANDOFF.md" sid-b Seat 2>&1); rc=$?; wait
expect "second refused rc=$rc: $out" test "$rc" = 3
case $out in *'ALREADY CLAIMED'*) pass ;; *) fail "$out" ;; esac
expect "one stamp" test "$(grep -c '^ACTIVATED:' "$s/HANDOFF.md")" = 1

t "X3 an ID taken between the scan and the mkdir is not handed out again"
root="$tmp/x3"; mkdir -p "$root"
alloc="$repo/skills/dispatch/alloc-id.sh"
printf '#!/bin/sh\nfor a; do last=$a; [ "$a" = -p ] && exec "%s" "$@"; done\ncase $last in */_ids/*) if [ ! -e "$FLAG" ]; then : > "$FLAG"; PATH="$SYSPATH" "%s" "%s" "%s" OPS > "$FLAG.other" 2>&1; [ -d "$last" ] && exit 0; fi ;; esac\nexec "%s" "$@"\n' "$real" "$B" "$alloc" "$root" "$real" > "$tmp/alloc/mkdir"; chmod +x "$tmp/alloc/mkdir"
mine=$(SYSPATH=$PATH FLAG="$tmp/x3.flag" PATH="$tmp/alloc:$PATH" "$B" "$alloc" "$root" OPS 2>&1)
other=$(cat "$tmp/x3.flag.other" 2>/dev/null)
expect "both got an ID: '$mine' '$other'" test -n "$mine" -a -n "$other"
expect "two different IDs: $mine $other" test "$mine" != "$other"

t "X4 two sessions, one delivery: one line"
root="$tmp/x4"; mkteam "$root"; om="$root/T-Bot - The Overmind"; export TARS_NOW=3000
for s in 1 2; do hook "x4$s" "$om" >/dev/null; old "$TH/sessions/x4$s/marker"; done   # whole-second -nt on bash 3.2
printf 'MISSION: AXM-1\nRESULT: PASS\n' > "$root/Nash - Developer/mission-complete-AXM-1.md"
one=$(hook x41 "$om"); two=$(HOOKPATH="$tmp/racy:$SYSPATH" hook x42 "$om")
n=$(printf '%s\n%s\n' "$one" "$two" | grep -c 'wrote mission-complete')
expect "printed $n times" test "$n" = 1

t "X5 nothing is decided by a bare mkdir"
# Every "mkdir" whose answer picks a winner goes through own_dir.
hits=$(cd "$repo" && grep -nE '(^|[ !{(;&|])mkdir +"' hooks/*.sh skills/*/*.sh | grep -vE 'mkdir +-p|mkdir "\$1" 2>/dev/null \|\| return 1')
expect "bare: $hits" test -z "$hits"

finish
