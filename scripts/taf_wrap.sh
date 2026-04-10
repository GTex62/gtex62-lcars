#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1090,SC1091
source "$SCRIPT_DIR/conky-env.sh"

# Usage: taf_wrap.sh [WRAP_COL] [MAX_LINES] [STATION]
WRAP_COL="${1:-40}"
MAX_LINES="${2:-4}"
STATION="$(echo "${3:-${STATION:-KMEM}}" | tr '[:lower:]' '[:upper:]')"
CACHE_VARS="$CONKY_SUITE_DIR/config/owm.vars"
if [ -f "$CACHE_VARS" ]; then
  # shellcheck disable=SC1090
  . "$CACHE_VARS"
fi
CACHE_RAW="$CONKY_CACHE_DIR/taf_${STATION}_raw.txt"
LOCK_DIR="$CONKY_CACHE_DIR/taf_${STATION}.lock"
AGE_LIMIT="${TAF_TTL:-${TAF_CACHE_TTL:-1800}}"
mkdir -p "$CONKY_CACHE_DIR"

cache_age() {
  local path="$1"
  [ -f "$path" ] || return 1
  printf '%s' $(( $(date +%s) - $(stat -c %Y "$path" 2>/dev/null || echo 0) ))
}

cache_fresh() {
  local age
  age="$(cache_age "$CACHE_RAW" || true)"
  [ -n "${age:-}" ] && [ "$age" -lt "$AGE_LIMIT" ]
}

fetch_raw() {
  curl -fsS "https://aviationweather.gov/api/data/taf?ids=${STATION}&hours=0&sep=true" 2>/dev/null || return 1
}

refresh_cache_async() {
  if mkdir "$LOCK_DIR" 2>/dev/null; then
    (
      trap 'rmdir "$LOCK_DIR" 2>/dev/null || true' EXIT
      local tmp
      tmp="${CACHE_RAW}.tmp"
      if fetch_raw > "$tmp" 2>/dev/null && [ -s "$tmp" ]; then
        mv -f "$tmp" "$CACHE_RAW"
      else
        rm -f "$tmp"
      fi
    ) >/dev/null 2>&1 &
  fi
}

raw=""
if cache_fresh; then
  raw="$(cat "$CACHE_RAW" 2>/dev/null || true)"
elif [ -s "$CACHE_RAW" ]; then
  raw="$(cat "$CACHE_RAW" 2>/dev/null || true)"
  refresh_cache_async
else
  refresh_cache_async
fi

[ -n "${raw:-}" ] || exit 0

raw="$(printf '%s' "$raw" | tr -d '\r')"
raw="$(printf '%s\n' "$raw" | awk '/^[[:space:]]*=/ {exit} {print}')"

one_line="$(printf '%s' "$raw" | tr '\n' ' ' | tr -s ' ' | sed -E 's/[[:space:]]+$//')"
one_line="$(printf '%s' "$one_line" | sed -E 's/^.*\bTAF[[:space:]]+/TAF /')"
segmented="$(printf '%s' "$one_line" \
  | sed -E 's/[[:space:]]+(FM[0-9]{6})/\n\1/g; s/[[:space:]]+(TEMPO)/\n\1/g; s/[[:space:]]+(PROB[0-9]{2})/\n\1/g; s/[[:space:]]+(BECMG)/\n\1/g')"

printf '%s\n' "$segmented" | awk -v col="$WRAP_COL" -v maxl="$MAX_LINES" '
function trim(s){ gsub(/^[ \t]+|[ \t]+$/, "", s); return s }
{
  s = trim($0); if (s=="") next;
  while (length(s) > col) {
    splitPos = 0;
    for (i = col; i > 1; i--) if (substr(s, i, 1) == " ") { splitPos = i; break }
    if (splitPos == 0) splitPos = col;
    out = substr(s, 1, splitPos - 1);
    print out;
    lines++;
    if (lines >= maxl) exit;
    s = substr(s, splitPos + 1);
    gsub(/^[ \t]+/, "", s);
  }
  print s;
  lines++;
  if (lines >= maxl) exit;
}
'
