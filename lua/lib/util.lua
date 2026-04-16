-- Shared theme/drawing helpers for widgets.
local M = {}

local HOME = os.getenv("HOME") or ""
local SUITE_DIR = os.getenv("CONKY_SUITE_DIR") or (HOME .. "/.config/conky/gtex62-lcars")
local SUITE_NAME = SUITE_DIR:match("([^/]+)$") or "gtex62-lcars"
local CACHE_DIR = os.getenv("CONKY_CACHE_DIR") or ((os.getenv("XDG_CACHE_HOME") or (HOME .. "/.cache")) .. "/conky")
local GITHUB_CACHE_DIR = os.getenv("CONKY_GITHUB_SHARED_CACHE_DIR") or (CACHE_DIR .. "/github-traffic")
local THEME = nil
local THEME_MTIME = nil
local THEME_LAST_CHECK = nil

local function theme_path()
  return os.getenv("CONKY_THEME_PATH") or (SUITE_DIR .. "/theme.lua")
end

local function file_mtime(path)
  local candidates = {
    string.format("stat -c %%Y %q 2>/dev/null", path),
    string.format("stat -f %%m %q 2>/dev/null", path),
  }
  for _, cmd in ipairs(candidates) do
    local p = io.popen(cmd, "r")
    if p then
      local out = p:read("*a") or ""
      p:close()
      local mtime = tonumber(out:match("(%d+)"))
      if mtime ~= nil then
        return mtime
      end
    end
  end
  return nil
end

local function safe_dofile(path)
  local ok, t = pcall(dofile, path)
  if ok and type(t) == "table" then
    return t
  end
  return nil
end

local function get_theme()
  local path = theme_path()
  if THEME ~= nil then
    local now = os.time()
    if THEME_LAST_CHECK == now then
      return THEME
    end
    THEME_LAST_CHECK = now
    local mtime = file_mtime(path)
    if mtime == nil or mtime == THEME_MTIME then return THEME end
    local next_theme = safe_dofile(path)
    if next_theme ~= nil then
      THEME = next_theme
      THEME_MTIME = mtime
    end
    return THEME
  end
  THEME_LAST_CHECK = os.time()
  local mtime = file_mtime(path)
  THEME = safe_dofile(path) or {}
  THEME_MTIME = mtime
  return THEME
end

local function screenshot_override(key)
  local t = get_theme()
  local ss = t.screenshot or {}
  local v = ss[key]
  if v ~= nil and v ~= "" then return v end
  return nil
end

local function file_read_trim(path)
  local f = io.open(path, "r")
  if not f then return "" end
  local s = f:read("*a") or ""
  f:close()
  return s:gsub("%s+", "")
end

local function wan_ip_text()
  local override = screenshot_override("wan_ip")
  if override then return override end
  local raw = file_read_trim(CACHE_DIR .. "/wan_ip")
  if raw == "" then return "(resolving...)" end
  return raw
end

local function github_clones_total_text()
  local t = get_theme()
  local cfg = (((t or {}).data or {}).system or {}).github_traffic or {}
  if cfg.enabled == false then return "" end
  local repo = tostring(cfg.repo or "")
  if repo == "" then return "" end
  local slug = repo:gsub("[^%w]", "_")
  return file_read_trim(GITHUB_CACHE_DIR .. "/" .. slug .. ".total")
end

local function scale(v)
  local t = get_theme()
  local s = tonumber(t.scale) or 1.0
  return v * s
end

local function font_profile_for(font_face)
  if type(font_face) ~= "string" then return nil end
  local family = font_face
  local colon = family:find(":")
  if colon then family = family:sub(1, colon - 1) end
  family = family:gsub("^%s+", ""):gsub("%s+$", "")
  local t = get_theme()
  local profiles = t.font_profiles
  if type(profiles) ~= "table" then return nil end
  return profiles[family]
end

local function font_y_offset(font_face)
  local profile = font_profile_for(font_face)
  local offset = profile and tonumber(profile.y_offset)
  if not offset or offset == 0 then return 0 end
  return scale(offset)
end

local function font_size_scale(font_face)
  local profile = font_profile_for(font_face)
  local s = profile and tonumber(profile.size_scale)
  if not s or s == 0 then return 1.0 end
  return s
end

local function font_scaled_size(font_face, font_size)
  local size = tonumber(font_size) or 0
  return size * font_size_scale(font_face)
end

local function set_rgba(cr, c, a)
  if type(c) == "table" then
    local r = c[1] or 1
    local g = c[2] or 1
    local b = c[3] or 1
    local alpha = (a ~= nil) and a or (c[4] or 1)
    cairo_set_source_rgba(cr, r, g, b, alpha)
    return
  end
  cairo_set_source_rgba(cr, 1, 1, 1, a or 1)
