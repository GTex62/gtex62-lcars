--[[
  ${CONKY_SUITE_DIR}/lua/lib/theme-core.lua
  Shared palette + fonts + font detection helpers
]]

----------------------------------------------------------------
-- Helpers for Font Detection
----------------------------------------------------------------
local HOME = os.getenv("HOME") or ""
local CACHE_DIR = os.getenv("CONKY_CACHE_DIR") or ((os.getenv("XDG_CACHE_HOME") or (HOME .. "/.cache")) .. "/conky")
local FONT_CACHE = CACHE_DIR .. "/font_cache.txt"
local font_cache = nil

local function load_font_cache()
  if font_cache then return font_cache end
  font_cache = {}
  local f = io.open(FONT_CACHE, "r")
  if f then
    for line in f:lines() do
      local k, v = line:match("^(.-)=(%d)$")
      if k then
        font_cache[k] = (v == "1")
      end
    end
    f:close()
  end
  return font_cache
end

local function save_font_cache()
  if not font_cache then return end
  os.execute("mkdir -p " .. CACHE_DIR)
  local f = io.open(FONT_CACHE, "w")
  if not f then return end
  for k, v in pairs(font_cache) do
    f:write(k, "=", v and "1" or "0", "\n")
  end
  f:close()
end

-- Font detection helpers. Checks installed families, falls back to full list when needed.
local function font_installed(family)
  -- fc-list prints one family per line when using : family
  -- grep case-insensitive for the family name.
  local name = family:match("^([^:]+)") or family
  local cache = load_font_cache()
  if cache[name] ~= nil then
    return cache[name]
  end
  local safe = name:gsub("'", "'\\''") -- minimal shell-escape for single quotes
  local cmd_family = "sh -lc \"fc-list : family | grep -qi '" .. safe .. "'\""
  local ok = os.execute(cmd_family)
  if ok == true or ok == 0 then
    cache[name] = true
    save_font_cache()
    return true
  end
  local cmd_any = "sh -lc \"fc-list | grep -qi '" .. safe .. "'\""
  ok = os.execute(cmd_any)
  local found = (ok == true or ok == 0)
  cache[name] = found
  save_font_cache()
  return found
end

local function pick_font(preferred_families, fallback_family)
  for _, fam in ipairs(preferred_families) do
    if font_installed(fam) then
      return fam
    end
  end
  return fallback_family
end

local PRO_SQUARE_EXT = { "Eurostile LT Std Ext Two" }
local PRO_SQUARE_STD = { "Eurostile LT Std" }
local MICHROMA = { "Michroma" }
local OCRA = { "OCRA" }
local WX_SYMBOL = { "WX Symbols" }
local ASTRONOMICON = { "Astronomicon" }

