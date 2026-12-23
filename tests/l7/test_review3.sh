#!/usr/bin/env bash
# tests/l7/test_review3.sh -- third review: undo and guard must not lose lines a
# run did not write, and non-ASCII paths must work or fail loudly. Cases R1 to
# R10. Secret-looking values are built at runtime.
. "$(cd "$(dirname "$0")" && pwd)/lib.sh"

seat="$tmp/seats/r"; mkdir -p "$seat" "$tmp/mem"
H() { S "$@" --seat "$seat" 2>&1; }
line_in() { LC_ALL=C grep -qxF -- "$2" "$1" 2>/dev/null; }
pw="pass""word: hunter2x"
saved() { LC_ALL=C grep -rlF -- "hunter2x" "$SHARPEN_HOME" 2>/dev/null; }

t "R1 a line another writer added between two writes of one run survives undo"
f="$tmp/mem/r1.md"; printf -- '- old\n' > "$f"
H snap 20270101 "$f" >/dev/null; printf -- '- A1\n' >> "$f"; H guard 20270101 "$f" >/dev/null
printf -- '- other seat\n' >> "$f"
H snap 20270101 "$f" >/dev/null; printf -- '- A2\n' >> "$f"; H guard 20270101 "$f" >/dev/null
out=$(H undo 20270101)
expect "the other line: $out" line_in "$f" '- other seat'
case $out in *'r1.md'*'something else wrote'*) pass ;; *) fail "not listed: $out" ;; esac
expect "not remembered as taken back" test -z "$(H undone | grep -F 'other seat')"

t "R2 a file the run created, then written by another, is not deleted"
f="$tmp/mem/r2.md"
H snap 20270102 "$f" >/dev/null; printf -- '- A1\n' > "$f"; H guard 20270102 "$f" >/dev/null
printf -- '- human line\n' >> "$f"
H snap 20270102 "$f" >/dev/null; printf -- '- A2\n' >> "$f"; H guard 20270102 "$f" >/dev/null
H undo 20270102 >/dev/null
expect "still there with the line" line_in "$f" '- human line'

t "R3 a secret hit after a re-snap puts back the other writer's content"
f="$tmp/mem/r3.md"; printf -- '- old\n' > "$f"
H snap 20270103 "$f" >/dev/null; printf -- '- A1\n' >> "$f"; H guard 20270103 "$f" >/dev/null
printf -- '- typed meanwhile\n' >> "$f"
H snap 20270103 "$f" >/dev/null; printf -- '- %s\n' "$pw" >> "$f"; out=$(H guard 20270103 "$f")
expect "kept: $out" line_in "$f" '- typed meanwhile'
expect "secret gone" test -z "$(grep -F hunter2x "$f")"

