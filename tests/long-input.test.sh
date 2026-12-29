#!/usr/bin/env bash
#
# long-input.test.sh — the hooks give the same answer however long the input is,
# and when no temp file can be written
#
# Usage: bash tests/long-input.test.sh
#
# Under pipefail, `echo "$COMMAND" | grep -q x` fails when grep finds x early
# in a long text: grep exits, echo gets SIGPIPE, and the match counts as none.
# A blocked command followed by enough text then passed. The commands below are
# only fed to the hooks as JSON; nothing runs them.
#
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

HOOKS="$PWD/.claude/hooks"
pass=0; fail=0
work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
mkdir "$work/repo"
git -C "$work/repo" init -q -b main

ok()  { pass=$((pass + 1)); printf '  ok   %s\n' "$1"; }
bad() { fail=$((fail + 1)); printf '  FAIL %s\n' "$1"; }

# run HOOK FIELD TEXT PLACE → TEXT with 150 KB of harmless lines after or before it
run() {
  python3 - "$2" "$3" "$4" > "$work/in" <<'PY'
import json, sys
field, text, place = sys.argv[1:]
filler = "\n".join("echo filler line %d" % i for i in range(7000))
assert len(filler) > 150_000
full = {"after": text + "\n" + filler, "before": filler + "\n" + text, "none": text}[place]
print(json.dumps({"prompt": full} if field == "prompt" else {"tool_name": "Bash", "tool_input": {"command": full}}))
PY
  (cd "$work/repo" && CLAUDE_PROJECT_DIR="$work/repo" bash "$HOOKS/$1" < "$work/in" >"$work/out" 2>"$work/err")
}
expect() {  # expect CODE HOOK COMMAND → the same exit code with no filler, filler after, filler before
  local want="$1" hook="$2" cmd="$3" place got
  for place in none after before; do
    run "$hook" command "$cmd" "$place"; got=$?
    if [ "$got" = "$want" ]; then ok "$want  $cmd  (filler: $place)"; else bad "$want  $cmd  (filler: $place, got $got)"; fi
  done
}

echo "block-dangerous-commands.sh"
expect 2 block-dangerous-commands.sh 'rm -rf /'
expect 2 block-dangerous-commands.sh 'rm -rf /etc'
expect 2 block-dangerous-commands.sh 'rm -rf ~'
expect 2 block-dangerous-commands.sh 'rm -rf /Users/someone'
expect 2 block-dangerous-commands.sh 'rm -rf .'
expect 2 block-dangerous-commands.sh 'rm -rf *'
expect 2 block-dangerous-commands.sh 'rm -r --no-preserve-root x'
expect 2 block-dangerous-commands.sh 'git reset --hard'
expect 2 block-dangerous-commands.sh 'git clean -fd'
expect 2 block-dangerous-commands.sh 'psql -c "DROP TABLE users"'
expect 2 block-dangerous-commands.sh 'psql -c "TRUNCATE TABLE users"'
expect 2 block-dangerous-commands.sh 'docker system prune -a'
expect 2 block-dangerous-commands.sh 'chmod -R 777 /etc'
expect 0 block-dangerous-commands.sh 'rm -rf ./dist'

echo "branch-protect.sh"
expect 2 branch-protect.sh 'git push --force origin feat/x'
expect 2 branch-protect.sh 'git push origin main'
expect 2 branch-protect.sh 'git push origin HEAD:main'
expect 2 branch-protect.sh 'git push'
expect 0 branch-protect.sh 'git push -u origin feat/x'

# One long line: branch-protect checks each part of a command by itself.
pad=$(printf 'x%.0s' $(seq 1 150000))
one_line() {  # one_line HOOK COMMAND
  python3 -c 'import json,sys; print(json.dumps({"tool_name":"Bash","tool_input":{"command":sys.argv[1]+" "+sys.stdin.read()}}))' "$2" <<< "$pad" > "$work/in"
  (cd "$work/repo" && CLAUDE_PROJECT_DIR="$work/repo" bash "$HOOKS/$1" < "$work/in" >/dev/null 2>&1)
  if [ $? = 2 ]; then ok "2  $2  (one 150 KB line)"; else bad "2  $2  (one 150 KB line)"; fi
}
one_line block-dangerous-commands.sh 'rm -rf /etc'
one_line branch-protect.sh 'git push --force origin feat/x'
one_line branch-protect.sh 'git push origin main'

