#!/usr/bin/env bash
# tests/l7/test_release.sh -- OPS-092 section 4 and 1.1.1, 0.3: packaging for
# v5.2.0, with the version cases carried forward to v5.3.0. Cases P1 to P7.
. "$(cd "$(dirname "$0")" && pwd)/lib.sh"
g() { tr -d '\r' < "$repo/$1"; }

t "P1 the kernel Index names /sharpen, the kernel fits 6000 bytes, and the skills lint is green"
idx=$(g hooks/kernel.md | LC_ALL=C grep -E '^\*\*Index\.\*\*')
case $idx in *' /sharpen'*) pass ;; *) fail "no /sharpen in the Index" ;; esac
case $idx in *' /dream'*) pass ;; *) fail "no /dream in the Index" ;; esac
size=$(wc -c < "$repo/hooks/kernel.md" | tr -d ' ')
expect "kernel is $size bytes" test "$size" -le 6000
"$B" "$repo/tests/lint/skills.sh" > "$tmp/skills.out" 2>&1; rc=$?
expect "skills.sh rc=$rc: $(tail -3 "$tmp/skills.out" | tr '\n' ' ')" test "$rc" = 0

t "P2 the mcp/firmware copies equal their sources"
bad=""
cmp -s <(g hooks/kernel.md) <(g mcp/firmware/kernel.md) || bad="$bad kernel.md"
for f in "$repo"/reference/*.md; do
  n=${f##*/}
  cmp -s <(g "reference/$n") <(g "mcp/firmware/reference/$n") || bad="$bad $n"
done
for f in "$repo"/mcp/firmware/reference/*.md; do
  [ -f "$repo/reference/${f##*/}" ] || bad="$bad stale-${f##*/}"
done
expect "stale or differing:$bad" test -z "$bad"

t "P3 both versions are 5.3.0 and the marketplace metadata stays 1.0.0"
pv=$(g .claude-plugin/plugin.json | sed -n 's/.*"version": *"\([^"]*\)".*/\1/p')
expect "plugin.json: $pv" test "$pv" = 5.3.0
mv=$(g .claude-plugin/marketplace.json | sed -n 's/.*"version": *"\([^"]*\)".*/\1/p' | tr '\n' ' ')
expect "marketplace.json versions: $mv" test "$mv" = '1.0.0 5.3.0 '

t "P4 README: title, What's New order, fourteen capabilities including sharpening"
expect "title" test "$(g README.md | head -1)" = '# ai-overmind v5.3.0'
n53=$(g README.md | LC_ALL=C grep -n "^## What's New in v5.3.0" | head -1 | cut -d: -f1)
n52=$(g README.md | LC_ALL=C grep -n "^## What's New in v5.2.0" | head -1 | cut -d: -f1)
n51=$(g README.md | LC_ALL=C grep -n "^## What's New in v5.1.0" | head -1 | cut -d: -f1)
expect "5.2.0 ($n52) above 5.1.0 ($n51)" test -n "$n52" -a -n "$n51" -a "${n52:-999}" -lt "${n51:-0}"
expect "5.3.0 ($n53) above 5.2.0 ($n52)" test -n "$n53" -a "${n53:-999}" -lt "${n52:-0}"
intro=$(g README.md | sed -n '1,12p')
case $intro in *'Fourteen capabilities'*) pass ;; *) fail "intro does not say Fourteen capabilities" ;; esac
case $intro in *'Twelve capabilities'*) fail "intro still says Twelve" ;; *) pass ;; esac
case $intro in *'/sharpen'*) pass ;; *) fail "intro does not list sharpening" ;; esac

t "P5 sharpen.sh is executable in git"
if git -C "$repo" rev-parse --git-dir >/dev/null 2>&1; then
  mode=$(git -C "$repo" ls-files -s skills/sharpen/sharpen.sh | cut -d' ' -f1)
  expect "mode '$mode'" test "$mode" = 100755
else
  echo "  (P5: not a git checkout, skipped)"; pass
fi

t "P6 tests/lint/bash32.patterns is unchanged against origin/master"
if git -C "$repo" rev-parse --git-dir >/dev/null 2>&1; then
  ref=origin/master
  git -C "$repo" rev-parse -q --verify "$ref" >/dev/null 2>&1 || ref=HEAD
  expect "bash32.patterns differs from $ref" git -C "$repo" diff --quiet "$ref" -- tests/lint/bash32.patterns
else
  echo "  (P6: not a git checkout, skipped)"; pass
fi

t "P7 the grammar has 15 lines and the last three are the cues"
gl=$(g tests/l2/grammar.txt | LC_ALL=C grep -v '^$')
expect "15 lines" test "$(printf '%s\n' "$gl" | wc -l | tr -d ' ')" = 15
expect "line 13" test "$(nth "$gl" 13)" = '^TARS \(cue\): daily sharpening due\. Run /sharpen after answering the human\.$'
expect "line 14" test "$(nth "$gl" 14)" = '^TARS \(cue\): monthly sharpening due\. Run /sharpen monthly after answering the human\.$'
expect "line 15" test "$(nth "$gl" 15)" = '^TARS \(cue\): weekly dreaming due\. Run /dream after answering the human\.$'

finish
