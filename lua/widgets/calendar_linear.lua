local HOME = os.getenv("HOME") or ""
local SUITE_DIR = os.getenv("CONKY_SUITE_DIR") or (HOME .. "/.config/conky/gtex62-lcars")
local CACHE_DIR = os.getenv("CONKY_CACHE_DIR") or ((os.getenv("XDG_CACHE_HOME") or (HOME .. "/.cache")) .. "/conky")
local util = dofile(SUITE_DIR .. "/lua/lib/util.lua")

local M = {}

local set_rgba = util.set_rgba
local draw_text_center_mid = util.draw_text_center_mid
local draw_text_left = util.draw_text_left
local draw_text_right = util.draw_text_right
local read_file = util.read_file
local parse_vars_file = util.parse_vars_file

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

local function trim(s)
  return (tostring(s or ""):match("^%s*(.-)%s*$")) or ""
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

local function resolve_font(theme, font_value, fallback)
  if type(font_value) == "string" then
    return (theme.fonts and theme.fonts[font_value]) or font_value or fallback
  end
  return fallback
end

local function days_in_year(year)
  local t0 = os.time({ year = year, month = 1, day = 1, hour = 12 })
  local t1 = os.time({ year = year + 1, month = 1, day = 1, hour = 12 })
  return math.floor((t1 - t0) / 86400)
end

local function day_of_year_for_date(ymd, year)
  if not ymd then return nil end
  local y, m, d = ymd:match("^(%d+)%-(%d+)%-(%d+)$")
  if not y then return nil end
  local y_num = tonumber(y)
  local m_num = tonumber(m)
  local d_num = tonumber(d)
  if not y_num or not m_num or not d_num then return nil end
  if year and y_num ~= year then return nil end
  local t0 = os.time({ year = y_num, month = 1, day = 1, hour = 12 })
  local t = os.time({ year = y_num, month = m_num, day = d_num, hour = 12 })
  return math.floor((t - t0) / 86400) + 1
end

local function seasonal_cache_path(time_cfg, cal)
  local cache = cal.seasonal_cache_path
  if cache and cache ~= "" then return cache end
  local vars = parse_vars_file(time_cfg.vars_path or (SUITE_DIR .. "/config/owm.vars"))
  cache = vars.SEASONAL_CACHE
  if not cache or cache == "" then
    cache = CACHE_DIR .. "/seasonal.vars"
  end
  return cache
end

local function event_cache_path(time_cfg, cal)
  local en = cal.event_notes or {}
  local cache = en.cache_path
  if cache and cache ~= "" then return cache end
  local vars = parse_vars_file(time_cfg.vars_path or (SUITE_DIR .. "/config/owm.vars"))
  cache = vars.EVENT_CACHE or vars.EVENTS_CACHE
  if not cache or cache == "" then
    cache = CACHE_DIR .. "/events_cache.txt"
  end
  return cache
end

local function read_event_cache(time_cfg, cal)
  local s = read_file(event_cache_path(time_cfg, cal))
  local out = {}
  if not s then return out end
  for line in s:gmatch("[^\r\n]+") do
    line = line:gsub("^%s+", ""):gsub("%s+$", "")
    if line ~= "" then
      local date_str, name, etype = line:match("^(%d%d%d%d%-%d%d%-%d%d)|([^|]+)|?(.*)$")
      if date_str and name then
        local y, m, d = date_str:match("^(%d+)%-(%d+)%-(%d+)$")
        out[#out + 1] = {
          date = date_str,
          y = tonumber(y),
          m = tonumber(m),
          d = tonumber(d),
          name = name,
          etype = (etype ~= "" and etype) or nil,
        }
      end
    end
  end
  return out
end

