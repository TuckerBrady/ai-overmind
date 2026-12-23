#!/usr/bin/env bash
# tests/l7/test_redact_guard.sh -- OPS-092 sections 2.5 and 2.8: redaction before
# anything leaves scan, and the guard that shares its pattern set. Cases R1 to
# R10. Every secret-looking value is assembled at runtime (lib.sh).
. "$(cd "$(dirname "$0")" && pwd)/lib.sh"

newseat() { SEAT="$tmp/seats/$1"; mkdir -p "$SEAT"; P=$(projdir "$SEAT"); }
T0=$(isoat $(( NOW - 7200 )))
# scan_text TEXT: scan a one-message transcript; stdout is the text column.
scan_text() {
  newseat "x$$-$RANDOM"
  ul "$P/a.jsonl" "$T0" "$1"
  S scan --seat "$SEAT" 2>"$tmp/err" | sed 's/^[^ ]* //'
}

fams="sk ghp pat xox akia aiza bear pem hex b64"

t "R1 each pattern family is redacted"
for f in $fams; do
  s=$("sec_$f")
  out=$(scan_text "before $s after")
  case $out in *"$s"*) fail "$f: secret in output: $out" ;; *) pass ;; esac
  case $out in *'[REDACTED]'*) pass ;; *) fail "$f: no marker: $out" ;; esac
  case $out in 'before '*' after') pass ;; *) fail "$f: surrounding text lost: $out" ;; esac
done
kw=$(sec_kw)
out=$(scan_text "my $kw ok")
case $out in *hunter2xyz*) fail "keyword value kept: $out" ;; *) pass ;; esac
case $out in *'password'*) pass ;; *) fail "keyword dropped: $out" ;; esac
for kwd in 'token: abc123' 'api_key=zz99' 'API-KEY : zz99' 'Secret=s3' 'pwd=x1' 'passwd: x1'; do
  out=$(scan_text "set $kwd now")
  case $out in *abc123*|*zz99*|*s3*|*x1*) fail "keyword '$kwd' value kept: $out" ;; *) pass ;; esac
done
t "R1 the redaction count is reported"
newseat r1c
ul "$P/a.jsonl" "$T0" "a $(sec_sk) b $(sec_hex) c"
S scan --seat "$SEAT" >/dev/null 2>"$tmp/err"
expect "summary: $(cat "$tmp/err")" grep -Eq '^sharpen: 1 files, 1 messages, [2-9] redactions$' "$tmp/err"

t "R2 Bearer and a private key header are redacted"
out=$(scan_text "curl -H \\\"Authorization: $(sec_bear)\\\" x")
case $out in *abC9abC9*) fail "bearer kept: $out" ;; *) pass ;; esac
out=$(scan_text "$(sec_pem) MIIEvQ")
case $out in *'PRIVATE KEY'*) fail "pem header kept: $out" ;; *) pass ;; esac

t "R3 32 hex and 40 base64 characters are redacted, 31 hex are not"
h31=$(sec_hex); h31=${h31:0:31}
out=$(scan_text "h31 $h31 end")
expect "31 hex untouched: $out" test "$out" = "h31 $h31 end"
out=$(scan_text "h32 $(sec_hex) end")
expect "32 hex redacted: $out" test "$out" = 'h32 [REDACTED] end'
b39=$(sec_b64); b39=${b39:0:39}
out=$(scan_text "b39 $b39 end")
expect "39 chars untouched: $out" test "$out" = "b39 $b39 end"
out=$(scan_text "b40 $(sec_b64) end")
expect "40 chars redacted: $out" test "$out" = 'b40 [REDACTED] end'

t "R4 ordinary prose with the word token and no separator is untouched"
for prose in 'the token was refreshed and the secret is safe' 'a password manager and a tokenizer' 'we talked about api keys and tokens all day'; do
  out=$(scan_text "$prose")
  expect "prose: $out" test "$out" = "$prose"
done

t "R4b pasted JSON or YAML with a quoted keyword is redacted (v1.1)"
v=$(rep Wv3 4)
out=$(scan_text "config: \\\"api_key\\\": \\\"$v\\\"")
expect "json: $out" test -z "$(printf '%s' "$out" | LC_ALL=C grep -F "$v")"
out=$(scan_text "token: $v")
expect "yaml: $out" test -z "$(printf '%s' "$out" | LC_ALL=C grep -F "$v")"
gf="$tmp/g.json"; printf '{"password": "%s"}\n' "$v" > "$gf"
S guard "$gf" >/dev/null 2>&1; rc=$?
expect "guard flags it (rc=$rc)" test "$rc" = 1

