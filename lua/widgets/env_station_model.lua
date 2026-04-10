local HOME = os.getenv("HOME") or ""
local SUITE_DIR = os.getenv("CONKY_SUITE_DIR") or (HOME .. "/.config/conky/gtex62-lcars")
local util = dofile(SUITE_DIR .. "/lua/lib/util.lua")
local weather_codes = dofile(SUITE_DIR .. "/lua/lib/weather_codes.lua")

local M = {}

local draw_text_center_mid = util.draw_text_center_mid
local draw_text_left = util.draw_text_left
local draw_text_right = util.draw_text_right
local read_file = util.read_file
local CACHE_DIR = util.cache_dir

local METAR_CACHE = { ts = 0, raw = "", debug_active = false }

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

local function resolve_font(theme, font_value, fallback)
  if type(font_value) == "string" then
    return (theme.fonts and theme.fonts[font_value]) or font_value or fallback
  end
  return fallback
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

local function station_id(theme, cfg)
  local data = ((theme.data or {}).metar_taf or {})
  return trim(cfg.station or ((data.metar or {}).station) or ((data.taf or {}).station) or "KMEM")
end

local function fetch_metar(theme, cfg)
  local ttl = tonumber(cfg.cache_ttl) or 60
  local now = os.time()
  local debug_metar = trim(cfg.debug_metar or "")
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

  local station = station_id(theme, cfg)
  local data = ((theme.data or {}).metar_taf or {})
  local wrap_col = tonumber(cfg.wrap_col) or tonumber((data.metar or {}).wrap_col) or 240
  local cache_path = trim(cfg.cache_path or "")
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

local function utf8_char(code)
  if utf8 and utf8.char then return utf8.char(code) end
  if code <= 0x7F then
    return string.char(code)
  elseif code <= 0x7FF then
    local b1 = 0xC0 + math.floor(code / 0x40)
    local b2 = 0x80 + (code % 0x40)
    return string.char(b1, b2)
  elseif code <= 0xFFFF then
    local b1 = 0xE0 + math.floor(code / 0x1000)
    local b2 = 0x80 + (math.floor(code / 0x40) % 0x40)
    local b3 = 0x80 + (code % 0x40)
    return string.char(b1, b2, b3)
  end
  local b1 = 0xF0 + math.floor(code / 0x40000)
  local b2 = 0x80 + (math.floor(code / 0x1000) % 0x40)
  local b3 = 0x80 + (math.floor(code / 0x40) % 0x40)
  local b4 = 0x80 + (code % 0x40)
  return string.char(b1, b2, b3, b4)
end

local TENDENCY_GLYPHS = {
  rise = utf8_char(0xE030),
  steady = utf8_char(0xE031),
  fall = utf8_char(0xE032),
}

local function temp_to_num(s)
  if not s then return nil end
  local neg = s:sub(1, 1) == "M"
  local v = tonumber(neg and s:sub(2) or s)
  if v == nil then return nil end
  return neg and -v or v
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

local function parse_wind(tokens)
  for _, tok in ipairs(tokens) do
    local dir_g, spd_g, gust_g = tok:match("^(%d%d%d)(%d+)G(%d+)KT$")
    if dir_g then
      return tonumber(dir_g), tonumber(spd_g), tonumber(gust_g), false
    end
    local dir, spd = tok:match("^(%d%d%d)(%d+)KT$")
    if dir then
      return tonumber(dir), tonumber(spd), nil, false
    end
    local vrb_spd_g, vrb_gust_g = tok:match("^VRB(%d+)G(%d+)KT$")
    if vrb_spd_g then
      return nil, tonumber(vrb_spd_g), tonumber(vrb_gust_g), true
    end
    local vrb_spd = tok:match("^VRB(%d+)KT$")
    if vrb_spd then
      return nil, tonumber(vrb_spd), nil, true
    end
  end
  return nil, nil, nil, false
end

local function parse_visibility(tokens)
  for i, tok in ipairs(tokens) do
    if tok:match("SM$") then
      local raw = tok
      local prev = tokens[i - 1]
      if prev and prev:match("^%d+$") and tok:match("^%d/%dSM$") then
        raw = prev .. " " .. tok
      end
      return raw:gsub("SM$", "")
    end
  end
  return nil
