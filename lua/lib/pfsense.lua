local HOME = os.getenv("HOME") or ""
local SUITE_DIR = os.getenv("CONKY_SUITE_DIR") or (HOME .. "/.config/conky/gtex62-lcars")
local util = dofile(SUITE_DIR .. "/lua/lib/util.lua")

local M = {}

local DEFAULT_KEYS = { "WAN", "HOME", "IOT", "GUEST", "INFRA", "CAM" }
local DEFAULT_LABELS = { "WAN", "HOME", "IoT", "GUEST", "INFRA", "CAM" }
local state = {
  last_refresh_attempt = 0,
  last_fetch = 0,
  prev_bytes = {},
  ema_in = {},
  ema_out = {},
  last_result = nil,
}

local function clamp(v, lo, hi)
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end

local function parse_number(s)
  if s == nil then return nil end
  local n = tonumber(s)
  if n then return n end
  local m = tostring(s):match("(-?%d+%.?%d*)")
  return m and tonumber(m) or nil
end

local function read_vars()
  return util.parse_vars_file(SUITE_DIR .. "/config/pfsense.vars")
end

local function read_env()
  return util.parse_vars_file(SUITE_DIR .. "/config/pfsense.env")
end

local function is_true(v)
  local s = tostring(v or ""):lower()
  return s == "1" or s == "true" or s == "yes" or s == "y" or s == "on"
end

local function file_age_seconds(path)
  if not (path and util.file_exists(path)) then return math.huge end
  local cmd = string.format("stat -c %%Y %q 2>/dev/null", path)
  local p = io.popen(cmd, "r")
  if not p then return math.huge end
  local out = p:read("*a") or ""
  p:close()
  local ts = tonumber(out:match("(%d+)"))
  if not ts then return math.huge end
  return math.max(0, os.time() - ts)
end

local function run_script(path)
  if not (path and util.file_exists(path)) then return false end
  local ok, reason, code = os.execute("/usr/bin/env bash -lc " .. string.format("%q", path .. " >/dev/null 2>&1"))
  if type(ok) == "number" then return ok == 0 end
  if ok == true then return true end
  if reason == "exit" and code == 0 then return true end
  return false
end

local function maybe_refresh()
  local env = read_env()
  if env.PFSENSE_ENABLE ~= nil and not is_true(env.PFSENSE_ENABLE) then
    return false
  end

  local vars = read_vars()
  local cache_path = vars.PFSENSE_CACHE_JSON or (util.cache_dir .. "/pfsense_current.json")
  local ttl = tonumber(vars.PFSENSE_CACHE_TTL) or 1
  local age = file_age_seconds(cache_path)
  local now = os.time()

  if age < ttl then
    return false
  end
  if state.last_refresh_attempt == now then
    return false
  end

  state.last_refresh_attempt = now
  return run_script(SUITE_DIR .. "/scripts/pfsense_fetch.sh")
end

function M.read_cache(cache_path)
  local vars = read_vars()
  local path = cache_path or vars.PFSENSE_CACHE_JSON or (util.cache_dir .. "/pfsense_current.json")
  if not (path and util.file_exists(path)) then return {} end

  local cmd = string.format(
    [[jq -r '[.enabled // true, .fetched_at // 0, (.ssh.tripped // false), (.ssh.status // ""), .interfaces.WAN.ifname, .interfaces.WAN.ibytes, .interfaces.WAN.obytes, .interfaces.HOME.ifname, .interfaces.HOME.ibytes, .interfaces.HOME.obytes, .interfaces.IOT.ifname, .interfaces.IOT.ibytes, .interfaces.IOT.obytes, .interfaces.GUEST.ifname, .interfaces.GUEST.ibytes, .interfaces.GUEST.obytes, .interfaces.INFRA.ifname, .interfaces.INFRA.ibytes, .interfaces.INFRA.obytes, .interfaces.CAM.ifname, .interfaces.CAM.ibytes, .interfaces.CAM.obytes] | @tsv' %q 2>/dev/null]],
    path
  )
  local p = io.popen(cmd, "r")
  if not p then return {} end
  local line = p:read("*a") or ""
  p:close()
  line = line:gsub("%s+$", "")
  if line == "" then return {} end

  local fields = {}
  local idx = 1
  local start = 1
  while true do
    local tab = line:find("\t", start, true)
    if not tab then
      fields[idx] = line:sub(start)
      break
    end
    fields[idx] = line:sub(start, tab - 1)
    idx = idx + 1
    start = tab + 1
  end

  local function sval(i)
    local v = fields[i]
    if v == nil or v == "" or v == "null" then return nil end
    return tostring(v)
  end

  local function nval(i)
    local v = fields[i]
    if v == nil or v == "" or v == "null" then return nil end
    return parse_number(v)
  end

  local function bval(i)
    local v = tostring(fields[i] or "")
    return (v == "true" or v == "1" or v == "yes")
  end

  return {
    enabled = bval(1),
    fetched_at = nval(2) or 0,
    ssh_tripped = bval(3),
    ssh_status = sval(4) or "",
    interfaces = {
      WAN = { ifname = sval(5), ibytes = nval(6) or 0, obytes = nval(7) or 0 },
      HOME = { ifname = sval(8), ibytes = nval(9) or 0, obytes = nval(10) or 0 },
      IOT = { ifname = sval(11), ibytes = nval(12) or 0, obytes = nval(13) or 0 },
      GUEST = { ifname = sval(14), ibytes = nval(15) or 0, obytes = nval(16) or 0 },
      INFRA = { ifname = sval(17), ibytes = nval(18) or 0, obytes = nval(19) or 0 },
      CAM = { ifname = sval(20), ibytes = nval(21) or 0, obytes = nval(22) or 0 },
    },
  }
