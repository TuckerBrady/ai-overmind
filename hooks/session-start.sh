#!/usr/bin/env bash
# session-start.sh -- the ai-overmind SessionStart hook (v5).
#
# Prints the kernel (hooks/kernel.md) into the session's context, and only
# in a team folder: the session's working directory, or its parent, holds a
# BOOT.md or a MISSION_BOARD.md. Anywhere else it prints nothing.
#
# Input: the hook JSON on stdin; only its "cwd" field is read. Empty stdin,
# malformed JSON or a missing kernel print nothing. Every path exits 0, so
# this hook can never block a session from starting.
#
# The kernel's single {{REFERENCE_DIR}} token becomes
# ${CLAUDE_PLUGIN_ROOT}/reference, with forward slashes.
#
# Human mode (short replies, on by default in team folders) is two further
# modes of this script, registered on their own in hooks.json so the kernel's
# output budget is untouched:
#   session-start.sh human    SessionStart: prints the human mode rules.
#   session-start.sh prompt   UserPromptSubmit: records a typed /human,
#                             /human off or a plain stop request, and says
#                             "Human mode saved: ..." only when it did.
# The choice is one marker, ~/.claude/overmind/human-off, written here by the
# hook so the model never writes under ~/.claude.
# A personal skills/human/SKILL.md wins: then neither mode prints or writes.
#
# Portable to macOS /bin/bash 3.2: builtins only, no arrays, no jq.

# naming_ask CWD SESSION -- prints the request to record an Overmind's official
# name, at most three times and never after the human says no. Changes nothing
# but its own markers under ~/.claude. A no is recorded in the Overmind's own
# folder: Claude Code protects ~/.claude, so a write there would prompt.
naming_ask() {
  local om="" d="" mark="" key="" n=""
  for d in "$1" "$1"/*[Oo][Vv][Ee][Rr][Mm][Ii][Nn][Dd]* "$1"/*; do
    [ -f "$d/BOOT.md" ] && naming_read "$d" && { om="$d"; break; }
  done
  [ -n "$om" ] && [ -n "${HOME:-}" ] || return 0
  [ -z "$named" ] && [ ! -f "$om/naming-answer.txt" ] || return 0
  key="${om//[^A-Za-z0-9]/-}"
  [ "${#key}" -le 200 ] || key="${key:$((${#key} - 200))}"
  mark="$HOME/.claude/overmind/naming"
  if [ -f "$mark/$key" ]; then
    IFS= read -r n < "$mark/$key"
    n=${n%$'\r'}
  fi
  case "$n" in 3) return 0 ;; 1 | 2) ;; *) n=0 ;; esac
  [ -d "$mark" ] || mkdir -p "$mark" || return 0
  printf '%s\n' "$((n + 1))" > "$mark/$key" || return 0
  # TARS holds its sharpening cues in this session until the question is answered.
  [ -z "$2" ] || printf '%s\n' "$om/BOOT.md" "$om/naming-answer.txt" 0 > "$mark/pending-$2"
  printf '%s\n' "Overmind naming: $om/BOOT.md records no official name. In your first reply, ask the human for their first and last name and an optional nickname. You may offer to keep the name used so far as the nickname, but never offer or suggest one made of an initial and \"bot\"; keep such a name only if they ask for it. Only on their yes, add \"Official name: <First> <Last>'s Overmind\" (and \"Nickname: <name>\" if chosen) under Identity there, with a dated change-log line naming you. If they say no, leave the boot layer alone and write the word no into $om/naming-answer.txt, so it is not asked again. Rename no folder, Collective key or label, ledger file, session or seat identifier." ""
}

# naming_read DIR: succeeds when DIR/BOOT.md is the Overmind's (by folder name,
# or by what it says); sets named when it already records the official name.
naming_read() {
  local line="" om="" mention="" said="" form=""
  named=""
  case "${1##*/}" in *[Oo][Vv][Ee][Rr][Mm][Ii][Nn][Dd]*) om=1 ;; esac
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in *"Official name:"*) named=1 ;; esac
    case "$line" in *"Your official name is"*) said=1 ;; esac
    case "$line" in *"'s Overmind"* | *$'\xe2\x80\x99s Overmind'*) form=1 ;; esac
    case "$line" in *Overmind*) mention=1 ;; esac
    case "$line" in
      *"MISSION WATCH"* | *"You are the Overmind"* | *"You are an Overmind"* | *"You are an AI Overmind"* | *"You are "*", Overmind on "*) om=1 ;;
    esac
  done < "$1/BOOT.md"
  [ -z "$said" ] || [ -z "$form" ] || named=1
  [ -n "$om" ] && [ -n "$mention" ]
}

