#!/usr/bin/env bash
# tests/l7/lib.sh: helpers for the L7 (sharpening, OPS-092) tests. Sourced by
# tests/l7/*.sh only.
#
# Provides: the t/pass/fail/finish counters, a temp dir removed on exit, a
# private HOME and private state seams (nothing touches the real ~/.claude), the
# TARS hook driver and PATH shims, a team fixture, transcript line writers, and
# runtime builders for secret-looking strings (none is ever committed whole).

set -u
here=$(cd "$(dirname "$0")" && pwd)
repo=${here%/tests/l7}
l2=$repo/tests/l2
TARS=${TARS_UNDER_TEST:-$repo/hooks/tars.sh}
SHARPEN=$repo/skills/sharpen/sharpen.sh
B=${BASH:-bash}
ok=0 no=0 name=""
t() { name=$1; }
pass() { ok=$(( ok + 1 )); }
fail() { no=$(( no + 1 )); echo "  FAIL: $name: $1"; }
# expect DESC COMMAND...: pass when the command succeeds.
expect() { local d=$1; shift; if "$@"; then pass; else fail "$d"; fi; }
finish() {
  if [ "$no" -eq 0 ]; then echo "PASS ${0##*/} ($ok cases)"; else echo "FAIL ${0##*/} ($no of $(( ok + no )))"; fi
  [ "$no" -eq 0 ]
}

tmp=$(mktemp -d "${TMPDIR:-/tmp}/ovm.XXXXXX") || exit 1
# The real path, as Claude Code resolves a working directory: macOS has a
# symlinked, slash-ended TMPDIR.
tmp=$(cd -P "$tmp" && pwd -P) || exit 1
trap 'rm -rf "$tmp"' EXIT
cd "$tmp" || exit 1
export LC_ALL=C TZ=UTC
export HOME="$tmp/home"; mkdir -p "$HOME"
unset TARS_NOW TARS_SHARPEN TARS_SHARPEN_DATE TARS_HOME SHARPEN_HOME SHARPEN_PROJECTS SHARPEN_NOW
export TARS_COLLECTIVE_SYNC=1
export SHARPEN_HOME="$tmp/sharpen" SHARPEN_PROJECTS="$tmp/projects"
# Epoch 1700000000 is 2023-11-14 22:13:20 UTC.
NOW=1700000000
export SHARPEN_NOW=$NOW
TH="$tmp/tarshome"
SYSPATH=$PATH
cr=$'\r' tab=$'\t' nl=$'\n'

# ---------------------------------------------------------------- dates
# stamp EPOCH FORMAT: the date in the local zone (TZ=UTC here), GNU or BSD date.
stamp() {
  local s
  s=$(date -d "@$1" "$2" 2>/dev/null) && [ -n "$s" ] && { printf '%s' "$s"; return 0; }
  date -r "$1" "$2"
}
# isoat EPOCH: YYYY-MM-DDTHH:MM:SSZ.
isoat() { stamp "$1" +%Y-%m-%dT%H:%M:%SZ; }
# age_days PATH DAYS: set the mtime of PATH to DAYS days before the real clock.
age_days() { touch -t "$(stamp $(( $(date +%s) - $2 * 86400 )) +%Y%m%d%H%M)" "$1"; }

