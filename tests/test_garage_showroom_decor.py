"""Обстановка 3D-бокса гаража: текстуры отдельными файлами, витрина цела."""
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]
SHOWROOM = ROOT / "scenes/garage_showroom.tscn"


class GarageShowroomDecorTest(unittest.TestCase):
    def setUp(self):
        self.scene = SHOWROOM.read_text(encoding="utf-8")

    def test_materials_and_textures_are_separate_files(self):
        materials = re.findall(r'path="res://(materials/garage/[^"]+\.tres)"', self.scene)
        self.assertGreaterEqual(len(materials), 12, "сцена берёт материалы из materials/garage/")
        for rel in materials:
            material = (ROOT / rel).read_text(encoding="utf-8")
            textures = re.findall(r'path="res://(textures/garage/[^"]+\.png)"', material)
            self.assertTrue(textures, rel + ": материал без текстуры")
            for tex in textures:
                self.assertTrue((ROOT / tex).is_file(), tex)
                self.assertTrue((ROOT / (tex + ".import")).is_file(), tex + ".import")

    def test_showroom_nodes_used_by_garage_menu_survive(self):
        for name in ("Turntable", "PreviewModel", "Camera", "CanvasQuad", "CanvasViewport",
                     "CanvasUI", "CanvasPreview", "NameLabel", "StatsLabel", "Platform"):
            self.assertRegex(self.scene, r'\[node name="%s"' % name)
        # Полотно с картой стоит на прежнем месте: на него смотрит камера трассы.
        self.assertIn("-6.9339156, 3.3790011, -1.5641193", self.scene)
        self.assertIn('path="res://scenes/props/table.tscn"', self.scene)

    def test_homely_not_pro(self):
        self.assertIn('[node name="Cozy"', self.scene)
        for prop in ("WallRug", "Sofa", "Cat", "Window", "Fridge", "GarlandBack", "Pegboard", "TableDecor"):
            self.assertRegex(self.scene, r'\[node name="%s"' % prop)
        # Разметка бокса и спонсорский щит — антураж профи-гаража, их нет.
        self.assertNotIn("BayLine", self.scene)
        self.assertNotIn("sponsor_banner", self.scene)
        self.assertNotIn("forest2_stage_plan.png", self.scene, "перфопанель — своя текстура")


if __name__ == "__main__":
    unittest.main()
