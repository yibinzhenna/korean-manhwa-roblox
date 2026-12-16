#!/usr/bin/env python3
"""Normalize a generated sprite to an opaque-pixel, transparent 128px master."""

import argparse
from pathlib import Path

from PIL import Image


def export(source: Path, destination: Path) -> None:
    # Evolved sources (including palette-ready intermediates) must never replace
    # the base idle sprites when re-exported into the same character directory.
    output_name = "evolved" if source.stem.startswith("evolved-") else "idle"
    image = Image.open(source).convert("RGBA")
    # Generated alpha has faint fringe pixels; never bake them into game art.
    alpha = image.getchannel("A").point(lambda value: 255 if value >= 200 else 0)
    bounds = alpha.getbbox()
    if bounds is None:
        raise ValueError("Source has no visible sprite")
    image.putalpha(alpha)
    image = image.crop(bounds)
    # No subpixel filtering. Leave 10px above the head and a 10px foot margin.
    scale = min(108 / image.height, 108 / image.width)
    size = tuple(max(1, round(value * scale)) for value in image.size)
    image = image.resize(size, Image.Resampling.NEAREST)
    alpha = image.getchannel("A")
    # Restrained 16-bit-style material ramps; no noise dithering.
    colors = image.convert("RGB").quantize(colors=32, dither=Image.Dither.NONE)
    image = colors.convert("RGBA")
    image.putalpha(alpha)
    canvas = Image.new("RGBA", (128, 128))
    # Binary mask keeps hidden RGB zero in every transparent pixel.
    canvas.paste(image, ((128 - image.width) // 2, 118 - image.height), alpha)
    canvas.save(destination / f"{output_name}.png", optimize=True)
    canvas.resize((512, 512), Image.Resampling.NEAREST).save(
        destination / f"{output_name}@4x.png", optimize=True
    )


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("destination", type=Path, help="Existing character directory")
    args = parser.parse_args()
    if not args.destination.is_dir():
        parser.error("destination must be an existing directory")
    export(args.source, args.destination)
