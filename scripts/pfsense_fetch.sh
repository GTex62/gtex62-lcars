#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1090
source "$SCRIPT_DIR/conky-env.sh"

ENV_FILE="$CONKY_SUITE_DIR/config/pfsense.env"
VARS_FILE="$CONKY_SUITE_DIR/config/pfsense.vars"
GATE="$SCRIPT_DIR/pfsense_ssh_gate.sh"
STATE_DIR="$CONKY_CACHE_DIR/pfsense"
LOG_FILE="$STATE_DIR/pfsense_fetch.log"
LOCK_FILE="$STATE_DIR/fetch.lock"

mkdir -p "$STATE_DIR"
exec {lock_fd}>"$LOCK_FILE"
if ! flock -n "$lock_fd"; then
  exit 0
fi

if [[ ! -f "$ENV_FILE" ]]; then
  printf '%s WARN: missing %s; skipping pfSense fetch\n' "$(date -Is)" "$ENV_FILE" >> "$LOG_FILE"
  exit 0
fi
if [[ ! -f "$VARS_FILE" ]]; then
  printf '%s WARN: missing %s; skipping pfSense fetch\n' "$(date -Is)" "$VARS_FILE" >> "$LOG_FILE"
  exit 0
fi

# shellcheck disable=SC1090
source "$ENV_FILE"
# shellcheck disable=SC1090
source "$VARS_FILE"

PFSENSE_ENABLE="${PFSENSE_ENABLE:-true}"
PFSENSE_SSH_TARGET="${PFSENSE_SSH_TARGET:-pf}"
PFSENSE_CACHE_TTL="${PFSENSE_CACHE_TTL:-1}"
PFSENSE_CACHE_JSON="${PFSENSE_CACHE_JSON:-$CONKY_CACHE_DIR/pfsense_current.json}"
PFSENSE_IF_WAN="${PFSENSE_IF_WAN:-igc0}"
PFSENSE_IF_HOME="${PFSENSE_IF_HOME:-igc1.10}"
PFSENSE_IF_IOT="${PFSENSE_IF_IOT:-igc1.20}"
PFSENSE_IF_GUEST="${PFSENSE_IF_GUEST:-igc1.30}"
PFSENSE_IF_INFRA="${PFSENSE_IF_INFRA:-igc1.40}"
PFSENSE_IF_CAM="${PFSENSE_IF_CAM:-igc1.50}"

TMP_RAW="$STATE_DIR/.pfsense_raw.tmp"
TMP_JSON="$STATE_DIR/.pfsense_json.tmp"
SSH_ERR_FILE="$STATE_DIR/ssh_last_err"

is_true() {
  case "${1,,}" in
    1|true|yes|y|on) return 0 ;;
    *) return 1 ;;
  esac
}

now_epoch() {
  date +%s
}

cache_age() {
  local path="$1"
  [[ -f "$path" ]] || return 1
  if stat --help 2>&1 | grep -qi 'GNU'; then
    local ts
    ts="$(stat -c %Y "$path")"
    printf '%s' "$(( $(now_epoch) - ts ))"
  else
    local ts
    ts="$(stat -f %m "$path")"
    printf '%s' "$(( $(now_epoch) - ts ))"
  fi
}

write_status_json() {
  local ssh_tripped="$1"
  local ssh_status="$2"
  local fetched_at="$3"
  python3 - "$PFSENSE_CACHE_JSON" "$TMP_JSON" "$ssh_tripped" "$ssh_status" "$fetched_at" <<'PY'
import json
import os
import sys

src, dst, tripped_raw, status, fetched = sys.argv[1:6]

data = {}
if os.path.exists(src):
    try:
        with open(src, "r", encoding="utf-8") as fh:
            data = json.load(fh)
    except Exception:
        data = {}

data["enabled"] = True
data["fetched_at"] = int(fetched or "0")
ssh = data.get("ssh")
if not isinstance(ssh, dict):
    ssh = {}
ssh["tripped"] = tripped_raw.lower() in ("1", "true", "yes")
ssh["status"] = status
data["ssh"] = ssh

with open(dst, "w", encoding="utf-8") as fh:
    json.dump(data, fh, separators=(",", ":"))
PY
  mv "$TMP_JSON" "$PFSENSE_CACHE_JSON"
}

if ! is_true "$PFSENSE_ENABLE"; then
  exit 0
fi

SSH=(ssh -o BatchMode=yes -o ConnectTimeout=5 -o ConnectionAttempts=1 -o ServerAliveInterval=5 -o ServerAliveCountMax=1 -o LogLevel=ERROR "$PFSENSE_SSH_TARGET")

if ! "$GATE" allow; then
  gate_status="$("$GATE" status)"
  write_status_json 1 "$gate_status" "$(now_epoch)"
  exit 0
fi

if [[ -f "$PFSENSE_CACHE_JSON" ]]; then
  age="$(cache_age "$PFSENSE_CACHE_JSON" || true)"
  if [[ -n "${age:-}" ]] && [[ "$age" =~ ^[0-9]+$ ]] && [[ "$age" -lt "$PFSENSE_CACHE_TTL" ]]; then
    exit 0
  fi
fi

if ! "${SSH[@]}" '
for spec in \
  WAN:'"$PFSENSE_IF_WAN"' \
  HOME:'"$PFSENSE_IF_HOME"' \
  IOT:'"$PFSENSE_IF_IOT"' \
  GUEST:'"$PFSENSE_IF_GUEST"' \
  INFRA:'"$PFSENSE_IF_INFRA"' \
  CAM:'"$PFSENSE_IF_CAM"'; do
  key=${spec%%:*}
  ifn=${spec#*:}
  netstat -I "$ifn" -b -n | awk -v key="$key" -v ifn="$ifn" '"'"'
    NR==2 {
      printf "%s\t%s\t%s\t%s\n", key, ifn, $8, $11
    }
  '"'"'
done
' > "$TMP_RAW" 2>>"$LOG_FILE"; then
  printf '%s\n' "PF_SSH_FAIL" > "$SSH_ERR_FILE"
  "$GATE" trip "PF_SSH_FAIL"
  gate_status="$("$GATE" status)"
  write_status_json 1 "$gate_status" "$(now_epoch)"
  rm -f "$TMP_RAW"
  exit 0
fi

"$GATE" reset
gate_status="$("$GATE" status)"

python3 - "$TMP_RAW" "$TMP_JSON" "$(now_epoch)" "$gate_status" <<'PY'
import json
import sys

raw_path, out_path, fetched_raw, ssh_status = sys.argv[1:5]
fetched_at = int(fetched_raw)
interfaces = {}

with open(raw_path, "r", encoding="utf-8") as fh:
    for line in fh:
        parts = line.rstrip("\n").split("\t")
        if len(parts) != 4:
            continue
        key, ifname, ibytes, obytes = parts
        try:
            ibytes_n = int(float(ibytes))
            obytes_n = int(float(obytes))
        except Exception:
            continue
        interfaces[key] = {
            "ifname": ifname,
            "ibytes": ibytes_n,
            "obytes": obytes_n,
            "ts": fetched_at,
        }

payload = {
    "enabled": True,
    "fetched_at": fetched_at,
    "ssh": {
        "tripped": False,
        "status": ssh_status,
    },
    "interfaces": interfaces,
}

with open(out_path, "w", encoding="utf-8") as fh:
    json.dump(payload, fh, separators=(",", ":"))
PY

mv "$TMP_JSON" "$PFSENSE_CACHE_JSON"
rm -f "$TMP_RAW"
