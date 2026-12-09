# gtex62-lcars

> **⚠️ Retired — no longer maintained.**
> This suite has been superseded by [`gtex62-lcars-e`](https://github.com/GTex62/gtex62-lcars-e),
> the core-native rebuild running on [`gtex62-core`](https://github.com/GTex62/gtex62-core). This repository
> stays up as-is — clone or download it freely — but it will receive no further commits, fixes, or releases.
> New installs should start with `gtex62-lcars-e` instead.

Conky suite focused on a single widescreen LCARS chassis with OPS / System telemetry, a live Central Core, a full Environmental section, METAR / TAF text, a Station Model, and an animated Earth globe overlay.

## Table of Contents

- [gtex62-lcars](#gtex62-lcars)
  - [Table of Contents](#table-of-contents)
  - [Screenshots](#screenshots)
    - [LCARS Default](#lcars-default)
    - [Borg Palette](#borg-palette)
    - [Weather Station Model](#weather-station-model)
  - [Features](#features)
  - [Requirements](#requirements)
  - [Installation](#installation)
    - [1. Install Conky + dependencies](#1-install-conky--dependencies)
    - [2. Clone this repo](#2-clone-this-repo)
    - [3. Install fonts](#3-install-fonts)
    - [4. Create local config files](#4-create-local-config-files)
  - [Quick Start](#quick-start)
  - [Folder Structure](#folder-structure)
  - [Customization](#customization)
  - [Palettes and Modes](#palettes-and-modes)
  - [Widgets](#widgets)
    - [Main Chassis](#main-chassis)
    - [OPS / System](#ops--system)
    - [Network](#network)
    - [Central Core](#central-core)
    - [Weather and Forecast](#weather-and-forecast)
    - [METAR / TAF](#metar--taf)
    - [Station Model](#station-model)
    - [Earth Globe](#earth-globe)
    - [Environmental Meters](#environmental-meters)
  - [Troubleshooting](#troubleshooting)
  - [Performance Notes](#performance-notes)
  - [Compatibility](#compatibility)
  - [License](#license)

## Screenshots

### LCARS Default

Default LCARS palette and full suite layout.

![LCARS default palette and full suite layout](screenshots/gtex62-lcars-1.png)

### Borg Palette

Borg-inspired palette with the same chassis and live modules.

![LCARS suite using the Borg palette](screenshots/gtex62-lcars-2.png)

### Weather Station Model

Environmental weather section and station model detail view.

![LCARS weather section and station model detail](screenshots/gtex62-station-model.png)

## Features

- Single LCARS chassis with separate OPS / System, Central Core, and Environmental sections
- Theme-driven palette system with `dark` and `alt` launcher modes
- Interactive launcher with numbered palette selection
- Separate globe overlay window for smoother animation
- Animated Earth globe with:
  - rotating wireframe
  - optional night side
  - continent fill / coastline modes
  - stable per-session energy speckle overlay
  - orbit path and orbiting bodies
- METAR-driven Station Model with custom wind blocks instead of barbs
- Wide and narrow environmental meters for:
  - ambient weather
  - AQI
  - sea-level pressure
  - Atmos Array pollutants
  - Biome Array pollen / solar values
- METAR and TAF text blocks
- Weather, forecast, and air-quality cache fetchers
- pfSense-linked Central Core status and flow indicators with SSH guard logic
- Palette reference PDF generator

## Requirements

Base requirements for the main chassis and helper scripts:

Core:

- Conky with Lua + Cairo support (for example `conky-all` on Debian / Ubuntu / Mint)
- `fontconfig`

Common tools:

- `bash`, `curl`, `jq`
- `lua`
- `lm-sensors`
- `feh`

Optional:

- SSH access to pfSense for Central Core live data
- `nvidia-smi` if you want GPU fields populated
- `python3` for helper tooling such as [scripts/generate_palette_pdf.py](scripts/generate_palette_pdf.py)

Fonts:

- bundled fonts are installed by [scripts/install-fonts.sh](scripts/install-fonts.sh)
- commercial fonts are optional and not included

## Installation

### 1. Install Conky + dependencies

Debian / Ubuntu / Mint example:

```bash
sudo apt update
sudo apt install -y conky-all fontconfig curl jq lua5.4 lm-sensors feh python3
sudo sensors-detect || true
```

### 2. Clone this repo

```bash
mkdir -p ~/.config/conky
cd ~/.config/conky
git clone https://github.com/GTex62/gtex62-lcars.git
```

### 3. Install fonts

Run the helper to install bundled fonts and refresh the cache:

```bash
bash "$HOME/.config/conky/gtex62-lcars/scripts/install-fonts.sh"
```

### 4. Create local config files

Copy the example files you need:

```bash
cp config/owm.env.example config/owm.env
cp config/owm.vars.example config/owm.vars
cp config/pfsense.env.example config/pfsense.env
cp config/pfsense.vars.example config/pfsense.vars
cp config/events_extra.txt.example config/events_extra.txt
```

Then fill in your local API keys, stations, and host-specific settings.

## Quick Start

The normal interactive launch path is [scripts/launch-lcars.sh](scripts/launch-lcars.sh), which prompts for mode and palette, then hands off to [scripts/start-conky.sh](scripts/start-conky.sh).

- Copy the `config/*.example` files to their non-`.example` names as needed and set the values inside.
- Set `CONKY_SUITE_DIR` and `CONKY_CACHE_DIR` in [scripts/conky-env.sh](scripts/conky-env.sh) if your install path or cache location differs from the defaults.
- Launch the suite with `bash "$CONKY_SUITE_DIR/scripts/launch-lcars.sh"`.
- Lower-level launcher: `bash "$CONKY_SUITE_DIR/scripts/start-conky.sh"` skips the mode / palette prompt and uses the defaults from [theme.lua](theme.lua) unless you set launcher override environment variables first.
- Main configs live in [widgets/](widgets); shared palette and font definitions live in [lua/lib/theme-core.lua](lua/lib/theme-core.lua) and are referenced by [theme.lua](theme.lua).

Minimal manual launch:

```bash
source "$CONKY_SUITE_DIR/scripts/conky-env.sh"
conky -c "$CONKY_SUITE_DIR/widgets/lcars.conky.conf"
```

The globe overlay is launched separately by [scripts/start-conky.sh](scripts/start-conky.sh).

Common overrides in [scripts/conky-env.sh](scripts/conky-env.sh):

```bash
export CONKY_SUITE_DIR="$HOME/.config/conky/gtex62-lcars"
export CONKY_CACHE_DIR="$HOME/.cache/conky"
export CONKY_SCREEN_W="3840"
export CONKY_SCREEN_H="2160"
export PFSENSE_HOST="192.168.1.1"
export WD_BLACK_PATH="/mnt/WD_Black"
```

## Folder Structure

Installed under your home config directory unless `CONKY_SUITE_DIR` is overridden:

```text
gtex62-lcars/
├── config/          # env/vars/examples, pollen data, events
├── data/            # globe land/coastline assets
├── design/          # concept art, previz, and palette references
├── docs/            # generated palette PDF and supporting notes
├── fonts/
├── icons/
├── lua/
│   ├── lib/         # theme core, helpers, shared utilities
│   ├── ui/          # chassis drawing/composition
│   └── widgets/     # widget-specific Lua renderers
├── scripts/         # launchers, fetchers, wrappers, cache helpers
├── theme/
├── wallpapers/
├── widgets/         # Conky configs
├── README.md
└── theme.lua
```

## Customization

Most suite tuning lives in [theme.lua](theme.lua); helper scripts pick up runtime paths and machine-specific values from [scripts/conky-env.sh](scripts/conky-env.sh) and the files under [config/](config).

Start here:

- [theme.lua](theme.lua)
  - live data sources
  - module tuning
  - palette and mode defaults
  - screenshot overrides
- [theme/theme-scaffold.lua](theme/theme-scaffold.lua)
  - static chassis geometry
  - shell and structural shapes
- [lua/lib/theme-core.lua](lua/lib/theme-core.lua)
  - palette catalog
  - palette categories
  - tone mode mapping
  - font selection

Useful environment overrides:

- [scripts/conky-env.sh](scripts/conky-env.sh)
  - `CONKY_SUITE_DIR`
  - `CONKY_CACHE_DIR`
  - `CONKY_WEATHER_CACHE_DIR`
  - `CONKY_AIR_CACHE_DIR`
  - `PFSENSE_HOST`
  - `WD_BLACK_PATH`
  - `CONKY_SCREEN_W`
  - `CONKY_SCREEN_H`

Screenshot helper:

- [theme.lua](theme.lua) → `theme.screenshot`
  - currently used for a `wan_ip` override

## Palettes and Modes

The suite uses a 5-tone LCARS palette ladder plus a palette-driven `energy` color.

Defaults:

- [theme.lua](theme.lua) → `theme.active_palette`
- [theme.lua](theme.lua) → `theme.active_mode`

Palette catalog:

- [lua/lib/theme-core.lua](lua/lib/theme-core.lua) → `tone_palettes`

Category metadata:

- [lua/lib/theme-core.lua](lua/lib/theme-core.lua) → `palette_categories`

Launcher note:

- the launcher menu says `dark` and `alt`
- internally the mode keys are still `dark` and `light`

Palette reference PDF:

```bash
python3 "$HOME/.config/conky/gtex62-lcars/scripts/generate_palette_pdf.py"
```

Output:

- [docs/lcars-palette-reference.pdf](docs/lcars-palette-reference.pdf)

## Widgets

The main suite is rendered by [widgets/lcars.conky.conf](widgets/lcars.conky.conf); the sections below document the main subsystems plus the separate globe overlay.

### Main Chassis

- Purpose: full-width LCARS chassis providing the main frame, anchor points, cutouts, and structural shell.
- Dependencies: Conky with Lua + Cairo support.
- Usage notes:
  - entry configs live in [widgets/lcars.conky.conf](widgets/lcars.conky.conf) and [widgets/lcars-globe.conky.conf](widgets/lcars-globe.conky.conf)
  - main Lua entries are [lua/widgets/main.lua](lua/widgets/main.lua) and [lua/widgets/main_globe.lua](lua/widgets/main_globe.lua)
  - chassis composition lives in [lua/ui/chassis.lua](lua/ui/chassis.lua)
  - static geometry is driven by [theme/theme-scaffold.lua](theme/theme-scaffold.lua)

### OPS / System

- Purpose: top-left telemetry section with bars, value stacks, clock, date, and status blocks.
- Dependencies: Conky, optional `nvidia-smi`, local system files, `lm-sensors`.
- Usage notes:
  - render logic lives in [lua/widgets/system_meters.lua](lua/widgets/system_meters.lua)
  - theme bindings live in [theme.lua](theme.lua) under the OPS / System section
  - right-side value boxes and lower status box are theme-driven

### Network

- Purpose: lower-left network section with live throughput and helper values such as WAN IP, DNS, subnet, and gateway.
- Dependencies: Conky network variables and helper scripts.
- Usage notes:
  - theme bindings live in [theme.lua](theme.lua)
  - helper scripts include [scripts/net_extras.sh](scripts/net_extras.sh) and [scripts/wan_ip.sh](scripts/wan_ip.sh)
  - `theme.screenshot.wan_ip` can override the live WAN IP for screenshots

### Central Core

- Purpose: middle core section with orb, rails, flow indicators, and live pfSense-linked status.
- Dependencies: pfSense cache path, SSH guard, and helper scripts.
- Usage notes:
  - core lane drawing and flow display live in [lua/ui/chassis.lua](lua/ui/chassis.lua)
  - live pfSense data helper is [lua/lib/pfsense.lua](lua/lib/pfsense.lua)
  - fetcher is [scripts/pfsense_fetch.sh](scripts/pfsense_fetch.sh)
  - SSH guard is [scripts/pfsense_ssh_gate.sh](scripts/pfsense_ssh_gate.sh)
  - plate labels and void-stroke tuning live in [theme.lua](theme.lua)

### Weather and Forecast

- Purpose: consumer-friendly current weather and multi-box forecast strip.
- Dependencies: OpenWeather cache scripts, `curl`, `jq`, valid OWM config.
- Usage notes:
  - widget is [lua/widgets/env_weather.lua](lua/widgets/env_weather.lua)
  - cache scripts are [scripts/owm_fetch.sh](scripts/owm_fetch.sh) and [scripts/owm_fc_reduce.sh](scripts/owm_fc_reduce.sh)
  - theme block is [theme.lua](theme.lua) → `theme.data.weather`
  - running suite refreshes weather on an interval via [widgets/lcars.conky.conf](widgets/lcars.conky.conf)
  - weather and cloud glyph conventions are also documented in [docs/WEATHER_STATION_MODEL.pdf](docs/WEATHER_STATION_MODEL.pdf)

### METAR / TAF

- Purpose: aviation text blocks to the right of the weather section.
- Dependencies: METAR and TAF helper scripts plus station config.
- Usage notes:
  - renderer is [lua/widgets/env_aviation.lua](lua/widgets/env_aviation.lua)
  - helpers are [scripts/metar.sh](scripts/metar.sh), [scripts/metar_ob.sh](scripts/metar_ob.sh), and [scripts/taf_wrap.sh](scripts/taf_wrap.sh)

### Station Model

- Purpose: professional-style METAR station model with cloud cover, wind blocks, SLP, tendency, wx, temp, dewpoint, and visibility.
- Dependencies: METAR cache and WX symbol font.
- Usage notes:
  - renderer is [lua/widgets/env_station_model.lua](lua/widgets/env_station_model.lua)
  - static chassis geometry is [theme/theme-scaffold.lua](theme/theme-scaffold.lua) → `station_model_stack`
  - live placement and values are [theme.lua](theme.lua) → `theme.data.station_model`
  - SLP and wind display are custom to this suite rather than a literal barbed station plot
  - reference: [docs/WEATHER_STATION_MODEL.pdf](docs/WEATHER_STATION_MODEL.pdf)

### Earth Globe

- Purpose: animated environmental globe with wireframe, land/night layers, and orbiting bodies.
- Dependencies: Conky, Lua, Cairo, local land assets, and the separate globe Conky config.
- Usage notes:
  - renderer is [lua/widgets/env_globe.lua](lua/widgets/env_globe.lua)
  - globe-only entry is [lua/widgets/main_globe.lua](lua/widgets/main_globe.lua)
  - globe config is [widgets/lcars-globe.conky.conf](widgets/lcars-globe.conky.conf)
  - theme block is [theme.lua](theme.lua) → `theme.data.earth_globe`
  - local assets are [data/earth_land_points.lua](data/earth_land_points.lua), [data/earth_coast_rings.lua](data/earth_coast_rings.lua), and [data/earth_land_110m.topojson](data/earth_land_110m.topojson)

### Environmental Meters

- Purpose: Atmos Array and Biome Array meter groups under the environmental chassis.
- Dependencies: air cache, pollen CSV, solar values, and local helper modules.
- Usage notes:
  - renderer is [lua/widgets/env_vertical_meters.lua](lua/widgets/env_vertical_meters.lua)
  - theme block is [theme.lua](theme.lua) → `theme.data.environmental_meters`
  - helpers are [lua/lib/air_quality.lua](lua/lib/air_quality.lua), [lua/lib/biome_data.lua](lua/lib/biome_data.lua), and [scripts/owm_air_fetch.sh](scripts/owm_air_fetch.sh)

## Troubleshooting

- If the suite launches but shows missing data, check the relevant files in [config/](config) and the cache dir settings in [scripts/conky-env.sh](scripts/conky-env.sh).
- If fonts look wrong, run [scripts/install-fonts.sh](scripts/install-fonts.sh) again and refresh fontconfig.
- If pfSense flow indicators do not move, verify:
  - [config/pfsense.env.example](config/pfsense.env.example)
  - [config/pfsense.vars.example](config/pfsense.vars.example)
  - SSH access through [scripts/pfsense_ssh_gate.sh](scripts/pfsense_ssh_gate.sh)
- If wallpapers do not apply, check that `feh` is installed and [wallpapers/](wallpapers) is populated.
- If you use multiple Conky suites, keep cache directories separated per suite to avoid weather and air collisions.

## Performance Notes

- The suite is large, but most live data is fetched outside the draw loop.
- The animated globe runs in its own overlay Conky window for smoother rotation.
- Earth globe continent speckles are selected once per session and reused, so they do not flicker.
- Most expensive modules are:
  - Earth globe
  - Station Model
  - weather / forecast text blocks
  - pfSense live flow display

## Compatibility

- Designed primarily on Linux with Conky + Cairo.
- Screen scaling assumes a widescreen desktop and uses `CONKY_SCREEN_W/H` from [scripts/conky-env.sh](scripts/conky-env.sh).
- Multi-suite setups are supported if you keep caches separated.

## License

This project is distributed under the MIT license. See [LICENSE](LICENSE).