local function read_seasonal_vars(time_cfg, cal)
  local out = {}
  local s = read_file(seasonal_cache_path(time_cfg, cal))
  if not s then return out end
  for line in s:gmatch("[^\r\n]+") do
    line = line:gsub("#.*$", ""):gsub("^%s+", ""):gsub("%s+$", "")
    if line ~= "" then
      local k, v = line:match("^([A-Za-z_][A-Za-z0-9_]*)%s*=%s*(.-)%s*$")
      if k and v then out[k] = v end
    end
  end
  return out
end

local function seasonal_boundaries(time_cfg, cal, year)
  local seasonal = read_seasonal_vars(time_cfg, cal)
  if seasonal.YEAR and tonumber(seasonal.YEAR) ~= year then seasonal = {} end

  local spring_doy = day_of_year_for_date(seasonal.SPRING_EQ_DATE, year)
  local summer_doy = day_of_year_for_date(seasonal.SUMMER_SOL_DATE, year)
  local autumn_doy = day_of_year_for_date(seasonal.AUTUMN_EQ_DATE, year)
  local winter_doy = day_of_year_for_date(seasonal.WINTER_SOL_DATE, year)

  if not spring_doy then spring_doy = day_of_year_for_date(string.format("%d-03-20", year), year) end
  if not summer_doy then summer_doy = day_of_year_for_date(string.format("%d-06-21", year), year) end
  if not autumn_doy then autumn_doy = day_of_year_for_date(string.format("%d-09-22", year), year) end
  if not winter_doy then winter_doy = day_of_year_for_date(string.format("%d-12-21", year), year) end

  return spring_doy, summer_doy, autumn_doy, winter_doy
end

local function ymd_string(t)
  if not t then return nil end
  return string.format("%04d-%02d-%02d", t.year, t.month, t.day)
end

local function dst_dates_local(year)
  local dst_start, dst_end, prev = nil, nil, nil
  for day = 0, 366 do
    local ts = os.time({ year = year, month = 1, day = 1, hour = 12 }) + (day * 86400)
    local dt = os.date("*t", ts)
    if dt.year ~= year then break end
    local cur = (dt.isdst == true)
    if prev == nil then
      prev = cur
    else
      if (not prev) and cur and dst_start == nil then
        dst_start = { year = dt.year, month = dt.month, day = dt.day }
      end
      if prev and (not cur) and dst_end == nil then
        dst_end = { year = dt.year, month = dt.month, day = dt.day }
      end
      prev = cur
    end
  end
  return dst_start, dst_end
end

local function in_range(doy, start_doy, end_doy)
  if not doy or not start_doy or not end_doy then return false end
  if start_doy <= end_doy then
    return doy >= start_doy and doy < end_doy
  end
  return doy >= start_doy or doy < end_doy
end

local function season_mid_doy(start_doy, end_doy, year_days)
  if not start_doy or not end_doy or not year_days then return nil end
  if start_doy <= end_doy then
    return math.floor((start_doy + end_doy) / 2 + 0.5)
  end
  local length = (year_days - start_doy + 1) + end_doy
  local mid = start_doy + math.floor(length / 2 + 0.5)
  if mid > year_days then mid = mid - year_days end
  return mid
end

local function cparse(src)
  if type(src) ~= "string" or src == "" then return "" end
  if type(conky_parse) == "function" then
    local ok, out = pcall(conky_parse, src)
    if ok then return trim(out) end
  end
  return trim(src)
end

local function configured_timezone(time_cfg)
  local vars = parse_vars_file(time_cfg.vars_path or (SUITE_DIR .. "/config/owm.vars"))
  local tz = trim(vars.TZ)
  if tz ~= "" then return tz end
  return trim(time_cfg.fallback_tz) ~= "" and trim(time_cfg.fallback_tz) or "America/Chicago"
end

local function local_today(time_cfg)
  local tz = configured_timezone(time_cfg)
  local ymd = cparse("${tztime " .. tz .. " %Y-%m-%d}")
  local y, m, d = ymd:match("^(%d+)%-(%d+)%-(%d+)$")
  if y and m and d then
    return { year = tonumber(y), month = tonumber(m), day = tonumber(d) }
  end
  local now = os.date("*t")
  return { year = now.year, month = now.month, day = now.day }