end

local function hex_to_rgba(hex, a)
  if type(hex) == "table" then
    return hex[1] or 1, hex[2] or 1, hex[3] or 1, (a ~= nil and a or (hex[4] or 1))
  end
  if type(hex) ~= "string" then
    return 1, 1, 1, (a ~= nil and a or 1)
  end
  hex = hex:gsub("#", "")
  local r_ = tonumber(hex:sub(1, 2), 16) or 255
  local g_ = tonumber(hex:sub(3, 4), 16) or 255
  local b_ = tonumber(hex:sub(5, 6), 16) or 255
  return r_ / 255, g_ / 255, b_ / 255, (a ~= nil and a or 1)
end

local function draw_text_center(cr, x, y, txt, font_face, font_size, col, alpha)
  if txt == nil or txt == "" then return end
  y = y + font_y_offset(font_face)
  local size = font_scaled_size(font_face, font_size)
  set_rgba(cr, col, alpha)
  cairo_select_font_face(cr, font_face, CAIRO_FONT_SLANT_NORMAL, CAIRO_FONT_WEIGHT_NORMAL)
  cairo_set_font_size(cr, size)
  local ext = cairo_text_extents_t:create()
  cairo_text_extents(cr, txt, ext)
  cairo_move_to(cr, x - (ext.width / 2 + ext.x_bearing), y)
  cairo_show_text(cr, txt)
end

local function draw_text_center_mid(cr, x, y, txt, font_face, font_size, col, alpha)
  if txt == nil or txt == "" then return end
  y = y + font_y_offset(font_face)
  local size = font_scaled_size(font_face, font_size)
  set_rgba(cr, col, alpha)
  cairo_select_font_face(cr, font_face, CAIRO_FONT_SLANT_NORMAL, CAIRO_FONT_WEIGHT_NORMAL)
  cairo_set_font_size(cr, size)
  local ext = cairo_text_extents_t:create()
  cairo_text_extents(cr, txt, ext)
  cairo_move_to(cr, x - (ext.width / 2 + ext.x_bearing), y + (ext.height / 2))
  cairo_show_text(cr, txt)
end

local function draw_text_center_rotated(cr, x, y, txt, font_face, font_size, col, alpha, rot)
  if txt == nil or txt == "" then return end
  y = y + font_y_offset(font_face)
  local size = font_scaled_size(font_face, font_size)
  set_rgba(cr, col, alpha)
  cairo_select_font_face(cr, font_face, CAIRO_FONT_SLANT_NORMAL, CAIRO_FONT_WEIGHT_NORMAL)
  cairo_set_font_size(cr, size)
  local ext = cairo_text_extents_t:create()
  cairo_text_extents(cr, txt, ext)
  cairo_save(cr)
  cairo_translate(cr, x, y)
  cairo_rotate(cr, rot)
  cairo_move_to(cr, -(ext.width / 2 + ext.x_bearing), ext.height / 2)
  cairo_show_text(cr, txt)
  cairo_restore(cr)
end

local function draw_text_center_fixed(cr, x, y, txt, font_face, font_size, col, alpha)
  if txt == nil or txt == "" then return end
  y = y + font_y_offset(font_face)
  local size = font_scaled_size(font_face, font_size)
  set_rgba(cr, col, alpha)
  cairo_select_font_face(cr, font_face, CAIRO_FONT_SLANT_NORMAL, CAIRO_FONT_WEIGHT_NORMAL)
  cairo_set_font_size(cr, size)

  local ext_digit = cairo_text_extents_t:create()
  cairo_text_extents(cr, "8", ext_digit)
  local digit_w = ext_digit.x_advance

  local ext_colon = cairo_text_extents_t:create()
  cairo_text_extents(cr, ":", ext_colon)
  local colon_w = ext_colon.x_advance

  local total_w = 0
  for ch in txt:gmatch(".") do
    total_w = total_w + (ch == ":" and colon_w or digit_w)
  end

  local cursor_x = x - total_w / 2
  for ch in txt:gmatch(".") do
    local slot_w = (ch == ":" and colon_w or digit_w)
    local ext = cairo_text_extents_t:create()
    cairo_text_extents(cr, ch, ext)
    local draw_x = cursor_x + (slot_w / 2) - (ext.width / 2 + ext.x_bearing)
    cairo_move_to(cr, draw_x, y)
    cairo_show_text(cr, ch)
    cursor_x = cursor_x + slot_w
  end
end

