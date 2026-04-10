#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1090
source "$SCRIPT_DIR/conky-env.sh"

CONF_DIR="$CONKY_SUITE_DIR"
CACHE_DIR="$CONKY_CACHE_DIR"
AIR_CACHE_DIR="${CONKY_AIR_CACHE_DIR:-$CACHE_DIR}"
ENV_FILE="$CONF_DIR/config/owm.env"
VARS_FILE="$CONF_DIR/config/owm.vars"
CACHE_JSON="$AIR_CACHE_DIR/owm_air.json"
TMP_OWM="$AIR_CACHE_DIR/.owm_air_owm.tmp"
TMP_AIRNOW="$AIR_CACHE_DIR/.owm_air_airnow.tmp"
TMP_AIRNOW_PARSED="$AIR_CACHE_DIR/.owm_air_airnow_parsed.tmp"
TMP_AIRNOW_OBS="$AIR_CACHE_DIR/.owm_air_airnow_obs.tmp"
TMP_AIRNOW_OBS_PARSED="$AIR_CACHE_DIR/.owm_air_airnow_obs_parsed.tmp"
TMP_MERGE="$AIR_CACHE_DIR/.owm_air_merge.tmp"
LOG_FILE="$AIR_CACHE_DIR/owm_air_fetch.log"

# Load API key + vars
if [[ -f "$ENV_FILE" ]]; then
  # shellcheck disable=SC1090
  source "$ENV_FILE"
fi
if [[ -f "$VARS_FILE" ]]; then
  # shellcheck disable=SC1090
  source "$VARS_FILE"
fi

: "${OWM_API_KEY:?OWM_API_KEY missing (set in $ENV_FILE)}"
: "${LAT:?LAT missing (set in $VARS_FILE)}"
: "${LON:?LON missing (set in $VARS_FILE)}"
AIR_CACHE_TTL="${AIR_CACHE_TTL:-900}"
AIRNOW_ENABLE="${AIRNOW_ENABLE:-false}"
AIRNOW_DISTANCE="${AIRNOW_DISTANCE:-25}"
AIRNOW_WINDOW_HOURS="${AIRNOW_WINDOW_HOURS:-6}"
AIRNOW_MAX_AGE="${AIRNOW_MAX_AGE:-3600}"
AIRNOW_OWM_TOLERANCE="${AIRNOW_OWM_TOLERANCE:-3600}"

mkdir -p "$AIR_CACHE_DIR"

now_epoch() { date +%s; }

is_cache_fresh() {
  [[ -f "$CACHE_JSON" ]] || return 1
  local stat_cmd
  if stat --help 2>&1 | grep -qi 'GNU'; then
    stat_cmd="stat -c %Y"
  else
    stat_cmd="stat -f %m"
  fi
  local age=$(( $(now_epoch) - $($stat_cmd "$CACHE_JSON") ))
  [[ $age -lt $AIR_CACHE_TTL ]]
}

OWM_URL="https://api.openweathermap.org/data/2.5/air_pollution?lat=${LAT}&lon=${LON}&appid=${OWM_API_KEY}"
if [[ "$AIRNOW_WINDOW_HOURS" =~ ^[0-9]+$ ]] && [[ "$AIRNOW_WINDOW_HOURS" -gt 1 ]]; then
  AIRNOW_START="$(date -u -d "$((AIRNOW_WINDOW_HOURS - 1)) hour ago" +%Y-%m-%dT%H)"
else
  AIRNOW_START="$(date -u +%Y-%m-%dT%H)"
fi
AIRNOW_END="$(date -u -d '1 hour' +%Y-%m-%dT%H)"
AIRNOW_BBOX="$(
  LAT="$LAT" LON="$LON" AIRNOW_DISTANCE="$AIRNOW_DISTANCE" python3 - <<'PY'
import math
import os

lat = float(os.environ.get("LAT", "0"))
lon = float(os.environ.get("LON", "0"))
dist = float(os.environ.get("AIRNOW_DISTANCE", "25"))

dlat = dist / 69.0
dlon = dist / (69.0 * math.cos(math.radians(lat))) if abs(lat) < 89 else 0.0

min_lat = lat - dlat
max_lat = lat + dlat
min_lon = lon - dlon
max_lon = lon + dlon

