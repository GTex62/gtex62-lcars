local HOME = os.getenv("HOME") or ""
local SUITE_DIR = os.getenv("CONKY_SUITE_DIR") or (HOME .. "/.config/conky/gtex62-lcars")
local util = dofile(SUITE_DIR .. "/lua/lib/util.lua")
local weather_codes = dofile(SUITE_DIR .. "/lua/lib/weather_codes.lua")

local M = {}

local draw_text_center_mid = util.draw_text_center_mid
local parse_vars_file = util.parse_vars_file
local file_exists = util.file_exists
local CACHE_DIR = util.cache_dir
local WEATHER_CACHE_DIR = os.getenv("CONKY_WEATHER_CACHE_DIR") or CACHE_DIR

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

local function draw_fill_rect(cr, x, y, w, h, fill, alpha)
  cairo_save(cr)
  cairo_rectangle(cr, x, y, w, h)
  cairo_set_source_rgba(cr, fill[1], fill[2], fill[3], alpha or 1.0)
  cairo_fill(cr)
  cairo_restore(cr)
end

local function draw_text_center_centered(cr, x, y, txt, font_face, font_size, col, alpha)
  if txt == nil or txt == "" then return end
  util.set_rgba(cr, col, alpha)
  cairo_select_font_face(cr, font_face, CAIRO_FONT_SLANT_NORMAL, CAIRO_FONT_WEIGHT_NORMAL)
  cairo_set_font_size(cr, font_size)
  local ext = cairo_text_extents_t:create()
  cairo_text_extents(cr, txt, ext)
  local cx = x - (ext.width / 2 + ext.x_bearing)
  local cy = y - (ext.height / 2 + ext.y_bearing)
  cairo_move_to(cr, cx, cy)
  cairo_show_text(cr, txt)
end

local function draw_fill_round_rect(cr, x, y, w, h, radius, fill, alpha)
  local r = math.max(0, math.min(radius or 0, w * 0.5, h * 0.5))
  cairo_save(cr)
  cairo_new_sub_path(cr)
  cairo_arc(cr, x + w - r, y + r, r, -math.pi / 2, 0)
  cairo_arc(cr, x + w - r, y + h - r, r, 0, math.pi / 2)
  cairo_arc(cr, x + r, y + h - r, r, math.pi / 2, math.pi)
  cairo_arc(cr, x + r, y + r, r, math.pi, 3 * math.pi / 2)
  cairo_close_path(cr)
  cairo_set_source_rgba(cr, fill[1], fill[2], fill[3], alpha or 1.0)
  cairo_fill(cr)
  cairo_restore(cr)
end

local function draw_selective_fill_panel(cr, x, y, w, h, radius, corners, fill, alpha)
  local r = math.max(0, math.min(radius or 0, w * 0.5, h * 0.5))
  local tl = corners and corners.tl
  local tr = corners and corners.tr
  local br = corners and corners.br
  local bl = corners and corners.bl

  cairo_save(cr)
  cairo_new_path(cr)
  cairo_move_to(cr, x + (tl and r or 0), y)
  cairo_line_to(cr, x + w - (tr and r or 0), y)
  if tr and r > 0 then
    cairo_arc(cr, x + w - r, y + r, r, -math.pi / 2, 0)
  else
    cairo_line_to(cr, x + w, y)
  end
  cairo_line_to(cr, x + w, y + h - (br and r or 0))
  if br and r > 0 then
    cairo_arc(cr, x + w - r, y + h - r, r, 0, math.pi / 2)
  else
    cairo_line_to(cr, x + w, y + h)
  end
  cairo_line_to(cr, x + (bl and r or 0), y + h)
  if bl and r > 0 then
    cairo_arc(cr, x + r, y + h - r, r, math.pi / 2, math.pi)
  else
    cairo_line_to(cr, x, y + h)
  end
  cairo_line_to(cr, x, y + (tl and r or 0))
  if tl and r > 0 then
    cairo_arc(cr, x + r, y + r, r, math.pi, 3 * math.pi / 2)
  else
    cairo_line_to(cr, x, y)
  end
  cairo_close_path(cr)
  cairo_set_source_rgba(cr, fill[1], fill[2], fill[3], alpha or 1.0)
  cairo_fill(cr)
  cairo_restore(cr)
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

