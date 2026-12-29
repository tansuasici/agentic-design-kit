# manifest.sh — checksum helpers for install.sh, uninstall.sh and skills-only.sh. Source it.
#
# A manifest has one "<sha256>  <path>" line per file an installer wrote. A file
# that no longer matches its line was changed by the user.

if command -v sha256sum >/dev/null 2>&1; then sha() { sha256sum < "$1" | cut -d' ' -f1; }
elif command -v shasum >/dev/null 2>&1; then sha() { shasum -a 256 < "$1" | cut -d' ' -f1; }
else echo "agentic-design-kit: needs sha256sum or shasum" >&2; exit 2; fi

# same FILE SHA → FILE is a regular file with that checksum
same() { [ -f "$1" ] && [ ! -L "$1" ] && [ "$(sha "$1")" = "$2" ]; }

# recorded MANIFEST PATH → the checksum the manifest has for PATH, or nothing
recorded() {
  [ -f "$1" ] || return 0
  awk -v p="$2" '!/^#/ && substr($0, 67) == p { print substr($0, 1, 64); exit }' "$1"
}

# kit_sum MANIFEST RELEASED TARGET PATH → the checksum the kit last gave PATH, or
# nothing if the file isn't the kit's. With no manifest, the file has to match one
# that a version from before the manifest installed there.
kit_sum() {
  local sum
  if [ -f "$1" ]; then recorded "$1" "$4"; return 0; fi
  [ -f "$3/$4" ] && [ ! -L "$3/$4" ] || return 0
  sum=$(sha "$3/$4")
  if grep -qxF "$sum  $4" "$2"; then printf '%s\n' "$sum"; fi
}
