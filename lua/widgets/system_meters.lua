local HOME = os.getenv("HOME") or ""
local SUITE_DIR = os.getenv("CONKY_SUITE_DIR") or (HOME .. "/.config/conky/gtex62-lcars")
local util = dofile(SUITE_DIR .. "/lua/lib/util.lua")

local M = {}

local mounted_paths = {}
local mounted_paths_checked_at = 0
local MOUNT_CACHE_TTL = 5

local set_rgba = util.set_rgba
local draw_text_center_mid = util.draw_text_center_mid
local draw_text_right_mid = util.draw_text_right_mid

local function unescape_mount_path(path)
  return (path or "")
    :gsub("\\040", " ")
    :gsub("\\011", "\t")
    :gsub("\\012", "\n")
    :gsub("\\134", "\\")
end

local function refresh_mounted_paths()
  local now = os.time()
  if mounted_paths_checked_at ~= 0 and (now - mounted_paths_checked_at) < MOUNT_CACHE_TTL then
    return mounted_paths
  end

  mounted_paths_checked_at = now
  mounted_paths = {}

  local f = io.open("/proc/mounts", "r")
  if not f then return mounted_paths end

  for line in f:lines() do
    local _, mount_path = line:match("^(%S+)%s+(%S+)")
    if mount_path and mount_path ~= "" then
      mounted_paths[unescape_mount_path(mount_path)] = true
    end
  end

  f:close()
  return mounted_paths
end

local function is_mounted_path(path)
  if path == "/" then return true end
  if path == nil or path == "" then return false end
  return refresh_mounted_paths()[path] == true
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

local function resolve_font(theme, font_value, fallback)
  if type(font_value) == "string" then
    return (theme.fonts and theme.fonts[font_value]) or font_value or fallback
  end
  return fallback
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

local function draw_fill_rect(cr, x, y, w, h, fill, alpha)
  cairo_rectangle(cr, x, y, w, h)
  fill_and_stroke(cr, fill, alpha or 1.0, nil, nil, 0)
end

