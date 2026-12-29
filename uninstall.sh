#!/usr/bin/env bash
#
# uninstall.sh — remove Claude Design Kit from a product repo
#
#   bash uninstall.sh [TARGET_DIR] [flags]
#
# Removes the files install.sh recorded in .claude/design-kit.manifest, while they
# are unchanged. Files you edited, and your own files at the same paths, stay.
# An install from before the manifest existed: only exact copies of this kit
# version's files are removed.
#
# Flags:
#   --dry-run        Show what would be removed; change nothing
#   --keep-project   Keep the overlay (CLAUDE.project.md, DESIGN_MAP.md, linear.md)
#                    even if you never changed it
#   --force          Remove without confirmation
#   --skills-only    Remove a --skills-only install: the files in its manifest
#                    that you haven't changed
#
set -euo pipefail

SRC="$(cd "$(dirname "$0")" && pwd)"
TARGET="$PWD"; DRYRUN=0; KEEP_PROJECT=0; FORCE=0; SKILLS_ONLY=0
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRYRUN=1; shift ;;
    --keep-project) KEEP_PROJECT=1; shift ;;
    --force) FORCE=1; shift ;;
    --skills-only) SKILLS_ONLY=1; shift ;;
    -h|--help) sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) echo "Unknown flag: $1" >&2; exit 2 ;;
    *) TARGET="$1"; shift ;;
  esac
done

TARGET="$(cd "$TARGET" 2>/dev/null && pwd || echo "$TARGET")"
if [ "$SRC" = "$TARGET" ]; then
  echo "uninstall: refusing to uninstall the kit from its own checkout." >&2
  exit 2
fi

if [ "$SKILLS_ONLY" = "1" ]; then
  exec bash "$SRC/lib/skills-only.sh" uninstall "$SRC" "$TARGET" "$KEEP_PROJECT" "$DRYRUN" "$FORCE"
fi
# A full uninstall goes by name and would take the project's own files.
if [ -e "$TARGET/.agents/kits/design-kit/manifest" ] && [ ! -e "$TARGET/.claude/hooks/slop-scan.sh" ]; then
  echo "uninstall: this folder has a --skills-only install. Nothing was removed. Rerun with --skills-only." >&2
  exit 2
fi

# Files are removed by name, and another Claude kit uses the same names for its
# CLAUDE.md and hooks. Removing them here would switch that kit's checks off.
# Each kit is two files only it ships, as in install.sh.
for pair in MARKETING_MAP.md:.claude/hooks/claim-scan.sh .claude/hooks/secret-scan.sh:.claude/hooks/commit-gate.sh MANUSCRIPT_MAP.md:.claude/hooks/citation-gate.sh; do
  mark="${pair%%:*}"; hook="${pair#*:}"
  [ -e "$TARGET/$mark" ] && [ -e "$TARGET/$hook" ] || continue
  echo "uninstall: this folder also has another Claude kit ($mark and $hook). Nothing was removed." >&2
  echo "Both kits use CLAUDE.md and the same hook names, so this would delete that kit's rules and hooks too." >&2
  echo "To remove this kit and keep the other: move $mark out of the folder, rerun this with --keep-project (the overlay files are shared), move $mark back, then rerun the other kit's install.sh with --force (the Code kit's with --upgrade) to restore its files." >&2
  exit 2
done

source "$SRC/lib/manifest.sh"
MANIFEST=".claude/design-kit.manifest"
SETTINGS=".claude/settings.json"

# Every path to look at: what this kit version installs, plus what the manifest lists.
paths=$( {
  printf '%s\n' CLAUDE.md CLAUDE.project.md DESIGN_MAP.md linear.md "$SETTINGS"
  find "$SRC/.claude/agents" "$SRC/.claude/hooks" "$SRC/.claude/skills" "$SRC/agent_docs" -type f ! -name .DS_Store | while IFS= read -r f; do printf '%s\n' "${f#"$SRC"/}"; done
  if [ -f "$TARGET/$MANIFEST" ]; then sed '/^#/d; s/^[0-9a-f]*  //' "$TARGET/$MANIFEST"; fi
} | LC_ALL=C sort -u )