----------------------------------------------------------------
-- Colors
----------------------------------------------------------------
local tone_palettes = {
  -- Neutral
  -- LCARS tuned
  lcars_default = {
    tone0 = { 0.08, 0.10, 0.14 }, -- darkest UI tone in the default ladder
    tone1 = { 0.91, 0.27, 0.16 }, -- LCARS accent / markers
    tone2 = { 0.18, 0.22, 0.29 }, -- chassis dark
    tone3 = { 0.43, 0.45, 0.55 }, -- chassis mid
    tone4 = { 0.62, 0.65, 0.73 }, -- chassis light / text
    energy = { 1.00, 0.92, 0.84 }, -- warm core glow
  },
  lcars_2357 = {
    tone0 = { 0.20, 0.15, 0.24 }, -- dark mauve utility tone
    tone1 = { 1.00, 0.60, 0.20 }, -- #FF9933 clean LCARS orange accent
    tone2 = { 0.52, 0.45, 0.63 }, -- mauve chassis base
    tone3 = { 0.67, 0.67, 0.82 }, -- cool lavender-blue support
    tone4 = { 0.95, 0.80, 0.67 }, -- pale peach light tone
    energy = { 0.56, 0.42, 0.76 }, -- borg-brightness violet glow
  },
  lcars_first_contact = {
    tone0 = { 0.24, 0.15, 0.22 }, -- dark wine utility tone
    tone1 = { 0.78, 0.47, 0.15 }, -- #C67825 bronze-orange accent
    tone2 = { 0.48, 0.36, 0.44 }, -- muted plum chassis base
    tone3 = { 0.72, 0.54, 0.38 }, -- bronze support tone
    tone4 = { 0.85, 0.82, 0.88 }, -- pale lavender-stone light tone
    energy = { 0.78, 0.64, 0.34 }, -- muted gold glow
  },
  iconian = {
    tone0 = { 0.39, 0.20, 0.06 }, -- #633210 darkest bronze-brown
    tone1 = { 0.76, 0.44, 0.22 }, -- #C07039 bronze accent
    tone2 = { 0.51, 0.25, 0.08 }, -- #824114 dark bronze support
    tone3 = { 0.64, 0.62, 0.64 }, -- #A29FA3 stone-gray mid tone
    tone4 = { 0.96, 0.92, 0.89 }, -- #F6EAE2 pale stone light tone
    energy = { 0.86, 0.68, 0.56 }, -- warm antique glow
  },
  starfleet = {
    tone0 = { 0.18, 0.08, 0.10 }, -- dark maroon utility tone
    tone1 = { 0.68, 0.45, 0.17 }, -- #AD722C operations gold accent
    tone2 = { 0.36, 0.08, 0.08 }, -- #5B1414 command red chassis base
    tone3 = { 0.58, 0.38, 0.21 }, -- subdued bronze-gold support
    tone4 = { 0.85, 0.79, 0.71 }, -- pale warm stone light tone
    energy = { 0.94, 0.54, 0.20 }, -- saturated orange glow
  },
  starfleet2 = {
    tone0 = { 0.09, 0.17, 0.24 }, -- dark blue utility tone
    tone1 = { 0.68, 0.45, 0.17 }, -- #AD722C muted gold accent
    tone2 = { 0.10, 0.39, 0.52 }, -- #1A6384 sciences blue chassis base
    tone3 = { 0.22, 0.50, 0.58 }, -- teal-blue support tone
    tone4 = { 0.79, 0.84, 0.86 }, -- pale blue-gray light tone
    energy = { 0.84, 0.66, 0.34 }, -- richer gold glow
  },
  terran = {
    tone0 = { 0.00, 0.00, 0.00 }, -- black imperial base
    tone1 = { 0.49, 0.35, 0.21 }, -- #7C5936 muted bronze accent
    tone2 = { 0.26, 0.18, 0.09 }, -- #42280F dark brown support
    tone3 = { 0.64, 0.50, 0.37 }, -- #A27F5E warm stone mid tone
    tone4 = { 0.82, 0.77, 0.73 }, -- #D1C3B9 pale gray-beige light tone
    energy = { 0.74, 0.54, 0.34 }, -- copper-amber glow
  },
  ufp = {
    tone0 = { 0.13, 0.12, 0.48 }, -- #201F7B deep federation indigo
    tone1 = { 0.32, 0.31, 0.58 }, -- #515095 blue-violet accent
    tone2 = { 0.41, 0.41, 0.64 }, -- #6968A2 muted steel-blue support
    tone3 = { 0.60, 0.60, 0.74 }, -- #9A9ABC pale blue-gray mid tone
    tone4 = { 0.89, 0.89, 0.89 }, -- #E4E4E4 clean federation light tone
    energy = { 0.84, 0.85, 0.94 }, -- soft icy federation glow
  },

  -- Cool
  -- LCARS tuned
  lcars_2379 = {
    tone0 = { 0.06, 0.10, 0.27 }, -- dark navy utility tone
    tone1 = { 0.33, 0.60, 1.00 }, -- #5599FF bright blue accent
    tone2 = { 0.16, 0.26, 0.72 }, -- cobalt chassis base
    tone3 = { 0.42, 0.54, 0.85 }, -- royal blue support
    tone4 = { 0.79, 0.85, 0.96 }, -- pale blue light tone
    energy = { 0.46, 0.66, 0.96 }, -- royal blue glow
  },
  lcars_nemesis = {
    tone0 = { 0.10, 0.17, 0.55 }, -- #1A2B8C deeper navy-cobalt base
    tone1 = { 0.15, 0.11, 0.89 }, -- #261CE3 vivid Nemesis blue accent
    tone2 = { 0.23, 0.33, 0.81 }, -- #3A54CF dark cobalt support
    tone3 = { 0.38, 0.51, 0.90 }, -- #6283E5 bright blue mid tone
    tone4 = { 0.73, 0.80, 0.94 }, -- #BACCF0 pale blue light tone
    energy = { 0.76, 0.86, 1.00 }, -- icy blue glow
  },
  lcars_nx01 = {
    tone0 = { 0.20, 0.28, 0.40 }, -- dark steel utility tone
    tone1 = { 0.00, 0.61, 0.81 }, -- #009CCE bright cyan accent
    tone2 = { 0.35, 0.47, 0.63 }, -- steel-blue chassis base
    tone3 = { 0.58, 0.73, 0.85 }, -- pale sky support
    tone4 = { 0.90, 0.95, 0.98 }, -- airy white-blue light tone
    energy = { 0.87, 0.98, 1.00 }, -- soft exploratory glow
  },
  lcars_29c = {
    tone0 = { 0.10, 0.22, 0.28 }, -- dark teal utility tone
    tone1 = { 0.22, 0.75, 0.89 }, -- #24BEE2 bright cyan accent
    tone2 = { 0.18, 0.44, 0.53 }, -- teal-blue chassis base
    tone3 = { 0.39, 0.65, 0.77 }, -- cerulean support
    tone4 = { 0.72, 0.85, 0.89 }, -- icy aqua light tone
    energy = { 0.45, 0.89, 0.89 }, -- aqua glow
  },
  lcars_23c = {
    tone0 = { 0.07, 0.14, 0.35 }, -- dark navy utility tone
    tone1 = { 0.60, 1.00, 0.40 }, -- #99FF66 bright green accent
    tone2 = { 0.11, 0.31, 0.69 }, -- deep blue chassis base
    tone3 = { 0.36, 0.53, 0.91 }, -- bright blue support
    tone4 = { 0.65, 0.80, 1.00 }, -- pale cyan light tone
    energy = { 0.64, 0.88, 1.00 }, -- cool cyan glow
  },
  -- Faction / derived
  andorian = {
    tone0 = { 0.13, 0.13, 0.13 }, -- #202020 darkest non-void tone from the reference strip
    tone1 = { 0.39, 0.58, 0.72 }, -- #6395B8 strongest icy Andorian accent
    tone2 = { 0.18, 0.24, 0.30 }, -- #2D3C4D dark slate-blue support
    tone3 = { 0.29, 0.47, 0.63 }, -- #4B77A0 mid chassis blue
    tone4 = { 0.75, 0.84, 0.87 }, -- #BFD5DF pale blue-gray light tone
    energy = { 0.86, 0.94, 0.98 }, -- icy pale-blue glow
  },
  borg = {
    tone0 = { 0.10, 0.10, 0.10 }, -- #1A1A1A darkest non-void mechanical gray
    tone1 = { 0.58, 0.58, 0.58 }, -- #939393 bright Borg accent / marker gray
    tone2 = { 0.20, 0.20, 0.20 }, -- #323232 dark chassis support
    tone3 = { 0.39, 0.39, 0.39 }, -- #636363 mid chassis gray
    tone4 = { 0.86, 0.86, 0.86 }, -- #DDDDDD pale metallic light tone
    energy = { 0.24, 0.62, 0.24 }, -- darker Borg green core glow
  },
  dominion = {
    tone0 = { 0.19, 0.19, 0.19 }, -- #313131 dark neutral chassis base
    tone1 = { 0.72, 0.00, 0.72 }, -- #B900B9 dominion magenta accent
    tone2 = { 0.15, 0.32, 0.41 }, -- #255268 deep teal support
    tone3 = { 0.39, 0.00, 0.39 }, -- #620062 dark purple mid tone
    tone4 = { 0.65, 0.78, 0.84 }, -- #A5C6D6 pale cyan light tone
    energy = { 0.71, 0.84, 0.65 }, -- soft green-cyan glow
  },
  enara2 = {
    tone0 = { 0.13, 0.16, 0.17 }, -- dark green-gray utility tone
    tone1 = { 0.68, 0.58, 0.17 }, -- ochre accent
    tone2 = { 0.33, 0.47, 0.35 }, -- muted green chassis base
    tone3 = { 0.33, 0.45, 0.60 }, -- slate-blue support tone
    tone4 = { 0.81, 0.84, 0.70 }, -- pale moss-stone light tone
    energy = { 0.86, 0.78, 0.40 }, -- subdued gold glow
  },
  gorn = {
    tone0 = { 0.00, 0.00, 0.26 }, -- #000042 deep blue-black base
    tone1 = { 0.12, 0.50, 0.13 }, -- #145416 reptilian green accent
    tone2 = { 0.00, 0.00, 0.71 }, -- #0000B5 saturated blue support
    tone3 = { 0.39, 0.60, 0.39 }, -- #639863 mid green tone
    tone4 = { 0.74, 0.97, 0.78 }, -- #BDF7C6 pale mint light tone
    energy = { 0.63, 0.84, 0.62 }, -- soft bio-green glow
  },
  romulan = {
    tone0 = { 0.06, 0.14, 0.10 }, -- dark emerald utility tone
    tone1 = { 0.11, 0.98, 0.39 }, -- #1DF964 bright green accent
    tone2 = { 0.10, 0.27, 0.17 }, -- deep romulan green chassis base
    tone3 = { 0.15, 0.38, 0.41 }, -- blue-teal support tone
    tone4 = { 0.56, 0.83, 0.76 }, -- pale seafoam light tone
    energy = { 0.39, 0.87, 0.63 }, -- cool emerald glow
  },
  romulan2 = {
    tone0 = { 0.18, 0.24, 0.22 }, -- dark sage utility tone
    tone1 = { 0.50, 0.95, 0.70 }, -- #80F2B3 mint accent
    tone2 = { 0.29, 0.40, 0.33 }, -- muted green-gray chassis base
    tone3 = { 0.27, 0.56, 0.51 }, -- teal-green support tone
    tone4 = { 0.74, 0.90, 0.83 }, -- pale mint light tone
    energy = { 0.57, 0.93, 0.85 }, -- cool mint glow
  },
  black_alert = {
    tone0 = { 0.00, 0.00, 0.00 }, -- black alert base
    tone1 = { 0.39, 1.00, 1.00 }, -- #64FFFF cyan alert accent
    tone2 = { 0.02, 0.04, 0.39 }, -- #050B64 deep navy support
    tone3 = { 0.05, 0.23, 0.61 }, -- #0E3A9B electric blue mid tone
    tone4 = { 0.19, 0.49, 0.89 }, -- #307CE4 bright blue light tone
    energy = { 0.55, 0.94, 1.00 }, -- cold cyan glow
  },

  -- Warm
  -- LCARS tuned
  lcars_series = {
    tone0 = { 0.27, 0.18, 0.27 }, -- dark mauve utility tone
    tone1 = { 1.00, 0.60, 0.20 }, -- #FF9933 classic LCARS orange accent
    tone2 = { 0.58, 0.43, 0.54 }, -- mauve chassis base
    tone3 = { 0.49, 0.62, 0.82 }, -- LCARS blue support
    tone4 = { 0.96, 0.79, 0.64 }, -- pale peach light tone
    energy = { 1.00, 0.87, 0.70 }, -- warm peach-white glow
  },
  lcars_2369 = {
    tone0 = { 0.30, 0.20, 0.34 }, -- dark plum utility tone
    tone1 = { 1.00, 0.60, 0.00 }, -- #FF9900 strong orange accent
    tone2 = { 0.65, 0.49, 0.68 }, -- mauve chassis base
    tone3 = { 0.82, 0.55, 0.58 }, -- rose support tone
    tone4 = { 0.95, 0.76, 0.48 }, -- warm apricot light tone
    energy = { 1.00, 0.83, 0.52 }, -- warm orange-peach glow
  },
  lcars_2375 = {
    tone0 = { 0.16, 0.20, 0.49 }, -- deep indigo utility tone
    tone1 = { 0.93, 0.60, 0.33 }, -- #EE9955 warm peach-orange accent
    tone2 = { 0.36, 0.29, 0.43 }, -- slate-plum chassis base
    tone3 = { 0.66, 0.42, 0.23 }, -- burnt amber support
    tone4 = { 0.85, 0.53, 0.40 }, -- coral-apricot light tone
    energy = { 0.94, 0.70, 0.48 }, -- warm copper-peach glow
  },
  lcars_alt = {
    tone0 = { 0.29, 0.18, 0.26 }, -- dark rose-plum utility tone
    tone1 = { 1.00, 0.61, 0.00 }, -- #FF9C00 vivid orange accent
    tone2 = { 0.39, 0.43, 0.80 }, -- #646DCC blue-violet chassis base
    tone3 = { 0.62, 0.80, 0.96 }, -- pale sky support
    tone4 = { 0.97, 0.95, 0.84 }, -- soft cream light tone
    energy = { 1.00, 0.90, 0.45 }, -- bright amber glow
  },
  -- Faction / derived
  bajoran = {
    tone0 = { 0.20, 0.20, 0.20 }, -- #323232 dark neutral from the strip
    tone1 = { 0.75, 0.00, 0.00 }, -- #C00000 Bajoran deep red accent
    tone2 = { 0.20, 0.24, 0.20 }, -- #323C34 dark olive-slate support
    tone3 = { 0.48, 0.39, 0.14 }, -- #7A6424 ochre mid chassis tone
    tone4 = { 0.66, 0.71, 0.66 }, -- #A8B5A9 dusty green-gray from the strip end
    energy = { 0.92, 0.84, 0.60 }, -- warm ceremonial glow
  },
  breen = {
    tone0 = { 0.20, 0.16, 0.13 }, -- #332822 darkest Breen brown-charcoal
    tone1 = { 0.55, 0.79, 0.35 }, -- #8BC95A muted green accent
    tone2 = { 0.34, 0.28, 0.24 }, -- #56483D dark taupe support
    tone3 = { 0.42, 0.41, 0.44 }, -- #6C696F steel-gray mid tone
    tone4 = { 0.87, 0.80, 0.73 }, -- #DFCDB9 pale khaki light tone
    energy = { 0.78, 0.88, 0.64 }, -- soft Breen green glow
  },
  ferengi = {
    tone0 = { 0.00, 0.45, 0.05 }, -- #00740E darkest Ferengi green
    tone1 = { 0.78, 0.42, 0.20 }, -- #C86B32 copper-orange accent
    tone2 = { 0.22, 0.56, 0.26 }, -- #399043 dark green chassis support
    tone3 = { 0.45, 0.67, 0.47 }, -- #72AC79 mid green tone
    tone4 = { 0.87, 0.77, 0.72 }, -- #DDC5B7 pale tan light tone
    energy = { 0.84, 0.66, 0.39 }, -- warm copper glow
  },
  tholian = {
    tone0 = { 0.37, 0.00, 0.00 }, -- #5E0000 deep red base
    tone1 = { 0.60, 0.48, 0.03 }, -- #9A7B08 amber accent
    tone2 = { 0.65, 0.22, 0.20 }, -- #A73933 red support
    tone3 = { 0.94, 0.45, 0.40 }, -- #F07266 coral mid tone
    tone4 = { 0.83, 0.78, 0.61 }, -- #D2C69C pale gold light tone
    energy = { 0.96, 0.79, 0.42 }, -- warm amber glow
  },

  -- Intense
  -- LCARS tuned
  breen2 = {
    tone0 = { 0.49, 0.02, 0.00 }, -- #7E0500 darkest ember red
    tone1 = { 0.95, 0.44, 0.00 }, -- #EF6F00 strong hot orange accent
    tone2 = { 0.65, 0.05, 0.00 }, -- #A60E00 dark red chassis support
    tone3 = { 0.95, 0.59, 0.00 }, -- #F39600 amber mid tone
    tone4 = { 0.93, 0.82, 0.45 }, -- #EDD072 pale gold light tone
    energy = { 1.00, 0.74, 0.22 }, -- warm amber glow
  },
  enara = {
    tone0 = { 0.30, 0.00, 0.30 }, -- #4D004D darkest violet tone
    tone1 = { 0.73, 0.20, 0.25 }, -- #BA3241 crimson-magenta accent
    tone2 = { 0.40, 0.00, 0.40 }, -- #660066 deep purple support
    tone3 = { 0.95, 0.39, 0.02 }, -- #F46404 orange mid tone
    tone4 = { 0.91, 0.88, 0.61 }, -- #E9E09C pale gold light tone
    energy = { 0.93, 0.82, 0.34 }, -- warm amber-gold glow
  },
  klingon = {
    tone0 = { 0.17, 0.00, 0.00 }, -- #2C0000 darkest blood-red tone
    tone1 = { 1.00, 0.98, 0.05 }, -- #FFFA0C hot yellow accent
    tone2 = { 0.52, 0.00, 0.00 }, -- #850000 dark red chassis support
    tone3 = { 0.79, 0.44, 0.00 }, -- #C97000 orange mid tone
    tone4 = { 0.81, 0.63, 0.00 }, -- #CFA001 gold light tone
    energy = { 0.95, 0.72, 0.10 }, -- fierce amber glow
  },
  lcars_red_alert = {
    tone0 = { 0.15, 0.02, 0.05 }, -- darkest alert maroon utility tone
    tone1 = { 0.96, 0.09, 0.76 }, -- #F517C3 hot magenta accent
    tone2 = { 0.64, 0.05, 0.14 }, -- #A30E24 deep red support
    tone3 = { 0.82, 0.24, 0.30 }, -- alert red support tone
    tone4 = { 0.98, 0.74, 0.76 }, -- blush warning light tone
    energy = { 1.00, 0.35, 0.55 }, -- alert pink-red glow
  },
  lcars_cardassian = {
    tone0 = { 0.30, 0.19, 0.16 }, -- dusty brown utility tone
    tone1 = { 0.98, 0.67, 0.24 }, -- #F9AB3C amber accent
    tone2 = { 0.79, 0.28, 0.05 }, -- #CA480D rust support
    tone3 = { 0.84, 0.50, 0.09 }, -- ochre support tone
    tone4 = { 0.99, 0.88, 0.42 }, -- pale yellow light tone
    energy = { 1.00, 0.97, 0.64 }, -- warm yellow glow
  },
  -- Faction / alert
  red_alert = {
    tone0 = { 0.40, 0.00, 0.00 }, -- #670000 dark alert red base
    tone1 = { 1.00, 0.00, 0.00 }, -- pure red alert accent
    tone2 = { 0.60, 0.00, 0.00 }, -- #990000 deep red support
    tone3 = { 0.80, 0.00, 0.00 }, -- #CD0000 bright red mid tone
    tone4 = { 1.00, 0.57, 0.56 }, -- #FF9190 pink warning light tone
    energy = { 1.00, 0.40, 0.40 }, -- alert red glow
  },
  yellow_alert = {
    tone0 = { 0.40, 0.26, 0.02 }, -- #674305 dark ochre base
    tone1 = { 1.00, 0.66, 0.05 }, -- #FFA90E bright amber accent
    tone2 = { 0.60, 0.40, 0.04 }, -- #986509 ochre support
    tone3 = { 0.80, 0.53, 0.05 }, -- #CD870E warning amber mid tone
    tone4 = { 1.00, 0.85, 0.40 }, -- #FFDA67 pale yellow warning light
    energy = { 1.00, 0.80, 0.30 }, -- amber alert glow
  },

  -- Custom
  -- custom:neutral
  custom_horizon = {
    tone0 = { 0.14, 0.18, 0.24 },
    tone1 = { 0.72, 0.52, 0.34 },
    tone2 = { 0.32, 0.36, 0.43 },
    tone3 = { 0.56, 0.60, 0.68 },
    tone4 = { 0.86, 0.87, 0.84 },
    energy = { 0.94, 0.86, 0.72 },
  },
  custom_stoneglass = {
    tone0 = { 0.20, 0.17, 0.15 },
    tone1 = { 0.63, 0.45, 0.29 },
    tone2 = { 0.40, 0.33, 0.28 },
    tone3 = { 0.63, 0.63, 0.67 },
    tone4 = { 0.92, 0.90, 0.87 },
    energy = { 0.85, 0.73, 0.60 },
  },
  custom_atlas = {
    tone0 = { 0.16, 0.17, 0.34 },
    tone1 = { 0.48, 0.46, 0.71 },
    tone2 = { 0.33, 0.35, 0.54 },
    tone3 = { 0.63, 0.64, 0.74 },
    tone4 = { 0.90, 0.91, 0.94 },
    energy = { 0.84, 0.86, 0.95 },
  },
  custom_sandbar = {
    tone0 = { 0.24, 0.18, 0.12 },
    tone1 = { 0.78, 0.53, 0.24 },
    tone2 = { 0.46, 0.33, 0.20 },
    tone3 = { 0.69, 0.58, 0.40 },
    tone4 = { 0.91, 0.85, 0.74 },
    energy = { 0.97, 0.81, 0.58 },
  },
  custom_duskpanel = {
    tone0 = { 0.19, 0.18, 0.20 },
    tone1 = { 0.61, 0.47, 0.63 },
    tone2 = { 0.32, 0.31, 0.37 },
    tone3 = { 0.57, 0.59, 0.70 },
    tone4 = { 0.88, 0.86, 0.90 },
    energy = { 0.86, 0.79, 0.90 },
  },

  -- custom:military
  custom_command = {
    tone0 = { 0.07, 0.16, 0.24 },
    tone1 = { 0.71, 0.53, 0.22 },
    tone2 = { 0.35, 0.11, 0.10 },
    tone3 = { 0.17, 0.36, 0.46 },
    tone4 = { 0.70, 0.73, 0.72 },
    energy = { 0.82, 0.70, 0.42 },
  },
  custom_patrol = {
    tone0 = { 0.05, 0.07, 0.09 },
    tone1 = { 0.58, 0.43, 0.24 },
    tone2 = { 0.24, 0.18, 0.12 },
    tone3 = { 0.38, 0.45, 0.46 },
    tone4 = { 0.72, 0.71, 0.66 },
    energy = { 0.76, 0.67, 0.50 },
  },
  custom_field_ops = {
    tone0 = { 0.09, 0.17, 0.10 },
    tone1 = { 0.68, 0.56, 0.24 },
    tone2 = { 0.20, 0.28, 0.17 },
    tone3 = { 0.39, 0.49, 0.34 },
    tone4 = { 0.78, 0.80, 0.69 },
    energy = { 0.86, 0.77, 0.45 },
  },
  custom_fleet_gray = {
    tone0 = { 0.08, 0.10, 0.12 },
    tone1 = { 0.55, 0.60, 0.66 },
    tone2 = { 0.21, 0.24, 0.28 },
    tone3 = { 0.42, 0.47, 0.53 },
    tone4 = { 0.82, 0.84, 0.86 },
    energy = { 0.79, 0.83, 0.87 },
  },
  custom_iron_deck = {
    tone0 = { 0.10, 0.08, 0.07 },
    tone1 = { 0.65, 0.46, 0.30 },
    tone2 = { 0.24, 0.17, 0.12 },
    tone3 = { 0.44, 0.35, 0.28 },
    tone4 = { 0.80, 0.75, 0.69 },
    energy = { 0.84, 0.68, 0.54 },
  },

  -- custom:night
  custom_midwatch = {
    tone0 = { 0.01, 0.02, 0.08 },
    tone1 = { 0.29, 0.58, 0.93 },
    tone2 = { 0.04, 0.08, 0.22 },
    tone3 = { 0.11, 0.23, 0.49 },
    tone4 = { 0.48, 0.72, 0.95 },
    energy = { 0.63, 0.86, 1.00 },
  },
  custom_subspace = {
    tone0 = { 0.02, 0.03, 0.03 },
    tone1 = { 0.37, 1.00, 0.97 },
    tone2 = { 0.03, 0.07, 0.19 },
    tone3 = { 0.09, 0.28, 0.60 },
    tone4 = { 0.33, 0.73, 0.95 },
    energy = { 0.58, 0.96, 1.00 },
  },
  custom_sentinel = {
    tone0 = { 0.04, 0.05, 0.05 },
    tone1 = { 0.45, 0.78, 0.52 },
    tone2 = { 0.10, 0.14, 0.14 },
    tone3 = { 0.20, 0.33, 0.27 },
    tone4 = { 0.64, 0.86, 0.73 },
    energy = { 0.58, 0.89, 0.72 },
  },
  custom_afterglow = {
    tone0 = { 0.04, 0.04, 0.08 },
    tone1 = { 0.54, 0.50, 0.85 },
    tone2 = { 0.12, 0.12, 0.22 },
    tone3 = { 0.24, 0.26, 0.46 },
    tone4 = { 0.73, 0.76, 0.93 },
    energy = { 0.78, 0.82, 0.98 },
  },
  custom_borealis = {
    tone0 = { 0.00, 0.04, 0.08 },
    tone1 = { 0.24, 0.88, 0.74 },
    tone2 = { 0.02, 0.10, 0.16 },
    tone3 = { 0.06, 0.29, 0.39 },
    tone4 = { 0.43, 0.87, 0.90 },
    energy = { 0.55, 0.96, 0.90 },
  },

  -- custom:bright
  custom_signal = {
    tone0 = { 0.17, 0.22, 0.42 },
    tone1 = { 1.00, 0.63, 0.24 },
    tone2 = { 0.39, 0.59, 0.86 },
    tone3 = { 0.78, 0.58, 0.80 },
    tone4 = { 1.00, 0.84, 0.66 },
    energy = { 1.00, 0.90, 0.76 },
  },
  custom_plasma = {
    tone0 = { 0.28, 0.05, 0.04 },
    tone1 = { 1.00, 0.53, 0.06 },
    tone2 = { 0.69, 0.12, 0.08 },
    tone3 = { 0.97, 0.67, 0.18 },
    tone4 = { 1.00, 0.88, 0.52 },
    energy = { 1.00, 0.76, 0.32 },
  },
  custom_holodeck = {
    tone0 = { 0.08, 0.21, 0.34 },
    tone1 = { 0.14, 0.77, 0.96 },
    tone2 = { 0.22, 0.45, 0.74 },
    tone3 = { 0.59, 0.85, 0.97 },
    tone4 = { 0.88, 0.98, 1.00 },
    energy = { 0.74, 0.95, 1.00 },
  },
  custom_aurora = {
    tone0 = { 0.13, 0.21, 0.15 },
    tone1 = { 0.56, 0.94, 0.40 },
    tone2 = { 0.20, 0.39, 0.26 },
    tone3 = { 0.27, 0.74, 0.80 },
    tone4 = { 0.77, 0.97, 0.88 },
    energy = { 0.69, 0.97, 0.74 },
  },
  custom_daybreak = {
    tone0 = { 0.33, 0.20, 0.28 },
    tone1 = { 1.00, 0.69, 0.24 },
    tone2 = { 0.67, 0.34, 0.46 },
    tone3 = { 0.95, 0.53, 0.38 },
    tone4 = { 1.00, 0.89, 0.74 },
    energy = { 1.00, 0.80, 0.58 },
  },
}

