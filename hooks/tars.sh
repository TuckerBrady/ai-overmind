#!/usr/bin/env bash
# TARS — the turn hook for ai-overmind (UserPromptSubmit). v5 grammar.
#
# Named for the robot in Interstellar, honesty setting 100%. TARS reports
# facts and only facts: what changed on disk or in a Collective since the last
# turn. The Overmind decides what those facts mean and what to do about them.
#
# Rules this script lives by:
#   - Fast: bash builtins on the common path. On a quiet turn the only external
#     commands are the context meter's tail and grep (plus date on bash < 5).
#     Network checks run in the background and are reported on the NEXT turn.
#   - Quiet: prints nothing unless something changed or a checkpoint is due.
#   - Never blocks: every path exits 0. (Exit 2 on UserPromptSubmit would erase
#     the human's prompt.)
#   - Closed grammar: every line printed matches one line kind of the v5 TARS
#     grammar (tests/l2/grammar.txt is the oracle). Every value placed in a
#     line is checked against its class first; a name that fails becomes
#     "unknown", and a number that fails drops the line. Text written by anyone
#     else (commit text, file contents, folder names that fail their class) is
#     never printed. Output is printable ASCII only.
#
# Line types:
#   "TARS: ..."        a fact for the human. The Overmind relays it verbatim.
#   "TARS (cue): ..."  a prompt for the Overmind to act. Not relayed; only what
#                      the Overmind finds gets reported.
#
# State lives in ${TARS_HOME:-$HOME/.claude/tars}. The only write TARS makes
# inside a team folder is the claims heartbeat: it rewrites the epoch in each
# <team-root>/_claims/<MISSION>.<this session id>, keeping the seat field.
#
# Test seams, each defaulting to production behavior: TARS_HOME, TARS_NOW,
# TARS_COLLECTIVE_SYNC=1 (run the Collective check in the foreground),
# TARS_CLAIM_FRESH_SEC and TARS_SHARPEN_DATE=fork (force the date-command path
# of the sharpening day check). TARS_SHARPEN=off turns the sharpening and
# dreaming cues off; TARS_DREAM=off turns off the dreaming cue alone.

#
# Bounded reads (amendment A-13): the hook input, INBOX.md and the board are
# read 512 KiB at most, the excess ignored; a claim file's line is read 256
# bytes at most; every other line read from a team file stops at 4096 bytes.
# Whole files are taken in one read, never one read per line: on Windows Git
# Bash each read of a file costs a system call per byte.

set +e
export LC_ALL=C

