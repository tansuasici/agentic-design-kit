#!/usr/bin/env bash
#
# skills-only.sh — the --skills-only mode of install.sh and uninstall.sh
#
#   skills-only.sh install   SRC TARGET UPGRADE DRYRUN
#   skills-only.sh uninstall SRC TARGET KEEP_PROJECT DRYRUN FORCE
#
# Installs the skills for agents that read .agents/skills/ (Codex, Antigravity).
# Writes only:
#   .agents/skills/<skill>/        the skills, without the hook and CLAUDE.md references
#   .agents/kits/design-kit/       the agent_docs the skills read, VERSION, and the manifest
#   DESIGN_MAP.md                  from the template, only if it doesn't exist
#
# The manifest holds "<sha256>  <path>" for every file this script wrote. A file
# that no longer matches its checksum was edited by the user: it is never
# overwritten and never removed. Needs bash 3.2+ and sha256sum or shasum.
#
set -euo pipefail
export LC_ALL=C

MODE="${1:?}"; SRC="${2:?}"; TARGET="${3:?}"; shift 3
KIT_DIR=".agents/kits/design-kit"
MANIFEST="$KIT_DIR/manifest"
VERSION_FILE="$KIT_DIR/VERSION"
# Skills another Claude kit also has. All kits share .agents/skills/, so these
# always get the kit's prefix here, whichever kit is installed first.
PREFIXED="slop-audit"

say()  { printf '%s\n' "$1"; }
warn() { printf '  WARNING: %s\n' "$1" >&2; }
die()  { printf '%s: %s\n' "$MODE" "$1" >&2; exit 2; }

source "$SRC/lib/manifest.sh"

# Behind a link, writes would land somewhere else, such as in .claude/skills.
for d in .agents .agents/skills .agents/kits "$KIT_DIR" "$MANIFEST"; do
  [ ! -L "$TARGET/$d" ] || die "$d is a symbolic link. Nothing was changed."
done