print(f"{min_lon:.4f},{min_lat:.4f},{max_lon:.4f},{max_lat:.4f}")
PY
)"
AIRNOW_URL="https://www.airnowapi.org/aq/data/?startDate=${AIRNOW_START}&endDate=${AIRNOW_END}&parameters=OZONE,PM25,PM10,CO,NO2,SO2&BBOX=${AIRNOW_BBOX}&dataType=C&format=application/json&verbose=0&monitorType=2&includerawconcentrations=1&API_KEY=${AIRNOW_API_KEY:-}"
AIRNOW_OBS_URL="https://www.airnowapi.org/aq/observation/latLong/current/?format=application/json&latitude=${LAT}&longitude=${LON}&distance=${AIRNOW_DISTANCE}&API_KEY=${AIRNOW_API_KEY:-}"

need_current=1
if is_cache_fresh; then
  need_current=0
fi

fetch_owm() { curl -fsS --max-time 6 "$OWM_URL" || return 1; }
fetch_airnow() { curl -fsS --max-time 8 "$AIRNOW_URL" || return 1; }
fetch_airnow_obs() { curl -fsS --max-time 8 "$AIRNOW_OBS_URL" || return 1; }
is_true() {
  case "${1,,}" in
    1|true|yes|y|on) return 0 ;;
    *) return 1 ;;
  esac
}

if [[ $need_current -eq 1 ]]; then
  rm -f "$TMP_AIRNOW" "$TMP_AIRNOW_PARSED" "$TMP_AIRNOW_OBS" "$TMP_AIRNOW_OBS_PARSED" "$TMP_MERGE"
  if ! fetch_owm > "$TMP_OWM" 2>>"$LOG_FILE"; then
    sleep 2
    if ! fetch_owm > "$TMP_OWM" 2>>"$LOG_FILE"; then
      echo "$(date -Is) WARN: air fetch failed; keeping old cache if present" >> "$LOG_FILE"
      rm -f "$TMP_OWM"
      exit 0
    fi
  fi

  # Basic validation
  if ! grep -q '"list"' "$TMP_OWM"; then
    echo "$(date -Is) WARN: air response missing 'list'; keeping old cache" >> "$LOG_FILE"
    rm -f "$TMP_OWM"
    exit 0
  fi

  # Optional AirNow merge
  airnow_enabled=0
  if [[ -n "${AIRNOW_API_KEY:-}" ]] && is_true "$AIRNOW_ENABLE"; then
    airnow_enabled=1
  fi

  if [[ $airnow_enabled -eq 1 ]]; then
    if fetch_airnow > "$TMP_AIRNOW" 2>>"$LOG_FILE"; then
      python3 - "$TMP_AIRNOW" "$AIRNOW_MAX_AGE" "$LAT" "$LON" > "$TMP_AIRNOW_PARSED" <<'PY'
import json
import math
import sys
import time
from datetime import datetime, timezone

air_path = sys.argv[1]
max_age = int(sys.argv[2]) if len(sys.argv) > 2 and sys.argv[2] else 3600
base_lat = float(sys.argv[3]) if len(sys.argv) > 3 else 0.0
base_lon = float(sys.argv[4]) if len(sys.argv) > 4 else 0.0

def to_epoch(value):
    if not value:
        return None
    for fmt in ("%Y-%m-%dT%H:%M", "%Y-%m-%dT%H"):
        try:
            dt = datetime.strptime(str(value), fmt).replace(tzinfo=timezone.utc)
            return int(dt.timestamp())
        except Exception:
            continue
    return None

def key_for(param):
    p = str(param or "").strip().upper()
    if p in ("PM2.5", "PM2_5", "PM25"):
        return "pm2_5"
    if p in ("PM10",):
        return "pm10"
    if p in ("OZONE", "O3"):
        return "o3"
    if p in ("NO2", "NO"):
        return "no2"
    if p in ("SO2", "SO"):
        return "so2"
    if p in ("CO",):
        return "co"
    return None

def to_ugm3(key, unit, value):
    if value is None:
        return None
    u = str(unit or "").strip().upper()
    if u in ("UG/M3", "UG/M^3", "UG/M³"):
        return value
    if u in ("MG/M3", "MG/M^3"):
        return value * 1000.0
    if u == "PPB":
        factors = {"o3": 1.96, "no2": 1.88, "so2": 2.62}
        factor = factors.get(key)
        return value * factor if factor else None
    if u == "PPM":
        if key == "co":
            return value * 1145.0
        return None
    return None

