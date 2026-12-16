"""Regression checks for exporting base and evolved sprites together."""

import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import export_evolved_sprites
from export_character_sprite import export


CHARACTER = Path(__file__).resolve().parents[1] / "art/characters/char_0600"


class CharacterSpriteExportTest(unittest.TestCase):
    def check_export(self, source_name: str, output_name: str, preserved: str) -> None:
        with tempfile.TemporaryDirectory() as directory:
            destination = Path(directory)
            for suffix in (".png", "@4x.png"):
                shutil.copyfile(
                    CHARACTER / f"{preserved}{suffix}",
                    destination / f"{preserved}{suffix}",
                )

            export(
                CHARACTER / "source" / source_name,
                destination,
                output_name=output_name,
            )

            for name in (output_name, preserved):
                for suffix in (".png", "@4x.png"):
                    self.assertEqual(
                        (destination / f"{name}{suffix}").read_bytes(),
                        (CHARACTER / f"{name}{suffix}").read_bytes(),
                        f"{name}{suffix} changed or exported to the wrong filename",
                    )

    def test_base_export_matches_assets_without_changing_evolved(self) -> None:
        self.check_export("generated.png", "idle", "evolved")

    def test_evolved_export_matches_assets_without_changing_base(self) -> None:
        self.check_export("evolved-generated.png", "evolved", "idle")

    def test_cli_exports_both_forms_without_overwrite(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            destination = Path(directory)
            for source_name in ("generated.png", "evolved-generated.png"):
                subprocess.run(
                    [
                        sys.executable,
                        "-B",
                        str(Path(__file__).with_name("export_character_sprite.py")),
                        str(CHARACTER / "source" / source_name),
                        str(destination),
                    ],
                    check=True,
                )
            for name in ("idle", "evolved"):
                for suffix in (".png", "@4x.png"):
                    self.assertEqual(
                        (destination / f"{name}{suffix}").read_bytes(),
                        (CHARACTER / f"{name}{suffix}").read_bytes(),
                    )

    def test_batch_wrapper_preserves_both_forms(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            character = root / "art/characters/char_0600"
            shutil.copytree(CHARACTER, character)
            with patch.object(export_evolved_sprites, "ROOT", root), patch.object(
                export_evolved_sprites, "ACCENTS", {"char_0600": None}
            ):
                export_evolved_sprites.main()
            for name in ("idle", "evolved"):
                for suffix in (".png", "@4x.png"):
                    self.assertEqual(
                        (character / f"{name}{suffix}").read_bytes(),
                        (CHARACTER / f"{name}{suffix}").read_bytes(),
                    )


if __name__ == "__main__":
    unittest.main()