present() { [ -e "$1" ] || [ -L "$1" ]; }
# Only paths this mode can have written; a manifest edited by hand can't reach further.
ours() {
  case "$1" in *..*) return 1 ;; esac
  case "$1" in .agents/skills/*/*|"$KIT_DIR"/*|DESIGN_MAP.md) return 0 ;; *) return 1 ;; esac
}
# linked PATH → a folder on the way to PATH is a link
linked() {
  local d; d=$(dirname "$1")
  while [ "$d" != "." ]; do [ ! -L "$TARGET/$d" ] || return 0; d=$(dirname "$d"); done
  return 1
}

work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT

prune() {  # drop the folders this mode created, once they are empty
  local d; d=$(dirname "$1")
  while [ "$d" != "." ]; do rmdir "${TARGET:?}/${d:?}" 2>/dev/null || break; d=$(dirname "$d"); done
}

# ---------------------------------------------------------------- uninstall
if [ "$MODE" = "uninstall" ]; then
  KEEP_PROJECT="$1"; DRYRUN="$2"; FORCE="$3"
  say ""; say "Agentic Design Kit uninstall (skills only) → $TARGET"
  [ "$DRYRUN" = "0" ] || say "  (dry run)"
  say ""
  [ -f "$TARGET/$MANIFEST" ] || { say "  nothing to remove (no $MANIFEST)"; exit 0; }
  : > "$work/remove"
  while IFS= read -r line; do
    case "$line" in \#*|"") continue ;; esac
    sum="${line%%  *}"; rel="${line#*  }"
    if ! ours "$rel"; then warn "ignored a manifest line outside the kit's folders: $rel"; continue; fi
    present "$TARGET/$rel" || continue
    if [ "$rel" = "DESIGN_MAP.md" ] && [ "$KEEP_PROJECT" = "1" ]; then say "  keep    $rel"
    elif linked "$rel" || ! same "$TARGET/$rel" "$sum"; then say "  keep    $rel (changed since install)"
    else say "  remove  $rel"; printf '%s\n' "$rel" >> "$work/remove"; fi
  done < "$TARGET/$MANIFEST"
  say "  remove  $MANIFEST"
  printf '%s\n' "$MANIFEST" >> "$work/remove"
  if [ "$DRYRUN" = "1" ]; then say ""; say "Dry run — nothing removed."; exit 0; fi
  if [ "$FORCE" = "0" ]; then
    printf '\nProceed? [y/N] '; read -r ans || ans=n
    case "$ans" in y|Y|yes) ;; *) echo "Aborted."; exit 0 ;; esac
  fi
  while IFS= read -r rel; do rm -f "${TARGET:?}/${rel:?}"; prune "$rel"; done < "$work/remove"
  say ""; say "Removed."
  exit 0
fi

# ------------------------------------------------------------------ install
UPGRADE="$1"; DRYRUN="$2"
stage="$work/stage"; mkdir -p "$stage"

# render FROM TO → copy a kit file, adapting Markdown to a project without hooks or CLAUDE.md
render() {
  local from="$1" to="$stage/$2" f old new s
  mkdir -p "$(dirname "$to")"
  cp "$SRC/$from" "$to"
  case "$from" in *.md) ;; *) return 0 ;; esac
  while IFS=$'\t' read -r f old new; do
    [ "$f" = "$from" ] || continue
    OLD="$old" NEW="$new" awk '
      { i = index($0, ENVIRON["OLD"]) }
      i { n++; $0 = substr($0, 1, i - 1) ENVIRON["NEW"] substr($0, i + length(ENVIRON["OLD"])) }
      { print }
      END { exit n == 1 ? 0 : 1 }
    ' "$to" > "$work/out" || die "lib/skills-only.tsv is out of date for $from: \"$old\". Nothing was changed."
    cat "$work/out" > "$to"
  done < "$SRC/lib/skills-only.tsv"
  sed "s#agent_docs/#$KIT_DIR/agent_docs/#g" "$to" > "$work/out" && cat "$work/out" > "$to"
  for s in $PREFIXED; do
    sed "s#$s#design-$s#g" "$to" > "$work/out" && cat "$work/out" > "$to"
  done
  case "$from" in */SKILL.md) ;; *) return 0 ;; esac
  # Frontmatter: name and description only. The flag that keeps a skill from
  # starting by itself is Claude Code's, so the description says it instead.
  local note=""
  if awk '/^---$/ { n++ } n == 2 { exit } /^disable-model-invocation: *true/ { f = 1 } END { exit !f }' "$to"; then
    note=" Use only when the user asks for this skill; never start it on your own."
  fi
  NOTE="$note" awk '
    /^---$/ && n < 2 { n++; print; next }
    n == 1 && /^description:/ { print $0 ENVIRON["NOTE"]; next }
    n == 1 && !/^name:/ { next }
    { print }
  ' "$to" > "$work/out" && cat "$work/out" > "$to"
}

while IFS= read -r f; do
  rel="${f#"$SRC"/}"; name="${rel#.claude/skills/}"
  case " $PREFIXED " in *" ${name%%/*} "*) name="design-$name" ;; esac
  render "$rel" ".agents/skills/$name"
