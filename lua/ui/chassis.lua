local HOME = os.getenv("HOME") or ""
local SUITE_DIR = os.getenv("CONKY_SUITE_DIR") or (HOME .. "/.config/conky/gtex62-lcars")
local util = dofile(SUITE_DIR .. "/lua/lib/util.lua")
local pfsense = dofile(SUITE_DIR .. "/lua/lib/pfsense.lua")
local set_rgba = util.set_rgba
local draw_text_center_mid = util.draw_text_center_mid
local draw_text_left = util.draw_text_left
local draw_text_right = util.draw_text_right
local draw_text_right_mid = util.draw_text_right_mid
local cairo_pattern_create_linear = _G.cairo_pattern_create_linear
local cairo_pattern_add_color_stop_rgba = _G.cairo_pattern_add_color_stop_rgba
local cairo_set_source = _G.cairo_set_source
local cairo_pattern_destroy = _G.cairo_pattern_destroy

local M = {}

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
  if s == nil then return "" end
  return tostring(s):match("^%s*(.-)%s*$") or ""
end

local function clamp(v, lo, hi)
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end

local function cparse(src)
  if type(src) ~= "string" or src == "" then return "" end
  if type(conky_parse) == "function" then
    local ok, out = pcall(conky_parse, src)
    if ok then return trim(out) end
  end
  return trim(src)
end

local function to_num(v)
  if v == nil then return nil end
  if type(v) == "number" then return v end
  local s = trim(v)
  local n = s:match("[-+]?%d*%.?%d+")
  return tonumber(n)
end

local function resolve_metric_channel(cfg)
  if type(cfg) ~= "table" then
    return "", nil, nil
  end

  local raw
  local num
  if cfg.ping_host and cfg.ping_host ~= "" then
    local host = tostring(cfg.ping_host or "")
    local interval = tonumber(cfg.ping_interval) or 10
    local cmd = "${execi " .. interval ..
      " sh -c 'h=" .. host ..
      "; t=$(ping -n -c1 -W1 $h 2>/dev/null | grep -o \"time=[0-9.]*\" | head -n1 | cut -d= -f2);" ..
      " [ -n \"$t\" ] && echo \"$t\" || echo \"0\"'}"
    raw = cparse(cmd)
    if raw == "" then raw = cfg.text end
  elseif cfg.source and cfg.source ~= "" then
    raw = cparse(cfg.source)
    if raw == "" then raw = cfg.text end
  else
    raw = cfg.text
  end

  local parse_mode = cfg.parse
  if parse_mode == "csv_ratio_percent" then
    local used, total = trim(raw or ""):match("([%d%.]+)%s*,%s*([%d%.]+)")
    local u = tonumber(used) or 0
    local t = tonumber(total) or 0
    if t > 0 then
      num = math.floor(((u / t) * 100) + 0.5)
    else
      num = 0
    end
  else
    num = to_num(raw)
  end

  local display_num = num
  local display_mul = tonumber(cfg.display_mul)
  if display_num ~= nil and display_mul ~= nil then
    display_num = display_num * display_mul
  end

  local text = trim(raw or "")
  if parse_mode == "gpu_name_short" then
    text = text:upper()
    text = text:gsub("NVIDIA", "")
    text = text:gsub("GEFORCE", "")
    text = text:gsub("RTX", "")
    text = text:gsub("GTX", "")
    text = text:gsub("%s+", "")
    text = trim(text)
    if text == "" then
      text = trim(cfg.fallback_text or cfg.text or "")
    end
  elseif parse_mode == "pipe_field" then
    local idx = tonumber(cfg.field or 1) or 1
    local i = 1
    for part in tostring(raw or ""):gmatch("([^|]*)") do
      if i == idx then
        text = trim(part)
        break
      end
      i = i + 1
    end
    if text == "" then
      text = trim(cfg.fallback_text or cfg.text or "")
    end
  end

  if num ~= nil then
    local large_threshold = tonumber(cfg.large_threshold or cfg.value_large_threshold)
    local large_div = tonumber(cfg.large_div or cfg.value_large_div) or 1024
    local format_large = cfg.format_large or cfg.value_format_large
    if large_div == 0 then large_div = 1024 end

    if large_threshold and format_large and num >= large_threshold then
      local ok, formatted = pcall(string.format, format_large, num / large_div)
      if ok then
        text = formatted
      end
    elseif cfg.format then
      local ok, formatted = pcall(string.format, cfg.format, display_num or num)
      if ok then text = formatted end
    end
  end

  local min_v = tonumber(cfg.min) or tonumber(cfg.min_pct) or 0
  local max_v = tonumber(cfg.max) or tonumber(cfg.max_pct) or 100
  local pct = nil
  if num ~= nil and max_v > min_v then
    pct = clamp((num - min_v) / (max_v - min_v), 0, 1)
  end

  return text, num, pct
end

local function radius_value(theme, value, fallback)
  if type(value) == "string" then
    local tokens = theme and theme.tokens or {}
    return tonumber(tokens[value]) or tonumber(fallback) or 0
  end
  return tonumber(value) or tonumber(fallback) or 0
end

local resolve_rect

local function draw_round_rect(cr, x, y, w, h, r)
  local radius = math.max(0, math.min(r, math.min(w, h) / 2))
  if radius == 0 then
    cairo_rectangle(cr, x, y, w, h)
    return
  end
  cairo_new_sub_path(cr)
  cairo_arc(cr, x + w - radius, y + radius, radius, -math.pi / 2, 0)
  cairo_arc(cr, x + w - radius, y + h - radius, radius, 0, math.pi / 2)
  cairo_arc(cr, x + radius, y + h - radius, radius, math.pi / 2, math.pi)
  cairo_arc(cr, x + radius, y + radius, radius, math.pi, 1.5 * math.pi)
  cairo_close_path(cr)
end

local function draw_selective_round_rect(cr, x, y, w, h, r, corners)
  local radius = math.max(0, math.min(r, math.min(w, h) / 2))
  if radius == 0 then
    cairo_rectangle(cr, x, y, w, h)
    return
  end

  local tl = corners and corners.tl
  local tr = corners and corners.tr
  local br = corners and corners.br
  local bl = corners and corners.bl

  cairo_new_sub_path(cr)
  cairo_move_to(cr, x + (tl and radius or 0), y)
  cairo_line_to(cr, x + w - (tr and radius or 0), y)
  if tr then
    cairo_arc(cr, x + w - radius, y + radius, radius, -math.pi / 2, 0)
  else
    cairo_line_to(cr, x + w, y)
  end

  cairo_line_to(cr, x + w, y + h - (br and radius or 0))
  if br then
    cairo_arc(cr, x + w - radius, y + h - radius, radius, 0, math.pi / 2)
  else
    cairo_line_to(cr, x + w, y + h)
  end

  cairo_line_to(cr, x + (bl and radius or 0), y + h)
  if bl then
    cairo_arc(cr, x + radius, y + h - radius, radius, math.pi / 2, math.pi)
  else
    cairo_line_to(cr, x, y + h)
  end

  cairo_line_to(cr, x, y + (tl and radius or 0))
  if tl then
    cairo_arc(cr, x + radius, y + radius, radius, math.pi, 1.5 * math.pi)
  else
    cairo_line_to(cr, x, y)
  end
  cairo_close_path(cr)
end

local function fill_and_stroke(cr, fill, fill_a, stroke, stroke_a, stroke_w)
  set_rgba(cr, fill, fill_a)
  cairo_fill_preserve(cr)
  if stroke_w and stroke_w > 0 then
    set_rgba(cr, stroke, stroke_a)
    cairo_set_line_width(cr, stroke_w)
    cairo_stroke(cr)
  else
    cairo_new_path(cr)
  end
end

local function draw_shell(cr, x, y, w, h, radius, fill, stroke, stroke_w)
  draw_round_rect(cr, x, y, w, h, radius)
  fill_and_stroke(cr, fill, 1.0, stroke, 1.0, stroke_w)
end

local function draw_void_panel(cr, x, y, w, h, radius, roles, stroke_w)
  draw_round_rect(cr, x, y, w, h, radius)
  fill_and_stroke(cr, roles.bg_void, 1.0, roles.chassis_light, 1.0, stroke_w)
end

local function draw_selective_void_panel(cr, x, y, w, h, radius, corners, roles, stroke_w)
  draw_selective_round_rect(cr, x, y, w, h, radius, corners)
  fill_and_stroke(cr, roles.bg_void, 1.0, roles.chassis_light, 1.0, stroke_w)
end

local function draw_selective_fill_panel(cr, x, y, w, h, radius, corners, fill, alpha)
  draw_selective_round_rect(cr, x, y, w, h, radius, corners)
  fill_and_stroke(cr, fill, alpha or 1.0, nil, nil, 0)
end

local function draw_carved_shell(cr, shell, void_cfg, roles)
  draw_shell(cr, shell.x, shell.y, shell.w, shell.h, shell.radius, shell.fill, shell.fill, 0)
  if void_cfg.corners then
    draw_selective_void_panel(
      cr,
      void_cfg.x,
      void_cfg.y,
      void_cfg.w,
      void_cfg.h,
      void_cfg.radius,
      void_cfg.corners,
      roles,
      0
    )
  else
    draw_void_panel(cr, void_cfg.x, void_cfg.y, void_cfg.w, void_cfg.h, void_cfg.radius, roles, 0)
  end
end

local function draw_fill_rect(cr, x, y, w, h, fill, alpha)
  cairo_rectangle(cr, x, y, w, h)
  fill_and_stroke(cr, fill, alpha or 1.0, nil, nil, 0)
end

local function draw_gradient_triangle_right(cr, left_x, top_y, h, point_x, point_y, left_col, left_alpha, right_col, right_alpha)
  local pat = cairo_pattern_create_linear(left_x, point_y, point_x, point_y)
  cairo_pattern_add_color_stop_rgba(pat, 0, left_col[1] or 0, left_col[2] or 0, left_col[3] or 0, left_alpha or 1.0)
  cairo_pattern_add_color_stop_rgba(pat, 1, right_col[1] or 1, right_col[2] or 1, right_col[3] or 1, right_alpha or 1.0)
  cairo_set_source(cr, pat)
  cairo_new_path(cr)
  cairo_move_to(cr, left_x, top_y)
  cairo_line_to(cr, left_x, top_y + h)
  cairo_line_to(cr, point_x, point_y)
  cairo_close_path(cr)
  cairo_fill(cr)
  cairo_pattern_destroy(pat)
end

local function draw_gradient_triangle_left(cr, right_x, top_y, h, point_x, point_y, point_col, point_alpha, right_col, right_alpha)
  local pat = cairo_pattern_create_linear(point_x, point_y, right_x, point_y)
  cairo_pattern_add_color_stop_rgba(pat, 0, point_col[1] or 1, point_col[2] or 1, point_col[3] or 1, point_alpha or 1.0)
  cairo_pattern_add_color_stop_rgba(pat, 1, right_col[1] or 0, right_col[2] or 0, right_col[3] or 0, right_alpha or 1.0)
  cairo_set_source(cr, pat)
  cairo_new_path(cr)
  cairo_move_to(cr, right_x, top_y)
  cairo_line_to(cr, point_x, point_y)
  cairo_line_to(cr, right_x, top_y + h)
  cairo_close_path(cr)
  cairo_fill(cr)
  cairo_pattern_destroy(pat)
end

local function draw_env_left_extension(cr, x, y, cfg, theme, s)
  local roles = theme.lcars_roles
  local tokens = theme.tokens
  local shell_void = cfg.shell_void or {
    x = cfg.inset or 56,
    y = cfg.top_inset or cfg.inset or 56,
    width = cfg.weather_width or 1296,
    height = (cfg.header_height or 392) + (cfg.middle_height or 392) + (cfg.bottom_height or 272) + ((cfg.gutter or 16) * 2),
    radius = tokens.radius_panel,
  }

  local panel_x, top_y, panel_w, stack_h = resolve_rect(
    x,
    y,
    shell_void,
    s,
    { x = 0, y = 0, width = cfg.width, height = cfg.height }
  )

  local main_frame = cfg.main_frame or {
    x = (cfg.shell_void and cfg.shell_void.x or 56) + (cfg.gutter or 16),
    y = (cfg.shell_void and cfg.shell_void.y or 32) + (cfg.gutter or 16),
    width = (cfg.shell_void and cfg.shell_void.width or 1296) - ((cfg.gutter or 16) * 2),
    height = (cfg.shell_void and cfg.shell_void.height or 1260) - ((cfg.gutter or 16) * 2),
    center_x = true,
    center_y = true,
    radius = tokens.radius_panel,
    corners = { tl = true, tr = true, br = true, bl = true },
  }
  local frame_x = resolve_rect(
    x,
    y,
    main_frame,
    s,
    {
      x = (panel_x - x) / s,
      y = (top_y - y) / s,
      width = shell_void.width or 0,
      height = shell_void.height or 0,
    }
  )

  local left_ext = cfg.left_extension or {}
  if left_ext.enabled == false then return end

  local ext_h
  local ext_y
  if left_ext.center_y then
    ext_h = px((left_ext.height or 240) + (left_ext.height_adjust or 0), s)
    local mid_y = y + (px(cfg.height, s) / 2)
    ext_y = (mid_y - (ext_h / 2)) + px(left_ext.offset_y or 0, s)
  else
    ext_h = px((left_ext.height or 240) + (left_ext.height_adjust or 0), s)
    ext_y = y + px(left_ext.offset_y or 0, s)
  end
  local ext_x = x + px(left_ext.offset_x or 0, s)
  local ext_w = (frame_x - x) + px(left_ext.width_adjust or 0, s)
  if ext_w <= 0 or ext_h <= 0 then return end

  draw_fill_rect(
    cr,
    ext_x,
    ext_y,
    ext_w,
    ext_h,
    roles[left_ext.role or main_frame.role or "chassis_mid"] or roles.chassis_mid,
    left_ext.alpha or main_frame.alpha or 1.0
  )

  local function draw_env_extension_cutout(cutout)
    if not cutout or cutout.enabled == false then return end
    local cx, cy, cw, ch = resolve_rect(
      ext_x,
      ext_y,
      cutout,
      s,
      {
        x = 0,
        y = 0,
        width = ext_w / s,
        height = ext_h / s,
      }
    )
    if cw <= 0 or ch <= 0 then return end
    if cutout.corners then
      draw_selective_fill_panel(
        cr,
        cx,
        cy,
        cw,
        ch,
        px(radius_value(theme, cutout.radius, tokens.radius_outer), s),
        cutout.corners,
        roles.bg_void,
        1.0
      )
    else
      draw_fill_rect(cr, cx, cy, cw, ch, roles.bg_void, 1.0)
    end
  end

  draw_env_extension_cutout(left_ext.upper_cutout)
  draw_env_extension_cutout(left_ext.lower_cutout)
end

local function draw_fill_stroke_rect(cr, x, y, w, h, fill, fill_alpha, stroke, stroke_alpha, stroke_w)
  cairo_rectangle(cr, x, y, w, h)
  fill_and_stroke(cr, fill, fill_alpha or 1.0, stroke, stroke_alpha or 1.0, stroke_w or 0)
end

local function draw_fill_round_rect(cr, x, y, w, h, radius, fill, alpha)
  draw_round_rect(cr, x, y, w, h, radius)
  fill_and_stroke(cr, fill, alpha or 1.0, nil, nil, 0)
end

local function draw_fill_right_semicircle(cr, x, y, w, h, fill, alpha)
  local r = h / 2
  cairo_new_sub_path(cr)
  cairo_move_to(cr, x, y)
  cairo_line_to(cr, x, y + h)
  cairo_arc_negative(cr, x, y + r, r, math.pi / 2, -math.pi / 2)
  cairo_close_path(cr)
  fill_and_stroke(cr, fill, alpha or 1.0, nil, nil, 0)
end

local function draw_fill_left_semicircle(cr, x, y, w, h, fill, alpha)
  local r = h / 2
  cairo_new_sub_path(cr)
  cairo_move_to(cr, x + w, y)
  cairo_line_to(cr, x + w, y + h)
  cairo_arc(cr, x + w, y + r, r, math.pi / 2, 1.5 * math.pi)
  cairo_close_path(cr)
  fill_and_stroke(cr, fill, alpha or 1.0, nil, nil, 0)
end

local function draw_fill_triangle_down(cr, cx, top_y, w, h, fill, alpha)
  local half_w = w / 2
  cairo_new_sub_path(cr)
  cairo_move_to(cr, cx - half_w, top_y)
  cairo_line_to(cr, cx + half_w, top_y)
  cairo_line_to(cr, cx, top_y + h)
  cairo_close_path(cr)
  fill_and_stroke(cr, fill, alpha or 1.0, nil, nil, 0)
end

local function draw_fill_triangle_up(cr, cx, top_y, w, h, fill, alpha)
  local half_w = w / 2
  cairo_new_sub_path(cr)
  cairo_move_to(cr, cx - half_w, top_y + h)
  cairo_line_to(cr, cx + half_w, top_y + h)
  cairo_line_to(cr, cx, top_y)
  cairo_close_path(cr)
  fill_and_stroke(cr, fill, alpha or 1.0, nil, nil, 0)
