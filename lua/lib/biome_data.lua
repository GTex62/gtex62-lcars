local HOME = os.getenv("HOME") or ""
local SUITE_DIR = os.getenv("CONKY_SUITE_DIR") or (HOME .. "/.config/conky/gtex62-lcars")
local util = dofile(SUITE_DIR .. "/lua/lib/util.lua")

local M = {}

local function trim(s)
  return (s or ""):gsub("^%s+", ""):gsub("%s+$", "")
end

local function clamp(v, lo, hi)
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end

function M.read_values(biome, meters)
  local solar = (meters and meters.solar) or {}
  local pair1 = (meters and meters.pair1) or {}
  local pair2 = (meters and meters.pair2) or {}

  local solar_values = solar.values or {}
  local pair1_values = pair1.values or {}
  local pair2_values = pair2.values or {}

  local weather_cache_dir = os.getenv("CONKY_WEATHER_CACHE_DIR")
  local cache_path = (weather_cache_dir and weather_cache_dir ~= "" and (weather_cache_dir .. "/owm_solar.json"))
    or (util.cache_dir .. "/owm_solar.json")
  if cache_path and util.file_exists(cache_path) then
    local cmd = string.format([[jq -r '.norm | [.UV,.VI,.IR,.CL,.RAD] | @tsv' %q 2>/dev/null]], cache_path)
    local p = io.popen(cmd, "r")
    if p then
      local line = trim(p:read("*a") or "")
      p:close()
      if line ~= "" then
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
          return tonumber(v)
        end
        local uv = val(1)
        local vi = val(2)
        local ir = val(3)
        local cl = val(4)
        local rad = val(5)
        solar_values = {
          clamp((uv or 0) * 100, 0, 100),
          clamp((vi or 0) * 100, 0, 100),
          clamp((ir or 0) * 100, 0, 100),
          clamp((cl or 0) * 100, 0, 100),
          clamp((rad or 0) * 100, 0, 100),
        }
      end
    end
  end

  local pollen_file = tostring((biome or {}).pollen_file or "config/pollen_mem_v1.csv")
  if pollen_file ~= "" then
    local path = pollen_file
    if pollen_file:sub(1, 1) ~= "/" then
      path = SUITE_DIR .. "/" .. pollen_file
    end
    if util.file_exists(path) then
      local doy = (os.date("*t") or {}).yday or tonumber(os.date("%j"))
      if doy then
        local f = io.open(path, "r")
        if f then
          for line in f:lines() do
            if line ~= "" and line:sub(1, 1) ~= "#" then
              local d, tree, grass, weed, mold = line:match("^(%d+),(%-?[%d%.]+),(%-?[%d%.]+),(%-?[%d%.]+),(%-?[%d%.]+)")
              if d and tonumber(d) == doy then
                pair1_values = { tonumber(tree) or 0, tonumber(grass) or 0 }
                pair2_values = { tonumber(weed) or 0, tonumber(mold) or 0 }
                break
              end
            end
          end
          f:close()
        end
      end
    end
  end

  return {
    solar = solar_values,
    pair1 = pair1_values,
    pair2 = pair2_values,
  }
end

return M
