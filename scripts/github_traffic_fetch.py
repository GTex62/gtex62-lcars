#!/usr/bin/env python3
import json
import os
import subprocess
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

HOME = Path(os.path.expanduser("~"))
SUITE_DIR = Path(os.getenv("CONKY_SUITE_DIR") or (HOME / ".config" / "conky" / "gtex62-lcars"))
XDG_CACHE_HOME = Path(os.getenv("XDG_CACHE_HOME") or (HOME / ".cache"))
BASE_CACHE_DIR = Path(os.getenv("CONKY_CACHE_DIR") or (XDG_CACHE_HOME / "conky"))
GITHUB_CACHE_DIR = Path(os.getenv("CONKY_GITHUB_SHARED_CACHE_DIR") or (BASE_CACHE_DIR / "github-traffic"))
THEME_PATH = Path(os.getenv("CONKY_THEME_PATH") or (SUITE_DIR / "theme.lua"))
REGISTRY_PATH = Path(os.getenv("CONKY_GITHUB_REGISTRY_PATH") or (HOME / ".config" / "conky" / "github-traffic-repos.json"))


def read_theme_cfg():
    lua_script = r"""
local path = os.getenv("THEME_PATH")
local ok, t = pcall(dofile, path)
if not ok or type(t) ~= "table" then return end
local cfg = (((t.data or {}).system or {}).github_traffic or {})
local function emit(v)
  if v == nil then
    io.write("\n")
  elseif type(v) == "boolean" then
    io.write((v and "true" or "false") .. "\n")
  else
    io.write(tostring(v) .. "\n")
  end
end
emit(cfg.enabled)
emit(cfg.repo)
emit(cfg.cache_ttl)
"""
    try:
        out = subprocess.run(
            ["lua", "-e", lua_script],
            env={**os.environ, "THEME_PATH": str(THEME_PATH)},
            capture_output=True,
            text=True,
            check=True,
        ).stdout.splitlines()
    except Exception:
        out = []
    while len(out) < 3:
        out.append("")
    repo = (out[1] or "").strip() or "GTex62/gtex62-lcars"
    try:
      cache_ttl = int((out[2] or "").strip() or "21600")
    except Exception:
      cache_ttl = 21600
    return {
        "repo": repo,
        "cache_ttl": cache_ttl,
    }


def load_json(path: Path):
    if not path.exists():
        return {}
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except Exception:
        return {}


def atomic_write(path: Path, content: str):
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(content, encoding="utf-8")
    tmp.replace(path)


def repo_slug(repo: str):
    return "".join(ch if ch.isalnum() else "_" for ch in repo)


def fetch_json(cmd):
    out = subprocess.run(cmd, capture_output=True, text=True, check=True).stdout
    return json.loads(out)


def gh_release_date(repo: str):
    try:
        out = subprocess.run(
            ["gh", "api", f"repos/{repo}", "--jq", ".created_at"],
            capture_output=True,
            text=True,
            check=True,
        ).stdout.strip()
        return out or None
    except Exception:
        return None


def read_registry():
    if not REGISTRY_PATH.exists():
        return []
    try:
        payload = json.loads(REGISTRY_PATH.read_text(encoding="utf-8"))
    except Exception:
        return []
    repos = payload.get("repos") if isinstance(payload, dict) else payload
    if not isinstance(repos, list):
        return []
    out = []
    for item in repos:
        if isinstance(item, str) and item.strip():
            out.append({"repo": item.strip(), "note": None})
        elif isinstance(item, dict):
            repo = str(item.get("repo") or "").strip()
            if repo:
                note = str(item.get("note") or "").strip() or None
                out.append({"repo": repo, "note": note})
    return out


def main():
    cfg = read_theme_cfg()

    GITHUB_CACHE_DIR.mkdir(parents=True, exist_ok=True)
    history_path = GITHUB_CACHE_DIR / "traffic.json"
    log_path = GITHUB_CACHE_DIR / "github_traffic_fetch.log"

    existing = load_json(history_path)
    last_updated = int(existing.get("updated_at_epoch") or 0)
    now = int(time.time())
    force = str(os.getenv("GITHUB_TRAFFIC_FORCE") or "").strip().lower() in ("1", "true", "yes", "on")
    if (not force) and last_updated and (now - last_updated) < cfg["cache_ttl"]:
        return 0

    repos = []
    repos.extend(read_registry())
    if not any(item.get("repo") == cfg["repo"] for item in repos):
        repos.append({"repo": cfg["repo"], "note": None})
    extra = os.getenv("GITHUB_TRAFFIC_REPOS", "")
    for repo in extra.split(","):
        repo = repo.strip()
        if repo and not any(item.get("repo") == repo for item in repos):
            repos.append({"repo": repo, "note": None})
    repos = [r for r in repos if r.get("repo")]
    if not repos:
        return 0

    merged_repos = (existing.get("repos") or {}).copy()
    for item in repos:
        repo = item["repo"]
        note = item.get("note")
        try:
            payload = fetch_json(["gh", "api", f"repos/{repo}/traffic/clones"])
        except Exception as exc:
            with log_path.open("a", encoding="utf-8") as fh:
                fh.write(f"{datetime.now().astimezone().isoformat()} WARN github traffic fetch failed for {repo}: {exc}\n")
            continue

        existing_repo = merged_repos.get(repo) or {}
        history_days = existing_repo.get("history_days") or {}
        for entry in payload.get("clones") or []:
            ts = str(entry.get("timestamp") or "")
            day = ts[:10]
            if not day:
                continue
            history_days[day] = {
                "timestamp": ts,
                "count": int(entry.get("count") or 0),
                "uniques": int(entry.get("uniques") or 0),
            }

        lifetime_count = sum(int(v.get("count") or 0) for v in history_days.values())
        repo_created_at = existing_repo.get("repo_created_at") or gh_release_date(repo)
        complete_lifetime = existing_repo.get("complete_lifetime")
        if complete_lifetime is None and repo_created_at:
            try:
                created_dt = datetime.strptime(repo_created_at, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc)
                complete_lifetime = (datetime.now(timezone.utc) - created_dt).days < 14
            except Exception:
                complete_lifetime = None

        merged_repos[repo] = {
            "source": "github-traffic-clones",
            "window_count": int(payload.get("count") or 0),
            "window_uniques": int(payload.get("uniques") or 0),
            "lifetime_count": lifetime_count,
            "complete_lifetime": complete_lifetime,
            "repo_created_at": repo_created_at,
            "note": note,
            "history_days": history_days,
        }
        total_text = f"GH{lifetime_count:04d}" if lifetime_count < 10000 else f"GH{lifetime_count}"
        atomic_write(GITHUB_CACHE_DIR / f"{repo_slug(repo)}.total", total_text + "\n")

    merged = {
        "source": "github-traffic-clones",
        "updated_at_epoch": now,
        "updated_at_utc": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "repos": merged_repos,
    }

    atomic_write(history_path, json.dumps(merged, indent=2, sort_keys=True) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