def haversine(lat1, lon1, lat2, lon2):
    r = 6371000.0
    phi1 = math.radians(lat1)
    phi2 = math.radians(lat2)
    dphi = math.radians(lat2 - lat1)
    dlambda = math.radians(lon2 - lon1)
    a = math.sin(dphi / 2) ** 2 + math.cos(phi1) * math.cos(phi2) * math.sin(dlambda / 2) ** 2
    return 2 * r * math.asin(math.sqrt(a))

try:
    payload = json.load(open(air_path, "r", encoding="utf-8"))
except Exception:
    print(json.dumps({"enabled": True, "valid": False, "values": {}, "timestamps": {}}))
    sys.exit(0)

if not isinstance(payload, list):
    print(json.dumps({"enabled": True, "valid": False, "values": {}, "timestamps": {}}))
    sys.exit(0)

now = int(time.time())
best = {}

for item in payload:
    key = key_for(item.get("Parameter"))
    if not key:
        continue
    try:
        lat = float(item.get("Latitude"))
        lon = float(item.get("Longitude"))
    except Exception:
        continue
    raw = item.get("RawConcentration")
    if raw is None or (isinstance(raw, (int, float)) and raw < 0):
        raw = item.get("Value")
    try:
        value = float(raw)
    except Exception:
        continue
    if value < 0:
        continue
    ts = to_epoch(item.get("UTC"))
    if ts is None:
        continue
    age = now - ts
    if age < 0:
        age = 0
    if age > max_age:
        continue
    ugm3 = to_ugm3(key, item.get("Unit"), value)
    if ugm3 is None:
        continue
    dist = haversine(base_lat, base_lon, lat, lon)
    current = best.get(key)
    if current is None or age < current[0] or (age == current[0] and dist < current[1]):
        best[key] = (age, dist, ugm3, ts)

values = {}
ages = []
observed = []
timestamps = {}
for key, (age, _, ugm3, ts) in best.items():
    values[key] = ugm3
    timestamps[key] = ts
    ages.append(age)
    observed.append(ts)

valid = len(values) > 0
age_sec = int(max(ages)) if ages else None
observed_ts = int(max(observed)) if observed else None

print(json.dumps({
    "enabled": True,
    "valid": valid,
    "age_sec": age_sec,
    "observed_ts": observed_ts,
    "values": values,
    "timestamps": timestamps,
}))
PY
    else
      echo "$(date -Is) WARN: AirNow fetch failed; using OpenWeather fallback" >> "$LOG_FILE"
    fi

    if fetch_airnow_obs > "$TMP_AIRNOW_OBS" 2>>"$LOG_FILE"; then
      python3 - "$TMP_AIRNOW_OBS" > "$TMP_AIRNOW_OBS_PARSED" <<'PY'
import json
import sys
from datetime import datetime

path = sys.argv[1]

def to_epoch(date_str, hour_str, tz_str):
    if not date_str or hour_str is None:
        return None
    try:
        hour = int(hour_str)
    except Exception:
        return None
    try:
        dt = datetime.strptime(str(date_str), "%Y-%m-%d").replace(hour=hour)
    except Exception:
        return None
    tz = str(tz_str or "").upper()
    offsets = {
        "UTC": 0,
        "GMT": 0,
        "CST": -6, "CDT": -5,
        "EST": -5, "EDT": -4,
        "MST": -7, "MDT": -6,
        "PST": -8, "PDT": -7,
        "AKST": -9, "AKDT": -8,
        "HST": -10,
    }
    off = offsets.get(tz)
    if off is None:
        return None
    return int(dt.timestamp() - (off * 3600))

try:
    payload = json.load(open(path, "r", encoding="utf-8"))
except Exception:
    print(json.dumps({"aqi": None, "observed_ts": None}))
    sys.exit(0)

if not isinstance(payload, list) or not payload:
    print(json.dumps({"aqi": None, "observed_ts": None}))
    sys.exit(0)

