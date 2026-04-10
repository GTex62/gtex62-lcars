#!/usr/bin/env bash
set -euo pipefail

# Usage:
#   metar_ob.sh [STATION] [WRAP_COL]
#   STATION  : ICAO (default KMEM; case-insensitive)
#   WRAP_COL : wrap width in characters (default 40)

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1090
source "$SCRIPT_DIR/conky-env.sh"

STATION="$(echo "${1:-${STATION:-KMEM}}" | tr '[:lower:]' '[:upper:]')"
WRAP_COL="${2:-${WRAP_COL:-40}}"

line="$(
  "$CONKY_SUITE_DIR/scripts/metar.sh" "$STATION" \
    | awk '/^ob:/{ sub(/^ob:[[:space:]]*/, ""); print; exit }'
)"

[ -n "${line:-}" ] || exit 0

printf '%s\n' "$line" | awk -v col="$WRAP_COL" '
function wrap_line(str,   s, splitPos, i) {
  s = str
  while (length(s) > col) {
    splitPos = 0
    for (i = col; i > 1; i--) {
      if (substr(s, i, 1) == " ") { splitPos = i; break }
    }
    if (splitPos == 0) splitPos = col
    print substr(s, 1, splitPos - 1)
    s = substr(s, splitPos + 1)
    gsub(/^[ \t]+/, "", s)
  }
  if (length(s) > 0) print s
}
{
  gsub(/^[ \t]+|[ \t]+$/, "", $0)
  s = $0
  rmk_pos = index(s, " RMK ")
  if (rmk_pos > 0) {
    wrap_line(substr(s, 1, rmk_pos - 1))
    wrap_line(substr(s, rmk_pos + 1))
  } else {
    wrap_line(s)
  }
}'