# ---------------------------------------------------------------- TARS
# jpath PATH: the path as a JSON string body (Windows form under Git Bash).
jpath() {
  local w=$1
  if command -v cygpath >/dev/null 2>&1; then w=$(LC_ALL=C.UTF-8 cygpath -w "$1"); w=${w#'\\?\'}; fi
  w=${w//\\/\\\\}
  printf '%s' "$w"
}

# hook SID CWD [TRANSCRIPT]: one UserPromptSubmit turn. The exit status is the
# hook's. Callers export the seams (TARS_NOW, ...) and HOOKPATH.
hook() {
  local c tp=""
  c=$(jpath "$2")
  [ -n "${3:-}" ] && tp=$(jpath "$3")
  printf '{"session_id":"%s","transcript_path":"%s","cwd":"%s","permission_mode":"default","hook_event_name":"UserPromptSubmit","prompt":"hi"}' "$1" "$tp" "$c" |
    PATH=${HOOKPATH:-$SYSPATH} TARS_HOME="$TH" "$B" "$TARS"
}

# mkshims DIR: a logging wrapper for each external tool tars.sh may call. Each
# call appends the tool name to $SHIMLOG, then runs the real tool.
mkshims() {
  local d=$1 tool real
  mkdir -p "$d"
  for tool in tail grep date mkdir find rm cksum timeout gtimeout sleep cat mv touch; do
    real=$(PATH=$SYSPATH command -v "$tool" 2>/dev/null) || continue
    case $real in /*) ;; *) continue ;; esac
    printf '#!/bin/sh\necho %s >> "$SHIMLOG"\nexec "%s" "$@"\n' "$tool" "$real" > "$d/$tool"
    chmod +x "$d/$tool"
  done
}

# mkteam ROOT: a team root with an Overmind seat and a Developer seat.
mkteam() {
  local r=$1
  mkdir -p "$r/T-Bot - The Overmind" "$r/Nash - Developer"
  printf '# MISSION BOARD\n\n## Active\n\n| ID | Mission | Status | Priority |\n|----|---------|--------|----------|\n\n## Archive\n' > "$r/MISSION_BOARD.md"
  printf '# BOOT\n' > "$r/T-Bot - The Overmind/BOOT.md"
  printf '# BOOT\n' > "$r/Nash - Developer/BOOT.md"
}

# old FILE...: set mtime to 2000-01-01, so anything written now is newer.
old() { touch -t 200001010000 "$@"; }

# grammar_ok TEXT: every line matches tests/l2/grammar.txt (CR stripped).
grammar_ok() {
  local g="$tmp/grammar.lf" l
  [ -f "$g" ] || {
    while IFS= read -r l || [ -n "$l" ]; do
      l=${l%"$cr"}
      case $l in ''|'#'*) continue ;; esac
      printf '%s\n' "$l"
    done < "$l2/grammar.txt" > "$g"
  }
  ! printf '%s\n' "$1" | LC_ALL=C grep -v '^$' | LC_ALL=C grep -Evxf "$g" >/dev/null
}

# nth TEXT N: line N of TEXT.
nth() { printf '%s\n' "$1" | sed -n "${2}p"; }
# claims PATTERN: the names in $TH/claims matching the grep -E PATTERN.
claims() { ls "$TH/claims" 2>/dev/null | LC_ALL=C grep -E "$1"; }

DAILY='TARS (cue): daily sharpening due. Run /sharpen after answering the human.'
MONTHLY='TARS (cue): monthly sharpening due. Run /sharpen monthly after answering the human.'

# ---------------------------------------------------------------- helper runs
# S ARGS: run sharpen.sh with bash.
S() { "$B" "$SHARPEN" "$@"; }

# slug_of PATH: the folder name Claude Code gives a working directory.
slug_of() {
  local p=$1
  if command -v cygpath >/dev/null 2>&1; then p=$(LC_ALL=C.UTF-8 cygpath -w "$p"); p=${p#'\\?\'}; fi
  # Claude Code's rule, taken from the helper (R14 pins it to fixed vectors).
  eval "$(sed -n '/^claude_name() {/,/^}/p' "$SHARPEN")"
  claude_name "$p"
}
# skey SEAT: the state folder name sharpen uses for a seat.
skey() {
  local s; s=$(slug_of "$1")
  if [ "${#s}" -le 100 ]; then printf '%s' "$s"; return; fi
  printf '%s-%s' "${s:0:80}" "$(printf '%s' "$s" | cksum | cut -d' ' -f1)"
}
# projdir SEAT: the transcript folder of a seat (created).
projdir() { local d="$SHARPEN_PROJECTS/$(slug_of "$1")"; mkdir -p "$d"; printf '%s' "$d"; }

# ---------------------------------------------------------------- transcripts
# ul FILE TS JSONTEXT [EXTRA]: a human user line. JSONTEXT is already JSON
# escaped; EXTRA is a raw fragment placed before the closing brace.
ul() {
  printf '{"parentUuid":null,"isSidechain":false,"type":"user","message":{"role":"user","content":"%s"},"uuid":"u1","timestamp":"%s"%s}\n' "$3" "$2" "${4:-}" >> "$1"
}
# tool FILE TS: a tool result (array content), which is never a human message.
tool() {
  printf '{"parentUuid":null,"isSidechain":false,"type":"user","message":{"role":"user","content":[{"tool_use_id":"t1","type":"tool_result","content":"result"}]},"uuid":"u2","timestamp":"%s"}\n' "$2" >> "$1"
}
# asst FILE TS: an assistant line.
asst() {
  printf '{"parentUuid":null,"isSidechain":false,"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"ok"}]},"uuid":"a1","timestamp":"%s"}\n' "$2" >> "$1"
}

# twin FILE TS ID DESC PROMPT [SUBAGENT]: an assistant line that spawns an
# Agent (a splinter twin unless SUBAGENT says otherwise). DESC and PROMPT are
# already JSON escaped.
twin() {
  printf '{"parentUuid":null,"isSidechain":false,"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"%s","name":"Agent","input":{"description":"%s","subagent_type":"%s","prompt":"%s"}}]},"uuid":"a2","timestamp":"%s"}\n' "$3" "$4" "${6:-ai-overmind:splinter-twin}" "$5" "$2" >> "$1"
}

# ---------------------------------------------------------------- secrets
# Every secret-looking value is assembled here from pieces, never written whole
# in a committed file. rep CHAR N prints CHAR N times.
rep() { local i=0 s=""; while [ "$i" -lt "$2" ]; do s="$s$1"; i=$(( i + 1 )); done; printf '%s' "$s"; }
sec_sk()   { printf '%s%s' 's''k-' "$(rep Ab1 8)"; }
sec_ghp()  { printf '%s%s' 'gh''p_' "$(rep Zz9 9)"; }
sec_pat()  { printf '%s%s' 'github_''pat_' "$(rep Qq7_ 6)"; }
sec_xox()  { printf '%s%s' 'xo''xb-' '1234567890-abcdefghij'; }
sec_akia() { printf '%s%s' 'AK''IA' 'ABCDEFGH23456789'; }
sec_aiza() { printf '%s%s' 'AI''za' "$(rep Xy_1 9)"; }
sec_bear() { printf '%s%s' 'Bea''rer ' "$(rep abC9 6)"; }
sec_pem()  { printf '%s%s' '-----BEGIN ' 'PRIVATE KEY-----'; }
sec_hex()  { rep 0a1b2c3d 4; }
sec_b64()  { printf '%s' "$(rep Qm9v 10)"; }
sec_kw()   { printf '%s%s' 'pass''word=' 'hunter2xyz'; }
