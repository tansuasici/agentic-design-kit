#!/usr/bin/env bash
#
# install.sh — Agentic Design Kit installer
#
# Copies the kit into a product repo. Run from inside a kit checkout:
#
#   bash install.sh [TARGET_DIR] [flags]
#
# Flags:
#   --upgrade     Update the kit's files. Files you edited and your own files
#                 stay, and are listed
#   --gitignore   Add kit files to the target's .gitignore (keep the kit local)
#   --dry-run     Print what would happen; change nothing
#   --force       Replace every file at the kit's paths. Yours and the ones you
#                 edited are first saved in .claude/design-kit-backup/ (the
#                 overlay is never overwritten; .claude/settings.json is merged, not replaced)
#   --skills-only Install only the skills, for agents other than Claude Code:
#                 .agents/skills/, .agents/kits/design-kit/ and a DESIGN_MAP.md
#                 if there is none. Works with --upgrade and --dry-run, and next
#                 to other kits. Never replaces a file you changed.
#
set -euo pipefail

SRC="$(cd "$(dirname "$0")" && pwd)"
TARGET="$PWD"
UPGRADE=0; GITIGNORE=0; DRYRUN=0; FORCE=0; SKILLS_ONLY=0

while [ $# -gt 0 ]; do
  case "$1" in
    --upgrade) UPGRADE=1; shift ;;
    --gitignore) GITIGNORE=1; shift ;;
    --dry-run) DRYRUN=1; shift ;;
    --force) FORCE=1; shift ;;
    --skills-only) SKILLS_ONLY=1; shift ;;
    -h|--help) sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) echo "Unknown flag: $1" >&2; exit 2 ;;
    *) TARGET="$1"; shift ;;
  esac
done

TARGET="$(cd "$TARGET" 2>/dev/null && pwd || echo "$TARGET")"
if [ "$SRC" = "$TARGET" ]; then
  echo "install: refusing to install the kit into itself ($SRC)." >&2
  echo "Run this from your product repo, pointing at a kit checkout:" >&2
  echo "  bash /path/to/agentic-design-kit/install.sh \"\$PWD\"" >&2
  exit 2
fi

if [ "$SKILLS_ONLY" = "1" ]; then
  if [ "$FORCE" = "1" ] || [ "$GITIGNORE" = "1" ]; then
    echo "install: --skills-only doesn't take --force or --gitignore: it never replaces your files and never edits .gitignore." >&2
    exit 2
  fi
  exec bash "$SRC/lib/skills-only.sh" install "$SRC" "$TARGET" "$UPGRADE" "$DRYRUN"
fi

# Another Claude kit here uses the same CLAUDE.md and hook names. The map alone
# isn't enough to refuse: a repo can have its own MARKETING_MAP.md and no kit. So
# each kit is two files only it ships; session-start.sh won't do, because this
# kit installs one too. The Code Kit's minimal profile has no CODEBASE_MAP.md,
# so that kit is two of its hooks.
for pair in MARKETING_MAP.md:.claude/hooks/claim-scan.sh .claude/hooks/secret-scan.sh:.claude/hooks/commit-gate.sh MANUSCRIPT_MAP.md:.claude/hooks/citation-gate.sh; do
  mark="${pair%%:*}"; hook="${pair#*:}"
  [ -e "$TARGET/$mark" ] && [ -e "$TARGET/$hook" ] || continue
  echo "install: this folder already has another Claude kit ($mark and $hook). Nothing was changed." >&2
  echo "Both kits use CLAUDE.md and the same hook names, so one kit's rules and checks would replace the other's, with or without --force." >&2
  echo "Install into a subfolder, and open Claude Code in that subfolder:" >&2
  echo "  bash \"$SRC/install.sh\" \"$TARGET/design\"" >&2
  exit 2
done

say() { printf '%s\n' "$1"; }

# .claude/design-kit.manifest lists the files this installer wrote, with their
# checksums. uninstall.sh removes only those, and only while they are unchanged.
source "$SRC/lib/manifest.sh"
MANIFEST=".claude/design-kit.manifest"
work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
: > "$work/manifest"
kits() { kit_sum "$TARGET/$MANIFEST" "$SRC/lib/released.sums" "$TARGET" "$1"; }
UPDATED=0; KEPT=(); SAVED=()
BACKUP=".claude/design-kit-backup"
backup() {  # backup REL → copy the file aside, never over an earlier backup that differs
  local rel="$1" dest="$BACKUP/$1" n=0
  while [ -e "$TARGET/$dest" ] && ! cmp -s "$TARGET/$rel" "$TARGET/$dest"; do n=$((n + 1)); dest="$BACKUP/$rel.$n"; done
  SAVED+=( "$rel → $dest" )
  [ "$DRYRUN" = "0" ] || return 0
  mkdir -p "$(dirname "$TARGET/$dest")"
  cp "$TARGET/$rel" "$TARGET/$dest"
}
note() {  # note REL FROM WROTE → record REL if the kit wrote it now or before, or if it equals FROM
  local rel="$1" from="$2" wrote="${3:-0}" old
  [ "$DRYRUN" = "0" ] && [ -f "$TARGET/$rel" ] || return 0
  if [ "$wrote" = "1" ] || cmp -s "$from" "$TARGET/$rel"; then
    printf '%s  %s\n' "$(sha "$TARGET/$rel")" "$rel" >> "$work/manifest"
  else
    old=$(kits "$rel")
    [ -z "$old" ] || printf '%s  %s\n' "$old" "$rel" >> "$work/manifest"
  fi
}

