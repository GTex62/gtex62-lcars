local HOME = os.getenv("HOME") or ""
local SUITE_DIR = os.getenv("CONKY_SUITE_DIR") or (HOME .. "/.config/conky/gtex62-lcars")
local util = dofile(SUITE_DIR .. "/lua/lib/util.lua")
local AIR_CACHE_DIR = os.getenv("CONKY_AIR_CACHE_DIR") or util.cache_dir

local M = {}

local function trim(s)
  return (s or ""):gsub("^%s+", ""):gsub("%s+$", "")
end

local function parse_number(s)
  if s == nil then return nil end
  local n = tonumber(s)
  if n then return n end
  local m = tostring(s):match("(-?%d+%.?%d*)")
  return m and tonumber(m) or nil
end

function M.read_cache(cache_path)
  local path = cache_path or (AIR_CACHE_DIR .. "/owm_air.json")
  if not (path and util.file_exists(path)) then return {} end

  local cmd = string.format(
    [[jq -r '[ (.airnow.enabled // false), (.airnow.observed_ts // null), .list[0].main.aqi, .list[0].components.pm10, .list[0].components.pm2_5, .list[0].components.pm10, .list[0].components.o3, .list[0].components.no2, .list[0].components.co, .list[0].components.so2, .list[0].components.nh3, .airnow.values.pm2_5, .airnow.values.pm10, .airnow.values.o3, .airnow.values.no2, .airnow.values.so2, .airnow.values.co, .airnow.values.nh3, .airnow.aqi, .airnow.aqi_ts, .airnow.selected.pm2_5, .airnow.selected.pm10, .airnow.selected.o3, .airnow.selected.no2, .airnow.selected.so2, .airnow.selected.co, .airnow.selected.nh3 ] | @tsv' %q 2>/dev/null]],
    path
  )
  local p = io.popen(cmd, "r")
  if not p then return {} end
  local line = trim(p:read("*a") or "")
  p:close()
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

  local function val(i)
    local v = fields[i]
    if v == nil or v == "" or v == "null" then return nil end
    return parse_number(v)
  end

  local function bval(i)
    local v = tostring(fields[i] or "")
    return (v == "true" or v == "1" or v == "yes")
  end

  local function airnow_ok(enabled, ts)
    if not enabled or not ts then return false end
    local age = os.time() - ts
    if age < 0 then age = 0 end
    return age <= 3600
  end

  return {
    airnow_enabled = bval(1),
    airnow_ts = val(2),
    aqi = val(3),
    pm1 = val(4),
    pm25 = val(5),
    pm10 = val(6),
    o3 = val(7),
    no2 = val(8),
    co = val(9),
    so2 = val(10),
    nh3 = val(11),
    airnow_values = {
      pm2_5 = val(12),
      pm10 = val(13),
      o3 = val(14),
      no2 = val(15),
      so2 = val(16),
      co = val(17),
      nh3 = val(18),
    },
    airnow_aqi = val(19),
    airnow_aqi_ts = val(20),
    airnow_selected = {
      pm2_5 = bval(21),
      pm10 = bval(22),
      o3 = bval(23),
      no2 = bval(24),
      so2 = bval(25),
      co = bval(26),
      nh3 = bval(27),
    },
    airnow_valid = airnow_ok(bval(1), val(2)),
  }
end

return M
