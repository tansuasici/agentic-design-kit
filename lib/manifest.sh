# manifest.sh — checksum helpers for install.sh, uninstall.sh and skills-only.sh. Source it.
#
# A manifest has one "<sha256>  <path>" line per file an installer wrote. A file
# that no longer matches its line was changed by the user.

if command -v sha256sum >/dev/null 2>&1; then sha() { sha256sum < "$1" | cut -d' ' -f1; }
elif command -v shasum >/dev/null 2>&1; then sha() { shasum -a 256 < "$1" | cut -d' ' -f1; }
else echo "claude-design-kit: needs sha256sum or shasum" >&2; exit 2; fi

# same FILE SHA → FILE is a regular file with that checksum
same() { [ -f "$1" ] && [ ! -L "$1" ] && [ "$(sha "$1")" = "$2" ]; }

# recorded MANIFEST PATH → the checksum the manifest has for PATH, or nothing
recorded() {
  [ -f "$1" ] || return 0
  awk -v p="$2" '!/^#/ && substr($0, 67) == p { print substr($0, 1, 64); exit }' "$1"
}
