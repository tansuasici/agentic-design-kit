#!/usr/bin/env bash
#
# skills-only.test.sh — install.sh and uninstall.sh with --skills-only
#
# Usage: bash tests/skills-only.test.sh
#        CODE_KIT=/path/to/claude-code-kit bash tests/skills-only.test.sh
#
# With CODE_KIT set, the Code Kit case runs that kit's real installer. Without
# it, its files are faked, so the result doesn't depend on another repo.
#
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

KIT="$PWD"
MAN=".agents/kits/design-kit/manifest"
pass=0; fail=0
work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT

check() {  # check LABEL COMMAND… → the command succeeds
  local label="$1" out; shift
  if out=$("$@" 2>&1); then pass=$((pass + 1)); printf '  ok   %s\n' "$label"
  else fail=$((fail + 1)); printf '  FAIL %s\n%s\n' "$label" "$out"; fi
}
fresh()    { mktemp -d "$work/repo.XXXXXX"; }
snap()     { (cd "$1" && find . \( -type f -o -type l \) -exec cksum {} + | sort); }
outside()  { snap "$1" | grep -vE ' \./(\.agents/|DESIGN_MAP\.md$)' || true; }
install()  { bash "$KIT/install.sh" "$1" --skills-only "${@:2}" 2>&1; }
remove()   { bash "$KIT/uninstall.sh" "$1" --skills-only --force "${@:2}" 2>&1; }
eq()       { [ "$1" = "$2" ] || { diff <(printf '%s\n' "$1") <(printf '%s\n' "$2"); return 1; }; }
has()      { case "$1" in *"$2"*) ;; *) printf 'missing "%s" in:\n%s\n' "$2" "$1"; return 1 ;; esac; }
absent()   { [ ! -e "$1" ]; }
none()     { local o; if o=$(grep -rnE "$1" "$2"); then printf '%s\n' "$o"; return 1; fi; }
exits()    { local want="$1" got; shift; "$@" >/dev/null 2>&1 </dev/null; got=$?; [ "$got" = "$want" ] || { echo "exit $got"; return 1; }; }

frontmatter_ok() {  # every SKILL.md has exactly name and description, under Codex's 1024 characters
  local f keys
  for f in "$1"/.agents/skills/*/SKILL.md; do
    keys=$(awk '/^---$/ { n++; next } n == 1 { sub(/:.*/, ""); print } n == 2 { exit }' "$f" | tr '\n' ' ')
    [ "$keys" = "name description " ] || { echo "$f: $keys"; return 1; }
    [ "$(grep -m1 '^description:' "$f" | wc -c)" -lt 1024 ] || { echo "$f: description too long"; return 1; }
  done
}
paths_ok() {  # every kit path a file names exists (project/ is the user's, made on first use)
  local p bad=0
  for p in $(grep -rhoE '[A-Za-z0-9_./-]*agent_docs/[A-Za-z0-9_-]+\.md|\.agents/[A-Za-z0-9_./-]+\.(md|txt|sh)' "$1/.agents" "$1/DESIGN_MAP.md" | sort -u); do
    case "$p" in .agents/kits/design-kit/project/slop-patterns.txt) continue ;; esac
    [ -f "$1/$p" ] || { echo "broken: $p"; bad=1; }
  done
  return $bad
}
sums_ok() { (cd "$1" && grep -v '^#' "$MAN" | { if command -v sha256sum >/dev/null; then sha256sum -c -; else shasum -a 256 -c -; fi; }); }

echo "Empty project"
d=$(fresh)
out=$(install "$d" --dry-run)
check "dry run writes nothing" eq "$(snap "$d")" ""
check "dry run lists the files" has "$out" "would create  .agents/skills/direction/SKILL.md"
install "$d" >/dev/null
check "installs every skill" eq "$(ls "$d/.agents/skills")" "$(ls "$KIT/.claude/skills")"
check "creates DESIGN_MAP.md" test -f "$d/DESIGN_MAP.md"
check "writes nothing else" eq "$(outside "$d")" ""
check "manifest checksums match" sums_ok "$d"
check "frontmatter is name and description" frontmatter_ok "$d"
check "no broken paths" paths_ok "$d"
check "no hook, CLAUDE.md or .claude reference" none '\.claude/|CLAUDE|[Hh]ook|slop-scan|motion-gate|linear\.md|disable-model-invocation|user-invocable' "$d"
check "learn-taste says it runs only on request" grep -q '^description: .*Use only when the user asks for this skill' "$d/.agents/skills/learn-taste/SKILL.md"
before=$(snap "$d")
install "$d" >/dev/null; check "second run changes nothing" eq "$(snap "$d")" "$before"
install "$d" --upgrade >/dev/null; check "--upgrade on the same version changes nothing" eq "$(snap "$d")" "$before"
remove "$d" >/dev/null
check "uninstall leaves the folder empty" eq "$(find "$d" -mindepth 1)" ""

echo "Project with its own AGENTS.md"
d=$(fresh); mkdir -p "$d/.claude"
for f in AGENTS.md CLAUDE.md GEMINI.md linear.md DESIGN_MAP.md .claude/settings.json .gitignore; do printf 'mine: %s\r\nno newline' "$f" > "$d/$f"; done
cp "$d/AGENTS.md" "$work/AGENTS.md"; before=$(snap "$d")
out=$(outside "$d"); map=$(cksum < "$d/DESIGN_MAP.md")
install "$d" >/dev/null; install "$d" --upgrade >/dev/null
check "AGENTS.md is byte for byte the same" cmp "$work/AGENTS.md" "$d/AGENTS.md"
check "every other project file is the same" eq "$(outside "$d")" "$out"
check "an existing DESIGN_MAP.md is kept" eq "$(cksum < "$d/DESIGN_MAP.md")" "$map"
check "plain uninstall refuses, so CLAUDE.md survives" exits 2 bash "$KIT/uninstall.sh" "$d" --force
remove "$d" >/dev/null
check "uninstall restores the project exactly" eq "$(snap "$d")" "$before"

