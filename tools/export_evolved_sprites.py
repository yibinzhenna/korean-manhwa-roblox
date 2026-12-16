#!/usr/bin/env python3
"""Export evolved-form sprites with the unchanged character sprite exporter.

Raw generations stay verbatim in source/evolved-generated.png. Where a form's
signature accent is small (a glowing blade, glowing eyes), a fixed palette is
built first so the exporter's 32-color median cut cannot drop it; that
palette-ready source is saved beside the raw one. Output is
evolved.png (128px master) and evolved@4x.png in the base character directory.
"""

import colorsys
import shutil
import tempfile
from pathlib import Path

from PIL import Image

from export_character_sprite import export

ROOT = Path(__file__).resolve().parents[1]


def _blade_steel(r: int, g: int, b: int) -> bool:
    return b > r + 10


def _gold_glow(r: int, g: int, b: int) -> bool:
    hue, saturation, value = colorsys.rgb_to_hsv(r / 255, g / 255, b / 255)
    return saturation > 0.6 and value > 0.7 and 0.08 < hue < 0.18


# art id -> (accent pixel test, palette slots reserved for the accent)
ACCENTS = {
    "char_0002": None,
    "char_0003": (_blade_steel, 5),
    "char_0201": (_gold_glow, 4),
}


def _median_cut(pixels: list[tuple[int, int, int]], count: int) -> list[int]:
    strip = Image.new("RGB", (len(pixels), 1))
    strip.putdata(pixels)
    quantized = strip.quantize(colors=count, dither=Image.Dither.NONE)
    used = sorted({index for index in quantized.get_flattened_data()})
    palette = quantized.getpalette()
    return [channel for index in used for channel in palette[index * 3 : index * 3 + 3]]


def prepare(source: Path, accent, slots: int) -> Path:
    image = Image.open(source).convert("RGBA")
    alpha = image.getchannel("A").point(lambda value: 255 if value >= 200 else 0)
    rgb = image.convert("RGB")
    opaque = [
        pixel
        for pixel, mask in zip(rgb.get_flattened_data(), alpha.get_flattened_data())
        if mask
    ]
    accents = [pixel for pixel in opaque if accent(*pixel)]
    rest = [pixel for pixel in opaque if not accent(*pixel)]
    colors = _median_cut(rest, 32 - slots) + _median_cut(accents, slots)
    # Pad with the first color, not new shades: at most 32 distinct colors.
    colors.extend(colors[:3] * (256 - len(colors) // 3))
    palette = Image.new("P", (1, 1))
    palette.putpalette(colors)
    prepared = rgb.quantize(palette=palette, dither=Image.Dither.NONE).convert("RGBA")
    clean = Image.new("RGBA", prepared.size)
    clean.paste(prepared, (0, 0), alpha)
    destination = source.with_name("evolved-palette-ready.png")
    clean.save(destination, optimize=True)
    return destination


def main() -> None:
    for art_id, accent in ACCENTS.items():
        directory = ROOT / "art" / "characters" / art_id
        source = directory / "source" / "evolved-generated.png"
        if accent is not None:
            source = prepare(source, *accent)
        with tempfile.TemporaryDirectory() as scratch:
            export(source, Path(scratch))
            shutil.copyfile(Path(scratch) / "idle.png", directory / "evolved.png")
            shutil.copyfile(Path(scratch) / "idle@4x.png", directory / "evolved@4x.png")


if __name__ == "__main__":
    main()
