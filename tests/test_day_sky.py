"""Дневное небо на всех картах: шейдер sky_day_sunset подхватывается даже
там, где встроенные settings сцены собраны без day_sky_material."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]


def read(rel: str) -> str:
    return (ROOT / rel).read_text(encoding="utf-8")


class DaySkyEverywhereTest(unittest.TestCase):
    def test_shared_material_file_points_to_sky_shader(self):
        tres = read("data/stage/day_sky_material.tres")
        self.assertIn('type="ShaderMaterial"', tres)
        self.assertIn("sky_day_sunset.gdshader", tres)
        # Экран дизерит speed_fx — небо не должен дitherить второй раз.
        self.assertIn("shader_parameter/dither_strength = 0.0", tres)

    def test_default_settings_use_shared_material(self):
        tres = read("data/stage/default_stage_settings.tres")
        self.assertIn('day_sky_material = ExtResource("sky_mat")', tres)
        self.assertNotIn(
            "ShaderMaterial_skyday",
            tres,
            "материал неба живёт в общем файле, а не дублируется подменой",
        )

    def test_stage_falls_back_when_scene_settings_predate_field(self):
        stage = read("scripts/rally_stage.gd")
        self.assertIn(
            'const DAY_SKY_MATERIAL_PATH := "res://data/stage/day_sky_material.tres"',
            stage,
        )
        self.assertIn(
            "_day_sky_default = load(DAY_SKY_MATERIAL_PATH) as ShaderMaterial",
            stage,
            "сцены со встроенными настройками обязаны получить шейдерное небо",
        )
        # Фолбэк срабатывает только при пустом поле — ручной материал главнее.
        self.assertIn(
            "var source: ShaderMaterial = cfg.day_sky_material\n\tif source == null:",
            stage,
        )

    def test_weather_pushes_colors_and_clouds(self):
        stage = read("scripts/rally_stage.gd")
        self.assertIn('mat.set_shader_parameter("day_top_color", sky_top)', stage)
        self.assertIn('mat.set_shader_parameter("day_horizon_color", sky_horizon)', stage)
        self.assertIn('mat.set_shader_parameter("ground_color", ground)', stage)
        self.assertIn('mat.set_shader_parameter("cloud_amount", clouds)', stage)
        # Осадки не дают небу остаться «ясным».
        self.assertIn("clouds = maxf(clouds, 0.85)", stage)

    def test_duplicate_is_cached_for_route_weather(self):
        stage = read("scripts/rally_stage.gd")
        self.assertIn(
            "if _day_sky_mat == null or _day_sky_mat_source != source:",
            stage,
            "route-погода зовёт _configure_world() раз в секунду — без кэша "
            "каждый тик плодил бы новый ShaderMaterial",
        )


if __name__ == "__main__":
    unittest.main()
