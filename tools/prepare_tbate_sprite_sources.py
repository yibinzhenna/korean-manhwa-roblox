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


def finish_casting_guard(image: Image.Image) -> Image.Image:
    """Resolve Tessia's native proportions, connected mask and dark contour."""
    image = image.crop(image.getchannel("A").getbbox())
    scale = min(108 / image.width, 108 / image.height)
    image = image.resize(
        tuple(max(1, round(value * scale)) for value in image.size),
        Image.Resampling.NEAREST,
    )
    canvas = Image.new("RGBA", (128, 128))
    canvas.paste(image, ((128 - image.width) // 2, 118 - image.height))

    # The redraw's jaw ends at row 49. Give the head 45/108 rows (41.7%),
    # matching Gun Park, and shorten the bent lower body without interpolation.
    upper = canvas.crop((0, 10, 128, 50)).resize((128, 45), Image.Resampling.NEAREST)
    lower = canvas.crop((0, 50, 128, 118)).resize((128, 63), Image.Resampling.NEAREST)
    canvas = Image.new("RGBA", (128, 128))
    canvas.paste(upper, (0, 10))
    canvas.paste(lower, (0, 55))

    pixels = canvas.load()
    remaining = {
        (x, y) for y in range(128) for x in range(128) if pixels[x, y][3]
    }
    components = []
    while remaining:
        start = min(remaining)
        remaining.remove(start)
        component, queue = {start}, [start]
        while queue:
            x, y = queue.pop()
            for dx in (-1, 0, 1):
                for dy in (-1, 0, 1):
                    neighbor = (x + dx, y + dy)
                    if neighbor in remaining:
                        remaining.remove(neighbor)
                        component.add(neighbor)
                        queue.append(neighbor)
        components.append(component)
    silhouette = max(components, key=len)
    for y in range(128):
        for x in range(128):
            if (x, y) not in silhouette:
                pixels[x, y] = (0, 0, 0, 0)
            elif any(
                neighbor not in silhouette
                for neighbor in ((x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1))
            ):
                pixels[x, y] = (28, 27, 36, 255)
    return canvas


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
    if art_id == "char_0501":
        clean = finish_casting_guard(clean)
    clean.save(directory / "palette-ready.png", optimize=True)


if __name__ == "__main__":
    for art_id, colors in PALETTES.items():
        prepare(art_id, colors)
