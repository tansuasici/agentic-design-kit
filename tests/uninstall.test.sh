#!/usr/bin/env bash
#
# uninstall.test.sh — uninstall.sh removes, and --upgrade updates, only what install.sh wrote
#
# Usage: bash tests/uninstall.test.sh
#
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

KIT="$PWD"
MAN=".claude/design-kit.manifest"
pass=0; fail=0
work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT

check() {  # check LABEL COMMAND… → the command succeeds
  local label="$1" out; shift
  if out=$("$@" 2>&1); then pass=$((pass + 1)); printf '  ok   %s\n' "$label"
  else fail=$((fail + 1)); printf '  FAIL %s\n%s\n' "$label" "$out"; fi
}
fresh()   { mktemp -d "$work/repo.XXXXXX"; }
snap()    { (cd "$1" && find . -type f -exec cksum {} + | sort); }
managed() { snap "$1" | grep -vE '\./(CLAUDE\.project\.md|DESIGN_MAP\.md|linear\.md|\.claude/design-kit\.manifest)$'; }  # upgrades never touch the overlay
files()   { (cd "$1" && find . -type f | sort); }
install() { bash "$KIT/install.sh" "$@" 2>&1; }
remove()  { bash "$KIT/uninstall.sh" "$@" --force 2>&1; }
eq()      { [ "$1" = "$2" ] || { diff <(printf '%s\n' "$1") <(printf '%s\n' "$2"); return 1; }; }
has()     { case "$1" in *"$2"*) ;; *) printf 'missing "%s" in:\n%s\n' "$2" "$1"; return 1 ;; esac; }
sums_ok() { (cd "$1" && grep -v '^#' "$MAN" | { if command -v sha256sum >/dev/null; then sha256sum -c -; else shasum -a 256 -c -; fi; }); }

echo "Empty project"
d=$(fresh)
install "$d" --dry-run >/dev/null; check "a dry run writes no manifest" eq "$(files "$d")" ""
install "$d" >/dev/null
check "the manifest matches the files" sums_ok "$d"
check "it lists every installed file" eq "$(files "$d" | sed 's#^\./##' | grep -vx "$MAN")" "$(sed '/^#/d; s/^[0-9a-f]*  //' "$d/$MAN" | sort)"
before=$(snap "$d")
install "$d" >/dev/null; check "a second install changes nothing" eq "$(snap "$d")" "$before"
install "$d" --upgrade >/dev/null; check "an upgrade to the same version changes nothing" eq "$(snap "$d")" "$before"
remove "$d" --dry-run >/dev/null; check "uninstall --dry-run changes nothing" eq "$(snap "$d")" "$before"
remove "$d" >/dev/null; check "uninstall leaves the folder empty" eq "$(find "$d" -mindepth 1)" ""

echo "Project with its own files at the kit's paths"
d=$(fresh); mkdir -p "$d/agent_docs" "$d/.claude/skills/logo" "$d/.claude/agents" "$d/.claude/hooks/project"
for f in CLAUDE.md CLAUDE.project.md DESIGN_MAP.md linear.md agent_docs/tokens.md agent_docs/mine.md .claude/skills/logo/SKILL.md .claude/agents/design-critic.md .claude/hooks/project/slop-patterns.txt; do echo "mine: $f" > "$d/$f"; done
before=$(snap "$d")
install "$d" >/dev/null
out=$(remove "$d")
check "all of them survive install and uninstall" eq "$(snap "$d")" "$before"
check "uninstall says why one stays" has "$out" "keep    agent_docs/tokens.md (yours; the kit didn't install it)"

echo "Files edited after the install"
d=$(fresh); install "$d" >/dev/null
for f in DESIGN_MAP.md linear.md agent_docs/motion.md .claude/hooks/branch-protect.sh; do echo '# my edit' >> "$d/$f"; done
out=$(remove "$d")
check "they stay, with the library the edited hook loads" eq "$(files "$d")" "./.claude/hooks/branch-protect.sh
./.claude/hooks/lib/emit.sh
./.claude/hooks/lib/json-parse.sh
./.claude/hooks/lib/state-counter.sh
./DESIGN_MAP.md
./agent_docs/motion.md
./linear.md"
check "uninstall says why" has "$out" "keep    linear.md (changed since install)"
check "the edited hook still runs" bash -c "echo '{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"ls\"}}' | CLAUDE_PROJECT_DIR='$d' bash '$d/.claude/hooks/branch-protect.sh'"
d=$(fresh); install "$d" >/dev/null; remove "$d" --keep-project >/dev/null
check "--keep-project keeps an untouched overlay" eq "$(files "$d")" "./CLAUDE.project.md
./DESIGN_MAP.md
./linear.md"

echo "settings.json"
d=$(fresh); mkdir "$d/.claude"; echo '{"permissions":{"allow":["Bash(ls)"]}}' > "$d/.claude/settings.json"
install "$d" >/dev/null; out=$(remove "$d")
check "your own stays after the merge" eq "$(files "$d")" "./.claude/settings.json"
check "and uninstall says to remove the hooks" has "$out" 'remove the kit'"'"'s "hooks" entries by hand'

