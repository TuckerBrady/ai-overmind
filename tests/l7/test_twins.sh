#!/usr/bin/env bash
# tests/l7/test_twins.sh -- OPS-092 v1.1 section 2.10: splinter-twin spawns
# counted per role, the evidence for the monthly "make it a permanent seat"
# proposal (3 or more spawns in 30 days). Cases W1 to W8.
. "$(cd "$(dirname "$0")" && pwd)/lib.sh"

root="$tmp/team"
mkdir -p "$root/T-Bot - The Overmind" "$root/Vaughn - Quality Assurance" "$root/Nash - Developer" "$root/_Team"
for d in "T-Bot - The Overmind" "Vaughn - Quality Assurance" "Nash - Developer" "_Team"; do printf '# BOOT\n' > "$root/$d/BOOT.md"; done
DAY=86400
D() { isoat $(( NOW - $1 )); }

o=$(projdir "$root/T-Bot - The Overmind")
n=$(projdir "$root/Nash - Developer")
_t=$(projdir "$root/_Team")
# Vaughn twins: twice by folder name, once by seat name only; one more is a
# repeat of the same tool_use id (a transcript writes a block more than once).
twin "$o/s1.jsonl" "$(D 3600)" toolu_v1 'QA gate' 'You are a splinter twin of Vaughn (SKEPTIC). Folder: C:/x/Vaughn - Quality Assurance. Review.'
twin "$o/s1.jsonl" "$(D 3600)" toolu_v1 'QA gate' 'You are a splinter twin of Vaughn (SKEPTIC). Folder: C:/x/Vaughn - Quality Assurance. Review.'
twin "$n/s1.jsonl" "$(D $(( 2 * DAY )))" toolu_v2 'QA tests' 'You are a splinter twin of Vaughn, QA. Folder: C:/x/Vaughn - Quality Assurance.'
twin "$o/s2.jsonl" "$(D $(( 3 * DAY )))" toolu_v3 'QA again' 'You are a splinter twin of **vaughn** / SKEPTIC. Report to C:/x/T-Bot - The Overmind/INBOX.md.'
# A role with no seat: three spawns on two days, one outside the window.
twin "$o/s1.jsonl" "$(D 7200)" toolu_s1 'Security review' 'You are a splinter twin of a Security Reviewer, appsec. Look.'
twin "$o/s2.jsonl" "$(D 7300)" toolu_s2 'Security review 2' 'You are a splinter twin of a security reviewer. Look again.'
twin "$n/s2.jsonl" "$(D $(( 4 * DAY )))" toolu_s3 'sec' 'You are a splinter twin of a Security Reviewer: one more.'
twin "$n/old.jsonl" "$(D $(( 40 * DAY )))" toolu_s4 'sec old' 'You are a splinter twin of a Security Reviewer.'
# Not twins: a general-purpose agent, a user line that quotes a spawn, and a
# twin spawned from a non-seat folder (_Team is skipped).
twin "$o/s1.jsonl" "$(D 500)" toolu_g1 'build' 'You are a splinter twin of Pierce.' general-purpose
ul "$o/s1.jsonl" "$(D 400)" 'look: \"name\":\"Agent\",\"subagent_type\":\"ai-overmind:splinter-twin\"'
twin "$_t/s1.jsonl" "$(D 300)" toolu_t1 'x' 'You are a splinter twin of Pierce.'

t "W1 one line per role, tab-separated, five fields, sorted"
out=$(S twins --root "$root" 2>/dev/null); rc=$?
expect "rc=$rc" test "$rc" = 0
expect "two lines: $out" test "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" = 2
expect "five fields" test "$(printf '%s\n' "$out" | awk -F'\t' 'NF != 5' | wc -l | tr -d ' ')" = 0
expect "sorted: seat rows after other rows" test "$(printf '%s\n' "$out" | cut -f1 | tr '\n' '|')" = 'other|seat|'

t "W2 a twin of a seat is counted under that seat, once per tool_use id"
line=$(printf '%s\n' "$out" | LC_ALL=C grep '^seat')
expect "vaughn: $line" test "$line" = "seat${tab}Vaughn - Quality Assurance${tab}3${tab}3${tab}$(D 3600 | cut -c1-10)"

