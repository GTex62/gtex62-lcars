local HOME = os.getenv("HOME") or ""
local SUITE_DIR = os.getenv("CONKY_SUITE_DIR") or (HOME .. "/.config/conky/gtex62-lcars")
local util = dofile(SUITE_DIR .. "/lua/lib/util.lua")
local air_quality = dofile(SUITE_DIR .. "/lua/lib/air_quality.lua")
local biome_data = dofile(SUITE_DIR .. "/lua/lib/biome_data.lua")

local M = {}

local draw_text_center_mid = util.draw_text_center_mid
local draw_text_left = util.draw_text_left
local draw_text_right = util.draw_text_right
local file_exists = util.file_exists
local read_file = util.read_file
local CACHE_DIR = util.cache_dir
local WEATHER_CACHE_DIR = os.getenv("CONKY_WEATHER_CACHE_DIR") or CACHE_DIR
local AIR_CACHE_DIR = os.getenv("CONKY_AIR_CACHE_DIR") or CACHE_DIR

local METAR_CACHE = { ts = 0, raw = "", debug_active = false }

local function clamp(v, lo, hi)
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end

local function scale_for(layout, w, h)
  if layout then
    local mode = layout.scale_mode
    if mode == "manual" then
      return tonumber(layout.scale) or 1.0
    end
  end
  local bw = (layout and layout.base_width) or 3840
  local bh = (layout and layout.base_height) or 2160
  return math.min(w / bw, h / bh)
end

local function px(v, s)
  return (tonumber(v) or 0) * s
end

local function resolve_rect(base_x, base_y, cfg, s, parent)
  local x = cfg.x or 0
  local y = cfg.y or 0
  local w = cfg.width or 0
  local h = cfg.height or 0

  if parent then
    local inset_left = tonumber(cfg.inset_left)
    local inset_right = tonumber(cfg.inset_right)
    local inset_top = tonumber(cfg.inset_top)
    local inset_bottom = tonumber(cfg.inset_bottom)

    if inset_left ~= nil then x = parent.x + inset_left end
    if inset_top ~= nil then y = parent.y + inset_top end

    if inset_left ~= nil and inset_right ~= nil then
      w = parent.width - inset_left - inset_right
    elseif inset_right ~= nil and tonumber(cfg.width) ~= nil then
      x = parent.x + parent.width - inset_right - w
    elseif cfg.center_x then
      x = parent.x + ((parent.width - w) / 2)
    end

    if inset_top ~= nil and inset_bottom ~= nil then
      h = parent.height - inset_top - inset_bottom
    elseif inset_bottom ~= nil and tonumber(cfg.height) ~= nil then
      y = parent.y + parent.height - inset_bottom - h
    elseif cfg.center_y then
      y = parent.y + ((parent.height - h) / 2)
    end
  end

  return base_x + px(x, s), base_y + px(y, s), px(w, s), px(h, s)
end

local function trim(v)
  return (tostring(v or ""):match("^%s*(.-)%s*$")) or ""
end

local function normalize_metar(s)
  if not s then return "" end
  s = s:gsub("[\r\n]+", " ")
  s = s:gsub("%s+", " ")
  s = s:gsub("^%s+", ""):gsub("%s+$", "")
  return s
end

local function get_file_mtime(path)
  local cmd = string.format("stat -c %%Y %q 2>/dev/null", path)
  local p = io.popen(cmd, "r")
  if not p then return nil end
  local out = p:read("*a") or ""
  p:close()
  return tonumber(out:match("(%d+)"))
end

local function extract_ob_line(raw)
  if not raw or raw == "" then return "" end
  for line in raw:gmatch("[^\r\n]+") do
    local ob = line:match("^ob:%s*(.+)$")
    if ob and ob ~= "" then
      return normalize_metar(ob)
    end
  end
  return ""
end

local function station_id(theme)
  local sm = ((theme.data or {}).station_model or {})
  local aviation = ((theme.data or {}).metar_taf or {})
  return trim(sm.station or ((aviation.metar or {}).station) or ((aviation.taf or {}).station) or "KMEM")
end

local function fetch_metar(theme)
  local sm = ((theme.data or {}).station_model or {})
  local aviation = ((theme.data or {}).metar_taf or {})
  local ttl = tonumber(sm.cache_ttl) or 60
  local now = os.time()
  local debug_metar = trim(sm.debug_metar or "")
  if debug_metar ~= "" then
    METAR_CACHE.debug_active = true
    local ob = extract_ob_line(debug_metar)
    if ob == "" then ob = normalize_metar(debug_metar) end
    return ob
  end
  if METAR_CACHE.debug_active then
    METAR_CACHE.raw = ""
    METAR_CACHE.ts = 0
    METAR_CACHE.debug_active = false
  end
  if METAR_CACHE.raw ~= "" and (now - METAR_CACHE.ts) < ttl then
    return METAR_CACHE.raw
  end

  local station = station_id(theme)
  local wrap_col = tonumber(sm.wrap_col) or tonumber((aviation.metar or {}).wrap_col) or 240
  local cache_path = trim(sm.cache_path or "")
  if cache_path == "" then
    cache_path = CACHE_DIR .. "/metar_" .. station .. "_raw.txt"
  elseif cache_path:find("%%s") then
    cache_path = string.format(cache_path, station)
  end

  local cache_mtime = get_file_mtime(cache_path)
  if cache_mtime and (now - cache_mtime) < ttl then
    local raw_cache = read_file(cache_path)
    local ob = extract_ob_line(raw_cache)
    if ob ~= "" then
      METAR_CACHE.raw = ob
      METAR_CACHE.ts = now
      return ob
    end
  end

  local cmd = string.format("%q %q %d", SUITE_DIR .. "/scripts/metar_ob.sh", station, wrap_col)
  local p = io.popen(cmd, "r")
  if not p then return METAR_CACHE.raw or "" end
  local raw = p:read("*a") or ""
  p:close()
  raw = normalize_metar(raw)
  if raw == "" and cache_mtime then
    raw = extract_ob_line(read_file(cache_path))
  end
  if raw ~= "" then
    METAR_CACHE.raw = raw
    METAR_CACHE.ts = now
  end
  return METAR_CACHE.raw
end