do_cp() {  # do_cp SRC_REL [overlay]  (file or dir); overlay files are never replaced; honors --dry-run
  local rel="$1" overlay="${2:-0}"
  local from="$SRC/$rel" to="$TARGET/$rel"
  [ -e "$from" ] || return 0
  if [ -d "$from" ]; then  # per file, so a user's own files in the same folder don't block the kit's
    local f
    while IFS= read -r f; do do_cp "${f#"$SRC"/}" "$overlay"; done < <(find "$from" -type f | sort)
    return 0
  fi
  if [ "$overlay" = "1" ] && [ -e "$to" ]; then
    say "  skip (overlay, kept)   $rel"; note "$rel" "$from"; return 0
  fi
  if [ -e "$to" ] && [ "$FORCE" = "0" ] && [ "$UPGRADE" = "0" ]; then
    say "  exists (use --force / --upgrade to replace)  $rel"; note "$rel" "$from"; return 0
  fi
  if [ -e "$to" ] && [ "$FORCE" = "0" ]; then  # --upgrade: only what is still as the kit wrote it
    if cmp -s "$from" "$to"; then note "$rel" "$from"; return 0; fi
    local sum; sum=$(kits "$rel")
    if [ -z "$sum" ]; then KEPT+=( "$rel (yours, or edited)" )
    elif ! same "$to" "$sum"; then KEPT+=( "$rel (you edited it)" )
    else sum=ok; fi
    if [ "$sum" != "ok" ]; then note "$rel" "$from"; return 0; fi
  fi
  if [ -f "$to" ] && [ "$FORCE" = "1" ] && ! cmp -s "$from" "$to"; then
    local was; was=$(kits "$rel")
    if [ -z "$was" ] || ! same "$to" "$was"; then backup "$rel"; fi
  fi
  if [ "$DRYRUN" = "1" ]; then say "  would copy  $rel"; return 0; fi
  mkdir -p "$(dirname "$to")"
  cp "$from" "$to"
  note "$rel" "$from" 1
  UPDATED=$((UPDATED + 1))
  say "  copied  $rel"
}

say ""
say "Agentic Design Kit → $TARGET"
say "  source: $SRC"
[ "$DRYRUN" = "1" ] && say "  (dry run — no changes)"
say ""

# Kit-managed (updated by --upgrade)
do_cp "CLAUDE.md"
do_cp ".claude/agents"
do_cp ".claude/hooks"
do_cp ".claude/skills"
do_cp "agent_docs/slop-signs.md"
do_cp "agent_docs/tokens.md"
do_cp "agent_docs/motion.md"
do_cp "agent_docs/interface-guidelines.md"
do_cp "agent_docs/direction.md"
do_cp "agent_docs/brand-identity.md"
do_cp "agent_docs/sections.md"

# .claude/settings.json: merge the kit's hooks into an existing file instead of
# skipping it (hooks never wired) or replacing it (user permissions lost).
SETTINGS=".claude/settings.json"
if [ ! -e "$TARGET/$SETTINGS" ]; then
  do_cp "$SETTINGS"
elif [ "$DRYRUN" = "1" ]; then
  say "  would merge kit hooks into  $SETTINGS"
elif command -v python3 >/dev/null 2>&1; then
  # Still as the kit wrote it, so it stays the kit's after the merge.
  settings_sum=$(kits "$SETTINGS"); settings_ours=0
  if [ -n "$settings_sum" ] && same "$TARGET/$SETTINGS" "$settings_sum"; then settings_ours=1; fi
  if python3 - "$SRC/$SETTINGS" "$TARGET/$SETTINGS" <<'PY'