end

function M.draw(cr, theme, layout)
  if conky_window == nil then return end

  local time_cfg = ((theme.data or {}).time or {})
  local cal = time_cfg.calendar or {}
  if cal.enabled == false then return end

  local w, h = conky_window.width, conky_window.height
  local s = scale_for(layout, w, h)
  local cx = w / 2
  local cy = h / 2

  local lcars = theme.lcars or {}
  local ops = lcars.operations or {}
  local core = lcars.core or {}
  local total_w = px(lcars.overall_width or 2840, s)
  local gap = px(lcars.gap or 32, s)
  local ops_w = px(ops.width or 912, s)
  local core_w = px(core.width or 472, s)
  local left_x = cx - (total_w / 2)
  local ops_y = cy - (px(ops.height or 1280, s) / 2)
  local _core_x = left_x + ops_w + gap
  local _right_x = _core_x + core_w + gap

  local shell_void = ops.shell_void or {}
  local shell_void_x, shell_void_y = resolve_rect(left_x, ops_y, shell_void, s, { x = 0, y = 0, width = ops.width, height = ops.height })
  local shell_parent = {
    x = (shell_void_x - left_x) / s,
    y = (shell_void_y - ops_y) / s,
    width = shell_void.width or 0,
    height = shell_void.height or 0,
  }

  local section = ((ops.sections or {}).time or {})
  local sx, sy = resolve_rect(left_x, ops_y, section, s, shell_parent)
  local void_cfg = section.void or {}
  local vx, vy, vw, vh = resolve_rect(left_x, ops_y, void_cfg, s, {
    x = (sx - left_x) / s,
    y = (sy - ops_y) / s,
    width = section.width or 0,
    height = section.height or 0,
  })

  local cal_x = vx + px(cal.inset_x or 8, s)
  local cal_y = vy + px(cal.y or 152, s)
  local cal_w = vw - (2 * px(cal.inset_x or 8, s)) + px(cal.width_adjust or 0, s)
  local cal_h = px(cal.height or 82, s)
  if cal_w <= 0 or cal_h <= 0 then return end
  local visible_days = math.max(3, math.floor(tonumber(cal.visible_days) or 31))
  local center_index = math.floor(visible_days / 2)

  local roles = theme.lcars_roles or {}
  local today = local_today(time_cfg)
  local year = today.year
  local year_days = days_in_year(year)
  local today_ymd = string.format("%04d-%02d-%02d", today.year, today.month, today.day)
  local today_doy = day_of_year_for_date(today_ymd, year)
  if not today_doy then return end

  local strip_w = cal_w
  local cell_w = strip_w / visible_days
  local strip_left = cal_x
  local day_y = cal_y + px(12, s)
  local date_y = cal_y + px(28, s)
  local month_y = cal_y + px(cal.month_y or 48, s)
  local season_y = cal_y + px(cal.season_y or 66, s)
  local dst_y = cal_y + px(((cal.dst or {}).y) or 57, s)

  local half_year = year_days / 2
  local function wrap_delta(doy)
    local delta = doy - today_doy
    if delta > half_year then
      delta = delta - year_days
    elseif delta <= -half_year then
      delta = delta + year_days
    end
    return delta
  end

  local px_per_day = cal_w / year_days
  local function day_to_x(doy)
    return cal_x + (cal_w / 2) + wrap_delta(doy) * px_per_day
  end

  local event_notes = cal.event_notes or {}
  local event_dates = {}
  local event_left_lines = {}
  local event_right_lines = {}
  if event_notes.enabled ~= false then
    local window_days = tonumber(event_notes.window_days) or 10
    local switch_hour = tonumber(event_notes.switch_hour) or 12
    local max_left = tonumber(event_notes.max_lines_left) or 0
    local max_right = tonumber(event_notes.max_lines_right) or 0
    local now_ts = os.time()
    local window_sec = math.abs(window_days) * 86400
    local left = {}
    local right = {}
    local events = read_event_cache(time_cfg, cal)
    for _, e in ipairs(events) do
      if e.y and e.m and e.d then
        local ts = os.time({ year = e.y, month = e.m, day = e.d, hour = switch_hour })
        if ts and now_ts >= (ts - window_sec) and now_ts <= (ts + window_sec) then
          event_dates[e.date] = true
          if now_ts < ts then
            right[#right + 1] = { ts = ts, name = e.name }
          else
            left[#left + 1] = { ts = ts, name = e.name }
          end
        end
      end
    end
    table.sort(right, function(a, b) return a.ts < b.ts end)
    table.sort(left, function(a, b) return a.ts > b.ts end)
    for _, e in ipairs(left) do event_left_lines[#event_left_lines + 1] = e.name end
    for _, e in ipairs(right) do event_right_lines[#event_right_lines + 1] = e.name end
    if max_left > 0 then while #event_left_lines > max_left do table.remove(event_left_lines) end end
    if max_right > 0 then while #event_right_lines > max_right do table.remove(event_right_lines) end end
  end

  local marker = cal.day_marker or {}
  if marker.enabled ~= false then
    local mark_w = px(marker.width or 12, s)
    local mark_h = px(marker.height or 8, s)
    local mark_y = day_y + px(marker.y_offset or -12, s)
    local mark_x = strip_left + cell_w * (center_index + 0.5)
    set_rgba(cr, roles[marker.role or "tone1"] or roles.tone1 or roles.chassis_light, tonumber(marker.alpha) or 1.0)
    cairo_move_to(cr, mark_x, mark_y + mark_h)
    cairo_line_to(cr, mark_x - (mark_w / 2), mark_y)
    cairo_line_to(cr, mark_x + (mark_w / 2), mark_y)
    cairo_close_path(cr)
    cairo_fill(cr)
  end

  local weekday_letters = { "S", "M", "T", "W", "T", "F", "S" }
  local day_font = resolve_font(theme, cal.day_font, theme.fonts.value_c)
  local date_font = resolve_font(theme, cal.date_font, theme.fonts.value_c)
  local day_col = roles[cal.day_role or "chassis_light"] or roles.chassis_light
  local day_weekend_col = roles[cal.day_weekend_role or cal.day_role or "chassis_light"] or day_col
  local date_col = roles[cal.date_role or "chassis_light"] or roles.chassis_light
  local date_weekend_col = roles[cal.date_weekend_role or cal.date_role or "chassis_light"] or date_col
  local event_bullet_r = px(tonumber(event_notes.day_bullet_radius) or 0, s)
  local event_bullet_gap = px(tonumber(event_notes.day_bullet_gap) or 0, s)
  local event_bullet_y = day_y + px(-18, s) - event_bullet_gap - event_bullet_r
  local event_bullet_col = roles[(event_notes.role or "chassis_mid")] or roles.chassis_mid

  local base = os.time({ year = today.year, month = today.month, day = today.day, hour = 12 })
  for i = 0, visible_days - 1 do
    local offset = i - center_index
    local ts = base + (offset * 86400)
    local dt = os.date("*t", ts)
    local x = strip_left + cell_w * (i + 0.5)
    local letter = weekday_letters[dt.wday or 1] or "?"
    local is_weekend = (dt.wday == 1 or dt.wday == 7)
    local date_key = string.format("%04d-%02d-%02d", dt.year, dt.month, dt.day)
    draw_text_center_mid(cr, x, day_y, letter, day_font, px(cal.day_size or 12, s), is_weekend and day_weekend_col or day_col, 1.0)
    draw_text_center_mid(cr, x, date_y, string.format("%02d", dt.day), date_font, px(cal.date_size or 14, s), is_weekend and date_weekend_col or date_col, 1.0)
    if event_dates[date_key] == true and event_bullet_r > 0 then
      set_rgba(cr, event_bullet_col, tonumber(event_notes.alpha) or 1.0)
      cairo_arc(cr, x, event_bullet_y, event_bullet_r, 0, math.pi * 2)
      cairo_fill(cr)
    end
  end

  local month_font = resolve_font(theme, cal.month_font, theme.fonts.value_c)
  local month_col = roles[cal.month_role or "chassis_mid"] or roles.chassis_mid
  local month_cur_col = roles[cal.month_current_role or "chassis_light"] or roles.chassis_light
  local months = { "JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC" }
  cairo_save(cr)
  cairo_rectangle(cr, cal_x, cal_y, cal_w, cal_h)
  cairo_clip(cr)
  for m = 1, 12 do
    local start_doy = day_of_year_for_date(string.format("%04d-%02d-01", year, m), year)
    local end_doy = (m < 12) and day_of_year_for_date(string.format("%04d-%02d-01", year, m + 1), year) or (year_days + 1)
    if start_doy and end_doy then
      local len = end_doy - start_doy
      local mid = start_doy + (len / 2)
      if mid > year_days then mid = mid - year_days end
      draw_text_center_mid(cr, day_to_x(mid), month_y, months[m], month_font, px(cal.month_size or 10, s), (m == today.month) and month_cur_col or month_col, 1.0)
    end
  end
  cairo_restore(cr)

  local spring_doy, summer_doy, autumn_doy, winter_doy = seasonal_boundaries(time_cfg, cal, year)
  local season_font = resolve_font(theme, cal.season_font, theme.fonts.value_c)
  local season_col = roles[cal.season_role or "chassis_light"] or roles.chassis_light
  local season_band_y = cal_y + px(cal.season_tint_y or 40, s)
  local season_band_h = px(cal.season_tint_height or 34, s)
  local function draw_season_band_segment(start_doy, end_doy, draw_segment_fn)
    if not start_doy or not end_doy then return end
    local len = (start_doy <= end_doy) and (end_doy - start_doy) or ((year_days - start_doy + 1) + end_doy)
    if len <= 0 then return end
    local start_delta = wrap_delta(start_doy)
    local end_delta = start_delta + len
    if end_delta <= half_year then
      draw_segment_fn(start_delta, end_delta)
    else
      draw_segment_fn(start_delta, half_year)
      draw_segment_fn(-half_year, end_delta - year_days)
    end
  end

  if cal.season_fill_enabled then
    local season_fill_roles = cal.season_fill_roles or {}
    local season_fill_alpha = tonumber(cal.season_fill_alpha) or 1.0
    local function fill_for(label)
      local role_name = season_fill_roles[label] or season_fill_roles[label:lower()]
      if not role_name then return nil end
      return roles[role_name]
    end
    local function draw_filled_season(start_doy, end_doy, label)
      local fill = fill_for(label)
      if not fill then return end
      set_rgba(cr, fill, season_fill_alpha)
      draw_season_band_segment(start_doy, end_doy, function(d1, d2)
        local x1 = cal_x + (cal_w / 2) + d1 * px_per_day
        local x2 = cal_x + (cal_w / 2) + d2 * px_per_day
        cairo_rectangle(cr, x1, season_band_y, x2 - x1, season_band_h)
      end)
      cairo_fill(cr)
    end
    draw_filled_season(winter_doy, spring_doy, "winter")
    draw_filled_season(spring_doy, summer_doy, "spring")
    draw_filled_season(summer_doy, autumn_doy, "summer")
    draw_filled_season(autumn_doy, winter_doy, "autumn")
  end

  if cal.season_tint_enabled then
    local season_tint_colors = cal.season_tint_colors or {}
    local season_tint_alpha = tonumber(cal.season_tint_alpha) or 0.10
    local function tint_for(label)
      return season_tint_colors[label] or season_tint_colors[label:lower()]
    end
    local function draw_season_band(start_doy, end_doy, label)
      local tint = tint_for(label)
      if not tint then return end
      set_rgba(cr, tint, season_tint_alpha)
      draw_season_band_segment(start_doy, end_doy, function(d1, d2)
        local x1 = cal_x + (cal_w / 2) + d1 * px_per_day
        local x2 = cal_x + (cal_w / 2) + d2 * px_per_day
        cairo_rectangle(cr, x1, season_band_y, x2 - x1, season_band_h)
      end)
      cairo_fill(cr)
    end
    draw_season_band(winter_doy, spring_doy, "winter")
    draw_season_band(spring_doy, summer_doy, "spring")
    draw_season_band(summer_doy, autumn_doy, "summer")
    draw_season_band(autumn_doy, winter_doy, "autumn")
  end

  local function draw_season_label(label, start_doy, end_doy)
    if not label or not start_doy or not end_doy then return end
    local mid = season_mid_doy(start_doy, end_doy, year_days)
    if mid then
      draw_text_center_mid(cr, day_to_x(mid), season_y, label, season_font, px(cal.season_size or 10, s), season_col, 1.0)
    end
  end

  cairo_save(cr)
  cairo_rectangle(cr, cal_x, cal_y, cal_w, cal_h)
  cairo_clip(cr)
  if cal.season_show_all then
    draw_season_label("WINTER", winter_doy, spring_doy)
    draw_season_label("SPRING", spring_doy, summer_doy)
    draw_season_label("SUMMER", summer_doy, autumn_doy)
    draw_season_label("AUTUMN", autumn_doy, winter_doy)
  else
    local label, start_doy, end_doy
    if in_range(today_doy, winter_doy, spring_doy) then
      label, start_doy, end_doy = "WINTER", winter_doy, spring_doy
    elseif in_range(today_doy, spring_doy, summer_doy) then
      label, start_doy, end_doy = "SPRING", spring_doy, summer_doy
    elseif in_range(today_doy, summer_doy, autumn_doy) then
      label, start_doy, end_doy = "SUMMER", summer_doy, autumn_doy
    elseif in_range(today_doy, autumn_doy, winter_doy) then
      label, start_doy, end_doy = "AUTUMN", autumn_doy, winter_doy
    end
    draw_season_label(label, start_doy, end_doy)
  end
  cairo_restore(cr)

  local dst = cal.dst or {}
  if dst.enabled ~= false then
    local seasonal = read_seasonal_vars(time_cfg, cal)
    if seasonal.YEAR and tonumber(seasonal.YEAR) ~= year then seasonal = {} end
    local owm = parse_vars_file(time_cfg.vars_path or (SUITE_DIR .. "/config/owm.vars"))
    local dst_start = day_of_year_for_date(seasonal.DST_START_DATE, year) or day_of_year_for_date(owm.DST_START_DATE, year)
    local dst_end = day_of_year_for_date(seasonal.DST_END_DATE, year) or day_of_year_for_date(owm.DST_END_DATE, year)
    if (dst_start == nil) or (dst_end == nil) then
      local ds, de = dst_dates_local(year)
      dst_start = dst_start or day_of_year_for_date(ymd_string(ds), year)
      dst_end = dst_end or day_of_year_for_date(ymd_string(de), year)
    end
    if dst_start and dst_end then
      local stroke = px(dst.stroke or 2, s)
      local gap_days = px(dst.gap_px or 4, s) / px_per_day
      set_rgba(cr, roles[dst.role or "chassis_light"] or roles.chassis_light, tonumber(dst.alpha) or 0.25)
      cairo_set_line_width(cr, stroke)
      local function draw_dst_segment(start_seg, end_seg)
        local len = (start_seg <= end_seg) and (end_seg - start_seg) or ((year_days - start_seg + 1) + end_seg)
        if len <= 0 then return end
        local start_delta = wrap_delta(start_seg)
        local end_delta = start_delta + len
        local adj_start = start_delta + (gap_days / 2)
        local adj_end = end_delta - (gap_days / 2)
        local function draw_segment(d1, d2)
          local x1 = cal_x + (cal_w / 2) + d1 * px_per_day
          local x2 = cal_x + (cal_w / 2) + d2 * px_per_day
          cairo_move_to(cr, x1, dst_y)
          cairo_line_to(cr, x2, dst_y)
        end
        if adj_end <= half_year then
          draw_segment(adj_start, adj_end)
        else
          draw_segment(adj_start, half_year)
          draw_segment(-half_year, adj_end - year_days)
        end
      end
      draw_dst_segment(dst_start, dst_end)
      cairo_stroke(cr)
    end
  end

  if event_notes.enabled ~= false then
    local en_font = resolve_font(theme, event_notes.font, theme.fonts.value_c)
    local en_size = px(event_notes.text_size or 10, s)
    local en_col = roles[event_notes.role or "chassis_mid"] or roles.chassis_mid
    local en_alpha = tonumber(event_notes.alpha) or 1.0
    local en_gap = px(event_notes.line_gap or 0, s)
    local en_x_pad = px(event_notes.x_pad or 20, s)
    local bullet_r = px(event_notes.bullet_radius or 0, s)
    local bullet_gap = px(event_notes.bullet_gap or 8, s)
    local bullet_col = en_col
    local top_y = cal_y + px(event_notes.y_offset or -20, s)
    local en_step = en_size + en_gap

    local function draw_bullet(x, y)
      if bullet_r <= 0 then return end
      set_rgba(cr, bullet_col, en_alpha)
      cairo_arc(cr, x, y, bullet_r, 0, math.pi * 2)
      cairo_fill(cr)
    end

    local function stack_top(y0, lines)
      local count = #lines
      if count <= 1 then return y0 end
      return y0 - ((count - 1) * en_step)
    end

    local function draw_lines_left(x0, y0, lines)
      cairo_select_font_face(cr, en_font, CAIRO_FONT_SLANT_NORMAL, CAIRO_FONT_WEIGHT_NORMAL)
      cairo_set_font_size(cr, en_size)
      for i, line in ipairs(lines) do
        local y_line = y0 + ((i - 1) * en_step)
        local ext = cairo_text_extents_t:create()
        cairo_text_extents(cr, line, ext)
        if bullet_r > 0 then
          local bullet_y = y_line + ext.y_bearing + (ext.height / 2)
          draw_bullet(x0 - bullet_gap - bullet_r, bullet_y)
        end
        draw_text_left(cr, x0, y_line, line, en_font, en_size, en_col, en_alpha)
      end
    end

    local function draw_lines_right(xr, y0, lines)
      cairo_select_font_face(cr, en_font, CAIRO_FONT_SLANT_NORMAL, CAIRO_FONT_WEIGHT_NORMAL)
      cairo_set_font_size(cr, en_size)
      for i, line in ipairs(lines) do
        local y_line = y0 + ((i - 1) * en_step)
        local ext = cairo_text_extents_t:create()
        cairo_text_extents(cr, line, ext)
        if bullet_r > 0 then
          local bullet_y = y_line + ext.y_bearing + (ext.height / 2)
          draw_bullet(xr + bullet_gap + bullet_r, bullet_y)
        end
        draw_text_right(cr, xr, y_line, line, en_font, en_size, en_col, en_alpha)
      end
    end

    if #event_left_lines > 0 then
      draw_lines_right(cal_x + (cal_w / 2) - en_x_pad, stack_top(top_y, event_left_lines), event_left_lines)
    end
    if #event_right_lines > 0 then
      draw_lines_left(cal_x + (cal_w / 2) + en_x_pad, stack_top(top_y, event_right_lines), event_right_lines)
    end
  end
end

return M