done < <(find "$SRC/.claude/skills" -type f ! -name .DS_Store | sort)
for f in "$SRC"/agent_docs/*.md; do render "agent_docs/${f##*/}" "$KIT_DIR/agent_docs/${f##*/}"; done
render DESIGN_MAP.md DESIGN_MAP.md
# Only the number: the kit's VERSION ends in a comment for release-please.
sed 's/[[:space:]]*#.*//' "$SRC/VERSION" > "$stage/$VERSION_FILE"

say ""; say "Agentic Design Kit (skills only) → $TARGET"
[ "$DRYRUN" = "0" ] || say "  (dry run — no changes)"
say ""

: > "$work/manifest"
record() { printf '%s  %s\n' "$1" "$2" >> "$work/manifest"; }
put() {  # put REL VERB → write the staged file through a temporary one, so it is never half written
  if [ "$DRYRUN" = "1" ]; then say "  would $2  $1"; return 0; fi
  mkdir -p "$TARGET/$(dirname "$1")"
  cp "$stage/$1" "$TARGET/$1.kit-tmp.$$"
  mv -f "$TARGET/$1.kit-tmp.$$" "$TARGET/$1"
  say "  $2  $1"
}
stale=0

# A skill folder this kit didn't write belongs to the user or another kit, even
# if only some of its files share a name. An exact copy of ours is ours: that is
# what an interrupted first install leaves behind.
taken=" "
for d in "$stage"/.agents/skills/*/; do
  s=$(basename "$d"); rel=".agents/skills/$s"
  present "$TARGET/$rel" || continue
  if [ ! -L "$TARGET/$rel" ] && [ -d "$TARGET/$rel" ]; then
    if [ -f "$TARGET/$MANIFEST" ] && grep -qF "  $rel/" "$TARGET/$MANIFEST"; then continue; fi
    mine=1
    while IFS= read -r f; do
      p="${f#"$TARGET"/}"
      { [ -f "$stage/$p" ] && [ ! -L "$f" ] && cmp -s "$f" "$stage/$p"; } || { mine=0; break; }
    done < <(find "$TARGET/$rel" ! -type d)
    [ "$mine" = "0" ] || continue
  fi
  taken="$taken$s "
  warn "name clash: $rel already exists and isn't this kit's. Kept it; the kit's $s skill was not installed."
done

while IFS= read -r f; do
  rel="${f#"$stage"/}"; to="$TARGET/$rel"
  case "$rel" in .agents/skills/*)
    s="${rel#.agents/skills/}"; s="${s%%/*}"
    case "$taken" in *" $s "*) continue ;; esac ;;
  esac
  new=$(sha "$f"); old=$(recorded "$TARGET/$MANIFEST" "$rel")
  if [ "$rel" = "DESIGN_MAP.md" ] && present "$to"; then
    [ -z "$old" ] || record "$old" "$rel"   # the project's from here on, upgrades included
  elif linked "$rel"; then
    warn "$rel is behind a symbolic link; skipped it."
    [ -z "$old" ] || record "$old" "$rel"
  elif [ "$rel" = "$VERSION_FILE" ] && [ "$UPGRADE" = "0" ] && ! present "$to" \
    && [ -f "$TARGET/$MANIFEST" ] && [ "$old" != "$new" ]; then
    stale=$((stale + 1))   # the skills here may be older, so this number could be wrong
    [ -z "$old" ] || record "$old" "$rel"
  elif ! present "$to"; then
    put "$rel" "create"; record "$new" "$rel"
  elif same "$to" "$new"; then
    record "$new" "$rel"
  elif [ -n "$old" ] && same "$to" "$old"; then
    if [ "$UPGRADE" = "1" ]; then put "$rel" "update"; record "$new" "$rel"
    else stale=$((stale + 1)); record "$old" "$rel"; fi
  elif [ -n "$old" ]; then
    warn "you changed $rel; kept your version."; record "$old" "$rel"
  else
    warn "$rel already exists and isn't this kit's; kept it."
  fi
done < <(find "$stage" -type f ! -path "$stage/$VERSION_FILE" | sort
  printf '%s\n' "$stage/$VERSION_FILE")   # last, so an interrupted run never claims a version it didn't finish

# Files an older version installed and this one no longer ships.
if [ -f "$TARGET/$MANIFEST" ]; then
  while IFS= read -r line; do
    case "$line" in \#*|"") continue ;; esac
    sum="${line%%  *}"; rel="${line#*  }"
    { ours "$rel" && [ ! -e "$stage/$rel" ] && present "$TARGET/$rel"; } || continue
    if [ "$UPGRADE" = "1" ] && ! linked "$rel" && same "$TARGET/$rel" "$sum"; then
      if [ "$DRYRUN" = "1" ]; then say "  would remove  $rel (no longer in the kit)"
      else rm -f "${TARGET:?}/${rel:?}"; prune "$rel"; say "  remove  $rel (no longer in the kit)"; fi
    else record "$sum" "$rel"; fi
  done < "$TARGET/$MANIFEST"
fi

{ echo "# Agentic Design Kit, --skills-only. Written by install.sh; uninstall and --upgrade read it."
  sort -k2 "$work/manifest"; } > "$work/manifest.new"
if ! cmp -s "$work/manifest.new" "$TARGET/$MANIFEST" 2>/dev/null; then
  mkdir -p "$stage/$KIT_DIR"; cp "$work/manifest.new" "$stage/$MANIFEST"
  put "$MANIFEST" "write"
else
  say "  Nothing to change."
fi
[ "$stale" = "0" ] || say "  $stale file(s) are from another kit version. Rerun with --upgrade to update them."

say ""
say "Done. Ask your agent for the design-brief skill, then direction, to fill DESIGN_MAP.md."
say ""
