#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1090
source "$SCRIPT_DIR/conky-env.sh"

SYSTEMD_USER_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
CONKY_CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/conky"
mkdir -p "$SYSTEMD_USER_DIR"
mkdir -p "$CONKY_CONFIG_DIR"

REGISTRY_TARGET="$CONKY_CONFIG_DIR/github-traffic-repos.json"
if [[ ! -f "$REGISTRY_TARGET" && -f "$CONKY_SUITE_DIR/config/github-traffic-repos.json.example" ]]; then
  cp "$CONKY_SUITE_DIR/config/github-traffic-repos.json.example" "$REGISTRY_TARGET"
fi

sed "s|@SUITE_DIR@|$CONKY_SUITE_DIR|g" "$CONKY_SUITE_DIR/systemd/user/conky-github-traffic.service" > "$SYSTEMD_USER_DIR/conky-github-traffic.service"
cp "$CONKY_SUITE_DIR/systemd/user/conky-github-traffic.timer" "$SYSTEMD_USER_DIR/conky-github-traffic.timer"

systemctl --user daemon-reload
systemctl --user enable --now conky-github-traffic.timer