local function draw_fill_stroke_rect(cr, x, y, w, h, fill, fill_alpha, stroke, stroke_alpha, stroke_w)
  cairo_rectangle(cr, x, y, w, h)
  fill_and_stroke(cr, fill, fill_alpha or 1.0, stroke, stroke_alpha or 1.0, stroke_w or 0)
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
    draw_fill_rect(cr, left_x + px(left_void.offset_x or 0, s), left_y + px(left_void.offset_y or 0, s), px(left_void.width or left.width or 96, s), left_h + px(left_void.height_adjust or 0, s), roles[left_void.role or "bg_void"] or roles.bg_void, left_void.alpha or 1.0)
  end
  draw_fill_rect(cr, left_x, left_y, left_w, left_h, roles[left.role or "chassis_light"] or roles.chassis_light, left.alpha or 1.0)

  local left_text = trim(left.text or "")
  if left.source and left.source ~= "" then
    left_text = select(1, resolve_metric_channel(left))
    if left_text == "" then
      left_text = trim(left.fallback_text or left.text or "")
    end
  end

  if left_text ~= "" then
    draw_text_center_mid(cr, left_x + (left_w / 2), left_y + (left_h / 2), left_text, resolve_font(theme, left.font, theme.fonts.title_b), type_scale[left.type or "data"] or type_scale.data, roles[left.text_role or "tone0"] or roles.tone0 or roles.chassis_dark, 1.0)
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
        if top_value_pct ~= nil then top_tri_cx = tri_min_x + (tri_span * top_value_pct) + tri_offset_x end
        if bottom_value_pct ~= nil then bottom_tri_cx = tri_min_x + (tri_span * bottom_value_pct) + tri_offset_x end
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
          draw_text_center_mid(cr, value_x + (value_w / 2), top_value_y + (value_h / 2), top_value_text, resolve_font(theme, top_value.font, theme.fonts.title_b), type_scale[top_value.type or "technical"] or type_scale.technical, roles[top_value.text_role or "tone0"] or roles.tone0 or roles.chassis_dark, 1.0)
        end
        if bottom_value_text ~= "" then
          draw_text_center_mid(cr, value_x + (value_w / 2), bottom_value_y + (value_h / 2), bottom_value_text, resolve_font(theme, bottom_value.font, theme.fonts.title_b), type_scale[bottom_value.type or "technical"] or type_scale.technical, roles[bottom_value.text_role or "tone0"] or roles.tone0 or roles.chassis_dark, 1.0)
        end
      end
    end
  end

  if top.text and top.text ~= "" then
    draw_text_center_mid(cr, stack_x + (box_w / 2), left_y + (box_h / 2), top.text, resolve_font(theme, top.font, theme.fonts.title_b), type_scale[top.type or "technical"] or type_scale.technical, roles[top.text_role or "tone0"] or roles.tone0 or roles.chassis_dark, 1.0)
  end
  if bottom.text and bottom.text ~= "" then
    draw_text_center_mid(cr, stack_x + (box_w / 2), left_y + box_h + gap_y + (box_h / 2), bottom.text, resolve_font(theme, bottom.font, theme.fonts.title_b), type_scale[bottom.type or "technical"] or type_scale.technical, roles[bottom.text_role or "tone0"] or roles.tone0 or roles.chassis_dark, 1.0)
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
  local stack_min = tonumber(stack.min) or tonumber(cfg.min) or 0
  local stack_max = tonumber(stack.max) or tonumber(cfg.max) or 100

  local function item_metric(item)
    local text = trim(item.value_text or "")
    local pct = nil

    if (item.source and item.source ~= "") or (item.ping_host and item.ping_host ~= "") then
      local metric_cfg = {}
      for k, v in pairs(item) do
        metric_cfg[k] = v
      end
      if metric_cfg.format == nil then metric_cfg.format = item.value_format or stack.value_format end
      if metric_cfg.format_large == nil then metric_cfg.format_large = item.value_format_large or stack.value_format_large end
      if metric_cfg.large_threshold == nil then metric_cfg.large_threshold = item.large_threshold or stack.large_threshold end
      if metric_cfg.large_div == nil then metric_cfg.large_div = item.large_div or stack.large_div end
      if metric_cfg.display_mul == nil then metric_cfg.display_mul = item.display_mul or stack.display_mul end
      if metric_cfg.min == nil then metric_cfg.min = item.min or stack.min end
      if metric_cfg.max == nil then metric_cfg.max = item.max or stack.max end
      local resolved_text, _, resolved_pct = resolve_metric_channel(metric_cfg)
      if resolved_text ~= "" then text = resolved_text end
      pct = resolved_pct
      return text, pct
    end

    local path = item.path
    local kind = tostring(item.kind or item.type_key or "fs")
    if not path or path == "" then
      return text, pct
    end

    local value = 0
    if kind == "swap" or path == "swap" then
      value = to_num(cparse("${swapperc}")) or 0
    elseif kind == "mount" then
      if is_mounted_path(path) then
        value = to_num(cparse("${fs_used_perc " .. path .. "}")) or 0
      else
        value = 0
      end
    else
      value = to_num(cparse("${fs_used_perc " .. path .. "}")) or 0
    end

    if stack_max > stack_min then
      pct = clamp((value - stack_min) / (stack_max - stack_min), 0, 1)
    end

    local fmt = item.value_format or stack.value_format or "%03.0f"
    local ok, formatted = pcall(string.format, fmt, value)
    if ok then
      text = formatted
    else
      text = tostring(value)
    end

    return text, pct
  end

  local left_x = x + px(cfg.x or 0, s)
  local left_y = y + px(cfg.y or 0, s)
  local left_w = px(left.width or 96, s)
  local left_h = px(left.height or 180, s)
  if left_void.enabled ~= false then
    draw_fill_rect(cr, left_x + px(left_void.offset_x or 0, s), left_y + px(left_void.offset_y or 0, s), px(left_void.width or left.width or 96, s), left_h + px(left_void.height_adjust or 0, s), roles[left_void.role or "bg_void"] or roles.bg_void, left_void.alpha or 1.0)
  end
  draw_fill_rect(cr, left_x, left_y, left_w, left_h, roles[left.role or "chassis_light"] or roles.chassis_light, left.alpha or 1.0)
  if left.text and left.text ~= "" then
    draw_text_center_mid(cr, left_x + (left_w / 2), left_y + (left_h / 2), left.text, resolve_font(theme, left.font, theme.fonts.title_b), type_scale[left.type or "data"] or type_scale.data, roles[left.text_role or "tone0"] or roles.tone0 or roles.chassis_dark, 1.0)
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
    draw_fill_rect(cr, stack_x + px(stack_void.offset_x or 0, s), left_y + px(stack_void.offset_y or 0, s), box_w + px(stack_void.width_adjust or 0, s), stack_h + px(stack_void.height_adjust or 0, s), roles[stack_void.role or "bg_void"] or roles.bg_void, stack_void.alpha or 1.0)
  end

  for i, item in ipairs(items) do
    local iy = left_y + ((i - 1) * (box_h + gap_y))
    local fill = roles[item.role or stack.role or "chassis_light"] or roles.chassis_light
    local alpha = item.alpha or stack_alpha
    draw_fill_rect(cr, stack_x, iy, box_w, box_h, fill, alpha)

    if item.text and item.text ~= "" then
      draw_text_center_mid(cr, stack_x + (box_w / 2), iy + (box_h / 2), item.text, resolve_font(theme, item.font, theme.fonts.title_b), type_scale[item.type or "label"] or type_scale.label, roles[item.text_role or "tone0"] or roles.tone0 or roles.chassis_dark, 1.0)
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
          local value_text, value_pct = item_metric(item)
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
          local tri_cx = tri_max_x + tri_offset_x + px(item.triangle_offset_x or 0, s)
          if value_pct ~= nil then
            local tri_span = tri_max_x - tri_min_x
            if tri_span < 0 then tri_span = 0 end
            tri_cx = tri_min_x + (tri_span * value_pct) + tri_offset_x + px(item.triangle_offset_x or 0, s)
          end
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
          local value_text = item_metric(item)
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

          local value_display = value_text
          if type(value_display) == "table" then value_display = value_display[1] end
          if value_display and value_display ~= "" then
            draw_text_center_mid(cr, value_x + (value_w / 2), value_y + (value_h / 2), value_display, resolve_font(theme, item.value_font or value_box.font, theme.fonts.title_b), type_scale[item.value_type or value_box.type or "data"] or type_scale.data, roles[item.value_text_role or value_box.text_role or "tone0"] or roles.tone0 or roles.chassis_dark, 1.0)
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
    draw_fill_rect(cr, void_x, void_y, void_w, void_h, roles[void_cfg.role or "bg_void"] or roles.bg_void, void_cfg.alpha or 1.0)
  end

  local cy = box_y
  for i, item in ipairs(items) do
    local item_h = px(item.height or cfg.box_height or 35, s)
    local fill_role = item.role or "chassis_light"
    local fill = roles[fill_role] or roles.chassis_light
    local alpha = item.alpha or cfg.alpha or 1.0

    local label_text = trim(item.label or "")
    if item.label_source and item.label_source ~= "" then
      label_text = select(1, resolve_metric_channel({
        source = item.label_source,
        text = item.label,
        fallback_text = item.label,
      }))
      if label_text == "" then
        label_text = trim(item.label or "")
      end
    end

    if label_text ~= "" then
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
      draw_text_right_mid(cr, text_x, text_y, label_text, resolve_font(theme, item.label_font or label_col.font, theme.fonts.title_b), type_scale[item.label_type or label_col.type or "label"] or type_scale.label, text_role, item.label_alpha or label_col.text_alpha or 1.0)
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

    local item_text = trim(item.text or "")
    if item.source and item.source ~= "" then
      item_text = select(1, resolve_metric_channel(item))
      if item_text == "" then
        item_text = trim(item.fallback_text or item.text or "")
      end
    end

    if item_text ~= "" then
      draw_text_center_mid(cr, box_x + (box_w / 2), cy + (item_h / 2) + px(item.text_offset_y or 0, s), item_text, resolve_font(theme, item.font, theme.fonts.title_b), type_scale[item.type or "data"] or type_scale.data, roles[text_role_name] or roles.tone0 or roles.chassis_dark, 1.0)
    end

    local sub_text = trim(item.subtext or "")
    if item.subsource and item.subsource ~= "" then
      sub_text = select(1, resolve_metric_channel({
        source = item.subsource,
        text = item.subtext,
        fallback_text = item.sub_fallback_text or item.subtext,
        format = item.sub_format,
        parse = item.sub_parse,
      }))
      if sub_text == "" then
        sub_text = trim(item.sub_fallback_text or item.subtext or "")
      end
    end
    if sub_text ~= "" then
      local sub_role_name = item.sub_text_role or text_role_name
      draw_text_center_mid(cr, box_x + (box_w / 2), cy + (item_h / 2) + px(item.sub_offset_y or -8, s), sub_text, resolve_font(theme, item.sub_font or item.font, theme.fonts.title_b), type_scale[item.sub_type or "technical"] or type_scale.technical, roles[sub_role_name] or roles.tone0 or roles.chassis_dark, item.sub_alpha or 1.0)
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
      draw_fill_rect(cr, fill_x, fill_y, fill_w, fill_h, roles[fill_shape.role or "chassis_light"] or roles.chassis_light, fill_shape.alpha or 1.0)
      local fill_text = trim(fill_shape.text or "")
      if fill_shape.source and fill_shape.source ~= "" then
        fill_text = select(1, resolve_metric_channel(fill_shape))
        if fill_text == "" then
          fill_text = trim(fill_shape.fallback_text or fill_shape.text or "")
        end
      end
      if fill_text ~= "" then
        draw_text_center_mid(cr, fill_x + (fill_w / 2), fill_y + (fill_h / 2), fill_text, resolve_font(theme, fill_shape.font, theme.fonts.title_b), type_scale[fill_shape.type or "panel_title"] or type_scale.panel_title, roles[fill_shape.text_role or "tone0"] or roles.tone0 or roles.chassis_dark, 1.0)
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
  local text = trim(cfg.text or "")
  if cfg.source and cfg.source ~= "" then
    text = select(1, resolve_metric_channel(cfg))
    if text == "" then
      text = trim(cfg.fallback_text or cfg.text or "")
    end
  end
  local state_text = text:upper()
  local online_value = tostring(cfg.online_value or "ONLINE"):upper()
  local offline_value = tostring(cfg.offline_value or "OFFLINE"):upper()
  local fill_role = cfg.role or "chassis_light"
  if cfg.online_role or cfg.offline_role then
    if state_text == online_value and cfg.online_role then
      fill_role = cfg.online_role
    elseif state_text == offline_value and cfg.offline_role then
      fill_role = cfg.offline_role
    end
  end
  local fill = roles[fill_role] or roles.chassis_light
  local fill_alpha = cfg.alpha or 1.0
  local stroke = roles[cfg.stroke_role or "bg_void"] or roles.bg_void
  local stroke_alpha = cfg.stroke_alpha or 1.0
  local stroke_w = px(cfg.stroke_width or 8, s)
  draw_fill_stroke_rect(cr, bx, by, bw, bh, fill, fill_alpha, stroke, stroke_alpha, stroke_w)
  if text ~= "" then
    local text_size = tonumber(cfg.size) or type_scale[cfg.type or "data"] or type_scale.data
    draw_text_center_mid(cr, bx + (bw / 2), by + (bh / 2), text, resolve_font(theme, cfg.font, theme.fonts.title_b), text_size, roles[cfg.text_role or "tone0"] or roles.tone0 or roles.chassis_dark, 1.0)
  end