end

local function scale_pct(mbps, cap_mbps, pf, key)
  local cap = tonumber(cap_mbps or 0) or 0
  if cap <= 0 then return 0 end

  local floors = pf.floors_mbps or {}
  local floor_mbps = tonumber(floors[key] or 0) or 0
  local adj = (tonumber(mbps) or 0) - floor_mbps
  if adj < 0 then adj = 0 end

  local norm = adj / cap
  norm = clamp(norm, 0, 1)

  local mode = tostring(pf.scale_mode or "linear"):lower()
  if mode == "sqrt" then
    local gamma = tonumber(pf.scale_sqrt_gamma) or 0.35
    if gamma <= 0 then gamma = 0.35 end
    norm = norm ^ gamma
  elseif mode == "log" then
    local base = tonumber(pf.scale_log_base) or 4.0
    local min_norm = tonumber(pf.scale_log_min_norm) or 0.0008
    if base < 1.001 then base = 4.0 end
    if norm > 0 and norm < min_norm then norm = min_norm end
    local num = math.log(1 + (base - 1) * norm)
    local den = math.log(base)
    norm = (den ~= 0) and (num / den) or norm
  end

  local clamp_min = tonumber(pf.clamp_min_pct) or 0.0
  local clamp_max = tonumber(pf.clamp_max_pct) or 1.0
  return clamp(norm, clamp_min, clamp_max)
end

local function fmt_value(v, pf)
  local n = tonumber(v) or 0
  if n < 0 then n = 0 end
  local cutoff = tonumber((pf or {}).value_decimal_cutoff_mbps) or 10
  if cutoff < 0 then cutoff = 0 end
  if n == 0 then
    return "000"
  end
  if n > 0 and n < 0.01 then
    return ".01"
  end
  if n < 1 then
    return string.format("%.2f", n):gsub("^0", "")
  end
  if n < cutoff then
    return string.format("%.1f", n)
  end
  if n >= 1000 then
    return string.format("%.1f", n / 1000)
  end
  return string.format("%03.0f", n)
end

function M.read_display(theme, pf)
  maybe_refresh()
  local cache = M.read_cache()
  local keys = pf.keys or DEFAULT_KEYS
  local labels = pf.labels or DEFAULT_LABELS
  local alpha = tonumber(pf.smoothing_alpha) or 0.35
  alpha = clamp(alpha, 0, 1)

  if cache.fetched_at > 0 and cache.fetched_at ~= state.last_fetch then
    local groups = {}
    for i, key in ipairs(keys) do
      local iface = (cache.interfaces or {})[key] or {}
      local prev = state.prev_bytes[key]
      local dt = 0
      if prev and prev.ts and cache.fetched_at > prev.ts then
        dt = cache.fetched_at - prev.ts
      end

      local down_mbps = 0
      local up_mbps = 0
      if prev and dt > 0 then
        if (iface.ibytes or 0) >= (prev.ibytes or 0) then
          down_mbps = (((iface.ibytes or 0) - (prev.ibytes or 0)) * 8) / dt / 1000000
        end
        if (iface.obytes or 0) >= (prev.obytes or 0) then
          up_mbps = (((iface.obytes or 0) - (prev.obytes or 0)) * 8) / dt / 1000000
        end
      end

      local cap_in = tonumber((pf.link_mbps_in or {})[key] or (pf.link_mbps or {})[key] or 1000) or 1000
      local cap_out = tonumber((pf.link_mbps_out or {})[key] or (pf.link_mbps or {})[key] or 1000) or 1000
      local pct_in = scale_pct(down_mbps, cap_in, pf, key)
      local pct_out = scale_pct(up_mbps, cap_out, pf, key)

      if state.ema_in[key] == nil then state.ema_in[key] = pct_in end
      if state.ema_out[key] == nil then state.ema_out[key] = pct_out end
      state.ema_in[key] = (alpha * pct_in) + ((1 - alpha) * state.ema_in[key])
      state.ema_out[key] = (alpha * pct_out) + ((1 - alpha) * state.ema_out[key])

      groups[i] = {
        key = key,
        label = labels[i] or key,
        ifname = iface.ifname,
        down_mbps = down_mbps,
        up_mbps = up_mbps,
        down_pct = clamp((state.ema_in[key] or 0) * 100, 0, 100),
        up_pct = clamp((state.ema_out[key] or 0) * 100, 0, 100),
        down_text = fmt_value(down_mbps, pf),
        up_text = fmt_value(up_mbps, pf),
      }

      state.prev_bytes[key] = {
        ibytes = iface.ibytes or 0,
        obytes = iface.obytes or 0,
        ts = cache.fetched_at,
      }
    end

    state.last_fetch = cache.fetched_at
    state.last_result = {
      groups = groups,
      ssh_tripped = cache.ssh_tripped,
      ssh_status = cache.ssh_status,
      fetched_at = cache.fetched_at,
    }
  end

  if state.last_result then
    return state.last_result
  end

  local groups = {}
  for i, key in ipairs(keys) do
    groups[i] = {
      key = key,
      label = labels[i] or key,
      down_mbps = 0,
      up_mbps = 0,
      down_pct = 0,
      up_pct = 0,
      down_text = fmt_value(0, pf),
      up_text = fmt_value(0, pf),
    }
  end
  return {
    groups = groups,
    ssh_tripped = cache.ssh_tripped or false,
    ssh_status = cache.ssh_status or "",
    fetched_at = cache.fetched_at or 0,
  }
end

return M
