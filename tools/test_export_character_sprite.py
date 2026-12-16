"""Regression checks for exporting base and evolved sprites together."""

import shutil
import tempfile
import unittest
from pathlib import Path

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

            export(CHARACTER / "source" / source_name, destination)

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


if __name__ == "__main__":
    unittest.main()