to_remove=(); keep=(); kept_hook=0
while IFS= read -r rel; do
  # A manifest edited by hand can't reach outside the kit's places.
  case "$rel" in
    *..*) continue ;;
    CLAUDE.md|CLAUDE.project.md|DESIGN_MAP.md|linear.md|.claude/*|agent_docs/*) ;;
    *) continue ;;
  esac
  { [ -e "$TARGET/$rel" ] || [ -L "$TARGET/$rel" ]; } || continue
  case "$rel" in CLAUDE.project.md|DESIGN_MAP.md|linear.md)
    if [ "$KEEP_PROJECT" = "1" ]; then keep+=( "$rel (--keep-project)" ); continue; fi ;;
  esac
  why=""
  if [ -f "$TARGET/$MANIFEST" ]; then
    sum=$(recorded "$TARGET/$MANIFEST" "$rel")
    if [ -z "$sum" ]; then why="yours; the kit didn't install it"
    elif ! same "$TARGET/$rel" "$sum"; then why="changed since install"; fi
  else
    copy="$SRC/$rel"; [ "$rel" != "linear.md" ] || copy="$SRC/lib/linear.template.md"
    if [ -L "$TARGET/$rel" ] || ! cmp -s "$copy" "$TARGET/$rel"; then why="yours, edited, or from another kit version"; fi
  fi
  if [ -z "$why" ]; then to_remove+=( "$rel" ); continue; fi
  [ "$rel" != "$SETTINGS" ] || why="$why; remove the kit's \"hooks\" entries by hand"
  keep+=( "$rel ($why)" )
  case "$rel" in .claude/hooks/lib/*) ;; .claude/hooks/*) kept_hook=1 ;; esac
done <<< "$paths"

# A hook that stays needs its library: branch-protect.sh and
# block-dangerous-commands.sh block every command when they can't load it.
if [ "$kept_hook" = "1" ]; then
  rest=()
  for rel in "${to_remove[@]+"${to_remove[@]}"}"; do
    case "$rel" in .claude/hooks/lib/*) keep+=( "$rel (a hook that stays uses it)" ) ;; *) rest+=( "$rel" ) ;; esac
  done
  to_remove=( "${rest[@]+"${rest[@]}"}" )
fi
if [ -f "$TARGET/$MANIFEST" ]; then to_remove+=( "$MANIFEST" ); fi

echo ""
echo "Claude Design Kit uninstall → $TARGET"
[ "$DRYRUN" = "1" ] && echo "  (dry run)"
echo ""
n=${#to_remove[@]}
for rel in "${to_remove[@]+"${to_remove[@]}"}"; do echo "  remove  $rel"; done
for line in "${keep[@]+"${keep[@]}"}"; do echo "  keep    $line"; done
[ -d "$TARGET/.hook-state" ] && echo "  remove  .hook-state/"
[ "$n" = "0" ] && [ ! -d "$TARGET/.hook-state" ] && { echo "  nothing to remove"; exit 0; }

if [ "$DRYRUN" = "1" ]; then echo ""; echo "Dry run — nothing removed."; exit 0; fi
if [ "$FORCE" = "0" ]; then
  printf "\nProceed? [y/N] "; read -r ans || ans=n
  case "$ans" in y|Y|yes) ;; *) echo "Aborted."; exit 0 ;; esac
fi

for rel in "${to_remove[@]+"${to_remove[@]}"}"; do rm -f "${TARGET:?}/${rel:?}"; done
rm -rf "${TARGET:?}/.hook-state"
# Drop directories the kit created, but only once they are empty.
find "$TARGET/.claude" "$TARGET/agent_docs" -depth -type d -empty -delete 2>/dev/null || true
echo ""
echo "Removed."