end

local function draw_ring(cr, cx, cy, r, lw, col, alpha)
  set_rgba(cr, col, alpha or 1.0)
  cairo_set_line_width(cr, lw)
  cairo_arc(cr, cx, cy, r, 0, 2 * math.pi)
  cairo_stroke(cr)
end

local function draw_arc_stroke(cr, cx, cy, r, lw, start_angle_deg, end_angle_deg, col, alpha)
  set_rgba(cr, col, alpha or 1.0)
  cairo_set_line_width(cr, lw)
  cairo_arc(cr, cx, cy, r, math.rad(start_angle_deg or 0), math.rad(end_angle_deg or 0))
  cairo_stroke(cr)
end

local function draw_fill_circle(cr, cx, cy, r, fill, alpha)
  cairo_new_sub_path(cr)
  cairo_arc(cr, cx, cy, r, 0, 2 * math.pi)
  fill_and_stroke(cr, fill, alpha or 1.0, nil, nil, 0)
end

local function draw_rotated_fill_rect(cr, cx, cy, w, h, angle_deg, fill, alpha)
  cairo_save(cr)
  cairo_translate(cr, cx, cy)
  cairo_rotate(cr, math.rad(angle_deg or 0))
  cairo_rectangle(cr, 0, -(h / 2), w, h)
  fill_and_stroke(cr, fill, alpha or 1.0, nil, nil, 0)
  cairo_restore(cr)
end

local function draw_title(cr, cx, cy, txt, font, size, roles)
  draw_text_center_mid(cr, cx, cy, txt, font, size, roles.text_primary, 1.0)
end

local function resolve_font(theme, font_value, fallback)
  if type(font_value) == "string" then
    return (theme.fonts and theme.fonts[font_value]) or font_value or fallback
  end
  return fallback
end

local function rect_xy(base_x, base_y, cfg, s)
  return base_x + px(cfg.x or 0, s), base_y + px(cfg.y or 0, s)
end

local function rect_size(cfg, s)
  return px(cfg.width or 0, s), px(cfg.height or 0, s)
end

local function font_profile_for(theme, font_face)
  if type(font_face) ~= "string" then return nil end
  local family = font_face
  local colon = family:find(":")
  if colon then family = family:sub(1, colon - 1) end
  family = family:gsub("^%s+", ""):gsub("%s+$", "")
  local profiles = theme and theme.font_profiles
  if type(profiles) ~= "table" then return nil end
  return profiles[family]
end

local function font_y_offset(theme, font_face)
  local profile = font_profile_for(theme, font_face)
  return (profile and tonumber(profile.y_offset)) or 0
end

local function font_scaled_size(theme, font_face, font_size)
  local profile = font_profile_for(theme, font_face)
  local scale_f = (profile and tonumber(profile.size_scale)) or 1.0
  return (tonumber(font_size) or 0) * scale_f
end

local function text_bounds_left(cr, x, y, txt, font_face, font_size, theme)
  local baseline_y = y + font_y_offset(theme, font_face)
  local size = font_scaled_size(theme, font_face, font_size)
  cairo_select_font_face(cr, font_face, CAIRO_FONT_SLANT_NORMAL, CAIRO_FONT_WEIGHT_NORMAL)
  cairo_set_font_size(cr, size)
  local ext = cairo_text_extents_t:create()
  cairo_text_extents(cr, txt or "", ext)
  return x + ext.x_bearing, baseline_y + ext.y_bearing, ext.width, ext.height
end

local function text_bounds_center_mid(cr, x, y, txt, font_face, font_size, theme)
  local mid_y = y + font_y_offset(theme, font_face)
  local size = font_scaled_size(theme, font_face, font_size)
  cairo_select_font_face(cr, font_face, CAIRO_FONT_SLANT_NORMAL, CAIRO_FONT_WEIGHT_NORMAL)
  cairo_set_font_size(cr, size)
  local ext = cairo_text_extents_t:create()
  cairo_text_extents(cr, txt or "", ext)
  local baseline_y = mid_y + (ext.height / 2)
  return x - (ext.width / 2), baseline_y + ext.y_bearing, ext.width, ext.height
end

local function text_bounds_left_mid(cr, x, y, txt, font_face, font_size, theme)
  local mid_y = y + font_y_offset(theme, font_face)
  local size = font_scaled_size(theme, font_face, font_size)
  cairo_select_font_face(cr, font_face, CAIRO_FONT_SLANT_NORMAL, CAIRO_FONT_WEIGHT_NORMAL)
  cairo_set_font_size(cr, size)
  local ext = cairo_text_extents_t:create()
  cairo_text_extents(cr, txt or "", ext)
  local baseline_y = mid_y + (ext.height / 2)
  return x + ext.x_bearing, baseline_y + ext.y_bearing, ext.width, ext.height
end

local function draw_text_left_mid(cr, x, y, txt, font_face, font_size, col, alpha, theme)
  if txt == nil or txt == "" then return end
  local mid_y = y + font_y_offset(theme, font_face)
  local size = font_scaled_size(theme, font_face, font_size)
  set_rgba(cr, col, alpha)
  cairo_select_font_face(cr, font_face, CAIRO_FONT_SLANT_NORMAL, CAIRO_FONT_WEIGHT_NORMAL)
  cairo_set_font_size(cr, size)
  local ext = cairo_text_extents_t:create()
  cairo_text_extents(cr, txt, ext)
  cairo_move_to(cr, x, mid_y + (ext.height / 2))
  cairo_show_text(cr, txt)
end

local function draw_group_title(cr, base_x, base_y, cfg, font, theme, s)
  if not cfg then return end
  local roles = theme.lcars_roles
  local type_scale = theme.type
  local label_type = cfg.type or "group_title"
  local label_size = type_scale[label_type] or type_scale.group_title
  local label_role = roles[cfg.role or "text_primary"] or roles.text_primary
  local label_font = resolve_font(theme, cfg.font, font)
  local tx = base_x + px(cfg.x or 0, s)
  local ty = base_y + px(cfg.y or 0, s)
  local backer = cfg.backer or {}

  if backer.enabled then
    local bx, by, bw, bh
    if cfg.center then
      bx, by, bw, bh = text_bounds_center_mid(cr, tx, ty, cfg.text or "", label_font, label_size, theme)
    else
      bx, by, bw, bh = text_bounds_left(cr, tx, ty, cfg.text or "", label_font, label_size, theme)
    end
    local pad_x = px(backer.pad_x or 0, s)
    local pad_y = px(backer.pad_y or 0, s)
    local offset_x = px(backer.offset_x or 0, s)
    local offset_y = px(backer.offset_y or 0, s)
    local backer_role = roles[backer.role or "bg_void"] or roles.bg_void
    draw_fill_round_rect(
      cr,
      bx - pad_x + offset_x,
      by - pad_y + offset_y,
      bw + (pad_x * 2),
      bh + (pad_y * 2),
      px(radius_value(theme, backer.radius, 0), s),
      backer_role,
      backer.alpha or 1.0
    )
  end

  if cfg.center then
    draw_text_center_mid(cr, tx, ty, cfg.text or "", label_font, label_size, label_role, 1.0)
  else
    draw_text_left(cr, tx, ty, cfg.text or "", label_font, label_size, label_role, 1.0)
  end
end

local function section_label_cfg(theme, group_name, section_name, section)
  local labels = theme and theme.labels or {}
  local group = labels[group_name] or {}
  local sections = group.sections or {}
  local cfg = sections[section_name]
  return {
    text = (cfg and cfg.text) or "",
    font = cfg and cfg.font,
    x = (cfg and cfg.x) or 0,
    y = (cfg and cfg.y) or 0,
    anchor_x = cfg and cfg.anchor_x,
    anchor_y = cfg and cfg.anchor_y,
    role = (cfg and cfg.role) or "chassis_light",
    type = (cfg and cfg.type) or "panel_title",
    backer = (cfg and cfg.backer) or {},
  }
end

local function draw_left_label(cr, x, y, cfg, font, theme, s, default_text, default_role, default_type)
  if cfg and cfg.enabled == false then return end
  local roles = theme.lcars_roles
  local type_scale = theme.type
  local text = (cfg and cfg.text) or default_text or ""
  local role = roles[(cfg and cfg.role) or default_role or "chassis_light"] or roles.chassis_light
  local label_type = (cfg and cfg.type) or default_type or "panel_title"
  local label_font = resolve_font(theme, cfg and cfg.font, font)
  local size = type_scale[label_type] or type_scale.panel_title
  local tx = x + px((cfg and cfg.x) or 0, s)
  local ty = y + px((cfg and cfg.y) or 0, s)
  local backer = (cfg and cfg.backer) or {}
  local anchor_y = cfg and cfg.anchor_y
  local center = cfg and cfg.center

  if backer.enabled then
    local bx, by, bw, bh
    if center then
      bx, by, bw, bh = text_bounds_center_mid(cr, tx, ty, text, label_font, size, theme)
    elseif anchor_y == "middle" then
      bx, by, bw, bh = text_bounds_left_mid(cr, tx, ty, text, label_font, size, theme)
    else
      bx, by, bw, bh = text_bounds_left(cr, tx, ty, text, label_font, size, theme)
    end
    local pad_x = px(backer.pad_x or 0, s)
    local pad_y = px(backer.pad_y or 0, s)
    local offset_x = px(backer.offset_x or 0, s)
    local offset_y = px(backer.offset_y or 0, s)
    local backer_role = roles[backer.role or "bg_void"] or roles.bg_void
    draw_fill_round_rect(
      cr,
      bx - pad_x + offset_x,
      by - pad_y + offset_y,
      bw + (pad_x * 2),
      bh + (pad_y * 2),
      px(radius_value(theme, backer.radius, 0), s),
      backer_role,
      backer.alpha or 1.0
    )
  end

  if center then
    draw_text_center_mid(cr, tx, ty, text, label_font, size, role, 1.0)
  elseif anchor_y == "middle" then
    draw_text_left_mid(cr, tx, ty, text, label_font, size, role, 1.0, theme)
  else
    draw_text_left(cr, tx, ty, text, label_font, size, role, 1.0)
  end
end

local function draw_ops_primary_meter(cr, x, y, cfg, theme, s)
  if not cfg or cfg.enabled == false then return end

  local roles = theme.lcars_roles
  local type_scale = theme.type
  local left_void = cfg.left_void or {}
  local left = cfg.left_block or {}
  local stack = cfg.right_stack or {}

  local left_x = x + px(cfg.x or 0, s)
  local left_y = y + px(cfg.y or 0, s)
  local left_w = px(left.width or 96, s)
  local left_h = px(left.height or 72, s)
  if left_void.enabled ~= false then
    draw_fill_rect(
      cr,
      left_x + px(left_void.offset_x or 0, s),
      left_y + px(left_void.offset_y or 0, s),
      px(left_void.width or left.width or 96, s),
      left_h + px(left_void.height_adjust or 0, s),
      roles[left_void.role or "bg_void"] or roles.bg_void,
      left_void.alpha or 1.0
    )
  end
  draw_fill_rect(
    cr,
    left_x,
    left_y,
    left_w,
    left_h,
    roles[left.role or "chassis_light"] or roles.chassis_light,
    left.alpha or 1.0
  )

  local left_text = trim(left.text or "")
  if left.source and left.source ~= "" then
    left_text = select(1, resolve_metric_channel(left))
    if left_text == "" then
      left_text = trim(left.fallback_text or left.text or "")
    end
  end

  if left_text ~= "" then
    draw_text_center_mid(
      cr,
      left_x + (left_w / 2),
      left_y + (left_h / 2),
      left_text,
      resolve_font(theme, left.font, theme.fonts.title_b),
      type_scale[left.type or "data"] or type_scale.data,
      roles[left.text_role or "tone0"] or roles.tone0 or roles.chassis_dark,
      1.0
    )
  end

  local stack_x = left_x + left_w + px(cfg.gap_x or 8, s)
  local box_w = px(stack.width or 48, s)
  local box_h = px(stack.box_height or 34, s)
  local gap_y = px(stack.gap_y or 4, s)
  local top = stack.top or {}
  local bottom = stack.bottom or {}
  local stack_alpha = stack.alpha or 1.0
  local top_fill = roles[top.role or stack.role or "chassis_light"] or roles.chassis_light
  local top_alpha = top.alpha or stack_alpha
  local bottom_fill = roles[bottom.role or stack.role or "chassis_light"] or roles.chassis_light
  local bottom_alpha = bottom.alpha or stack_alpha
  local meter_line = cfg.meter_line or {}

  draw_fill_rect(cr, stack_x, left_y, box_w, box_h, top_fill, top_alpha)
  draw_fill_rect(cr, stack_x, left_y + box_h + gap_y, box_w, box_h, bottom_fill, bottom_alpha)

  if meter_line.enabled ~= false then
    local value_stack = meter_line.value_stack or {}
    local top_value = value_stack.top or {}
    local bottom_value = value_stack.bottom or {}
    local top_value_text, _, top_value_pct = resolve_metric_channel(top_value)
    local bottom_value_text, _, bottom_value_pct = resolve_metric_channel(bottom_value)
    local line_alpha = meter_line.alpha or 1.0
    local line_top = meter_line.top or {}
    local line_bottom = meter_line.bottom or {}
    local top_line_fill = roles[line_top.role or meter_line.role or "chassis_light"] or roles.chassis_light
    local top_line_alpha = line_top.alpha or line_alpha
    local bottom_line_fill = roles[line_bottom.role or meter_line.role or "chassis_light"] or roles.chassis_light
    local bottom_line_alpha = line_bottom.alpha or line_alpha
    local line_w = px(meter_line.length or 250, s)
    local line_h = px(meter_line.thickness or 1, s)
    local line_x = stack_x + box_w
    local top_line_y = (left_y + box_h) - line_h
    local bottom_line_y = left_y + box_h + gap_y
    draw_fill_rect(cr, line_x, top_line_y, line_w, line_h, top_line_fill, top_line_alpha)
    draw_fill_rect(cr, line_x, bottom_line_y, line_w, line_h, bottom_line_fill, bottom_line_alpha)

    local ticks = meter_line.ticks or {}
    if ticks.enabled ~= false then
      local tick_spacing = math.max(1, px(ticks.spacing or 8, s))
      local tick_len = px(ticks.length or 8, s)
      local tick_thick = px(ticks.thickness or 1, s)
      local tick_start = line_x + px(ticks.inset_start or 0, s)
      local tick_end = (line_x + line_w) - px(ticks.inset_end or 0, s)
      local tx = tick_start
      while tx <= tick_end do
        draw_fill_rect(cr, tx, top_line_y - tick_len, tick_thick, tick_len, top_line_fill, top_line_alpha)
        draw_fill_rect(cr, tx, bottom_line_y + line_h, tick_thick, tick_len, bottom_line_fill, bottom_line_alpha)
        tx = tx + tick_spacing
      end

      local triangles = meter_line.triangles or {}
      if triangles.enabled ~= false then
        local tri_w = px(triangles.width or 10, s)
        local tri_h = px(triangles.height or 12, s)
        local tri_gap = px(triangles.gap_y or 2, s)
        local tri_inset_start = px(triangles.inset_start or 4, s)
        local tri_inset_end = px(triangles.inset_end or 6, s)
        local tri_offset_x = px(triangles.offset_x or 0, s)
        local tri_fill = roles[triangles.role or "tone1"] or roles.tone1 or roles.accent
        local tri_alpha = triangles.alpha or 1.0
        local tri_min_x = tick_start + tri_inset_start
        local tri_max_x = tick_end - tri_inset_end
        local tri_span = tri_max_x - tri_min_x
        if tri_span < 0 then tri_span = 0 end
        local top_tri_cx = tri_max_x + tri_offset_x
        local bottom_tri_cx = tri_max_x + tri_offset_x
        if top_value_pct ~= nil then
          top_tri_cx = tri_min_x + (tri_span * top_value_pct) + tri_offset_x
        end
        if bottom_value_pct ~= nil then
          bottom_tri_cx = tri_min_x + (tri_span * bottom_value_pct) + tri_offset_x
        end
        top_tri_cx = clamp(top_tri_cx, tri_min_x, tri_max_x)
        bottom_tri_cx = clamp(bottom_tri_cx, tri_min_x, tri_max_x)
        local top_tri_y = top_line_y - tick_len - tri_gap - tri_h
        local bottom_tri_y = bottom_line_y + line_h + tick_len + tri_gap

        draw_fill_triangle_down(cr, top_tri_cx, top_tri_y, tri_w, tri_h, tri_fill, tri_alpha)
        draw_fill_triangle_up(cr, bottom_tri_cx, bottom_tri_y, tri_w, tri_h, tri_fill, tri_alpha)
      end
    end

    local end_cap = meter_line.end_cap or {}
    if end_cap.enabled ~= false then
      local cap_w = px(end_cap.thickness or meter_line.thickness or 4, s)
      local cap_h = px(end_cap.length or 35, s)
      local cap_x = line_x + line_w - cap_w
      local top_cap_y = top_line_y - cap_h + line_h
      local bottom_cap_y = bottom_line_y
      draw_fill_rect(cr, cap_x, top_cap_y, cap_w, cap_h, top_line_fill, top_line_alpha)
      draw_fill_rect(cr, cap_x, bottom_cap_y, cap_w, cap_h, bottom_line_fill, bottom_line_alpha)
      if value_stack.enabled ~= false then
        local value_x = cap_x + cap_w + px(value_stack.gap_x or 8, s)
        local value_w = px(value_stack.width or 64, s)
        local value_h = px(value_stack.box_height or 35, s)
        local value_gap = px(value_stack.gap_y or gap_y, s)
        local value_alpha = value_stack.alpha or 1.0
        local top_value_fill = roles[top_value.role or value_stack.role or "chassis_light"] or roles.chassis_light
        local top_value_alpha = top_value.alpha or value_alpha
        local bottom_value_fill = roles[bottom_value.role or value_stack.role or "chassis_light"] or roles.chassis_light
        local bottom_value_alpha = bottom_value.alpha or value_alpha
        local top_value_y = top_cap_y
        local bottom_value_y = top_cap_y + value_h + value_gap

        draw_fill_rect(cr, value_x, top_value_y, value_w, value_h, top_value_fill, top_value_alpha)
        draw_fill_rect(cr, value_x, bottom_value_y, value_w, value_h, bottom_value_fill, bottom_value_alpha)

        local semi_caps = value_stack.semi_caps or {}
        if semi_caps.enabled ~= false then
          local semi_gap = px(semi_caps.gap_x or 8, s)
          local semi_w = px(semi_caps.width or math.floor((value_stack.box_height or 35) / 2 + 0.5), s)
          local semi_alpha = semi_caps.alpha or value_alpha
          local semi_top = semi_caps.top or {}
          local semi_bottom = semi_caps.bottom or {}
          local semi_top_fill = roles[semi_top.role or semi_caps.role or value_stack.role or "chassis_light"] or roles.chassis_light
          local semi_top_alpha = semi_top.alpha or semi_alpha
          local semi_bottom_fill = roles[semi_bottom.role or semi_caps.role or value_stack.role or "chassis_light"] or roles.chassis_light
          local semi_bottom_alpha = semi_bottom.alpha or semi_alpha
          local semi_x = value_x + value_w + semi_gap

          draw_fill_right_semicircle(cr, semi_x, top_value_y, semi_w, value_h, semi_top_fill, semi_top_alpha)
          draw_fill_right_semicircle(cr, semi_x, bottom_value_y, semi_w, value_h, semi_bottom_fill, semi_bottom_alpha)
        end

        if top_value_text ~= "" then
          draw_text_center_mid(
            cr,
            value_x + (value_w / 2),
            top_value_y + (value_h / 2),
            top_value_text,
            resolve_font(theme, top_value.font, theme.fonts.title_b),
            type_scale[top_value.type or "technical"] or type_scale.technical,
            roles[top_value.text_role or "tone0"] or roles.tone0 or roles.chassis_dark,
            1.0
          )
        end

        if bottom_value_text ~= "" then
          draw_text_center_mid(
            cr,
            value_x + (value_w / 2),
            bottom_value_y + (value_h / 2),
            bottom_value_text,
            resolve_font(theme, bottom_value.font, theme.fonts.title_b),
            type_scale[bottom_value.type or "technical"] or type_scale.technical,
            roles[bottom_value.text_role or "tone0"] or roles.tone0 or roles.chassis_dark,
            1.0
          )
        end
      end
    end
  end

  if top.text and top.text ~= "" then
    draw_text_center_mid(
      cr,
      stack_x + (box_w / 2),
      left_y + (box_h / 2),
      top.text,
      resolve_font(theme, top.font, theme.fonts.title_b),
      type_scale[top.type or "technical"] or type_scale.technical,
      roles[top.text_role or "tone0"] or roles.tone0 or roles.chassis_dark,
      1.0
    )
  end

  if bottom.text and bottom.text ~= "" then
    draw_text_center_mid(
      cr,
      stack_x + (box_w / 2),
      left_y + box_h + gap_y + (box_h / 2),
      bottom.text,
      resolve_font(theme, bottom.font, theme.fonts.title_b),
      type_scale[bottom.type or "technical"] or type_scale.technical,
      roles[bottom.text_role or "tone0"] or roles.tone0 or roles.chassis_dark,
      1.0
    )
  end