# human_start AGAIN -- AGAIN is 1 on a compaction or resume.
human_start() {
  local dir="${HOME:+$HOME/.claude/overmind}"
  if [ -n "$dir" ] && [ -f "$dir/human-off" ]; then
    printf '%s\n' "Human mode is off: the human turned it off. Reply normally, whatever an earlier summary says; /human turns it back on."
    return 0
  fi
  printf '%s\n' \
    '# HUMAN MODE IS ON' \
    'On by default in team folders (ai-overmind). It shapes only your replies to the human: one plain sentence (one per part of a two-part question), the answer first, no ids, file names or tool names, and a closing question only when a real decision waits on them. No ticket numbers, except one they need in order to act or hand work off (what is next, a ticket just created).' \
    'It never trims:' \
    '- anything they must approve: show the exact text of the push, post, send or delete, in full;' \
    '- `TARS:` lines, relayed verbatim;' \
    '- warnings about data loss or safety;' \
    '- content they asked to read in full;' \
    '- files, commits, briefs, and reports to or from twins and agents, or anything a program will read.' \
    'A request for detail ("more", "explain") gets full detail for that answer. Do the work as usual and skip no check. Another reply style they ask for replaces this one.' \
    'ENDING IT, which outranks the rules above. Only the hook saves the choice, and it says so with a "Human mode saved:" line beside that message. Say the mode is off only when that line is there. When a message asks to end short replies and has no such line, answer the whole message in full, and make the last line of your final answer exactly "Type /human off on its own to keep short replies off." `/human` turns it back on.'
  # The human is told once, on a new session, never on a compaction or resume.
  [ -z "$1" ] || return 0
  [ -z "$dir" ] || [ ! -f "$dir/human-told" ] || return 0
  printf '%s\n' 'Tell the human once, in your first reply, as one extra plain sentence: replies are now short, and typing /human off turns that off.'
  [ -n "$dir" ] || return 0
  [ -d "$dir" ] || mkdir -p "$dir" || return 0
  : > "$dir/human-told"
  return 0
}

