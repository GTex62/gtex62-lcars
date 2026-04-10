require "cairo"

local HOME = os.getenv("HOME") or ""
local SUITE_DIR = os.getenv("CONKY_SUITE_DIR") or (HOME .. "/.config/conky/gtex62-lcars")
local util = dofile(SUITE_DIR .. "/lua/lib/util.lua")
local get_theme = util.get_theme
local env_globe = dofile(SUITE_DIR .. "/lua/widgets/env_globe.lua")

---@diagnostic disable-next-line: lowercase-global
function conky_draw_lcars_globe()
  if conky_window == nil then return end

  local w, h = conky_window.width, conky_window.height
  local cs = cairo_xlib_surface_create(conky_window.display, conky_window.drawable, conky_window.visual, w, h)
  local cr = cairo_create(cs)

  local t = get_theme()
  local layout = t.layout or {}

  if type(env_globe.draw) == "function" then
    env_globe.draw(cr, t, layout)
  end

  cairo_destroy(cr)
  cairo_surface_destroy(cs)
  cr = nil
end