echo "Project with the Code Kit"
d=$(fresh)
if [ -n "${CODE_KIT:-}" ]; then
  git -C "$d" init -q
  (cd "$d" && node "$CODE_KIT/bin/$(ls "$CODE_KIT/bin" | head -1)" init) >"$work/code.log" 2>&1 </dev/null || { cat "$work/code.log"; fail=$((fail + 1)); }
  check "the real Code Kit is installed" test -f "$d/.claude/hooks/commit-gate.sh"
else
  mkdir -p "$d/.claude/hooks" "$d/.agents/skills/debug" "$d/.agents/kits/code-kit"
  for f in CLAUDE.md AGENTS.md .claude/hooks/secret-scan.sh .claude/hooks/commit-gate.sh .agents/skills/debug/SKILL.md .agents/kits/code-kit/manifest; do echo code > "$d/$f"; done
fi
before=$(snap "$d")
check "installs next to it" exits 0 bash "$KIT/install.sh" "$d" --skills-only
check "its files are unchanged" eq "$(snap "$d" | grep -vE 'design-kit/|DESIGN_MAP.md' | grep -vE "skills/($(ls "$KIT/.claude/skills" | paste -sd'|' -))/")" "$before"
mid=$(snap "$d"); install "$d" >/dev/null
check "second run changes nothing" eq "$(snap "$d")" "$mid"
remove "$d" >/dev/null
check "uninstall removes only this kit" eq "$(snap "$d")" "$before"

echo "Upgrade and edited files"
old="$work/oldkit"; mkdir -p "$old"
cp -R .claude agent_docs lib install.sh uninstall.sh DESIGN_MAP.md "$old/"
echo 'old line' >> "$old/agent_docs/motion.md"
echo 'old line' >> "$old/agent_docs/tokens.md"
echo 'dropped' > "$old/.claude/skills/logo/dropped.txt"
d=$(fresh); bash "$old/install.sh" "$d" --skills-only >/dev/null
echo 'my edit' >> "$d/.agents/kits/design-kit/agent_docs/tokens.md"
echo 'my map' >> "$d/DESIGN_MAP.md"
mkdir -p "$d/.agents/kits/design-kit/project"; echo 'x' > "$d/.agents/kits/design-kit/project/slop-patterns.txt"
before=$(snap "$d")
out=$(install "$d")
check "without --upgrade an older install is left alone" eq "$(snap "$d")" "$before"
check "and it says to upgrade" has "$out" "Rerun with --upgrade"
install "$d" --upgrade --dry-run >/dev/null
check "--upgrade --dry-run writes nothing" eq "$(snap "$d")" "$before"
out=$(install "$d" --upgrade)
check "an untouched file is updated" none 'old line' "$d/.agents/kits/design-kit/agent_docs/motion.md"
check "an edited file is kept" grep -q 'my edit' "$d/.agents/kits/design-kit/agent_docs/tokens.md"
check "and reported" has "$out" "you changed .agents/kits/design-kit/agent_docs/tokens.md"
check "a file the kit dropped is removed" absent "$d/.agents/skills/logo/dropped.txt"
remove "$d" >/dev/null
check "uninstall keeps edited and project files" eq "$(cd "$d" && find . -type f | sort)" "./.agents/kits/design-kit/agent_docs/tokens.md
./.agents/kits/design-kit/project/slop-patterns.txt
./DESIGN_MAP.md"

echo "Name clash, links and flags"
d=$(fresh); mkdir -p "$d/.agents/skills/logo"; echo mine > "$d/.agents/skills/logo/SKILL.md"
out=$(install "$d")
check "a clash is reported" has "$out" "name clash: .agents/skills/logo"
check "the other skill is untouched, nothing is mixed in" eq "$(ls "$d/.agents/skills/logo"; cat "$d/.agents/skills/logo/SKILL.md")" "SKILL.md
mine"
check "the other skills are installed" test -f "$d/.agents/skills/direction/SKILL.md"
remove "$d" >/dev/null
check "uninstall keeps the other skill" eq "$(cd "$d" && find . -type f)" "./.agents/skills/logo/SKILL.md"
d=$(fresh); mkdir -p "$d/.agents" "$d/.claude/skills"; ln -s ../.claude/skills "$d/.agents/skills"
check "refuses a linked .agents/skills" exits 2 bash "$KIT/install.sh" "$d" --skills-only
check "and .claude stays empty" eq "$(ls "$d/.claude/skills")" ""
check "refuses --force" exits 2 bash "$KIT/install.sh" "$d" --skills-only --force
if command -v node >/dev/null 2>&1; then
  d=$(fresh)
  (cd "$d" && node "$KIT/bin/claude-design-kit.js" init --skills-only) >/dev/null
  check "works from the npx CLI" sums_ok "$d"
  (cd "$d" && node "$KIT/bin/claude-design-kit.js" uninstall --skills-only --force) >/dev/null
  check "and uninstalls from it" eq "$(find "$d" -mindepth 1)" ""
fi

echo ""; echo "passed $pass, failed $fail"
[ "$fail" -eq 0 ]
