local HOME = os.getenv("HOME") or ""
local SUITE_DIR = os.getenv("CONKY_SUITE_DIR") or (HOME .. "/.config/conky/gtex62-lcars")
local CACHE_DIR = os.getenv("CONKY_CACHE_DIR") or ((os.getenv("XDG_CACHE_HOME") or (HOME .. "/.cache")) .. "/conky")
local WEATHER_CACHE_DIR = os.getenv("CONKY_WEATHER_CACHE_DIR") or CACHE_DIR
local util = dofile(SUITE_DIR .. "/lua/lib/util.lua")
local set_rgba = util.set_rgba
local read_file = util.read_file
local LAND_POINTS = nil
local LAND_POINT_VECTORS = nil
local COAST_RINGS = nil
local COAST_RING_VECTORS = nil
local SPHERE_GRID_CACHE = {}
local SPHERE_GRID_VECTOR_CACHE = {}
local LAND_SPECKLE_CACHE = {}
local SESSION_SPECKLE_SALT = ((os.time() or 0) % 2147483647)
local conky_updates_count
local ROTATION_STATE = {
  key = nil,
  start_ts = nil,
  start_updates = nil,
  start_spin = nil,
}
local LAST_BODY_THETA = {}
local SKY_VARS_CACHE = {
  path = nil,
  updates = nil,
  data = {},
}
local SUN_OWM_CACHE = {
  updates = nil,
  theta = nil,
}
local SOLAR_SPIN_CACHE = {
  bucket = nil,
  spin = nil,
}
local SKY_CACHE_UPDATES = 240
local SUN_OWM_CACHE_UPDATES = 240

local M = {}

local function curve_to(cr, x1, y1, x2, y2, x3, y3)
  local fn = rawget(_G, "cairo_curve_to")
  if fn then
    fn(cr, x1, y1, x2, y2, x3, y3)
  end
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

local function env_anchor(theme, s, w, h)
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

  local right_segments = env.right_segments or {}
  local metar_box = right_segments.metar_box or {}
  local mid_y = env_y + (px(env.height or 1264, s) / 2)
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

  return {
    x = bottom_bar_x + (bottom_bar_w / 2),
    y = mid_y,
    bottom_bar_y = bottom_bar_y,
    frame_x = frame_x,
    frame_w = frame_w,
    field_y = field_y,
    field_h = field_h,
  }
end

local function land_points()
  if LAND_POINTS ~= nil then
    return LAND_POINTS
  end
  local ok, data = pcall(dofile, SUITE_DIR .. "/data/earth_land_points.lua")
  if ok and type(data) == "table" then
    LAND_POINTS = data
  else
    LAND_POINTS = {}
  end
  return LAND_POINTS
end

local function coast_rings()
  if COAST_RINGS ~= nil then
    return COAST_RINGS
  end
  local ok, data = pcall(dofile, SUITE_DIR .. "/data/earth_coast_rings.lua")
  if ok and type(data) == "table" then
    COAST_RINGS = data
  else
    COAST_RINGS = {}
  end
  return COAST_RINGS
end

local function vector_from_lon_lat(lon_deg, lat_deg)
  local lon = math.rad(tonumber(lon_deg) or 0)
  local lat = math.rad(tonumber(lat_deg) or 0)
  local cos_lat = math.cos(lat)
  return {
    x = cos_lat * math.cos(lon),
    y = math.sin(lat),
    z = cos_lat * math.sin(lon),
  }
end