t "W3 a twin of a role with no seat is counted by role, case folded, in the window"
line=$(printf '%s\n' "$out" | LC_ALL=C grep '^other')
expect "security: $line" test "$line" = "other${tab}security reviewer${tab}3${tab}2${tab}2023-11-14"

t "W4 general-purpose agents, quoted text and non-seat folders never count"
expect "no pierce" test -z "$(printf '%s\n' "$out" | LC_ALL=C grep -i pierce)"

t "W5 the window follows --days (default 30)"
out60=$(S twins --root "$root" --days 60 2>/dev/null)
line=$(printf '%s\n' "$out60" | LC_ALL=C grep '^other')
expect "60 days: $line" test "$line" = "other${tab}security reviewer${tab}4${tab}3${tab}2023-11-14"
out1=$(S twins --root "$root" --days 1 2>/dev/null)
expect "1 day: $out1" test "$(printf '%s\n' "$out1" | cut -f1,3 | tr '\n' '|')" = "other${tab}2|seat${tab}1|"

t "W6 no spawns prints nothing and exits 0"
empty="$tmp/empty"; mkdir -p "$empty/A - B"; printf '# BOOT\n' > "$empty/A - B/BOOT.md"
out=$(S twins --root "$empty" 2>/dev/null); rc=$?
expect "rc=$rc out='$out'" test "$rc" = 0 -a -z "$out"

t "W7 a secret in a role name never reaches stdout"
twin "$o/s3.jsonl" "$(D 100)" toolu_k1 'k' "You are a splinter twin of $(sec_akia) bot."
out=$(S twins --root "$root" 2>&1)
expect "no AKIA run" test -z "$(printf '%s\n' "$out" | LC_ALL=C grep -E 'AKIA[0-9A-Z]{16}')"
expect "no lowercase akia run" test -z "$(printf '%s\n' "$out" | LC_ALL=C grep -iE 'akia[0-9a-z]{16}')"

t "W9 the prompt ends at its closing quote: a cwd later on the line is not the prompt"
r9="$tmp/team9"; mkdir -p "$r9/T-Bot - The Overmind" "$r9/Vaughn - QA"
for d in "T-Bot - The Overmind" "Vaughn - QA"; do printf '# BOOT\n' > "$r9/$d/BOOT.md"; done
p9=$(projdir "$r9/T-Bot - The Overmind")
for i in 1 2 3; do
  printf '{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"toolu_c%s","name":"Agent","input":{"description":"d","subagent_type":"ai-overmind:splinter-twin","prompt":"You are a splinter twin of a security reviewer"}}]},"cwd":"C:\\\\x\\\\T-Bot - The Overmind","timestamp":"%s"}\n' "$i" "$(D 100)" >> "$p9/s.jsonl"
done
printf '{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"toolu_c9","name":"Agent","input":{"description":"d","subagent_type":"ai-overmind:splinter-twin","prompt":"Splinter twin of Vaughn"}}]},"cwd":"C:\\\\x\\\\T-Bot - The Overmind","timestamp":"%s"}\n' "$(D 100)" >> "$p9/s.jsonl"
out=$(S twins --root "$r9" 2>/dev/null)
expect "security reviewer is other x3: $out" test -n "$(printf '%s\n' "$out" | LC_ALL=C grep -x "other${tab}security reviewer${tab}3${tab}1${tab}.*")"
expect "a prompt that ends on the name credits that seat: $out" test -n "$(printf '%s\n' "$out" | LC_ALL=C grep "^seat${tab}Vaughn - QA${tab}1${tab}")"
expect "the spawning seat is not credited" test -z "$(printf '%s\n' "$out" | LC_ALL=C grep 'T-Bot')"

t "W8 bad usage exits 2"
for args in "twins" "twins --root $root --days 0" "twins --root $root --days 367" "twins --root $root --seat x" "twins --root $root extra"; do
  S $args >/dev/null 2>&1; rc=$?
  expect "'$args' (rc=$rc)" test "$rc" = 2
done
S twins --root "$tmp/nope" >/dev/null 2>&1; rc=$?
expect "missing root (rc=$rc)" test "$rc" = 1

finish
