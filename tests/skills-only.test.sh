#!/usr/bin/env bash
#
# skills-only.test.sh — install.sh and uninstall.sh with --skills-only
#
# Usage: bash tests/skills-only.test.sh
#        CODE_KIT=/dir MARKETING_KIT=/dir bash tests/skills-only.test.sh
#
# With CODE_KIT or MARKETING_KIT set to a checkout, that case runs the kit's real
# installer. Without, its files are faked, so the result doesn't depend on
# another repo.
#
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

KIT="$PWD"
MAN=".agents/kits/design-kit/manifest"
VER=".agents/kits/design-kit/VERSION"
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
# our_skills → the folder names this mode installs
our_skills() { ls "$KIT/.claude/skills" | sed 's/^slop-audit$/design-slop-audit/' | sort; }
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
names_ok() { local f; for f in "$1"/.agents/skills/*/SKILL.md; do grep -qx "name: $(basename "$(dirname "$f")")" "$f" || { echo "$f"; return 1; }; done; }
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
check "installs every skill" eq "$(ls "$d/.agents/skills")" "$(our_skills)"
check "creates DESIGN_MAP.md" test -f "$d/DESIGN_MAP.md"
check "writes nothing else" eq "$(outside "$d")" ""
check "manifest checksums match" sums_ok "$d"
check "frontmatter is name and description" frontmatter_ok "$d"
check "no broken paths" paths_ok "$d"
check "no hook, CLAUDE.md or .claude reference" none '\.claude/|CLAUDE|[Hh]ook|slop-scan|motion-gate|linear\.md|disable-model-invocation|user-invocable' "$d"
check "slop-audit has the prefix everywhere it is named" eq "$(grep -rhoE '[a-z-]*slop-audit' "$d" | sort -u)" "design-slop-audit"
check "every skill's name matches its folder" names_ok "$d"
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

# beside NAME CHECKOUT PROOF FILES… → install next to that kit: the real one if
# CHECKOUT is set (PROOF is a file only it ships), else a fake made of FILES
beside() {
  local name="$1" kit="$2" proof="$3" d before mid f; shift 3
  echo "Project with the $name"
  d=$(fresh)
  if [ -n "$kit" ]; then
    git -C "$d" init -q
    (cd "$d" && node "$kit"/bin/*.js init) >"$work/other.log" 2>&1 </dev/null || cat "$work/other.log"
    check "the real $name is installed" test -f "$d/$proof"
  else
    for f in CLAUDE.md AGENTS.md "$proof" "$@"; do mkdir -p "$d/$(dirname "$f")"; echo other > "$d/$f"; done
  fi
  before=$(snap "$d")
  check "installs next to it" exits 0 bash "$KIT/install.sh" "$d" --skills-only
  check "its files are unchanged" eq "$(snap "$d" | grep -vE "design-kit/|DESIGN_MAP.md|\.agents/skills/($(our_skills | paste -sd'|' -))/")" "$before"
  check "all of this kit's skills are there" test -f "$d/.agents/skills/design-slop-audit/SKILL.md"
  mid=$(snap "$d"); install "$d" >/dev/null
  check "second run changes nothing" eq "$(snap "$d")" "$mid"
  remove "$d" >/dev/null
  check "uninstall removes only this kit" eq "$(snap "$d")" "$before"
}
beside "Code Kit" "${CODE_KIT:-}" .claude/hooks/commit-gate.sh .claude/hooks/secret-scan.sh .agents/skills/debug/SKILL.md .agents/kits/code-kit/manifest
beside "Marketing Kit" "${MARKETING_KIT:-}" .claude/hooks/claim-scan.sh MARKETING_MAP.md .agents/skills/slop-audit/SKILL.md .agents/skills/marketing-slop-audit/SKILL.md .agents/kits/marketing-kit/manifest

echo "Upgrade and edited files"
old="$work/oldkit"; mkdir -p "$old"
cp -R .claude agent_docs lib install.sh uninstall.sh DESIGN_MAP.md VERSION "$old/"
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

echo "Version file"
now=$(sed 's/ .*//' VERSION)
# is_version DIR NUMBER → the file is that number and a newline, nothing else
is_version() { printf '%s\n' "$2" | cmp - "$1/$VER"; }
new="$work/newkit"; mkdir -p "$new"
cp -R .claude agent_docs lib install.sh uninstall.sh DESIGN_MAP.md "$new/"
echo '99.1.0 # x-release-please-version' > "$new/VERSION"
echo 'new line' >> "$new/agent_docs/motion.md"
newer() { bash "$new/install.sh" "$1" --skills-only "${@:2}" 2>&1; }
docs=".agents/kits/design-kit/agent_docs"

d=$(fresh); install "$d" >/dev/null
check "a fresh install writes only the number" is_version "$d" "$now"
check "and records it in the manifest" grep -q "  $VER\$" "$d/$MAN"
before=$(snap "$d"); out=$(newer "$d")
check "a plain reinstall from a newer version keeps the old number and skills" eq "$(snap "$d")" "$before"
check "and says to upgrade" has "$out" "Rerun with --upgrade"
newer "$d" --upgrade --dry-run >/dev/null
check "--upgrade --dry-run keeps the old number" is_version "$d" "$now"
newer "$d" --upgrade >/dev/null
check "--upgrade writes the new number" is_version "$d" 99.1.0
check "with the new files" grep -q 'new line' "$d/$docs/motion.md"
check "and a matching manifest" sums_ok "$d"
bash "$new/uninstall.sh" "$d" --skills-only --force >/dev/null
check "uninstall removes it" eq "$(find "$d" -mindepth 1)" ""

# 0.2.7 was the last release that didn't write the file.
if git rev-parse -q --verify v0.2.7 >/dev/null; then
  mkdir -p "$work/v0.2.7"; git archive v0.2.7 | tar -xf - -C "$work/v0.2.7"
  d=$(fresh); bash "$work/v0.2.7/install.sh" "$d" --skills-only >/dev/null
  check "an install from 0.2.7 has no number" absent "$d/$VER"
  before=$(snap "$d"); out=$(newer "$d")
  check "a plain reinstall doesn't put a new number on it" eq "$(snap "$d")" "$before"
  check "and says to upgrade" has "$out" "Rerun with --upgrade"
  newer "$d" --upgrade >/dev/null
  check "--upgrade adds the number" is_version "$d" 99.1.0
  check "and records it" sums_ok "$d"
  bash "$new/uninstall.sh" "$d" --skills-only --force >/dev/null
  check "and uninstall removes it" eq "$(find "$d" -mindepth 1)" ""
else
  echo "  skip upgrade from 0.2.7: tag v0.2.7 isn't in this clone"
fi

# A run that stops halfway must not leave a number the skills don't match.
d=$(fresh); install "$d" >/dev/null
chmod a-w "$d/$docs"; newer "$d" --upgrade >/dev/null; chmod u+w "$d/$docs"
check "an interrupted --upgrade keeps the old number" is_version "$d" "$now"
newer "$d" --upgrade >/dev/null
check "and the next one finishes it" is_version "$d" 99.1.0

if command -v npm >/dev/null 2>&1; then
  mkdir -p "$work/pack"; npm pack --silent --pack-destination "$work/pack" >/dev/null 2>&1
  tar -xzf "$work"/pack/*.tgz -C "$work/pack"
  packed="$work/pack/package/bin/agentic-design-kit.js"
  d=$(fresh); (cd "$d" && node "$packed" init --skills-only) >/dev/null
  check "the packed npm package installs the number" is_version "$d" "$now"
  e=$(fresh); install "$e" >/dev/null
  check "and the same files as a clone" eq "$(snap "$d")" "$(snap "$e")"
  (cd "$d" && node "$packed" uninstall --skills-only --force) >/dev/null
  check "and uninstalls them" eq "$(find "$d" -mindepth 1)" ""
fi

echo "Name clash, links and flags"
d=$(fresh); mkdir -p "$d/.agents/skills/logo"; echo mine > "$d/.agents/skills/logo/SKILL.md"
out=$(install "$d")
check "a clash is reported" has "$out" "name clash: .agents/skills/logo"
check "the other skill is untouched, nothing is mixed in" eq "$(ls "$d/.agents/skills/logo"; cat "$d/.agents/skills/logo/SKILL.md")" "SKILL.md
mine"
check "the other skills are installed" test -f "$d/.agents/skills/direction/SKILL.md"
remove "$d" >/dev/null
check "uninstall keeps the other skill" eq "$(cd "$d" && find . -type f)" "./.agents/skills/logo/SKILL.md"
for link in .agents .agents/skills .agents/kits; do  # into .claude/, which this mode must not touch
  d=$(fresh); mkdir -p "$d/.claude/skills/mine" "$d/$(dirname "$link")"; echo mine > "$d/.claude/skills/mine/SKILL.md"
  case "$link" in .agents) ln -s .claude "$d/$link" ;; *) ln -s ../.claude/skills "$d/$link" ;; esac
  before=$(cd "$d" && find . | sort; snap "$d")
  check "refuses when $link links into .claude" exits 2 bash "$KIT/install.sh" "$d" --skills-only
  check "and changes nothing" eq "$(cd "$d" && find . | sort; snap "$d")" "$before"
done
check "refuses --force" exits 2 bash "$KIT/install.sh" "$d" --skills-only --force
if command -v node >/dev/null 2>&1; then
  d=$(fresh)
  (cd "$d" && node "$KIT/bin/agentic-design-kit.js" init --skills-only) >/dev/null
  check "works from the npx CLI" sums_ok "$d"
  (cd "$d" && node "$KIT/bin/agentic-design-kit.js" uninstall --skills-only --force) >/dev/null
  check "and uninstalls from it" eq "$(find "$d" -mindepth 1)" ""
fi

echo ""; echo "passed $pass, failed $fail"
[ "$fail" -eq 0 ]
