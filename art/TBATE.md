# The Beginning After the End

Art-only launch sprites following the approved Gun Park rendering from PR #197.
These neutral IDs are not live hero IDs or save keys. Display names remain editable.

| Art ID | Display name | Appearance |
| --- | --- | --- |
| `char_0500` | Arthur Leywin | Auburn hair, azure eyes, black/gold Disciplinary Committee uniform, sword guard |
| `char_0501` | Tessia Eralith | Broad gunmetal hair masses, teal eyes, pointed ears, ivory/blue/gold Xyrus uniform, bent right-leading casting guard |

Each character directory contains a transparent 128×128 `idle.png`, exact
512×512 nearest-neighbor `idle@4x.png`, metadata with online image provenance,
the untouched generation in `source/generated.png`, and an export-ready source
in `source/palette-ready.png`. Only these two characters are included.

## Rebuild

From the repository root, using Python 3 with Pillow:

```sh
python tools/prepare_tbate_sprite_sources.py
python tools/export_character_sprite.py art/characters/char_0500/source/palette-ready.png art/characters/char_0500
python tools/export_character_sprite.py art/characters/char_0501/source/palette-ready.png art/characters/char_0501
```

The fixed artistic 30-color source palettes keep small eye, gold and metal
accents that median-cut otherwise turns into gray/brown. Raw generations remain
unchanged; source preparation uses no dithering and binary alpha. Tessia's
redraw simplifies the hair and trim into broad clusters and plants both bent
legs in a three-quarter right-facing casting guard. Its native finishing gives
the head 45 of 108 figure rows (41.7%), keeps one connected silhouette, and
restores a near-black pixel contour. Arthur's already-passing guard is retained.
The shared exporter is unchanged: alpha threshold 200, 108px figure fit, feet at row 117,
at most 32 opaque colors, no hidden transparent RGB, and exact 4× scaling.

No text is painted in either sprite. No Roblox asset upload, runtime UI,
playable roster mapping or save data changes are included. Character review is
pending separately from the already approved style.
