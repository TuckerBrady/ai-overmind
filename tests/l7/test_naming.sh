#!/usr/bin/env bash
# tests/l7/test_naming.sh -- Overmind naming: "<First> <Last>'s Overmind" for
# new teams, one question for existing teams, identifiers never renamed.
# Cases M1 to M6. Names here are made up.
. "$(cd "$(dirname "$0")" && pwd)/lib.sh"
text() { tr -d '\r' < "$repo/$1"; }
has() { case $(text "$1") in *"$2"*) return 0 ;; *) return 1 ;; esac; }
OFFICIAL="Sam Rivera's Overmind"

t "M1 no initial-bot name is offered anywhere a team is built from"
hits=$(cd "$repo" && LC_ALL=C grep -rnE '\[FirstInitial\]|[Ff]irst initial|\[Name\]-Bot|(^|[^A-Za-z-])[A-Z]-Bot' \
  skills reference mcp/firmware mcp/README.md mcp/main.go mcp/server.go hooks README.md WELCOME.html)
expect "found: $(printf '%s' "$hits" | head -3)" test -z "$hits"

t "M2 new teams get the official name and an optional nickname"
for f in reference/activation.md reference/team-building.md mcp/firmware/reference/activation.md mcp/firmware/reference/team-building.md; do
  expect "$f: official form" has "$f" "'s Overmind"
  expect "$f: nickname" has "$f" 'nickname'
done
expect "engage asks first and last" has skills/engage/SKILL.md 'first and last name'
expect "template line" has reference/team-building.md 'Official name:'
for f in hooks/kernel.md mcp/firmware/kernel.md; do
  expect "$f names rule" test -n "$(text "$f" | LC_ALL=C grep -E '^\*\*Names\.\*\*.*nickname.*seat identifiers')"
done
expect "roster keeps identifiers" has skills/roster/SKILL.md 'Official name:'

t "M3 an existing Overmind is asked once and no file of theirs is edited"
export HOME="$tmp/home"
root="$tmp/team"; om="$root/Overmind"; dev="$root/Dev"; mkdir -p "$om" "$dev"
: > "$root/MISSION_BOARD.md"; printf '# BOOT\nYou are the Overmind.\n' > "$om/BOOT.md"; printf '# BOOT\nYou report to the Overmind.\n' > "$dev/BOOT.md"
cp "$om/BOOT.md" "$tmp/boot.orig"
start() { printf '{"session_id":"s","cwd":"%s","source":"startup"}' "$(jpath "$1")" | CLAUDE_PLUGIN_ROOT="$repo" "$B" "$repo/hooks/session-start.sh"; }
out=$(start "$dev")
case $out in *'Overmind naming'*) fail "a specialist was told" ;; *) pass ;; esac
out=$(start "$om")
case $out in *'Overmind naming'*'first and last name'*'nickname'*'Only on their yes'*'change-log'*'# AI OVERMIND KERNEL'*'END OF KERNEL v5') pass ;; *) fail "notice: ${out:0:200}" ;; esac
out=$(start "$om")
case $out in *'Overmind naming'*) pass ;; *) fail "ignored once, not asked again" ;; esac
out=$(start "$om")
case $out in *'Overmind naming'*'naming-answer.txt'*) pass ;; *) fail "no third ask" ;; esac
out=$(start "$om")
case $out in *'Overmind naming'*) fail "asked a fourth time" ;; *) pass ;; esac
out=$(start "$root")
case $out in *'Overmind naming'*) fail "asked again from the root" ;; *) pass ;; esac
expect "boot layer untouched" cmp -s "$om/BOOT.md" "$tmp/boot.orig"
expect "nothing new in the team folder" test "$(find "$root" -type f | wc -l | tr -d ' ')" = 3

t "M4 from the team root the question comes too, and a named Overmind is never asked"
export HOME="$tmp/home2"
out=$(start "$root")
case $out in *'Overmind naming'*) pass ;; *) fail "no notice from the root" ;; esac
export HOME="$tmp/home3"
printf 'Official name: %s\n' "$OFFICIAL" >> "$om/BOOT.md"
out=$(start "$om")
case $out in *'Overmind naming'*) fail "asked a named Overmind" ;; *) pass ;; esac

