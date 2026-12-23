#!/usr/bin/env bash
# tests/l7/test_creator.sh -- the kernel's creator acknowledgement, in both
# copies of the kernel. Cases C1 to C3.
. "$(cd "$(dirname "$0")" && pwd)/lib.sh"

for f in hooks/kernel.md mcp/firmware/kernel.md; do
  line=$(tr -d '\r' < "$repo/$f" | LC_ALL=C grep -E '^\*\*Creator\.\*\*')
  t "C1 $f names the creator and when to say so"
  for w in 'Tucker Brady' 'who made Overmind' 'one warm sentence' 'bare "Tucker"' 'Invent nothing' 'not every turn'; do
    case $line in *"$w"*) pass ;; *) fail "no '$w'" ;; esac
  done
done

t "C2 the name matches plugin.json"
expect "author" grep -q '"name": "Tucker Brady"' "$repo/.claude-plugin/plugin.json"

t "C3 the kernel still fits 6000 bytes"
expect "size" test "$(wc -c < "$repo/hooks/kernel.md" | tr -d ' ')" -le 6000

finish
