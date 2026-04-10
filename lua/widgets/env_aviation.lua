local HOME = os.getenv("HOME") or ""
local SUITE_DIR = os.getenv("CONKY_SUITE_DIR") or (HOME .. "/.config/conky/gtex62-lcars")
local util = dofile(SUITE_DIR .. "/lua/lib/util.lua")

local M = {}

local draw_text_block_left = util.draw_text_block_left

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

local function trim(v)
  return (tostring(v or ""):match("^%s*(.-)%s*$")) or ""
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

local function read_cmd(cmd)
  local p = io.popen(cmd, "r")
  if not p then return "" end
  local out = p:read("*a") or ""
  p:close()
  return trim(out)
end

local function read_metar(cfg)
  if cfg.enabled == false then return "" end
  local station = trim(cfg.station or "KMEM")
  local wrap_col = tonumber(cfg.wrap_col) or 40
  local max_lines = tonumber(cfg.max_lines) or 6
  local pad_cols = tonumber(cfg.pad_cols) or 0

  local cmd = string.format("bash %q %q %d", SUITE_DIR .. "/scripts/metar_ob.sh", station, wrap_col)
  local out = read_cmd(cmd)
  if out == "" then return "" end

  local lines = {}
  for line in out:gmatch("[^\n]+") do
    lines[#lines + 1] = line
  end
  if max_lines > 0 and #lines > max_lines then
    lines[max_lines] = (lines[max_lines] or "") .. "…"
    while #lines > max_lines do table.remove(lines) end
  end

  if pad_cols > 0 then
    local pad = string.rep(" ", pad_cols)
    for i, line in ipairs(lines) do
      lines[i] = pad .. line
    end
  end
  return table.concat(lines, "\n")
end

local function read_taf(cfg)
  if cfg.enabled == false then return "" end
  local station = trim(cfg.station or "KMEM")
  local wrap_col = tonumber(cfg.wrap_col) or 40
  local max_lines = tonumber(cfg.max_lines) or 7
  local cache_ttl = tonumber(cfg.cache_ttl) or 30

  local cmd = string.format("TAF_CACHE_TTL=%d bash %q %d %d %q", cache_ttl, SUITE_DIR .. "/scripts/taf_wrap.sh", wrap_col, max_lines, station)
  local raw = read_cmd(cmd)
  if raw == "" then return "" end

  local lines = {}
  for line in raw:gmatch("[^\n]+") do
    lines[#lines + 1] = line
  end

  local l1 = lines[1]
  if l1 then
    l1 = l1:gsub("^[Tt][Aa][Ff]%s+", "")
    l1 = l1:gsub("^AMD%s+([%w][%w][%w][%w])%s+", "%1 AMD ")
    l1 = l1:gsub("^COR%s+([%w][%w][%w][%w])%s+", "%1 COR ")
    lines[1] = l1
  end

  local pad_cols = tonumber(cfg.pad_cols) or 0
  local indent_cols = tonumber(cfg.indent_cols) or 0
  local pad = string.rep(" ", pad_cols)
  local hang = string.rep(" ", indent_cols)
  for i, line in ipairs(lines) do
    lines[i] = (i == 1) and (pad .. line) or (pad .. hang .. line)
  end

  return table.concat(lines, "\n")
end

function M.draw(cr, theme, layout)
  if conky_window == nil then return end

  local data = ((theme.data or {}).metar_taf or {})
  local style = data.aviation_style or {}
  local metar_cfg = data.metar or {}
  local taf_cfg = data.taf or {}
  if metar_cfg.enabled == false and taf_cfg.enabled == false then return end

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
  local env_w = px(env.width or 1408, s)
  local left_x = cx - (total_w / 2)
  local _ops_y = cy - (px(ops.height or 1280, s) / 2)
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
  local middle_y = env_y + (px(env.height or 1280, s) / 2)

  local right_segments = env.right_segments or {}
  local metar_box = right_segments.metar_box or {}
  local metar_x = field_x + field_w + px(metar_box.offset_x or 0, s)
  local metar_w = (frame_x + frame_w) - (field_x + field_w) + px(metar_box.width_adjust or 0, s)
  local metar_h = px(metar_box.height or 136, s)
  local metar_y = frame_y + px(metar_box.gap_y or 0, s) + px(metar_box.offset_y or 0, s)

  local middle_segments = env.middle_segments or {}
  local station_model_bar = middle_segments.station_model_bar or {}
  local station_bar_w = px(station_model_bar.width or 688, s)
  local station_bar_h = px(station_model_bar.height or 18, s)
  local station_bar_x = (frame_x + frame_w) - station_bar_w + px(station_model_bar.offset_x or 0, s)
  local station_bar_y = middle_y + px(station_model_bar.offset_y or 0, s)
  local right_void = station_model_bar.right_void or {}
  local station_void_h = px(right_void.height or 34, s)
  local station_void_y = station_bar_y + ((station_bar_h - station_void_h) / 2) + px(right_void.offset_y or 0, s)

  local metar_header_line = middle_segments.metar_header_line or {}
  local metar_bar_x = station_bar_x + px(metar_header_line.offset_x or 0, s)
  local metar_bar_y = metar_y + px(metar_header_line.offset_y or 0, s)
  local metar_bar_h = px(metar_header_line.height or 12, s)

  local taf_header_line = middle_segments.taf_header_line or {}
  local taf_bar_x = station_bar_x + px(taf_header_line.offset_x or 0, s)
  local taf_bar_y = metar_y + metar_h + px(taf_header_line.offset_y or 0, s)
  local taf_bar_h = px(taf_header_line.height or 12, s)

  local roles = theme.lcars_roles or {}
  local font = resolve_font(theme, style.font, theme.fonts.value_mono or theme.fonts.value_c)
  local size = tonumber(style.size) or 16
  local color = roles[style.role or "tone0"] or roles.tone0 or roles.chassis_dark
  local alpha = tonumber(style.alpha) or 1.0
  local line_gap = px(style.line_gap or 4, s)

  local metar_text = read_metar(metar_cfg)
  if metar_text ~= "" then
    draw_text_block_left(
      cr,
      metar_bar_x + px(metar_cfg.x or 8, s),
      metar_bar_y + metar_bar_h + px(metar_cfg.y or 28, s),
      metar_text,
      font,
      px(size, s),
      color,
      alpha,
      line_gap
    )
  end

  local taf_text = read_taf(taf_cfg)
  if taf_text ~= "" then
    draw_text_block_left(
      cr,
      taf_bar_x + px(taf_cfg.x or 8, s),
      taf_bar_y + taf_bar_h + px(taf_cfg.y or 12, s),
      taf_text,
      font,
      px(size, s),
      color,
      alpha,
      line_gap
    )
  end
end

return M