end

local function draw_ops_stack_meter(cr, x, y, cfg, theme, s)
  if not cfg or cfg.enabled == false then return end

  local roles = theme.lcars_roles
  local type_scale = theme.type
  local left_void = cfg.left_void or {}
  local left = cfg.left_block or {}
  local stack = cfg.right_stack or {}
  local items = stack.items or {}

  local left_x = x + px(cfg.x or 0, s)
  local left_y = y + px(cfg.y or 0, s)
  local left_w = px(left.width or 96, s)
  local left_h = px(left.height or 180, s)
  if left_void.enabled ~= false then
    draw_fill_rect(
      cr,
      left_x + px(left_void.offset_x or 0, s),
      left_y + px(left_void.offset_y or 0, s),
      px(left_void.width or left.width or 96, s),
      left_h + px(left_void.height_adjust or 0, s),
      roles[left_void.role or "bg_void"] or roles.bg_void,
      left_void.alpha or 1.0
    )
  end
  draw_fill_rect(
    cr,
    left_x,
    left_y,
    left_w,
    left_h,
    roles[left.role or "chassis_light"] or roles.chassis_light,
    left.alpha or 1.0
  )

  if left.text and left.text ~= "" then
    draw_text_center_mid(
      cr,
      left_x + (left_w / 2),
      left_y + (left_h / 2),
      left.text,
      resolve_font(theme, left.font, theme.fonts.title_b),
      type_scale[left.type or "data"] or type_scale.data,
      roles[left.text_role or "tone0"] or roles.tone0 or roles.chassis_dark,
      1.0
    )
  end

  local stack_x = left_x + left_w + px(cfg.gap_x or 8, s)
  local box_w = px(stack.width or 48, s)
  local box_h = px(stack.box_height or 38, s)
  local gap_y = px(stack.gap_y or 1, s)
  local stack_alpha = stack.alpha or 1.0
  local meter_row = cfg.meter_row or {}
  local stack_void = cfg.stack_void or {}
  local stack_h = (#items > 0) and ((#items * box_h) + ((#items - 1) * gap_y)) or 0

  if stack_void.enabled ~= false and stack_h > 0 then
    draw_fill_rect(
      cr,
      stack_x + px(stack_void.offset_x or 0, s),
      left_y + px(stack_void.offset_y or 0, s),
      box_w + px(stack_void.width_adjust or 0, s),
      stack_h + px(stack_void.height_adjust or 0, s),
      roles[stack_void.role or "bg_void"] or roles.bg_void,
      stack_void.alpha or 1.0
    )
  end

  for i, item in ipairs(items) do
    local iy = left_y + ((i - 1) * (box_h + gap_y))
    local fill = roles[item.role or stack.role or "chassis_light"] or roles.chassis_light
    local alpha = item.alpha or stack_alpha
    draw_fill_rect(cr, stack_x, iy, box_w, box_h, fill, alpha)

    if item.text and item.text ~= "" then
      draw_text_center_mid(
        cr,
        stack_x + (box_w / 2),
        iy + (box_h / 2),
        item.text,
        resolve_font(theme, item.font, theme.fonts.title_b),
        type_scale[item.type or "label"] or type_scale.label,
        roles[item.text_role or "tone0"] or roles.tone0 or roles.chassis_dark,
        1.0
      )
    end

    if meter_row.enabled ~= false then
      local line_w = px(meter_row.length or 232, s)
      local line_h = px(meter_row.thickness or 4, s)
      local line_x = stack_x + box_w
      local line_y = (iy + box_h) - line_h
      draw_fill_rect(cr, line_x, line_y, line_w, line_h, fill, alpha)

      local ticks = meter_row.ticks or {}
      if ticks.enabled ~= false then
        local tick_spacing = math.max(1, px(ticks.spacing or 6, s))
        local tick_len = px(ticks.length or 4, s)
        local tick_thick = px(ticks.thickness or 2, s)
        local tick_start = line_x + px(ticks.inset_start or 0, s)
        local tick_end = (line_x + line_w) - px(ticks.inset_end or 0, s)
        local tx = tick_start
        while tx <= tick_end do
          draw_fill_rect(cr, tx, line_y - tick_len, tick_thick, tick_len, fill, alpha)
          tx = tx + tick_spacing
        end

        local triangle = meter_row.triangle or {}
        if triangle.enabled ~= false then
          local tri_w = px(triangle.width or 10, s)
          local tri_h = px(triangle.height or 10, s)
          local tri_gap = px(triangle.gap_y or 2, s)
          local tri_inset_start = px(triangle.inset_start or 10, s)
          local tri_inset_end = px(triangle.inset_end or 10, s)
          local tri_offset_x = px(triangle.offset_x or 0, s)
          local tri_fill = roles[triangle.role or "tone1"] or roles.tone1 or roles.accent
          local tri_alpha = triangle.alpha or 1.0
          local tri_min_x = tick_start + tri_inset_start
          local tri_max_x = tick_end - tri_inset_end
          local tri_cx = tri_max_x + tri_offset_x
          if tri_cx < tri_min_x then tri_cx = tri_min_x end
          if tri_cx > tri_max_x then tri_cx = tri_max_x end
          local tri_y = line_y - tick_len - tri_gap - tri_h
          draw_fill_triangle_down(cr, tri_cx, tri_y, tri_w, tri_h, tri_fill, tri_alpha)
        end
      end

      local end_cap = meter_row.end_cap or {}
      if end_cap.enabled ~= false then
        local cap_w = px(end_cap.thickness or meter_row.thickness or 4, s)
        local cap_h = px(end_cap.length or box_h, s)
        local cap_x = line_x + line_w - cap_w
        local cap_y = line_y - cap_h + line_h
        draw_fill_rect(cr, cap_x, cap_y, cap_w, cap_h, fill, alpha)

        local value_box = meter_row.value_box or {}
        if value_box.enabled ~= false then
          local value_x = cap_x + cap_w + px(value_box.gap_x or 8, s)
          local value_w = px(value_box.width or 64, s)
          local value_h = px(value_box.height or box_h, s)
          local value_y = cap_y
          local value_fill = roles[item.value_role or value_box.role or item.role or stack.role or "chassis_light"] or roles.chassis_light
          local value_alpha = item.value_alpha or value_box.alpha or 1.0

          draw_fill_rect(cr, value_x, value_y, value_w, value_h, value_fill, value_alpha)

          local semi_caps = value_box.semi_caps or {}
          if semi_caps.enabled ~= false then
            local semi_gap = px(semi_caps.gap_x or 8, s)
            local semi_w = px(semi_caps.width or math.floor((value_box.height or box_h) / 2 + 0.5), s)
            local semi_x = value_x + value_w + semi_gap
            local semi_fill = roles[item.semi_role or semi_caps.role or item.value_role or item.role or stack.role or "chassis_light"] or roles.chassis_light
            local semi_alpha = item.semi_alpha or semi_caps.alpha or value_alpha
            draw_fill_right_semicircle(cr, semi_x, value_y, semi_w, value_h, semi_fill, semi_alpha)
          end

          if item.value_text and item.value_text ~= "" then
            draw_text_center_mid(
              cr,
              value_x + (value_w / 2),
              value_y + (value_h / 2),
              item.value_text,
              resolve_font(theme, item.value_font or value_box.font, theme.fonts.title_b),
              type_scale[item.value_type or value_box.type or "data"] or type_scale.data,
              roles[item.value_text_role or value_box.text_role or "tone0"] or roles.tone0 or roles.chassis_dark,
              1.0
            )
          end
        end
      end
    end
  end
end

local function draw_ops_right_boxes(cr, x, y, cfg, theme, s, ref_left_cfg)
  if not cfg or cfg.enabled == false then return end

  local roles = theme.lcars_roles
  local type_scale = theme.type
  local items = cfg.items or {}
  if #items == 0 then return end

  local box_x = x + px(cfg.x or 0, s)
  local box_y = y + px(cfg.y or 0, s)
  local box_w = px(cfg.box_width or 96, s)
  local default_h = px(cfg.box_height or 35, s)
  local gap_tight = px(cfg.gap_tight or 1, s)
  local gap_group = px(cfg.gap_group or 16, s)
  local label_col = cfg.label_column or {}
  local void_x, void_y, void_w, void_h

  local total_h = 0
  for i, item in ipairs(items) do
    local item_h = px(item.height or cfg.box_height or 35, s)
    total_h = total_h + item_h
    if i < #items then
      local gap_after = item.gap_after or "tight"
      total_h = total_h + ((gap_after == "group") and gap_group or gap_tight)
    end
  end

  local void_cfg = cfg.void or {}
  if void_cfg.enabled ~= false then
    void_x = box_x + px(void_cfg.offset_x or -1, s)
    void_y = box_y + px(void_cfg.offset_y or -8, s)
    void_w = px(void_cfg.width or 98, s)

    if ref_left_cfg and void_cfg.match_left ~= false then
      local ref_left = ref_left_cfg.left_block or {}
      local ref_void = ref_left_cfg.left_void or {}
      local ref_left_h = px(ref_left.height or 72, s)
      void_y = y + px((ref_left_cfg.y or 0) + (ref_void.offset_y or -8), s)
      void_h = ref_left_h + px(ref_void.height_adjust or 0, s) + px(void_cfg.height_adjust or 0, s)
    else
      local pad_top = px(void_cfg.pad_top or 8, s)
      local pad_bottom = px(void_cfg.pad_bottom or 8, s)
      void_h = total_h + pad_top + pad_bottom + px(void_cfg.height_adjust or 0, s)
    end

    draw_fill_rect(
      cr,
      void_x,
      void_y,
      void_w,
      void_h,
      roles[void_cfg.role or "bg_void"] or roles.bg_void,
      void_cfg.alpha or 1.0
    )
  end

  local cy = box_y
  for i, item in ipairs(items) do
    local item_h = px(item.height or cfg.box_height or 35, s)
    local fill_role = item.role or "chassis_light"
    local fill = roles[fill_role] or roles.chassis_light
    local alpha = item.alpha or cfg.alpha or 1.0

    if item.label and item.label ~= "" then
      local marker_w = px(label_col.marker_width or 18, s)
      local marker_h = px(label_col.marker_height or item_h, s)
      local marker_x = x + px(label_col.marker_x or 500, s)
      local marker_y = cy + ((item_h - marker_h) / 2) + px(label_col.marker_offset_y or 0, s)
      local marker_fill = roles[item.marker_role or label_col.marker_role or fill_role] or fill
      local marker_alpha = item.marker_alpha or label_col.marker_alpha or alpha
      local text_x = x + px(label_col.text_right_x or ((cfg.x or 0) - 16), s)
      local text_y = cy + (item_h / 2) + px(label_col.text_offset_y or 0, s)
      local text_role = roles[item.label_role or label_col.text_role or "tone4"] or roles.tone4 or roles.text_primary

      draw_fill_left_semicircle(cr, marker_x, marker_y, marker_w, marker_h, marker_fill, marker_alpha)
      draw_text_right_mid(
        cr,
        text_x,
        text_y,
        item.label,
        resolve_font(theme, item.label_font or label_col.font, theme.fonts.title_b),
        type_scale[item.label_type or label_col.type or "label"] or type_scale.label,
        text_role,
        item.label_alpha or label_col.text_alpha or 1.0
      )
    end

    draw_fill_rect(cr, box_x, cy, box_w, item_h, fill, alpha)

    local text_role_name = item.text_role
    if not text_role_name then
      if fill_role == "chassis_dark" or fill_role == "tone0" or fill_role == "tone2" then
        text_role_name = "tone4"
      else
        text_role_name = "tone0"
      end
    end

    if item.text and item.text ~= "" then
      draw_text_center_mid(
        cr,
        box_x + (box_w / 2),
        cy + (item_h / 2),
        item.text,
        resolve_font(theme, item.font, theme.fonts.title_b),
        type_scale[item.type or "data"] or type_scale.data,
        roles[text_role_name] or roles.tone0 or roles.chassis_dark,
        1.0
      )
    end

    if i < #items then
      local gap_after = item.gap_after or "tight"
      cy = cy + item_h + ((gap_after == "group") and gap_group or gap_tight)
    end
  end

  local fill_shape = cfg.fill_shape or {}
  if fill_shape.enabled ~= false and void_x and void_y and void_w and void_h then
    local fill_x = box_x + px(fill_shape.offset_x or 0, s)
    local fill_y = box_y + total_h + px(fill_shape.gap_top or 8, s) + px(fill_shape.offset_y or 0, s)
    local fill_w = px(fill_shape.width or cfg.box_width or 144, s)
    local fill_bottom = void_y + void_h - px(fill_shape.gap_bottom or 8, s)
    local fill_h = fill_bottom - fill_y + px(fill_shape.height_adjust or 0, s)
    if fill_h > 0 then
      draw_fill_rect(
        cr,
        fill_x,
        fill_y,
        fill_w,
        fill_h,
        roles[fill_shape.role or "chassis_light"] or roles.chassis_light,
        fill_shape.alpha or 1.0
      )
      if fill_shape.text and fill_shape.text ~= "" then
        draw_text_center_mid(
          cr,
          fill_x + (fill_w / 2),
          fill_y + (fill_h / 2),
          fill_shape.text,
          resolve_font(theme, fill_shape.font, theme.fonts.title_b),
          type_scale[fill_shape.type or "panel_title"] or type_scale.panel_title,
          roles[fill_shape.text_role or "tone0"] or roles.tone0 or roles.chassis_dark,
          1.0
        )
      end
    end
  end
end

local function draw_ops_bottom_box(cr, x, y, cfg, theme, s)
  if not cfg or cfg.enabled == false then return end

  local roles = theme.lcars_roles
  local type_scale = theme.type
  local bx = x + px(cfg.x or 0, s)
  local by = y + px(cfg.y or 0, s)
  local bw = px(cfg.width or 152, s)
  local bh = px(cfg.height or 35, s)
  local fill = roles[cfg.role or "chassis_light"] or roles.chassis_light
  local fill_alpha = cfg.alpha or 1.0
  local stroke = roles[cfg.stroke_role or "bg_void"] or roles.bg_void
  local stroke_alpha = cfg.stroke_alpha or 1.0
  local stroke_w = px(cfg.stroke_width or 8, s)

  draw_fill_stroke_rect(cr, bx, by, bw, bh, fill, fill_alpha, stroke, stroke_alpha, stroke_w)

  if cfg.text and cfg.text ~= "" then
    local text_size = tonumber(cfg.size) or type_scale[cfg.type or "data"] or type_scale.data
    draw_text_center_mid(
      cr,
      bx + (bw / 2),
      by + (bh / 2),
      cfg.text,
      resolve_font(theme, cfg.font, theme.fonts.title_b),
      text_size,
      roles[cfg.text_role or "tone0"] or roles.tone0 or roles.chassis_dark,
      1.0
    )
  end
end

resolve_rect = function(base_x, base_y, cfg, s, parent)
  local x = cfg.x or 0
  local y = cfg.y or 0
  local w = cfg.width or 0
  local h = cfg.height or 0

  if parent then
    local inset_left = tonumber(cfg.inset_left)
    local inset_right = tonumber(cfg.inset_right)
    local inset_top = tonumber(cfg.inset_top)
    local inset_bottom = tonumber(cfg.inset_bottom)

    if inset_left ~= nil then
      x = parent.x + inset_left
    end
    if inset_top ~= nil then
      y = parent.y + inset_top
    end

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

local function draw_ops_group(cr, x, y, cfg, theme, s, suite_center_x, suite_center_y)
  local roles = theme.lcars_roles
  local tokens = theme.tokens
  local type_scale = theme.type
  local font_group = theme.fonts.title
  local font_panel = theme.fonts.title_b
  local ops_labels = ((theme.labels or {}).operations or {})
  local shell_void = cfg.shell_void or {
    x = cfg.inset or 56,
    y = cfg.top_inset or cfg.inset or 56,
    width = cfg.frame_width or 800,
    height = (cfg.frame_height or 476) * 2 + (cfg.middle_height or 240) + ((cfg.gutter or 8) * 2),
    radius = tokens.radius_panel,
  }

  local shell_void_x, shell_void_y, shell_void_w, shell_void_h = resolve_rect(
    x,
    y,
    shell_void,
    s,
    { x = 0, y = 0, width = cfg.width, height = cfg.height }
  )

  draw_carved_shell(
    cr,
    {
      x = x,
      y = y,
      w = px(cfg.width, s),
      h = px(cfg.height, s),
      radius = px(radius_value(theme, cfg.outer_radius, tokens.radius_outer), s),
      fill = roles.chassis_dark,
    },
    {
      x = shell_void_x,
      y = shell_void_y,
      w = shell_void_w,
      h = shell_void_h,
      radius = px(radius_value(theme, shell_void.radius, tokens.radius_panel), s),
    },
    roles
  )

  local right_gap = cfg.right_edge_gap or {}
  if right_gap.enabled ~= false then
    local system = cfg.sections and cfg.sections.system or {}
    local network = cfg.sections and cfg.sections.network or {}
    local gap_x = shell_void_x + shell_void_w + px(right_gap.offset_x or 0, s)
    local gap_w = (x + px(cfg.width, s)) - gap_x + px(right_gap.width_adjust or 0, s)
    local gap_h
    local gap_y
    if right_gap.center_y then
      gap_h = px((right_gap.height or 0) + (right_gap.height_adjust or 0), s)
      local mid_y = y + (px(cfg.height, s) / 2)
      gap_y = (mid_y - (gap_h / 2)) + px(right_gap.offset_y or 0, s)
    else
      gap_y = y + px((system.y or 0) + (system.height or 0) + (right_gap.offset_y or 0), s)
      gap_h = px((network.y or 0) - ((system.y or 0) + (system.height or 0)) + (right_gap.height_adjust or 0), s)
    end
    draw_fill_rect(cr, gap_x, gap_y, gap_w, gap_h, roles.bg_void, 1.0)
  end

  local function draw_ops_section(name, section)
    local sx, sy, sw, sh = resolve_rect(
      x,
      y,
      section,
      s,
      {
        x = (shell_void_x - x) / s,
        y = (shell_void_y - y) / s,
        width = shell_void.width or 0,
        height = shell_void.height or 0,
      }
    )
    local void_cfg = section.void or {}
    local vx, vy, vw, vh = resolve_rect(
      x,
      y,
      void_cfg,
      s,
      {
        x = (sx - x) / s,
        y = (sy - y) / s,
        width = section.width or 0,
        height = section.height or 0,
      }
    )

    if section.corners then
      draw_selective_fill_panel(
        cr,
        sx,
        sy,
        sw,
        sh,
        px(radius_value(theme, section.radius, tokens.radius_panel), s),
        section.corners,
        roles[section.fill_role or "chassis_mid"] or roles.chassis_mid,
        section.fill_alpha or 1.0
      )
    else
      draw_fill_rect(
        cr,
        sx,
        sy,
        sw,
        sh,
        roles[section.fill_role or "chassis_mid"] or roles.chassis_mid,
        section.fill_alpha or 1.0
      )
    end
    if void_cfg.corners then
      draw_selective_fill_panel(
        cr,
        vx,
        vy,
        vw,
        vh,
        px(radius_value(theme, void_cfg.radius, tokens.radius_panel), s),
        void_cfg.corners,
        roles.bg_void,
        1.0
      )
    else
      draw_fill_rect(cr, vx, vy, vw, vh, roles.bg_void, 1.0)
    end

    if name == "time" then
      local ext = section.right_extension or {}
      if ext.enabled ~= false then
        local ext_x = sx + sw + px(ext.offset_x or 0, s)
        local ext_y = sy + px(ext.offset_y or 0, s)
        local ext_w = (x + px(cfg.width, s)) - ext_x + px(ext.width_adjust or 0, s)
        local ext_h = sh + px(ext.height_adjust or 0, s)

        if ext_w > 0 and ext_h > 0 then
          draw_fill_rect(
            cr,
            ext_x,
            ext_y,
            ext_w,
            ext_h,
            roles[ext.role or section.fill_role or "chassis_light"] or roles.chassis_light,
            ext.alpha or section.fill_alpha or 1.0
          )

          local function draw_extension_cutout(cutout)
            if not cutout or cutout.enabled == false then return end
            local cx, cy, cw, ch = resolve_rect(
              ext_x,
              ext_y,
              cutout,
              s,
              {
                x = 0,
                y = 0,
                width = ext_w / s,
                height = ext_h / s,
              }
            )
            if cw <= 0 or ch <= 0 then return end
            if cutout.corners then
              draw_selective_fill_panel(
                cr,
                cx,
                cy,
                cw,
                ch,
                px(radius_value(theme, cutout.radius, tokens.radius_outer), s),
                cutout.corners,
                roles.bg_void,
                1.0
              )
            else
              draw_fill_rect(cr, cx, cy, cw, ch, roles.bg_void, 1.0)
            end
          end

          draw_extension_cutout(ext.upper_cutout)
          draw_extension_cutout(ext.lower_cutout)
        end
      end
    end

    local label_cfg = section_label_cfg(theme, "operations", name, section)
    local label_font = resolve_font(theme, label_cfg.font, font_panel)
    local label_role = roles[label_cfg.role or "chassis_light"] or roles.chassis_light
    local label_type = label_cfg.type or "panel_title"
    local label_size = type_scale[label_type] or type_scale.panel_title
    local anchor_x = label_cfg.anchor_x
    local anchor_y = label_cfg.anchor_y
    local label_x
    if anchor_x == "suite_center" then
      label_x = (suite_center_x or 0) + px(label_cfg.x or 0, s)
    else
      label_x = sx + px(label_cfg.x or 16, s)
    end
    local label_y
    if anchor_y == "suite_center" then
      label_y = (suite_center_y or 0) + px(label_cfg.y or 0, s)
    elseif anchor_y == "section_center" then
      label_y = sy + (sh / 2) + px(label_cfg.y or 0, s)
    else
      label_y = sy + px(label_cfg.y or 28, s)
    end
    local backer = label_cfg.backer or {}
    if backer.enabled then
      local bx, by, bw, bh
      if anchor_x == "suite_center" and anchor_y == "suite_center" then
        bx, by, bw, bh = text_bounds_center_mid(cr, label_x, label_y, label_cfg.text or "", label_font, label_size, theme)
      elseif anchor_y == "suite_center" or anchor_y == "section_center" then
        bx, by, bw, bh = text_bounds_left_mid(cr, label_x, label_y, label_cfg.text or "", label_font, label_size, theme)
      else
        bx, by, bw, bh = text_bounds_left(cr, label_x, label_y, label_cfg.text or "", label_font, label_size, theme)
      end
      local pad_x = px(backer.pad_x or 0, s)
      local pad_y = px(backer.pad_y or 0, s)
      local offset_x = px(backer.offset_x or 0, s)
      local offset_y = px(backer.offset_y or 0, s)
      local backer_role = roles[backer.role or "bg_void"] or roles.bg_void
      draw_fill_round_rect(
        cr,
        bx - pad_x + offset_x,
        by - pad_y + offset_y,
        bw + (pad_x * 2),
        bh + (pad_y * 2),
        px(radius_value(theme, backer.radius, 0), s),
        backer_role,
        backer.alpha or 1.0
      )
    end
    if anchor_x == "suite_center" and anchor_y == "suite_center" then
      draw_text_center_mid(cr, label_x, label_y, label_cfg.text or "", label_font, label_size, label_role, 1.0)
    elseif anchor_y == "suite_center" or anchor_y == "section_center" then
      draw_text_left_mid(cr, label_x, label_y, label_cfg.text or "", label_font, label_size, label_role, 1.0, theme)
    else
      draw_text_left(
        cr,
        label_x,
        label_y,
        label_cfg.text or "",
        label_font,
        label_size,
        label_role,
        1.0
      )
    end
  end

  draw_ops_section("system", cfg.sections.system)
  draw_ops_section("time", cfg.sections.time)
  draw_ops_section("network", cfg.sections.network)

  draw_group_title(
    cr,
    x,
    y,
    ops_labels.title or {
      text = "OPERATIONS",
      x = (cfg.width or 0) / 2,
      y = (cfg.top_inset or cfg.inset or 56) / 2,
      center = true,
      role = "text_primary",
      type = "group_title",
    },
    font_group,
    theme,
    s
  )
end

local function draw_core_group(cr, x, y, cfg, theme, s)
  local roles = theme.lcars_roles
  local tokens = theme.tokens
  local type_scale = theme.type
  local outer_radius = radius_value(theme, cfg.outer_radius, tokens.radius_outer)
  local outer_band = px(cfg.outer_band or 24, s)
  local core_labels = ((theme.labels or {}).core or {})
  local core_data = ((theme.data or {}).core or {})
  local plate_labels = core_data.plate_labels or {}
  local orb_cfg = core_data.orb or {}
  local orb_glow = orb_cfg.glow or {}
  local lanes = core_data.lanes or {}
  local pf_cache = pfsense.read_cache()
  local pf_online = (tonumber(pf_cache.fetched_at) or 0) > 0
    and not pf_cache.ssh_tripped
    and (pf_cache.ssh_status == nil or pf_cache.ssh_status == "" or pf_cache.ssh_status == "OK")
  local lane_labels = lanes.labels or { "H", "I", "W", "A", "C" }
  local center_plate = cfg.center_plate or {}
  local center_plate_tail = cfg.center_plate_tail or {}
  local center_plate_triangle = cfg.center_plate_triangle or {}
  local center_plate_right = cfg.center_plate_right or {}
  local center_plate_tail_right = cfg.center_plate_tail_right or {}
  local center_plate_triangle_right = cfg.center_plate_triangle_right or {}
  local shell_void = cfg.shell_void or {
    x = cfg.inset or 24,
    y = cfg.top_inset or 40,
    width = (cfg.width or 440) - ((cfg.inset or 24) * 2),
    height = (cfg.height or 1152) - ((cfg.top_inset or 40) + 64),
    radius = tokens.radius_panel,
  }

  -- The Core outline is a heavier outside-only band, not a centered stroke.
  draw_shell(
    cr,
    x - outer_band,
    y - outer_band,
    px(cfg.width, s) + (outer_band * 2),
    px(cfg.height, s) + (outer_band * 2),
    px(outer_radius, s) + outer_band,
    roles.chassis_dark,
    roles.chassis_dark,
    0
  )

  local chamber_x, chamber_y, chamber_w, chamber_h = resolve_rect(
    x,
    y,
    shell_void,
    s,
    { x = 0, y = 0, width = cfg.width, height = cfg.height }
  )

  draw_carved_shell(
    cr,
    {
      x = x,
      y = y,
      w = px(cfg.width, s),
      h = px(cfg.height, s),
      radius = px(outer_radius, s),
      fill = roles.chassis_mid,
    },
    {
      x = chamber_x,
      y = chamber_y,
      w = chamber_w,
      h = chamber_h,
      radius = px(radius_value(theme, shell_void.radius, tokens.radius_panel), s),
    },
    roles
  )

  local void_stroke = {}
  do
    local scaffold_void_stroke = cfg.void_stroke or {}
    for k, v in pairs(scaffold_void_stroke) do
      void_stroke[k] = v
    end
    local core_data = (((theme or {}).data or {}).core or {})
    local data_void_stroke = core_data.void_stroke or {}
    for k, v in pairs(data_void_stroke) do
      void_stroke[k] = v
    end
  end
  if void_stroke.enabled ~= false and (void_stroke.width or 0) > 0 then
    local stroke_w = px(void_stroke.width or 4, s)
    local stroke_alpha = void_stroke.alpha or 1.0
    local stroke_col = roles[void_stroke.role or "chassis_light"] or roles.chassis_light
    local shell_r = px(radius_value(theme, shell_void.radius, tokens.radius_outer), s)
    draw_round_rect(
      cr,
      chamber_x,
      chamber_y,
      chamber_w,
      chamber_h,
      shell_r
    )
    set_rgba(cr, stroke_col, stroke_alpha)
    cairo_set_line_width(cr, stroke_w)
    cairo_stroke(cr)

    if void_stroke.side_gradient_enabled ~= false then
      local side_center = roles[void_stroke.side_gradient_center_role or "energy"] or roles.energy or roles.white
      local side_outer = roles[void_stroke.side_gradient_outer_role or "white"] or roles.white
      local side_center_alpha = void_stroke.side_gradient_center_alpha or stroke_alpha
      local side_outer_alpha = void_stroke.side_gradient_outer_alpha or stroke_alpha
      local span = clamp(tonumber(void_stroke.side_gradient_span) or 0.75, 0, 1)
      local margin = (1 - span) / 2
      local y1 = chamber_y + shell_r
      local y2 = chamber_y + chamber_h - shell_r
      local left_x = chamber_x
      local right_x = chamber_x + chamber_w

      local function stroke_side_gradient(xpos)
        local pat = cairo_pattern_create_linear(xpos, y1, xpos, y2)
        cairo_pattern_add_color_stop_rgba(pat, 0.00, side_outer[1] or 1, side_outer[2] or 1, side_outer[3] or 1, side_outer_alpha)
        cairo_pattern_add_color_stop_rgba(pat, margin, side_outer[1] or 1, side_outer[2] or 1, side_outer[3] or 1, side_outer_alpha)
        cairo_pattern_add_color_stop_rgba(pat, 0.50, side_center[1] or 1, side_center[2] or 1, side_center[3] or 1, side_center_alpha)
        cairo_pattern_add_color_stop_rgba(pat, 1.0 - margin, side_outer[1] or 1, side_outer[2] or 1, side_outer[3] or 1, side_outer_alpha)
        cairo_pattern_add_color_stop_rgba(pat, 1.00, side_outer[1] or 1, side_outer[2] or 1, side_outer[3] or 1, side_outer_alpha)
        cairo_move_to(cr, xpos, y1)
        cairo_line_to(cr, xpos, y2)
        cairo_set_source(cr, pat)
        cairo_set_line_width(cr, stroke_w)
        cairo_stroke(cr)
        cairo_pattern_destroy(pat)
      end

      stroke_side_gradient(left_x)
      stroke_side_gradient(right_x)
    end
  end

  draw_group_title(
    cr,
    x,
    y,
    core_labels.title or {
      text = "CENTRAL CORE",
      x = (cfg.width or 0) / 2,
      y = (cfg.top_inset or cfg.inset or 24) / 2,
      center = true,
      role = "text_primary",
      type = "panel_title",
    },
    theme.fonts.title_b,
    theme,
    s
  )

  local orb_x = x + px(cfg.width / 2, s)
  local orb_y = y + px(cfg.height / 2, s)

  local center_band = cfg.center_band or {}
  if center_band.enabled ~= false then
    local band_w = px(center_band.width or 24, s)
    local band_h = px(center_band.height or 406, s)
    if band_w > 0 and band_h > 0 then
      local band_x = orb_x - (band_w / 2) + px(center_band.offset_x or 0, s)
      local band_y = orb_y - band_h + px(center_band.offset_y or 0, s)
      local near_col = roles[center_band.gradient_near_role or "white"] or roles.white
      local far_col = roles[center_band.gradient_far_role or "bg_void"] or roles.bg_void
      local pat = cairo_pattern_create_linear(band_x, band_y, band_x, band_y + band_h)
      cairo_pattern_add_color_stop_rgba(
        pat, 0,
        far_col[1] or 0, far_col[2] or 0, far_col[3] or 0,
        center_band.gradient_far_alpha or 0.2
      )
      cairo_pattern_add_color_stop_rgba(
        pat, 1,
        near_col[1] or 1, near_col[2] or 1, near_col[3] or 1,
        center_band.gradient_near_alpha or 1.0
      )
      cairo_rectangle(cr, band_x, band_y, band_w, band_h)
      cairo_set_source(cr, pat)
      cairo_fill(cr)
      cairo_pattern_destroy(pat)
      set_rgba(cr, roles[center_band.stroke_role or "chassis_dark"] or roles.chassis_dark, center_band.stroke_alpha or 1.0)
      cairo_set_line_width(cr, px(center_band.stroke_width or 2, s))
      cairo_new_path(cr)
      cairo_move_to(cr, band_x, band_y)
      cairo_line_to(cr, band_x, band_y + band_h)
      cairo_move_to(cr, band_x + band_w, band_y)
      cairo_line_to(cr, band_x + band_w, band_y + band_h)
      cairo_stroke(cr)
    end
  end

  local center_band_bottom = cfg.center_band_bottom or {}
  if center_band_bottom.enabled ~= false and center_band.enabled ~= false then
    local band_w = px(center_band.width or 24, s)
    local band_h = px(center_band_bottom.height or center_band.height or 406, s)
    if band_w > 0 and band_h > 0 then
      local band_x = orb_x - (band_w / 2) + px((center_band.offset_x or 0) + (center_band_bottom.offset_x or 0), s)
      local band_y = orb_y + px((center_band.offset_y or 0) + (center_band_bottom.offset_y or 0), s)
      local near_col = roles[center_band.gradient_near_role or "white"] or roles.white
      local far_col = roles[center_band.gradient_far_role or "bg_void"] or roles.bg_void
      local pat = cairo_pattern_create_linear(band_x, band_y, band_x, band_y + band_h)
      cairo_pattern_add_color_stop_rgba(
        pat, 0,
        near_col[1] or 1, near_col[2] or 1, near_col[3] or 1,
        center_band.gradient_near_alpha or 1.0
      )
      cairo_pattern_add_color_stop_rgba(
        pat, 1,
        far_col[1] or 0, far_col[2] or 0, far_col[3] or 0,
        center_band.gradient_far_alpha or 0.2
      )
      cairo_rectangle(cr, band_x, band_y, band_w, band_h)
      cairo_set_source(cr, pat)
      cairo_fill(cr)
      cairo_pattern_destroy(pat)
      set_rgba(cr, roles[center_band.stroke_role or "chassis_dark"] or roles.chassis_dark, center_band.stroke_alpha or 1.0)
      cairo_set_line_width(cr, px(center_band.stroke_width or 2, s))
      cairo_new_path(cr)
      cairo_move_to(cr, band_x, band_y)
      cairo_line_to(cr, band_x, band_y + band_h)
      cairo_move_to(cr, band_x + band_w, band_y)
      cairo_line_to(cr, band_x + band_w, band_y + band_h)
      cairo_stroke(cr)
    end
  end

  local label_y = y + px(cfg.height - (lanes.label_bottom_offset or 34), s)
  local lane_span = px(cfg.width - ((lanes.inset_x or 36) * 2), s)
  local lane_start = x + px(lanes.inset_x or 36, s)
  local lane_step = lane_span / (#lane_labels - 1)
  local lane_top_y = chamber_y + px(lanes.line_top_inset or 14, s)
  local lane_bottom_y = chamber_y + chamber_h - px(lanes.line_bottom_inset or 32, s)
  local lane_center_y = orb_y
  local flare_enabled = lanes.flare_enabled ~= false
  local base_offsets = lanes.base_offsets or {}
  local flare_offsets = lanes.flare_offsets or {}
  local flare_power = tonumber(lanes.flare_power) or 1.6
  local flare_end_boost = tonumber(lanes.flare_end_boost) or 0
  local flare_end_power = tonumber(lanes.flare_end_power) or 6.0
  local line_samples = math.max(8, math.floor(tonumber(lanes.line_samples) or 48))

  local function lane_x_for(i, y_pos)
    local base_x = lane_start + ((i - 1) * lane_step) + px(base_offsets[i] or 0, s)
    if not flare_enabled then
      return base_x
    end
    local flare = px(flare_offsets[i] or 0, s)
    if flare == 0 then
      return base_x
    end
    local denom = math.max(1, math.max(lane_center_y - lane_top_y, lane_bottom_y - lane_center_y))
    local dist = math.abs(y_pos - lane_center_y) / denom
    if dist < 0 then dist = 0 elseif dist > 1 then dist = 1 end
    local flare_factor = (dist ^ flare_power) + (flare_end_boost * (dist ^ flare_end_power))
    return base_x + (flare * flare_factor)
  end

  for i, label in ipairs(lane_labels) do
    local is_center_lane = (#lane_labels % 2 == 1) and (i == math.ceil(#lane_labels / 2))
    if not (is_center_lane and lanes.hide_center_line == true) then
      local line_width = px(lanes.line_width or 2, s)
      set_rgba(cr, roles[lanes.line_role or "chassis_dark"] or roles.chassis_dark, lanes.line_alpha or 1.0)
      cairo_set_line_width(cr, line_width)
      cairo_new_path(cr)
      for step = 0, line_samples do
        local t = step / line_samples
        local ly = lane_top_y + ((lane_bottom_y - lane_top_y) * t)
        local lx = lane_x_for(i, ly)
        if step == 0 then
          cairo_move_to(cr, lx, ly)
        else
          cairo_line_to(cr, lx, ly)
        end
      end
      cairo_stroke(cr)
    end
  end

  local flow = lanes.flow_indicators or {}
  if flow.enabled ~= false then
    local flow_items = flow.items or {}
    local live_pf = flow.live_pfsense or {}
    if live_pf.enabled == true then
      local live = pfsense.read_display(theme, live_pf)
      if type(live) == "table" and type(live.groups) == "table" and not live.ssh_tripped and (tonumber(live.fetched_at) or 0) > 0 then
        local top_start_y = lane_center_y - px(live_pf.top_start_pad or 0, s)
        local top_end_y = lane_top_y + px(live_pf.top_end_pad or 0, s)
        local bottom_start_y = lane_center_y + px(live_pf.bottom_start_pad or 0, s)
        local bottom_end_y = lane_bottom_y - px(live_pf.bottom_end_pad or 0, s)
        local live_items = {}
        for i, group in ipairs(live.groups) do
          if i <= #lane_labels then
            local key = tostring(group.key or "")
            local role_name = ((live_pf.roles or {})[key]) or live_pf.default_role or flow.default_role or "chassis_light"
            local up_t = clamp((tonumber(group.up_pct) or 0) / 100, 0, 1)
            local down_t = clamp((tonumber(group.down_pct) or 0) / 100, 0, 1)
            local top_y = top_start_y + ((top_end_y - top_start_y) * up_t)
            local bottom_y = bottom_start_y + ((bottom_end_y - bottom_start_y) * down_t)
            live_items[#live_items + 1] = { lane = i, y = top_y, role = role_name }
            live_items[#live_items + 1] = { lane = i, y = bottom_y, role = role_name }
          end
        end
        if #live_items > 0 then
          flow_items = live_items
        end
      end
    end

    local dash_len = px(flow.length or 6, s)
    local dash_w = px(flow.stroke_width or 2, s)
    if dash_len > 0 and dash_w > 0 then
      cairo_set_line_width(cr, dash_w)
      cairo_set_line_cap(cr, CAIRO_LINE_CAP_BUTT)
      for _, item in ipairs(flow_items) do
        local lane_idx = tonumber(item.lane)
        if lane_idx and lane_idx >= 1 and lane_idx <= #lane_labels then
          local ly
          if item.y ~= nil then
            ly = tonumber(item.y) or orb_y
          else
            ly = orb_y + px(item.offset_y or 0, s)
          end
          local lx = lane_x_for(lane_idx, ly)
          local dash_col = roles[item.role or flow.default_role or "chassis_light"] or roles.chassis_light
          set_rgba(cr, dash_col, item.alpha or flow.alpha or 1.0)
          cairo_new_path(cr)
          cairo_move_to(cr, lx - (dash_len / 2), ly)
          cairo_line_to(cr, lx + (dash_len / 2), ly)
          cairo_stroke(cr)
        end
      end
    end
  end

  if center_plate.enabled ~= false then
    local plate_w = px(center_plate.width or 140, s)
    local plate_h = px(center_plate.height or 96, s)
    local plate_x = x + ((px(cfg.width, s) - plate_w) / 2) + px(center_plate.offset_x or 0, s)
    local plate_y = y + ((px(cfg.height, s) - plate_h) / 2) + px(center_plate.offset_y or 0, s)
    local left_plate_cfg = plate_labels.left or {}
    local plate_void = center_plate.void or {}
    if plate_void.enabled ~= false then
      local void_w = plate_void.match_width == false and px(plate_void.width or center_plate.width or 140, s) or plate_w
      local void_h = px(plate_void.height or 112, s)
      local void_x = plate_x + px(plate_void.offset_x or 0, s)
      local void_y = y + ((px(cfg.height, s) - void_h) / 2) + px(plate_void.offset_y or 0, s)
      local void_fill = roles[plate_void.role or "bg_void"] or roles.bg_void
      local void_alpha = plate_void.alpha or 1.0
      local void_radius = px(radius_value(theme, plate_void.radius, 0), s)
      if void_radius > 0 then
        draw_fill_round_rect(cr, void_x, void_y, void_w, void_h, void_radius, void_fill, void_alpha)
      else
        draw_fill_rect(cr, void_x, void_y, void_w, void_h, void_fill, void_alpha)
      end
    end
    local plate_role_name = center_plate.role or "chassis_light"
    if left_plate_cfg.enabled ~= false and not pf_online then
      plate_role_name = left_plate_cfg.offline_plate_role or plate_role_name
    end
    local plate_fill = roles[plate_role_name] or roles.chassis_light
    local plate_alpha = center_plate.alpha or 1.0
    local plate_radius = px(radius_value(theme, center_plate.radius, 0), s)
    if plate_radius > 0 then
      draw_fill_round_rect(cr, plate_x, plate_y, plate_w, plate_h, plate_radius, plate_fill, plate_alpha)
    else
      draw_fill_rect(cr, plate_x, plate_y, plate_w, plate_h, plate_fill, plate_alpha)
    end

    if left_plate_cfg.enabled ~= false then
      local font_face = resolve_font(theme, left_plate_cfg.font, theme.fonts.title_b)
      local title_role = roles[left_plate_cfg.title_role or "chassis_light"] or roles.chassis_light
      local status_role_name = pf_online and (left_plate_cfg.status_online_role or left_plate_cfg.title_role or "chassis_light")
        or (left_plate_cfg.status_offline_role or left_plate_cfg.status_online_role or "chassis_light")
      local status_role = roles[status_role_name] or roles.chassis_light
      local title_size = tonumber(left_plate_cfg.title_size) or 14
      local status_size = tonumber(left_plate_cfg.status_size) or 14
      local text_x = plate_x + (plate_w / 2) + px(left_plate_cfg.offset_x or 0, s)
      local text_y = plate_y + (plate_h / 2) + px(left_plate_cfg.offset_y or 0, s)
      local status_text = pf_online and (left_plate_cfg.status_online_text or "ONLINE")
        or (left_plate_cfg.status_offline_text or "OFFLINE")
      draw_text_center_mid(
        cr,
        text_x,
        text_y + px(left_plate_cfg.title_offset_y or -10, s),
        left_plate_cfg.title_text or "CORE",
        font_face,
        title_size,
        title_role,
        1.0
      )
      draw_text_center_mid(
        cr,
        text_x,
        text_y + px(left_plate_cfg.status_offset_y or 14, s),
        status_text,
        font_face,
        status_size,
        status_role,
        1.0
      )
    end

    if center_plate_tail.enabled ~= false then
      local tail_w = px(center_plate_tail.width or 12, s)
      local tail_h = px(center_plate_tail.height or center_plate.height or 96, s)
      local tail_x = plate_x + plate_w + px(center_plate_tail.gap_x or 0, s) + px(center_plate_tail.offset_x or 0, s)
      local tail_y = plate_y + ((plate_h - tail_h) / 2) + px(center_plate_tail.offset_y or 0, s)
      local tail_fill = roles[center_plate_tail.role or center_plate.role or "chassis_light"] or roles.chassis_light
      local tail_alpha = center_plate_tail.alpha or 1.0
      local tail_radius = px(radius_value(theme, center_plate_tail.radius, 0), s)
      if tail_radius > 0 then
        draw_fill_round_rect(cr, tail_x, tail_y, tail_w, tail_h, tail_radius, tail_fill, tail_alpha)
      else
        draw_fill_rect(cr, tail_x, tail_y, tail_w, tail_h, tail_fill, tail_alpha)
      end

      if center_plate_triangle.enabled ~= false then
        local tri_h = px(center_plate_triangle.height or tail_h or 96, s)
        local tri_left_x = tail_x + tail_w + px(center_plate_triangle.gap_x or 0, s) + px(center_plate_triangle.offset_x or 0, s)
        local tri_top_y = plate_y + ((plate_h - tri_h) / 2) + px(center_plate_triangle.offset_y or 0, s)
        local tri_void = center_plate_triangle.void or {}
        if tri_void.enabled ~= false then
          draw_gradient_triangle_right(
            cr,
            tri_left_x + px(tri_void.gap_x or 0, s) + px(tri_void.offset_x or 0, s),
            tri_top_y + px(tri_void.offset_y or 0, s),
            tri_h,
            orb_x,
            orb_y,
            roles[tri_void.left_role or "bg_void"] or roles.bg_void,
            tri_void.left_alpha or 1.0,
            roles[tri_void.right_role or "bg_void"] or roles.bg_void,
            tri_void.right_alpha or 1.0
          )
        end
        local tri_left = roles[center_plate_triangle.left_role or "bg_void"] or roles.bg_void
        local tri_right = roles[center_plate_triangle.right_role or "white"] or roles.white
        draw_gradient_triangle_right(
          cr,
          tri_left_x,
          tri_top_y,
          tri_h,
          orb_x,
          orb_y,
          tri_left,
          center_plate_triangle.left_alpha or 1.0,
          tri_right,
          center_plate_triangle.right_alpha or 1.0
        )
      end
    end
  end

  if center_plate_right.enabled ~= false then
    local plate_w = px(center_plate_right.width or 140, s)
    local plate_h = px(center_plate_right.height or 96, s)
    local plate_x = x + ((px(cfg.width, s) - plate_w) / 2) + px(center_plate_right.offset_x or 0, s)
    local plate_y = y + ((px(cfg.height, s) - plate_h) / 2) + px(center_plate_right.offset_y or 0, s)
    local right_plate_cfg = plate_labels.right or {}
    local plate_void = center_plate_right.void or {}
    if plate_void.enabled ~= false then
      local void_w = plate_void.match_width == false and px(plate_void.width or center_plate_right.width or 140, s) or plate_w
      local void_h = px(plate_void.height or 112, s)
      local void_x = plate_x + px(plate_void.offset_x or 0, s)
      local void_y = y + ((px(cfg.height, s) - void_h) / 2) + px(plate_void.offset_y or 0, s)
      local void_fill = roles[plate_void.role or "bg_void"] or roles.bg_void
      local void_alpha = plate_void.alpha or 1.0
      local void_radius = px(radius_value(theme, plate_void.radius, 0), s)
      if void_radius > 0 then
        draw_fill_round_rect(cr, void_x, void_y, void_w, void_h, void_radius, void_fill, void_alpha)
      else
        draw_fill_rect(cr, void_x, void_y, void_w, void_h, void_fill, void_alpha)
      end
    end
    local right_plate_role_name = center_plate_right.role or "chassis_light"
    if right_plate_cfg.enabled ~= false and not pf_online then
      right_plate_role_name = right_plate_cfg.offline_plate_role or right_plate_role_name
    end
    local plate_fill = roles[right_plate_role_name] or roles.chassis_light
    local plate_alpha = center_plate_right.alpha or 1.0
    local plate_radius = px(radius_value(theme, center_plate_right.radius, 0), s)
    if plate_radius > 0 then
      draw_fill_round_rect(cr, plate_x, plate_y, plate_w, plate_h, plate_radius, plate_fill, plate_alpha)
    else
      draw_fill_rect(cr, plate_x, plate_y, plate_w, plate_h, plate_fill, plate_alpha)
    end

    if right_plate_cfg.enabled ~= false then
      local font_face = resolve_font(theme, right_plate_cfg.font, theme.fonts.title_b)
      local title_role = roles[right_plate_cfg.title_role or "chassis_light"] or roles.chassis_light
      local status_role = roles[right_plate_cfg.status_role or "chassis_light"] or roles.chassis_light
      local title_size = tonumber(right_plate_cfg.title_size) or 14
      local status_size = tonumber(right_plate_cfg.status_size) or 14
      local text_x = plate_x + (plate_w / 2) + px(right_plate_cfg.offset_x or 0, s)
      local text_y = plate_y + (plate_h / 2) + px(right_plate_cfg.offset_y or 0, s)
      draw_text_center_mid(
        cr,
        text_x,
        text_y + px(right_plate_cfg.title_offset_y or -10, s),
        right_plate_cfg.title_text or "DATA BUS",
        font_face,
        title_size,
        title_role,
        1.0
      )
      draw_text_center_mid(
        cr,
        text_x,
        text_y + px(right_plate_cfg.status_offset_y or 14, s),
        right_plate_cfg.status_text or "ONLINE",
        font_face,
        status_size,
        status_role,
        1.0
      )
    end

    if center_plate_tail_right.enabled ~= false then
      local tail_w = px(center_plate_tail_right.width or 12, s)
      local tail_h = px(center_plate_tail_right.height or center_plate_right.height or 96, s)
      local tail_x = plate_x - px(center_plate_tail_right.gap_x or 0, s) - tail_w + px(center_plate_tail_right.offset_x or 0, s)
      local tail_y = plate_y + ((plate_h - tail_h) / 2) + px(center_plate_tail_right.offset_y or 0, s)
      local tail_fill = roles[center_plate_tail_right.role or center_plate_right.role or "chassis_light"] or roles.chassis_light
      local tail_alpha = center_plate_tail_right.alpha or 1.0
      local tail_radius = px(radius_value(theme, center_plate_tail_right.radius, 0), s)
      if tail_radius > 0 then
        draw_fill_round_rect(cr, tail_x, tail_y, tail_w, tail_h, tail_radius, tail_fill, tail_alpha)
      else
        draw_fill_rect(cr, tail_x, tail_y, tail_w, tail_h, tail_fill, tail_alpha)
      end

      if center_plate_triangle_right.enabled ~= false then
        local tri_h = px(center_plate_triangle_right.height or tail_h or 96, s)
        local tri_right_x = tail_x - px(center_plate_triangle_right.gap_x or 0, s) + px(center_plate_triangle_right.offset_x or 0, s)
        local tri_top_y = plate_y + ((plate_h - tri_h) / 2) + px(center_plate_triangle_right.offset_y or 0, s)
        local tri_void = center_plate_triangle_right.void or {}
        if tri_void.enabled ~= false then
          draw_gradient_triangle_left(
            cr,
            tri_right_x - px(tri_void.gap_x or 0, s) + px(tri_void.offset_x or 0, s),
            tri_top_y + px(tri_void.offset_y or 0, s),
            tri_h,
            orb_x,
            orb_y,
            roles[tri_void.left_role or "bg_void"] or roles.bg_void,
            tri_void.left_alpha or 1.0,
            roles[tri_void.right_role or "bg_void"] or roles.bg_void,
            tri_void.right_alpha or 1.0
          )
        end
        local tri_point = roles[center_plate_triangle_right.left_role or "white"] or roles.white
        local tri_right = roles[center_plate_triangle_right.right_role or "bg_void"] or roles.bg_void
        draw_gradient_triangle_left(
          cr,
          tri_right_x,
          tri_top_y,
          tri_h,
          orb_x,
          orb_y,
          tri_point,
          center_plate_triangle_right.left_alpha or 1.0,
          tri_right,
          center_plate_triangle_right.right_alpha or 1.0
        )
      end
    end
  end

  local orb_r = px(orb_cfg.radius or 26, s)
  if orb_glow.enabled ~= false then
    local fill = orb_glow.fill or {}
    if fill.enabled ~= false then
      set_rgba(cr, roles[fill.role or "white"] or roles.white, fill.alpha or 0.14)
      cairo_arc(cr, orb_x, orb_y, orb_r * (fill.radius_factor or 1.55), 0, math.pi * 2)
      cairo_fill(cr)
    end
    for _, ring in ipairs(orb_glow.outer_rings or orb_glow.rings or {}) do
      draw_ring(
        cr,
        orb_x,
        orb_y,
        orb_r + px(ring.radius_offset or 0, s),
        px(ring.width or 0, s),
        roles[ring.role or "white"] or roles.white,
        ring.alpha or 0.1
      )
    end
  end

  local orb_core = (orb_glow and orb_glow.core) or {}
  set_rgba(cr, roles[orb_core.role or "white"] or roles.white, orb_core.alpha or 0.98)
  cairo_arc(cr, orb_x, orb_y, orb_r * (orb_core.radius_factor or 1.0), 0, math.pi * 2)
  cairo_fill(cr)

  if orb_glow.enabled ~= false then
    local inner_fill = orb_glow.inner_fill or {}
    if inner_fill.enabled ~= false then
      set_rgba(cr, roles[inner_fill.role or "white"] or roles.white, inner_fill.alpha or 0.20)
      cairo_arc(cr, orb_x, orb_y, orb_r * (inner_fill.radius_factor or 1.18), 0, math.pi * 2)
      cairo_fill(cr)
    end
    for _, ring in ipairs(orb_glow.inner_rings or {}) do
      draw_ring(
        cr,
        orb_x,
        orb_y,
        orb_r + px(ring.radius_offset or 0, s),
        px(ring.width or 0, s),
        roles[ring.role or "white"] or roles.white,
        ring.alpha or 0.1
      )
    end
  end

  for i, label in ipairs(lane_labels) do
    local lx = lane_x_for(i, label_y)
    local lane_font = resolve_font(theme, lanes.font, theme.fonts.value_b)
    draw_text_center_mid(
      cr,
      lx,
      label_y,
      label,
      lane_font,
      type_scale[lanes.label_type or "label"] or type_scale.label,
      roles[lanes.label_role or "chassis_light"] or roles.chassis_light,
      1.0
    )
  end
end

local function draw_env_group(cr, x, y, cfg, theme, s)
  local roles = theme.lcars_roles
  local tokens = theme.tokens
  local font_group = theme.fonts.title
  local font_panel = theme.fonts.title_b
  local env_labels = ((theme.labels or {}).environmental or {})
  local shell_void = cfg.shell_void or {
    x = cfg.inset or 56,
    y = cfg.top_inset or cfg.inset or 56,
    width = cfg.weather_width or 1296,
    height = (cfg.header_height or 392) + (cfg.middle_height or 392) + (cfg.bottom_height or 272) + ((cfg.gutter or 16) * 2),
    radius = tokens.radius_panel,
  }

  local edge_gap = px(cfg.gutter, s)
  local panel_x, top_y, panel_w, stack_h = resolve_rect(
    x,
    y,
    shell_void,
    s,
    { x = 0, y = 0, width = cfg.width, height = cfg.height }
  )
  local middle_y = top_y + px((cfg.header_height or 392) + (cfg.gutter or 16), s)
  local bottom_y = middle_y + px((cfg.middle_height or 392) + (cfg.gutter or 16), s)

  draw_carved_shell(
    cr,
    {
      x = x,
      y = y,
      w = px(cfg.width, s),
      h = px(cfg.height, s),
      radius = px(radius_value(theme, cfg.outer_radius, tokens.radius_outer), s),
      fill = roles[cfg.role or "chassis_dark"] or roles.chassis_dark,
    },
    {
      x = panel_x,
      y = top_y,
      w = panel_w,
      h = stack_h,
      radius = px(radius_value(theme, shell_void.radius, tokens.radius_panel), s),
    },
    roles
  )

  local main_frame = cfg.main_frame or {
    x = (cfg.shell_void and cfg.shell_void.x or 56) + (cfg.gutter or 16),
    y = (cfg.shell_void and cfg.shell_void.y or 32) + (cfg.gutter or 16),
    width = (cfg.shell_void and cfg.shell_void.width or 1296) - ((cfg.gutter or 16) * 2),
    height = (cfg.shell_void and cfg.shell_void.height or 1260) - ((cfg.gutter or 16) * 2),
    center_x = true,
    center_y = true,
    radius = tokens.radius_panel,
    corners = { tl = true, tr = true, br = true, bl = true },
  }
  local frame_x, frame_y, frame_w, frame_h = resolve_rect(
    x,
    y,
    main_frame,
    s,
    {
      x = (panel_x - x) / s,
      y = (top_y - y) / s,
      width = shell_void.width or 0,
      height = shell_void.height or 0,
    }
  )
  local field = main_frame.void or {}
  local field_x, field_y, field_w, field_h = resolve_rect(
    x,
    y,
    field,
    s,
    {
      x = (frame_x - x) / s,
      y = (frame_y - y) / s,
      width = main_frame.width or 0,
      height = main_frame.height or 0,
    }
  )
  if main_frame.corners then
    draw_selective_fill_panel(
      cr,
      frame_x,
      frame_y,
      frame_w,
      frame_h,
      px(radius_value(theme, main_frame.radius, tokens.radius_panel), s),
      main_frame.corners,
      roles[main_frame.role or "chassis_light"] or roles.chassis_light,
      main_frame.alpha or 1.0
    )
  else
    draw_fill_round_rect(
      cr,
      frame_x,
      frame_y,
      frame_w,
      frame_h,
      px(radius_value(theme, main_frame.radius, tokens.radius_panel), s),
      roles[main_frame.role or "chassis_light"] or roles.chassis_light,
      main_frame.alpha or 1.0
    )
  end

  if field.corners then
    draw_selective_fill_panel(
      cr,
      field_x,
      field_y,
      field_w,
      field_h,
      px(radius_value(theme, field.radius, tokens.radius_outer), s),
      field.corners,
      roles[field.role or "bg_void"] or roles.bg_void,
      field.alpha or 1.0
    )
  else
    draw_fill_round_rect(
      cr,
      field_x,
      field_y,
      field_w,
      field_h,
      px(radius_value(theme, field.radius, tokens.radius_outer), s),
      roles[field.role or "bg_void"] or roles.bg_void,
      field.alpha or 1.0
    )
  end

  local left_gap = cfg.left_edge_gap or {}
  local gap_x, gap_y, gap_w, gap_h
  if left_gap.enabled ~= false then
    gap_x = x + px(left_gap.offset_x or 0, s)
    gap_w = (panel_x - x) + px(left_gap.width_adjust or 0, s)
    if left_gap.center_y then
      gap_h = px((left_gap.height or 0) + (left_gap.height_adjust or 0), s)
      local mid_y = y + (px(cfg.height, s) / 2)
      gap_y = (mid_y - (gap_h / 2)) + px(left_gap.offset_y or 0, s)
    else
      gap_y = frame_y + px((cfg.header_height or 392) + (left_gap.offset_y or 0), s)
      gap_h = px(((cfg.gutter or 16) + (cfg.middle_height or 392) + (cfg.gutter or 16)) + (left_gap.height_adjust or 0), s)
    end
    draw_fill_rect(cr, gap_x, gap_y, gap_w, gap_h, roles.bg_void, 1.0)
  end

  local left_segments = cfg.left_segments or {}
  local top_box = left_segments.top_box or {}
  local top_box_x, top_box_y, top_box_w, top_box_h
  if top_box.enabled ~= false and gap_x and gap_y and gap_w then
    top_box_x = frame_x + px(top_box.offset_x or 0, s)
    top_box_w = (field_x - frame_x) + px(top_box.width_adjust or 0, s)
    top_box_h = px(top_box.height or 96, s)
    top_box_y = gap_y - top_box_h + px(top_box.offset_y or 0, s)
    if top_box_w > 0 and top_box_h > 0 then
      local box_fill = roles[top_box.role or "chassis_light"] or roles.chassis_light
      local box_alpha = top_box.alpha or 1.0
      local box_stroke = roles[top_box.stroke_role or "bg_void"] or roles.bg_void
      local box_stroke_alpha = top_box.stroke_alpha or 1.0
      local box_stroke_w = px(top_box.stroke_width or 0, s)
      local box_radius = px(radius_value(theme, top_box.radius, 0), s)
      if box_radius > 0 then
        draw_round_rect(cr, top_box_x, top_box_y, top_box_w, top_box_h, box_radius)
        fill_and_stroke(cr, box_fill, box_alpha, box_stroke, box_stroke_alpha, box_stroke_w)
      else
        draw_fill_stroke_rect(cr, top_box_x, top_box_y, top_box_w, top_box_h, box_fill, box_alpha, box_stroke, box_stroke_alpha, box_stroke_w)
      end
    end
  end

  local upper_void = left_segments.upper_void or {}
  if upper_void.enabled ~= false and top_box_x and top_box_y and top_box_w then
    local void_x = top_box_x + px(upper_void.offset_x or 0, s)
    local void_w = top_box_w + px(upper_void.width_adjust or 0, s)
    local void_h = px(upper_void.height or 236, s)
    local void_y = top_box_y - px(upper_void.gap_y or 45, s) - void_h + px(upper_void.offset_y or 0, s)
    if void_w > 0 and void_h > 0 then
      local void_fill = roles[upper_void.role or "bg_void"] or roles.bg_void
      local void_alpha = upper_void.alpha or 1.0
      local void_radius = px(radius_value(theme, upper_void.radius, 0), s)
      if void_radius > 0 then
        draw_fill_round_rect(cr, void_x, void_y, void_w, void_h, void_radius, void_fill, void_alpha)
      else
        draw_fill_rect(cr, void_x, void_y, void_w, void_h, void_fill, void_alpha)
      end
    end
  end

  local left_bar = cfg.left_conduit_bar or {}
  local left_bar_x, left_bar_y, left_bar_w, left_bar_h
  if left_bar.enabled ~= false then
    left_bar_x = frame_x + px(left_bar.offset_x or 0, s)
    left_bar_w = (field_x - frame_x) + px(left_bar.width_adjust or 0, s)
    left_bar_h = px(left_bar.height or 240, s)
    if left_bar.center_y then
      local mid_y = y + (px(cfg.height, s) / 2)
      left_bar_y = (mid_y - (left_bar_h / 2)) + px(left_bar.offset_y or 0, s)
    else
      left_bar_y = frame_y + px(left_bar.offset_y or 0, s)
    end
    if left_bar_w > 0 and left_bar_h > 0 then
      local bar_fill = roles[left_bar.role or "chassis_light"] or roles.chassis_light
      local bar_alpha = left_bar.alpha or 1.0
      local bar_radius = px(radius_value(theme, left_bar.radius, 0), s)
      if bar_radius > 0 then
        draw_fill_round_rect(cr, left_bar_x, left_bar_y, left_bar_w, left_bar_h, bar_radius, bar_fill, bar_alpha)
      else
        draw_fill_rect(cr, left_bar_x, left_bar_y, left_bar_w, left_bar_h, bar_fill, bar_alpha)
      end
    end
  end

  local lower_void = left_segments.lower_void or {}
  local lower_void_x, lower_void_y, lower_void_w, lower_void_h
  if lower_void.enabled ~= false and left_bar_x and left_bar_y and left_bar_w and left_bar_h then
    lower_void_x = left_bar_x + px(lower_void.offset_x or 0, s)
    lower_void_w = left_bar_w + px(lower_void.width_adjust or 0, s)
    lower_void_h = px(lower_void.height or 236, s)
    lower_void_y = left_bar_y + left_bar_h + px(lower_void.gap_y or 8, s) + px(lower_void.offset_y or 0, s)
    if lower_void_w > 0 and lower_void_h > 0 then
      local fill = roles[lower_void.role or "bg_void"] or roles.bg_void
      local alpha = lower_void.alpha or 1.0
      local radius = px(radius_value(theme, lower_void.radius, 0), s)
      if radius > 0 then
        draw_fill_round_rect(cr, lower_void_x, lower_void_y, lower_void_w, lower_void_h, radius, fill, alpha)
      else
        draw_fill_rect(cr, lower_void_x, lower_void_y, lower_void_w, lower_void_h, fill, alpha)
      end
    end
  end

  local right_segments = cfg.right_segments or {}
  local metar_box = right_segments.metar_box or {}
  local metar_x, metar_y, metar_w, metar_h
  if metar_box.enabled ~= false then
    metar_x = field_x + field_w + px(metar_box.offset_x or 0, s)
    metar_w = (frame_x + frame_w) - (field_x + field_w) + px(metar_box.width_adjust or 0, s)
    metar_h = px(metar_box.height or 136, s)
    metar_y = frame_y + px(metar_box.gap_y or 0, s) + px(metar_box.offset_y or 0, s)
    if metar_w > 0 and metar_h > 0 then
      local fill = roles[metar_box.role or "chassis_light"] or roles.chassis_light
      local alpha = metar_box.alpha or 1.0
      local stroke = roles[metar_box.stroke_role or "bg_void"] or roles.bg_void
      local stroke_alpha = metar_box.stroke_alpha or 1.0
      local stroke_w = px(metar_box.stroke_width or 0, s)
      local radius = px(radius_value(theme, metar_box.radius, 0), s)
      if radius > 0 then
        draw_round_rect(cr, metar_x, metar_y, metar_w, metar_h, radius)
        fill_and_stroke(cr, fill, alpha, stroke, stroke_alpha, stroke_w)
      else
        draw_fill_stroke_rect(cr, metar_x, metar_y, metar_w, metar_h, fill, alpha, stroke, stroke_alpha, stroke_w)
      end
    end
  end

  local bottom_overlay = right_segments.bottom_overlay or {}
  if bottom_overlay.enabled ~= false and lower_void_y then
    local overlay_x = field_x + field_w + px(bottom_overlay.offset_x or 0, s)
    local overlay_w = (frame_x + frame_w) - (field_x + field_w) + px(bottom_overlay.width_adjust or 0, s)
    local overlay_h = px(bottom_overlay.height or 228, s)
    local overlay_y = lower_void_y + px(bottom_overlay.offset_y or 0, s)
    if overlay_w > 0 and overlay_h > 0 then
      local fill = roles[bottom_overlay.role or "chassis_light"] or roles.chassis_light
      local alpha = bottom_overlay.alpha or 1.0
      local stroke = roles[bottom_overlay.stroke_role or "bg_void"] or roles.bg_void
      local stroke_alpha = bottom_overlay.stroke_alpha or 1.0
      local stroke_w = px(bottom_overlay.stroke_width or 0, s)
      local radius = px(radius_value(theme, bottom_overlay.radius, 0), s)
      if radius > 0 then
        draw_round_rect(cr, overlay_x, overlay_y, overlay_w, overlay_h, radius)
        fill_and_stroke(cr, fill, alpha, stroke, stroke_alpha, stroke_w)
      else
        draw_fill_stroke_rect(cr, overlay_x, overlay_y, overlay_w, overlay_h, fill, alpha, stroke, stroke_alpha, stroke_w)
      end
    end
  end

  local middle_void = right_segments.middle_void or {}
  local middle_void_x, middle_void_y, middle_void_w, middle_void_h
  if middle_void.enabled ~= false then
    middle_void_x = field_x + field_w + px(middle_void.offset_x or 0, s)
    middle_void_w = (frame_x + frame_w) - (field_x + field_w) + px(middle_void.width_adjust or 0, s)
    middle_void_h = px(middle_void.height or 236, s)
    if middle_void.center_y then
      local mid_y = y + (px(cfg.height, s) / 2)
      middle_void_y = (mid_y - (middle_void_h / 2)) + px(middle_void.offset_y or 0, s)
    else
      middle_void_y = frame_y + px(middle_void.offset_y or 0, s)
    end
    if middle_void_w > 0 and middle_void_h > 0 then
      local band_fill = roles[middle_void.role or "bg_void"] or roles.bg_void
      local band_alpha = middle_void.alpha or 1.0
      local band_radius = px(radius_value(theme, middle_void.radius, 0), s)
      if band_radius > 0 then
        draw_fill_round_rect(cr, middle_void_x, middle_void_y, middle_void_w, middle_void_h, band_radius, band_fill, band_alpha)
      else
        draw_fill_rect(cr, middle_void_x, middle_void_y, middle_void_w, middle_void_h, band_fill, band_alpha)
      end
    end
  end

  local weather_segments = cfg.weather_segments or {}
  local weather_left_bar = weather_segments.left_bar or {}
  local weather_left_bar_x, weather_left_bar_y, weather_left_bar_w, weather_left_bar_h
  if weather_left_bar.enabled ~= false and metar_y then
    weather_left_bar_w = px(weather_left_bar.width or 36, s)
    weather_left_bar_h = px(weather_left_bar.height or 320, s)
    weather_left_bar_x = field_x + px(weather_left_bar.gap_x or 8, s) + px(weather_left_bar.offset_x or 0, s)
    weather_left_bar_y = metar_y + px(weather_left_bar.offset_y or 0, s)
    if weather_left_bar_w > 0 and weather_left_bar_h > 0 then
      local fill = roles[weather_left_bar.role or "chassis_mid"] or roles.chassis_mid
      local alpha = weather_left_bar.alpha or 1.0
      local radius = px(radius_value(theme, weather_left_bar.radius, 0), s)
      if weather_left_bar.corners then
        draw_selective_fill_panel(cr, weather_left_bar_x, weather_left_bar_y, weather_left_bar_w, weather_left_bar_h, radius, weather_left_bar.corners, fill, alpha)
      elseif radius > 0 then
        draw_fill_round_rect(cr, weather_left_bar_x, weather_left_bar_y, weather_left_bar_w, weather_left_bar_h, radius, fill, alpha)
      else
        draw_fill_rect(cr, weather_left_bar_x, weather_left_bar_y, weather_left_bar_w, weather_left_bar_h, fill, alpha)
      end
    end
  end

  local weather_bottom_bar = weather_segments.bottom_bar or {}
  if weather_bottom_bar.enabled ~= false and weather_left_bar_x and weather_left_bar_y and weather_left_bar_w and weather_left_bar_h then
    local bar_w = px(weather_bottom_bar.width or 400, s)
    local bar_h = px(weather_bottom_bar.height or 18, s)
    local bar_x = weather_left_bar_x + px(weather_bottom_bar.offset_x or 0, s)
    local bar_y = weather_left_bar_y + weather_left_bar_h + px(weather_bottom_bar.gap_y or 8, s) + px(weather_bottom_bar.offset_y or 0, s)
    if bar_w > 0 and bar_h > 0 then
      local fill = roles[weather_bottom_bar.role or "chassis_mid"] or roles.chassis_mid
      local alpha = weather_bottom_bar.alpha or 1.0
      local radius = px(radius_value(theme, weather_bottom_bar.radius, 0), s)
      if weather_bottom_bar.corners then
        draw_selective_fill_panel(cr, bar_x, bar_y, bar_w, bar_h, radius, weather_bottom_bar.corners, fill, alpha)
      elseif radius > 0 then
        draw_fill_round_rect(cr, bar_x, bar_y, bar_w, bar_h, radius, fill, alpha)
      else
        draw_fill_rect(cr, bar_x, bar_y, bar_w, bar_h, fill, alpha)
      end
    end
  end

  local middle_segments = cfg.middle_segments or {}
  local station_model_stack = middle_segments.station_model_stack or {}
  if station_model_stack.enabled ~= false then
    local station_model_data = ((theme.data or {}).station_model or {})
    local stack_cx = frame_x + (frame_w / 2)
    local stack_cy = middle_y + (px(cfg.middle_height or 392, s) / 2)
    if station_model_stack.center_x == false then
      stack_cx = x + px(station_model_stack.x or ((cfg.width or 0) / 2), s)
    end
    if station_model_stack.center_y == false then
      stack_cy = y + px(station_model_stack.y or ((cfg.header_height or 392) + ((cfg.middle_height or 392) / 2) + (cfg.gutter or 16)), s)
    end
    stack_cx = stack_cx + px((station_model_data.offset_x or 0) + (station_model_stack.offset_x or 0), s)
    stack_cy = stack_cy + px((station_model_data.offset_y or 0) + (station_model_stack.offset_y or 0), s)

    local outer = station_model_stack.outer or {}
    if outer.enabled ~= false then
      local outer_r = px((outer.diameter or 248) / 2, s)
      if outer_r > 0 then
        draw_fill_circle(
          cr,
          stack_cx,
          stack_cy,
          outer_r,
          roles[outer.fill_role or "bg_void"] or roles.bg_void,
          outer.fill_alpha or 1.0
        )
        draw_ring(
          cr,
          stack_cx,
          stack_cy,
          outer_r,
          px(outer.stroke_width or 8, s),
          roles[outer.stroke_role or "chassis_mid"] or roles.chassis_mid,
          outer.stroke_alpha or 1.0
        )
      end
    end

    local lower_squares = station_model_stack.lower_squares or {}
    local outer_cover_left = station_model_stack.outer_cover_left or {}
    if outer_cover_left.enabled ~= false then
      local square_size = px(lower_squares.size or 260, s)
      if square_size > 0 then
        local left_x = stack_cx - square_size
        local left_y = stack_cy
        draw_fill_rect(
          cr,
          left_x,
          left_y,
          square_size,
          square_size,
          roles[outer_cover_left.role or "bg_void"] or roles.bg_void,
          outer_cover_left.alpha or 1.0
        )
      end
    end

    if lower_squares.enabled ~= false then
      local square_size = px(lower_squares.size or 260, s)
      if square_size > 0 then
        local left_square = lower_squares.left or {}
        if left_square.enabled ~= false then
          local left_x = stack_cx - square_size
          local left_y = stack_cy
          local fill = roles[left_square.role or "chassis_mid"] or roles.chassis_mid
          local alpha = left_square.alpha or 1.0
          draw_fill_rect(cr, left_x, left_y, square_size, square_size, fill, alpha)

          local bottom_left_cut = left_square.bottom_left_cut or {}
          if bottom_left_cut.enabled ~= false then
            draw_rotated_fill_rect(
              cr,
              left_x + px(bottom_left_cut.center_x or 44, s),
              left_y + px(bottom_left_cut.center_y or 126, s),
              px(bottom_left_cut.width or 96, s),
              px(bottom_left_cut.height or 24, s),
              tonumber(bottom_left_cut.angle) or -30,
              roles[bottom_left_cut.role or "bg_void"] or roles.bg_void,
              bottom_left_cut.alpha or 1.0
            )
          end

          local cuts = left_square.cuts or {}
          if cuts.enabled ~= false then
            local cut_fill = roles[cuts.role or "bg_void"] or roles.bg_void
            local cut_alpha = cuts.alpha or 1.0
            local cut_len = px(cuts.length or square_size, s)
            local cut_w = px(cuts.width or 12, s)
            for _, cut in ipairs(cuts.items or {}) do
              draw_rotated_fill_rect(
                cr,
                stack_cx,
                stack_cy,
                cut_len,
                cut_w,
                tonumber(cut.angle) or 0,
                cut_fill,
                cut_alpha
              )
            end
          end
        end

        local right_square = lower_squares.right or {}
        if right_square.enabled ~= false then
          local fill = roles[right_square.role or "chassis_mid"] or roles.chassis_mid
          local alpha = right_square.alpha or 1.0
          local radius = px(radius_value(theme, right_square.radius, 0), s)
          if right_square.corners then
            draw_selective_fill_panel(
              cr,
              stack_cx,
              stack_cy,
              square_size,
              square_size,
              radius,
              right_square.corners,
              fill,
              alpha
            )
          elseif radius > 0 then
            draw_fill_round_rect(cr, stack_cx, stack_cy, square_size, square_size, radius, fill, alpha)
          else
            draw_fill_rect(cr, stack_cx, stack_cy, square_size, square_size, fill, alpha)
          end
        end
      end
    end

    local square_cutout = station_model_stack.square_cutout or {}
    if square_cutout.enabled ~= false then
      local cutout_d = square_cutout.diameter or (outer.diameter or 248)
      local cutout_r = px(cutout_d / 2, s)
      if cutout_r > 0 then
        draw_fill_circle(
          cr,
          stack_cx,
          stack_cy,
          cutout_r,
          roles[square_cutout.fill_role or "bg_void"] or roles.bg_void,
          square_cutout.fill_alpha or 1.0
        )
      end
    end

    local quarter_arc = station_model_stack.quarter_arc or {}
    if quarter_arc.enabled ~= false then
      local arc_r = px(quarter_arc.radius or ((station_model_stack.outer or {}).diameter or 248) / 2, s)
      local arc_w = px(quarter_arc.stroke_width or 40, s)
      if arc_r > 0 and arc_w > 0 then
        draw_arc_stroke(
          cr,
          stack_cx + px(quarter_arc.offset_x or 0, s),
          stack_cy + px(quarter_arc.offset_y or 0, s),
          arc_r,
          arc_w,
          tonumber(quarter_arc.start_angle) or 270,
          tonumber(quarter_arc.end_angle) or 360,
          roles[quarter_arc.stroke_role or "chassis_mid"] or roles.chassis_mid,
          quarter_arc.stroke_alpha or 1.0
        )
      end
    end

    local horizontal_cut = station_model_stack.horizontal_cut or {}
    if horizontal_cut.enabled ~= false then
      local cut_h = px(horizontal_cut.height or 16, s)
      local cut_w = px(horizontal_cut.width or 0, s)
      if cut_w <= 0 then
        cut_w = px((lower_squares.size or 168) * 2, s)
      end
      if cut_w > 0 and cut_h > 0 then
        draw_fill_rect(
          cr,
          stack_cx - (cut_w / 2) + px(horizontal_cut.offset_x or 0, s),
          stack_cy - (cut_h / 2) + px(horizontal_cut.offset_y or 0, s),
          cut_w,
          cut_h,
          roles[horizontal_cut.fill_role or "bg_void"] or roles.bg_void,
          horizontal_cut.fill_alpha or 1.0
        )
      end
    end

    local middle_stack = station_model_stack.middle or {}
    if middle_stack.enabled ~= false then
      local middle_r = px((middle_stack.diameter or 184) / 2, s)
      if middle_r > 0 then
        draw_fill_circle(
          cr,
          stack_cx,
          stack_cy,
          middle_r,
          roles[middle_stack.fill_role or "chassis_dark"] or roles.chassis_dark,
          middle_stack.fill_alpha or 1.0
        )
        local cutout_r = px((middle_stack.cutout_diameter or 100) / 2, s)
        if cutout_r > 0 then
          draw_fill_circle(
            cr,
            stack_cx,
            stack_cy,
            cutout_r,
            roles[middle_stack.cutout_role or "bg_void"] or roles.bg_void,
            middle_stack.cutout_alpha or 1.0
          )
        end
      end
    end

    local side_rects = station_model_stack.side_rects or {}
    if side_rects.enabled ~= false then
      local rect_w = px(side_rects.width or ((((station_model_stack.middle or {}).diameter or 184) - ((station_model_stack.middle or {}).cutout_diameter or 100)) / 2), s)
      local rect_h = px(side_rects.height or 24, s)
      local common_dy = px(side_rects.offset_y or 0, s)
      if rect_w > 0 and rect_h > 0 then
        local left_rect = side_rects.left or {}
        if left_rect.enabled ~= false then
          draw_fill_rect(
            cr,
            stack_cx - (rect_w / 2) + px(left_rect.offset_x or -70, s),
            stack_cy - (rect_h / 2) + common_dy,
            rect_w,
            rect_h,
            roles[left_rect.fill_role or "chassis_light"] or roles.chassis_light,
            left_rect.fill_alpha or 1.0
          )
        end
        local right_rect = side_rects.right or {}
        if right_rect.enabled ~= false then
          draw_fill_rect(
            cr,
            stack_cx - (rect_w / 2) + px(right_rect.offset_x or 70, s),
            stack_cy - (rect_h / 2) + common_dy,
            rect_w,
            rect_h,
            roles[right_rect.fill_role or "chassis_light"] or roles.chassis_light,
            right_rect.fill_alpha or 1.0
          )
        end
      end
    end

    local inner_right_rect = station_model_stack.inner_right_rect or {}
    if inner_right_rect.enabled ~= false and side_rects.enabled ~= false then
      local host_w = px(side_rects.width or ((((station_model_stack.middle or {}).diameter or 184) - ((station_model_stack.middle or {}).cutout_diameter or 100)) / 2), s)
      local right_rect = side_rects.right or {}
      if right_rect.enabled ~= false then
        local rect_w = px(inner_right_rect.width or 8, s)
        local rect_h = px(inner_right_rect.height or 28, s)
        local gap_x = px(inner_right_rect.gap_x or 4, s)
        if rect_w > 0 and rect_h > 0 then
          local host_x = stack_cx - (host_w / 2) + px(right_rect.offset_x or 70, s)
          draw_fill_rect(
            cr,
            host_x - gap_x - rect_w,
            stack_cy - (rect_h / 2) + px(inner_right_rect.offset_y or 0, s),
            rect_w,
            rect_h,
            roles[inner_right_rect.fill_role or "chassis_mid"] or roles.chassis_mid,
            inner_right_rect.fill_alpha or 1.0
          )
        end
      end
    end

    local vertical_cut = station_model_stack.vertical_cut or {}
    if vertical_cut.enabled ~= false then
      local cut_w = px(vertical_cut.width or 32, s)
      local cut_h = px(vertical_cut.height or 340, s)
      if cut_w > 0 and cut_h > 0 then
        draw_fill_rect(
          cr,
          stack_cx - (cut_w / 2) + px(vertical_cut.offset_x or 0, s),
          stack_cy - (cut_h / 2) + px(vertical_cut.offset_y or 0, s),
          cut_w,
          cut_h,
          roles[vertical_cut.fill_role or "bg_void"] or roles.bg_void,
          vertical_cut.fill_alpha or 1.0
        )
      end
    end

    local center_rect = station_model_stack.center_rect or {}
    if center_rect.enabled ~= false then
      local rect_w = px(center_rect.width or 26, s)
      local rect_h = px(center_rect.height or 50, s)
      if rect_w > 0 and rect_h > 0 then
        draw_fill_rect(
          cr,
          stack_cx - (rect_w / 2) + px(center_rect.offset_x or 0, s),
          stack_cy - (rect_h / 2) + px(center_rect.offset_y or -140, s),
          rect_w,
          rect_h,
          roles[center_rect.fill_role or "chassis_light"] or roles.chassis_light,
          center_rect.fill_alpha or 1.0
        )
      end
    end

    local bottom_center_rect = station_model_stack.bottom_center_rect or {}
    if bottom_center_rect.enabled ~= false then
      local rect_w = px(bottom_center_rect.width or 26, s)
      local rect_h = px(bottom_center_rect.height or 50, s)
      if rect_w > 0 and rect_h > 0 then
        draw_fill_rect(
          cr,
          stack_cx - (rect_w / 2) + px(bottom_center_rect.offset_x or 0, s),
          stack_cy - (rect_h / 2) + px(bottom_center_rect.offset_y or 144, s),
          rect_w,
          rect_h,
          roles[bottom_center_rect.fill_role or "chassis_light"] or roles.chassis_light,
          bottom_center_rect.fill_alpha or 1.0
        )
      end
    end

    local rect_stacks = station_model_stack.rect_stacks or {}
    if rect_stacks.enabled ~= false then
      local box_w = px(rect_stacks.box_width or 8, s)
      local box_h = px(rect_stacks.box_height or 26, s)
      local gap_y = px(rect_stacks.gap_y or 2, s)
      local total_h = (box_h * 3) + (gap_y * 2)
      for _, stack in ipairs(rect_stacks.items or {}) do
        if stack.enabled ~= false then
          local stack_x = stack_cx - (box_w / 2) + px(stack.offset_x or 0, s)
          local stack_y = stack_cy - (total_h / 2) + px(stack.offset_y or 0, s)
          local alpha = stack.alpha or 1.0
          local roles_list = stack.roles or {}
          for i = 1, 3 do
            local fill = roles[roles_list[i] or "chassis_light"] or roles.chassis_light
            local ry = stack_y + ((i - 1) * (box_h + gap_y))
            draw_fill_rect(cr, stack_x, ry, box_w, box_h, fill, alpha)
          end
        end
      end
    end

    local stack_square = station_model_stack.stack_square or {}
    if stack_square.enabled ~= false and rect_stacks.enabled ~= false then
      local rect_w = px(stack_square.width or 26, s)
      local rect_h = px(stack_square.height or 26, s)
      local square_gap = px(stack_square.gap_y or 4, s)
      local box_h = px(rect_stacks.box_height or 26, s)
      local gap_y = px(rect_stacks.gap_y or 2, s)
      local total_h = (box_h * 3) + (gap_y * 2)
      local bottom_stack = (rect_stacks.items or {})[2]
      if bottom_stack and bottom_stack.enabled ~= false and rect_w > 0 and rect_h > 0 then
        local stack_center_y = stack_cy + px(bottom_stack.offset_y or 72, s)
        local stack_top_y = stack_center_y - (total_h / 2)
        draw_fill_rect(
          cr,
          stack_cx - (rect_w / 2) + px(bottom_stack.offset_x or 0, s),
          stack_top_y - square_gap - rect_h,
          rect_w,
          rect_h,
          roles[stack_square.fill_role or "chassis_mid"] or roles.chassis_mid,
          stack_square.fill_alpha or 1.0
        )
      end
    end
  end

  local station_model_bar = middle_segments.station_model_bar or {}
  local station_bar_x, station_bar_y, station_bar_w, station_bar_h
  local station_void_x, station_void_y, station_void_w, station_void_h
  if station_model_bar.enabled ~= false then
    station_bar_w = px(station_model_bar.width or 688, s)
    station_bar_h = px(station_model_bar.height or 18, s)
    station_bar_x = (frame_x + frame_w) - station_bar_w + px(station_model_bar.offset_x or 0, s)
    station_bar_y = middle_y + px(station_model_bar.offset_y or 0, s)
    if station_bar_w > 0 and station_bar_h > 0 then
      local right_void = station_model_bar.right_void or {}
      if right_void.enabled ~= false then
        station_void_x = field_x + field_w + px(right_void.offset_x or 0, s)
        station_void_w = (frame_x + frame_w) - (field_x + field_w) + px(right_void.width_adjust or 2, s)
        station_void_h = px(right_void.height or 34, s)
        station_void_y = station_bar_y + ((station_bar_h - station_void_h) / 2) + px(right_void.offset_y or 0, s)
        if station_void_w > 0 and station_void_h > 0 then
          local void_fill = roles[right_void.role or "bg_void"] or roles.bg_void
          local void_alpha = right_void.alpha or 1.0
          local void_radius = px(radius_value(theme, right_void.radius, 0), s)
          if void_radius > 0 then
            draw_fill_round_rect(cr, station_void_x, station_void_y, station_void_w, station_void_h, void_radius, void_fill, void_alpha)
          else
            draw_fill_rect(cr, station_void_x, station_void_y, station_void_w, station_void_h, void_fill, void_alpha)
          end
        end
      end

      local fill = roles[station_model_bar.role or "chassis_dark"] or roles.chassis_dark
      local alpha = station_model_bar.alpha or 1.0
      local radius = px(radius_value(theme, station_model_bar.radius, 0), s)
      if station_model_bar.corners then
        draw_selective_fill_panel(cr, station_bar_x, station_bar_y, station_bar_w, station_bar_h, radius, station_model_bar.corners, fill, alpha)
      elseif radius > 0 then
        draw_fill_round_rect(cr, station_bar_x, station_bar_y, station_bar_w, station_bar_h, radius, fill, alpha)
      else
        draw_fill_rect(cr, station_bar_x, station_bar_y, station_bar_w, station_bar_h, fill, alpha)
      end
    end
  end

  local metar_header_line = middle_segments.metar_header_line or {}
  if metar_header_line.enabled ~= false and station_bar_x and metar_y and metar_h then
    local bar_w = px(metar_header_line.width or 528, s)
    local bar_h = px(metar_header_line.height or 12, s)
    local bar_x = station_bar_x + px(metar_header_line.offset_x or 0, s)
    local bar_y = metar_y + px(metar_header_line.offset_y or 0, s)
    if bar_w > 0 and bar_h > 0 then
      local fill = roles[metar_header_line.role or "chassis_dark"] or roles.chassis_dark
      local alpha = metar_header_line.alpha or 1.0
      local radius = px(radius_value(theme, metar_header_line.radius, 0), s)
      if metar_header_line.corners then
        draw_selective_fill_panel(cr, bar_x, bar_y, bar_w, bar_h, radius, metar_header_line.corners, fill, alpha)
      elseif radius > 0 then
        draw_fill_round_rect(cr, bar_x, bar_y, bar_w, bar_h, radius, fill, alpha)
      else
        draw_fill_rect(cr, bar_x, bar_y, bar_w, bar_h, fill, alpha)
      end
    end
  end

  local taf_header_line = middle_segments.taf_header_line or {}
  if taf_header_line.enabled ~= false and station_bar_x and metar_y and metar_h then
    local bar_w = px(taf_header_line.width or 528, s)
    local bar_h = px(taf_header_line.height or 12, s)
    local bar_x = station_bar_x + px(taf_header_line.offset_x or 0, s)
    local bar_y = metar_y + metar_h + px(taf_header_line.offset_y or 0, s)
    if bar_w > 0 and bar_h > 0 then
      local fill = roles[taf_header_line.role or "chassis_dark"] or roles.chassis_dark
      local alpha = taf_header_line.alpha or 1.0
      local radius = px(radius_value(theme, taf_header_line.radius, 0), s)
      if taf_header_line.corners then
        draw_selective_fill_panel(cr, bar_x, bar_y, bar_w, bar_h, radius, taf_header_line.corners, fill, alpha)
      elseif radius > 0 then
        draw_fill_round_rect(cr, bar_x, bar_y, bar_w, bar_h, radius, fill, alpha)
      else
        draw_fill_rect(cr, bar_x, bar_y, bar_w, bar_h, fill, alpha)
      end
    end
  end

  local slp_bar = middle_segments.slp_bar or {}
  if slp_bar.enabled ~= false and middle_void_x and middle_void_y and middle_void_w and middle_void_h and station_bar_y and station_bar_h then
    local bar_w = middle_void_w + px(slp_bar.width_adjust or 0, s)
    local bar_h = px(slp_bar.height or 18, s)
    local slp_center_y = middle_void_y + (middle_void_h / 2)
    local station_center_y = station_bar_y + (station_bar_h / 2)
    local mid_center_y = slp_center_y + (slp_center_y - station_center_y)
    local bar_x = middle_void_x + px(slp_bar.offset_x or 0, s)
    local bar_y = (mid_center_y - (bar_h / 2)) + px(slp_bar.offset_y or 0, s)
    local slp_void_x, slp_void_y, slp_void_w, slp_void_h
    if bar_w > 0 and bar_h > 0 then
      local right_void = slp_bar.right_void or {}
      if right_void.enabled ~= false then
        slp_void_x = middle_void_x + px(right_void.offset_x or -1, s)
        slp_void_w = middle_void_w + px(right_void.width_adjust or 2, s)
        slp_void_h = px(right_void.height or 34, s)
        slp_void_y = bar_y + ((bar_h - slp_void_h) / 2) + px(right_void.offset_y or 0, s)
        if slp_void_w > 0 and slp_void_h > 0 then
          local void_fill = roles[right_void.role or "bg_void"] or roles.bg_void
          local void_alpha = right_void.alpha or 1.0
          local void_radius = px(radius_value(theme, right_void.radius, 0), s)
          if void_radius > 0 then
            draw_fill_round_rect(cr, slp_void_x, slp_void_y, slp_void_w, slp_void_h, void_radius, void_fill, void_alpha)
          else
            draw_fill_rect(cr, slp_void_x, slp_void_y, slp_void_w, slp_void_h, void_fill, void_alpha)
          end
        end
      end

      local fill = roles[slp_bar.role or "chassis_dark"] or roles.chassis_dark
      local alpha = slp_bar.alpha or 1.0
      local radius = px(radius_value(theme, slp_bar.radius, 0), s)
      if radius > 0 then
        draw_fill_round_rect(cr, bar_x, bar_y, bar_w, bar_h, radius, fill, alpha)
      else
        draw_fill_rect(cr, bar_x, bar_y, bar_w, bar_h, fill, alpha)
      end

      local lower_rect = middle_segments.lower_rect or {}
      local lower_rect_x, lower_rect_y, lower_rect_w, lower_rect_h
      if lower_rect.enabled ~= false and slp_void_x and slp_void_y and slp_void_h then
        lower_rect_w = px(lower_rect.width or 536, s)
        lower_rect_h = px(lower_rect.height or 52, s)
        lower_rect_x = middle_void_x - px(lower_rect.gap_x or 8, s) - lower_rect_w + px(lower_rect.offset_x or 0, s)
        lower_rect_y = slp_void_y + slp_void_h + px(lower_rect.offset_y or 0, s)
        if lower_rect_w > 0 and lower_rect_h > 0 then
          local rect_fill = roles[lower_rect.role or "chassis_dark"] or roles.chassis_dark
          local rect_alpha = lower_rect.alpha or 1.0
          local rect_radius = px(radius_value(theme, lower_rect.radius, 0), s)
          if lower_rect.corners then
            draw_selective_fill_panel(cr, lower_rect_x, lower_rect_y, lower_rect_w, lower_rect_h, rect_radius, lower_rect.corners, rect_fill, rect_alpha)
          elseif rect_radius > 0 then
            draw_fill_round_rect(cr, lower_rect_x, lower_rect_y, lower_rect_w, lower_rect_h, rect_radius, rect_fill, rect_alpha)
          else
            draw_fill_rect(cr, lower_rect_x, lower_rect_y, lower_rect_w, lower_rect_h, rect_fill, rect_alpha)
          end
        end
      end

      local lower_rect_left = middle_segments.lower_rect_left or {}
      if lower_rect_left.enabled ~= false and left_bar_x and left_bar_w and lower_rect_x and lower_rect_y and lower_rect_h then
        local rect_x = left_bar_x + left_bar_w + px(lower_rect_left.gap_left or 8, s) + px(lower_rect_left.offset_x or 0, s)
        local rect_y = lower_rect_y + px(lower_rect_left.offset_y or 0, s)
        local rect_w = lower_rect_x - px(lower_rect_left.gap_right or 8, s) - rect_x + px(lower_rect_left.width_adjust or 0, s)
        local rect_h = px(lower_rect_left.height or lower_rect_h / s, s)
        if rect_w > 0 and rect_h > 0 then
          local fill = roles[lower_rect_left.role or "chassis_dark"] or roles.chassis_dark
          local alpha = lower_rect_left.alpha or 1.0
          local radius = px(radius_value(theme, lower_rect_left.radius, 0), s)
          if lower_rect_left.corners then
            draw_selective_fill_panel(cr, rect_x, rect_y, rect_w, rect_h, radius, lower_rect_left.corners, fill, alpha)
          elseif radius > 0 then
            draw_fill_round_rect(cr, rect_x, rect_y, rect_w, rect_h, radius, fill, alpha)
          else
            draw_fill_rect(cr, rect_x, rect_y, rect_w, rect_h, fill, alpha)
          end
        end
      end
    end
  end

  local section_labels = env_labels.sections or {}
  draw_left_label(cr, frame_x, frame_y, section_labels.weather, font_panel, theme, s, "WEATHER", "chassis_light", "panel_title")
  if metar_x and metar_y and metar_w and metar_h then
    draw_left_label(cr, metar_x + (metar_w / 2), metar_y + (metar_h / 2), section_labels.metar, font_panel, theme, s, "METAR", "tone0", "data")
  end
  if metar_x and metar_y and metar_w and metar_h and station_void_y then
    local taf_center_y = ((metar_y + metar_h) + station_void_y) / 2
    draw_left_label(cr, metar_x + (metar_w / 2), taf_center_y, section_labels.taf, font_panel, theme, s, "TAF", "tone0", "data")
  end
  draw_left_label(cr, frame_x, middle_y, section_labels.station_model, font_panel, theme, s, "STATION MODEL", "chassis_light", "panel_title")
  draw_left_label(cr, frame_x, bottom_y, section_labels.atmos_array, font_panel, theme, s, "ATMOS ARRAY", "chassis_light", "panel_title")
  draw_left_label(cr, frame_x, bottom_y, section_labels.biome_array, font_panel, theme, s, "BIOME ARRAY", "chassis_light", "panel_title")

  draw_group_title(
    cr,
    x,
    y,
    env_labels.title or {
      text = "ENVIRONMENTAL",
      x = (cfg.width or 0) / 2,
      y = (cfg.top_inset or cfg.inset or 56) / 2,
      center = true,
      role = "text_primary",
      type = "group_title",
    },
    font_group,
    theme,
    s
  )
end

function M.draw(cr, theme, layout)
  if conky_window == nil then return end

  local w, h = conky_window.width, conky_window.height
  local s = scale_for(layout, w, h)
  local cx = w / 2
  local cy = h / 2

  local lcars = theme.lcars or {}
  local ops = lcars.operations or {}
  local core = lcars.core or {}
  local env = lcars.environmental or {}
  local total_w = px(lcars.overall_width or 2840, s)
  local gap = px(lcars.gap or 40, s)

  local ops_w = px(ops.width or 912, s)
  local core_w = px(core.width or 440, s)
  local env_w = px(env.width or 1408, s)

  local left_x = cx - (total_w / 2)
  local core_x = left_x + ops_w + gap
  local right_x = core_x + core_w + gap

  local ops_y = cy - (px(ops.height or 1328, s) / 2)
  local core_y = cy - (px(core.height or 1152, s) / 2)
  local env_y = cy - (px(env.height or 1328, s) / 2)

  draw_ops_group(cr, left_x, ops_y, ops, theme, s, cx, cy)
  draw_env_group(cr, right_x, env_y, env, theme, s)
  draw_env_left_extension(cr, right_x, env_y, env, theme, s)
  draw_core_group(cr, core_x, core_y, core, theme, s)
end

return M