local function land_point_vectors()
  if LAND_POINT_VECTORS ~= nil then
    return LAND_POINT_VECTORS
  end
  local out = {}
  for _, pt in ipairs(land_points()) do
    out[#out + 1] = vector_from_lon_lat(pt[1], pt[2])
  end
  LAND_POINT_VECTORS = out
  return LAND_POINT_VECTORS
end

local function coast_ring_vectors()
  if COAST_RING_VECTORS ~= nil then
    return COAST_RING_VECTORS
  end
  local out = {}
  for _, ring in ipairs(coast_rings()) do
    local vring = {}
    for _, pt in ipairs(ring) do
      vring[#vring + 1] = vector_from_lon_lat(pt[1], pt[2])
    end
    out[#out + 1] = vring
  end
  COAST_RING_VECTORS = out
  return COAST_RING_VECTORS
end

local function sphere_grid_points(step_deg)
  local step = tonumber(step_deg) or 4
  if step <= 0 then step = 4 end
  local key = string.format("%.3f", step)
  if SPHERE_GRID_CACHE[key] then
    return SPHERE_GRID_CACHE[key]
  end
  local pts = {}
  local lat = -88.0
  while lat <= 88.0 do
    local lon = -180.0
    while lon < 180.0 do
      pts[#pts + 1] = { lon, lat }
      lon = lon + step
    end
    lat = lat + step
  end
  SPHERE_GRID_CACHE[key] = pts
  return pts
end

local function sphere_grid_vectors(step_deg)
  local step = tonumber(step_deg) or 4
  if step <= 0 then step = 4 end
  local key = string.format("%.3f", step)
  if SPHERE_GRID_VECTOR_CACHE[key] then
    return SPHERE_GRID_VECTOR_CACHE[key]
  end
  local out = {}
  for _, pt in ipairs(sphere_grid_points(step)) do
    out[#out + 1] = vector_from_lon_lat(pt[1], pt[2])
  end
  SPHERE_GRID_VECTOR_CACHE[key] = out
  return out
end

local function land_speckle_selection(count, ratio)
  local r = tonumber(ratio) or 0
  if count <= 0 or r <= 0 then return nil end
  if r > 1 then r = 1 end
  local key = string.format("%d:%.4f:%d", count, r, SESSION_SPECKLE_SALT)
  if LAND_SPECKLE_CACHE[key] then
    return LAND_SPECKLE_CACHE[key]
  end
  local selected = {}
  for i = 1, count do
    local hash = ((i * 1103515245 + SESSION_SPECKLE_SALT) % 2147483647) / 2147483647
    selected[i] = (hash < r)
  end
  LAND_SPECKLE_CACHE[key] = selected
  return selected
end

local function read_sky_vars(path)
  local updates = conky_updates_count()
  if SKY_VARS_CACHE.path == path and SKY_VARS_CACHE.updates ~= nil and updates ~= nil and updates - SKY_VARS_CACHE.updates < SKY_CACHE_UPDATES then
    return SKY_VARS_CACHE.data
  end
  local out = {}
  local f = io.open(path, "r")
  if not f then
    SKY_VARS_CACHE.path = path
    SKY_VARS_CACHE.updates = updates
    SKY_VARS_CACHE.data = out
    return out
  end
  for line in f:lines() do
    local k, v = line:match("^%s*([A-Za-z0-9_]+)%s*=%s*([%-0-9%.]+)%s*$")
    if k and v then
      out[k] = tonumber(v)
    end
  end
  f:close()
  SKY_VARS_CACHE.path = path
  SKY_VARS_CACHE.updates = updates
  SKY_VARS_CACHE.data = out
  return out
end

local function read_json_num_first(json, key)
  if not json then return nil end
  local m = json:match([["]] .. key .. [["%s*:%s*(%d+)]])
  return m and tonumber(m) or nil
end

local function sun_theta_from_owm()
  local updates = conky_updates_count()
  if SUN_OWM_CACHE.updates ~= nil and updates ~= nil and updates - SUN_OWM_CACHE.updates < SUN_OWM_CACHE_UPDATES then
    return SUN_OWM_CACHE.theta
  end
  local j = read_file(WEATHER_CACHE_DIR .. "/owm_forecast.json")
  local sr = read_json_num_first(j, "sunrise")
  local ss = read_json_num_first(j, "sunset")
  if not sr or not ss then
    j = read_file(WEATHER_CACHE_DIR .. "/owm_current.json")
    sr = read_json_num_first(j, "sunrise")
    ss = read_json_num_first(j, "sunset")
  end
  if not sr or not ss or ss <= sr then
    SUN_OWM_CACHE.updates = updates
    SUN_OWM_CACHE.theta = nil
    return nil
  end

  local now = os.time()
  local day_p = (now - sr) / (ss - sr)
  if day_p >= 0 and day_p <= 1 then
    SUN_OWM_CACHE.updates = updates
    SUN_OWM_CACHE.theta = day_p * 180.0
    return SUN_OWM_CACHE.theta
  end

  local sr_next = sr + 86400
  local ss_prev = ss - 86400
  local night_p
  if now > ss then
    night_p = (now - ss) / (sr_next - ss)
  else
    night_p = (now - ss_prev) / (sr - ss_prev)
  end
  if night_p < 0 then night_p = 0 elseif night_p > 1 then night_p = 1 end
  SUN_OWM_CACHE.updates = updates
  SUN_OWM_CACHE.theta = 180.0 + (night_p * 180.0)
  return SUN_OWM_CACHE.theta
end

local function theta_to_angle(theta_deg)
  if theta_deg == nil then return nil end
  local t = theta_deg % 360
  if t < 0 then t = t + 360 end
  return t
end

local function stable_theta(key, theta)
  if theta == nil then
    return LAST_BODY_THETA[key]
  end
  LAST_BODY_THETA[key] = theta
  return theta
end

local function draw_glyph(cr, x, y, glyph, font_face, font_size, col, alpha, rot)
  if not x or not y or not glyph or glyph == "" then return end
  set_rgba(cr, col, alpha)
  cairo_select_font_face(cr, font_face, CAIRO_FONT_SLANT_NORMAL, CAIRO_FONT_WEIGHT_NORMAL)
  cairo_set_font_size(cr, font_size)

  local ext = (cairo_text_extents_t and cairo_text_extents_t.create) and cairo_text_extents_t:create() or nil
  if ext then cairo_text_extents(cr, glyph, ext) end
  cairo_save(cr)
  cairo_translate(cr, x, y)
  if rot then cairo_rotate(cr, rot) end
  if ext then
    cairo_move_to(cr, -(ext.width / 2 + ext.x_bearing), ext.height / 2)
  else
    cairo_move_to(cr, 0, 0)
  end
  cairo_show_text(cr, glyph)
  cairo_restore(cr)
end

local function draw_circle(cr, x, y, radius, col, alpha)
  if not x or not y then return end
  set_rgba(cr, col, alpha)
  cairo_arc(cr, x, y, radius, 0, 2 * math.pi)
  cairo_fill(cr)
end

local function resolve_color_spec(theme, spec, fallback)
  if type(spec) == "table" then
    return spec
  end
  if type(spec) == "string" and spec ~= "" then
    local roles = theme.lcars_roles or {}
    return roles[spec] or fallback
  end
  return fallback
end

conky_updates_count = function()
  if type(conky_parse) ~= "function" then return nil end
  local ok, out = pcall(conky_parse, "${updates}")
  if not ok then return nil end
  return tonumber(tostring(out or ""):match("(%d+)"))
end

function M.draw(cr, theme, layout)
  if conky_window == nil then return end

  local cfg = ((theme.data or {}).earth_globe or {})
  if cfg.enabled == false then return end

  local w, h = conky_window.width, conky_window.height
  local s = scale_for(layout, w, h)
  local anchor = env_anchor(theme, s, w, h)

  local cx = anchor.x + px(cfg.offset_x or 0, s)
  local cy = anchor.y + px(cfg.offset_y or 0, s)
  local r = px(cfg.radius or 124, s)
  local stroke_w = px(cfg.stroke_width or 2, s)
  local col = ((theme.lcars_roles or {})[cfg.role or "chassis_light"]) or ((theme.lcars_roles or {}).chassis_light) or { 1, 1, 1 }
  local alpha = tonumber(cfg.alpha) or 1.0
  local lat_lines = math.max(0, math.floor(tonumber(cfg.lat_lines) or 8))
  local lon_lines = math.max(0, math.floor(tonumber(cfg.lon_lines) or 10))
  local tilt = math.rad(tonumber(cfg.tilt_deg) or 0)
  local axial_tilt = math.rad(tonumber(cfg.axial_tilt_deg) or 0)
  local persp = tonumber(cfg.perspective) or 2.6
  local samples = math.max(24, math.floor(tonumber(cfg.samples) or 160))
  local rotation = cfg.rotation or {}
  local spin = 0
  local initial_spin = 0
  local now = os.time()
  local night_cfg = cfg.night or {}
  local solar_update_seconds = math.max(1, tonumber(night_cfg.solar_update_seconds) or 60)
  local real_spin
  do
    local bucket = math.floor(now / solar_update_seconds)
    if SOLAR_SPIN_CACHE.bucket ~= bucket or SOLAR_SPIN_CACHE.spin == nil then
      local utc = os.date("!*t", now)
      local utc_seconds = ((utc.hour or 0) * 3600) + ((utc.min or 0) * 60) + (utc.sec or 0)
      SOLAR_SPIN_CACHE.bucket = bucket
      SOLAR_SPIN_CACHE.spin = math.pi - ((utc_seconds / 86400) * (2 * math.pi))
    end
    real_spin = SOLAR_SPIN_CACHE.spin
  end
  if rotation.enabled ~= false then
    local period = tonumber(rotation.period_seconds) or 86400
    local offset_deg = tonumber(rotation.offset_deg) or 0
    if period > 0 then
      local rot_key = table.concat({
        tostring(period),
        tostring(offset_deg),
      }, "|")
      if ROTATION_STATE.key ~= rot_key or ROTATION_STATE.start_ts == nil or ROTATION_STATE.start_spin == nil then
        ROTATION_STATE.key = rot_key
        ROTATION_STATE.start_ts = now
        ROTATION_STATE.start_updates = conky_updates_count()
        ROTATION_STATE.start_spin = real_spin + math.rad(offset_deg)
      end
      initial_spin = tonumber(ROTATION_STATE.start_spin) or 0
      local elapsed
      local updates_now = conky_updates_count()
      local updates_start = tonumber(ROTATION_STATE.start_updates)
      local conky_cfg = rawget(_G, "conky_config") or {}
      local update_interval = tonumber(conky_cfg.update_interval) or 1.0
      if updates_now and updates_start and update_interval > 0 then
        elapsed = math.max(0, (updates_now - updates_start) * update_interval)
      else
        elapsed = math.max(0, now - ROTATION_STATE.start_ts)
      end
      spin = initial_spin + ((elapsed / period) * (2 * math.pi))
    end
  end

  local f = persp * r

  local function orient_point(x, y, z, spin_angle)
    if spin_angle and spin_angle ~= 0 then
      local cs = math.cos(spin_angle)
      local ss = math.sin(spin_angle)
      local rx = (x * cs) + (z * ss)
      local rz = (-x * ss) + (z * cs)
      x, z = rx, rz
    end
    if axial_tilt ~= 0 then
      local ca = math.cos(axial_tilt)
      local sa = math.sin(axial_tilt)
      local rx = (x * ca) - (y * sa)
      local ry = (x * sa) + (y * ca)
      x, y = rx, ry
    end
    return x, y, z
  end

  local function set_stroke()
    cairo_set_source_rgba(cr, col[1], col[2], col[3], alpha)
    cairo_set_line_width(cr, stroke_w)
  end

  local function project(x, y, z)
    local scale = f / (f + z)
    return cx - (x * scale), cy - (y * scale)
  end

  local function rotate_point(x, y, z)
    x, y, z = orient_point(x, y, z, spin)
    if tilt == 0 then
      return x, y, z
    end
    local ct = math.cos(tilt)
    local st = math.sin(tilt)
    local ry = (y * ct) - (z * st)
    local rz = (y * st) + (z * ct)
    return x, ry, rz
  end

  local function draw_curve(point_fn)
    local started = false
    for i = 0, samples do
      local t = i / samples
      local x, y, z = point_fn(t)
      x, y, z = rotate_point(x, y, z)
      if z >= 0 then
        local sx, sy = project(x, y, z)
        if not started then
          cairo_new_path(cr)
          cairo_move_to(cr, sx, sy)
          started = true
        else
          cairo_line_to(cr, sx, sy)
        end
      elseif started then
        cairo_stroke(cr)
        started = false
      end
    end
    if started then
      cairo_stroke(cr)
    end
  end

  local function draw_land_layer()
    local land = cfg.land or {}
    if land.enabled == false then return end
    local land_col = ((theme.lcars_roles or {})[land.role or "chassis_light"]) or ((theme.lcars_roles or {}).chassis_light) or col
    local land_alpha = tonumber(land.alpha) or 1.0
    cairo_save(cr)
    cairo_new_path(cr)
    cairo_arc(cr, cx, cy, r, 0, 2 * math.pi)
    cairo_clip(cr)
    local render_mode = tostring(land.render or "fill")
    if render_mode == "coastline" then
      cairo_set_source_rgba(cr, land_col[1], land_col[2], land_col[3], land_alpha)
      cairo_set_line_width(cr, px(land.stroke_width or 1.5, s))
      for _, ring in ipairs(coast_ring_vectors()) do
        local started = false
        for _, pt in ipairs(ring) do
          local x = r * pt.x
          local y = r * pt.y
          local z = r * pt.z
          x, y, z = rotate_point(x, y, z)
          if z >= 0 then
            local sx, sy = project(x, y, z)
            if not started then
              cairo_new_path(cr)
              cairo_move_to(cr, sx, sy)
              started = true
            else
              cairo_line_to(cr, sx, sy)
            end
          elseif started then
            cairo_stroke(cr)
            started = false
          end
        end
        if started then
          cairo_stroke(cr)
        end
      end
    else
      local pts = land_point_vectors()
      local point_r = px(land.point_radius or 1.8, s)
      local speckle_enabled = land.energy_speckle_enabled ~= false
      local speckle_ratio = tonumber(land.energy_speckle_ratio) or 0.20
      local speckle_col = ((theme.lcars_roles or {})[land.energy_speckle_role or "energy"]) or ((theme.lcars_roles or {}).energy) or land_col
      local speckle_alpha = tonumber(land.energy_speckle_alpha) or land_alpha
      local speckle_selected = speckle_enabled and land_speckle_selection(#pts, speckle_ratio) or nil
      if point_r > 0 then
        for i, pt in ipairs(pts) do
          local x = r * pt.x
          local y = r * pt.y
          local z = r * pt.z
          x, y, z = rotate_point(x, y, z)
          if z >= 0 then
            local sx, sy = project(x, y, z)
            if speckle_selected and speckle_selected[i] then
              cairo_set_source_rgba(cr, speckle_col[1], speckle_col[2], speckle_col[3], speckle_alpha)
            else
              cairo_set_source_rgba(cr, land_col[1], land_col[2], land_col[3], land_alpha)
            end
            cairo_arc(cr, sx, sy, point_r, 0, 2 * math.pi)
            cairo_fill(cr)
          end
        end
      end
    end
    cairo_restore(cr)
  end

  local function orbit_geometry(radius_adjust)
    local orbit = cfg.orbit_path or {}
    local orbit_cx = cx + px(orbit.offset_x or 0, s)
    local orbit_cy = cy + px(orbit.offset_y or 0, s)
    local orbit_r = r + px(orbit.gap or 18, s) + (radius_adjust or 0)
    local arc_start = math.rad(tonumber(orbit.arc_start_deg) or 150)
    local arc_end = math.rad(tonumber(orbit.arc_end_deg) or 390)
    local lower_depth = px(orbit.lower_depth or 26, s)
    local edge_tangent = px(orbit.edge_tangent or 28, s)
    local lower_ctrl_dx = px(orbit.lower_ctrl_dx or 52, s)
    local lower_ctrl_dy = px(orbit.lower_ctrl_dy or 36, s)
    local left_x = orbit_cx + (orbit_r * math.cos(arc_start))
    local left_y = orbit_cy + (orbit_r * math.sin(arc_start))
    local right_x = orbit_cx + (orbit_r * math.cos(arc_end))
    local right_y = orbit_cy + (orbit_r * math.sin(arc_end))
    local bottom_x = orbit_cx
    local bottom_y = orbit_cy + orbit_r + lower_depth
    local right_tan_x = -math.sin(arc_end)
    local right_tan_y = math.cos(arc_end)
    local left_tan_x = -math.sin(arc_start)
    local left_tan_y = math.cos(arc_start)
    return {
      cx = orbit_cx,
      cy = orbit_cy,
      r = orbit_r,
      arc_start = arc_start,
      arc_end = arc_end,
      sweep = arc_end - arc_start,
      left_x = left_x,
      left_y = left_y,
      right_x = right_x,
      right_y = right_y,
      bottom_x = bottom_x,
      bottom_y = bottom_y,
      c1x = right_x + (right_tan_x * edge_tangent),
      c1y = right_y + (right_tan_y * edge_tangent),
      c2x = bottom_x + lower_ctrl_dx,
      c2y = bottom_y + lower_ctrl_dy,
      c3x = bottom_x - lower_ctrl_dx,
      c3y = bottom_y + lower_ctrl_dy,
      c4x = left_x - (left_tan_x * edge_tangent),
      c4y = left_y - (left_tan_y * edge_tangent),
    }
  end

  local function ring_geometry(radius_adjust)
    local orbit = cfg.orbit_path or {}
    local ring_cx = cx + px(orbit.offset_x or 0, s)
    local ring_cy = cy + px(orbit.offset_y or 0, s)
    local ring_r = r + px(orbit.gap or 18, s) + (radius_adjust or 0)
    local gap_px = px(orbit.gap_px or 22, s)
    local gap_ang = (ring_r > 0) and (gap_px / ring_r) or 0
    local half_gap = gap_ang / 2
    return {
      cx = ring_cx,
      cy = ring_cy,
      r = ring_r,
      half_gap = half_gap,
      top_start = math.pi + half_gap,
      top_end = (2 * math.pi) - half_gap,
      bottom_start = half_gap,
      bottom_end = math.pi - half_gap,
    }
  end

  local function cubic_eval(p0, p1, p2, p3, t)
    local u = 1 - t
    local uu = u * u
    local tt = t * t
    local uuu = uu * u
    local ttt = tt * t
    return
      (uuu * p0) + (3 * uu * t * p1) + (3 * u * tt * p2) + (ttt * p3)
  end

  local function cubic_derivative(p0, p1, p2, p3, t)
    local u = 1 - t
    return
      (3 * u * u * (p1 - p0)) +
      (6 * u * t * (p2 - p1)) +
      (3 * t * t * (p3 - p2))
  end

  local function point_on_orbit_path(theta_deg, radius_adjust)
    local ang = theta_to_angle(theta_deg)
    if ang == nil then return nil end
    local orbit = cfg.orbit_path or {}
    if tostring(orbit.mode or "ring") == "ring" then
      local g = ring_geometry(radius_adjust or 0)
      local a = math.rad(ang)
      local x = g.cx + (g.r * math.cos(a))
      local y = g.cy - (g.r * math.sin(a))
      return x, y, ((math.pi / 2) - a)
    end

    local g = orbit_geometry(radius_adjust or 0)
    if ang <= 180 then
      local p = ang / 180.0
      local a = g.arc_end - (p * g.sweep)
      local x = g.cx + (g.r * math.cos(a))
      local y = g.cy + (g.r * math.sin(a))
      local tx = math.sin(a)
      local ty = -math.cos(a)
      return x, y, math.atan2(ty, tx)
    end

    local p = (ang - 180.0) / 180.0
    if p < 0.5 then
      local q = p / 0.5
      local x = cubic_eval(g.left_x, g.c4x, g.c3x, g.bottom_x, q)
      local y = cubic_eval(g.left_y, g.c4y, g.c3y, g.bottom_y, q)
      local tx = cubic_derivative(g.left_x, g.c4x, g.c3x, g.bottom_x, q)
      local ty = cubic_derivative(g.left_y, g.c4y, g.c3y, g.bottom_y, q)
      return x, y, math.atan2(ty, tx)
    end

    local q = (p - 0.5) / 0.5
    local x = cubic_eval(g.bottom_x, g.c2x, g.c1x, g.right_x, q)
    local y = cubic_eval(g.bottom_y, g.c2y, g.c1y, g.right_y, q)
    local tx = cubic_derivative(g.bottom_x, g.c2x, g.c1x, g.right_x, q)
    local ty = cubic_derivative(g.bottom_y, g.c2y, g.c1y, g.right_y, q)
    return x, y, math.atan2(ty, tx)
  end

  local function draw_orbit_path()
    local orbit = cfg.orbit_path or {}
    if orbit.enabled == false then return end
    local stroke = px(orbit.stroke_width or 3, s)
    local orbit_alpha = tonumber(orbit.alpha) or 1.0
    cairo_set_line_width(cr, stroke)

    if tostring(orbit.mode or "ring") == "ring" then
      local g = ring_geometry(0)
      local top_col = ((theme.lcars_roles or {})[orbit.top_role or "chassis_light"]) or ((theme.lcars_roles or {}).chassis_light) or col
      local bottom_col = ((theme.lcars_roles or {})[orbit.bottom_role or "chassis_mid"]) or ((theme.lcars_roles or {}).chassis_mid) or col

      cairo_set_source_rgba(cr, top_col[1], top_col[2], top_col[3], orbit_alpha)
      cairo_new_path(cr)
      cairo_arc(cr, g.cx, g.cy, g.r, g.top_start, g.top_end)
      cairo_stroke(cr)

      cairo_set_source_rgba(cr, bottom_col[1], bottom_col[2], bottom_col[3], orbit_alpha)
      cairo_new_path(cr)
      cairo_arc(cr, g.cx, g.cy, g.r, g.bottom_start, g.bottom_end)
      cairo_stroke(cr)
      return
    end

    local orbit_col = ((theme.lcars_roles or {})[orbit.role or "chassis_mid"]) or ((theme.lcars_roles or {}).chassis_mid) or col
    local g = orbit_geometry(0)

    cairo_set_source_rgba(cr, orbit_col[1], orbit_col[2], orbit_col[3], orbit_alpha)
    cairo_new_path(cr)
    cairo_arc(cr, g.cx, g.cy, g.r, g.arc_start, g.arc_end)
    curve_to(cr, g.c1x, g.c1y, g.c2x, g.c2y, g.bottom_x, g.bottom_y)
    curve_to(cr, g.c3x, g.c3y, g.c4x, g.c4y, g.left_x, g.left_y)
    cairo_close_path(cr)
    cairo_stroke(cr)
  end

  local function draw_orbit_bodies()
    local v = cfg.orbit_bodies or {}
    if v.enabled == false then return end

    local glyph_set = tostring(v.glyph_set or "astronomicon")
    local font_face = v.font
    if font_face == nil or font_face == "" or font_face == "auto" then
      if glyph_set == "unicode" then
        font_face = v.font_unicode or "Symbola"
      else
        font_face = v.font_astronomicon or ((theme.fonts or {}).astro_symbol) or "Astronomicon"
      end
    end

    local function glyph_opt(name, key, default)
      local gcfg = (type(v.glyphs) == "table") and v.glyphs[name] or nil
      if type(gcfg) == "table" and gcfg[key] ~= nil then return gcfg[key] end
      return default
    end

    local function rot_rad(name, default)
      local deg = glyph_opt(name, "rot_deg", default)
      if deg == nil then return 0 end
      return math.rad(tonumber(deg) or 0)
    end

    local glyph_size = px(tonumber(v.glyph_pt) or 16, s)
    local glyph_col = resolve_color_spec(theme, v.glyph_color, ((theme.lcars_roles or {}).chassis_light) or col)
    local glyph_alpha = tonumber(v.glyph_alpha) or 0.95
    local planet_render = tostring(v.planet_render or "glyphs")
    local planet_circles = (type(v.planet_circles) == "table") and v.planet_circles or {}
    local sky = read_sky_vars(CACHE_DIR .. "/sky.vars")

    local debug_mode = v.debug_mode == true
    local debug_theta = v.debug_theta
    local function pick_theta(key, fallback)
      if not debug_mode then return fallback end
      if type(debug_theta) == "number" then return debug_theta end
      if type(debug_theta) == "table" then
        local val = debug_theta[key]
        if val == nil then val = debug_theta.ALL end
        if val ~= nil then
          local num = tonumber(val)
          if num ~= nil then return num end
        end
      end
      return fallback
    end

    local function moon_theta_from_rise_set()
      local fallback = pick_theta("MOON", sky.MOON_THETA)
      if debug_mode then return fallback end
      local rise_ts = sky.MOON_RISE_TS
      local set_ts = sky.MOON_SET_TS
      if not (rise_ts and set_ts) then return fallback end

      local now = os.time()
      if set_ts < rise_ts then
        local rise_prev = rise_ts - 86400
        local set_next = set_ts + 86400
        if now >= rise_prev and now <= set_ts then
          return ((now - rise_prev) / math.max(1, set_ts - rise_prev)) * 180.0
        elseif now >= set_ts and now <= rise_ts then
          return 180.0 + (((now - set_ts) / math.max(1, rise_ts - set_ts)) * 180.0)
        elseif now >= rise_ts and now <= set_next then
          return ((now - rise_ts) / math.max(1, set_next - rise_ts)) * 180.0
        end
      else
        if now >= rise_ts and now <= set_ts then
          return ((now - rise_ts) / math.max(1, set_ts - rise_ts)) * 180.0
        end
        if now < rise_ts then
          local prev_set = sky.MOON_SET_PREV_TS or (set_ts - 86400)
          if prev_set and rise_ts > prev_set then
            return 180.0 + (((now - prev_set) / math.max(1, rise_ts - prev_set)) * 180.0)
          end
        elseif now > set_ts then
          local next_rise = rise_ts + 86400
          return 180.0 + (((now - set_ts) / math.max(1, next_rise - set_ts)) * 180.0)
        end
      end
      return fallback
    end

    local glyph_map = {
      astronomicon = {
        SUN = "Q", MOON = "R", MERCURY = "S", VENUS = "T", MARS = "U", JUPITER = "V", SATURN = "W",
      },
      unicode = {
        SUN = "☉", MOON = "☽", MERCURY = "☿", VENUS = "♀", MARS = "♂", JUPITER = "♃", SATURN = "♄",
      },
    }
    local gmap = glyph_map[(glyph_set == "unicode") and "unicode" or "astronomicon"]

    local bodies = {
      { key = "SUN", glyph = gmap.SUN, theta = stable_theta("SUN", pick_theta("SUN", sky.SUN_THETA or sun_theta_from_owm())), dr = px(glyph_opt("SUN", "dr", 0), s), rot = rot_rad("SUN", 0), pt = px(glyph_opt("SUN", "pt", v.sun_pt or (v.glyph_pt or 16)), s), col = resolve_color_spec(theme, glyph_opt("SUN", "color", glyph_col), glyph_col), alpha = tonumber(glyph_opt("SUN", "alpha", glyph_alpha)) or glyph_alpha },
      { key = "MOON", glyph = gmap.MOON, theta = stable_theta("MOON", moon_theta_from_rise_set()), dr = px(glyph_opt("MOON", "dr", 0), s), rot = rot_rad("MOON", 180), pt = px(glyph_opt("MOON", "pt", v.moon_pt or (v.glyph_pt or 16)), s), col = resolve_color_spec(theme, glyph_opt("MOON", "color", glyph_col), glyph_col), alpha = tonumber(glyph_opt("MOON", "alpha", glyph_alpha)) or glyph_alpha },
      { key = "MERCURY", glyph = gmap.MERCURY, theta = stable_theta("MERCURY", pick_theta("MERCURY", sky.MERCURY_THETA)), dr = px(glyph_opt("MERCURY", "dr", -6), s), rot = rot_rad("MERCURY", 180), pt = px(glyph_opt("MERCURY", "pt", v.planet_pt or (v.glyph_pt or 16)), s), col = resolve_color_spec(theme, glyph_opt("MERCURY", "color", glyph_col), glyph_col), alpha = tonumber(glyph_opt("MERCURY", "alpha", glyph_alpha)) or glyph_alpha },
      { key = "VENUS", glyph = gmap.VENUS, theta = stable_theta("VENUS", pick_theta("VENUS", sky.VENUS_THETA)), dr = px(glyph_opt("VENUS", "dr", 0), s), rot = rot_rad("VENUS", 180), pt = px(glyph_opt("VENUS", "pt", v.planet_pt or (v.glyph_pt or 16)), s), col = resolve_color_spec(theme, glyph_opt("VENUS", "color", glyph_col), glyph_col), alpha = tonumber(glyph_opt("VENUS", "alpha", glyph_alpha)) or glyph_alpha },
      { key = "MARS", glyph = gmap.MARS, theta = stable_theta("MARS", pick_theta("MARS", sky.MARS_THETA)), dr = px(glyph_opt("MARS", "dr", 6), s), rot = rot_rad("MARS", 180), pt = px(glyph_opt("MARS", "pt", v.planet_pt or (v.glyph_pt or 16)), s), col = resolve_color_spec(theme, glyph_opt("MARS", "color", glyph_col), glyph_col), alpha = tonumber(glyph_opt("MARS", "alpha", glyph_alpha)) or glyph_alpha },
      { key = "JUPITER", glyph = gmap.JUPITER, theta = stable_theta("JUPITER", pick_theta("JUPITER", sky.JUPITER_THETA)), dr = px(glyph_opt("JUPITER", "dr", 0), s), rot = rot_rad("JUPITER", 180), pt = px(glyph_opt("JUPITER", "pt", v.planet_pt or (v.glyph_pt or 16)), s), col = resolve_color_spec(theme, glyph_opt("JUPITER", "color", glyph_col), glyph_col), alpha = tonumber(glyph_opt("JUPITER", "alpha", glyph_alpha)) or glyph_alpha },
      { key = "SATURN", glyph = gmap.SATURN, theta = stable_theta("SATURN", pick_theta("SATURN", sky.SATURN_THETA)), dr = px(glyph_opt("SATURN", "dr", 0), s), rot = rot_rad("SATURN", 270), pt = px(glyph_opt("SATURN", "pt", v.planet_pt or (v.glyph_pt or 16)), s), col = resolve_color_spec(theme, glyph_opt("SATURN", "color", glyph_col), glyph_col), alpha = tonumber(glyph_opt("SATURN", "alpha", glyph_alpha)) or glyph_alpha },
    }

    local pad_deg = tonumber(v.pad_deg) or 0
    if pad_deg > 0 then
      local function clamp(vv, lo, hi)
        if vv < lo then return lo end
        if vv > hi then return hi end
        return vv
      end
      local list_top, list_bottom = {}, {}
      for _, b in ipairs(bodies) do
        if b.theta ~= nil then
          local t = theta_to_angle(b.theta)
          if t <= 180 then
            b.theta_adj = clamp(t, 0, 180)
            table.insert(list_top, b)
          else
            b.theta_adj = clamp(t, 180, 360)
            table.insert(list_bottom, b)
          end
        end
      end
      local function apply_padding(list, min_deg, max_deg)
        table.sort(list, function(a, b) return a.theta_adj < b.theta_adj end)
        local prev = nil
        for _, b in ipairs(list) do
          if prev and (b.theta_adj - prev.theta_adj) < pad_deg then
            b.theta_adj = clamp(prev.theta_adj + pad_deg, min_deg, max_deg)
          end
          prev = b
        end
      end
      apply_padding(list_top, 0, 180)
      apply_padding(list_bottom, 180, 360)
    end

    for _, b in ipairs(bodies) do
      local theta = b.theta_adj or b.theta
      local x, y, tangent = point_on_orbit_path(theta, b.dr or 0)
      if x and y then
        local rot = (tangent or 0) + (b.rot or 0)
        local is_planet = (b.key ~= "SUN" and b.key ~= "MOON")
        if planet_render == "circles" and is_planet then
          local pc = planet_circles[b.key] or {}
          local radius = px(tonumber(pc.r) or ((b.pt or glyph_size) / 2), s)
          local body_col = resolve_color_spec(theme, pc.color or b.col or glyph_col, glyph_col)
          local body_alpha = tonumber(pc.alpha) or b.alpha or glyph_alpha
          draw_circle(cr, x, y, radius, body_col, body_alpha)
        else
          draw_glyph(cr, x, y, b.glyph, font_face, b.pt or glyph_size, b.col or glyph_col, b.alpha or glyph_alpha, rot)
        end
      end
    end
  end

  local function draw_night_layer()
    local night = cfg.night or {}
    if night.enabled == false then return end
    local night_col = ((theme.lcars_roles or {})[night.role or "chassis_dark"]) or ((theme.lcars_roles or {}).chassis_dark) or col
    local night_alpha = tonumber(night.alpha) or 1.0
    local point_r = px(night.point_radius or 2.6, s)
    if point_r <= 0 then return end
    local mode = tostring(night.mode or "globe_locked")
    local light_spin = spin
    if mode == "solar_correct" then
      light_spin = real_spin
    elseif mode == "globe_locked" then
      light_spin = spin
    elseif mode == "startup_locked" then
      light_spin = initial_spin
    end
    cairo_save(cr)
    cairo_new_path(cr)
    cairo_arc(cr, cx, cy, r, 0, 2 * math.pi)
    cairo_clip(cr)
    cairo_set_source_rgba(cr, night_col[1], night_col[2], night_col[3], night_alpha)
    for _, pt in ipairs(sphere_grid_vectors(night.sample_step_deg or 4)) do
      local lx = r * pt.x
      local ly = r * pt.y
      local lz = r * pt.z
      local wx, wy, wz = orient_point(lx, ly, lz, light_spin)
      local lit = wx
      local x, y, z = rotate_point(lx, ly, lz)
      if z >= 0 and lit < 0 then
        local sx, sy = project(x, y, z)
        cairo_arc(cr, sx, sy, point_r, 0, 2 * math.pi)
        cairo_fill(cr)
      end
    end
    cairo_restore(cr)
  end

  cairo_save(cr)
  if tostring(((cfg.orbit_path or {}).layer) or "back") ~= "front" then
    draw_orbit_path()
  end
  if tostring(((cfg.orbit_bodies or {}).layer) or "front") ~= "front" then
    draw_orbit_bodies()
  end
  if tostring(((cfg.night or {}).layer) or "back") ~= "front" then
    draw_night_layer()
  end
  if tostring(((cfg.land or {}).layer) or "back") ~= "front" then
    draw_land_layer()
  end
  set_stroke()
  cairo_new_sub_path(cr)
  cairo_arc(cr, cx, cy, r, 0, 2 * math.pi)
  cairo_stroke(cr)

  if lon_lines > 0 then
    for i = 0, lon_lines - 1 do
      local lon = (i / lon_lines) * 2 * math.pi
      set_stroke()
      draw_curve(function(t)
        local lat = -math.pi / 2 + (t * math.pi)
        local x = r * math.cos(lat) * math.cos(lon)
        local y = r * math.sin(lat)
        local z = r * math.cos(lat) * math.sin(lon)
        return x, y, z
      end)
    end
  end

  if lat_lines > 0 then
    for i = 1, lat_lines do
      local lat = -math.pi / 2 + ((i / (lat_lines + 1)) * math.pi)
      local rr = r * math.cos(lat)
      local yy = r * math.sin(lat)
      set_stroke()
      draw_curve(function(t)
        local lon = -math.pi + (t * 2 * math.pi)
        local x = rr * math.cos(lon)
        local y = yy
        local z = rr * math.sin(lon)
        return x, y, z
      end)
    end
  end

  if tostring(((cfg.night or {}).layer) or "back") == "front" then
    draw_night_layer()
  end
  if tostring(((cfg.land or {}).layer) or "back") == "front" then
    draw_land_layer()
  end
  if tostring(((cfg.orbit_path or {}).layer) or "back") == "front" then
    draw_orbit_path()
  end
  if tostring(((cfg.orbit_bodies or {}).layer) or "front") == "front" then
    draw_orbit_bodies()
  end

  cairo_restore(cr)
end

return M
