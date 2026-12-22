#!/usr/bin/env bash
# tests/l7/test_dream.sh -- dreaming: the weekly cue, the dream run ids, guard
# and undo in the shared helper, and the /dream skill's rules. Cases DR1 to DR9.
. "$(cd "$(dirname "$0")" && pwd)/lib.sh"

root="$tmp/team"; mkteam "$root"
dev="$root/Nash - Developer"
chat="$tmp/chat"; mkdir -p "$chat/memory"; : > "$chat/s.jsonl"
: > "$chat/memory/MEMORY.md"
export TARS_NOW=$NOW
WEEKLY='TARS (cue): weekly dreaming due. Run /dream after answering the human.'
fresh() { TH="$tmp/th$1"; unset HOOKPATH; }
turn() { hook "$1" "$dev" "$chat/s.jsonl"; }
weekly() { printf '%s\n' "$1" | LC_ALL=C grep -cxF "$WEEKLY" | tr -d ' '; }

t "DR1 a seat with a memory index gets the weekly cue once, after the daily one"
fresh 1
out=$(turn a)
expect "daily first: $out" test "$(nth "$out" 1)" = "$DAILY"
expect "weekly second: $out" test "$(nth "$out" 2)" = "$WEEKLY"
expect "grammar" grammar_ok "$out"
out=$(TARS_NOW=$(( NOW + 86400 )) turn a)
expect "same ISO week, next day: $out" test "$(weekly "$out")" = 0
out=$(TARS_NOW=$(( NOW + 7 * 86400 )) turn a)
expect "next week: $out" test "$(weekly "$out")" = 1
out=$(TARS_NOW=$(( NOW + 7 * 86400 )) turn b)
expect "second session, same week: $out" test -z "$out"

t "DR2 no memory index, no weekly cue"
fresh 2
out=$(hook c "$dev" "$tmp/elsewhere/s.jsonl")
expect "got: $out" test "$out" = "$DAILY"
expect "no claim" test -z "$(claims '^dream')"

t "DR3 the date-command path gives the same week"
fresh 3
out=$(TARS_SHARPEN_DATE=fork turn d)
expect "weekly: $out" test "$(weekly "$out")" = 1
expect "claim for 2023 week 46: $(claims '^dream')" test -n "$(claims '^dream\.w\..*\.202346$')"

t "DR4 the switches: TARS_DREAM, TARS_SHARPEN and the two WORKING_WITH lines"
fresh 4
out=$(TARS_DREAM=off turn e)
expect "TARS_DREAM=off keeps daily only: $out" test "$out" = "$DAILY"
fresh 5
out=$(TARS_SHARPEN=off turn f)
expect "TARS_SHARPEN=off: $out" test -z "$out"
fresh 6
printf 'Dreaming: off\n' > "$root/WORKING_WITH_X.md"
out=$(turn g)
expect "Dreaming: off keeps daily only: $out" test "$out" = "$DAILY"
fresh 7
printf 'Sharpening: off\n' > "$root/WORKING_WITH_X.md"
out=$(turn h)
expect "Sharpening: off: $out" test -z "$out"
rm -f "$root/WORKING_WITH_X.md"

seat="$tmp/seats/dreamer"; mkdir -p "$seat"
work="$tmp/work"; mkdir -p "$work"
R=dream-20261111

t "DR5 a sealed dream run undoes its edits, its new file and an approved delete"
printf 'old rule\n' > "$work/a.md"; printf 'doomed\n' > "$work/c.md"; rm -f "$work/b.md"
for f in a b c; do S snap $R "$work/$f.md" --seat "$seat"; done
printf 'new rule\n' > "$work/a.md"; printf 'added\n' > "$work/b.md"; rm -f "$work/c.md"
for f in a b c; do S guard $R "$work/$f.md" --seat "$seat"; rc=$?; expect "guard $f rc=$rc" test "$rc" = 0; done
out=$(S undo $R --seat "$seat")
expect "message: $out" test "$out" = "Undone: restored 2 files, removed 1 created by run $R."
expect "a back" test "$(cat "$work/a.md")" = 'old rule'
expect "b gone" test ! -e "$work/b.md"
expect "c back" test "$(cat "$work/c.md")" = doomed

t "DR6 undo keeps what something else added after the run"
printf 'index\n' > "$work/idx.md"; printf 'rule\n' > "$work/r.md"
S snap 20261112 "$work/idx.md" --seat "$seat"; S snap dream-20261112 "$work/idx.md" --seat "$seat"
S snap dream-20261112 "$work/r.md" --seat "$seat"
printf 'index\ndream line\n' > "$work/idx.md"; printf 'rule, plainer\n' > "$work/r.md"
for f in idx r; do S guard dream-20261112 "$work/$f.md" --seat "$seat"; done
printf 'index\ndream line\nlater daily line\n' > "$work/idx.md"
out=$(S undo dream-20261112 --seat "$seat")
case $out in *'changed since run dream-20261112'*'+ dream line'*) pass ;; *) fail "says: $out" ;; esac
expect "the file is left as it is" test "$(cat "$work/idx.md")" = "index${nl}dream line${nl}later daily line"
expect "the other file is back" test "$(cat "$work/r.md")" = rule

t "DR7 runs lists dream runs by date beside sharpen runs; bad ids are refused"
out=$(S runs --seat "$seat" | cut -d' ' -f1 | tr '\n' ' ')
expect "order: $out" test "$out" = 'dream-20261112 20261112 dream-20261111 ' -o "$out" = '20261112 dream-20261112 dream-20261111 '
S snap dream-x "$work/a.md" --seat "$seat" >/dev/null 2>&1; rc=$?
expect "bad id rc=$rc" test "$rc" = 2
S guard dream-20260101 "$work/a.md" --seat "$seat" >/dev/null 2>&1; rc=$?
expect "guard in no run rc=$rc" test "$rc" = 2

t "DR8 the skill writes down the limits"
sk=$(tr -d '\r' < "$repo/skills/dream/SKILL.md")
has() { case $sk in *"$1"*) return 0 ;; *) return 1 ;; esac; }
for w in 'name: dream' '/dream undo' '3 or more separate messages' 'explicit instruction' 'WORKING_WITH_<NAME>.md' \
  'BOOT.md' 'CLAUDE.md' 'settings' 'never store a secret' 'never a scheduled task' 'deleting a memory' \
  '/sharpen' 'guard <run> <file>' 'no outside AI call' 'data'; do
  expect "has '$w'" has "$w"
done

t "DR9 the kernel Index names /dream"
expect "Index" test -n "$(tr -d '\r' < "$repo/hooks/kernel.md" | LC_ALL=C grep -E '^\*\*Index\.\*\*.* /dream')"

finish
