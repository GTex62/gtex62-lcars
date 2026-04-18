#!/usr/bin/env python3
# python3 /home/gtex62/.config/conky/gtex62-lcars/scripts/generate_palette_pdf.py

from pathlib import Path
import re

from PIL import Image, ImageDraw, ImageFont


ROOT = Path(__file__).resolve().parents[1]
THEME_CORE = ROOT / "lua" / "lib" / "theme-core.lua"
OUTPUT = ROOT / "docs" / "lcars-palette-reference.pdf"

PAGE_W = 1654
PAGE_H = 2339
MARGIN_X = 90
MARGIN_Y = 90
HEADER_H = 90
GROUP_H = 48
ROW_H = 136
SWATCH_W = 120
SWATCH_H = 72
SWATCH_GAP = 18
TEXT_COLOR = (18, 18, 18)
SUBTLE = (96, 96, 96)
BG = (250, 250, 248)
RULE = (214, 214, 210)


GROUP_RE = re.compile(r"^\s*--\s+(.*?)\s*$")
PALETTE_RE = re.compile(r"^\s*([a-z0-9_]+)\s*=\s*\{\s*$")
TONE_RE = re.compile(
    r"^\s*tone([0-4])\s*=\s*\{\s*([0-9.]+)\s*,\s*([0-9.]+)\s*,\s*([0-9.]+)\s*\}"
)
ENERGY_RE = re.compile(
    r"^\s*energy\s*=\s*\{\s*([0-9.]+)\s*,\s*([0-9.]+)\s*,\s*([0-9.]+)\s*\}"
)


def rgb_from_floats(r, g, b):
    return tuple(max(0, min(255, round(float(v) * 255))) for v in (r, g, b))


def hex_from_rgb(rgb):
    return "#{:02X}{:02X}{:02X}".format(*rgb)


def load_fonts():
    candidates = [
        "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
        "/usr/share/fonts/truetype/liberation2/LiberationSans-Regular.ttf",
    ]
    bold_candidates = [
        "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
        "/usr/share/fonts/truetype/liberation2/LiberationSans-Bold.ttf",
    ]

    def first_font(paths, size):
        for path in paths:
            if Path(path).exists():
                return ImageFont.truetype(path, size=size)
        return ImageFont.load_default()

    return {
        "title": first_font(bold_candidates, 34),
        "group": first_font(bold_candidates, 24),
        "name": first_font(bold_candidates, 20),
        "text": first_font(candidates, 16),
        "small": first_font(candidates, 14),
    }


def parse_palettes():
    groups = []
    current_group = None
    current_palette = None
    in_tone_palettes = False

    for raw_line in THEME_CORE.read_text().splitlines():
        line = raw_line.rstrip()

        if line.strip() == "local tone_palettes = {":
            in_tone_palettes = True
            continue

        if in_tone_palettes and line == "}":
            break

        if not in_tone_palettes:
            continue

        group_match = GROUP_RE.match(line)
        if group_match:
            group_name = group_match.group(1)
            current_group = {"name": group_name, "palettes": []}
            groups.append(current_group)
            current_palette = None
            continue

        if current_group is None:
            continue

        palette_match = PALETTE_RE.match(line)
        if palette_match:
            name = palette_match.group(1)
            current_palette = {"name": name, "tones": {}}
            current_group["palettes"].append(current_palette)
            continue

        tone_match = TONE_RE.match(line)
        if current_palette and tone_match:
            idx, r, g, b = tone_match.groups()
            current_palette["tones"][f"tone{idx}"] = rgb_from_floats(r, g, b)
            continue

        energy_match = ENERGY_RE.match(line)
        if current_palette and energy_match:
            r, g, b = energy_match.groups()
            current_palette["tones"]["energy"] = rgb_from_floats(r, g, b)
            continue

        if current_palette and line.strip() == "},":
            current_palette = None

    return groups


def draw_header(draw, fonts, page_num):
    draw.text((MARGIN_X, MARGIN_Y), "LCARS Palette Reference", font=fonts["title"], fill=TEXT_COLOR)
    draw.text(
        (PAGE_W - MARGIN_X - 220, MARGIN_Y + 10),
        f"Page {page_num}",
        font=fonts["text"],
        fill=SUBTLE,
    )
    y = MARGIN_Y + HEADER_H
    draw.line((MARGIN_X, y, PAGE_W - MARGIN_X, y), fill=RULE, width=2)
    return y + 24


def draw_group_header(draw, fonts, y, name):
    draw.text((MARGIN_X, y), name, font=fonts["group"], fill=TEXT_COLOR)
    y += 34
    draw.line((MARGIN_X, y, PAGE_W - MARGIN_X, y), fill=RULE, width=1)
    return y + 14


def draw_palette_row(draw, fonts, y, palette):
    draw.text((MARGIN_X, y + 6), palette["name"], font=fonts["name"], fill=TEXT_COLOR)
    x = MARGIN_X + 270
    for tone_name in [f"tone{idx}" for idx in range(5)] + ["energy"]:
        rgb = palette["tones"][tone_name]
        hex_code = hex_from_rgb(rgb)
        draw.rounded_rectangle(
            (x, y, x + SWATCH_W, y + SWATCH_H),
            radius=10,
            fill=rgb,
            outline=(70, 70, 70),
            width=1,
        )
        draw.text((x, y + SWATCH_H + 10), tone_name, font=fonts["small"], fill=SUBTLE)
        draw.text((x, y + SWATCH_H + 30), hex_code, font=fonts["text"], fill=TEXT_COLOR)
        x += SWATCH_W + SWATCH_GAP
    return y + ROW_H


def build_pages(groups):
    fonts = load_fonts()
    pages = []
    page = Image.new("RGB", (PAGE_W, PAGE_H), BG)
    draw = ImageDraw.Draw(page)
    page_num = 1
    y = draw_header(draw, fonts, page_num)

    for group in groups:
        needed = GROUP_H + (ROW_H * len(group["palettes"]))
        if y + needed > PAGE_H - MARGIN_Y and y > MARGIN_Y + HEADER_H + 24:
            pages.append(page)
            page_num += 1
            page = Image.new("RGB", (PAGE_W, PAGE_H), BG)
            draw = ImageDraw.Draw(page)
            y = draw_header(draw, fonts, page_num)

        y = draw_group_header(draw, fonts, y, group["name"])

        for palette in group["palettes"]:
            if y + ROW_H > PAGE_H - MARGIN_Y:
                pages.append(page)
                page_num += 1
                page = Image.new("RGB", (PAGE_W, PAGE_H), BG)
                draw = ImageDraw.Draw(page)
                y = draw_header(draw, fonts, page_num)
                y = draw_group_header(draw, fonts, y, group["name"] + " (cont.)")

            y = draw_palette_row(draw, fonts, y, palette)

        y += 12

    pages.append(page)
    return pages


def main():
    groups = parse_palettes()
    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    pages = build_pages(groups)
    first, rest = pages[0], pages[1:]
    first.save(OUTPUT, "PDF", resolution=150.0, save_all=True, append_images=rest)
    print(OUTPUT)


if __name__ == "__main__":
    main()
