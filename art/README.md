# Character sprite approval sample

**Style is proposed, not locked.** Only Gun Park from Lookism has been drawn.
Do not generate the remaining roster until yibin approves this sample.

## Files and identity

- `characters/char_0001/idle.png`: 128×128 RGBA pixel master.
- `characters/char_0001/idle@4x.png`: 512×512 nearest-neighbor upload candidate.
- `characters/char_0001/source/generated.png`: unprocessed image-generation source.
- `characters/char_0001/metadata.json`: editable display name, references and export settings.

`char_0001` is a neutral **art identifier only**, coordinated with Product Engineer
through Game Art Bot. It is not a live hero or save ID. Changing `displayName`
must not rename the directory or identifier. No Roblox asset has been uploaded,
no runtime mappings have changed, and no playable roster entry is implied.

## Proposed style contract

The visual target is yibin's eight-character chibi reference sheet, not the
existing 40×48 code-authored fallback sprites.

| Property | Target |
| --- | --- |
| Canvas | 128×128 native; 512×512 export at exactly 4× |
| Figure | 108px tall; centered; shoes finish at row 117 |
| Proportions | Approximately 2.5 heads tall, large head and compact limbs |
| Pose | Three-quarter combat idle, facing right, full silhouette visible |
| Outline | Dark charcoal/near-black, stepped 1–2px native contour |
| Palette | At most 32 opaque colors, 3–4 shade clusters per material |
| Lighting | Upper-left highlights, cool restrained clothing shadows |
| Pixel edges | No antialiasing, gradients, dithering or fractional scaling |
| Background | True transparent alpha, no baked checkerboard, aura or shadow |
| Text | None in this sample; any future lettering must be English |

Gun Park's identifying features are slicked-back black hair, black rectangular
sunglasses, a white tailored suit over a black shirt, and black shoes. His empty
fists are raised in a compact guard. Character references inform appearance;
the supplied lineup alone determines the chibi pixel style.

## Repeatable export

Use Python 3 with Pillow (verified with Pillow 12.3.0):

```sh
python tools/export_character_sprite.py \
  art/characters/char_0001/source/generated.png \
  art/characters/char_0001
```

CLI source filenames select the output form: `generated.png` writes `idle.png` and
`idle@4x.png`; sources beginning with `evolved-` write `evolved.png` and
`evolved@4x.png`. This also covers processed sources such as
`evolved-palette-ready.png`. Keep this prefix when preparing an evolved source.
For example, re-export Yu's evolved form without replacing his base sprite:

```sh
python tools/export_character_sprite.py \
  art/characters/char_0600/source/evolved-generated.png \
  art/characters/char_0600
```

Python callers keep the existing `idle` filenames by default (used by batch
export scratch directories); pass `output_name="evolved"` to export that form
directly from Python.

The exporter thresholds source alpha at 200/255 to remove faint generated
fringes, crops to the silhouette, fits it within 108×108, resamples with nearest
neighbor, quantizes to 32 colors without dithering, and anchors the feet on the
shared baseline. Transparent pixels have zero RGB. Source generation is not
deterministic; export from the committed source is deterministic.

Before accepting any future sprite, inspect likeness and silhouette next to
the supplied lineup, then check binary alpha, clear borders, color count,
baseline and exact nearest-neighbor scaling. Technical checks do not establish
style approval; that remains yibin's decision.