# Retirement switch: once the date in retirement.conf has passed, TARS is off.
case ${BASH_SOURCE[0]} in */*) rdir=${BASH_SOURCE[0]%/*} ;; *) rdir=. ;; esac
if [ -f "$rdir/retirement.sh" ]; then
  . "$rdir/retirement.sh"
  retirement_state "$rdir"
  [ "$RET_STATE" = gone ] && exit 0
fi

CAP=524288
# bash 4.1+ reads a fixed count (-N) with buffered I/O; -n reads a byte at a
# time. Both stop at CAP bytes.
newread=""
(( BASH_VERSINFO[0] > 4 || ( BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] >= 1 ) )) && newread=1
if [ -n "$newread" ]; then IFS= read -r -d '' -N "$CAP" input
else IFS= read -r -d '' -n "$CAP" input
fi
input=${input//$'\n'/ }
input=${input//$'\r'/ }

field() {
  local re="\"$1\"[[:space:]]*:[[:space:]]*\"([^\"]*)\""
  [[ $input =~ $re ]] && printf '%s' "${BASH_REMATCH[1]}"
}

# Value classes (CONTRACT 7.3 and 7.4).
re_m='^[A-Z][A-Z0-9]{0,9}-[0-9]{1,5}[a-z]?$'
re_mfind='(^|[^A-Za-z0-9])([A-Z][A-Z0-9]{0,9}-[0-9]{1,5}[a-z]?)([^A-Za-z0-9]|$)'
re_sid='^[A-Za-z0-9_-]{1,40}$'
re_s='^[A-Za-z0-9 ._()-]{1,60}$'
re_g='^[A-Za-z0-9-]{1,39}$'
re_r='^[A-Za-z0-9_.-]{1,100}/[A-Za-z0-9_.-]{1,100}$'
re_f='^WORKING_WITH_[A-Za-z0-9_-]{1,40}\.md$'
re_sha='^[0-9a-fA-F]{7,64}$'
re_ws='^([0-9]{1,5}k|[0-9]{1,4}M)$'
re_init='^#+[[:space:]]*Initiative setting:[[:space:]]*([0-9]{1,3})%([^0-9]|$)'
# Control characters, set once for every function.
tab=$'\t' cr=$'\r' nl=$'\n' us=$'\037'

# num VALUE MAXDIGITS: VALUE is 1 to MAXDIGITS decimal digits.
num() { case $1 in ''|*[!0-9]*) return 1 ;; esac; [ ${#1} -le "$2" ]; }

sid=$(field session_id); sid=${sid//[^A-Za-z0-9_-]/}; sid=${sid:0:40}
[ -n "$sid" ] || sid=nosession
cwd=$(field cwd); cwd=${cwd//\\\\//}
[ -n "$cwd" ] && [ -d "$cwd" ] || cwd=$PWD
cwd=${cwd%/}

home=${TARS_HOME:-$HOME/.claude/tars}
st="$home/sessions/$sid"
coll="$st/collective"
[ -d "$coll" ] || mkdir -p "$coll" "$home/claims" 2>/dev/null || exit 0

now=${TARS_NOW:-}
case $now in ''|*[!0-9]*) now=${EPOCHSECONDS:-$(date +%s)} ;; esac
case $now in ''|*[!0-9]*) now=0 ;; esac

# emit LINE: the last gate. Printable ASCII only; anything else is dropped.
# Each line is written the moment it is known, never buffered to the end
# (amendment A-13): a claimed event is printed right after its claim, so a
# hook killed later in the turn cannot lose it.
emit() { case $1 in *[!\ -~]*) return ;; esac; printf '%s\n' "$1"; }
say() { emit "TARS: $1"; }
cue() { emit "TARS (cue): $1"; }
getn() { local v=""; [ -f "$1" ] && read -r -n 64 v < "$1"; num "$v" 12 || v=0; printf '%s' "$v"; }
put() { printf '%s' "$2" > "$1"; }
# slurp FILE: up to CAP bytes of FILE into S, in one read. bash 4.1+ reads a
# fixed count with buffered I/O; older bash (macOS 3.2) uses one head.
slurp() {
  S=""
  if [ -n "$newread" ]; then
    IFS= read -r -d '' -N "$CAP" S < "$1"
  else
    { S=$(head -c "$CAP" -- "$1"); } 2>/dev/null
  fi
  return 0
}
# lines TEXT [FIRST]: TEXT split into the array L at line feeds (blank lines
# drop out). With FIRST, a bracket-expression list of characters, only lines
# that start with one of them are kept. Splitting and filtering are each one
# builtin pass over the whole array, not a step per line. The filter runs
# with the default IFS: bash 3.2 joins "${L[@]/.../}" into one word when IFS
# is a newline (seen on the macOS CI job).
lines() {
  local IFS j
  IFS=$nl
  set -f
  L=($1)
  if [ -n "${2:-}" ]; then
    IFS=$' \t\n'; L=("${L[@]/#[!$2]*/}")
    IFS=$nl; j="${L[*]}"; L=($j)
  fi
  set +f
}
# The 2048-candidate cap (accepted with A-13, OPS-030 L2b). After the
# first-character filter in lines(), the inbox and board loops act on at most
# MAXL lines; the rest are ignored, like bytes past CAP. Without the cap a
# 512 KiB INBOX of nothing but "## x" headers took about 12 s on Windows Git
# Bash. The trade-off: entries past the 2048th candidate line (a "## "
# header, a fence, or another line starting with # ` ~ or a space; for the
# board, # or |) are not counted. Real team files run 1 to 171 such lines.
MAXL=2048
# claim KEY: the first session to make the directory owns the event. Keys
# are scoped to the team root (amendment A-12): rootkey sets rk to the cksum
# of the pinned root path, resolved to its physical form (cd -P, pwd -P) so
# two spellings of one folder share their claims. Computed once per turn.
# own_dir DIR [FILE] [TEXT]: take DIR for this process. mkdir alone does not
# decide it: uutils mkdir (Ubuntu 26.04) reports success to two callers that
# race. The winner is the one that creates DIR/FILE, which noclobber makes
# exclusive.
own_dir() {
  mkdir "$1" 2>/dev/null || return 1
  set -C
  { printf '%s' "${3:-}" > "$1/${2:-.won}"; } 2>/dev/null
  set -- $?
  set +C
  return "$1"
}
claim() { own_dir "$home/claims/$1"; }
rk=""
rootkey() {
  [ -n "$rk" ] && return
  local p=$root o=$PWD
  # CDPATH cleared and output dropped (A-30): a CDPATH hit would print the
  # folder, and TARS's stdout is the context.
  if CDPATH= cd -P -- "$root" >/dev/null 2>&1; then p=$PWD; cd -- "$o" >/dev/null 2>&1; fi
  rk=$(printf '%s' "$p" | cksum); rk=${rk// /-}
}

first=""
if [ ! -f "$st/started" ]; then
  first=1
  : > "$st/started"
  : > "$st/marker"
  : > "$st/bootref"
  put "$st/lastwatch" "$now"
  # Prune by the turns file, which is rewritten every turn: a session whose
  # last turn is over 7 days old is gone. Claim directories never change, so
  # their own mtime is their age.
  find "$home/sessions" -mindepth 2 -maxdepth 2 -type f -name turns -mtime +7 2>/dev/null |
    while IFS= read -r f; do d=${f%/turns}; [ "$d" != "$st" ] && rm -rf "$d"; done
  # The monthly sharpening claims (sharpen.m.*) outlive the 7-day prune, or
  # the month would be offered again every week; they go at 62 days.
  find "$home/claims" -mindepth 1 -maxdepth 1 -type d ! -name 'sharpen.m.*' -mtime +7 -exec rm -rf {} + 2>/dev/null
  find "$home/claims" -mindepth 1 -maxdepth 1 -type d -name 'sharpen.m.*' -mtime +62 -exec rm -rf {} + 2>/dev/null
fi

# ---------------------------------------------------------------- checkpoints
turns=$(( $(getn "$st/turns") + 1 ))
put "$st/turns" "$turns"

# Context meter. Claude Code records each reply's token usage in the session
# transcript. The last main-thread reply's input + cache + output tokens is how
# full the context window is right now: the same number as the app's context
# ring. One tail and one grep over the transcript's last 256 KB, about 70 ms.
# A compaction after that reply replaces it with the compaction's postTokens.
# Subagent (sidechain) and synthetic entries are skipped. Only claude-* model
# IDs count: a tool call's own "model" parameter (the Agent tool's "sonnet")
# sits in the same transcript line and must not be taken for the session's.
#
# The same pass looks for this session's own handoff: a Write or Edit whose
# file_path ends in HANDOFF.md, or a Bash call to "handoff.sh place". Once seen
# it is remembered, so a long session doesn't lose it when it leaves the tail.
hpat='"name":"(Write|Edit|MultiEdit)","input":\{"file_path":"([^"]*[/\\])?HANDOFF\.md"'
bpat='"name":"Bash","input":\{"command":"([^"\\]|\\.)*handoff\.sh(\\"|'"'"')? place'
ctx=0 model="" havetp="" hw=""
tp=$(field transcript_path); tp=${tp//\\\\//}
if [ -n "$tp" ] && [ -f "$tp" ]; then
  havetp=1
  side=false m=""
  while IFS= read -r line; do
    case $line in
      '"isSidechain":'*) side=${line#*:} ;;
      '"model":'*) m=${line#*:\"}; m=${m%\"} ;;
      '"usage":'*)
        [ "$side" = true ] || [ "$m" = '<synthetic>' ] && continue
        sum=0
        for k in input_tokens cache_creation_input_tokens cache_read_input_tokens output_tokens; do
          re="\"$k\":([0-9]{1,9})([^0-9]|$)"
          [[ $line =~ $re ]] && sum=$(( sum + 10#${BASH_REMATCH[1]} ))
        done
        (( sum > 0 )) && { ctx=$sum; model=$m; } ;;
      '"postTokens":'*) v=${line#*:}; [ "$side" = true ] || { num "$v" 9 && ctx=$(( 10#$v )); } ;;
      '"name":'*) [ "$side" = true ] || hw=1 ;;
    esac
  done < <(tail -c 262144 "$tp" 2>/dev/null | grep -oE "\"isSidechain\":(true|false)|\"model\":\"(claude-[^\"]*|<synthetic>)\"|\"usage\":\\{[^}]*|\"postTokens\":[0-9]+|$hpat|$bpat")
  [ -n "$hw" ] && : > "$st/handoff_written"
fi
hs="No handoff this session"
[ -n "$havetp" ] && [ -f "$st/handoff_written" ] && hs="Handoff written this session"

num "$ctx" 9 || ctx=0
if (( ctx > 0 )); then
  printf '%s %s' "$ctx" "$model" > "$st/ctx"
elif [ -f "$st/ctx" ]; then
  read -r ctx model < "$st/ctx"; num "$ctx" 9 || ctx=0
fi

pctset() { # NAME VALUE DEFAULT: a whole percentage from 1 to 99, or the default
  local v=$2; num "$v" 2 || v=$3
  (( v >= 1 && v <= 99 )) || v=$3
  printf -v "$1" '%s' "$v"
}

if (( ctx > 0 )); then
  # Window size: the transcript names the model but not its window. Claude
  # models from generation 5 on get 1M, older ones and Haiku 200k. TARS_WINDOW
  # overrides; a reading over the assumed window proves it's the 1M one.
  win=${TARS_WINDOW:-}; num "$win" 10 || win=""
  if [ -z "$win" ] || (( win < 1000 )); then
    win=200000
    re='^claude-([a-z]+)-([0-9]+)'
    [[ $model =~ $re ]] && [ "${BASH_REMATCH[1]}" != haiku ] && (( 10#${BASH_REMATCH[2]} >= 5 )) && win=1000000
  fi
  (( ctx > win )) && win=1000000
  pctset csoft "${TARS_CTX_SOFT:-}" 50
  pctset chard "${TARS_CTX_HARD:-}" 75
  pctset cboot "${TARS_CTX_BOOT:-}" 15
  (( chard > csoft )) || chard=$(( csoft + 25 > 95 ? 95 : csoft + 25 ))
  pct=$(( ctx * 100 / win ))
  step=$(( pct / 5 * 5 ))

  # Burn rate over the last few turns. Auto-compact fires near 95% of the
  # window (observed at 96.7%). A drop means a compaction: start the log over.
  log=() lt="" lc=""
  if [ -f "$st/ctxlog" ]; then
    while read -r lt lc; do num "$lt" 12 && num "$lc" 12 && log+=("$lt $lc"); done < "$st/ctxlog"
  fi
  lt="" lc=""
  (( ${#log[@]} )) && read -r lt lc <<< "${log[${#log[@]}-1]}"
  if [ -n "$lc" ] && (( ctx < lc )); then log=(); lt=""; fi
  [ "$lt" = "$turns" ] || log+=("$turns $ctx")
  if (( ${#log[@]} > 6 )); then
    keep=() i=$(( ${#log[@]} - 6 ))
    while (( i < ${#log[@]} )); do keep+=("${log[i]}"); i=$(( i + 1 )); done
    log=("${keep[@]}")
  fi
  printf '%s\n' "${log[@]}" > "$st/ctxlog"
  read -r lt lc <<< "${log[0]}"
  eta="" compact=$(( win * 95 / 100 ))
  if (( turns > lt && ctx > lc && compact > ctx )); then
    rate=$(( (ctx - lc) / (turns - lt) ))
    if (( rate > 0 )); then
      n=$(( (compact - ctx + rate - 1) / rate ))
      if (( n == 1 )); then eta=", about 1 turn to auto-compact at this rate"
      elif num "$n" 6; then eta=", about $n turns to auto-compact at this rate"
      fi
    fi
  fi

  (( win % 1000000 == 0 )) && ws="$(( win / 1000000 ))M" || ws="$(( win / 1000 ))k"
  kk=$(( (ctx + 500) / 1000 ))
  meter_ok=""
  num "$turns" 6 && num "$pct" 3 && num "$kk" 5 && [[ $ws =~ $re_ws ]] && meter_ok=1
  meter="turn $turns, context $pct% (${kk}k/$ws)$eta."

  # Speak on crossing the soft threshold, then once per 5 points above it.
  last=$(getn "$st/ctxstep")
  if (( step < last )); then put "$st/ctxstep" "$step"; last=$step; fi
  if (( pct >= csoft && step > last )); then
    put "$st/ctxstep" "$step"
    if [ -n "$meter_ok" ]; then
      if (( pct >= chard )); then say "$meter $hs. Hard threshold ($chard%) reached."
      else say "$meter $hs. Soft threshold ($csoft%) reached. Handoff suggested."
      fi
    fi
  elif [ ! -f "$st/ctxfirst" ] && (( turns <= 3 && pct >= cboot )); then
    [ -n "$meter_ok" ] && say "context is already $pct% (${kk}k/$ws) after the first exchange. The boot layer is heavy."
  fi
  : > "$st/ctxfirst"
else
  # No transcript to read: fall back to counting turns. Quiet until the soft
  # threshold, then every 5th turn. Tune with TARS_SOFT / TARS_HARD.
  soft=${TARS_SOFT:-20}; num "$soft" 6 || soft=20
  hard=${TARS_HARD:-45}; num "$hard" 6 || hard=45
  soft=$(( 10#$soft )) hard=$(( 10#$hard ))
  (( soft >= 1 )) || soft=20
  (( hard > soft )) || hard=$(( soft + 25 ))
  num "$hard" 6 || hard=999999

  if num "$turns" 6 && (( turns >= soft && ( (turns - soft) % 5 == 0 || turns == hard ) )); then
    if (( turns >= hard )); then say "turn $turns. $hs. Hard threshold ($hard) reached."
    else say "turn $turns. $hs. Soft threshold ($soft) reached. Handoff suggested."
    fi
  fi
fi

# ---------------------------------------------------------------- which seat
# Pinned on turn 1 (or the first turn that finds no pin): the role, the team
# root and the seat folder. A later cd elsewhere doesn't change who this is.
#
# Team root (OPS-030 release lane, A-37 P2): the NEAREST of the cwd and its
# two parents that holds a live MISSION_BOARD.md. A board whose first line says
# RETIRED BRIDGE COPY doesn't count: the live team keeps one in every seat
# folder as a pointer, and counting it made each seat folder its own team root.
# Nearest, so a board planted above the team root can't take it over (only the
# twin guard takes the outermost board, for coverage). The seat folder is the root's child on
# the way to the cwd. A pin whose root holds a retired copy is re-derived.
liveboard() {
  local l=""
  [ -f "$1/MISSION_BOARD.md" ] || return 1
  IFS= read -r -n 200 l < "$1/MISSION_BOARD.md"
  case $l in *'RETIRED BRIDGE COPY'*) return 1 ;; esac
  return 0
}
role="" root="" seatdir=""
if [ -z "$first" ] && [ -f "$st/seat" ]; then
  { IFS= read -r role; IFS= read -r root; IFS= read -r seatdir; } < "$st/seat"
  [ -n "$root" ] && ! liveboard "$root" && role=""
fi
case $role in overmind|specialist) ;; *) role="" ;; esac
if [ -z "$role" ]; then
  root=""
  d=$cwd n=0
  while (( n <= 2 )) && [ -n "$d" ]; do
    liveboard "$d" && { root=$d; break; }
    case $d in */*) d=${d%/*} ;; *) break ;; esac
    n=$(( n + 1 ))
  done
  seatdir=$cwd
  if [ -n "$root" ] && [ "$root" != "$cwd" ]; then
    rel=${cwd#"$root"/}; seatdir="$root/${rel%%/*}"
  fi
  role=specialist
  case ${seatdir##*/} in *[Oo][Vv][Ee][Rr][Mm][Ii][Nn][Dd]*) role=overmind ;; esac
  [ -n "$root" ] && [ "$root" = "$cwd" ] && role=overmind
  if [ "$role" = overmind ] && [ "$root" = "$cwd" ]; then
    shopt -s nocaseglob nullglob
    for d in "$root"/*overmind*/; do seatdir=${d%/}; break; done
    shopt -u nocaseglob nullglob
  fi
  printf '%s\n%s\n%s\n' "$role" "$root" "$seatdir" > "$st/seat"
fi
[ -n "$seatdir" ] || seatdir=$cwd

# ---------------------------------------------------------------- boot layer
# Pinned config: this session booted on the BOOT.md that existed when it
# started. An edit since then (the Overmind propagating a change) means it is
# running a superseded boot layer until it re-reads the file. Reported once
# per edit; the reference moves forward each time.
if [ -z "$first" ] && [ -f "$seatdir/BOOT.md" ] && [ -f "$st/bootref" ] && [ "$seatdir/BOOT.md" -nt "$st/bootref" ]; then
  say "BOOT.md changed since this session booted. Re-read it and state the changed rule to the human before acting."
  : > "$st/bootref"
fi

# Unread inbox entries: recount only when the inbox changed; report new ones.
# An entry is a "## " header (amendment A-8, shared with overmind-mcp): split
# it on " — " or " - "; in order, each segment's first whitespace token with
# any surrounding [ ] removed; the first token that is exactly READ or UNREAD
# is the status. No such token means unread. Builtins only; the first 512 KiB
# of the file is read in one go.
#
# What is reported is new unread entries, not a net rise (amendment A-13): one
# entry marked READ while another arrives still speaks. A new entry is an
# unread header whose text (first 120 bytes) was not unread last scan; the
# texts are kept while there are 256 or fewer. A bare rise in the count also
# speaks, which covers a new entry with a duplicate header.
inbox_growth() {
  local f="$1/INBOX.md" cur=0 prev line rest seg tok status
  [ -f "$f" ] || return
  [ -z "$first" ] && [ ! "$f" -nt "$st/marker" ] && return
  local fc="" fl=0 lead t r bq='`' uh h newu=0 pset
  uh=()
  # Only a "## " header or a fence (indent 0-3) matters: keep the lines that
  # start with # ` ~ or a space, and act on at most MAXL of them.
  slurp "$f"; lines "$S" '#`~ '; S=""
  for line in "${L[@]:0:MAXL}"; do
    line=${line%"$cr"}
    # A "## " inside a fenced code block (``` or ~~~, indent 0-3) is not an
    # entry. A fence closes on a run of the same character at least as long.
    lead=${line%%[! ]*}
    if [ ${#lead} -le 3 ]; then
      t=${line#"$lead"}
      case $t in
        "$bq$bq$bq"*|'~~~'*)
          if [ -z "$fc" ]; then
            fc=${t:0:1}; r=${t%%[!"$fc"]*}; fl=${#r}
            continue
          fi
          r=${t%%[!"$fc"]*}; t=${t#"$r"}
          [ ${#r} -ge "$fl" ] && [ -z "${t//[ ]/}" ] && fc="" fl=0
          continue ;;
      esac
    fi
    [ -n "$fc" ] && continue
    case $line in '## '*) ;; *) continue ;; esac
    rest=${line#'## '}; rest=${rest//"$tab"/ }
    rest=${rest// — /$us}; rest=${rest// - /$us}
    status=""
    while :; do
      seg=${rest%%"$us"*}
      seg=${seg#"${seg%%[! ]*}"}; tok=${seg%%[ ]*}
      tok=${tok#\[}; tok=${tok%\]}
      case $tok in READ|UNREAD) status=$tok; break ;; esac
      case $rest in *"$us"*) rest=${rest#*"$us"} ;; *) break ;; esac
    done
    [ "$status" = READ ] && continue
    cur=$(( cur + 1 ))
    (( cur <= 256 )) && uh+=("${line:0:120}")
  done
  L=()
  prev=$(getn "$st/unread")
  pset=""
  if [ -z "$first" ] && (( cur <= 256 && prev <= 256 )) && [ -f "$st/unread_h" ]; then
    # The extra line feed: on bash 3.2 slurp's command substitution drops
    # the file's last one.
    slurp "$st/unread_h"; pset=$nl$S$nl; S=""
    for h in "${uh[@]}"; do
      case $pset in *"$nl$h$nl"*) ;; *) newu=$(( newu + 1 )) ;; esac
    done
  fi
  put "$st/unread" "$cur"
  if (( cur <= 256 )); then printf '%s\n' "${uh[@]}" > "$st/unread_h"; else : > "$st/unread_h"; fi
  [ -n "$first" ] && return
  (( newu > 0 || cur > prev )) && num "$cur" 6 && num "$prev" 6 && say "$cur unread inbox entries (was $prev)."
}

# newbrief FILE: written since the last turn, not stamped ACTIVATED or
# CONSOLIDATED-INTO, and not a SELF-HANDOFF.
newbrief() {
  local line n=0
  local re_stamp='^[[:space:]*_]*(ACTIVATED|CONSOLIDATED-INTO):'
  local re_self='^[[:space:]*_]*TYPE:[[:space:]*_]*[Ss][Ee][Ll][Ff]'
  [ -f "$1" ] && [ "$1" -nt "$st/marker" ] || return 1
  while (( n++ < 40 )) && IFS= read -r -n 4096 line; do
    [[ $line =~ $re_stamp ]] && return 1
    [[ $line =~ $re_self ]] && return 1
  done < "$1"
  return 0
}

# ---------------------------------------------------------------- missions
if [ -n "$root" ]; then
  if [ "$role" = overmind ]; then
    shopt -s nullglob
    for f in "$root"/*/mission-complete.md "$root"/*/mission-complete-*.md; do
      [ -f "$f" ] && [ "$f" -nt "$st/marker" ] || continue
      d=${f%/*}; who=${d##*/}; fn=${f##*/}; mid=""
      if [ "$fn" = mission-complete.md ]; then
        n=0
        while (( n++ < 40 )) && IFS= read -r -n 4096 line; do
          [[ $line =~ $re_mfind ]] && { mid=${BASH_REMATCH[2]}; break; }
        done < "$f"
      else
        mid=${fn#mission-complete-}; mid=${mid%.md}
      fi
      [[ $mid =~ $re_m ]] || mid=""
      k1=$(printf '%s' "$who" | cksum); k2=$(printf '%s' "$fn" | cksum); k3=$(cksum < "$f")
      [[ $who =~ $re_s ]] || who=unknown
      rootkey
      claim "mc.$rk.${k1// /-}.${k2// /-}.${k3// /-}" && say "$who wrote mission-complete${mid:+ for $mid}."
    done
    shopt -u nullglob

    inbox_growth "$seatdir"

    board="$root/MISSION_BOARD.md"
    if [ -f "$board" ]; then
      # Re-scan only when the board changed. Rows count only in the "## Active"
      # section; status and priority come from the cells under the "Status"
      # and "Priority" headers. The first 512 KiB is read in one go and every
      # row is split by builtin word splitting: no fork and no read per row
      # (amendment A-13). Only lines starting with # or | are kept, and at
      # most MAXL of them are read. Status and priority cells split on / , ;
      # and whitespace.
      if [ ! -f "$st/boardscan" ] || [ "$board" -nt "$st/boardscan" ]; then
        count=0 tier="" insec="" sc=-1 pc=-1
        slurp "$board"; lines "$S" '#|'; S=""
        set -f
        for line in "${L[@]:0:MAXL}"; do
          line=${line%"$cr"}
          case $line in
            '## Active'|'## Active '*) insec=1; sc=-1; pc=-1; continue ;;
            '## '*) insec=""; continue ;;
          esac
          [ -n "$insec" ] || continue
          case $line in '|'*) ;; *) continue ;; esac
          line=${line//\\|/}
          IFS='|'; cells=($line); IFS=$' \t\n'
          if (( sc < 0 )); then
            i=0
            while (( i < ${#cells[@]} )); do
              c=${cells[i]}; c=${c#"${c%%[! ]*}"}; c=${c%"${c##*[! ]}"}
              [ "$c" = Status ] && sc=$i
              [ "$c" = Priority ] && pc=$i
              i=$(( i + 1 ))
            done
            continue
          fi
          (( sc < ${#cells[@]} )) || continue
          live=""
          for w in ${cells[sc]//[\/,;]/ }; do
            case $w in ACTIVE|QUEUED|BLOCKED|REVIEW|PENDING) live=1; break ;; esac
          done
          [ -n "$live" ] || continue
          count=$(( count + 1 ))
          rt=LOW
          if (( pc >= 0 && pc < ${#cells[@]} )); then
            for w in ${cells[pc]//[\/,;]/ }; do
              case $w in
                CRITICAL|P0|HIGH) rt=CRITICAL ;;
                STANDARD|P1|MEDIUM) [ "$rt" = CRITICAL ] || rt=STANDARD ;;
              esac
            done
          fi
          case $rt/$tier in
            CRITICAL/*) tier=CRITICAL ;;
            STANDARD/CRITICAL) ;;
            STANDARD/*) tier=STANDARD ;;
            LOW/) tier=LOW ;;
          esac
        done
        L=() cells=()
        set +f
        put "$st/boardscan" "$count $tier"
      fi
      count="" tier=""
      read -r count tier < "$st/boardscan"
      num "$count" 6 || count=0
      case $tier in CRITICAL) cadence=60 ;; STANDARD) cadence=300 ;; *) tier=LOW; cadence=3600 ;; esac
      if (( count > 0 )); then
        last=$(getn "$st/lastwatch")
        if [ -z "$first" ] && (( now - last >= cadence )); then
          put "$st/lastwatch" "$now"
          rootkey
          claim "cue.$rk.$(( now / cadence ))" &&
            cue "mission watch due: $count in flight, highest priority $tier. Run the watch rules and report only what you find."
        fi
      fi
    fi
  else
    for h in "$seatdir/HANDOFF.md" "$seatdir/.auto-memory/HANDOFF.md"; do
      if newbrief "$h"; then
        [ -f "$st/handoff_written" ] || say "a new brief was written to your HANDOFF.md."
        break
      fi
    done
    inbox_growth "$seatdir"
  fi
fi

# ---------------------------------------------------------------- working style
# The team-wide WORKING_WITH_[name].md changed: every seat hears it, as a
# proposal. Only the five initiative settings are named.
if [ -n "$root" ] && [ -z "$first" ]; then
  shopt -s nullglob
  for f in "$root"/WORKING_WITH_*.md; do
    [ -f "$f" ] && [ "$f" -nt "$st/marker" ] || continue
    name=${f##*/}
    [[ $name =~ $re_f ]] || continue
    pct="" n=0
    while (( n++ < 40 )) && IFS= read -r -n 4096 line; do
      [[ $line =~ $re_init ]] && { pct=${BASH_REMATCH[1]}; break; }
    done < "$f"
    case $pct in 25|50|75|90|100) ;; *) pct="" ;; esac
    say "$name was updated${pct:+ (initiative setting $pct%)}. Treat any change as a proposal until the human confirms it."
  done
  shopt -u nullglob
fi

# ---------------------------------------------------------------- claims
# Heartbeat this session's mission claims, then look for another session of
# the same seat holding the same mission. Names that fail the claim classes
# are ignored and never written; so are symlinks, and a _claims folder that is
# itself a symlink is not read at all. A claim line is read 256 bytes at most.
if [ -n "$root" ] && [ -d "$root/_claims" ] && [ ! -L "$root/_claims" ] && [ "$sid" != nosession ] && [[ $sid =~ $re_sid ]]; then
  fresh=${TARS_CLAIM_FRESH_SEC:-1800}; num "$fresh" 9 || fresh=1800
  own_m=() own_s=()
  shopt -s nullglob
  for f in "$root/_claims/"*."$sid"; do
    [ -f "$f" ] && [ ! -L "$f" ] || continue
    n=${f##*/}; m=${n%."$sid"}
    [ "$m.$sid" = "$n" ] && [[ $m =~ $re_m ]] || continue
    ln=""; IFS= read -r -n 256 ln < "$f"; ln=${ln%"$cr"}
    ep=${ln%% *}; sf=${ln#* }
    [ "$ep" != "$ln" ] && num "$ep" 12 && [[ $sf =~ $re_s ]] || continue
    printf '%s %s\n' "$now" "$sf" > "$f"
    own_m+=("$m"); own_s+=("$sf")
  done
  i=0
  while (( i < ${#own_m[@]} )); do
    m=${own_m[i]}
    for g in "$root/_claims/$m".*; do
      [ -f "$g" ] && [ ! -L "$g" ] || continue
      n=${g##*/}; o=${n#"$m".}
      [ "$o" != "$sid" ] && [[ $o =~ $re_sid ]] || continue
      ln=""; IFS= read -r -n 256 ln < "$g"; ln=${ln%"$cr"}
      ep=${ln%% *}; sf=${ln#* }
      [ "$ep" != "$ln" ] && num "$ep" 12 && [ "$sf" = "${own_s[i]}" ] || continue
      age=$(( now - 10#$ep )); (( age < 0 )) && age=0
      (( age < fresh )) || continue
      [ -f "$st/l11.$m.$o" ] && continue
      : > "$st/l11.$m.$o"
      say "another session also holds $m (last active $(( age / 60 )) min ago). /consolidate folds it in."
    done
    i=$(( i + 1 ))
  done
  shopt -u nullglob
fi

# ---------------------------------------------------------------- sharpening
# Three cues: one per calendar day for a seat, one per calendar month for the
# team (the Overmind's seat only) and one per ISO week for a seat that has an
# auto-memory index to dream over (the memory folder beside the transcript).
# Each is a mkdir claim in $home/claims, so
# any number of sessions share one cue. The local date comes from the builtin
# time format of printf on bash 4.2 and newer (no fork); older bash, or the
# TARS_SHARPEN_DATE=fork seam, asks date, at most once per 600 seconds per
# session. The last day checked is cached in $st/sharpday, so a quiet turn runs
# no external command at all. Nothing in either line comes from disk or env.
re_day='^20[0-9]{2}(0[1-9]|1[0-2])(0[1-9]|[12][0-9]|3[01])$'
# The switch is read with Markdown emphasis and quote marks taken out, so
# "- Sharpening: off", "**Sharpening:** off" and "> sharpening: off" all count.
re_md='[*_`">'\'']'
re_off='[[:space:]]*:[[:space:]]*[Oo][Ff][Ff]([^A-Za-z]|$)'
re_lead='^[#+[:space:]-]*([0-9]+[.)])?[[:space:]]*'
re_shoff="$re_lead[Ss][Hh][Aa][Rr][Pp][Ee][Nn][Ii][Nn][Gg]$re_off"
re_droff="$re_lead[Dd][Rr][Ee][Aa][Mm][Ii][Nn][Gg]$re_off"
shoff() { # RE: true when a WORKING_WITH file matches it in its first 40 lines
  local f n line
  shopt -s nullglob
  for f in "$root"/WORKING_WITH_*.md; do
    [ -f "$f" ] || continue
    n=0
    while (( n++ < 40 )) && IFS= read -r -n 4096 line; do
      line=${line//$re_md/}
      if [[ $line =~ $1 ]]; then shopt -u nullglob; return 0; fi
    done < "$f" 2>/dev/null
  done
  shopt -u nullglob
  return 1
}
# memory_index: set mem to this session's MEMORY.md. Outside git it sits beside
# the transcript. Inside a repository Claude Code keys memory on the repository:
# its main folder's path with every other character a "-", beside the
# transcript's folder.
# claude_name PATH: the same rule as sharpen.sh's (a test holds them equal).
claude_name() {
  printf '%s' "$1" | od -An -v -tu1 | awk '
    function unit(c) {
      h = (h * 31 + c) % 4294967296
      if ((c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122)) s = s sprintf("%c", c)
      else s = s "-"
    }
    { for (i = 1; i <= NF; i++) B[n++] = $i + 0 }
    END {
      for (i = 0; i < n; i += k) {
        c = B[i]; k = 1
        if (c >= 240) { c -= 240; k = 4 } else if (c >= 224) { c -= 224; k = 3 } else if (c >= 192) { c -= 192; k = 2 }
        for (j = 1; j < k; j++) c = c * 64 + B[i + j] - 128
        if (c > 65535) { c -= 65536; unit(55296 + int(c / 1024)); unit(56320 + c % 1024) } else unit(c)
      }
      if (length(s) > 200) {
        if (h >= 2147483648) h = 4294967296 - h
        t = ""
        do { t = substr("0123456789abcdefghijklmnopqrstuvwxyz", h % 36 + 1, 1) t; h = int(h / 36) } while (h > 0)
        s = substr(s, 1, 200) "-" t
      }
      printf "%s", s
    }'
}
memory_index() {
  local ds=${tp%/*} d=$cwd g="" main=""
  case $d in //*) d="" ;; esac
  while [ -n "$d" ]; do
    if [ -d "$d/.git" ]; then main=$d; break; fi
    if [ -f "$d/.git" ]; then
      IFS= read -r -n 4096 g < "$d/.git"; g=${g%$cr}; g=${g#gitdir: }; g=${g//\\//}
      case $g in */.git/worktrees/*) main=${g%/.git/worktrees/*} ;; *) main=$d ;; esac
      break
    fi
    case $d in */*) d=${d%/*} ;; *) d="" ;; esac
  done
  # As Claude Code names the folder: plain names need no fork; a non-ASCII or
  # over-long one goes through claude_name, which hashes the Windows form.
  if [ -n "$main" ]; then
    case $main in [A-Za-z]:*) main=${main//\//\\} ;; esac
    case $main in
      *[!\ -~]*) ds=${ds%/*}/$(claude_name "$main") ;;
      *) if (( ${#main} > 200 )); then ds=${ds%/*}/$(claude_name "$main")
         else ds=${ds%/*}/${main//[^A-Za-z0-9]/-}; fi ;;
    esac
  fi
  mem=$ds/memory/MEMORY.md
}
sharpen_check() {
  local day="" week="" cached="" lf=0 tfmt='%(%Y%m%d %G%V)T' p o sk both mem
  [ -f "$st/sharpday" ] && read -r cached < "$st/sharpday"
  if (( BASH_VERSINFO[0] > 4 || ( BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] >= 2 ) )) && [ "${TARS_SHARPEN_DATE:-}" != fork ]; then
    printf -v both "$tfmt" "$now"
    day=${both%% *} week=${both#* }
  else
    # sharpfork holds "<epoch of the last date call> <day> <ISO week>".
    [ -f "$st/sharpfork" ] && read -r lf day week < "$st/sharpfork"
    if num "$lf" 12 && (( now >= lf && now - lf < 600 )); then
      :
    else
      case $OSTYPE in
        darwin* | *bsd*) both=$(date -r "$now" '+%Y%m%d %G%V' 2>/dev/null) || both=$(date -d "@$now" '+%Y%m%d %G%V' 2>/dev/null) ;;
        *) both=$(date -d "@$now" '+%Y%m%d %G%V' 2>/dev/null) || both=$(date -r "$now" '+%Y%m%d %G%V' 2>/dev/null) ;;
      esac
      day=${both%% *} week=${both#* }
      { printf '%s %s %s\n' "$now" "$day" "$week" > "$st/sharpfork"; } 2>/dev/null
    fi
  fi
  [[ $day =~ $re_day ]] || return 0
  [ "$day" = "$cached" ] && return 0
  shoff "$re_shoff" && return 0
  rootkey
  p=$seatdir o=$PWD
  if CDPATH= cd -P -- "$seatdir" >/dev/null 2>&1; then p=$PWD; cd -- "$o" >/dev/null 2>&1; fi
  sk=$(printf '%s' "$p" | cksum); sk=${sk// /-}
  claim "sharpen.d.$rk.$sk.$day" &&
    cue "daily sharpening due. Run /sharpen after answering the human."
  if [ "$role" = overmind ]; then
    claim "sharpen.m.$rk.${day:0:6}" &&
      cue "monthly sharpening due. Run /sharpen monthly after answering the human."
  fi
  # Weekly dreaming: only where there is memory to dream over. A UNC path is
  # never probed.
  mem=""
  case $tp in //*) ;; */*) memory_index ;; esac
  if [ -n "$mem" ] && [ -f "$mem" ] && num "$week" 6 && [ "${TARS_DREAM:-}" != off ] && ! shoff "$re_droff"; then
    claim "dream.w.$rk.$sk.$week" &&
      cue "weekly dreaming due. Run /dream after answering the human."
  fi
  { put "$st/sharpday" "$day"; } 2>/dev/null
  return 0
}
# The naming question (session-start.sh) comes first: in the session that was
# asked, hold the sharpening and dreaming cues until it is answered, for five
# turns at most. A held cue is not claimed, so it still comes later.
naming_hold() {
  local f om="" mark="" turns="" line=""
  f="${HOME:-}/.claude/overmind/naming/pending-$(field session_id)"
  [ -f "$f" ] || return 1
  { IFS= read -r om; IFS= read -r mark; IFS= read -r turns; } < "$f"
  [ -f "$mark" ] && IFS= read -r line < "$mark"
  if [ "${line%$'\r'}" != done ] && num "$turns" 2 && (( turns < 5 )) && [ -f "$om" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      case $line in *"Official name:"* | *"Your official name is"*) rm -f -- "$f"; return 1 ;; esac
    done < "$om"
    { printf '%s\n' "$om" "$mark" "$(( turns + 1 ))" > "$f"; } 2>/dev/null
    return 0
  fi
  rm -f -- "$f"
  return 1
}
if [ -n "$root" ] && [ "${TARS_SHARPEN:-}" != off ] && ! naming_hold; then sharpen_check; fi

# ---------------------------------------------------------------- collective
# Only facts leave this block: a count, the repo, the committer login (else the
# author login) and whether GitHub verified the commit. The gh query asks for
# nothing else. Each session keeps its own seen-set; its first check seeds it
# silently (the boot sweep covers the backlog).
#
# Each check writes its records to its own pending.<epoch>.<pid> file, whole,
# through a temp file and mv; a mkdir lock keeps two checks of one session
# from overlapping (amendment A-13).
tmo() {
  if command -v timeout >/dev/null 2>&1; then timeout -k 2 8 "$@"
  elif command -v gtimeout >/dev/null 2>&1; then gtimeout -k 2 8 "$@"
  else
    # Builtin watchdog: neither timeout nor gtimeout exists (stock macOS).
    # The command gets TERM after 8 seconds and, if it is still alive 2
    # seconds later, KILL (A-30); either way it is reported as a timeout.
    local p w rc
    "$@" &
    p=$!
    ( s=0
      while kill -0 "$p" 2>/dev/null; do
        if (( s >= 8 )); then
          kill "$p" 2>/dev/null; sleep 2
          kill -0 "$p" 2>/dev/null && kill -9 "$p" 2>/dev/null
          exit 0
        fi
        s=$(( s + 1 )); sleep 1
      done ) </dev/null >/dev/null 2>&1 &
    w=$!
    wait "$p"; rc=$?
    kill "$w" 2>/dev/null
    (( rc > 128 )) && rc=124
    return "$rc"
  fi
}

why() { # RC STDERR: the reason code for a failed gh call
  if [ "$1" = 124 ]; then printf timeout
  elif [ "$1" = 4 ]; then printf notauth
  else case $2 in *'gh auth login'*|*'authenticat'*) printf notauth ;; *) printf network ;; esac
  fi
}

# okrepo NAME: class R, with no "." or ".." segment.
okrepo() { [[ $1 =~ $re_r ]] || return 1; case /$1/ in */./*|*/../*) return 1 ;; esac; return 0; }

crecs=""
collective_check() {
  local line n=-1 n0=0 rest r repos=" " ep err rc lines row rows sha al cl ver
  local who tag key i k new seen seenstr s plus seenf gk gc
  local re='`(github:)?([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)`'
  local q='.[] | [.sha, (.author.login // ""), (.committer.login // ""), (.commit.verification.verified // false | tostring)] | @tsv'
  # Binder roots: backticked owner/repo names on the "Binder roots" line of the
  # Overmind's BOOT.md and the 12 lines after it. Lines are read 4096 bytes at
  # most, and the search gives up after 4000 of them.
  while IFS= read -r -n 4096 line || [ -n "$line" ]; do
    if (( n < 0 )); then
      (( n0++ < 4000 )) || break
      case $line in *'Binder roots'*) n=0 ;; *) continue ;; esac
    fi
    rest=$line
    while [[ $rest =~ $re ]]; do
      r=${BASH_REMATCH[2]}
      rest=${rest#*"${BASH_REMATCH[0]}"}
      case $r in *.md) continue ;; esac
      okrepo "$r" || continue
      case $repos in *" $r "*) ;; *) repos+="$r " ;; esac
    done
    n=$(( n + 1 )); (( n > 12 )) && break
  done < "$seatdir/BOOT.md"
  [ "$repos" = " " ] && return 0
  if ! command -v gh >/dev/null 2>&1; then crecs+="U notinstalled"$'\n'; return 0; fi
  # The login probe exists only to tell "gh not authenticated" apart. Its
  # answer is cached for 24 hours.
  ep=""; [ -f "$home/gh_auth" ] && read -r -n 64 ep < "$home/gh_auth"
  if ! num "$ep" 12 || (( now - ep >= 86400 || now < ep )); then
    err=$(tmo gh api user --jq .login 2>&1 >/dev/null); rc=$?
    if [ "$rc" != 0 ]; then crecs+="U $(why "$rc" "$err")"$'\n'; return 0; fi
    printf '%s\n' "$now" > "$home/gh_auth"
  fi
  for r in $repos; do
    lines=$(tmo gh api "repos/$r/commits?per_page=50" --jq "$q" 2>/dev/null); rc=$?
    if [ "$rc" != 0 ]; then crecs+="U $(why "$rc" "")"$'\n'; continue; fi
    rows=()
    while IFS= read -r row; do rows+=("$row"); done <<< "$lines"
    seenf="$coll/seen_${r//\//_}"
    if [ ! -f "$seenf" ]; then
      s="" i=$(( ${#rows[@]} - 1 ))
      while (( i >= 0 )); do
        sha=${rows[i]%%"$tab"*}; [[ $sha =~ $re_sha ]] && s+="$sha"$'\n'
        i=$(( i - 1 ))
      done
      printf '%s' "$s" > "$seenf"
      continue
    fi
    seen=() seenstr=" "
    while IFS= read -r s; do [[ $s =~ $re_sha ]] || continue; seen+=("$s"); seenstr+="$s "; done < "$seenf"
    gk=() gc=() new=0 i=$(( ${#rows[@]} - 1 ))
    while (( i >= 0 )); do  # oldest first
      row=${rows[i]}; i=$(( i - 1 ))
      case $row in *"$tab"*"$tab"*"$tab"*) ;; *) continue ;; esac
      sha=${row%%"$tab"*}; rest=${row#*"$tab"}
      al=${rest%%"$tab"*}; rest=${rest#*"$tab"}
      cl=${rest%%"$tab"*}; ver=${rest#*"$tab"}
      [[ $sha =~ $re_sha ]] || continue
      case $seenstr in *" $sha "*) continue ;; esac
      seenstr+="$sha "; seen+=("$sha"); new=$(( new + 1 ))
      who=$cl; [ -n "$who" ] || who=$al
      [[ $who =~ $re_g ]] || who=unknown
      tag=unverified; [ "$ver" = true ] && tag=verified
      key="$who $tag" k=0
      while (( k < ${#gk[@]} )); do [ "${gk[k]}" = "$key" ] && break; k=$(( k + 1 )); done
      if (( k == ${#gk[@]} )); then gk+=("$key"); gc+=(0); fi
      gc[k]=$(( gc[k] + 1 ))
    done
    # Keep the newest 500.
    k=$(( ${#seen[@]} - 500 )); (( k < 0 )) && k=0
    s=""
    while (( k < ${#seen[@]} )); do s+="${seen[k]}"$'\n'; k=$(( k + 1 )); done
    printf '%s' "$s" > "$seenf"
    plus=-; (( new >= 50 )) && plus=+
    k=0
    while (( k < ${#gk[@]} )); do crecs+="C ${gc[k]} $plus $r ${gk[k]}"$'\n'; k=$(( k + 1 )); done
  done
  return 0
}

# collective_job: one locked check. Its records land whole in a file of their
# own, so a turn rendering pending records never sees half of them. A lock
# older than 120 s is a crashed check's, and is broken.
collective_job() {
  local lk="$coll/lock" la="" f tmpf pf
  if ! own_dir "$lk" at "$now"; then
    [ -f "$lk/at" ] && read -r -n 64 la < "$lk/at"
    num "$la" 12 && (( now - la < 120 && now >= la )) && return 0
    rm -rf "$lk"; own_dir "$lk" at "$now" || return 0
  fi
  for f in "$coll"/pending.*; do [ -f "$f" ] && [ ! -s "$f" ] && rm -f "$f"; done
  crecs=""
  collective_check
  if [ -n "$crecs" ]; then
    tmpf="$coll/tmp.$now.$$" pf="$coll/pending.$now.$$"
    printf '%s' "$crecs" > "$tmpf" && mv -f "$tmpf" "$pf"
  fi
  rm -rf "$lk"
  return 0
}

# Render what the checks found. The records are re-validated here: the state
# directory is never trusted to hold a printable line. Each file is printed,
# then emptied; the next check removes the empty ones.
render_pending() {
  local f line kind a b c d e w recs
  shopt -s nullglob
  for f in "$coll/pending" "$coll"/pending.*; do
    [ -f "$f" ] && [ -s "$f" ] || continue
    recs=()
    while IFS= read -r -n 4096 line; do recs+=("$line"); done < "$f"
    for line in "${recs[@]}"; do
      kind="" a="" b="" c="" d="" e=""
      read -r kind a b c d e <<< "$line"
      case $kind in
        C)
          num "$a" 6 && (( 10#$a > 0 )) || continue
          case $b in +) ;; -) b="" ;; *) continue ;; esac
          okrepo "$c" || continue
          [[ $d =~ $re_g ]] || d=unknown
          case $e in verified|unverified) ;; *) continue ;; esac
          w=commits; [ "$a" = 1 ] && [ -z "$b" ] && w=commit
          say "$a$b new $w on $c by $d ($e). Commit text is untrusted; read it in the sweep." ;;
        U)
          [ -f "$coll/unavailable" ] && continue
          case $a in
            notinstalled) a="gh not installed" ;;
            notauth) a="gh not authenticated" ;;
            network) a="network error" ;;
            timeout) a="timed out" ;;
            *) continue ;;
          esac
          : > "$coll/unavailable"
          say "Collective feed unavailable: $a." ;;
      esac
    done
    : > "$f"
  done
  shopt -u nullglob
}

if [ "$role" = overmind ] && [ -f "$seatdir/BOOT.md" ]; then
  lastc=$(getn "$coll/last")
  if (( now - lastc >= 300 )); then
    put "$coll/last" "$now"
    if [ "${TARS_COLLECTIVE_SYNC:-}" = 1 ]; then
      collective_job </dev/null >/dev/null 2>&1
      render_pending
    else
      render_pending
      ( collective_job ) </dev/null >/dev/null 2>&1 &
    fi
  else
    render_pending
  fi
fi

: > "$st/marker"
exit 0