local function draw_text_left(cr, x, y, txt, font_face, font_size, col, alpha)
  if txt == nil or txt == "" then return end
  y = y + font_y_offset(font_face)
  local size = font_scaled_size(font_face, font_size)
  set_rgba(cr, col, alpha)
  cairo_select_font_face(cr, font_face, CAIRO_FONT_SLANT_NORMAL, CAIRO_FONT_WEIGHT_NORMAL)
  cairo_set_font_size(cr, size)
  cairo_move_to(cr, x, y)
  cairo_show_text(cr, txt)
end

local function draw_text_right(cr, x, y, txt, font_face, font_size, col, alpha)
  if txt == nil or txt == "" then return end
  y = y + font_y_offset(font_face)
  local size = font_scaled_size(font_face, font_size)
  set_rgba(cr, col, alpha)
  cairo_select_font_face(cr, font_face, CAIRO_FONT_SLANT_NORMAL, CAIRO_FONT_WEIGHT_NORMAL)
  cairo_set_font_size(cr, size)
  local ext = cairo_text_extents_t:create()
  cairo_text_extents(cr, txt, ext)
  cairo_move_to(cr, x - (ext.width + ext.x_bearing), y)
  cairo_show_text(cr, txt)
end

local function draw_text_right_mid(cr, x, y, txt, font_face, font_size, col, alpha)
  if txt == nil or txt == "" then return end
  y = y + font_y_offset(font_face)
  local size = font_scaled_size(font_face, font_size)
  set_rgba(cr, col, alpha)
  cairo_select_font_face(cr, font_face, CAIRO_FONT_SLANT_NORMAL, CAIRO_FONT_WEIGHT_NORMAL)
  cairo_set_font_size(cr, size)
  local ext = cairo_text_extents_t:create()
  cairo_text_extents(cr, txt, ext)
  cairo_move_to(cr, x - (ext.width + ext.x_bearing), y + (ext.height / 2))
  cairo_show_text(cr, txt)
end

local function draw_text_block_left(cr, x, y, txt, font_face, font_size, col, alpha, line_gap)
  if txt == nil or txt == "" then return end
  local step = font_scaled_size(font_face, font_size) + (line_gap or 0)
  local i = 0
  for line in tostring(txt):gmatch("[^\r\n]+") do
    if line ~= "" then
      draw_text_left(cr, x, y + (i * step), line, font_face, font_size, col, alpha)
      i = i + 1
    end
  end
end

local function file_exists(path)
  local f = io.open(path, "r")
  if f then
    f:close(); return true
  end
  return false
end

local function read_file(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local s = f:read("*a")
  f:close()
  return s
end

local function expand_vars(val)
  if type(val) ~= "string" then return val end
  local function get_var(k)
    if k == "CONKY_SUITE_DIR" then return SUITE_DIR end
    if k == "CONKY_CACHE_DIR" then return CACHE_DIR end
    if k == "XDG_CACHE_HOME" then return os.getenv("XDG_CACHE_HOME") or (HOME .. "/.cache") end
    if k == "HOME" then return HOME end
    return os.getenv(k) or ""
  end
  local out = val
  out = out:gsub("^~", HOME)
  out = out:gsub("%${([%w_]+)}", function(k) return get_var(k) end)
  out = out:gsub("%$([%w_]+)", function(k) return get_var(k) end)
  return out
end

local function parse_vars_file(path)
  local out = {}
  local s = read_file(path)
  if not s then return out end
  for line in s:gmatch("[^\r\n]+") do
    line = line:gsub("#.*$", ""):gsub("^%s+", ""):gsub("%s+$", "")
    if line ~= "" then
      local k, v = line:match("^([A-Za-z_][A-Za-z0-9_]*)%s*=%s*(.-)%s*$")
      if k and v then out[k] = expand_vars(v) end
    end
  end
  return out
end

M.get_theme = get_theme
M.screenshot_override = screenshot_override
M.wan_ip_text = wan_ip_text
M.github_clones_total_text = github_clones_total_text
M.set_rgba = set_rgba
M.hex_to_rgba = hex_to_rgba
M.draw_text_center = draw_text_center
M.draw_text_center_mid = draw_text_center_mid
M.draw_text_center_rotated = draw_text_center_rotated
M.draw_text_center_fixed = draw_text_center_fixed
M.draw_text_left = draw_text_left
M.draw_text_right = draw_text_right
M.draw_text_right_mid = draw_text_right_mid
M.draw_text_block_left = draw_text_block_left
M.file_exists = file_exists
M.read_file = read_file
M.parse_vars_file = parse_vars_file
M.expand_vars = expand_vars
M.suite_dir = SUITE_DIR
M.cache_dir = CACHE_DIR
M.github_cache_dir = GITHUB_CACHE_DIR

return M
