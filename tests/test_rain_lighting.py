"""Дождь на скорости и освещение мира: струи реагируют на скорость,
кровь гаснет в темноте, самоcветящиеся слои не тронуты."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]


def read(rel: str) -> str:
    return (ROOT / rel).read_text(encoding="utf-8")


class RainSpeedTest(unittest.TestCase):
    def test_rain_streak_shader_aligns_to_relative_direction(self):
        shader = read("shaders/rain_streak.gdshader")
        self.assertIn("uniform vec3 rain_dir", shader)
        self.assertIn("uniform float stretch", shader)
        self.assertIn("MODELVIEW_MATRIX = mat4(", shader)
        # Дождь остаётся PS1-плоским (не читает свет) — как и было.
        self.assertIn("render_mode unshaded", shader)
        fragment = shader.split("void fragment()")[1]
        self.assertNotIn("return", fragment, "из fragment() нельзя делать return")

    def test_rain_drops_smears_with_speed(self):
        shader = read("shaders/rain_drops.gdshader")
        self.assertIn("uniform float speed", shader)
        self.assertIn("vec2 fall_dir = normalize(vec2(0.55 * speed, 1.0));", shader)
        self.assertIn("speed * 2.0", shader, "фазы капель должны ускоряться на ходу")
        # При speed = 0 поведение прежнее: шлейф считается по осям потока.
        self.assertIn("float along = dot(to_drop, fall_dir);", shader)
        self.assertIn("float across = dot(to_drop, side_dir);", shader)

    def test_precipitation_uses_streak_shader_for_rain(self):
        code = read("scripts/effects/rally_precipitation_effect.gd")
        self.assertIn('preload("res://shaders/rain_streak.gdshader")', code)
        self.assertIn("if kind == Kind.RAIN:", code)
        self.assertIn("streak.shader = RainStreakShader", code)
        # Снег не должен получить дождевой шейдер.
        self.assertIn("var mat := quad.material as StandardMaterial3D", code)

    def test_stage_drives_rain_and_lens_every_frame(self):
        stage = read("scripts/rally_stage.gd")
        self.assertIn("_update_rain_streak(car.linear_velocity)", stage)
        self.assertIn("_update_rain_lens(speed)", stage)
        self.assertIn('_rain_lens_rect.name = "RainRect"', stage)
        # Слой строго под speed_fx: фильтр пикселизует капли, а не наоборот.
        self.assertIn("hud.move_child(_rain_lens_rect, speed_rect.get_index())", stage)
        self.assertIn("RainLensShader", stage)
        self.assertIn(
            "weather.precipitation != WeatherType.Precipitation.RAIN",
            stage,
            "мировая струя обновляется только для дождя",
        )


class NightGlowTest(unittest.TestCase):
    """Мировые шейдеры реагируют на свет; горят только по праву."""

    def test_blood_puddle_is_lit(self):
        self.assertNotIn(
            "render_mode unshaded",
            read("shaders/blood_puddle.gdshader"),
            "лужа крови не должна светиться в темноте",
        )

    def test_car_blood_has_no_emission(self):
        self.assertNotIn(
            "EMISSION =",
            read("shaders/car_blood.gdshader"),
            "кровь на кузове не должна светиться в темноте",
        )

    def test_windshield_blood_is_lit_and_side_independent(self):
        code = read("scripts/effects/rally_blood_fx.gd")
        self.assertNotIn(
            "cull_disabled, unshaded",
            code,
            "кровь на стекле не должна светиться в темноте",
        )
        # Обе стороны стекла (погоня и кабина) видят заднюю грань квада:
        # без нормали «в лоб» камере кровь погасла бы днём.
        self.assertIn("NORMAL = vec3(0.0, 0.0, 1.0);", code)

    def test_tire_marks_are_lit(self):
        self.assertNotIn(
            "render_mode unshaded",
            read("shaders/tire_marks.gdshader"),
            "следы шин должны вести себя как часть дороги",
        )

    def test_banners_still_glow(self):
        # Спонсорские баннеры горят в темноте — заказчик подтвердил.
        self.assertIn("render_mode unshaded", read("shaders/sponsor_banner.gdshader"))

    def test_intentional_glow_layers_untouched(self):
        # Огонь, вспышка и призрак — самоcветящиеся по замыслу.
        for rel in (
            "shaders/exhaust_flame.gdshader",
            "shaders/impact_ring.gdshader",
            "shaders/ghost_car.gdshader",
        ):
            self.assertIn("unshaded", read(rel), rel)


if __name__ == "__main__":
    unittest.main()