import json, sys
kit = json.load(open(sys.argv[1]))
path = sys.argv[2]
user = json.load(open(path))
before = json.dumps(user, sort_keys=True)
hooks = user.setdefault("hooks", {})
for event, groups in kit.get("hooks", {}).items():
    have = {h.get("command") for g in hooks.get(event, []) for h in g.get("hooks", [])}
    for g in groups:
        new = [h for h in g.get("hooks", []) if h.get("command") not in have]
        if new:
            hooks.setdefault(event, []).append(dict(g, hooks=new))
if json.dumps(user, sort_keys=True) != before:
    with open(path, "w") as f:
        json.dump(user, f, indent=2)
        f.write("\n")
PY
  then say "  merged kit hooks into  $SETTINGS"; note "$SETTINGS" "$SRC/$SETTINGS" "$settings_ours"
  else say "  WARNING: could not parse $SETTINGS; add the \"hooks\" block from $SRC/$SETTINGS by hand"
  fi
else
  say "  WARNING: $SETTINGS exists and python3 is missing; add the \"hooks\" block from $SRC/$SETTINGS by hand"
fi

# CLAUDE.md that isn't the kit's means the kit's rules never load.
if [ -e "$TARGET/CLAUDE.md" ] && ! cmp -s "$SRC/CLAUDE.md" "$TARGET/CLAUDE.md" && [ "$FORCE" = "0" ] && [ -z "$(kits CLAUDE.md)" ]; then
  say "  WARNING: your own CLAUDE.md was kept, so the kit's rules will not load."
  say "           Move your rules into CLAUDE.project.md, then rerun with --force."
fi

# Project overlay (never overwritten once it exists)
do_cp "CLAUDE.project.md" 1
do_cp "DESIGN_MAP.md" 1

# linear.md: the kit's own task list stays in the kit; the target gets an empty one.
if [ ! -e "$TARGET/linear.md" ]; then
  if [ "$DRYRUN" = "1" ]; then
    say "  would create  linear.md"
  else
    cp "$SRC/lib/linear.template.md" "$TARGET/linear.md"
    note "linear.md" "$SRC/lib/linear.template.md" 1
    say "  created  linear.md"
  fi
else
  say "  skip (overlay, kept)   linear.md"
  note "linear.md" "$SRC/lib/linear.template.md"
fi

if [ "$DRYRUN" = "0" ]; then
  # Keep the lines for files an older version installed and this one doesn't have.
  if [ -f "$TARGET/$MANIFEST" ]; then
    while IFS= read -r line; do
      case "$line" in \#*|"") continue ;; esac
      rel="${line#*  }"
      if [ -e "$TARGET/$rel" ] && [ -z "$(recorded "$work/manifest" "$rel")" ]; then printf '%s\n' "$line" >> "$work/manifest"; fi
    done < "$TARGET/$MANIFEST"
  fi
  mkdir -p "$TARGET/.claude"
  { echo "# Files Agentic Design Kit installed, with their checksums. uninstall.sh reads this; keep it."
    LC_ALL=C sort -k2 "$work/manifest"; } > "$TARGET/$MANIFEST"
fi

# Hooks must stay executable
if [ "$DRYRUN" = "0" ] && [ -d "$TARGET/.claude/hooks" ]; then
  chmod +x "$TARGET"/.claude/hooks/*.sh 2>/dev/null || true
fi

if [ "$GITIGNORE" = "1" ] && [ "$DRYRUN" = "0" ]; then
  GI="$TARGET/.gitignore"
  for line in "CLAUDE.md" ".claude/" "agent_docs/" "DESIGN_MAP.md" "CLAUDE.project.md" "linear.md"; do
    grep -qxF "$line" "$GI" 2>/dev/null || echo "$line" >> "$GI"
  done
  # Always ignore transient state
  for line in ".hook-state/" "reports/"; do
    grep -qxF "$line" "$GI" 2>/dev/null || echo "$line" >> "$GI"
  done
  say "  updated .gitignore"
fi

if [ "$UPGRADE" = "1" ] && [ "$FORCE" = "0" ]; then
  if [ "$UPDATED" = "0" ] && [ "$DRYRUN" = "0" ]; then say "  No kit file needed an update."; fi
  if [ "${#KEPT[@]}" -gt 0 ]; then
    say ""
    say "Kept, not updated (--force replaces them with the kit's version):"
    for line in "${KEPT[@]}"; do say "  $line"; done
  fi
fi

if [ "${#SAVED[@]}" -gt 0 ]; then
  say ""
  say "Not the kit's own copy, so saved before replacing:"
  for line in "${SAVED[@]}"; do say "  $line"; done
fi

say ""
say "Done. Next steps:"
say "  1. Start a Claude Code session; session-start.sh reports the design map state."
say "  2. Run /design-brief, then /direction, to fill DESIGN_MAP.md."
say "  3. Build, then audit: /slop-audit, /interface-check, /motion-review, /stress-ui."
say ""