local palette_categories = {
  -- Neutral
  -- LCARS tuned
  lcars_default = "neutral",
  lcars_2357 = "neutral",
  lcars_first_contact = "neutral",
  -- Faction / derived
  iconian = "neutral",
  starfleet = "neutral",
  starfleet2 = "neutral",
  terran = "neutral",
  ufp = "neutral",

  -- Cool
  -- LCARS tuned
  lcars_2379 = "cool",
  lcars_nemesis = "cool",
  lcars_nx01 = "cool",
  lcars_29c = "cool",
  lcars_23c = "cool",
  -- Faction / derived
  andorian = "cool",
  borg = "cool",
  dominion = "cool",
  enara2 = "cool",
  gorn = "cool",
  romulan = "cool",
  romulan2 = "cool",
  black_alert = "cool",

  -- Warm
  -- LCARS tuned
  lcars_series = "warm",
  lcars_2369 = "warm",
  lcars_2375 = "warm",
  lcars_alt = "warm",
  -- Faction / derived
  bajoran = "warm",
  breen = "warm",
  ferengi = "warm",
  tholian = "warm",

  -- Intense
  -- LCARS tuned
  lcars_red_alert = "intense",
  lcars_cardassian = "intense",
  -- Faction / alert
  breen2 = "intense",
  enara = "intense",
  klingon = "intense",
  red_alert = "intense",
  yellow_alert = "intense",

  -- Custom
  custom_horizon = "custom:neutral",
  custom_stoneglass = "custom:neutral",
  custom_atlas = "custom:neutral",
  custom_sandbar = "custom:neutral",
  custom_duskpanel = "custom:neutral",
  custom_command = "custom:military",
  custom_patrol = "custom:military",
  custom_field_ops = "custom:military",
  custom_fleet_gray = "custom:military",
  custom_iron_deck = "custom:military",
  custom_midwatch = "custom:night",
  custom_subspace = "custom:night",
  custom_sentinel = "custom:night",
  custom_afterglow = "custom:night",
  custom_borealis = "custom:night",
  custom_signal = "custom:bright",
  custom_plasma = "custom:bright",
  custom_holodeck = "custom:bright",
  custom_aurora = "custom:bright",
  custom_daybreak = "custom:bright",
}

