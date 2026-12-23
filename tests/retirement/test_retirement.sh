#!/usr/bin/env bash
# The retirement switch: off by default, warns before the date, off after it.
set -u
repo=$(cd "$(dirname "$0")/../.." && pwd)
sh_bin=${BASH:-bash}
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
cp -r "$repo/hooks" "$tmp/hooks"; mkdir -p "$tmp/reference" "$tmp/team"
: > "$tmp/team/BOOT.md"
fails=0
ok() { case $2 in *"$3"*) ;; *) echo "FAIL: $1: missing '$3'"; fails=1 ;; esac; }
no() { case $2 in *"$3"*) echo "FAIL: $1: has '$3'"; fails=1 ;; esac; }
run() { printf 'retire_on=%s\nmove_to=https://meetnolan.ai\n' "$1" > "$tmp/hooks/retirement.conf"
  printf '{"cwd":"%s"}' "$tmp/team" | CLAUDE_PLUGIN_ROOT="$tmp" "$sh_bin" "$tmp/hooks/session-start.sh"; }

grep -q '^retire_on=$' "$repo/hooks/retirement.conf" || { echo "FAIL: shipped switch is not off"; fails=1; }
out=$(run ""); ok off "$out" "AI OVERMIND KERNEL"; no off "$out" "retire"
out=$(run "not-a-date"); ok malformed "$out" "AI OVERMIND KERNEL"; no malformed "$out" "retires on"
out=$(run 2999-01-01); ok soon "$out" "retires on 2999-01-01"; ok soon "$out" "AI OVERMIND KERNEL"
out=$(run 2000-01-01); ok gone "$out" "IS RETIRED"; no gone "$out" "AI OVERMIND KERNEL"
out=$(printf '{"cwd":"%s","session_id":"r1","prompt":"hi"}' "$tmp/team" |
  TARS_HOME="$tmp/tars" "$sh_bin" "$tmp/hooks/tars.sh"); rc=$?
[ $rc -eq 0 ] && [ -z "$out" ] && [ ! -e "$tmp/tars" ] || { echo "FAIL: tars not off after the date (rc $rc)"; fails=1; }

# The sharpening and dreaming cues: raised while the switch is off (the control),
# none after the date.
mkdir -p "$tmp/team/T-Bot - The Overmind" "$tmp/chat/memory"
: > "$tmp/team/MISSION_BOARD.md"; : > "$tmp/team/T-Bot - The Overmind/BOOT.md"
: > "$tmp/chat/memory/MEMORY.md"; : > "$tmp/chat/s.jsonl"
jp() { if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else printf '%s' "$1"; fi; }
turn() { printf 'retire_on=%s\n' "$1" > "$tmp/hooks/retirement.conf"
  printf '{"cwd":"%s","transcript_path":"%s","session_id":"%s","prompt":"hi"}' \
    "$(jp "$tmp/team/T-Bot - The Overmind")" "$(jp "$tmp/chat/s.jsonl")" "$2" |
    HOME="$tmp/home" TARS_HOME="$tmp/$2" TARS_COLLECTIVE_SYNC=1 "$sh_bin" "$tmp/hooks/tars.sh"; }
out=$(turn "" on1)
ok control "$out" "daily sharpening due"; ok control "$out" "monthly sharpening due"; ok control "$out" "weekly dreaming due"
out=$(turn 2000-01-01 off1)
[ -z "$out" ] || { echo "FAIL: cues after the retire date: $out"; fails=1; }
exit $fails