local function split_rmk(tokens)
  local main, rmk = {}, {}
  local in_rmk = false
  for _, tok in ipairs(tokens) do
    if tok == "RMK" then
      in_rmk = true
    elseif in_rmk then
      rmk[#rmk + 1] = tok
    else
      main[#main + 1] = tok
    end
  end
  return main, rmk
end

local function parse_altimeter(tokens)
  for _, tok in ipairs(tokens) do
    local a = tok:match("^A(%d%d%d%d)$")
    if a then
      return tonumber(a) / 100.0, nil
    end
    local q = tok:match("^Q(%d%d%d%d)$")
    if q then
      return nil, tonumber(q)
    end
  end
  return nil, nil
end

local function parse_rmk(tokens)
  local rmk = { slp = nil }
  for _, tok in ipairs(tokens) do
    local slp = tok:match("^SLP(%d%d%d)$")
    if slp then rmk.slp = slp end
  end
  return rmk
end

local function slp_code_from_hpa(hpa)
  if not hpa then return nil end
  local tenths = math.floor(hpa * 10 + 0.5)
  return string.format("%03d", tenths % 1000)
end

local function inhg_to_hpa(inhg)
  if not inhg then return nil end
  return inhg * 33.8639
end

local function slp_hpa_from_code(code)
  if not code then return nil end
  local n = tonumber(code)
  if not n then return nil end
  if n >= 500 then
    return 900 + (n / 10.0)
  end
  return 1000 + (n / 10.0)
end

local function parse_metar_pressure(raw)
  local out = {
    altimeter_inhg = nil,
    altimeter_hpa = nil,
    slp_code = nil,
  }
  raw = normalize_metar(raw)
  if raw == "" then return out end
  local tokens = {}
  for tok in raw:gmatch("%S+") do
    tokens[#tokens + 1] = tok
  end
  local main, rmk = split_rmk(tokens)
  out.altimeter_inhg, out.altimeter_hpa = parse_altimeter(main)
  out.slp_code = parse_rmk(rmk).slp
  if not out.slp_code then
    if out.altimeter_hpa then
      out.slp_code = slp_code_from_hpa(out.altimeter_hpa)
    elseif out.altimeter_inhg then
      out.slp_code = slp_code_from_hpa(inhg_to_hpa(out.altimeter_inhg))
    end
  end
  return out
end

local function station_pressure_values(theme)
  local data = parse_metar_pressure(fetch_metar(theme))
  local hpa_val = slp_hpa_from_code(data.slp_code) or data.altimeter_hpa
  local inhg_val = hpa_val and (hpa_val / 33.8639) or data.altimeter_inhg
  if inhg_val and not hpa_val then
    hpa_val = inhg_val * 33.8639
  end
  return {
    station_model_slp_code = tonumber(data.slp_code or ""),
    station_model_slp_hpa = hpa_val,
    station_model_slp_inhg = inhg_val,
    station_model_slp_inhg_compact = inhg_val and math.floor((inhg_val * 100.0) + 0.5) or nil,
  }
end

local function special_channel_value(kind, special_values)
  if kind == "" or not special_values then return nil end
  return special_values[kind]
end

local function aqi_band_from_owm(owm_aqi)
  local n = tonumber(owm_aqi)
  if not n then return nil end
  local map = { [1] = 50, [2] = 100, [3] = 150, [4] = 200, [5] = 300 }
  return map[n] or n
end

local function aqi_band_from_epa(aqi)
  local n = tonumber(aqi)
  if not n then return nil end
  if n >= 301 then return 500 end
  if n >= 201 then return 300 end
  if n >= 151 then return 200 end
  if n >= 101 then return 150 end
  if n >= 51 then return 100 end
  return 50
end

local function air_quality_cache_path(theme)
  local cfg = ((theme.data or {}).environmental_meters or {})
  local path = trim(cfg.air_cache_json or "")
  if path ~= "" then return path end
  return AIR_CACHE_DIR .. "/owm_air.json"
end

local function aqi_meter_values(theme)
  local data = air_quality.read_cache(air_quality_cache_path(theme))
  local owm_raw = tonumber(data.aqi)
  local owm_band = aqi_band_from_owm(owm_raw)
  local airnow_raw = tonumber(data.airnow_aqi)
  local airnow_ts = tonumber(data.airnow_aqi_ts)
  local use_airnow = false
  if airnow_raw ~= nil and airnow_ts ~= nil then
    local age = os.time() - airnow_ts
    if age < 0 then age = 0 end
    use_airnow = age <= 3600
  end
  local primary_display = use_airnow and airnow_raw or owm_band
  local primary_band = use_airnow and aqi_band_from_epa(airnow_raw) or owm_band
  return {
    aqi_primary_display = primary_display,
    aqi_primary_band = primary_band,
    aqi_owm_raw = owm_raw,
    aqi_owm_band = owm_band,
    aqi_airnow_raw = airnow_raw,
    aqi_airnow_active = use_airnow and airnow_raw ~= nil,
  }
end

local AIR_VALUE_KINDS = {
  pm25 = true,
  pm1 = true,
  pm10 = true,
  o3 = true,
  no2 = true,
  so2 = true,
  co = true,
  nh3 = true,
}

local function air_quality_sources(theme)
  local data = air_quality.read_cache(air_quality_cache_path(theme))
  local selected = data.airnow_selected or {}
  local airnow_aqi = tonumber(data.airnow_aqi)
  local airnow_aqi_ts = tonumber(data.airnow_aqi_ts)
  local aqi_active = false
  if airnow_aqi ~= nil and airnow_aqi_ts ~= nil then
    local age = os.time() - airnow_aqi_ts
    if age < 0 then age = 0 end
    aqi_active = age <= 3600
  end
  return {
    aqi_airnow_active = aqi_active,
    owm_only = false,
    pm2_5 = selected.pm2_5 == true,
    pm10 = selected.pm10 == true,
    o3 = selected.o3 == true,
    no2 = selected.no2 == true,
    so2 = selected.so2 == true,
    co = selected.co == true,
    nh3 = selected.nh3 == true,
  }
end

local function air_quality_meter_values(theme)
  local data = air_quality.read_cache(air_quality_cache_path(theme))
  return {
    pm25 = tonumber(data.pm25),
    pm1 = tonumber(data.pm1),
    pm10 = tonumber(data.pm10 or data.pm1),
    o3 = tonumber(data.o3),
    no2 = tonumber(data.no2),
    so2 = tonumber(data.so2),
    co = tonumber(data.co),
    nh3 = tonumber(data.nh3),
  }
end

local BIOME_VALUE_KINDS = {
  flora_tree = true,
  flora_grass = true,
  spore_weed = true,
  spore_mold = true,
  solar_uv = true,
  solar_vi = true,
  solar_ir = true,
  solar_cl = true,
  solar_rad = true,
}

local function biome_meter_values(theme)
  local cfg = ((theme.data or {}).environmental_meters or {})
  local narrow = cfg.narrow or {}
  local single = cfg.single or {}
  local biome_cfg = cfg.biome or {}
  local values = biome_data.read_values({
    pollen_file = biome_cfg.pollen_file,
  }, {
    solar = {
      values = ((single.solar or {}).values) or {},
    },
    pair1 = {
      values = {
        tonumber((((narrow.flora or {}).left or {}).value)),
        tonumber((((narrow.flora or {}).right or {}).value)),
      },
    },
    pair2 = {
      values = {
        tonumber((((narrow.spore or {}).left or {}).value)),
        tonumber((((narrow.spore or {}).right or {}).value)),
      },
    },
  })

  local solar = values.solar or {}
  local flora = values.pair1 or {}
  local spore = values.pair2 or {}
  return {
    flora_tree = tonumber(flora[1]),
    flora_grass = tonumber(flora[2]),
    spore_weed = tonumber(spore[1]),
    spore_mold = tonumber(spore[2]),
    solar_uv = tonumber(solar[1]),
    solar_vi = tonumber(solar[2]),
    solar_ir = tonumber(solar[3]),
    solar_cl = tonumber(solar[4]),
    solar_rad = tonumber(solar[5]),
  }
end

local function radius_value(theme, value, fallback)
  if type(value) == "number" then return value end
  if type(value) == "string" then
    local tokens = theme.tokens or {}
    return tonumber(tokens[value]) or fallback or 0
  end
  return fallback or 0
end

local function resolve_font(theme, font_value, fallback)
  if type(font_value) == "string" then
    return (theme.fonts and theme.fonts[font_value]) or font_value or fallback
  end
  return fallback
end

local function read_json_field(path, jq_path)
  if not (path and file_exists(path)) then return nil end
  local cmd = string.format([[jq -r '%s // empty' %q 2>/dev/null]], jq_path, path)
  local p = io.popen(cmd, "r")
  if not p then return nil end
  local out = trim(p:read("*a") or "")
  p:close()
  if out == "" then return nil end
  return out
end

local function fmt_value(v, pattern, fallback)
  local n = tonumber(v or "")
  if not n then return fallback or "" end
  if pattern and pattern ~= "" then
    return string.format(pattern, n)
  end
  return tostring(n)
end

local function draw_fill_rect(cr, x, y, w, h, fill, alpha)
  cairo_save(cr)
  cairo_rectangle(cr, x, y, w, h)
  cairo_set_source_rgba(cr, fill[1], fill[2], fill[3], alpha or 1.0)
  cairo_fill(cr)
  cairo_restore(cr)
end

local function resolve_color(theme, value, fallback)
  if type(value) == "table" then return value end
  if type(value) == "string" then
    local roles = theme.lcars_roles or {}
    return roles[value] or fallback
  end
  return fallback
end

local function draw_stroked_bar(cr, x, y, w, h, line_w, col, alpha, side)
  cairo_save(cr)
  cairo_set_source_rgba(cr, col[1], col[2], col[3], alpha or 1.0)
  cairo_set_line_width(cr, line_w)
  if side == "right" then
    cairo_move_to(cr, x + w, y)
    cairo_line_to(cr, x, y)
    cairo_line_to(cr, x, y + h)
    cairo_line_to(cr, x + w, y + h)
  else
    cairo_move_to(cr, x, y)
    cairo_line_to(cr, x + w, y)
    cairo_line_to(cr, x + w, y + h)
    cairo_line_to(cr, x, y + h)
  end
  cairo_stroke(cr)
  cairo_restore(cr)
end

local function weather_current_path(theme)
  local weather = ((theme.data or {}).weather or {})
  local cache = weather.cache or {}
  local current_json = trim(cache.current_json or "")
  if current_json == "" then
    current_json = WEATHER_CACHE_DIR .. "/owm_current.json"
  end
  return current_json
end

local function merged_style(base, override)
  local out = {}
  if type(base) == "table" then
    for k, v in pairs(base) do
      out[k] = v
    end
  end
  if type(override) == "table" then
    for k, v in pairs(override) do
      out[k] = v
    end
  end
  return out
end

local function merged_meter_cfg(base, extra)
  local out = {}
  if type(base) == "table" then
    for k, v in pairs(base) do
      out[k] = v
    end
  end
  if type(extra) == "table" then
    for k, v in pairs(extra) do
      out[k] = v
    end
  end
  return out
end

local function env_regions(theme, s, w, h)
  local lcars = theme.lcars or {}
  local env = lcars.environmental or {}
  local core = lcars.core or {}
  local ops = lcars.operations or {}

  local cx = w / 2
  local cy = h / 2
  local total_w = px(lcars.overall_width or 2840, s)
  local gap = px(lcars.gap or 32, s)
  local ops_w = px(ops.width or 912, s)
  local core_w = px(core.width or 472, s)
  local left_x = cx - (total_w / 2)
  local core_x = left_x + ops_w + gap
  local env_x = core_x + core_w + gap
  local env_y = cy - (px(env.height or 1280, s) / 2)

  local shell_void = env.shell_void or {}
  local shell_void_x, shell_void_y = resolve_rect(env_x, env_y, shell_void, s, { x = 0, y = 0, width = env.width, height = env.height })
  local shell_parent = {
    x = (shell_void_x - env_x) / s,
    y = (shell_void_y - env_y) / s,
    width = shell_void.width or 0,
    height = shell_void.height or 0,
  }

  local main_frame = env.main_frame or {}
  local frame_x, frame_y, frame_w, frame_h = resolve_rect(env_x, env_y, main_frame, s, shell_parent)
  local frame_parent = {
    x = (frame_x - env_x) / s,
    y = (frame_y - env_y) / s,
    width = main_frame.width or 0,
    height = main_frame.height or 0,
  }

  local field = main_frame.void or {}
  local field_x, field_y, field_w, field_h = resolve_rect(env_x, env_y, field, s, frame_parent)

  local left_gap = env.left_edge_gap or {}
  local gap_x = env_x + px(left_gap.offset_x or 0, s)
  local gap_w = (frame_x - env_x) + px(left_gap.width_adjust or 0, s)
  local gap_h = px((left_gap.height or 0) + (left_gap.height_adjust or 0), s)
  local mid_y = env_y + (px(env.height or 1264, s) / 2)
  local gap_y = (mid_y - (gap_h / 2)) + px(left_gap.offset_y or 0, s)

  local left_segments = env.left_segments or {}
  local right_segments = env.right_segments or {}
  local weather_segments = env.weather_segments or {}
  local top_box = left_segments.top_box or {}
  local top_box_x = frame_x + px(top_box.offset_x or 0, s)
  local top_box_w = (field_x - frame_x) + px(top_box.width_adjust or 0, s)
  local top_box_h = px(top_box.height or 96, s)
  local top_box_y = gap_y - top_box_h + px(top_box.offset_y or 0, s)

  local upper_void = left_segments.upper_void or {}
  local upper_x = top_box_x + px(upper_void.offset_x or 0, s)
  local upper_w = top_box_w + px(upper_void.width_adjust or 0, s)
  local upper_h = px(upper_void.height or 236, s)
  local upper_y = top_box_y - px(upper_void.gap_y or 45, s) - upper_h + px(upper_void.offset_y or 0, s)

  local left_bar = env.left_conduit_bar or {}
  local left_bar_x = frame_x + px(left_bar.offset_x or 0, s)
  local left_bar_w = (field_x - frame_x) + px(left_bar.width_adjust or 0, s)
  local left_bar_h = px(left_bar.height or 240, s)
  local left_bar_y = (mid_y - (left_bar_h / 2)) + px(left_bar.offset_y or 0, s)

  local lower_void = left_segments.lower_void or {}
  local lower_x = left_bar_x + px(lower_void.offset_x or 0, s)
  local lower_w = left_bar_w + px(lower_void.width_adjust or 0, s)
  local lower_h = px(lower_void.height or 236, s)
  local lower_y = left_bar_y + left_bar_h + px(lower_void.gap_y or 8, s) + px(lower_void.offset_y or 0, s)

  local middle_void = right_segments.middle_void or {}
  local middle_x = field_x + field_w + px(middle_void.offset_x or 0, s)
  local middle_w = (frame_x + frame_w) - (field_x + field_w) + px(middle_void.width_adjust or 0, s)
  local middle_h = px(middle_void.height or 236, s)
  local middle_y = (mid_y - (middle_h / 2)) + px(middle_void.offset_y or 0, s)

  local metar_box = right_segments.metar_box or {}
  local metar_y = frame_y + px(metar_box.gap_y or 0, s) + px(metar_box.offset_y or 0, s)

  local weather_left_bar = weather_segments.left_bar or {}
  local wx_left_x = field_x + px(weather_left_bar.gap_x or 8, s) + px(weather_left_bar.offset_x or 0, s)
  local wx_left_y = metar_y + px(weather_left_bar.offset_y or 0, s)
  local wx_left_w = px(weather_left_bar.width or 36, s)
  local wx_left_h = px(weather_left_bar.height or 320, s)

  local middle_segments = env.middle_segments or {}
  local station_model_bar = middle_segments.station_model_bar or {}
  local station_bar_w = px(station_model_bar.width or 688, s)
  local station_bar_h = px(station_model_bar.height or 18, s)
  local station_bar_x = (frame_x + frame_w) - station_bar_w + px(station_model_bar.offset_x or 0, s)
  local station_bar_y = middle_y + px(station_model_bar.offset_y or 0, s)
  local station_void = station_model_bar.right_void or {}
  local station_void_h = px(station_void.height or 34, s)
  local station_void_y = station_bar_y + ((station_bar_h - station_void_h) / 2) + px(station_void.offset_y or 0, s)

  local slp_bar = middle_segments.slp_bar or {}
  local slp_bar_h = px(slp_bar.height or 18, s)
  local slp_center_y = middle_y + (middle_h / 2)
  local station_center_y = station_bar_y + (station_bar_h / 2)
  local slp_mid_center_y = slp_center_y + (slp_center_y - station_center_y)
  local slp_bar_y = (slp_mid_center_y - (slp_bar_h / 2)) + px(slp_bar.offset_y or 0, s)
  local slp_void = slp_bar.right_void or {}
  local slp_void_h = px(slp_void.height or 34, s)
  local slp_void_y = slp_bar_y + ((slp_bar_h - slp_void_h) / 2) + px(slp_void.offset_y or 0, s)

  local lower_rect = middle_segments.lower_rect or {}
  local lower_rect_w = px(lower_rect.width or 536, s)
  local lower_rect_h = px(lower_rect.height or 52, s)
  local lower_rect_x = middle_x - px(lower_rect.gap_x or 8, s) - lower_rect_w + px(lower_rect.offset_x or 0, s)
  local lower_rect_y = slp_void_y + slp_void_h + px(lower_rect.offset_y or 0, s)

  local lower_rect_left = middle_segments.lower_rect_left or {}
  local atmos_x = wx_left_x + wx_left_w + px(lower_rect_left.gap_left or 8, s) + px(lower_rect_left.offset_x or 0, s)
  local atmos_y = lower_rect_y + px(lower_rect_left.offset_y or 0, s)
  local atmos_w = lower_rect_x - px(lower_rect_left.gap_right or 8, s) - atmos_x + px(lower_rect_left.width_adjust or 0, s)
  local atmos_h = px(lower_rect_left.height or (lower_rect_h / s), s)

  return {
    left_upper_void = { x = upper_x, y = upper_y, w = upper_w, h = upper_h },
    left_lower_void = { x = lower_x, y = lower_y, w = lower_w, h = lower_h },
    right_middle_void = { x = middle_x, y = middle_y, w = middle_w, h = middle_h },
    atmos_array_left = { x = atmos_x, y = lower_y, w = atmos_w, h = lower_h },
    biome_array_right = { x = lower_rect_x, y = lower_y, w = lower_rect_w, h = lower_h },
  }
end

local function draw_ticks_split(cr, cx, y1, y2, tick_len, tick_w, tick_gap, tick_inset, left_col, right_col, alpha)
  local half = tick_len / 2
  local yv = y1
  while yv <= y2 do
    cairo_save(cr)
    cairo_set_source_rgba(cr, left_col[1], left_col[2], left_col[3], alpha or 1.0)
    cairo_set_line_width(cr, tick_w)
    cairo_move_to(cr, cx - half, yv)
    cairo_line_to(cr, cx - tick_inset, yv)
    cairo_stroke(cr)
    cairo_restore(cr)

    cairo_save(cr)
    cairo_set_source_rgba(cr, right_col[1], right_col[2], right_col[3], alpha or 1.0)
    cairo_set_line_width(cr, tick_w)
    cairo_move_to(cr, cx + tick_inset, yv)
    cairo_line_to(cr, cx + half, yv)
    cairo_stroke(cr)
    cairo_restore(cr)

    yv = yv + tick_w + tick_gap
  end
end

local function draw_triangle(cr, bx, cy, tri_w, tri_h, dir, col, alpha)
  cairo_save(cr)
  cairo_set_source_rgba(cr, col[1], col[2], col[3], alpha or 1.0)
  if dir == "left" then
    cairo_move_to(cr, bx - tri_w, cy)
    cairo_line_to(cr, bx, cy - (tri_h / 2))
    cairo_line_to(cr, bx, cy + (tri_h / 2))
  else
    cairo_move_to(cr, bx + tri_w, cy)
    cairo_line_to(cr, bx, cy - (tri_h / 2))
    cairo_line_to(cr, bx, cy + (tri_h / 2))
  end
  cairo_close_path(cr)
  cairo_fill(cr)
  cairo_restore(cr)
end

local function wide_meter_geometry(rect, y_rect, meter_cfg, style, scale)
  if not rect then return nil end
  y_rect = y_rect or rect

  local bar_w = px(style.bar_width or 40, scale)
  local bar_gap = px(style.bar_gap or 18, scale)
  local header_box_h = px(style.header_box_height or 23, scale)
  local header_box_gap_y = px(style.header_box_gap_y or 1, scale)
  local bar_h = px(style.bar_height or 170, scale)
  local label_box_h = px(style.label_box_height or 23, scale)
  local label_box_gap_y = px(style.label_box_gap_y or 1, scale)
  local bars_block_w = (bar_w * 2) + bar_gap
  local group_w = px(style.group_width or (bars_block_w / scale), scale)
  local group_h = header_box_h + header_box_gap_y + bar_h + label_box_gap_y + label_box_h
  local group_x = rect.x + ((rect.w - group_w) / 2) + px(meter_cfg.offset_x or 0, scale)
  local group_y = y_rect.y + ((y_rect.h - group_h) / 2) + px(meter_cfg.offset_y or 0, scale)
  local header_box_x = group_x
  local header_box_y = group_y
  local header_y = header_box_y + (header_box_h / 2) + px(style.header_offset_y or 0, scale)

  return {
    group_x = group_x,
    group_y = group_y,
    group_w = group_w,
    header_box_x = header_box_x,
    header_box_y = header_box_y,
    header_box_h = header_box_h,
    header_y = header_y,
  }
end

local function draw_single_group(cr, theme, rect, y_rect, group_cfg, style, scale)
  if group_cfg.enabled == false or not rect then return end
  y_rect = y_rect or rect

  local roles = theme.lcars_roles or {}
  local header_font = resolve_font(theme, style.header_font or "title_b", "Sans")
  local label_font = resolve_font(theme, style.label_font or "title_b", header_font)
  local header_col = roles[style.header_role or "chassis_light"] or roles.chassis_light
  local header_box_col = roles[style.header_box_role or "bg_void"] or roles.bg_void
  local label_col = roles[style.label_role or "tone0"] or roles.tone0
  local tick_col = roles[style.tick_role or "chassis_light"] or roles.chassis_light
  local tri_col = roles[style.triangle_role or "tone1"] or roles.tone1

  local count = math.max(1, math.floor(tonumber(group_cfg.count) or #(group_cfg.items or {})))
  local cell_w = px(style.cell_width or 54, scale)
  local cell_gap = px(style.cell_gap or 1, scale)
  local meter_h = px(style.meter_height or 170, scale)
  local meter_gap_y = px(style.meter_gap_y or 4, scale)
  local stroke_w = px(style.stroke_width or 4, scale)
  local tick_len = px(style.tick_length or 6, scale)
  local tick_w = px(style.tick_width or 2, scale)
  local tick_gap = px(style.tick_gap or 4, scale)
  local tick_h = px(style.tick_height or 140, scale)
  local tri_w = px(style.triangle_w or 10, scale)
  local tri_h = px(style.triangle_h or 10, scale)
  local tri_inset = px(style.triangle_inset or 10, scale)
  local tri_oy = px(style.triangle_offset_y or 0, scale)
  local box_h = px(style.box_height or 23, scale)
  local box_gap_y = px(style.box_gap_y or 4, scale)
  local marker_enabled = style.source_marker_enabled == true
  local marker_size = px(style.source_marker_size or 6, scale)
  local marker_ox = px(style.source_marker_offset_x or 0, scale)
  local marker_oy = px(style.source_marker_offset_y or -10, scale)
  local marker_alpha = tonumber(style.source_marker_alpha) or 1.0
  local marker_airnow_col = resolve_color(theme, style.source_marker_airnow_color or "bg_void", roles.bg_void or tick_col)
  local marker_fallback_col = resolve_color(theme, style.source_marker_fallback_color or "chassis_light", roles.chassis_light or tick_col)
  local source_flags = marker_enabled and air_quality_sources(theme) or nil
  local special_values = nil
  for _, item in ipairs(group_cfg.items or {}) do
    if AIR_VALUE_KINDS[trim(item.kind or "")] then
      special_values = air_quality_meter_values(theme)
      break
    elseif BIOME_VALUE_KINDS[trim(item.kind or "")] then
      special_values = biome_meter_values(theme)
      break
    end
  end

  local total_w = (cell_w * count) + (cell_gap * (count - 1))
  local total_h = box_h + meter_gap_y + meter_h + box_gap_y + box_h
  local group_x = rect.x + ((rect.w - total_w) / 2) + px(group_cfg.offset_x or 0, scale)
  local group_y = y_rect.y + ((y_rect.h - total_h) / 2) + px(group_cfg.offset_y or 0, scale)

  draw_fill_rect(cr, group_x, group_y, total_w, box_h, header_box_col, tonumber(style.header_box_alpha) or 1.0)
  draw_text_center_mid(
    cr,
    group_x + (total_w / 2),
    group_y + (box_h / 2),
    tostring(group_cfg.header_text or ""),
    header_font,
    tonumber(style.header_size) or 12,
    header_col,
    tonumber(style.header_alpha) or 1.0
  )

  local line_top_y = group_y + box_h + meter_gap_y
  local line_bottom_y = line_top_y + meter_h
  local tick_top = line_top_y + ((meter_h - tick_h) / 2) + (tri_h / 2) + tri_oy
  local tick_bottom = tick_top + tick_h - tri_h
  local items = group_cfg.items or {}
  local box_roles = style.box_roles or {}
  local stroke_roles = style.stroke_roles or {}

  for i = 1, count do
    local cell_x = group_x + ((i - 1) * (cell_w + cell_gap))
    local box_y = line_bottom_y + box_gap_y
    local item = items[i] or {}
    local box_role = roles[box_roles[i] or style.label_box_role or "chassis_light"] or roles.chassis_light
    local stroke_role = roles[stroke_roles[i] or style.bar_role or "chassis_light"] or roles.chassis_light

    draw_fill_rect(cr, cell_x, box_y, cell_w, box_h, box_role, tonumber(style.label_box_alpha) or 1.0)

    cairo_save(cr)
    cairo_set_source_rgba(cr, stroke_role[1], stroke_role[2], stroke_role[3], tonumber(style.bar_alpha) or 1.0)
    cairo_set_line_width(cr, stroke_w)
    cairo_move_to(cr, cell_x, line_top_y)
    cairo_line_to(cr, cell_x + cell_w, line_top_y)
    cairo_move_to(cr, cell_x, line_bottom_y)
    cairo_line_to(cr, cell_x + cell_w, line_bottom_y)
    cairo_stroke(cr)
    cairo_restore(cr)

    local tick_cx = cell_x + (cell_w / 2)
    local yv = tick_top
    while yv <= tick_bottom do
      cairo_save(cr)
      cairo_set_source_rgba(cr, tick_col[1], tick_col[2], tick_col[3], tonumber(style.tick_alpha) or 1.0)
      cairo_set_line_width(cr, tick_w)
      cairo_move_to(cr, tick_cx - (tick_len / 2), yv)
      cairo_line_to(cr, tick_cx + (tick_len / 2), yv)
      cairo_stroke(cr)
      cairo_restore(cr)
      yv = yv + tick_w + tick_gap
    end

    if style.triangle_enabled ~= false then
      local kind = trim(item.kind or "")
      local source = trim(item.source or "")
      local raw = nil
      if kind ~= "" then
        raw = special_channel_value(kind, special_values)
      elseif source ~= "" then
        raw = read_json_field(weather_current_path(theme), source)
      end
      local val = tonumber(raw or "")
      local min_v = tonumber(item.position_min) or tonumber(item.min) or 0
      local max_v = tonumber(item.position_max) or tonumber(item.max) or 100
      local tri_cy = line_bottom_y - ((line_bottom_y - line_top_y) / 2)
      if val and max_v > min_v then
        local pct = clamp((val - min_v) / (max_v - min_v), 0, 1)
        tri_cy = tick_bottom - ((tick_bottom - tick_top) * pct)
      end
      local tri_base_x = tick_cx - tri_inset
      draw_triangle(cr, tri_base_x - tri_w, tri_cy, tri_w, tri_h, "right", tri_col, tonumber(style.triangle_alpha) or 1.0)
    end

    draw_text_center_mid(
      cr,
      cell_x + (cell_w / 2),
      box_y + (box_h / 2),
      tostring(item.label or ""),
      label_font,
      tonumber(style.label_size) or 12,
      label_col,
      tonumber(style.label_alpha) or 1.0
    )

    if marker_enabled and marker_size > 0 then
      local sk = trim(item.source_kind or "")
      local use_airnow = (sk ~= "" and source_flags and source_flags[sk] == true)
      local marker_col = use_airnow and marker_airnow_col or marker_fallback_col
      draw_fill_rect(cr, tick_cx - (marker_size / 2) + marker_ox, tick_top + marker_oy - (marker_size / 2), marker_size, marker_size, marker_col, marker_alpha)
    end
  end
end

local function draw_wide_meter(cr, theme, rect, y_rect, meter_cfg, style, current_json, scale)
  if meter_cfg.enabled == false or not rect then return end
  y_rect = y_rect or rect

  local roles = theme.lcars_roles or {}
  local bar_col = roles[style.bar_role or "chassis_light"] or roles.chassis_light
  local bar_left_col = roles[style.bar_left_role or style.bar_role or "chassis_light"] or bar_col
  local bar_right_col = roles[style.bar_right_role or style.bar_role or "chassis_light"] or bar_col
  local tick_col = roles[style.tick_role or "chassis_light"] or roles.chassis_light
  local tick_left_col = roles[style.tick_left_role or style.tick_role or "chassis_light"] or tick_col
  local tick_right_col = roles[style.tick_right_role or style.tick_role or "chassis_light"] or tick_col
  local tri_col = roles[style.triangle_role or "tone1"] or roles.tone1
  local header_col = roles[style.header_role or "chassis_light"] or roles.chassis_light
  local header_box_col = roles[style.header_box_role or "bg_void"] or roles.bg_void
  local value_col = roles[style.value_role or "tone0"] or roles.tone0
  local label_col = roles[style.label_role or "chassis_light"] or roles.chassis_light
  local label_box_col = roles[style.label_box_role or "bg_void"] or roles.bg_void
  local label_box_left_col = roles[style.label_box_left_role or style.label_box_role or "bg_void"] or label_box_col
  local label_box_right_col = roles[style.label_box_right_role or style.label_box_role or "bg_void"] or label_box_col

  local header_font = resolve_font(theme, style.header_font, "Sans")
  local value_font = resolve_font(theme, style.value_font, header_font)
  local label_font = resolve_font(theme, style.label_font, header_font)

  local bar_w = px(style.bar_width or 40, scale)
  local bar_h = px(style.bar_height or 170, scale)
  local bar_gap = px(style.bar_gap or 18, scale)
  local bar_stroke = px(style.bar_stroke or 1, scale)
  local tick_len = px(style.tick_length or 6, scale)
  local tick_w = px(style.tick_width or 1, scale)
  local tick_gap = px(style.tick_gap or 2, scale)
  local tick_h = px(style.tick_height or 144, scale)
  local tick_inset = px(style.tick_inset or 0, scale)
  local tri_w = px(style.triangle_w or 10, scale)
  local tri_h = px(style.triangle_h or 12, scale)
  local tri_inset = px(style.triangle_inset or -4, scale)
  local tri_oy = px(style.triangle_offset_y or 0, scale)
  local value_dx = px(style.value_offset_x or 10, scale)
  local value_dy = px(style.value_offset_y or 4, scale)
  local label_gap = px(style.label_gap or 14, scale)
  local header_box_h = px(style.header_box_height or 23, scale)
  local header_box_gap_y = px(style.header_box_gap_y or 1, scale)
  local label_box_h = px(style.label_box_height or 23, scale)
  local label_box_gap_y = px(style.label_box_gap_y or 1, scale)
  local label_box_split_gap = px(style.label_box_split_gap or 1, scale)
  local marker_enabled = style.source_marker_enabled == true
  local marker_size = px(style.source_marker_size or 6, scale)
  local marker_ox = px(style.source_marker_offset_x or 0, scale)
  local marker_oy = px(style.source_marker_offset_y or -10, scale)
  local marker_alpha = tonumber(style.source_marker_alpha) or 1.0
  local marker_airnow_col = resolve_color(theme, style.source_marker_airnow_color or "bg_void", roles.bg_void or tick_col)
  local marker_fallback_col = resolve_color(theme, style.source_marker_fallback_color or "chassis_light", roles.chassis_light or tick_col)
  local source_flags = marker_enabled and air_quality_sources(theme) or nil

  local bars_block_w = (bar_w * 2) + bar_gap
  local geom = wide_meter_geometry(rect, y_rect, meter_cfg, style, scale)
  local group_w = geom.group_w
  local header_size = tonumber(style.header_size) or 12
  local label_size = tonumber(style.label_size) or 12
  local value_size = tonumber(meter_cfg.value_size) or tonumber(style.value_size) or 16

  local group_x = geom.group_x
  local group_y = geom.group_y
  local header_box_x = geom.header_box_x
  local header_box_y = geom.header_box_y
  if style.header_box_enabled ~= false then
    draw_fill_rect(cr, header_box_x, header_box_y, group_w, header_box_h, header_box_col, tonumber(style.header_box_alpha) or 1.0)
  end

  local header_y = geom.header_y
  draw_text_center_mid(
    cr,
    header_box_x + (group_w / 2),
    header_y,
    tostring(meter_cfg.header_text or ""),
    header_font,
    header_size,
    header_col,
    tonumber(style.header_alpha) or 1.0
  )

  local bars_y = header_box_y + header_box_h + header_box_gap_y
  local bars_x = group_x + ((group_w - bars_block_w) / 2)
  local left_bar_x = bars_x
  local right_bar_x = group_x + bar_w + bar_gap
  right_bar_x = bars_x + bar_w + bar_gap

  draw_stroked_bar(cr, left_bar_x, bars_y, bar_w, bar_h, bar_stroke, bar_left_col, tonumber(style.bar_alpha) or 1.0, "left")
  draw_stroked_bar(cr, right_bar_x, bars_y, bar_w, bar_h, bar_stroke, bar_right_col, tonumber(style.bar_alpha) or 1.0, "right")

  local tick_start_y = bars_y + ((bar_h - tick_h) / 2)
  local tick_end_y = tick_start_y + tick_h
  local tick_cx = group_x + (group_w / 2)
  local center_band = meter_cfg.center_band or style.center_band or {}
  if center_band.enabled == true then
    local band_w = px(center_band.width or 8, scale)
    local band_x = tick_cx - (band_w / 2) + px(center_band.offset_x or 0, scale)
    local band_top = tick_start_y + px(center_band.inset_top or 0, scale)
    local band_bottom = tick_end_y - px(center_band.inset_bottom or 0, scale)
    local band_h = math.max(0, band_bottom - band_top)
    local band_alpha = tonumber(center_band.alpha) or 1.0
    local pos_min = tonumber(center_band.min)
      or tonumber(((meter_cfg.left or {}).position_min))
      or tonumber(((meter_cfg.right or {}).position_min))
      or tonumber(((meter_cfg.left or {}).min))
      or tonumber(((meter_cfg.right or {}).min))
      or 0
    local pos_max = tonumber(center_band.max)
      or tonumber(((meter_cfg.left or {}).position_max))
      or tonumber(((meter_cfg.right or {}).position_max))
      or tonumber(((meter_cfg.left or {}).max))
      or tonumber(((meter_cfg.right or {}).max))
      or 100
    if band_w > 0 and band_h > 0 and pos_max > pos_min then
      for _, seg in ipairs(center_band.segments or {}) do
        local seg_min = tonumber(seg.min)
        local seg_max = tonumber(seg.max)
        local seg_col = resolve_color(theme, seg.color or seg.role, tick_col)
        if seg_min and seg_max and seg_col then
          local top_v = math.min(pos_max, math.max(pos_min, seg_max))
          local bot_v = math.min(pos_max, math.max(pos_min, seg_min))
          if top_v >= bot_v then
            local y1 = band_bottom - (band_h * ((top_v - pos_min) / (pos_max - pos_min)))
            local y2 = band_bottom - (band_h * ((bot_v - pos_min) / (pos_max - pos_min)))
            local seg_h = math.max(0, y2 - y1)
            if seg_h > 0 then
              draw_fill_rect(cr, band_x, y1, band_w, seg_h, seg_col, tonumber(seg.alpha) or band_alpha)
            end
          end
        end
      end
    end
  end
  draw_ticks_split(cr, tick_cx, tick_start_y, tick_end_y, tick_len, tick_w, tick_gap, tick_inset, tick_left_col, tick_right_col, tonumber(style.tick_alpha) or 1.0)

  local label_box_y = bars_y + bar_h + label_box_gap_y
  local label_box_w = (group_w - label_box_split_gap) / 2
  local left_label_box_x = group_x
  local right_label_box_x = group_x + label_box_w + label_box_split_gap
  if style.label_box_enabled ~= false then
    draw_fill_rect(cr, left_label_box_x, label_box_y, label_box_w, label_box_h, label_box_left_col, tonumber(style.label_box_alpha) or 1.0)
    draw_fill_rect(cr, right_label_box_x, label_box_y, label_box_w, label_box_h, label_box_right_col, tonumber(style.label_box_alpha) or 1.0)
  end

  local function draw_channel(side, bar_x, bar_label, channel_cfg)
    local kind = trim(channel_cfg.kind or "")
    local source = trim(channel_cfg.source or "")
    local raw = nil
    local special_values = nil
    local pos_kind_name = trim(channel_cfg.position_kind or "")
    local needs_aqi = (kind:match("^aqi_") ~= nil) or (pos_kind_name:match("^aqi_") ~= nil)
    local needs_air = AIR_VALUE_KINDS[kind] or AIR_VALUE_KINDS[pos_kind_name]
    local needs_biome = BIOME_VALUE_KINDS[kind] or BIOME_VALUE_KINDS[pos_kind_name]
    if needs_aqi then
      special_values = aqi_meter_values(theme)
    elseif needs_air then
      special_values = air_quality_meter_values(theme)
    elseif needs_biome then
      special_values = biome_meter_values(theme)
    elseif kind ~= "" or trim(channel_cfg.position_kind or "") ~= "" then
      special_values = station_pressure_values(theme)
    end
    if kind ~= "" then
      raw = special_channel_value(kind, special_values)
    elseif source ~= "" then
      raw = read_json_field(current_json, source)
    end
    local val = tonumber(raw or "")
    local txt = fmt_value(raw, channel_cfg.format, channel_cfg.fallback_text or "---")

    local pos_kind = trim(channel_cfg.position_kind or "")
    local pos_val = val
    if pos_kind ~= "" then
      pos_val = tonumber(special_channel_value(pos_kind, special_values) or "")
    end

    local min_v = tonumber(channel_cfg.position_min) or tonumber(channel_cfg.min) or 0
    local max_v = tonumber(channel_cfg.position_max) or tonumber(channel_cfg.max) or 100
    local tri_half = tri_h / 2
    local tri_top = tick_start_y + tri_half + tri_oy
    local tri_bottom = tick_end_y - tri_half + tri_oy
    local span_px = math.max(0, tri_bottom - tri_top)
    local cy = (tri_top + tri_bottom) / 2
    if pos_val and max_v > min_v then
      local pct = clamp((pos_val - min_v) / (max_v - min_v), 0, 1)
      cy = tri_bottom - (span_px * pct)
    end

    if style.triangle_enabled ~= false then
      local bx
      local dir
      local channel_tri_col = tri_col
      local active_kind = trim(channel_cfg.active_kind or "")
      if active_kind ~= "" then
        local is_active = special_channel_value(active_kind, special_values)
        if is_active ~= true then
          channel_tri_col = roles[channel_cfg.inactive_triangle_role or "chassis_dark"] or roles.chassis_dark or channel_tri_col
        end
      end
      if side == "left" then
        local point_x = bar_x + bar_w + tri_inset
        bx = point_x - tri_w
        dir = "right"
      else
        local point_x = bar_x - tri_inset
        bx = point_x + tri_w
        dir = "left"
      end
      draw_triangle(cr, bx, cy, tri_w, tri_h, dir, channel_tri_col, tonumber(channel_cfg.triangle_alpha) or tonumber(style.triangle_alpha) or 1.0)
    end

    local value_anchor_x = tick_cx + ((side == "left") and -value_dx or value_dx)
    if side == "left" then
      draw_text_right(cr, value_anchor_x, cy + value_dy, txt, value_font, value_size, value_col, tonumber(style.value_alpha) or 1.0)
    else
      draw_text_left(cr, value_anchor_x, cy + value_dy, txt, value_font, value_size, value_col, tonumber(style.value_alpha) or 1.0)
    end

    draw_text_center_mid(
      cr,
      (side == "left" and (left_label_box_x + (label_box_w / 2)) or (right_label_box_x + (label_box_w / 2))),
      label_box_y + (label_box_h / 2),
      tostring(bar_label or ""),
      label_font,
      label_size,
      label_col,
      tonumber(style.label_alpha) or 1.0
    )

    if marker_enabled and marker_size > 0 then
      local sk = trim(channel_cfg.source_kind or "")
      local use_airnow = (sk ~= "" and source_flags and source_flags[sk] == true)
      local marker_col = use_airnow and marker_airnow_col or marker_fallback_col
      draw_fill_rect(cr, tick_cx - (marker_size / 2) + marker_ox, tick_start_y + marker_oy - (marker_size / 2), marker_size, marker_size, marker_col, marker_alpha)
    end
  end

  draw_channel("left", left_bar_x, meter_cfg.left and meter_cfg.left.label or "", meter_cfg.left or {})
  draw_channel("right", right_bar_x, meter_cfg.right and meter_cfg.right.label or "", meter_cfg.right or {})
end

function M.draw(cr, theme, layout)
  if conky_window == nil then return end

  local cfg = ((theme.data or {}).environmental_meters or {})
  local group_offsets = cfg.group_offsets or {}
  local wide = cfg.wide or {}
  local narrow = cfg.narrow or {}
  if wide.enabled == false and narrow.enabled == false then return end

  local w, h = conky_window.width, conky_window.height
  local s = scale_for(layout, w, h)
  local rects = env_regions(theme, s, w, h)
  local current_json = trim(wide.current_json or "")
  if current_json == "" then
    current_json = weather_current_path(theme)
  end
  local atmos_dx = tonumber(group_offsets.atmos_x) or 0
  local atmos_dy = tonumber(group_offsets.atmos_y) or 0
  local biome_dx = tonumber(group_offsets.biome_x) or 0
  local biome_dy = tonumber(group_offsets.biome_y) or 0

  draw_wide_meter(cr, theme, rects[(wide.amb or {}).anchor or "left_upper_void"], rects[(wide.amb or {}).align_rect or (wide.amb or {}).anchor or "left_upper_void"], wide.amb or {}, wide.style or {}, current_json, s)
  draw_wide_meter(cr, theme, rects[(wide.aqi or {}).anchor or "left_lower_void"], rects[(wide.aqi or {}).align_rect or (wide.aqi or {}).anchor or "left_lower_void"], wide.aqi or {}, wide.style or {}, current_json, s)
  draw_wide_meter(cr, theme, rects[(wide.slp or {}).anchor or "right_middle_void"], rects[(wide.slp or {}).align_rect or (wide.slp or {}).anchor or "right_middle_void"], wide.slp or {}, wide.style or {}, current_json, s)
  do
    local station_model = ((theme.data or {}).station_model or {})
    local station_text = trim(station_model.station or "")
    local label_cfg = ((wide.slp or {}).station_label or {})
    local slp_rect = rects[(wide.slp or {}).anchor or "right_middle_void"]
    local slp_y_rect = rects[(wide.slp or {}).align_rect or (wide.slp or {}).anchor or "right_middle_void"]
    local geom = wide_meter_geometry(slp_rect, slp_y_rect, wide.slp or {}, wide.style or {}, s)
    if label_cfg.enabled ~= false and station_text ~= "" and geom then
      local roles = theme.lcars_roles or {}
      local font = resolve_font(theme, label_cfg.font or "title_b", "Sans")
      local col = roles[label_cfg.role or "chassis_light"] or roles.chassis_light
      draw_text_center_mid(
        cr,
        geom.header_box_x + (geom.group_w / 2) + px(label_cfg.x or 0, s),
        geom.header_y + px(label_cfg.y or -30, s),
        station_text,
        font,
        tonumber(label_cfg.size) or 14,
        col,
        tonumber(label_cfg.alpha) or 1.0
      )
    end
  end

  local narrow_style = merged_style(wide.style or {}, narrow.style or {})
  local aerosol = merged_meter_cfg(narrow.aerosol or {}, {
    offset_x = (tonumber((narrow.aerosol or {}).offset_x) or 0) + atmos_dx,
    offset_y = (tonumber((narrow.aerosol or {}).offset_y) or 0) + atmos_dy,
  })
  draw_wide_meter(cr, theme, rects[(aerosol or {}).anchor or "atmos_array_left"], rects[(aerosol or {}).align_rect or (aerosol or {}).anchor or "atmos_array_left"], aerosol, narrow_style, current_json, s)
  local oxidants = merged_style(narrow.oxidants or {}, {})
  if oxidants.offset_x == nil then
    local base_offset = tonumber((narrow.aerosol or {}).offset_x) or 0
    local group_width = tonumber(narrow_style.group_width) or (((tonumber(narrow_style.bar_width) or 48) * 2) + (tonumber(narrow_style.bar_gap) or 4))
    local group_gap = tonumber(narrow_style.group_gap) or 30
    oxidants.offset_x = base_offset + group_width + group_gap
  end
  oxidants.offset_x = (tonumber(oxidants.offset_x) or 0) + atmos_dx
  oxidants.offset_y = (tonumber(oxidants.offset_y) or 0) + atmos_dy
  draw_wide_meter(cr, theme, rects[(oxidants or {}).anchor or "atmos_array_left"], rects[(oxidants or {}).align_rect or (oxidants or {}).anchor or "left_lower_void"], oxidants, narrow_style, current_json, s)

  local flora = merged_meter_cfg(narrow.flora or {}, {
    offset_x = (tonumber((narrow.flora or {}).offset_x) or 0) + biome_dx,
    offset_y = (tonumber((narrow.flora or {}).offset_y) or 0) + biome_dy,
  })
  draw_wide_meter(cr, theme, rects[(flora or {}).anchor or "biome_array_right"], rects[(flora or {}).align_rect or (flora or {}).anchor or "left_lower_void"], flora, narrow_style, current_json, s)
  local spore = merged_style(narrow.spore or {}, {})
  if spore.offset_x == nil then
    local base_offset = tonumber((narrow.flora or {}).offset_x) or 0
    local group_width = tonumber(narrow_style.group_width) or (((tonumber(narrow_style.bar_width) or 48) * 2) + (tonumber(narrow_style.bar_gap) or 4))
    local group_gap = tonumber(narrow_style.group_gap) or 30
    spore.offset_x = base_offset + group_width + group_gap
  end
  spore.offset_x = (tonumber(spore.offset_x) or 0) + biome_dx
  spore.offset_y = (tonumber(spore.offset_y) or 0) + biome_dy
  draw_wide_meter(cr, theme, rects[(spore or {}).anchor or "biome_array_right"], rects[(spore or {}).align_rect or (spore or {}).anchor or "left_lower_void"], spore, narrow_style, current_json, s)

  local single = cfg.single or {}
  if single.enabled ~= false then
    local single_style = merged_style(wide.style or {}, single.style or {})
    local gases = merged_meter_cfg(single.gases or {}, {
      offset_x = (tonumber((single.gases or {}).offset_x) or 0) + atmos_dx,
      offset_y = (tonumber((single.gases or {}).offset_y) or 0) + atmos_dy,
    })
    draw_single_group(cr, theme, rects[(gases or {}).anchor or "atmos_array_left"], rects[(gases or {}).align_rect or (gases or {}).anchor or "left_lower_void"], gases, single_style, s)
    local solar = merged_meter_cfg(single.solar or {}, {
      offset_x = (tonumber((single.solar or {}).offset_x) or 0) + biome_dx,
      offset_y = (tonumber((single.solar or {}).offset_y) or 0) + biome_dy,
    })
    draw_single_group(cr, theme, rects[(solar or {}).anchor or "biome_array_right"], rects[(solar or {}).align_rect or (solar or {}).anchor or "left_lower_void"], solar, single_style, s)
  end
end

return M