local semantic = {
  ramp = { 0.39, 0.00, 0.00 },
  good = { 0.00, 0.30, 0.00 },
  active = { 1.00, 0.62, 0.00 },
}

local domain = {
  planets = {
    venus   = { 1.00, 0.95, 0.70, 0.60 },
    mars    = { 1.00, 0.62, 0.00, 0.40 },
    jupiter = { 0.90, 0.82, 0.65, 0.50 },
    saturn  = { 0.85, 0.75, 0.50, 0.40 },
    mercury = { 0.78, 0.80, 0.86, 0.80 },
  },
  seasons = {
    winter = { 0.35, 0.45, 0.60 },
    spring = { 0.55, 0.55, 0.20 },
    summer = { 0.25, 0.55, 0.25 },
    autumn = { 0.55, 0.25, 0.20 },
  },
  aqi = {
    good = { 0.00, 0.89, 0.00 },
    moderate = { 1.00, 1.00, 0.00 },
    usg = { 1.00, 0.49, 0.00 },
    unhealthy = { 1.00, 0.00, 0.00 },
    very_unhealthy = { 0.56, 0.25, 0.59 },
    hazardous = { 0.49, 0.00, 0.14 },
  },
}

local default_tone_palette = "lcars_default"
local default_tone_mode = "dark"

