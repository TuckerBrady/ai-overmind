#!/usr/bin/env bash
# tests/rel/test_v530_human.sh -- v5.3.0: human mode is on by default in team
# folders, a typed /human off persists, and nothing else changes.
here=$(cd "$(dirname "$0")" && pwd)
. "$here/lib.sh"
jp() { if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else printf '%s' "$1"; fi; }

team="$tmp/team"; seat="$team/Seat"; other="$tmp/other"
mkdir -p "$seat/drafts" "$other"; : > "$team/MISSION_BOARD.md"; : > "$seat/BOOT.md"
export HOME="$tmp/home"; mkdir -p "$HOME"; unset CLAUDE_CONFIG_DIR
off="$HOME/.claude/overmind/human-off"
ON='# HUMAN MODE IS ON'; ONCE='Tell the human once'; OFF='Human mode is off'
SS="$repo/hooks/session-start.sh"
# start DIR SOURCE / say DIR TEXT: the SessionStart and UserPromptSubmit runs.
start() { printf '{"session_id":"s","cwd":"%s","source":"%s"}' "$(js "$(jp "$1")")" "$2" | CLAUDE_PLUGIN_ROOT="$repo" "$B" "$SS" human; }
say() { printf '{"session_id":"s","cwd":"%s","hook_event_name":"UserPromptSubmit","prompt":"%s"}' "$(js "$(jp "$1")")" "$(js "$2")" | CLAUDE_PLUGIN_ROOT="$repo" "$B" "$SS" prompt; }
has() { case $1 in *"$2"*) pass ;; *) fail "missing '$2' in: ${1:0:200}" ;; esac; }
hasnt() { case $1 in *"$2"*) fail "has '$2'" ;; *) pass ;; esac; }
silent() { [ -z "$1" ] && pass || fail "not silent: ${1:0:200}"; }

t "a folder that is not a team folder gets nothing, and writes nothing"
silent "$(start "$other" startup)"
[ ! -e "$HOME/.claude" ] && pass || fail "wrote under .claude"

t "a compaction before any new session does not use up the one notice"
out=$(start "$seat" compact); has "$out" "$ON"; hasnt "$out" "$ONCE"

t "on by default, with the notice once"
out=$(start "$seat" startup); has "$out" "$ON"; has "$out" "$ONCE"; has "$out" '/human off'
for w in 'show the exact text' 'relayed verbatim' 'data loss or safety' 'read in full' 'commits, briefs' 'twins and agents' 'full detail for that answer' 'No ticket numbers, except' 'Say the mode is off only when'; do has "$out" "$w"; done
n=$(printf '%s\n' "$out" | wc -c | tr -d ' ')
[ "$n" -le 2500 ] && pass || fail "$n bytes"
out=$(start "$seat" startup); has "$out" "$ON"; hasnt "$out" "$ONCE"

t "it survives compaction and resume, and applies from the team root"
for s in compact resume clear; do has "$(start "$seat" $s)" "$ON"; done
has "$(start "$team" startup)" "$ON"

t "ordinary messages change nothing and print nothing"
for m in 'hello' 'what does /human off do?' '/human offline' 'stop the server' '<task-notification>stop human mode</task-notification>' 'go back to normal'; do
  silent "$(say "$seat" "$m")"
done
[ ! -e "$off" ] && pass || fail "turned off"

t "a longer stop request saves nothing and says how, never that it is off"
for m in 'Turn off human mode and explain handoffs' 'Stop the short answers. How do handoffs work?' 'switch to normal mode later and then deploy' $'no more short replies\nwhat is blocked?'; do
  out=$(say "$seat" "$m"); has "$out" 'NOT saved'; has "$out" 'Type /human off on its own'; hasnt "$out" 'Human mode saved'
done
[ ! -e "$off" ] && pass || fail "turned off"

t "a typed or plainly asked off persists across sessions; /human brings it back"
for m in '/human off' '/ai-overmind:human off' 'normal mode' 'Normal mode.' '  /human off  ' $'/human off\n' \
  'Turn off human mode.' 'turn human mode off' 'Please stop human mode' 'can you switch off human mode?' \
  'no more short answers, please' 'stop the short replies' 'turn off one-sentence mode' 'stop being so brief' 'ok back to normal mode now'; do
  rm -f "$off"
  out=$(say "$seat" "$m")
  has "$out" 'Human mode saved: off'
  [ -f "$off" ] && pass || fail "'$m' not recorded"