max_aqi = None
best_ts = None
for item in payload:
    try:
        aqi = int(item.get("AQI"))
    except Exception:
        continue
    if max_aqi is None or aqi > max_aqi:
        max_aqi = aqi
    ts = to_epoch(item.get("DateObserved"), item.get("HourObserved"), item.get("LocalTimeZone"))
    if ts is not None:
        if best_ts is None or ts > best_ts:
            best_ts = ts

print(json.dumps({"aqi": max_aqi, "observed_ts": best_ts}))
PY
    else
      echo "$(date -Is) WARN: AirNow observation AQI fetch failed" >> "$LOG_FILE"
    fi
  fi

  if [[ -f "$TMP_AIRNOW_PARSED" ]]; then
    jq -s --argjson tolerance "$AIRNOW_OWM_TOLERANCE" '
      .[0] as $air
      | .[1] as $owm
      | (.[2] // {}) as $obs
      | $owm
      | .airnow = {
          enabled: ($air.enabled // false),
          valid: ($air.valid // false),
          age_sec: ($air.age_sec // null),
          observed_ts: ($air.observed_ts // null),
          values: ($air.values // {}),
          timestamps: ($air.timestamps // {}),
          selected: {},
          aqi: ($obs.aqi // null),
          aqi_ts: ($obs.observed_ts // null)
        }
      | . as $root
      | ($root.list[0].dt // 0) as $owm_dt
      | ($owm_dt - $tolerance) as $min_airnow_dt
      | .airnow.selected.pm2_5 = ((($air.timestamps.pm2_5 // 0) >= $min_airnow_dt) and ($air.values.pm2_5 != null))
      | .airnow.selected.pm10 = ((($air.timestamps.pm10 // 0) >= $min_airnow_dt) and ($air.values.pm10 != null))
      | .airnow.selected.o3 = ((($air.timestamps.o3 // 0) >= $min_airnow_dt) and ($air.values.o3 != null))
      | .airnow.selected.no2 = ((($air.timestamps.no2 // 0) >= $min_airnow_dt) and ($air.values.no2 != null))
      | .airnow.selected.so2 = ((($air.timestamps.so2 // 0) >= $min_airnow_dt) and ($air.values.so2 != null))
      | .airnow.selected.co = ((($air.timestamps.co // 0) >= $min_airnow_dt) and ($air.values.co != null))
      | .airnow.selected.nh3 = ((($air.timestamps.nh3 // 0) >= $min_airnow_dt) and ($air.values.nh3 != null))
      | if .airnow.selected.pm2_5 then .list[0].components.pm2_5 = $air.values.pm2_5 else . end
      | if .airnow.selected.pm10 then .list[0].components.pm10 = $air.values.pm10 else . end
      | if .airnow.selected.o3 then .list[0].components.o3 = $air.values.o3 else . end
      | if .airnow.selected.no2 then .list[0].components.no2 = $air.values.no2 else . end
      | if .airnow.selected.so2 then .list[0].components.so2 = $air.values.so2 else . end
      | if .airnow.selected.co then .list[0].components.co = $air.values.co else . end
    ' "$TMP_AIRNOW_PARSED" "$TMP_OWM" "$TMP_AIRNOW_OBS_PARSED" > "$TMP_MERGE" 2>>"$LOG_FILE"
  else
    jq -s --argjson enabled "$airnow_enabled" '
      .[0]
      | .airnow = {
          enabled: $enabled,
          valid: false,
          age_sec: null,
          observed_ts: null,
          values: {},
          timestamps: {},
          selected: {},
          aqi: null,
          aqi_ts: null
        }
    ' "$TMP_OWM" > "$TMP_MERGE" 2>>"$LOG_FILE"
  fi

  if [[ -f "$TMP_AIRNOW_OBS_PARSED" ]]; then
    jq -s '
      .[0] as $obs
      | .[1]
      | .airnow = (.airnow // {})
      | .airnow.aqi = ($obs.aqi // .airnow.aqi)
      | .airnow.aqi_ts = ($obs.observed_ts // .airnow.aqi_ts)
    ' "$TMP_AIRNOW_OBS_PARSED" "$TMP_MERGE" > "${TMP_MERGE}.tmp" 2>>"$LOG_FILE" \
      && mv -f "${TMP_MERGE}.tmp" "$TMP_MERGE"
  fi

  # Move JSON into place
  mv -f "$TMP_MERGE" "$CACHE_JSON"
fi

exit 0
