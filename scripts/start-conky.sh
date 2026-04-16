#!/usr/bin/env bash

pkill -x conky 2>/dev/null || true

xrandr --current >/dev/null 2>&1 || true

# Suite root
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1090,SC1091
source "$SCRIPT_DIR/conky-env.sh"
SUITE_DIR="$CONKY_SUITE_DIR"
CACHE_DIR="$CONKY_CACHE_DIR"
mkdir -p "$CACHE_DIR"

refresh_weather_cache() {
  local fetch_script="$SUITE_DIR/scripts/owm_fetch.sh"
  local reduce_script="$SUITE_DIR/scripts/owm_fc_reduce.sh"
  if [ -x "$fetch_script" ] && [ -x "$reduce_script" ]; then
    (
      "$fetch_script" >/dev/null 2>&1 || true
      "$reduce_script" >/dev/null 2>&1 || true
    ) &
  fi
}

refresh_air_cache() {
  local fetch_script="$SUITE_DIR/scripts/owm_air_fetch.sh"
  if [ -x "$fetch_script" ]; then
    (
      "$fetch_script" >/dev/null 2>&1 || true
    ) &
  fi
}

refresh_pfsense_cache() {
  local fetch_script="$SUITE_DIR/scripts/pfsense_fetch.sh"
  if [ -x "$fetch_script" ]; then
    (
      "$fetch_script" >/dev/null 2>&1 || true
    ) &
  fi
}

refresh_github_cache() {
  local fetch_script="$SUITE_DIR/scripts/github_traffic_fetch.sh"
  if [ -x "$fetch_script" ]; then
    (
      "$fetch_script" >/dev/null 2>&1 || true
    ) &
  fi
}

SUITE_NAME="$(basename "$SUITE_DIR")"
WALLPAPER_DIR="$SUITE_DIR/wallpapers"
CACHE_LAST="$CACHE_DIR/${SUITE_NAME}-wallpaper"
CACHE_SCREEN="$CACHE_DIR/${SUITE_NAME}-screen-size"

if [ ! -f "$CACHE_SCREEN" ]; then
  if "$SUITE_DIR/scripts/set-screen-size.sh" >/dev/null 2>&1; then
    touch "$CACHE_SCREEN"
  fi
fi

mapfile -t WALLS < <(find "$WALLPAPER_DIR" -maxdepth 1 -type f -printf '%f\n' | sort)

if [ "${#WALLS[@]}" -eq 0 ]; then
  echo "No wallpapers found in: $WALLPAPER_DIR"
  exit 1
fi

DEFAULT_CHOICE=""
if [ -f "$CACHE_LAST" ]; then
  last="$(cat "$CACHE_LAST" 2>/dev/null || true)"
  for i in "${!WALLS[@]}"; do
    if [ "${WALLS[$i]}" = "$last" ]; then
      DEFAULT_CHOICE="$((i+1))"
      break
    fi
  done
fi

if [ "${#WALLS[@]}" -eq 1 ]; then
  choice="1"
else
  echo "Available wallpapers for $SUITE_NAME:"
  for i in "${!WALLS[@]}"; do
    printf "%d) %s\n" "$((i+1))" "${WALLS[$i]}"
  done
  if [ -n "$DEFAULT_CHOICE" ]; then
    read -rp "Select wallpaper [1-${#WALLS[@]}] (Enter=$DEFAULT_CHOICE): " choice
    choice="${choice:-$DEFAULT_CHOICE}"
  else
    read -rp "Select wallpaper [1-${#WALLS[@]}]: " choice
  fi
fi

if ! [[ "$choice" =~ ^[0-9]+$ ]] || (( choice < 1 || choice > ${#WALLS[@]} )); then
  echo "Invalid selection."
  exit 1
fi

WALLPAPER_FILE="${WALLS[$((choice-1))]}"
echo "$WALLPAPER_FILE" > "$CACHE_LAST"

WALLPAPER_PATH="$WALLPAPER_DIR/$WALLPAPER_FILE"

# Launch suite immediately; wallpaper application can finish in parallel.
refresh_weather_cache
refresh_air_cache
refresh_pfsense_cache
refresh_github_cache
conky -c "$SUITE_DIR/widgets/lcars.conky.conf" &
(
  sleep 1
  conky -c "$SUITE_DIR/widgets/lcars-globe.conky.conf" &
) &
feh --no-xinerama --bg-fill "$WALLPAPER_PATH"