local tone_modes = {
  dark = {
    tone0 = "tone0",
    tone1 = "tone1",
    tone2 = "tone2",
    tone3 = "tone3",
    tone4 = "tone4",
  },
  light = {
    tone0 = "tone4",
    tone1 = "tone1",
    tone2 = "tone3",
    tone3 = "tone2",
    tone4 = "tone0",
  },
}

local function resolve_tones(base_tones, mode_name)
  local resolved_mode = tone_modes[mode_name] and mode_name or default_tone_mode
  local mode_map = tone_modes[resolved_mode]
  local tones = {}
  for logical_tone, source_tone in pairs(mode_map) do
    tones[logical_tone] = base_tones[source_tone]
  end
  return tones, resolved_mode
end

local function build_roles(tones, base_tones)
  return {
    bg_fill = tones.tone0,
    bg_border = tones.tone2,
    chassis = tones.tone1,
    chrome = tones.tone2,
    marker = tones.tone1,
    text_primary = tones.tone4,
    text_secondary = tones.tone3,
    text_muted = tones.tone2,
    panel_fill = tones.tone4,
    panel_text = tones.tone0,
    energy = base_tones.energy or tones.tone4,
    darkest = base_tones.tone0,
    lightest = base_tones.tone4,
  }
end

local function build_palette(name, mode_name)
  local resolved_name = tone_palettes[name] and name or default_tone_palette
  local base_tones = tone_palettes[resolved_name]
  local tones, resolved_mode = resolve_tones(base_tones, mode_name)
  local roles = build_roles(tones, base_tones)
  return {
    name = resolved_name,
    category = palette_categories[resolved_name] or "neutral",
    mode = resolved_mode,
    base_tones = base_tones,
    tones = tones,
    roles = roles,
    semantic = semantic,
    domain = domain,
  }
