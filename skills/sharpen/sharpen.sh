#!/usr/bin/env bash
# skills/sharpen/sharpen.sh -- the helper behind /sharpen (OPS-092, v5.2.0).
#
#   sharpen.sh <scan|mark|last|snap|guard|undo|undone|purge|runs|usage|twins|age|slug|memdir> [args]
#
#   scan  [--seat DIR | --dir TRANSCRIPT_DIR] [--since ISO]
#       The human's own typed lines from a seat's Claude Code transcripts, one
#       per line as "<timestamp> <text>", oldest first, secrets redacted,
#       bounded. With --dir the marks belong to the working directory's seat.
#   mark  [--seat DIR]            promote the pending mark (scan's start) to last
#   last  [--seat DIR]            print the last mark; exit 1 when none
#   snap  RUN FILE [--seat DIR]   remember FILE's current state for run RUN
#   guard RUN FILE [--seat DIR]   after writing FILE: exit 1 and put back the
#                                 last good state when the NEW text looks like a
#                                 secret, else record what the run left there
#   guard FILE                    exit 1 when FILE holds secret-looking text
#   undo  RUN [FILE] [--seat DIR] take run RUN back (or just FILE). It never
#                                 overwrites what was changed since
#   undone [--seat DIR]           the lines the human has undone, never to be saved again
#   purge                         delete every backup copy that holds a secret
#   runs  [--seat DIR]            list the seat's runs, newest first
#
# A RUN is YYYYMMDD or YYYYMMDD-N; /dream prefixes its runs with "dream-".
#   usage --root DIR [--days N]   per-seat sessions, messages, last active
#   twins --root DIR [--days N]   splinter-twin spawns per role (default 30 days)
#   age   --root DIR [--days N]   per seat, "old" (has files over N days) or "new"
#   slug  PATH                    the folder name Claude Code gives PATH
#   memdir [--seat DIR]           the seat's auto-memory folder (the whole
#                                 repository's when the seat is inside git)
#
# Exit 0 success, 1 a check failed (no data, a guard hit), 2 bad usage.
# Seams, each defaulting to production: SHARPEN_PROJECTS ($HOME/.claude/projects),
# SHARPEN_HOME ($HOME/.claude/sharpen), SHARPEN_NOW (epoch seconds).
#
# No jq, python, perl or node: awk, sed, grep, sort, find, cksum and bash 3.2
# builtins only, and only flags POSIX or BSD agree on. Transcript text is data:
# nothing here ever executes or evaluates it. Written clean room for this repo.

export LC_ALL=C
usage_line='usage: sharpen.sh <scan|mark|last|snap|guard|undo|undone|purge|runs|usage|twins|age|slug|memdir> [args]'
tab=$'\t' nl=$'\n'
tmp=""
cleanup() { [ -n "$tmp" ] && rm -rf "$tmp"; }
trap cleanup EXIT
die_usage() { printf '%s\n' "$usage_line" >&2; exit 2; }
mktmp() { [ -n "$tmp" ] || tmp=$(mktemp -d "${TMPDIR:-/tmp}/sharpen.XXXXXX") || exit 1; }

SHARPEN_PROJECTS=${SHARPEN_PROJECTS:-$HOME/.claude/projects}
SHARPEN_HOME=${SHARPEN_HOME:-$HOME/.claude/sharpen}

# ------------------------------------------------------------------ the one pattern set
# Scan's redaction and the guard are the same two stages, sed then awk, so they
# agree. It is a filter for common shapes, not a guarantee. sed holds the
# patterns with a fixed shape; awk the ones that need a second look (long
# tokens, keyword values, card numbers). No awk intervals: not every awk has them.
# B: a shape must start a word ("ask-..." is not "sk-..."). A "\n" or "\t"
# escape in transcript text counts as a word break.
B='(^|\\[nrt]|[^A-Za-z0-9_-])'
SHAPES=(
  'sk-[A-Za-z0-9_-]{16,}'
  '(sk|rk)_(live|test)_[A-Za-z0-9]{10,}'
  'gh[pousr]_[A-Za-z0-9]{20,}'
  'github_pat_[A-Za-z0-9_]{20,}'
  'glpat-[A-Za-z0-9_-]{20,}'
  'xox[abprs]-[A-Za-z0-9-]{10,}'
  'AKIA[0-9A-Z]{16}'
  'AIza[0-9A-Za-z_-]{30,}'
)
MK='<<R>>'

