"""Guard Godot text resources against accidentally committed merge markers."""
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]
GODOT_SUFFIXES = {".gd", ".gdshader", ".tres", ".tscn", ".godot"}
CONFLICT_MARKER = re.compile(r"^(?:<<<<<<<(?:\s|$)|=======$|>>>>>>>(?:\s|$))", re.MULTILINE)


class ResourceIntegrityTest(unittest.TestCase):
    def test_no_merge_markers_in_godot_files(self):
        bad = []
        for path in ROOT.rglob("*"):
            if not path.is_file() or path.suffix not in GODOT_SUFFIXES:
                continue
            if any(part in {".git", ".godot", "export"} for part in path.relative_to(ROOT).parts):
                continue
            match = CONFLICT_MARKER.search(path.read_text(encoding="utf-8"))
            if match:
                bad.append(str(path.relative_to(ROOT)))
        self.assertEqual(bad, [], "Unresolved merge markers in Godot files")

    def test_scenery_separates_main_grass_from_the_dense_forest_pass(self):
        default = (ROOT / "data/stage/default_scenery.tres").read_text(encoding="utf-8")
        dense = (ROOT / "data/stage/dense_forest_scenery.tres").read_text(encoding="utf-8")
        assignments = {
            name: re.findall(rf"^{name}\s*=\s*(.+)$", default, re.MULTILINE)
            for name in ("ground_cover_density", "grass_density", "extra_grass_density")
        }
        self.assertEqual(assignments["ground_cover_density"], ["2.5"])
        self.assertEqual(assignments["grass_density"], ["4.0"])
        self.assertEqual(assignments["extra_grass_density"], ["0.0"])
        self.assertRegex(dense, r"(?m)^extra_grass_density = 1\.2$")
        self.assertIn('extra_grass_prop_ids = Array[String](["grass", "grass2", "grass3"])', dense)


if __name__ == "__main__":
    unittest.main()