end

local palette = build_palette(default_tone_palette, default_tone_mode)

----------------------------------------------------------------
-- Fonts
----------------------------------------------------------------
local fonts = {
  title            = pick_font(PRO_SQUARE_EXT, "Orbitron Black"),
  title_b          = pick_font(PRO_SQUARE_EXT, "Roboto Condensed Black"),
  regular          = pick_font(PRO_SQUARE_STD, "Exo 2"),
  value            = pick_font(MICHROMA, "Michroma"),
  value_b          = pick_font(MICHROMA, "Michroma"),
  value_c          = pick_font(MICHROMA, "Michroma"),
  value_mono       = pick_font(MICHROMA, "Michroma"),
  subtle           = pick_font(MICHROMA, "Michroma"),
  accent           = pick_font(PRO_SQUARE_EXT, "Orbitron SemiBold"),
  accent_bold      = pick_font(PRO_SQUARE_EXT, "Orbitron Bold"),
  accent_black     = pick_font(PRO_SQUARE_EXT, "Orbitron Black"),
  accent_extrabold = pick_font(PRO_SQUARE_EXT, "Orbitron ExtraBold"),
  mono             = pick_font(OCRA, "Michroma"),
  wx_symbol        = pick_font(WX_SYMBOL, "WX Symbols"),
  astro_symbol     = pick_font(ASTRONOMICON, "Astronomicon"),
}

