#!/usr/bin/env bash
#
# hook-output.test.sh — hook messages go where Claude can see them
#
# Usage: bash tests/hook-output.test.sh
#
# At exit 2 Claude sees only stderr. At exit 0 it sees only
# hookSpecificOutput.additionalContext, as JSON on stdout.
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
bad() { fail=$((fail + 1)); printf '  FAIL %s\n%s\n' "$1" "$2"; }
result() { printf '  exit=%s\n  stdout=%s\n  stderr=%s' "$code" "$(cat "$work/out")" "$(cat "$work/err")"; }

run() {  # run HOOK JSON [VAR=VALUE] → sets code, and the out and err files
  (cd "$work/repo" && printf '%s' "$2" | env -u CLAUDE_PLUGIN_ROOT CLAUDE_PROJECT_DIR="$work/repo" ${3:+"$3"} \
    bash "$HOOKS/$1" >"$work/out" 2>"$work/err")
  code=$?
}
blocks() {  # blocks HOOK COMMAND TEXT → exit 2, TEXT on stderr, nothing on stdout
  run "$1" "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"$2\"}}"
  if [ "$code" = 2 ] && grep -qF -- "$3" "$work/err" && [ ! -s "$work/out" ]; then ok "$1: $3"
  else bad "$1: $3" "$(result)"; fi
}
context() {  # context LABEL HOOK JSON TEXT [VAR=VALUE] → exit 0, TEXT in additionalContext, stderr empty
  run "$2" "$3" "${5:-}"
  if [ "$code" = 0 ] && [ ! -s "$work/err" ] && python3 -c '
import json, sys
sys.exit(sys.argv[1] not in json.load(sys.stdin)["hookSpecificOutput"]["additionalContext"])' "$4" <"$work/out"; then ok "$1"
  else bad "$1" "$(result)"; fi
}

echo "Blocking hooks: the reason is on stderr"
blocks branch-protect.sh 'git push --force origin feat/x' 'BLOCKED: Force push detected'
blocks branch-protect.sh 'git push origin main' 'BLOCKED: Direct push to main/master branch'
blocks branch-protect.sh 'git push' "BLOCKED: this push resolves to protected branch 'main'"
blocks block-dangerous-commands.sh 'git reset --hard' 'BLOCKED: git reset --hard discards all uncommitted changes'
blocks block-dangerous-commands.sh 'git reset --hard' 'Command: git reset --hard'

echo "Other hooks: the message is additionalContext"
printf '%s\n' '<div className="transition-all">x</div>' > "$work/repo/A.tsx"
printf '%s\n' '.a { transition: width 200ms; }' > "$work/repo/a.css"
context "slop-scan.sh warns" slop-scan.sh "{\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"$work/repo/A.tsx\"}}" 'slop-scan: A.tsx'
context "motion-gate.sh warns" motion-gate.sh "{\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"$work/repo/a.css\"}}" 'a.css'
context "prompt-router.sh reminds" prompt-router.sh '{"prompt":"design a logo"}' 'logo'
context "session-start.sh reports" session-start.sh '{}' 'No DESIGN_MAP.md'
context "session-start.sh in the plugin: project rules win" session-start.sh '{}' 'Project rules win' "CLAUDE_PLUGIN_ROOT=$PWD"
run session-start.sh '{}'
if [ "$code" = 0 ] && ! grep -q 'Project rules win' "$work/out"; then ok "session-start.sh outside the plugin leaves that out"
else bad "session-start.sh outside the plugin leaves that out" "$(result)"; fi

echo ""; echo "passed $pass, failed $fail"
[ "$fail" -eq 0 ]