end

local function parse_temp_dew(tokens)
  for _, tok in ipairs(tokens) do
    local t, d = tok:match("^(M?%d%d)/(M?%d%d)$")
    if t then
      return temp_to_num(t), temp_to_num(d)
    end
  end
  return nil, nil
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

local function parse_clouds(tokens)
  local highest = nil
  local clear = false
  for _, tok in ipairs(tokens) do
    if tok:match("^VV") or tok == "OVX" then
      return "N_9"
    end
    if tok == "SKC" or tok == "CLR" or tok == "NSC" or tok == "NCD" or tok == "CAVOK" then
      clear = true
    end
    local cov = tok:match("^(FEW)") or tok:match("^(SCT)") or tok:match("^(BKN)") or tok:match("^(OVC)")
    if cov == "FEW" then
      highest = math.max(highest or 0, 2)
    elseif cov == "SCT" then
      highest = math.max(highest or 0, 4)
    elseif cov == "BKN" then
      highest = math.max(highest or 0, 6)
    elseif cov == "OVC" then
      highest = math.max(highest or 0, 8)
    end
  end
  if highest then return "N_" .. tostring(highest) end
  if clear then return "N_0" end
  return "N_Slash"
end

local PHENOMENA = {
  "DZ", "RA", "SN", "SG", "IC", "PL", "GR", "GS", "UP",
  "BR", "FG", "FU", "VA", "DU", "SA", "HZ", "PY", "PO",
  "SQ", "FC", "SS", "DS",
}

local function has_any(list, s)
  for _, code in ipairs(list) do
    if s:find(code, 1, true) then return true end
  end
  return false
end

local function is_wx_token(tok)
  if tok == "RMK" or tok == "NOSIG" or tok == "AUTO" or tok == "COR" then return false end
  if tok:match("^%d%d%d%d%d?Z$") then return false end
  if tok:match("KT$") or tok:match("SM$") then return false end
  if tok:match("^(M?%d%d)/(M?%d%d)$") then return false end
  if tok:match("^A%d%d%d%d$") or tok:match("^Q%d%d%d%d$") then return false end
  if tok:match("^(FEW|SCT|BKN|OVC|VV|OVX|SKC|CLR|NSC|NCD)") then return false end
  if tok:match("^R%d%d") then return false end
  local t = tok
  if t:sub(1, 1) == "+" or t:sub(1, 1) == "-" then t = t:sub(2) end
  if t:sub(1, 2) == "VC" then t = t:sub(3) end
  if t:find("TS", 1, true) then return true end
  if not t:match("%a") then return false end
  return has_any(PHENOMENA, t)
end