t "R3b a secret hit never drops lines without a masked copy the human is told of"
f="$tmp/mem/r3b.md"
H snap 20270104 "$f" >/dev/null; printf -- '- human line\n- %s\n' "$pw" > "$f"; out=$(H guard 20270104 "$f")
copy=${out##*masked, is at }; copy=${copy%% (*}
expect "a copy is named: $out" test -f "$copy"
expect "the copy holds the other line" line_in "$copy" '- human line'
expect "no secret in any backup" test -z "$(saved)"

t "R4 undo of a deleted file names its backup"
f="$tmp/mem/r4.md"; echo precious > "$f"
H snap 20270105 "$f" >/dev/null; rm "$f"; out=$(H undo 20270105)
copy=${out##*copy from before the run is at }; copy=${copy%%$nl*}
expect "backup named: $out" test -f "$copy"
expect "backup content" line_in "$copy" precious

t "R5 undo after purge says purged, and a later guard does not delete the file"
f="$tmp/mem/r5.md"; printf '%s\nimportant\n' "$pw" > "$f"
H snap 20270106 "$f" >/dev/null; printf 'important\n' > "$f"; H guard 20270106 "$f" >/dev/null
H purge >/dev/null; out=$(H undo 20270106)
case $out in *'purged'*) pass ;; *) fail "$out" ;; esac
case $out in *unsafe*) fail "called unsafe: $out" ;; *) pass ;; esac
f="$tmp/mem/r5b.md"; printf '%s\n' "$pw" > "$f"
H snap 20270107 "$f" >/dev/null; H purge >/dev/null; printf '%s\nmine\n- %s2\n' "$pw" "$pw" > "$f"
rm -f "$SHARPEN_HOME"/*/runs/20270107/good/* 2>/dev/null
out=$(H guard 20270107 "$f")
expect "file not deleted: $out" test -f "$f"

acc=$'Jos\xc3\xa9 \xe2\x80\x94 Ada\xe2\x80\x99s \xe5\xb1\xb1'
t "R6 non-ASCII folders and file names are really backed up, guarded and undone"
i=0
for n in $'Jos\xc3\xa9 - Overmind' $'Ada \xe2\x80\x94 Overmind' $'Ada\xe2\x80\x99s Overmind' $'\xe5\xb1\xb1\xe7\x94\xb0' "$acc"; do
  i=$(( i + 1 ))
  d="$tmp/u/$n"; mkdir -p "$d"; p=$(projdir "$d"); mkdir -p "$p/memory"
  ul "$p/s.jsonl" "$(isoat $(( NOW - 60 )))" "always run the tests $i"
  out=$(S scan --seat "$d" 2>&1)
  case $out in *"always run the tests $i"*) pass ;; *) fail "$i scan: $out" ;; esac
  m=$(cd "$d" && S memdir 2>&1)
  expect "$i memdir: $m" test "$m" = "$p/memory"
  for f in "$d/rule.md" "$tmp/mem/$n.md"; do
    echo orig > "$f"
    S snap "2027020$i" "$f" --seat "$d" >/dev/null 2>&1
    printf '%s\n' "$pw" > "$f"
    S guard "2027020$i" "$f" --seat "$d" >/dev/null 2>&1
    expect "$i guard on a secret says 1" test $? = 1
    expect "$i restored" line_in "$f" orig
    echo new > "$f"; S guard "2027020$i" "$f" --seat "$d" >/dev/null 2>&1
    S undo "2027020$i" "$f" --seat "$d" >/dev/null 2>&1
    expect "$i undone" line_in "$f" orig
  done
done

t "R7 the folder name has one dash per character, two for a 4-byte one"
d="$tmp/s/"$'Jos\xc3\xa9 \xe2\x80\x94 \xf0\xa0\xae\xb7'; mkdir -p "$d"
s=$(S slug "$d")
expect "$s" test "${s##*-s-}" = 'Jos------'

t "R8 a path that cannot be converted fails loudly"
mkdir -p "$tmp/badbin"
printf '#!/bin/sh\nfor a; do l=$a; done\nprintf "%%s\\n" "$l" | LC_ALL=C sed "s/[^ -~].*//"\n' > "$tmp/badbin/cygpath"; chmod +x "$tmp/badbin/cygpath"
f="$tmp/mem/"$'r8-\xc3\xa9.md'; echo x > "$f"
out=$(PATH="$tmp/badbin:$PATH" S snap 20270108 "$f" --seat "$seat" 2>&1); rc=$?
expect "rc=$rc $out" test "$rc" != 0
case $out in *'cannot convert'*) pass ;; *) fail "quiet: $out" ;; esac

t "R9 the weekly cue reaches an accented git repository"
g="$tmp/"$'\xc3\x89quipe'; mkdir -p "$g/.git" "$g/Overmind"; : > "$g/MISSION_BOARD.md"; echo x > "$g/Overmind/BOOT.md"
main=$(projdir "$g"); mkdir -p "$main/memory"; echo x > "$main/memory/MEMORY.md"
p=$(projdir "$g/Overmind"); : > "$p/s.jsonl"
out=$(TARS_NOW=$NOW hook r9 "$g/Overmind" "$p/s.jsonl")
case $out in *'weekly dreaming due'*) pass ;; *) fail "$out" ;; esac

t "R10 the docs say what the code does"
expect "README asks for both names" test -z "$(grep -n 'asks your first name if' "$repo/README.md" "$repo/WELCOME.html")"
expect "no seal command" test -z "$(sed -n 1,20p "$repo/skills/sharpen/sharpen.sh" | grep 'seal')"

t "R11 a path past 260 characters names the same folder and file"
d="$tmp/long/$(printf 'a%.0s' {1..150})/$(printf 'b%.0s' {1..90})"; mkdir -p "$d"
s=$(S slug "$d")
expect "$s" test "$s" = "$(slug_of "$d")"
case $s in ----*) fail "long-path prefix in the name" ;; *) pass ;; esac
f="$d/rule.md"; echo orig > "$f"
S snap 20270301 "$f" --seat "$d" >/dev/null 2>&1; echo new > "$f"; S guard 20270301 "$f" --seat "$d" >/dev/null 2>&1
S undo 20270301 --seat "$d" >/dev/null 2>&1
expect "undone" line_in "$f" orig

t "R12 a file written before it was snapped is reported, checked and never silently left"
f="$tmp/mem/r12-secret.md"; printf -- '- %s\n' "$pw" > "$f"
H snap 20270302 "$tmp/mem/r12-index.md" >/dev/null
out=$(S guard 20270302 "$f" --seat "$seat" 2>&1); rc=$?
expect "secret says 1: $rc" test "$rc" = 1
case $out in *'by hand'*) pass ;; *) fail "$out" ;; esac
f="$tmp/mem/r12-new.md"; echo rule > "$f"
out=$(S guard 20270302 "$f" --seat "$seat" 2>&1); rc=$?
expect "clean says 2: $rc" test "$rc" = 2
out=$(H undo 20270302)
case $out in *'r12-new.md'*'before it was snapped'*) pass ;; *) fail "undo quiet: $out" ;; esac
expect "not deleted" test -f "$f"
case $(cat "$repo/skills/sharpen/SKILL.md" "$repo/skills/dream/SKILL.md" | grep -c 'creating or changing') in 0 | 1) fail "skills" ;; *) pass ;; esac