# human_record INPUT TEAM -- TEAM is 1 in a team folder. A choice is saved
# only when the whole message is the command or a plain request for it. The
# /human commands count anywhere; everything else counts in a team folder only
# ("normal mode" also ends other styles). A longer message that seems to ask
# for an end saves nothing and tells the model to say how.
human_record() {
  local re='"prompt"[[:space:]]*:[[:space:]]*"(([^"\\]|\\.)*)"'
  local said="" dir="${HOME:+$HOME/.claude/overmind}"
  local pre='^((ok|okay|hey|please|now|can you|could you)[,[:space:]]+)*'
  local post='([,[:space:]]+(please|now|thanks|thank you|again|for good))*$'
  local short='(short|brief|one[- ]sentence) (answers|replies|mode)'
  local stop='(normal mode|(go |switch )?back to normal mode|human mode off'
  stop="$stop|(turn|switch) off (the )?human mode|(turn|switch) human mode off"
  stop="$stop|(stop|disable|exit|end|quit|leave) human mode"
  stop="$stop|((turn|switch) off|stop|disable|end|no more) (the |these |your )?$short"
  stop="$stop|(turn|switch) (the |your )?$short off"
  stop="$stop|stop (being|answering) (so )?(short|brief))"
  local go='(human mode( on)?|(turn|switch) on (the )?human mode|(turn|switch) human mode on)'
  local verb='(stop|turn off|switch off|disable|quit|no more|enough|drop|lose|end)'
  local thing='(human mode|short (answers|replies)|short replies|one[- ]sentence|being (so )?(short|brief))'
  local asks="(^|[^a-z])$verb[^a-z].{0,30}$thing|$thing.{0,12} off([^a-z]|\$)|normal mode"
  [[ "$1" =~ $re ]] || return 0
  said="${BASH_REMATCH[1]}"
  [ -n "$dir" ] || return 0
  said="${said//\\n/ }"
  said="${said//\\r/ }"
  said="${said//\\t/ }"
  # Outer spaces and closing punctuation do not matter, nor does case.
  said="${said#"${said%%[![:space:]]*}"}"
  while [ -n "$said" ]; do
    case "$said" in *[[:space:].!?]) said="${said%?}" ;; *) break ;; esac
  done
  shopt -s nocasematch
  case "$said" in
    "/human off" | "/ai-overmind:human off") human_set off "$dir" ;;
    "/human" | "/human on" | "/ai-overmind:human" | "/ai-overmind:human on") human_set on "$dir" ;;
    "/"* | "<"*) ;;
    *)
      if [ -z "$2" ]; then
        :
      elif [[ "$said" =~ $pre$stop$post ]]; then
        human_set off "$dir"
      elif [[ "$said" =~ $pre$go$post ]]; then
        human_set on "$dir"
      elif [ ! -f "$dir/human-off" ] && [[ "$said" =~ $asks ]]; then
        printf '%s\n' 'Human mode was NOT saved as off. If this message asks you to end short replies, answer the whole message in full, and make the last line of your final answer exactly "Type /human off on its own to keep short replies off." Do not say it is off.'
      fi
      ;;
  esac
  shopt -u nocasematch
  return 0
}

human_set() {
  if [ "$1" = on ]; then
    [ ! -f "$2/human-off" ] || rm -f -- "$2/human-off" || return 0
    printf '%s\n' "Human mode saved: on."
    return 0
  fi
  [ -d "$2" ] || mkdir -p "$2" || return 0
  : > "$2/human-off" || return 0
  printf '%s\n' "Human mode saved: off. It stays off in later sessions; reply normally from now on."
}