----------------------------------------------------------------
-- Font Metric Shims (fallback alignment)
----------------------------------------------------------------
-- Use these profiles to nudge/scale text when fallback fonts are used.
-- y_offset is in pixels at scale=1.0. size_scale is a multiplier.
-- Start with 0/1.0 and adjust per font.
local font_profiles = {
  ["Michroma"]               = { y_offset = 0, size_scale = 1.00 },
  ["OCRA"]                   = { y_offset = 0, size_scale = 1.00 },
  ["Roboto Condensed Black"] = { y_offset = 0, size_scale = 1.10 },
  ["Exo 2"]                  = { y_offset = 0, size_scale = 1.10 },
  ["Exo 2 Light"]            = { y_offset = 0, size_scale = 1.10 },
  ["Orbitron SemiBold"]      = { y_offset = 0, size_scale = 1.10 },
  ["Orbitron Bold"]          = { y_offset = 0, size_scale = 1.10 },
  ["Orbitron Black"]         = { y_offset = 0, size_scale = 1.10 },
  ["Orbitron ExtraBold"]     = { y_offset = 0, size_scale = 1.10 },
}

return {
  palette = palette,
  tone_palettes = tone_palettes,
  palette_categories = palette_categories,
  default_tone_palette = default_tone_palette,
  tone_modes = tone_modes,
  default_tone_mode = default_tone_mode,
  get_palette = build_palette,
  fonts = fonts,
  font_profiles = font_profiles,
  pick_font = pick_font,
}