t "R13 header lines are not remembered as rules the human took back"
f="$tmp/mem/r13.md"
H snap 20270303 "$f" >/dev/null
printf -- '---\nname: r13\ndescription: a test\nmetadata:\n  type: feedback\n---\nAlways use tabs.\n' > "$f"
H guard 20270303 "$f" >/dev/null; H undo 20270303 >/dev/null
out=$(H undone)
case $out in *'Always use tabs.'*) pass ;; *) fail "rule missing: $out" ;; esac
case $out in *'name:'*|*'metadata:'*|*'description:'*|*---*) fail "header lines: $out" ;; *) pass ;; esac

t "R14 past 200 characters the name is cut and hashed, as Claude Code does"
tail=$(printf 'a%.0s' {1..230})$'\xc3\xa9\xf0\xa0\xae\xb7z'
if command -v cygpath >/dev/null 2>&1; then p='C:\x\'$tail; want=a-wikqkl; else p=/x/$tail; want=a-s0otlu; fi
s=$(S slug "$p")
expect "length ${#s}: ${s:199}" test "${s:199}" = "$want"

t "R15 a seat given by another spelling or without cygpath is the same seat"
printf 'command() { if [ "$1" = -v ] && [ "$2" = cygpath ]; then return 1; fi; builtin command "$@"; }\n' > "$tmp/nocyg.sh"
mkdir -p "$tmp/r15/Seat"
clean=$(cd -P "$tmp/r15/Seat" && pwd -P)
want="$SHARPEN_PROJECTS/$(printf '%s' "$clean" | sed 's/[^A-Za-z0-9]/-/g')"
mkdir -p "$want"
for spell in "$clean" "${clean%/Seat}//Seat" "${clean%/Seat}/./Seat/" "$clean/../Seat"; do
  got=$(BASH_ENV="$tmp/nocyg.sh" S memdir --seat "$spell" 2>&1)
  expect "$spell: $got" test "$got" = "$want/memory"
done

t "R16 the fork path runs one date on BSD, not a failing GNU call first"
mkdir -p "$tmp/bsd"
printf '#!/bin/sh\necho date >> "$SHIMLOG"\n[ "$1" = -d ] && exit 1\nif [ "$1" = -r ]; then e=$2; shift 2; "%s" -d "@$e" "$@" 2>/dev/null && exit 0; exec "%s" -r "$e" "$@"; fi\nexec "%s" "$@"\n' "$(command -v date)" "$(command -v date)" "$(command -v date)" > "$tmp/bsd/date"; chmod +x "$tmp/bsd/date"
mkteam "$tmp/r16"; export SHIMLOG="$tmp/r16.log"; : > "$SHIMLOG"; TH="$tmp/th16"
out=$(OSTYPE=darwin24 HOOKPATH="$tmp/bsd:$SYSPATH" TARS_SHARPEN_DATE=fork TARS_NOW=$NOW hook r16 "$tmp/r16/Nash - Developer")
n=$(grep -cx date "$SHIMLOG")
expect "date calls: $n" test "$n" = 1
case $out in *'daily sharpening due'*) pass ;; *) fail "no day worked out: $out" ;; esac

t "R17 the hook and the helper name folders the same way"
one=$(sed -n '/^claude_name() {/,/^}/p' "$SHARPEN" | tr -d '\r')
two=$(sed -n '/^claude_name() {/,/^}/p' "$repo/hooks/tars.sh" | tr -d '\r')
expect "the two copies differ" test -n "$one" -a "$one" = "$two"

t "R18 a new file the human then edited: kept, and the report says it holds more"
f="$tmp/mem/r18.md"
H snap 20270401 "$f" >/dev/null; printf 'run rule\n' > "$f"; H guard 20270401 "$f" >/dev/null
printf 'my own edit\n' >> "$f"
out=$(H undo 20270401)
expect "kept" line_in "$f" 'my own edit'
case $out in *'changes the run did not make'*'keep'*) pass ;; *) fail "$out" ;; esac
case $out in *'Read'*'before'*) pass ;; *) fail "no read-first: $out" ;; esac
case $out in *'+ run rule'*) pass ;; *) fail "run's line not listed: $out" ;; esac
case $out in *'+ my own edit'*) fail "human's line called the run's" ;; *) pass ;; esac
case $out in *'delete or edit'*) fail "offers delete" ;; *) pass ;; esac
for s in sharpen dream; do
  k=$(tr -d '\r' < "$repo/skills/$s/SKILL.md" | tr '\n' ' ')
  case $k in *'Read a kept file before'*'never offer to delete it'*) pass ;; *) fail "$s skill" ;; esac
done

finish