t "M4b a name already written in words is not asked about; a letter-bot one is"
printf '# BOOT\nYour official name is **%s**. You are an Overmind.\n' "$OFFICIAL" > "$om/BOOT.md"
export HOME="$tmp/home4"
out=$(start "$om")
case $out in *'Overmind naming'*) fail "asked although the name is written" ;; *) pass ;; esac
printf '# BOOT\nYour official name is S-unit. You are an Overmind.\n' > "$om/BOOT.md"
out=$(start "$om")
case $out in *'Overmind naming'*) pass ;; *) fail "not asked without the form" ;; esac

t "M4c a compaction or resume uses up no ask, and a recorded no stops it"
export HOME="$tmp/home5"
src() { printf '{"session_id":"s","cwd":"%s","source":"%s"}' "$(jpath "$om")" "$1" | CLAUDE_PLUGIN_ROOT="$repo" "$B" "$repo/hooks/session-start.sh"; }
for s in compact resume compact resume; do
  case $(src $s) in *'Overmind naming'*) fail "asked on $s" ;; *) pass ;; esac
done
case $(src startup) in *'Overmind naming'*) pass ;; *) fail "startup did not ask" ;; esac
out=$(HOME="$tmp/home12" src startup)
case $out in *'word no into '*'/Overmind/naming-answer.txt'*) pass ;; *) fail "no place for a no: ${out:0:300}" ;; esac
case $out in *'word'*'into '*'.claude'*) fail "the model is told to write under .claude" ;; *) pass ;; esac
echo no > "$om/naming-answer.txt"
case $(src startup) in *'Overmind naming'*) fail "asked after a no" ;; *) pass ;; esac
rm -f "$om/naming-answer.txt"

t "M4d sharpening cues wait while the question is open, and only then"
export HOME="$tmp/home6"
printf '# BOOT\nYou are the Overmind.\n' > "$om/BOOT.md"
start "$om" >/dev/null
turn() { TARS_NOW=$NOW hook "${1:-s}" "$om"; }
case $(turn) in *sharpening*) fail "cue over the question" ;; *) pass ;; esac
case $(turn other) in *'daily sharpening due'*) pass ;; *) fail "another session was held" ;; esac
export HOME="$tmp/home7"; TH="$tmp/th7"
start "$om" >/dev/null
echo no > "$om/naming-answer.txt"
case $(turn) in *'daily sharpening due'*) pass ;; *) fail "held after a no" ;; esac
rm -f "$om/naming-answer.txt"
export HOME="$tmp/home8"; TH="$tmp/th8"
start "$om" >/dev/null
for i in 1 2 3 4 5; do case $(turn) in *sharpening*) fail "cue at turn $i" ;; *) pass ;; esac; done
case $(turn) in *'daily sharpening due'*) pass ;; *) fail "held for good" ;; esac
export HOME="$tmp/home9"; TH="$tmp/th9"
start "$om" >/dev/null
printf 'Official name: %s\n' "$OFFICIAL" >> "$om/BOOT.md"
case $(turn) in *'daily sharpening due'*) pass ;; *) fail "held after a yes" ;; esac

t "M4e an Overmind in a folder without the word is asked; no letter-bot name is offered"
export HOME="$tmp/home10"
t2="$tmp/team2"; mkdir -p "$t2/SamBot" "$t2/Dev"; : > "$t2/MISSION_BOARD.md"
printf '# BOOT\nYou are S-unit, Overmind on Sam%ss team.\n' "'" > "$t2/SamBot/BOOT.md"
printf '# BOOT\nYou report to the Overmind.\n' > "$t2/Dev/BOOT.md"
out=$(start "$t2")
case $out in *'Overmind naming'*'SamBot/BOOT.md'*) pass ;; *) fail "no question: ${out:0:120}" ;; esac
case $out in *'never offer'*'initial'*) pass ;; *) fail "letter-bot nickname not excluded" ;; esac
export HOME="$tmp/home11"
case $(start "$t2/Dev") in *'Overmind naming'*) fail "a specialist was asked" ;; *) pass ;; esac

t "M5 the Collective scripts keep working: the official name is never a label"
. "$repo/skills/collective/lib.sh"
expect "an apostrophe is not a label" test "$(label_ok "$OFFICIAL" && echo ok || echo no)" = no
expect "the handle is a label" label_ok sam-rivera
mkdir -p "$tmp/posts"
out=$("$B" "$repo/skills/collective/post-name.sh" "$tmp/posts" sam-rivera INFO hello 2>&1); rc=$?
expect "post name rc=$rc $out" test "$rc" = 0
for f in skills/collective/SKILL.md skills/assimilate/SKILL.md; do
  expect "$f says so" has "$f" 'never the official name'
done

finish