local function parse_wx_tokens(tokens)
  local out = {}
  for _, tok in ipairs(tokens) do
    if is_wx_token(tok) then
      out[#out + 1] = tok
    end
  end
  return out
end

local function parse_rmk(tokens)
  local rmk = { slp = nil, tend_a = nil, tend_ppp = nil, precip6h = nil }
  for _, tok in ipairs(tokens) do
    local slp = tok:match("^SLP(%d%d%d)$")
    if slp then rmk.slp = slp end
    local a, ppp = tok:match("^5(%d)(%d%d%d)$")
    if a then
      rmk.tend_a = tonumber(a)
      rmk.tend_ppp = tonumber(ppp)
    end
    local precip = tok:match("^6(%d%d%d%d)$")
    if precip then
      rmk.precip6h = precip
    elseif tok:match("^6////") then
      rmk.precip6h = "/"
    end
  end
  return rmk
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

local function wx_glyph_for(kind, intensity, token)
  if kind == "TS" then return utf8_char(0xE004) end
  if kind == "FZRA" then
    return intensity == "-" and utf8_char(0xE016) or utf8_char(0xE017)
  end
  if kind == "FZDZ" then
    return intensity == "-" and utf8_char(0xE00C) or utf8_char(0xE00D)
  end
  if kind == "SN" then
    if intensity == "-" then return utf8_char(0xE01A) end
    if intensity == "+" then return utf8_char(0xE01E) end
    return utf8_char(0xE01C)
  end
  if kind == "PL" then return utf8_char(0xE01F) end
  if kind == "RAIN" then
    if token and token:find("DZ", 1, true) and not token:find("RA", 1, true) then
      if intensity == "-" then return utf8_char(0xE007) end
      if intensity == "+" then return utf8_char(0xE00B) end
      return utf8_char(0xE009)
    end
    if token and token:find("SH", 1, true) then
      if intensity == "-" then return utf8_char(0xE020) end
      if intensity == "+" then return utf8_char(0xE022) end
      return utf8_char(0xE021)
    end
    if intensity == "-" then return utf8_char(0xE011) end
    if intensity == "+" then return utf8_char(0xE015) end
    return utf8_char(0xE013)
  end
  if kind == "FG" or kind == "BR" then return utf8_char(0xE003) end
  if kind == "HZ" then
    if token and token:find("FU", 1, true) then return utf8_char(0xE000) end
    return utf8_char(0xE001)
  end
  return nil
end

local function classify_wx_token(tok)
  local intensity
  local t = tok
  local first = t:sub(1, 1)
  if first == "+" or first == "-" then
    intensity = first
    t = t:sub(2)
  end
  if t:sub(1, 2) == "VC" then t = t:sub(3) end

  if t:find("TS", 1, true) then
    return { rank = 1, kind = "TS", intensity = intensity, token = t }
  end
  if t:find("FZRA", 1, true) or (t:find("FZ", 1, true) and t:find("RA", 1, true)) then
    return { rank = 2, kind = "FZRA", intensity = intensity, token = t }
  end
  if t:find("FZDZ", 1, true) or (t:find("FZ", 1, true) and t:find("DZ", 1, true)) then
    return { rank = 2, kind = "FZDZ", intensity = intensity, token = t }
  end
  if t:find("SN", 1, true) then
    return { rank = 3, kind = "SN", intensity = intensity, token = t }
  end
  if t:find("PL", 1, true) then
    return { rank = 4, kind = "PL", intensity = intensity, token = t }
  end
  if t:find("RA", 1, true) or t:find("DZ", 1, true) or t:find("SH", 1, true) then
    return { rank = 5, kind = "RAIN", intensity = intensity, token = t }
  end
  if t:find("FG", 1, true) then
    return { rank = 6, kind = "FG", intensity = intensity, token = t }
  end
  if t:find("BR", 1, true) then
    return { rank = 7, kind = "BR", intensity = intensity, token = t }
  end
  if t:find("HZ", 1, true) or t:find("FU", 1, true) then
    return { rank = 8, kind = "HZ", intensity = intensity, token = t }
  end
  return nil
end

local function select_present_weather(tokens)
  local best = nil
  for _, tok in ipairs(tokens or {}) do
    local cand = classify_wx_token(tok)
    if cand and (not best or cand.rank < best.rank) then
      best = cand
    end
  end
  if not best then return nil end
  best.glyph = wx_glyph_for(best.kind, best.intensity, best.token)
  return best
end

local function tendency_sign(a)
  if a == nil then return "" end
  if a >= 0 and a <= 3 then return "+" end
  if a >= 5 and a <= 8 then return "-" end
  return ""
end

local function tendency_glyph(a)
  if a == nil then return nil end
  if a >= 0 and a <= 3 then return TENDENCY_GLYPHS.rise end
  if a == 4 then return TENDENCY_GLYPHS.steady end
  if a >= 5 and a <= 8 then return TENDENCY_GLYPHS.fall end
  return nil
end

local function parse_metar(raw)
  local out = {
    raw = raw or "",
    wind_dir_deg = nil,
    wind_speed_kt = nil,
    wind_gust_kt = nil,
    wind_is_vrb = false,
    vis_sm = nil,
    temp_c = nil,
    dew_c = nil,
    altimeter_inhg = nil,
    altimeter_hpa = nil,
    cloud_code = nil,
    slp_code = nil,
    tendency_char = nil,
    tendency_dhpa = nil,
    precip6h = nil,
    wx_tokens = {},
    present_wx = nil,
  }
  if out.raw == "" then return out end

  local tokens = {}
  for tok in out.raw:gmatch("%S+") do
    tokens[#tokens + 1] = tok
  end

  local main, rmk = split_rmk(tokens)
  out.wind_dir_deg, out.wind_speed_kt, out.wind_gust_kt, out.wind_is_vrb = parse_wind(main)
  out.vis_sm = parse_visibility(main)
  out.temp_c, out.dew_c = parse_temp_dew(main)
  out.altimeter_inhg, out.altimeter_hpa = parse_altimeter(main)
  out.cloud_code = parse_clouds(main)
  out.wx_tokens = parse_wx_tokens(main)
  out.present_wx = select_present_weather(out.wx_tokens)

  local r = parse_rmk(rmk)
  out.slp_code = r.slp
  out.tendency_char = r.tend_a
  if r.tend_ppp then
    out.tendency_dhpa = r.tend_ppp / 10.0
  end
  out.precip6h = r.precip6h

  if not out.slp_code then
    if out.altimeter_hpa then
      out.slp_code = slp_code_from_hpa(out.altimeter_hpa)
    elseif out.altimeter_inhg then
      out.slp_code = slp_code_from_hpa(inhg_to_hpa(out.altimeter_inhg))
    end
  end

  return out
end

local function format_visibility_sm(v, use_glyphs)
  if v == nil then return nil end
  if v == "" then return "" end
  local frac_map = {
    ["1/8"] = "⅛",
    ["1/4"] = "¼",
    ["3/8"] = "⅜",
    ["1/2"] = "½",
    ["5/8"] = "⅝",
    ["3/4"] = "¾",
    ["7/8"] = "⅞",
  }
  local function decimal_from_fraction(whole, frac)
    local num, den = frac:match("^(%d+)/(%d+)$")
    if not num then return nil end
    local val = (tonumber(whole) or 0) + (tonumber(num) / tonumber(den))
    local txt = string.format("%.2f", val)
    txt = txt:gsub("0+$", ""):gsub("%.$", "")
    if txt:sub(1, 2) == "0." then return txt:sub(2) end
    return txt
  end
  if v:match("^%d+%s+%d+/%d+$") then
    local whole, frac = v:match("^(%d+)%s+(%d+/%d+)$")
    if use_glyphs ~= false then
      local glyph = frac_map[frac]
      if glyph then return string.format("%s%s", whole, glyph), whole, glyph end
    end
    return decimal_from_fraction(whole, frac) or v
  end
  if v:match("^%d+/%d+$") then
    if use_glyphs ~= false then
      local glyph = frac_map[v]
      if glyph then return glyph, "", glyph end
    end
    return decimal_from_fraction(0, v) or v
  end
  return v
end

local function format_precip6h(v)
  if v == nil then return nil end
  if v == "/" then return "/" end
  local num = tonumber(v)
  if not num then return tostring(v) end
  local txt = string.format("%.2f", num / 100.0)
  if txt:sub(1, 2) == "0." then return txt:sub(2) end
  return txt
end

local function fallback_text(cfg, missing)
  if cfg and cfg.text ~= nil and cfg.text ~= "" then return tostring(cfg.text) end
  return missing
end

local function resolve_font_text(theme, font_value, fallback)
  return resolve_font(theme, font_value, fallback or theme.fonts.value_c)
end

local function font_scaled_size(theme, font_face, font_size)
  local size = tonumber(font_size) or 0
  local profiles = theme.font_profiles or {}
  local family = tostring(font_face or ""):match("^([^:]+)") or tostring(font_face or "")
  family = family:gsub("^%s+", ""):gsub("%s+$", "")
  local profile = profiles[family]
  local scale = tonumber(profile and profile.size_scale) or 1.0
  return size * scale
end

local function text_width(cr, theme, txt, font_face, font_size)
  if txt == nil or txt == "" then return 0 end
  cairo_save(cr)
  cairo_select_font_face(cr, font_face, CAIRO_FONT_SLANT_NORMAL, CAIRO_FONT_WEIGHT_NORMAL)
  cairo_set_font_size(cr, font_scaled_size(theme, font_face, font_size))
  local ext = cairo_text_extents_t:create()
  cairo_text_extents(cr, tostring(txt), ext)
  cairo_restore(cr)
  return ext.x_advance or ext.width or 0
end

local function text_metrics(cr, theme, txt, font_face, font_size)
  if txt == nil or txt == "" then return 0, 0 end
  cairo_save(cr)
  cairo_select_font_face(cr, font_face, CAIRO_FONT_SLANT_NORMAL, CAIRO_FONT_WEIGHT_NORMAL)
  cairo_set_font_size(cr, font_scaled_size(theme, font_face, font_size))
  local ext = cairo_text_extents_t:create()
  cairo_text_extents(cr, tostring(txt), ext)
  cairo_restore(cr)
  return ext.x_advance or ext.width or 0, ext.height or 0
end

local function draw_item(cr, theme, s, cx, cy, cfg, override_text)
  if not cfg or cfg.enabled == false then return end
  local text = override_text
  if text == nil then
    if cfg.cloud_code then
      text = weather_codes.CLOUD_GLYPHS[cfg.cloud_code] or ""
    elseif cfg.wx_key then
      text = weather_codes.WX_GLYPHS[cfg.wx_key] or ""
    else
      text = cfg.text or ""
    end
  end
  if text == "" or text == nil then return end
  local font = resolve_font_text(theme, cfg.font, theme.fonts.value_c)
  local size = tonumber(cfg.size) or tonumber((theme.type or {}).data) or 14
  local roles = theme.lcars_roles or {}
  local col = roles[cfg.role or "tone0"] or roles.tone0 or roles.chassis_light
  draw_text_center_mid(cr, cx + px(cfg.x or 0, s), cy + px(cfg.y or 0, s), tostring(text), font, px(size, s), col, cfg.alpha or 1.0)
end

local function draw_visibility_item(cr, theme, s, cx, cy, cfg, raw_text, prefix, glyph)
  if not cfg or cfg.enabled == false then return end
  if raw_text == nil or raw_text == "" then return end
  local roles = theme.lcars_roles or {}
  local col = roles[cfg.role or "tone0"] or roles.tone0 or roles.chassis_light
  local alpha = cfg.alpha or 1.0
  local vis_font = resolve_font_text(theme, cfg.font, theme.fonts.value_c)
  local vis_size = tonumber(cfg.size) or tonumber((theme.type or {}).data) or 14
  local vis_x = cx + px(cfg.x or 0, s)
  local vis_y = cy + px(cfg.y or 0, s)

  if glyph and glyph ~= "" then
    local frac_font = resolve_font_text(theme, cfg.frac_font or cfg.font, vis_font)
    local frac_size = tonumber(cfg.frac_size) or vis_size
    if frac_font ~= vis_font or frac_size ~= vis_size then
      local prefix_txt = prefix or ""
      local prefix_w, prefix_h = text_metrics(cr, theme, prefix_txt, vis_font, px(vis_size, s))
      local glyph_w, glyph_h = text_metrics(cr, theme, glyph, frac_font, px(frac_size, s))
      local total_w = prefix_w + glyph_w
      local start_x = vis_x - (total_w / 2)
      draw_text_left(cr, start_x, vis_y + (prefix_h / 2), prefix_txt, vis_font, px(vis_size, s), col, alpha)
      draw_text_left(
        cr,
        start_x + prefix_w + px(cfg.frac_dx or 0, s),
        vis_y + (glyph_h / 2) + px(cfg.frac_dy or 0, s),
        glyph,
        frac_font,
        px(frac_size, s),
        col,
        alpha
      )
      return
    end
  end

  draw_text_center_mid(cr, vis_x, vis_y, tostring(raw_text), vis_font, px(vis_size, s), col, alpha)
end

local function draw_fill_rect(cr, x, y, w, h, fill, alpha)
  cairo_save(cr)
  cairo_rectangle(cr, x, y, w, h)
  cairo_set_source_rgba(cr, fill[1], fill[2], fill[3], alpha or 1.0)
  cairo_fill(cr)
  cairo_restore(cr)
end

local function draw_rotated_fill_rect(cr, cx, cy, w, h, angle_rad, fill, alpha)
  cairo_save(cr)
  cairo_translate(cr, cx, cy)
  cairo_rotate(cr, angle_rad or 0)
  cairo_rectangle(cr, -(w / 2), -(h / 2), w, h)
  cairo_set_source_rgba(cr, fill[1], fill[2], fill[3], alpha or 1.0)
  cairo_fill(cr)
  cairo_restore(cr)
end

local function wrap_deg(v)
  local n = tonumber(v) or 0
  n = n % 360
  if n < 0 then n = n + 360 end
  return n
end

local function quantize_deg(v, step)
  local q = math.max(1, tonumber(step) or 10)
  return (math.floor((wrap_deg(v) + (q / 2)) / q) * q) % 360
end

local function draw_wind(cr, theme, s, cx, cy, cfg, stack_cfg, live)
  if not cfg or cfg.enabled == false then return end
  local speed = tonumber((live or {}).speed_kt) or tonumber(cfg.speed) or 0
  if speed <= 0 then return end
  local direction = tonumber((live or {}).dir_deg)
  if (live or {}).is_vrb then return end
  direction = direction or tonumber(cfg.direction)
  if direction == nil then return end

  -- METAR winds are shown on 5 kt increments in this widget, so round first.
  local speed_rounded = math.floor((speed / 5) + 0.5) * 5
  local tens = math.floor(speed_rounded / 10)
  local has_five = (speed_rounded % 10) >= 5
  if tens <= 0 and not has_five then return end

  local pieces = {}
  for _ = 1, tens do
    pieces[#pieces + 1] = { w = px(cfg.ten_width or 6, s), h = px(cfg.ten_height or 8, s) }
  end
  if has_five then
    pieces[#pieces + 1] = { w = px(cfg.five_width or 6, s), h = px(cfg.five_height or 5, s) }
  end

  local max_depth = 0
  for _, piece in ipairs(pieces) do
    max_depth = math.max(max_depth, math.max(piece.w, piece.h))
  end

  local orbit_radius = px(cfg.orbit_radius or 0, s)
  if orbit_radius <= 0 then
    local outer = (stack_cfg or {}).outer or {}
    local outer_radius = px((outer.diameter or 248) / 2, s)
    local outer_stroke = px(outer.stroke_width or 8, s)
    orbit_radius = outer_radius - outer_stroke - px(cfg.orbit_inset or 4, s) - (max_depth / 2)
  end
  local gap = px(cfg.gap or 2, s)
  local screen_deg = quantize_deg((tonumber(direction) or 0) - 90, tonumber(cfg.quantize_deg) or 10)
  local angle = math.rad(screen_deg)
  local dx = math.cos(angle)
  local dy = math.sin(angle)
  local roles = theme.lcars_roles or {}
  local ten_col = roles[cfg.role or "chassis_light"] or roles.chassis_light
  local five_col = roles[cfg.five_role or cfg.role or "chassis_light"] or ten_col
  local alpha = cfg.alpha or 1.0
  local rect_angle = angle - (math.pi / 2)

  local inward = 0
  for i, piece in ipairs(pieces) do
    local depth = math.max(piece.w, piece.h)
    local r = orbit_radius - inward - (depth / 2)
    local pcx = cx + px(cfg.offset_x or 0, s) + (dx * r)
    local pcy = cy + px(cfg.offset_y or 0, s) + (dy * r)
    local piece_col = (has_five and i == #pieces) and five_col or ten_col
    draw_rotated_fill_rect(cr, pcx, pcy, piece.w, piece.h, rect_angle, piece_col, alpha)
    inward = inward + depth + gap
  end
end

function M.draw(cr, theme, layout)
  if conky_window == nil then return end

  local cfg = ((theme.data or {}).station_model or {})
  if cfg.enabled == false then return end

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
  local frame_x, frame_y, frame_w = resolve_rect(env_x, env_y, main_frame, s, shell_parent)
  local stack_cx = frame_x + (frame_w / 2) + px(cfg.offset_x or 0, s)
  local middle_y = shell_void_y + px((env.header_height or 392) + (env.gutter or 16), s)
  local stack_cy = middle_y + (px(env.middle_height or 392, s) / 2) + px(cfg.offset_y or 0, s)
  local stack_cfg = ((((env or {}).middle_segments or {}).station_model_stack) or {})

  local data = parse_metar(fetch_metar(theme, cfg))
  local missing = cfg.missing or "/"

  local temp_txt = data.temp_c ~= nil and tostring(data.temp_c) or fallback_text(cfg.temp, missing)
  local dew_txt = data.dew_c ~= nil and tostring(data.dew_c) or fallback_text(cfg.dewpoint, missing)
  local slp_txt = data.slp_code or fallback_text(cfg.sea_level_pressure, missing)
  local vis_txt, vis_prefix, vis_glyph = format_visibility_sm(data.vis_sm, cfg.vis_fraction_glyphs)
  if vis_txt == nil or vis_txt == "" then
    vis_txt = fallback_text(cfg.visibility, missing)
    vis_prefix = nil
    vis_glyph = nil
  end

  local tend_txt = nil
  if cfg.show_tendency == false then
    tend_txt = nil
  elseif data.tendency_dhpa ~= nil then
    local sign = tendency_sign(data.tendency_char)
    tend_txt = string.format("%s%d", sign, math.floor((data.tendency_dhpa * 10) + 0.5))
  else
    tend_txt = ""
  end
  local tend_glyph_txt = nil
  if cfg.show_tendency == false then
    tend_glyph_txt = nil
  else
    tend_glyph_txt = tendency_glyph(data.tendency_char) or ""
  end

  local precip_txt = nil
  if cfg.show_precip == true and data.precip6h ~= nil then
    precip_txt = format_precip6h(data.precip6h) or missing
  elseif cfg.precip then
    precip_txt = ""
  end

  local wx_txt = (data.present_wx and data.present_wx.glyph) or fallback_text(cfg.weather_glyph, "")
  local okta_txt = weather_codes.CLOUD_GLYPHS[data.cloud_code or ""] or fallback_text(cfg.okta, "")
  local center_rect = stack_cfg.center_rect or {}
  local north_label_cfg = cfg.north_label
  if north_label_cfg and north_label_cfg.enabled ~= false then
    local anchored_cfg = {}
    for k, v in pairs(north_label_cfg) do
      anchored_cfg[k] = v
    end
    anchored_cfg.x = (center_rect.offset_x or 0) + (north_label_cfg.x or 0)
    anchored_cfg.y = (center_rect.offset_y or -140) + (north_label_cfg.y or 0)
    draw_item(cr, theme, s, stack_cx, stack_cy, anchored_cfg)
  end

  draw_item(cr, theme, s, stack_cx, stack_cy, cfg.temp, temp_txt)
  draw_item(cr, theme, s, stack_cx, stack_cy, cfg.sea_level_pressure, slp_txt)
  draw_item(cr, theme, s, stack_cx, stack_cy, cfg.precip, precip_txt)
  draw_item(cr, theme, s, stack_cx, stack_cy, cfg.dewpoint, dew_txt)
  draw_visibility_item(cr, theme, s, stack_cx, stack_cy, cfg.visibility, vis_txt, vis_prefix, vis_glyph)
  draw_item(cr, theme, s, stack_cx, stack_cy, cfg.pressure_trend, tend_txt)
  draw_item(cr, theme, s, stack_cx, stack_cy, cfg.pressure_trend_glyph, tend_glyph_txt)
  draw_item(cr, theme, s, stack_cx, stack_cy, cfg.weather_glyph, wx_txt)
  draw_item(cr, theme, s, stack_cx, stack_cy, cfg.okta, okta_txt)
  draw_wind(cr, theme, s, stack_cx, stack_cy, cfg.wind, stack_cfg, {
    dir_deg = data.wind_dir_deg,
    speed_kt = data.wind_speed_kt,
    is_vrb = data.wind_is_vrb,
  })
end

return M