t "R5 a secret straddling the 2000-byte cut never leaks"
secret="$(printf '%s' 's''k-')$(rep Zq8x 12)"
filler=$(rep 'abcd ' 400); filler=${filler:0:1990}
out=$(scan_text "$filler$secret tail words")
case $out in *"${secret:0:12}"*|*"${secret: -9}"*|*'sk-'*) fail "leak: ${out: -60}" ;; *) pass ;; esac
for off in 1960 1995 1999; do
  filler=$(rep 'abcd ' 410); filler=${filler:0:$off}
  out=$(scan_text "$filler$(sec_hex)$(sec_hex) tail words")
  case $out in *0a1b2c3d*) fail "hex leak at $off: ${out: -60}" ;; *) pass ;; esac
done

t "R6 no secret reaches stderr or the state folder after a scan"
newseat r6
for f in $fams; do ul "$P/a.jsonl" "$T0" "$("sec_$f") and $(sec_kw)"; done
out=$("$B" "$SHARPEN" scan --seat "$SEAT" 2>"$tmp/err6")
"$B" "$SHARPEN" mark --seat "$SEAT"
leak=""
for f in $fams; do
  s=$("sec_$f"); s=${s:0:14}
  if LC_ALL=C grep -rqF -- "$s" "$tmp/err6" "$SHARPEN_HOME" 2>/dev/null; then leak="$leak $f"; fi
  case $out in *"$s"*) leak="$leak stdout-$f" ;; esac
done
expect "leaks:$leak" test -z "$leak"

# ---------------------------------------------------------------- guard
t "R7 guard exits 1 for each pattern family and never prints the text"
for f in $fams; do
  s=$("sec_$f")
  printf 'a rule file\n\nWhy: %s\n' "$s" > "$tmp/rule.md"
  out=$("$B" "$SHARPEN" guard "$tmp/rule.md" 2>"$tmp/gerr"); rc=$?
  expect "$f rc=$rc" test "$rc" = 1
  expect "$f message: $out" test "$out" = "guard: secret-looking text in $tmp/rule.md"
  expect "$f stderr clean" test -z "$(LC_ALL=C grep -F -- "${s:0:14}" "$tmp/gerr")"
done
printf 'a rule\n%s\n' "$(sec_kw)" > "$tmp/rule.md"
"$B" "$SHARPEN" guard "$tmp/rule.md" >/dev/null 2>&1; rc=$?
expect "keyword rule rc=$rc" test "$rc" = 1

t "R8 guard exits 0 silently on a clean rule file and 2 on a missing file"
cat > "$tmp/clean.md" <<'EOF'
---
name: feedback_tests
description: run the tests before pushing
type: feedback
---
Run the full test suite before every push.

Why: a broken push cost a day once.
How to apply: before any push or merge.
EOF
out=$("$B" "$SHARPEN" guard "$tmp/clean.md" 2>&1); rc=$?
expect "clean rc=$rc" test "$rc" = 0
expect "clean silent: $out" test -z "$out"
out=$("$B" "$SHARPEN" guard "$tmp/missing.md" 2>/dev/null); rc=$?
expect "missing rc=$rc" test "$rc" = 2

t "R9 scan's redactor and the guard agree on every corpus line"
corpus="$tmp/corpus.txt"
{
  for f in $fams; do printf '1 %s\n' "$("sec_$f")"; done
  printf '1 %s\n' "$(sec_kw)"
  printf '1 token: abc123\n1 api_key=zz99\n1 Passwd : hunter\n'
  printf '1 %s\n' "$(rep 'a1b2c3d4e5' 5)"
  printf '1 %s\n' "$(sec_hex)ff"
  printf '0 the token was refreshed\n0 a short hex deadbeef01 here\n0 %s\n0 plain words only\n' "$(rep 'ab' 15)"
  printf '0 password manager notes\n0 sk-short\n0 gh''p_tooshort\n0 Bearer short\n0 AKIA123\n'
} > "$corpus"
bad=""; n=0
while IFS= read -r line; do
  want=${line%% *}; text=${line#* }
  n=$(( n + 1 ))
  scanned=$(scan_text "$text")
  case $scanned in *'[REDACTED]'*) sr=1 ;; *) sr=0 ;; esac
  printf '%s\n' "$text" > "$tmp/line.md"
  "$B" "$SHARPEN" guard "$tmp/line.md" >/dev/null 2>&1; g=$?
  gr=0; [ "$g" = 1 ] && gr=1
  [ "$sr" = "$gr" ] || bad="$bad [$n scan=$sr guard=$gr]"
  [ "$sr" = "$want" ] || bad="$bad [$n expected=$want got=$sr]"
done < "$corpus"
expect "disagreements:$bad" test -z "$bad"

t "R10 guard output and stderr never contain the secret"
s=$(sec_ghp)
printf '%s\n' "$s" > "$tmp/g10.md"
"$B" "$SHARPEN" guard "$tmp/g10.md" > "$tmp/g10.out" 2> "$tmp/g10.err"
expect "no secret in either" test -z "$(LC_ALL=C grep -F -- "${s:0:10}" "$tmp/g10.out" "$tmp/g10.err")"

finish