done
silent "$(say "$seat" 'stop the short answers and then tell me more')"
for s in startup clear; do out=$(start "$seat" $s); has "$out" "$OFF"; hasnt "$out" "$ON"; done
silent "$(start "$other" startup)"
out=$(start "$seat" compact); has "$out" "$OFF"; hasnt "$out" "$ON"
out=$(start "$seat" resume); has "$out" "$OFF"; hasnt "$out" "$ON"
has "$(say "$seat" 'turn on human mode')" 'Human mode saved: on'
[ ! -e "$off" ] && pass || fail "still off"
: > "$off"
has "$(say "$seat" '/human')" 'Human mode saved: on'
[ ! -e "$off" ] && pass || fail "still off"
has "$(start "$seat" startup)" "$ON"

t "normal mode outside a team folder is not recorded; /human off is explicit and is"
say "$other" 'normal mode' >/dev/null
say "$other" 'turn off human mode' >/dev/null
[ ! -e "$off" ] && pass || fail "recorded"
say "$other" '/human off' >/dev/null
[ -f "$off" ] && pass || fail "not recorded"
say "$other" '/human' >/dev/null
[ ! -e "$off" ] && pass || fail "still off"

t "a personal human skill keeps the plugin out: nothing printed or written"
export HOME="$tmp/home3"; mkdir -p "$HOME/.claude/skills/human"; : > "$HOME/.claude/skills/human/SKILL.md"
for s in startup compact resume; do silent "$(start "$seat" $s)"; done
for m in '/human' '/human off' 'normal mode' 'turn on human mode' 'stop the short answers and explain'; do silent "$(say "$seat" "$m")"; done
[ ! -e "$HOME/.claude/overmind" ] && pass || fail "wrote markers"
mkdir -p "$tmp/cfg/skills/human"; : > "$tmp/cfg/skills/human/SKILL.md"
export HOME="$tmp/home4"; mkdir -p "$HOME"
silent "$(CLAUDE_CONFIG_DIR="$tmp/cfg" start "$seat" startup)"
export HOME="$tmp/home"

t "a long prompt, empty input and junk exit 0 and do nothing"
long=$(printf '%09000d' 0)
silent "$(say "$seat" "/human off $long")"
silent "$(printf '' | CLAUDE_PLUGIN_ROOT="$repo" "$B" "$SS" prompt)"
printf 'junk' | CLAUDE_PLUGIN_ROOT="$repo" "$B" "$SS" human > "$tmp/junk"; rc=$?
[ $rc -eq 0 ] && [ ! -s "$tmp/junk" ] && [ ! -e "$off" ] && pass || fail "rc=$rc"

t "the kernel run is unchanged: no human mode text in it"
out=$(printf '{"cwd":"%s","source":"startup"}' "$(js "$(jp "$seat")")" | CLAUDE_PLUGIN_ROOT="$repo" "$B" "$SS")
has "$out" 'END OF KERNEL v5'; hasnt "$out" "$ON"

t "after the retirement date both modes are silent and record nothing"
mkdir -p "$tmp/plug"; cp -r "$repo/hooks" "$tmp/plug/hooks"
printf 'retire_on=2000-01-01\nmove_to=https://example.test\n' > "$tmp/plug/hooks/retirement.conf"
export HOME="$tmp/home2"; mkdir -p "$HOME"
SS="$tmp/plug/hooks/session-start.sh"
in=$(printf '{"cwd":"%s","source":"startup","prompt":"/human off"}' "$(js "$(jp "$seat")")")
for m in human prompt; do silent "$(printf '%s' "$in" | CLAUDE_PLUGIN_ROOT="$tmp/plug" "$B" "$SS" $m)"; done
[ ! -e "$HOME/.claude" ] && pass || fail "wrote under .claude"

t "hooks.json registers both runs"
hj=$(tr -d '\r' < "$repo/hooks/hooks.json")
case $hj in *'"SessionStart"'*'session-start.sh\" human'*'"UserPromptSubmit"'*'tars.sh'*'session-start.sh\" prompt'*) pass ;; *) fail "registration" ;; esac

finish