many=$(printf 'git push origin feat/x\n%.0s' $(seq 1 7000))
start=$SECONDS
run branch-protect.sh command "$many"$'\n''git push origin main' none; got=$?
if [ "$got" = 2 ] && [ $((SECONDS - start)) -lt 5 ]; then ok "2  the last of 7,001 pushes, in time"; else bad "2  the last of 7,001 pushes (got $got after $((SECONDS - start)) s)"; fi
run branch-protect.sh command 'git push --force-with-lease origin feat/x'$'\n''git push -f origin feat/y' none; got=$?
if [ "$got" = 2 ]; then ok "2  --force-with-lease on one push doesn't excuse -f on another"; else bad "2  -f after a --force-with-lease push (got $got)"; fi

# bash 3.2 (macOS) writes here-strings to a temp file; without one the check never ran.
echo "No temp file"
if ! command -v sandbox-exec >/dev/null; then
  echo "  skipped: needs sandbox-exec (macOS)"
else
  deny='(version 1)(allow default)(deny file-write*)(allow file-write* (literal "/dev/null"))'
  no_temp() {  # no_temp CODE HOOK COMMAND
    local got
    python3 -c 'import json,sys; print(json.dumps({"tool_name":"Bash","tool_input":{"command":sys.argv[1]}}))' "$3" > "$work/in"
    (cd "$work/repo" && CLAUDE_PROJECT_DIR="$work/repo" sandbox-exec -p "$deny" /bin/bash "$HOOKS/$2" < "$work/in" >/dev/null 2>&1); got=$?
    if [ "$got" = "$1" ]; then ok "$1  $3"; else bad "$1  $3 (got $got)"; fi
  }
  no_temp 2 block-dangerous-commands.sh 'rm -rf /'
  no_temp 2 block-dangerous-commands.sh 'git reset --hard'
  no_temp 0 block-dangerous-commands.sh 'rm -rf ./dist'
  no_temp 2 branch-protect.sh 'git push origin main'
  no_temp 2 branch-protect.sh 'git push --force origin feat/x'
  no_temp 2 branch-protect.sh 'git push'
  no_temp 0 branch-protect.sh 'git push -u origin feat/x'
fi

echo "prompt-router.sh"
run prompt-router.sh prompt 'design a logo' none; short=$(cat "$work/out")
run prompt-router.sh prompt 'design a logo' after
if [ -n "$short" ] && [ "$(cat "$work/out")" = "$short" ]; then ok "a long prompt gets the same reminders"; else bad "a long prompt gets the same reminders"; fi

echo "session-start.sh, slop-scan.sh, motion-gate.sh"
printf '## Character\n<%s\n' "$pad" > "$work/repo/DESIGN_MAP.md"
(cd "$work/repo" && echo '{}' | CLAUDE_PROJECT_DIR="$work/repo" bash "$HOOKS/session-start.sh") > "$work/out" 2>/dev/null
if grep -q 'still the template' "$work/out"; then ok "a long template line is still a template"; else bad "a long template line is still a template"; fi
printf '/* design-kit-allow-slop design-kit-allow-motion %s */\n.a { transition: all 1s; height: 100vh; }\n' "$pad" > "$work/repo/a.css"
for h in slop-scan motion-gate; do
  echo "{\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"$work/repo/a.css\"}}" | CLAUDE_PROJECT_DIR="$work/repo" bash "$HOOKS/$h.sh" > "$work/out" 2>&1
  if [ $? = 0 ] && [ ! -s "$work/out" ]; then ok "$h.sh honours the opt-out on a long line"; else bad "$h.sh honours the opt-out on a long line"; fi
done

echo ""; echo "passed $pass, failed $fail"
[ "$fail" -eq 0 ]