echo "Older installs"
old="$work/old"; mkdir "$old"; cp -R .claude agent_docs lib install.sh uninstall.sh CLAUDE.md CLAUDE.project.md DESIGN_MAP.md "$old/"
echo 'old line' | tee -a "$old/CLAUDE.md" "$old/agent_docs/motion.md" >/dev/null; echo old > "$old/.claude/skills/logo/dropped.txt"
d=$(fresh); bash "$old/install.sh" "$d" >/dev/null
remove "$d" >/dev/null; check "another version's files go too, from the manifest" eq "$(files "$d")" ""
d=$(fresh); bash "$old/install.sh" "$d" >/dev/null; install "$d" --upgrade >/dev/null
remove "$d" >/dev/null; check "so do files an upgrade left behind" eq "$(files "$d")" ""
d=$(fresh); mkdir -p "$d/src" "$d/.claude"; echo x > "$d/src/a"; echo x > "$work/outside"
s=$( (sha256sum "$d/src/a" 2>/dev/null || shasum -a 256 "$d/src/a") | cut -d' ' -f1)
printf '%s  src/a\n%s  .claude/../../outside\n' "$s" "$s" > "$d/$MAN"
remove "$d" >/dev/null; check "a hand-edited manifest can't reach other files" test -f "$d/src/a" -a -f "$work/outside"

echo "Upgrade"
d=$(fresh); mkdir -p "$d/agent_docs"; echo mine > "$d/CLAUDE.md"; echo mine > "$d/agent_docs/tokens.md"
bash "$old/install.sh" "$d" >/dev/null; echo '# my edit' >> "$d/agent_docs/sections.md"
echo 'my map' >> "$d/DESIGN_MAP.md"; before=$(snap "$d")
out=$(install "$d" --upgrade --dry-run); check "--upgrade --dry-run changes nothing" eq "$(snap "$d")" "$before"
check "and lists what it would keep" has "$out" "CLAUDE.md (yours, or edited)"
out=$(install "$d" --upgrade)
check "an unchanged kit file is updated" cmp agent_docs/motion.md "$d/agent_docs/motion.md"
check "your own CLAUDE.md and tokens.md stay" eq "$(cat "$d/CLAUDE.md" "$d/agent_docs/tokens.md")" "mine
mine"
check "a kit file you edited stays" grep -q 'my edit' "$d/agent_docs/sections.md"
check "and it is listed" has "$out" "agent_docs/sections.md (you edited it)"
check "it warns that the kit's CLAUDE.md isn't loaded" has "$out" "WARNING: your own CLAUDE.md was kept"
before=$(snap "$d"); install "$d" --upgrade >/dev/null; check "a second upgrade changes nothing" eq "$(snap "$d")" "$before"
B=".claude/design-kit-backup"
out=$(install "$d" --force --dry-run); check "--force --dry-run changes nothing" eq "$(snap "$d")" "$before"
check "and lists what it would save" has "$out" "CLAUDE.md → $B/CLAUDE.md"
out=$(install "$d" --force); check "--force takes the kit's versions" cmp CLAUDE.md "$d/CLAUDE.md"
check "after saving yours and the edited one, and nothing else" eq "$(files "$d/$B")" "./CLAUDE.md
./agent_docs/sections.md
./agent_docs/tokens.md"
check "with their content" eq "$(cat "$d/$B/CLAUDE.md"; tail -1 "$d/$B/agent_docs/sections.md")" "mine
# my edit"
echo again > "$d/CLAUDE.md"; install "$d" --force >/dev/null
check "a second backup doesn't replace the first" eq "$(cat "$d/$B/CLAUDE.md" "$d/$B/CLAUDE.md.1")" "mine
again"
before=$(snap "$d"); install "$d" --force >/dev/null; check "--force with nothing of yours changes nothing" eq "$(snap "$d")" "$before"
check "the overlay is never replaced" grep -q 'my map' "$d/DESIGN_MAP.md"
remove "$d" >/dev/null; check "uninstall keeps the backups" test -f "$d/$B/CLAUDE.md"

echo "Installs from before the manifest, when this was Claude Design Kit"
if ! git rev-parse -q --verify v0.2.1 >/dev/null; then
  echo "  skipped: this checkout has no release tags"
else
  for v in v0.2.1 v0.2.5; do
    mkdir "$work/$v"; git archive "$v" | tar -x -C "$work/$v"
    d=$(fresh); bash "$work/$v/install.sh" "$d" >/dev/null; out=$(install "$d" --upgrade)
    ref=$(fresh); install "$ref" >/dev/null
    check "$v upgrades to this version" eq "$(managed "$d")" "$(managed "$ref")"
    remove "$d" >/dev/null; check "and then uninstalls completely" eq "$(files "$d")" ""
    d=$(fresh); mkdir "$d/agent_docs"; echo mine > "$d/agent_docs/tokens.md"; echo mine > "$d/CLAUDE.md"
    bash "$work/$v/install.sh" "$d" >/dev/null; cp -R "$d" "$d.up"
    remove "$d" >/dev/null; check "$v uninstalls, except your files" eq "$(files "$d")" "./CLAUDE.md
./agent_docs/tokens.md"
    install "$d.up" --upgrade >/dev/null; check "$v upgrades around your files" eq "$(cat "$d.up/CLAUDE.md" "$d.up/agent_docs/tokens.md")" "mine
mine"
  done
fi

echo ""; echo "passed $pass, failed $fail"
[ "$fail" -eq 0 ]