end

local function draw_system_github_traffic(cr, sx, vy, section_data, theme, s)
  local gh = (section_data or {}).github_traffic or {}
  if gh.enabled == false then return end

  local display = gh.display or {}
  if display.enabled == false then return end

  local roles = theme.lcars_roles or {}
  local type_scale = theme.type or {}
  local right_boxes = (section_data or {}).right_boxes or {}
  local box_x = sx + px(right_boxes.x or 0, s)
  local box_y = vy + px(right_boxes.y or 0, s)
  local box_w = px(right_boxes.box_width or 96, s)
  local text = select(1, resolve_metric_channel({
    source = "${lua_parse github_clones_total_text}",
    fallback_text = "",
  }))
  if text == "" then return end

  local x = box_x + (box_w / 2) + px(display.offset_x or 0, s)
  local y = box_y + px(display.offset_y or -20, s)
  draw_text_center_mid(
    cr,
    x,
    y,
    text,
    resolve_font(theme, display.font, theme.fonts.title_b),
    type_scale[display.type or "technical"] or type_scale.technical,
    roles[display.role or "tone0"] or roles.tone0 or roles.chassis_dark,
    display.alpha or 1.0
  )
end

local function draw_ops_section_data(cr, section_name, left_x, ops_y, ops, theme, s)
  local shell_void = ops.shell_void or {}
  local shell_void_x, shell_void_y = resolve_rect(left_x, ops_y, shell_void, s, { x = 0, y = 0, width = ops.width, height = ops.height })
  local shell_parent = {
    x = (shell_void_x - left_x) / s,
    y = (shell_void_y - ops_y) / s,
    width = shell_void.width or 0,
    height = shell_void.height or 0,
  }

  local section = ((ops.sections or {})[section_name] or {})
  local sx, sy, sw, sh = resolve_rect(left_x, ops_y, section, s, shell_parent)
  local void_cfg = section.void or {}
  local vx, vy = resolve_rect(left_x, ops_y, void_cfg, s, {
    x = (sx - left_x) / s,
    y = (sy - ops_y) / s,
    width = section.width or 0,
    height = section.height or 0,
  })

  local section_data = ((theme.data or {})[section_name] or {})
  draw_ops_primary_meter(cr, vx, vy, section_data.primary_meter, theme, s)
  draw_ops_primary_meter(cr, vx, vy, section_data.gpu_meter, theme, s)
  draw_ops_stack_meter(cr, vx, vy, section_data.containment_meter, theme, s)
  draw_ops_right_boxes(cr, sx, vy, section_data.right_boxes, theme, s, section_data.primary_meter)
  if section_name == "system" then
    draw_system_github_traffic(cr, sx, vy, section_data, theme, s)
  end
  draw_ops_bottom_box(cr, sx, sy, section_data.bottom_box, theme, s)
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
  local total_w = px(lcars.overall_width or 2840, s)
  local gap = px(lcars.gap or 40, s)
  local ops_w = px(ops.width or 912, s)
  local core_w = px(core.width or 440, s)
  local left_x = cx - (total_w / 2)
  local ops_y = cy - (px(ops.height or 1328, s) / 2)
  local core_x = left_x + ops_w + gap
  local _right_x = core_x + core_w + gap

  draw_ops_section_data(cr, "system", left_x, ops_y, ops, theme, s)
  draw_ops_section_data(cr, "network", left_x, ops_y, ops, theme, s)
end

return M