local function weather_paths(theme)
  local weather = ((theme.data or {}).weather or {})
  local cache = weather.cache or {}
  local current_json = trim(cache.current_json or "")
  local forecast_vars = trim(cache.forecast_vars or "")
  if current_json == "" then current_json = WEATHER_CACHE_DIR .. "/owm_current.json" end
  if forecast_vars == "" then forecast_vars = WEATHER_CACHE_DIR .. "/owm_days.vars" end
  return current_json, forecast_vars
end

function M.draw(cr, theme, layout)
  if conky_window == nil then return end

  local weather = ((theme.data or {}).weather or {})
  local grid = weather.forecast_grid or {}
  if grid.enabled == false then return end
  local current_cfg = weather.current or {}
  local forecast_cfg = weather.forecast or {}
  local location_cfg = weather.location or {}

  local w, h = conky_window.width, conky_window.height
  local s = scale_for(layout, w, h)
  local cx = w / 2
  local cy = h / 2

  local lcars = theme.lcars or {}
  local ops = lcars.operations or {}
  local core = lcars.core or {}
  local env = lcars.environmental or {}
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

  local main_void = main_frame.void or {}
  local field_x, field_y, field_w, field_h = resolve_rect(env_x, env_y, main_void, s, frame_parent)

  local right_segments = env.right_segments or {}
  local metar_box = right_segments.metar_box or {}
  local metar_y = frame_y + px(metar_box.gap_y or 0, s) + px(metar_box.offset_y or 0, s)

  local weather_segments = env.weather_segments or {}
  local left_bar = weather_segments.left_bar or {}
  local bottom_bar = weather_segments.bottom_bar or {}

  local left_bar_x = field_x + px(left_bar.gap_x or 8, s) + px(left_bar.offset_x or 0, s)
  local left_bar_y = metar_y + px(left_bar.offset_y or 0, s)
  local left_bar_w = px(left_bar.width or 36, s)
  local left_bar_h = px(left_bar.height or 320, s)

  local bottom_bar_x = left_bar_x + px(bottom_bar.offset_x or 0, s)
  local bottom_bar_y = left_bar_y + left_bar_h + px(bottom_bar.gap_y or 8, s) + px(bottom_bar.offset_y or 0, s)
  local bottom_bar_w = px(bottom_bar.width or 400, s)
  local bottom_bar_h = px(bottom_bar.height or 18, s)

  local count = math.max(1, math.floor(tonumber(grid.count) or 5))
  local box_w = px(grid.box_width or 70, s)
  local box_h = px(grid.box_height or 75, s)
  local gap_x = px(grid.gap_x or 1, s)
  local start_x = left_bar_x + left_bar_w + px(grid.gap_from_left_bar or 8, s) + px(grid.offset_x or 0, s)
  local box_y = bottom_bar_y - px(grid.gap_from_bottom_bar or 8, s) - box_h + px(grid.offset_y or 0, s)
  local fill = (theme.lcars_roles or {})[grid.role or "bg_void"] or (theme.lcars_roles or {}).bg_void or { 0, 0, 0 }
  local alpha = tonumber(grid.alpha) or 1.0
  local radius = px(grid.radius or 0, s)
  local boxes = grid.boxes or {}
  local upper_rows = grid.upper_rows or {}
  local current_json, forecast_vars_path = weather_paths(theme)
  local forecast_vars = parse_vars_file(forecast_vars_path)

  local function draw_row(row_y, row_h, row_role, row_alpha, row_boxes)
    local row_fill = (theme.lcars_roles or {})[row_role or grid.role or "bg_void"] or fill
    local row_boxes_cfg = row_boxes or {}
    local positions = {}
    for i = 0, count - 1 do
      local x = start_x + (i * (box_w + gap_x))
      local box_cfg = row_boxes_cfg[i + 1] or {}
      local box_fill = (theme.lcars_roles or {})[box_cfg.role or row_role or grid.role or "bg_void"] or row_fill
      local box_alpha = tonumber(box_cfg.alpha) or row_alpha
      positions[i + 1] = { x = x, y = row_y, w = box_w, h = row_h }
      if radius > 0 then
        draw_fill_round_rect(cr, x, row_y, box_w, row_h, radius, box_fill, box_alpha)
      else
        draw_fill_rect(cr, x, row_y, box_w, row_h, box_fill, box_alpha)
      end
    end
    return positions
  end

  local function draw_segment_row(row_y, row, row_alpha)
    local seg_gap_x = px(row.gap_x or grid.gap_x or 1, s)
    local seg_x = start_x + px(row.offset_x or 0, s)
    local positions = {}
    local idx = 1
    for _, seg in ipairs(row.segments or {}) do
      local seg_w = px(seg.width or grid.box_width or 70, s)
      local seg_h = px(seg.height or row.box_height or grid.box_height or 75, s)
      local seg_y = row_y + px(seg.offset_y or 0, s)
      local seg_fill = (theme.lcars_roles or {})[seg.role or row.role or grid.role or "bg_void"] or fill
      local seg_alpha = tonumber(seg.alpha) or row_alpha
      local seg_radius = px(radius_value(theme, seg.radius or row.radius or grid.radius, 0), s)
      positions[idx] = { x = seg_x, y = seg_y, w = seg_w, h = seg_h }
      if seg.corners then
        draw_selective_fill_panel(cr, seg_x, seg_y, seg_w, seg_h, seg_radius, seg.corners, seg_fill, seg_alpha)
      elseif seg_radius > 0 then
        draw_fill_round_rect(cr, seg_x, seg_y, seg_w, seg_h, seg_radius, seg_fill, seg_alpha)
      else
        draw_fill_rect(cr, seg_x, seg_y, seg_w, seg_h, seg_fill, seg_alpha)
      end
      seg_x = seg_x + seg_w + seg_gap_x
      idx = idx + 1
    end
    return positions
  end

  local bottom_positions = draw_row(box_y, box_h, grid.role, alpha, boxes)

  local prev_y = box_y
  local upper_positions = {}
  for _, row in ipairs(upper_rows) do
    if row.enabled ~= false then
      local row_box_h = row.box_height or 53
      if row.segments and #row.segments > 0 then
        row_box_h = row.segments[1].height or row_box_h
      end
      local row_h = px(row_box_h, s)
      local row_gap_y = px(row.gap_y or 16, s)
      local row_y = prev_y - row_gap_y - row_h
      local row_alpha = tonumber(row.alpha) or alpha
      if row.segments and #row.segments > 0 then
        upper_positions[#upper_positions + 1] = draw_segment_row(row_y, row, row_alpha)
      else
        upper_positions[#upper_positions + 1] = draw_row(row_y, row_h, row.role, row_alpha, row.boxes)
      end
      prev_y = row_y
    end
  end

  local roles = theme.lcars_roles or {}
  local forecast_start = tonumber(forecast_cfg.start_index) or 1

  local function draw_box_text(box, text, cfg)
    if not box or not text or text == "" or not cfg then return end
    local font = resolve_font(theme, cfg.font, theme.fonts.title_b or theme.fonts.regular)
    local size = px(cfg.size or 14, s)
    local color = roles[cfg.role or "tone0"] or roles.tone0 or roles.chassis_light
    local a = tonumber(cfg.alpha) or 1.0
    local dx = px(cfg.offset_x or 0, s)
    local dy = px(cfg.offset_y or 0, s)
    if cfg.centered == true or cfg.font == "wx_symbol" then
      draw_text_center_centered(cr, box.x + (box.w / 2) + dx, box.y + (box.h / 2) + dy, text, font, size, color, a)
    else
      draw_text_center_mid(cr, box.x + (box.w / 2) + dx, box.y + (box.h / 2) + dy, text, font, size, color, a)
    end
  end

  local current_row = upper_positions[3] or {}
  if current_row[1] then
    local temp_val = read_json_field(current_json, ".main.temp")
    local temp_txt = fmt_value(temp_val, current_cfg.temp and current_cfg.temp.format, current_cfg.temp and current_cfg.temp.fallback_text or "---")
    draw_box_text(current_row[1], temp_txt, current_cfg.temp)
  end
  if current_row[3] then
    local hum_val = read_json_field(current_json, ".main.humidity")
    local hum_txt = fmt_value(hum_val, current_cfg.humidity and current_cfg.humidity.format, current_cfg.humidity and current_cfg.humidity.fallback_text or "---")
    draw_box_text(current_row[3], hum_txt, current_cfg.humidity)
  end
  if current_row[2] then
    local cloud_info = weather_codes.cloud_from_percent(read_json_field(current_json, ".clouds.all"))
    local wx_info = weather_codes.wx_from_owm(read_json_field(current_json, ".weather[0].id"))
    draw_box_text(current_row[2], cloud_info.glyph or ((current_cfg.middle or {}).cloud or {}).fallback_text or "---", (current_cfg.middle or {}).cloud)
    local current_wx_cfg = (current_cfg.middle or {}).wx or {}
    local current_wx_text = current_wx_cfg.debug_glyph or wx_info.glyph or current_wx_cfg.fallback_text or ""
    draw_box_text(current_row[2], current_wx_text, current_wx_cfg)
  end

  local day_row = upper_positions[2] or {}
  for i, box in ipairs(day_row) do
    local idx = forecast_start + (i - 1)
    local day_txt = forecast_vars["D" .. idx .. "_NAME"] or (forecast_cfg.day and forecast_cfg.day.fallback_text) or "---"
    local date_txt = forecast_vars["D" .. idx .. "_DATE"] or (forecast_cfg.date and forecast_cfg.date.fallback_text) or "--/--"
    day_txt = string.upper(tostring(day_txt))
    draw_box_text(box, day_txt, forecast_cfg.day)
    draw_box_text(box, date_txt, forecast_cfg.date)
  end

  local symbol_row = upper_positions[1] or {}
  for i, box in ipairs(symbol_row) do
    local idx = forecast_start + (i - 1)
    local cloud_info = weather_codes.cloud_from_percent(forecast_vars["D" .. idx .. "_CLOUD"])
    local wx_info = weather_codes.wx_from_owm(forecast_vars["D" .. idx .. "_WXID"])
    draw_box_text(box, cloud_info.glyph or (forecast_cfg.symbol_cloud and forecast_cfg.symbol_cloud.fallback_text) or "---", forecast_cfg.symbol_cloud)
    draw_box_text(box, wx_info.glyph or (forecast_cfg.symbol_wx and forecast_cfg.symbol_wx.fallback_text) or "", forecast_cfg.symbol_wx)
  end

  for i, box in ipairs(bottom_positions) do
    local idx = forecast_start + (i - 1)
    local hi_txt = fmt_value(forecast_vars["D" .. idx .. "_HI"], forecast_cfg.hi and forecast_cfg.hi.format, forecast_cfg.hi and forecast_cfg.hi.fallback_text or "--")
    local lo_txt = fmt_value(forecast_vars["D" .. idx .. "_LO"], forecast_cfg.low and forecast_cfg.low.format, forecast_cfg.low and forecast_cfg.low.fallback_text or "--")
    draw_box_text(box, hi_txt, forecast_cfg.hi)
    draw_box_text(box, lo_txt, forecast_cfg.low)
  end

  local city_txt = read_json_field(current_json, ".name") or location_cfg.fallback_text or ""
  city_txt = string.upper(trim(city_txt))
  if city_txt ~= "" then
    draw_box_text(
      { x = bottom_bar_x, y = bottom_bar_y, w = bottom_bar_w, h = bottom_bar_h },
      city_txt,
      location_cfg
    )
  end
end

return M