IFS= read -r -d '' AWK_REDACT <<'AWKEOF'
# A long run is a secret when it is bare hex (but not 40, a git commit), or is
# 40 or longer and some part of it is not a word, a number or a short chunk
# (file names and paths are made of those).
function secretish(t,   n, p, i) {
  if (length(t) < 32) return 0
  if (t ~ /^[0-9a-fA-F]+$/) return length(t) != 40
  if (length(t) < 40) return 0
  n = split(t, p, /[\/_+=.-]+/)
  for (i = 1; i <= n; i++) {
    if (length(p[i]) <= 8) continue
    if (p[i] ~ /^[a-z]*([A-Z][a-z]+)*[0-9]*$/ || p[i] ~ /^[A-Z]+[0-9]*$/ || p[i] ~ /^[A-Z][A-Z][a-z]+([A-Z][a-z]+)*[0-9]*$/) continue
    return 1
  }
  return 0
}
function tokens(s,   out, t, pre) {
  out = ""
  while (match(s, /[A-Za-z0-9+\/_=-]+/)) {
    pre = substr(s, 1, RSTART - 1); t = substr(s, RSTART, RLENGTH); s = substr(s, RSTART + RLENGTH)
    if (substr(pre, length(pre), 1) == "\\" && t ~ /^[nrt]/) { pre = pre substr(t, 1, 1); t = substr(t, 2) }
    out = out pre (secretish(t) ? MK : t)
  }
  return out s
}
# password=x, token: x, password is x, password for y is x, pass: x, token x.
# After "=" any value goes; after ":" or "is" the value has to look like one, or
# (":" and "password is") end the line.
function keywords(s,   out, low, kw, rest, sep, val, core, after, last, hit, prev, pw, at, bare) {
  out = ""
  while (1) {
    low = tolower(s)
    if (!match(low, /passphrase|password|passwd|passcode|pass|pwd|secret|token|api[ _-]?key/)) break
    at = RSTART; kw = substr(low, RSTART, RLENGTH)
    prev = at > 1 ? substr(low, at - 1, 1) : tolower(substr(out, length(out), 1))
    out = out substr(s, 1, at + RLENGTH - 1); s = substr(s, at + RLENGTH)
    if (kw == "pass" && (prev ~ /[a-z]/ || s !~ /^[=:]/)) continue
    pw = (kw ~ /^(passphrase|password|passwd|passcode|pwd|pass)$/)
    bare = 0
    if (match(s, /^["'*_`]*[ ]*[=:][ ]*["'*_`]*/)) sep = substr(s, 1, RLENGTH)
    else if (match(s, /^[ ]+[Ii][Ss][ ]+["'*_`]*/)) sep = substr(s, 1, RLENGTH)
    else if (pw && match(s, /^[ ]+[Ff][Oo][Rr]([ ]+[^ =:]+)?([ ]+[^ =:]+)?([ ]+[^ =:]+)?([ ]+[^ =:]+)?[ ]+[Ii][Ss][ ]+["'*_`]*/)) sep = substr(s, 1, RLENGTH)
    else if (kw == "token" && match(s, /^[ ]+["'`]*/)) { sep = substr(s, 1, RLENGTH); bare = 1 }
    else continue
    rest = substr(s, length(sep) + 1)
    if (!match(rest, /^[^ ]+/)) continue
    val = substr(rest, 1, RLENGTH); after = substr(rest, RLENGTH + 1)
    core = val; sub(/(\\[nrt])+.*$/, "", core); gsub(/^[("'\[{<]+|[.,;:!?"'`*)\]}>]+$/, "", core)
    if (core !~ /[A-Za-z0-9]/ || index(val, MK) == 1) continue
    last = (after ~ /^[ ]*$/)
    if (bare) hit = (length(core) >= 12 && core ~ /[0-9]/ && core ~ /[A-Za-z]/)
    else if (kw == "pass") hit = (length(core) >= 4 && core !~ /^[0-9]+$/ && (last || core ~ /[0-9!@#$%^&*+=]/))
    else if (index(sep, "=")) hit = 1
    else if (core ~ /[0-9!@#$%^&*+=]/) hit = 1
    else if (index(sep, ":")) hit = last
    else {
      hit = (pw && (last || kw == "passphrase") && tolower(core) !~ /^(wrong|expired|set|unset|safe|stored|there|needed|required|changed|rotated|missing|empty|correct-horse|invalid|fine|ok|secret|gone|saved|weak|strong|not|in|the|a)$/)
      if (hit && kw == "passphrase") after = ""
    }
    if (hit) { out = out sep MK; s = after }
  }
  return out s
}
function luhn(d,   i, n, v, sum) {
  n = length(d)
  for (i = 0; i < n; i++) {
    v = substr(d, n - i, 1) + 0
    if (i % 2) { v *= 2; if (v > 9) v -= 9 }
    sum += v
  }
  return sum % 10 == 0
}
function cards(s,   out, t, d, pre, next1, c) {
  out = ""
  while (match(s, /[0-9]([ -]?[0-9])*/)) {
    pre = substr(s, 1, RSTART - 1); t = substr(s, RSTART, RLENGTH); s = substr(s, RSTART + RLENGTH)
    d = t; gsub(/[ -]/, "", d)
    out = out pre
    c = substr(out, length(out), 1); next1 = substr(s, 1, 1)
    if (length(d) >= 13 && length(d) <= 19 && d ~ /^[3-6]/ && next1 !~ /[A-Za-z0-9]/ &&
        (c !~ /[A-Za-z0-9]/ || out ~ /\\[nrt]$/) && luhn(d)) out = out MK
    else out = out t
  }
  return out s
}
BEGIN { MK = "<<R>>" }
{ print cards(tokens(keywords($0))) }
AWKEOF

# write_patterns DIR: DIR/redact.sed and DIR/redact.awk.
write_patterns() {
  local p
  : > "$1/redact.sed"
  for p in "${SHAPES[@]}"; do
    printf 's#%s(%s)#\\1%s#g\n' "$B" "$p" "$MK" >> "$1/redact.sed"
  done
  {
    printf 's#[Bb]earer [A-Za-z0-9._~+/=-]{16,}#%s#g\n' "$MK"
    printf 's#-----BEGIN [A-Z ]*PRIVATE KEY-----#%s#g\n' "$MK"
    printf 's#([A-Za-z][A-Za-z0-9+.-]*://[^/ :@"]*:)[^/ @"]+@#\\1%s@#g\n' "$MK"
    printf 's#(^|[^0-9])[0-9]{8,10}:[A-Za-z0-9_-]{30,}#\\1%s#g\n' "$MK"
    printf 's#(^|\\\\[nrt]|[^0-9A-Za-z-])[0-9]{3}-[0-9]{2}-[0-9]{4}($|[^0-9A-Za-z-])#\\1%s\\2#g\n' "$MK"
  } >> "$1/redact.sed"
  printf '%s\n' "$AWK_REDACT" > "$1/redact.awk"
}
redact() { sed -E -f "$tmp/redact.sed" | awk -f "$tmp/redact.awk"; }

# ------------------------------------------------------------------ dates (pure bash)
nowepoch() {
  local n=${SHARPEN_NOW:-}
  case $n in ''|*[!0-9]*) n=${EPOCHSECONDS:-$(date +%s)} ;; esac
  printf '%s' "$n"
}
# iso_from_epoch EPOCH: YYYY-MM-DDTHH:MM:SSZ (UTC), civil-from-days arithmetic.
iso_from_epoch() {
  local e=$1 z s era doe yoe y doy mp d m
  z=$(( e / 86400 )); s=$(( e % 86400 ))
  z=$(( z + 719468 ))
  era=$(( z / 146097 )); doe=$(( z - era * 146097 ))
  yoe=$(( (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365 ))
  y=$(( yoe + era * 400 ))
  doy=$(( doe - (365 * yoe + yoe / 4 - yoe / 100) ))
  mp=$(( (5 * doy + 2) / 153 ))
  d=$(( doy - (153 * mp + 2) / 5 + 1 ))
  if (( mp < 10 )); then m=$(( mp + 3 )); else m=$(( mp - 9 )); fi
  (( m <= 2 )) && y=$(( y + 1 ))
  printf '%04d-%02d-%02dT%02d:%02d:%02dZ' "$y" "$m" "$d" $(( s / 3600 )) $(( s % 3600 / 60 )) $(( s % 60 ))
}
re_iso='^([0-9]{4})-([0-9]{2})-([0-9]{2})T([0-9]{2}):([0-9]{2}):([0-9]{2})Z$'
# epoch_from_iso ISO: the epoch, or nothing when ISO is not in the one format.
epoch_from_iso() {
  local y m d era yoe mm doy doe
  [[ $1 =~ $re_iso ]] || return 1
  y=$(( 10#${BASH_REMATCH[1]} )); m=$(( 10#${BASH_REMATCH[2]} )); d=$(( 10#${BASH_REMATCH[3]} ))
  (( m <= 2 )) && y=$(( y - 1 ))
  era=$(( y / 400 )); yoe=$(( y - era * 400 ))
  if (( m > 2 )); then mm=$(( m - 3 )); else mm=$(( m + 9 )); fi
  doy=$(( (153 * mm + 2) / 5 + d - 1 ))
  doe=$(( yoe * 365 + yoe / 4 - yoe / 100 + doy ))
  printf '%s' $(( (era * 146097 + doe - 719468) * 86400 + 10#${BASH_REMATCH[4]} * 3600 + 10#${BASH_REMATCH[5]} * 60 + 10#${BASH_REMATCH[6]} ))
}

# ------------------------------------------------------------------ seats, slugs, state
# cyg FLAGS... PATH: cygpath, which only Windows has. Under LC_ALL=C it cuts a
# path at the first character that locale cannot hold, so it runs under UTF-8,
# and a result that lost characters is an error, never used.
cyg() {
  local in out a b
  for in in "$@"; do :; done
  out=$(LC_ALL=C.UTF-8 cygpath "$@" 2>/dev/null) || out=""
  a=${in//[ -~]/} b=${out//[ -~]/}
  if [ -z "$out" ] || [ "${#b}" -lt "${#a}" ]; then
    printf 'sharpen: cannot convert this path, nothing done for it: %s\n' "$in" >&2
    return 1
  fi
  # Past 260 characters cygpath adds the long-path prefix, which is neither
  # part of the folder name Claude Code uses nor safe to edit as text.
  out=${out#'\\?\'}
  printf '%s' "${out#'//?/'}"
}
# claude_name TEXT: Claude Code's project folder name for a path: one "-" for
# every UTF-16 code unit that is not an ASCII letter or digit (a 4-byte
# character is two) and, past 200, the first 200 plus "-" and the base-36 hash
# of the whole path.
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
# physical DIR: its real path, as Claude Code resolves a working directory
# (symlinks, "//", "." and ".." gone). Anything not a folder is left as given.
physical() {
  local d=""
  [ -d "$1" ] && d=$(CDPATH= cd -P -- "$1" 2>/dev/null && pwd -P)
  printf '%s' "${d:-$1}"
}
# slug PATH: the folder name for PATH. Where cygpath exists the Windows form is
# named (/c/Users/x is C--Users-x).
slug() {
  local p
  p=$(physical "$1")
  if command -v cygpath >/dev/null 2>&1; then p=$(cyg -w "$p") || return 1; fi
  claude_name "$p"
}
# statekey SLUG: the slug, or its first 80 characters, "-" and its cksum when it
# is over 100 characters long.
statekey() {
  local s=$1 ck
  if [ "${#s}" -le 100 ]; then printf '%s' "$s"; return; fi
  ck=$(printf '%s' "$s" | cksum); ck=${ck%% *}
  printf '%s-%s' "${s:0:80}" "$ck"
}
badpath() { case $1 in *"$tab"*|*"$nl"*) return 0 ;; esac; return 1; }
# canon PATH: one spelling per file, so /c/x, C:\x and a/./b name it once.
canon() {
  local p=${1//\\//} d
  if command -v cygpath >/dev/null 2>&1; then p=$(cyg -m -l "$p") || return 1; fi
  while case $p in ?*//*) true ;; *) false ;; esac; do p=${p:0:1}$(printf '%s' "${p:1}" | sed 's#//*#/#g'); done
  while case $p in */./*) true ;; *) false ;; esac; do p=${p/\/.\//\/}; done
  d=${p%/*}
  if [ -n "$d" ] && [ -d "$d" ]; then
    d=$(CDPATH= cd -P -- "$d" 2>/dev/null && pwd) && {
      if command -v cygpath >/dev/null 2>&1; then d=$(cyg -m -l "$d") || return 1; fi
      p="${d%/}/${p##*/}"
    }
  fi
  printf '%s' "$p"
}
# entry MANIFEST PATH: the "state<TAB>n<TAB>path" line for PATH. Windows file
# names ignore case.
entry() {
  local ci=""
  command -v cygpath >/dev/null 2>&1 && ci=1
  WANT=$2 awk -F'\t' -v CI="$ci" '
    BEGIN { w = ENVIRON["WANT"]; if (CI) w = tolower(w) }
    { p = $3; if (CI) p = tolower(p); if (p == w) { print; found = 1; exit } }
    END { exit !found }' "$1"
}
# added BASE FILE: the lines of FILE that BASE does not have, CR dropped.
added() {
  awk '{ sub(/\r$/, "") } FILENAME == ARGV[1] { c[$0]++; next } c[$0] > 0 { c[$0]--; next } { print }' "$1" "$2"
}
# norm FILE: its lines with CR dropped and each one ended, the form redaction
# gives back, so only a real redaction makes the two differ.
norm() { awk '{ sub(/\r$/, ""); print }' "$1"; }
# repo_of DIR: the main folder of the git repository holding DIR, else nothing.
# Claude Code keys auto memory on it, so every seat inside one repository
# shares one memory folder.
repo_of() {
  local d=$1 g=""
  while [ -n "$d" ]; do
    if [ -d "$d/.git" ]; then printf '%s' "$d"; return; fi
    if [ -f "$d/.git" ]; then
      IFS= read -r g < "$d/.git"; g=${g%$'\r'}; g=${g#gitdir: }; g=${g//\\//}
      case $g in */.git/worktrees/*) printf '%s' "${g%/.git/worktrees/*}" ;; *) printf '%s' "$d" ;; esac
      return
    fi
    case $d in */*) d=${d%/*} ;; *) d="" ;; esac
  done
}

# ------------------------------------------------------------------ arguments
[ $# -ge 1 ] || die_usage
sub=$1; shift
case $sub in scan|mark|last|snap|guard|undo|undone|purge|runs|usage|twins|age|slug|memdir) ;; *) die_usage ;; esac
seat="" dir="" since="" root="" days=""
pos=()
while [ $# -gt 0 ]; do
  case $1 in
    --seat)  [ $# -ge 2 ] && [ -n "$2" ] || die_usage; seat=$2; shift 2 ;;
    --dir)   [ $# -ge 2 ] && [ -n "$2" ] || die_usage; dir=$2; shift 2 ;;
    --since) [ $# -ge 2 ] || die_usage; since=$2; have_since=1; shift 2 ;;
    --root)  [ $# -ge 2 ] && [ -n "$2" ] || die_usage; root=$2; shift 2 ;;
    --days)  [ $# -ge 2 ] || die_usage; days=$2; have_days=1; shift 2 ;;
    --*)     die_usage ;;
    *)       pos+=("$1"); shift ;;
  esac
done
# which options and how many positionals each subcommand takes
npos=0
case $sub in
  scan)   [ -z "$root$days" ] && [ -z "${have_days:-}" ] || die_usage ;;
  mark|last|runs|memdir|undone|purge) [ -z "$dir$root$days$since" ] && [ -z "${have_since:-}${have_days:-}" ] || die_usage ;;
  snap)   npos=2; [ -z "$dir$root$days$since" ] && [ -z "${have_since:-}${have_days:-}" ] || die_usage ;;
  undo)   npos=1; [ "${#pos[@]}" -eq 2 ] && npos=2; [ -z "$dir$root$days$since" ] && [ -z "${have_since:-}${have_days:-}" ] || die_usage ;;
  guard)  npos=1; [ "${#pos[@]}" -eq 2 ] && npos=2; [ -z "$dir$root$days$since" ] && [ -z "${have_since:-}${have_days:-}" ] || die_usage
          [ "$npos" -eq 1 ] && [ -n "$seat" ] && die_usage ;;
  slug)   npos=1; [ -z "$seat$dir$root$days$since" ] && [ -z "${have_since:-}${have_days:-}" ] || die_usage ;;
  usage|twins|age) [ -z "$seat$dir$since" ] && [ -z "${have_since:-}" ] || die_usage ;;
esac
[ "${#pos[@]}" -eq "$npos" ] || die_usage
[ -n "$seat" ] && [ -n "$dir" ] && die_usage

if [ "$sub" = slug ]; then
  badpath "${pos[0]}" && die_usage
  slug "${pos[0]}" || exit 1; printf '\n'
  exit 0
fi

# The seat: --seat, else the working directory. A tab or newline is refused.
if [ "$sub" != usage ] && [ "$sub" != twins ] && [ "$sub" != age ]; then
  [ -n "$seat" ] || seat=$PWD
  while [ "${#seat}" -gt 1 ] && [ "${seat%/}" != "$seat" ]; do seat=${seat%/}; done
  badpath "$seat" && die_usage
  seat=$(physical "$seat")
  seatslug=$(slug "$seat") || exit 1
  sdir="$SHARPEN_HOME/$(statekey "$seatslug")"
fi

# run id: YYYYMMDD, or YYYYMMDD-N. Checked before any disk is touched.
re_run='^(dream-)?[0-9]{8}(-[0-9]{1,3})?$'
case $sub in snap|undo) [[ ${pos[0]} =~ $re_run ]] || die_usage; run=${pos[0]} ;; esac
[ "$sub" = guard ] && [ "$npos" -eq 2 ] && { [[ ${pos[0]} =~ $re_run ]] || die_usage; run=${pos[0]}; }

# ------------------------------------------------------------------ marks
valid_iso() { [[ $1 =~ $re_iso ]]; }
readmark() { # FILE: its first line when it is a valid ISO stamp
  local v=""
  [ -f "$1" ] && IFS= read -r v < "$1"
  v=${v%$'\r'}
  valid_iso "$v" && printf '%s' "$v"
}
writemark() { # FILE VALUE: one ISO line, written whole
  printf '%s\n' "$2" > "$1.tmp.$$" && mv -f "$1.tmp.$$" "$1"
}

# ------------------------------------------------------------------ awk
# One transcript filter, shared by scan and usage. human(line) returns 1 when
# the line is a message the human typed, with TS and TXT set. Lines are matched
# on structure, never parsed: no value inside a message string can open a key,
# because JSON writes the quotes inside a string as \". Everything the model
# reads later is data.
IFS= read -r -d '' AWK_LIB <<'AWKEOF'
function dec(s,   n, parts, k, out, esc, p, c) {
  n = split(s, parts, /\\/)
  if (n == 1) return s
  out = parts[1]; esc = 1
  for (k = 2; k <= n; k++) {
    p = parts[k]
    if (esc) {
      if (p == "") {
        if (k < n) { out = out "\\\\"; esc = 0 } else out = out "\\"
      } else {
        c = substr(p, 1, 1)
        if (c == "\"") out = out "\"" substr(p, 2)
        else out = out "\\" p
        esc = 1
      }
    } else {
      out = out p; esc = 1
    }
  }
  return out
}
# injected(TEXT): TEXT opens with something the human did not type.
function injected(t,   i) {
  sub(/^([ ]|\\[nrt])+/, "", t)
  if (t ~ /^[<\[]/) return 1
  for (i = 1; i <= ntags; i++) if (index(t, TAGS[i]) == 1) return 1
  return 0
}
function noimage(t) { sub(/^(\[Image #[0-9]+\]([ ]|\\[nrt])*)+/, "", t); return t }
# blocks(LINE): the typed text of a list content (a message with a pasted
# image, say): its text blocks only, each one checked, huge ones cut.
function blocks(line,   mark, s, k, probe, t, out) {
  if (index(line, "\"type\":\"tool_result\"")) return ""
  k = index(line, "\"role\":\"user\",\"content\":[")
  s = substr(line, k)
  k = index(s, "]},\"uuid\":\"")
  if (k > 0) s = substr(s, 1, k)
  mark = "{\"type\":\"text\",\"text\":\""
  while ((k = index(s, mark)) > 0) {
    s = substr(s, k + length(mark))
    probe = substr(s, 1, 32768)
    if (match(probe, /^[^"\\]*(\\.[^"\\]*)*"/)) t = substr(probe, 1, RLENGTH - 1)
    else { t = probe; sub(/\\+$/, "", t) }
    s = substr(s, length(t) + 1)
    t = noimage(dec(t))
    if (t != "" && !injected(t)) out = out (out == "" ? "" : "\\n") t
  }
  return out
}
# stamped(LINE): the origin says human. With no origin: an interactive terminal
# stamps what was typed "typed" or "queued"; any other source is not the human.
# A plain string line with neither stamp is an older transcript and is kept.
function stamped(line, list) {
  if (match(line, /"origin":\{[^}]*\}/)) return index(substr(line, RSTART, RLENGTH), "\"kind\":\"human\"") > 0
  if (index(line, "\"promptSource\":\"typed\"") || index(line, "\"promptSource\":\"queued\"")) return 1
  return !list && index(line, "\"promptSource\"") == 0
}
function human(line,   cs, cl, body, rest, lead, nm, ar, w, i, ts, txt, probe, list) {
  if (index(line, "\"type\":\"user\"") == 0) return 0
  nuser++
  if (index(line, "\"role\":\"user\",\"content\":") == 0) return 0
  nrec++
  if (index(line, "\"isMeta\":true") || index(line, "\"isSidechain\":true") || index(line, "\"isCompactSummary\":true")) return 0
  list = index(line, "\"role\":\"user\",\"content\":[") > 0
  if (!stamped(line, list)) return 0
  if (list) {
    txt = blocks(line); rest = line
    if (txt == "") return 0
  } else {
    # A huge paste is cut to its first 32 KB before any pattern runs over it.
    if (length(line) > 65536) {
      i = index(line, "\"role\":\"user\",\"content\":\"")
      if (i > 0) {
        probe = substr(line, i + 25, 32768)
        if (!match(probe, /^[^"\\]*(\\.[^"\\]*)*"/)) {
          sub(/\\+$/, "", probe)
          line = substr(line, 1, i + 24) probe "\"}," substr(line, length(line) - 4095)
        }
      }
    }
    if (!match(line, /"role":"user","content":"[^"\\]*(\\.[^"\\]*)*"/)) return 0
    cs = RSTART; cl = RLENGTH
    body = substr(line, cs + 25, cl - 26)
    rest = substr(line, cs + cl)
  }
  ts = ""
  if (match(rest, /"timestamp":"[^"]*"/)) ts = substr(rest, RSTART + 13, RLENGTH - 14)
  else if (match(line, /"timestamp":"[^"]*"/)) ts = substr(line, RSTART + 13, RLENGTH - 14)
  if (ts !~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]/) return 0
  if (substr(ts, 1, 19) < SINCE) return 0
  if (!list) txt = noimage(dec(body))
  if (length(txt) > 1048576) txt = substr(txt, 1, 1048576)
  lead = txt
  sub(/^([ ]|\\[nrt])+/, "", lead)
  for (i = 1; i <= ntags; i++) if (index(lead, TAGS[i]) == 1) return 0
  if (index(lead, "<command-message") == 1 || index(lead, "<command-name") == 1) {
    if (match(lead, /<command-name>[^<]*<\/command-name>/)) {
      nm = substr(lead, RSTART + 14, RLENGTH - 29)
      ar = ""
      if (match(lead, /<command-args>[^<]*<\/command-args>/)) ar = substr(lead, RSTART + 14, RLENGTH - 29)
      gsub(/^[ ]+/, "", ar); gsub(/[ ]+$/, "", ar)
      txt = nm
      if (ar != "") txt = nm " " ar
    } else if (index(lead, "<command-message") == 1) return 0
  } else if (lead ~ /^[<\[]/) return 0
  gsub(/<<R>>/, "", txt)
  w = txt
  gsub(/\\[nrt]/, "", w); gsub(/[ \t]+/, "", w)
  if (w == "") return 0
  TS = ts; TXT = txt
  return 1
}
BEGIN {
  # Tags and phrases that mark text the human did not type. human() also drops
  # any other message opening with "<" or "[" (unknown tags and relay labels),
  # except a slash command: missing a rule is safer than taking a planted one.
  ntags = split("<system-reminder|<task-notification|<local-command-|<cross-session-message|<agent-message|<persisted-output|<tool_use_error|<stdin|<artifact-view-context|<bash-|This session is being continued|Caveat:|Another Claude session|A peer session|A background task|Stop hook feedback", TAGS, "|")
}
AWKEOF

IFS= read -r -d '' AWK_SCAN <<'AWKEOF'
{
  f = $0
  while ((getline line < f) > 0) if (human(line)) print TS " " TXT
  close(f)
}
END { printf "%d %d\n", nuser, nrec > STAT }
AWKEOF

IFS= read -r -d '' AWK_USAGE <<'AWKEOF'
{
  f = $0; fc = 0
  while ((getline line < f) > 0) if (human(line)) { fc++; d = substr(TS, 1, 10); if (d > last) last = d }
  close(f)
  if (fc > 0) sess++
  msgs += fc
}
END { printf "%d\t%d\t%s\n", sess, msgs, (last == "" ? "-" : last) }
AWKEOF

# twins, stage 1: one line per splinter-twin spawn in the window, as
# "<kind><TAB><date><TAB><role>". Only assistant lines count, each tool_use id
# once. kind "seat" when the spawn names a seat (its folder name in the prompt,
# or the role equals the seat's name, the part of the folder name before " - "),
# with that folder name as the role; else kind "other" and the raw role text
# after "twin of " (or the call's description). SEATF is a file of folder names.
IFS= read -r -d '' AWK_TWINS <<'AWKEOF'
BEGIN {
  ns = 0
  while ((getline s < SEATF) > 0) { ns++; FOLD[ns] = s; NM[ns] = tolower(s); sub(/ - .*$/, "", NM[ns]) }
  close(SEATF)
}
function role_of(p, d,   lp, i, r, k, c) {
  lp = tolower(p); i = index(lp, "twin of ")
  if (i == 0) return d
  r = substr(p, i + 8, 120)
  for (k = 1; k <= length(r); k++) {
    c = substr(r, k, 1)
    if (c == "(" || c == "," || c == "." || c == ":" || c == ";" || c == "\\" || c == "/") { r = substr(r, 1, k - 1); break }
  }
  gsub(/[*`_]/, "", r)
  sub(/^[ ]+/, "", r); sub(/[ ]+$/, "", r)
  if (tolower(r) ~ /^(a|an|the) /) sub(/^[^ ]+ +/, "", r)
  return r
}
{
  f = $0
  while ((getline line < f) > 0) {
    if (index(line, "\"type\":\"assistant\"") == 0) continue
    if (index(line, "\"subagent_type\":\"ai-overmind:splinter-twin\"") == 0) continue
    ts = ""
    if (match(line, /"timestamp":"[^"]*"/)) ts = substr(line, RSTART + 13, RLENGTH - 14)
    if (ts !~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]/) continue
    if (substr(ts, 1, 19) < SINCE) continue
    rest = line
    while (match(rest, /"type":"tool_use","id":"[^"]*","name":"Agent","input":\{/)) {
      hd = substr(rest, RSTART, RLENGTH); rest = substr(rest, RSTART + RLENGTH)
      id = hd; sub(/^"type":"tool_use","id":"/, "", id); sub(/".*$/, "", id)
      seg = rest
      e = index(seg, "\"type\":\"tool_use\""); if (e > 0) seg = substr(seg, 1, e - 1)
      if (index(seg, "\"subagent_type\":\"ai-overmind:splinter-twin\"") == 0) continue
      if (id in SEEN) continue
      SEEN[id] = 1
      p = ""; d = ""
      # The prompt string ends at its first unescaped quote; the rest of the
      # line (cwd, a second copy of the input) is never read as the prompt.
      k = index(seg, "\"prompt\":\"")
      if (k > 0) { p = substr(seg, k + 10); if (match(p, /^[^"\\]*(\\.[^"\\]*)*/)) p = substr(p, 1, RLENGTH); else p = ""; p = substr(p, 1, 4000) }
      k = index(seg, "\"description\":\""); if (k > 0) { d = substr(seg, k + 15, 200); sub(/".*$/, "", d) }
      r = role_of(p, d)
      # The named role wins; else the seat folder named earliest in the prompt.
      kind = "other"; best = 0
      for (s = 1; s <= ns; s++) if (tolower(r) == NM[s]) { kind = "seat"; best = s; break }
      if (!best) {
        bp = 0
        for (s = 1; s <= ns; s++) { q = index(p, FOLD[s]); if (q > 0 && (bp == 0 || q < bp)) { bp = q; best = s } }
        if (best) kind = "seat"
      }
      if (best) r = FOLD[best]
      gsub(/\t/, " ", r)
      if (r == "") r = "unnamed"
      print kind "\t" substr(ts, 1, 10) "\t" r
    }
  }
  close(f)
}
AWKEOF

# twins, stage 2 (after redaction): fold "other" roles to lower case, letters,
# digits, spaces and hyphens only, and print one row per role:
# "<kind><TAB><role><TAB><spawns><TAB><distinct days><TAB><last date>".
IFS= read -r -d '' AWK_TWAGG <<'AWKEOF'
BEGIN { FS = "\t" }
NF == 3 {
  r = $3
  gsub(/<<R>>/, " redacted ", r)
  if ($1 == "other") {
    r = tolower(r); gsub(/[^a-z0-9 -]/, " ", r); gsub(/ +/, " ", r)
    sub(/^ /, "", r); sub(/ $/, "", r); r = substr(r, 1, 40); sub(/ $/, "", r)
    if (r == "") r = "unnamed"
  }
  key = $1 "\t" r
  n[key]++
  if (!((key SUBSEP $2) in seen)) { seen[key SUBSEP $2] = 1; nd[key]++ }
  if ($2 > last[key]) last[key] = $2
}
END { for (key in n) printf "%s\t%d\t%d\t%s\n", key, n[key], nd[key], last[key] }
AWKEOF

# The last stage: expand the redaction marker, cut each message at 2000 bytes
# (never inside a UTF-8 sequence), stop on a line boundary at the output cap.
IFS= read -r -d '' AWK_FINAL <<'AWKEOF'
{
  sp = index($0, " ")
  if (sp == 0) next
  ts = substr($0, 1, sp - 1); txt = substr($0, sp + 1)
  k = gsub(/<<R>>/, "[REDACTED]", txt)
  if (length(txt) > 2000) {
    s = substr(txt, 1, 2000)
    sub(/[\300-\337]$/, "", s)
    sub(/[\340-\357][\200-\277]?$/, "", s)
    sub(/[\360-\367][\200-\277]?[\200-\277]?$/, "", s)
    txt = s "...[cut]"
  }
  out = ts " " txt
  if (total + length(out) + 1 > CAP) { stopped = 1; exit }
  print out
  total += length(out) + 1
  lastts = ts; nm++; nr += k
}
END { printf "%d %d %s\n", nm, nr, (stopped ? lastts : "-") > STAT }
AWKEOF

# transcript_files DIR SINCE_EPOCH NOW: list the *.jsonl files directly inside DIR
# whose mtime is within ceil(age of since in days) + 1 days, one per line, in
# $tmp/list.
transcript_files() {
  local age n
  age=$(( $3 - $2 )); (( age < 0 )) && age=0
  n=$(( (age + 86399) / 86400 + 1 ))
  find "$1" -maxdepth 1 -type f -name '*.jsonl' -mtime -"$n" 2>/dev/null | LC_ALL=C sort > "$tmp/list"
}

# root_days DEFAULT: check --root (trailing slashes dropped; a missing folder
# exits 1) and --days (1 to 366, else exit 2; DEFAULT when not given).
root_days() {
  [ -n "$root" ] || die_usage
  while [ "${#root}" -gt 1 ] && [ "${root%/}" != "$root" ]; do root=${root%/}; done
  if [ -n "${have_days:-}" ]; then
    case $days in ''|*[!0-9]*) die_usage ;; esac
    [ "${#days}" -le 3 ] && [ "$((10#$days))" -ge 1 ] && [ "$((10#$days))" -le 366 ] || die_usage
    days=$(( 10#$days ))
  else
    days=$1
  fi
  [ -d "$root" ] || { echo "sharpen: $sub: no such folder" >&2; exit 1; }
  root=$(physical "$root")
}

# ------------------------------------------------------------------ subcommands
case $sub in

memdir)
  [ -d "$SHARPEN_PROJECTS/$seatslug" ] || { echo "sharpen: no transcripts folder for this seat" >&2; exit 1; }
  repo=$(repo_of "$seat")
  if [ -n "$repo" ]; then
    seatslug=$(slug "$repo") || exit 1
    shopt -s nullglob; boots=("$repo"/*/BOOT.md "$repo"/*/*/BOOT.md); shopt -u nullglob
    if [ "$repo" != "$seat" ] || [ "${#boots[@]}" -gt 0 ]; then
      echo "sharpen: memory is shared by every seat in this git repository" >&2
    fi
  fi
  printf '%s/memory\n' "$SHARPEN_PROJECTS/$seatslug"
  ;;

mark)
  mkdir -p "$sdir" || exit 1
  v=$(readmark "$sdir/pending")
  [ -n "$v" ] || v=$(iso_from_epoch "$(nowepoch)")
  writemark "$sdir/last" "$v" || exit 1
  rm -f "$sdir/pending"
  ;;

last)
  v=$(readmark "$sdir/last")
  [ -n "$v" ] || exit 1
  printf '%s\n' "$v"
  ;;

guard)
  mktmp; write_patterns "$tmp"
  if [ "$npos" -eq 1 ]; then
    f=${pos[0]}
    [ -f "$f" ] || { echo "sharpen: guard: no such file" >&2; exit 2; }
    norm "$f" > "$tmp/new" || { echo "sharpen: guard: could not read the file" >&2; exit 2; }
    redact < "$tmp/new" > "$tmp/red" || exit 2
    cmp -s "$tmp/new" "$tmp/red" && exit 0
    printf 'guard: secret-looking text in %s\n' "$f"; exit 1
  fi
  rd="$sdir/runs/$run"
  f=$(canon "${pos[1]}") || exit 2
  if ! line=$([ -f "$rd/manifest" ] && entry "$rd/manifest" "$f"); then
    [ -f "$f" ] || { printf 'Run %s did not snap that file.\n' "$run"; exit 2; }
    # Written first: whether the run created it is unknown, so it is never
    # deleted, only recorded so that undo says so.
    mkdir -p "$rd" || exit 2
    n=0; [ -f "$rd/manifest" ] && n=$(wc -l < "$rd/manifest")
    printf 'unsnapped\t%s\t%s\n' "$(( n + 1 ))" "$f" >> "$rd/manifest"
    line="unsnapped$tab$(( n + 1 ))$tab$f"
  fi
  IFS="$tab" read -r state n path <<< "$line"
  if [ "$state" = unsnapped ]; then
    norm "$path" > "$tmp/new" || exit 2
    redact < "$tmp/new" > "$tmp/red" || exit 2
    if ! cmp -s "$tmp/new" "$tmp/red"; then
      printf 'guard: secret-looking text in %s. It was not snapped, so nothing was changed: remove it by hand\n' "$path"
      exit 1
    fi
    printf 'Run %s did not snap that file.\n' "$run"
    printf 'guard: undo cannot take %s back. Run snap before creating or changing a file.\n' "$path"
    exit 2
  fi
  { [ -L "$path" ] || [ -d "$path" ]; } && die_usage
  mkdir -p "$rd/good" || exit 2
  # base: the last good state, which a bad write is put back to.
  if [ -f "$rd/good/$n.absent" ]; then base=""
  elif [ -f "$rd/good/$n" ]; then base="$rd/good/$n"
  elif [ "$state" = existed ]; then
    base="$rd/files/$n"
    if [ ! -f "$base" ]; then
      [ ! -e "$path" ] && exit 0
      norm "$path" > "$tmp/new" || exit 2
      redact < "$tmp/new" > "$tmp/red" || exit 2
      if ! cmp -s "$tmp/new" "$tmp/red"; then
        printf 'guard: secret-looking text in %s. Its backup was purged, so nothing was changed: remove it by hand\n' "$path"
        exit 1
      fi
      cp -- "$path" "$rd/good/$n" || exit 2
      exit 0
    fi
  else base=""
  fi
  if [ ! -e "$path" ]; then
    rm -f -- "$rd/good/${n:?}"; : > "$rd/good/$n.absent"
    exit 0
  fi
  added "${base:-/dev/null}" "$path" > "$tmp/new" || exit 2
  redact < "$tmp/new" > "$tmp/red" || exit 2
  if ! cmp -s "$tmp/new" "$tmp/red"; then
    # Lines the run did not write may be about to go: keep them, masked.
    mkdir -p "$rd/rejected" || exit 2
    k=1; while [ -e "$rd/rejected/$n-$k" ]; do k=$(( k + 1 )); done
    copy="$rd/rejected/$n-$k"
    sed '/-----BEGIN [A-Z ]*PRIVATE KEY-----/,/-----END/s/.*/[REDACTED]/' "$path" | redact | sed "s/$MK/[REDACTED]/g" > "$copy" ||
      { printf 'guard: secret-looking text in %s; no copy could be made, so nothing was changed: remove it by hand\n' "$path"; exit 2; }
    if [ -n "$base" ]; then cp -- "$base" "$path"; else rm -f -- "${path:?}"; fi ||
      { printf 'guard: secret-looking text in %s and it could not be put back: remove it by hand\n' "$path"; exit 2; }
    printf 'guard: dropped secret-looking text from %s\n' "$path"
    printf 'guard: a copy of the file as it was, with that text masked, is at %s (tell the human)\n' "$copy"
    exit 1
  fi
  rm -f -- "$rd/good/${n:?}.absent"
  cp -- "$path" "$rd/good/$n" || exit 2
  ;;

scan)
  if [ -n "$dir" ]; then tdir=$dir; else tdir="$SHARPEN_PROJECTS/$seatslug"; fi
  [ -d "$tdir" ] || { echo "sharpen: no transcripts folder: $tdir" >&2; exit 1; }
  now=$(nowepoch)
  start=$(iso_from_epoch "$now")
  if [ -n "${have_since:-}" ]; then
    valid_iso "$since" || die_usage
  else
    since=$(readmark "$sdir/last")
    [ -n "$since" ] || since=$(iso_from_epoch $(( now - 86400 )))
  fi
  se=$(epoch_from_iso "$since") || die_usage
  mktmp; write_patterns "$tmp"
  transcript_files "$tdir" "$se" "$now"
  files=$(wc -l < "$tmp/list"); files=$(( files + 0 ))
  printf '%s\n%s\n' "$AWK_LIB" "$AWK_SCAN" > "$tmp/scan.awk"
  printf '%s\n' "$AWK_FINAL" > "$tmp/final.awk"
  : > "$tmp/a.stat"; : > "$tmp/z.stat"
  awk -v SINCE="${since:0:19}" -v STAT="$tmp/a.stat" -f "$tmp/scan.awk" "$tmp/list" |
    redact |
    LC_ALL=C sort -s -k1,1 |
    awk -v CAP=262144 -v STAT="$tmp/z.stat" -f "$tmp/final.awk"
  nuser=0 nrec=0; read -r nuser nrec < "$tmp/a.stat"
  nm=0 nr=0 trunc="-"; read -r nm nr trunc < "$tmp/z.stat"
  printf 'sharpen: %s files, %s messages, %s redactions\n' "$files" "${nm:-0}" "${nr:-0}" >&2
  mark=$start
  if [ "${trunc:--}" != "-" ]; then
    printf 'sharpen: truncated at %sZ\n' "${trunc:0:19}" >&2
    mark="${trunc:0:19}Z"
  fi
  if [ "${nuser:-0}" -gt 0 ] && [ "${nrec:-0}" -eq 0 ]; then
    echo 'sharpen: warning: user lines found but none recognised' >&2
    exit 1
  fi
  # Only a scan from the seat's own mark records a pending mark. A scan with an
  # explicit --since (the monthly look back) never moves the daily mark.
  if [ -z "${have_since:-}" ]; then
    mkdir -p "$sdir" 2>/dev/null && writemark "$sdir/pending" "$mark"
  fi
  ;;

snap)
  f=${pos[1]}
  case $f in /*) ;; [A-Za-z]:[/\\]*) ;; *) die_usage ;; esac
  badpath "$f" && die_usage
  p=${f//\\//}
  case "/$p/" in */../*) die_usage ;; esac
  { [ -L "$f" ] || [ -d "$f" ]; } && die_usage
  f=$(canon "$f") || exit 2
  rd="$sdir/runs/$run"
  mkdir -p "$rd/files" || exit 1
  # Run folders older than 90 days are pruned here, never by undo.
  find "$sdir/runs" -mindepth 1 -maxdepth 1 -type d -mtime +90 ! -name "$run" -exec rm -rf {} + 2>/dev/null
  mf="$rd/manifest"
  if [ -f "$mf" ] && line=$(entry "$mf" "$f"); then
    # Snapped before. If the file is not as this run last left it, someone else
    # wrote it: undo must leave it alone, and guard restores to what is there now.
    IFS="$tab" read -r state n path <<< "$line"
    mkdir -p "$rd/good" || exit 1
    same=""
    if [ -f "$rd/good/$n.absent" ]; then [ -e "$path" ] || same=1
    elif [ -f "$rd/good/$n" ]; then cmp -s "$rd/good/$n" "$path" && same=1
    elif [ "$state" = existed ]; then cmp -s "$rd/files/$n" "$path" && same=1
    else [ -e "$path" ] || same=1
    fi
    [ -z "$same" ] || exit 0
    : > "$rd/good/$n.mixed" || exit 1
    if [ -f "$path" ]; then
      rm -f -- "$rd/good/${n:?}.absent"; cp -- "$path" "$rd/good/$n" || exit 1
    else
      rm -f -- "$rd/good/${n:?}"; : > "$rd/good/$n.absent"
    fi
    printf 'sharpen: %s was changed by something else during this run; undo will leave it alone\n' "$path" >&2
    exit 0
  fi
  n=0; [ -f "$mf" ] && n=$(wc -l < "$mf")
  n=$(( n + 1 ))
  if [ -f "$f" ]; then
    cp -p -- "$f" "$rd/files/$n" || exit 1
    printf 'existed\t%s\t%s\n' "$n" "$f" >> "$mf"
  else
    printf 'absent\t%s\t%s\n' "$n" "$f" >> "$mf"
  fi
  ;;

undo)
  rd="$sdir/runs/$run"
  if [ ! -f "$rd/manifest" ]; then printf 'No such run: %s.\n' "$run"; exit 1; fi
  if [ -f "$rd/undone" ] && [ "${#pos[@]}" -ne 2 ]; then printf 'Run %s was already undone.\n' "$run"; exit 0; fi
  # undo RUN FILE: take back that one file only; the run stays open.
  only=""
  if [ "${#pos[@]}" -eq 2 ]; then
    badpath "${pos[1]}" && die_usage
    c=$(canon "${pos[1]}") || exit 2
    only=$(entry "$rd/manifest" "$c" | cut -f3)
    [ -n "$only" ] || { printf 'Run %s did not snap that file.\n' "$run"; exit 1; }
  fi
  mktmp; write_patterns "$tmp"
  restored=0 removed=0 skipped=0 changed=0 failed=0
  : > "$tmp/left"; : > "$tmp/notes"; lost=0
  while IFS="$tab" read -r state n path || [ -n "$state" ]; do
    [ -n "$path" ] || continue
    [ -z "$only" ] || [ "$path" = "$only" ] || continue
    p=${path//\\//}
    case $path in
      /*|[A-Za-z]:[/\\]*) ok=1 ;;
      *) ok="" ;;
    esac
    case "/$p/" in */../*) ok="" ;; esac
    case $n in ''|*[!0-9]*) ok="" ;; esac
    if [ -z "$ok" ] || [ -L "$path" ] || [ -d "$path" ]; then skipped=$(( skipped + 1 )); continue; fi
    before="$rd/files/$n" good="$rd/good/$n"
    if [ "$state" = unsnapped ]; then
      [ -e "$path" ] || continue
      lost=$(( lost + 1 ))
      printf '%s was written before it was snapped, so it is left as it is. Keep it, and read it before saying what is in it.\n' "$path" >> "$tmp/notes"
      continue
    fi
    if [ "$state" != absent ] && [ ! -f "$before" ]; then
      if [ -f "$before.purged" ]; then
        lost=$(( lost + 1 ))
        printf '%s: its backup held secret-looking text and was purged, so it cannot be put back.\n' "$path" >> "$tmp/notes"
      else skipped=$(( skipped + 1 )); fi
      continue
    fi
    par=${path%/*}
    if [ -n "$par" ] && [ -e "$par" ] && [ ! -d "$par" ]; then failed=$(( failed + 1 )); continue; fi
    # Remember what the human took back, so no later run saves it again.
    if [ -z "$only" ] && [ ! -f "$good.mixed" ]; then
      # Only what guard recorded counts: without that, a new line may be the
      # human's own.
      base=$before; [ "$state" = absent ] && base=/dev/null
      [ -f "$good" ] && added "$base" "$good" | redact | grep -v '^.\{0,3\}$' |
        grep -vE '^(---|#+ |[[:space:]]*(name|description|type|metadata|node_type|originSessionId|modified):)' >> "$sdir/undone.txt"
    fi
    if [ "$state" = absent ]; then [ -e "$path" ] || continue
    else cmp -s "$before" "$path" && continue
    fi
    # Gone, and not by this run's own record: name the copy, restore nothing.
    if [ "$state" = existed ] && [ ! -e "$path" ] && [ ! -f "$good.absent" ]; then
      lost=$(( lost + 1 ))
      printf '%s is gone; the copy from before the run is at %s\n' "$path" "$before" >> "$tmp/notes"
      continue
    fi
    if [ -f "$good.mixed" ]; then
      changed=$(( changed + 1 ))
      base=$before; [ "$state" = absent ] && base=/dev/null
      printf '  %s\n    (something else wrote to this file during the run; these lines are new since before it, and some may be yours)\n' "$path" >> "$tmp/left"
      [ -f "$path" ] && added "$base" "$path" | redact | sed "s/$MK/[REDACTED]/g; s/^/    + /" >> "$tmp/left"
      continue
    fi
    # Only what still is as the run left it goes back whole.
    if { [ -f "$good.absent" ] && [ ! -e "$path" ]; } || { [ -f "$good" ] && cmp -s "$good" "$path"; }; then
      if [ "$state" = absent ]; then
        if rm -f -- "${path:?}"; then removed=$(( removed + 1 )); else failed=$(( failed + 1 )); fi
      else
        case $path in */*) mkdir -p "${path%/*}" 2>/dev/null ;; esac
        if cp -p -- "$before" "$path"; then restored=$(( restored + 1 )); else failed=$(( failed + 1 )); fi
      fi
      continue
    fi
    # Changed since (or never checked): left alone, and what the run added is
    # listed so the human can take it out.
    changed=$(( changed + 1 ))
    now_f=$good; [ -f "$now_f" ] || now_f=$path
    base=$before; [ "$state" = absent ] && base=/dev/null
    printf '  %s\n' "$path" >> "$tmp/left"
    if [ -f "$good" ]; then
      printf '    (also holds changes the run did not make: keep the file. The + lines are only what the run added, not what it says now)\n' >> "$tmp/left"
    else
      printf '    (the run recorded no write here; these lines are new since before it, and some may be yours)\n' >> "$tmp/left"
    fi
    [ -f "$now_f" ] && added "$base" "$now_f" | redact | sed 's/^/    + /' >> "$tmp/left"
  done < "$rd/manifest"
  if [ "$failed" -gt 0 ]; then
    printf 'Undo not finished: %s could not be put back (run %s). Fix the folder and undo again.\n' "$failed" "$run"
    exit 1
  fi
  if [ "$changed" -gt 0 ]; then
    printf 'Left %s as it is, changed since run %s (or never checked by guard). Nothing in it was touched.\n' "$changed" "$run"
    printf 'Keep each file listed here: it holds changes the run did not make. Read it before saying what is in it.\n'
    cat "$tmp/left"
  fi
  cat "$tmp/notes"
  if [ -n "$only" ]; then
    printf 'Put back %s file as it was before run %s.\n' "$(( restored + removed ))" "$run"
    exit 0
  fi
  # A run with a file left alone stays open, so undo can be tried again.
  head="Undone"; [ "$(( changed + lost ))" -eq 0 ] && : > "$rd/undone" || head="Partly undone"
  if [ "$skipped" -gt 0 ]; then
    w=paths; [ "$skipped" -eq 1 ] && w=path
    printf '%s: restored %s files, removed %s created by run %s, skipped %s unsafe %s.\n' "$head" "$restored" "$removed" "$run" "$skipped" "$w"
  else
    printf '%s: restored %s files, removed %s created by run %s.\n' "$head" "$restored" "$removed" "$run"
  fi
  ;;

undone)
  [ -f "$sdir/undone.txt" ] && tail -n 200 "$sdir/undone.txt"
  ;;

purge)
  mktmp; write_patterns "$tmp"
  find "$SHARPEN_HOME" -type f \( -path '*/runs/*/files/*' -o -path '*/runs/*/good/*' \) 2>/dev/null > "$tmp/list"
  c=0 only=""
  while IFS= read -r f; do
    # Only a copy that redaction is shown to change holds a secret.
    norm "$f" > "$tmp/new" || continue
    sed -E -f "$tmp/redact.sed" "$tmp/new" > "$tmp/mid" || continue
    awk -f "$tmp/redact.awk" "$tmp/mid" > "$tmp/red" || continue
    [ -s "$tmp/red" ] || continue
    cmp -s "$tmp/new" "$tmp/red" && continue
    # Never the last copy of a file that is gone: the human decides that one.
    n=${f##*/}; rd=${f%/*}; rd=${rd%/*}
    path=$(awk -F'\t' -v n="$n" '$2 == n { print $3; exit }' "$rd/manifest" 2>/dev/null)
    if [ -z "$path" ] || [ ! -f "$path" ]; then only="$only  $f (was ${path:-unknown})$nl"; continue; fi
    rm -f -- "${f:?}" && { : > "$f.purged"; c=$(( c + 1 )); }
  done < "$tmp/list"
  printf 'Purged %s backup copies that held secret-looking text.\n' "$c"
  [ -z "$only" ] || printf 'Kept these, the only copy of a file that is gone; delete them by hand if you want:\n%s' "$only"
  ;;

runs)
  [ -d "$sdir/runs" ] || exit 0
  mktmp
  for d in "$sdir/runs"/*/; do
    [ -d "$d" ] || continue
    d=${d%/}; r=${d##*/}
    [[ $r =~ $re_run ]] || continue
    b=${r#dream-}; suf=1; case $b in *-*) suf=${b#*-} ;; esac
    c=0; [ -f "$d/manifest" ] && c=$(wc -l < "$d/manifest")
    st=kept; [ -f "$d/undone" ] && st=undone
    printf '%s%03d %s %s files %s\n' "${b:0:8}" $(( 10#$suf )) "$r" "$(( c + 0 ))" "$st"
  done | LC_ALL=C sort -r | sed 's/^[^ ]* //'
  ;;

usage)
  root_days 31
  mktmp
  now=$(nowepoch)
  since=$(iso_from_epoch $(( now - days * 86400 )))
  printf '%s\n%s\n' "$AWK_LIB" "$AWK_USAGE" > "$tmp/usage.awk"
  : > "$tmp/rows"
  for d in "$root"/*/; do
    [ -d "$d" ] || continue
    d=${d%/}; name=${d##*/}
    case $name in _*) continue ;; esac
    [ -f "$d/BOOT.md" ] || continue
    dslug=$(slug "$d") || exit 1
    tdir="$SHARPEN_PROJECTS/$dslug"
    res=$(printf '0\t0\t-')
    if [ -d "$tdir" ]; then
      transcript_files "$tdir" "$(epoch_from_iso "$since")" "$now"
      if [ -s "$tmp/list" ]; then
        res=$(awk -v SINCE="${since:0:19}" -f "$tmp/usage.awk" "$tmp/list")
      fi
    fi
    printf '%s\t%s\n' "$name" "$res" >> "$tmp/rows"
  done
  LC_ALL=C sort "$tmp/rows"
  ;;

age)
  root_days 30
  for d in "$root"/*/; do
    [ -d "$d" ] || continue
    d=${d%/}; name=${d##*/}
    case $name in _*) continue ;; esac
    [ -f "$d/BOOT.md" ] || continue
    a=new
    [ -n "$(find "$d" -maxdepth 2 -type f -mtime +$(( days - 1 )) 2>/dev/null | head -n 1)" ] && a=old
    printf '%s\t%s\n' "$name" "$a"
  done | LC_ALL=C sort
  ;;

twins)
  root_days 30
  mktmp; write_patterns "$tmp"
  now=$(nowepoch)
  since=$(iso_from_epoch $(( now - days * 86400 )))
  se=$(epoch_from_iso "$since")
  printf '%s\n' "$AWK_TWINS" > "$tmp/twins.awk"
  printf '%s\n' "$AWK_TWAGG" > "$tmp/twagg.awk"
  : > "$tmp/seats"; : > "$tmp/all"
  for d in "$root"/*/; do
    [ -d "$d" ] || continue
    d=${d%/}; name=${d##*/}
    case $name in _*) continue ;; esac
    [ -f "$d/BOOT.md" ] || continue
    printf '%s\n' "$name" >> "$tmp/seats"
    dslug=$(slug "$d") || exit 1
    tdir="$SHARPEN_PROJECTS/$dslug"
    [ -d "$tdir" ] || continue
    transcript_files "$tdir" "$se" "$now"
    cat "$tmp/list" >> "$tmp/all"
  done
  [ -s "$tmp/all" ] || exit 0
  awk -v SINCE="${since:0:19}" -v SEATF="$tmp/seats" -f "$tmp/twins.awk" "$tmp/all" |
    redact |
    awk -f "$tmp/twagg.awk" |
    LC_ALL=C sort
  ;;

esac
exit 0