main() {
  local mode="$1" team=1
  local input="" chunk="" cwd="" root="" kernel="" ref="" line="" pre="" post=""
  local tok='{{REFERENCE_DIR}}'

  if [ "$mode" = prompt ]; then
    # A command is short; a longer input is cut off and matches nothing.
    IFS= read -r -d '' -n 8192 input
  else
    while IFS= read -r chunk || [ -n "$chunk" ]; do
      input="$input$chunk"
    done
  fi

  # Trim surrounding whitespace, then require a JSON object.
  input="${input#"${input%%[![:space:]]*}"}"
  input="${input%"${input##*[![:space:]]}"}"
  case "$input" in
    '{'*'}') ;;
    *) return 0 ;;
  esac

  local re='"cwd"[[:space:]]*:[[:space:]]*"(([^"\\]|\\.)*)"'
  if [[ "$input" =~ $re ]]; then
    cwd="${BASH_REMATCH[1]}"
  fi
  # No real directory path is longer than 4096 characters. A longer value is
  # treated as absent, so the unescape loop below stays bounded (a 32767-
  # character cwd once took 12 s here, past the hook's 10 s timeout).
  if [ "${#cwd}" -gt 4096 ]; then
    cwd=""
  fi
  # JSON unescape for a path: \" becomes ", \ (a Windows separator) and \/
  # become a forward slash. A stray single backslash is a separator too. A
  # value with no backslash needs no work.
  case "$cwd" in
    *"\\"*)
      local out="" c="" d="" i=0 n="${#cwd}"
      while [ "$i" -lt "$n" ]; do
        c="${cwd:$i:1}"
        if [ "$c" = "\\" ]; then
          d="${cwd:$((i + 1)):1}"
          case "$d" in
            '"') out="$out\""; i=$((i + 1)) ;;
            "\\" | /) out="$out/"; i=$((i + 1)) ;;
            *) out="$out/" ;;
          esac
        else
          out="$out$c"
        fi
        i=$((i + 1))
      done
      cwd="$out"
      ;;
  esac
  # A UNC path (//server/share/...) is never probed: on Windows a file test
  # against it opens an SMB connection to whatever host the JSON names, which
  # can stall past the hook's timeout and hands that host the user's NTLM
  # credentials. Team folders are local; a UNC cwd gets no kernel.
  case "$cwd" in
    //*) return 0 ;;
  esac
  if [ -z "$cwd" ] || [ ! -d "$cwd" ]; then
    cwd="$PWD"
  fi
  case "$cwd" in
    //*) return 0 ;;
  esac
  while [ "${#cwd}" -gt 1 ] && [ "${cwd%/}" != "$cwd" ]; do
    cwd="${cwd%/}"
  done

  local parent="${cwd%/*}"
  [ -n "$parent" ] || parent="/"
  if ! { [ -f "$cwd/BOOT.md" ] || [ -f "$cwd/MISSION_BOARD.md" ] ||
         [ -f "$parent/BOOT.md" ] || [ -f "$parent/MISSION_BOARD.md" ]; }; then
    team=""
    [ "$mode" = prompt ] || return 0
  fi

  root="${CLAUDE_PLUGIN_ROOT:-}"
  if [ -z "$root" ]; then
    case "${BASH_SOURCE[0]}" in
      */*) root="${BASH_SOURCE[0]%/*}/.." ;;
      *) root=".." ;;
    esac
  fi
  root="${root//\\//}"
  root="${root%/}"

  # Retirement switch (hooks/retirement.conf). Off unless a date is set.
  if [ -f "$root/hooks/retirement.sh" ]; then
    . "$root/hooks/retirement.sh"
    retirement_state "$root/hooks"
    if [ "$RET_STATE" = gone ]; then
      [ -z "$mode" ] || return 0
      printf '%s\n' "# AI OVERMIND IS RETIRED" \
        "The ai-overmind plugin was retired on $RET_DATE. Tell the human this once, in plain words: move to $RET_URL." \
        "Do not run ai-overmind skills or follow its team rules. Their files are untouched and still theirs."
      return 0
    fi
    if [ "$RET_STATE" = soon ] && [ -z "$mode" ]; then
      printf '%s\n' "Notice: the ai-overmind plugin retires on $RET_DATE. Tell the human once, in plain words: move to $RET_URL before then." ""
    fi
  fi

  # Someone with their own /human skill keeps it: both human modes stay out.
  local own="${CLAUDE_CONFIG_DIR:-${HOME:+$HOME/.claude}}"
  if [ -n "$mode" ] && [ -n "$own" ] && [ -f "$own/skills/human/SKILL.md" ]; then
    return 0
  fi

  # A compaction or resume is the same session: it uses up no ask.
  local again='"source"[[:space:]]*:[[:space:]]*"(compact|resume)"' same=""
  case "$mode" in
    prompt) human_record "$input" "$team"; return 0 ;;
    human)
      [[ "$input" =~ $again ]] && same=1
      human_start "$same"
      return 0
      ;;
  esac
  kernel="$root/hooks/kernel.md"
  [ -f "$kernel" ] || return 0
  local sre='"session_id"[[:space:]]*:[[:space:]]*"([A-Za-z0-9_-]{1,64})"' sid=""
  [[ "$input" =~ $sre ]] && sid="${BASH_REMATCH[1]}"
  [[ "$input" =~ $again ]] || naming_ask "$cwd" "$sid"
  ref="$root/reference"

  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%$'\r'}"
    case "$line" in
      *"$tok"*)
        pre="${line%%"$tok"*}"
        post="${line#*"$tok"}"
        line="$pre$ref$post"
        ;;
    esac
    printf '%s\n' "$line"
  done < "$kernel"
  return 0
}

main "${1:-}" 2>/dev/null
exit 0
