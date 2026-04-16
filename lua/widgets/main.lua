require "cairo"

local HOME = os.getenv("HOME") or ""
local SUITE_DIR = os.getenv("CONKY_SUITE_DIR") or (HOME .. "/.config/conky/gtex62-lcars")
local util = dofile(SUITE_DIR .. "/lua/lib/util.lua")
local get_theme = util.get_theme
local wan_ip_text = util.wan_ip_text
local github_clones_total_text = util.github_clones_total_text
local chassis = dofile(SUITE_DIR .. "/lua/ui/chassis.lua")
local system_meters = dofile(SUITE_DIR .. "/lua/widgets/system_meters.lua")
local time_panel = dofile(SUITE_DIR .. "/lua/widgets/time_panel.lua")
local calendar_linear = dofile(SUITE_DIR .. "/lua/widgets/calendar_linear.lua")
local env_aviation = dofile(SUITE_DIR .. "/lua/widgets/env_aviation.lua")
local env_weather = dofile(SUITE_DIR .. "/lua/widgets/env_weather.lua")
local env_vertical_meters = dofile(SUITE_DIR .. "/lua/widgets/env_vertical_meters.lua")
local env_station_model = dofile(SUITE_DIR .. "/lua/widgets/env_station_model.lua")
local WAN_IP_SCRIPT = SUITE_DIR .. "/scripts/wan_ip.sh"

---@diagnostic disable-next-line: lowercase-global
function conky_wan_ip_text()
  os.execute("/usr/bin/env bash -lc " .. string.format("%q", WAN_IP_SCRIPT .. " >/dev/null 2>&1"))
  return wan_ip_text()
end

---@diagnostic disable-next-line: lowercase-global
function conky_github_clones_total_text()
  return github_clones_total_text()
end

---@diagnostic disable-next-line: lowercase-global
function conky_draw_lcars()
  if conky_window == nil then return end

  local w, h = conky_window.width, conky_window.height
  local cs = cairo_xlib_surface_create(conky_window.display, conky_window.drawable, conky_window.visual, w, h)
  local cr = cairo_create(cs)

  local t = get_theme()
  local layout = t.layout or {}

  if type(chassis.draw) == "function" then
    chassis.draw(cr, t, layout)
  end
  if type(system_meters.draw) == "function" then
    system_meters.draw(cr, t, layout)
  end
  if type(calendar_linear.draw) == "function" then
    calendar_linear.draw(cr, t, layout)
  end
  if type(time_panel.draw) == "function" then
    time_panel.draw(cr, t, layout)
  end
  if type(env_aviation.draw) == "function" then
    env_aviation.draw(cr, t, layout)
  end
  if type(env_vertical_meters.draw) == "function" then
    env_vertical_meters.draw(cr, t, layout)
  end
  if type(env_weather.draw) == "function" then
    env_weather.draw(cr, t, layout)
  end
  if type(env_station_model.draw) == "function" then
    env_station_model.draw(cr, t, layout)
  end

  cairo_destroy(cr)
  cairo_surface_destroy(cs)
  cr = nil
end
