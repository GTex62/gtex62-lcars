#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1090,SC1091
source "$SCRIPT_DIR/conky-env.sh"

SUITE_DIR="$CONKY_SUITE_DIR"
THEME_FILE="$SUITE_DIR/theme.lua"
THEME_CORE="$SUITE_DIR/lua/lib/theme-core.lua"
START_SCRIPT="$SUITE_DIR/scripts/start-conky.sh"

if [ ! -f "$THEME_FILE" ]; then
  echo "Theme file not found: $THEME_FILE"
  exit 1
fi

if [ ! -f "$THEME_CORE" ]; then
  echo "Palette file not found: $THEME_CORE"
  exit 1
fi

if [ ! -x "$START_SCRIPT" ]; then
  echo "Start script is missing or not executable: $START_SCRIPT"
  exit 1
fi

default_palette="$(
  awk -F'"' '/theme\.active_palette[[:space:]]*=/{print $4; exit}' "$THEME_FILE"
)"
default_mode="$(
  awk -F'"' '/theme\.active_mode[[:space:]]*=/{print $4; exit}' "$THEME_FILE"
)"

default_palette="${default_palette:-lcars_default}"
default_mode="${default_mode:-dark}"

mapfile -t PALETTES < <(
  awk '
    /^local tone_palettes = \{/ { inside = 1; next }
    inside && /^}/ { exit }
    inside && match($0, /^  ([a-z0-9_]+) = \{$/, m) { print m[1] }
  ' "$THEME_CORE"
)

echo "LCARS modes:"
echo "1) dark"
echo "2) alt"

default_mode_choice="1"
if [ "$default_mode" = "light" ]; then
  default_mode_choice="2"
fi

read -rp "Select mode [1-2] (Enter=$default_mode_choice): " mode_choice
mode_choice="${mode_choice:-$default_mode_choice}"

case "$mode_choice" in
  1) export CONKY_LCARS_MODE="dark" ;;
  2) export CONKY_LCARS_MODE="light" ;;
  *)
    echo "Invalid selection."
    exit 1
    ;;
esac

if [ "${#PALETTES[@]}" -gt 0 ]; then
  echo "LCARS palettes:"
  default_palette_choice=""
  for i in "${!PALETTES[@]}"; do
    n="$((i + 1))"
    if [ "${PALETTES[$i]}" = "$default_palette" ]; then
      default_palette_choice="$n"
      printf "%d) %s (default)\n" "$n" "${PALETTES[$i]}"
    else
      printf "%d) %s\n" "$n" "${PALETTES[$i]}"
    fi
  done

  if [ -n "$default_palette_choice" ]; then
    read -rp "Select palette [1-${#PALETTES[@]}] (Enter=$default_palette_choice): " palette_choice
    palette_choice="${palette_choice:-$default_palette_choice}"
  else
    read -rp "Select palette [1-${#PALETTES[@]}]: " palette_choice
  fi

  if ! [[ "$palette_choice" =~ ^[0-9]+$ ]] || (( palette_choice < 1 || palette_choice > ${#PALETTES[@]} )); then
    echo "Invalid selection."
    exit 1
  fi

  export CONKY_LCARS_PALETTE="${PALETTES[$((palette_choice - 1))]}"
fi

exec "$START_SCRIPT"
