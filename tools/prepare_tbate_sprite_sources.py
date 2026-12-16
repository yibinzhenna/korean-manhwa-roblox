#!/usr/bin/env python3
"""Keep TBATE's small eye/metal accents before the unchanged sprite exporter.

The generated sources are preserved verbatim. Fixed artistic palettes avoid
median-cut spending the color budget on near-identical charcoal shades.
Run from any directory, then pass source/palette-ready.png to the exporter.
"""

from pathlib import Path

from PIL import Image


ROOT = Path(__file__).resolve().parents[1]
PALETTES = {
    "char_0500": [
        "000000", "161215", "252128", "37323b", "4a434e",
        "3e1611", "622317", "873320", "a8462a", "c25e3a", "db794d",
        "b07e71", "d9a58b", "f4cdaa", "ffe6c9", "fff3da",
        "102f4b", "1d6390", "409bce", "94d9ed",
        "7a5629", "b88c3f", "e1b656", "ffda87",
        "442d23", "684730",
        "737789", "a6aabc", "d6dde7", "f6f9fa",
    ],
    "char_0501": [
        "000000", "1c1b24", "38323e",
        "54515c", "76717c", "96919b", "b7b3bb", "d4d2d7", "ecebef",
        "b48079", "dfa991", "f8cfb0", "ffe7ce",
        "123f3e", "247e70", "4bb69c", "a6e8c5",
        "7b7a88", "b4b0bb", "dcd7dd", "fff7ec",
        "7b572d", "af8441", "dbb35d", "ffe09b",
        "192e3e", "25465c", "36617a", "527f96", "79a0b0",
    ],
}


def prepare(art_id: str, colors: list[str]) -> None:
    directory = ROOT / "art" / "characters" / art_id / "source"
    image = Image.open(directory / "generated.png").convert("RGBA")
    alpha = image.getchannel("A").point(lambda value: 255 if value >= 200 else 0)
    palette = Image.new("P", (1, 1))
    rgb = [tuple(bytes.fromhex(color)) for color in colors]
    # Pad with the first color, not new shades: at most 32 distinct colors.
    rgb.extend([rgb[0]] * (256 - len(rgb)))
    palette.putpalette([channel for color in rgb for channel in color])
    prepared = image.convert("RGB").quantize(
        palette=palette, dither=Image.Dither.NONE
    ).convert("RGBA")
    prepared.putalpha(alpha)
    clean = Image.new("RGBA", prepared.size)
    clean.paste(prepared, (0, 0), alpha)
    clean.save(directory / "palette-ready.png", optimize=True)


if __name__ == "__main__":
    for art_id, colors in PALETTES.items():
        prepare(art_id, colors)
