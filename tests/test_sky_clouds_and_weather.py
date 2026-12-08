"""Небо перестало быть плоским куполом.

Облака живут слоями на РЕАЛЬНОЙ высоте: луч взгляда пересекает горизонтальную
плоскость, поэтому у горизонта они сгущаются и сплющиваются перспективой, а
ветер уводит их вместе с миром. Погода меняет не только «сколько неба
закрыто», но и форму облаков (пелена ↔ кучевые), высоту, ветер и дымку
горизонта — она же прячет край карты на небольших трассах.
"""
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]

FLOAT_UNIFORMS = (
    "cloud_amount",
    "cloud_type",
    "cloud_sharpness",
    "cloud_cell_size",
    "cloud_base_height",
    "cloud_wind_angle",
    "cloud_wind_speed",
    "cloud_high_amount",
    "cloud_high_height",
    "cloud_high_speed",
    "cirrus_amount",
    "cloud_quality",
    "cloud_detail",
    "cloud_scale",
    "haze_amount",
    "haze_height",
)

MATERIAL_PARAMS = FLOAT_UNIFORMS + ("haze_color",)

WEATHER_FIELDS = (
    "cloud_billow",
    "cloud_sharpness",
    "cloud_height_scale",
    "cloud_speed_scale",
    "wind_direction_deg",
    "high_clouds",
    "cirrus",
    "haze",
)


def read(rel: str) -> str:
    return (ROOT / rel).read_text(encoding="utf-8")


def weather_presets() -> dict:
    result = {}
    for path in sorted((ROOT / "data" / "weather").glob("*.tres")):
        text = path.read_text(encoding="utf-8")
        if "RallyWeatherConfig" not in text:
            continue
        values = {}
        for key in WEATHER_FIELDS + ("cloudiness",):
            match = re.search(rf"^{key} = (-?[0-9.]+)$", text, re.M)
            values[key] = float(match.group(1)) if match else None
        result[path.stem.replace("weather_", "")] = values
    return result


class SkyCloudLayersTest(unittest.TestCase):
    def test_clouds_project_onto_real_height_planes(self):
        shader = read("shaders/sky_day_sunset.gdshader")
        # Точка плоскости слоя: чем ниже луч, тем дальше точка — перспектива.
        self.assertIn(
            "vec2 cloud_plane_point(vec3 dir, float height_m, vec2 wind_dir, float speed) {",
            shader,
        )
        self.assertIn("dir.xz * (height_m / max(dir.y, 0.035))", shader)
        # Ветер и время двигают облака в МИРЕ, а не относительно камеры.
        self.assertIn("ground + wind_dir * (TIME * speed)", shader)
        # Старый «плоский» вариант шума по одному направлению не вернулся.
        self.assertNotIn("vec3 p = dir * frequency + wind;", shader)

    def test_three_layers_with_their_own_height_and_wind(self):
        shader = read("shaders/sky_day_sunset.gdshader")
        low = shader.split("// --- нижний слой")[1]
        self.assertIn("cloud_plane_point(", low)
        self.assertIn("cloud_wind_speed", low)
        high = shader.split("// --- верхняя пелена")[1].split("// --- перистые")[0]
        self.assertIn("cloud_high_height", high)
        self.assertIn("cloud_high_speed", high)
        cirrus = shader.split("// --- перистые")[1].split("// --- нижний слой")[0]
        self.assertIn("cloud_high_speed * 1.3", cirrus)
        # Перистые вытянуты по ветру, а не круглые, как остальные слои.
        self.assertIn("dot(cirrus_ground, wind_dir) * 0.22", cirrus)
        self.assertIn("dot(cirrus_ground, perp) * 1.35", cirrus)

    def test_cloud_shape_evolves_even_without_wind(self):
        shader = read("shaders/sky_day_sunset.gdshader")
        density = shader.split("float cloud_layer_density(")[1].split("float cloud_layer_mask(")[0]
        # Облако перетекает само в себя: форма не «застывшая картинка».
        self.assertIn("vec2 evolve = vec2(TIME * 0.02, -TIME * 0.012);", density)

    def test_wind_angle_is_converted_inside_the_shader(self):
        shader = read("shaders/sky_day_sunset.gdshader")
        # deg_to_rad() живёт в GDScript: в шейдере он валит компиляцию целиком.
        self.assertIn("float wind_rad = cloud_wind_angle * 0.017453292519943295;", shader)

    def test_weather_drives_shape_height_and_wind(self):
        shader = read("shaders/sky_day_sunset.gdshader")
        for name in FLOAT_UNIFORMS:
            self.assertRegex(
                shader,
                rf"uniform float {name}\s*:",
                f"в шейдере нет uniform {name}",
            )
        self.assertIn("uniform vec4 haze_color : source_color", shader)
        # Толщина слоя/самозатенение считается сдвигом выборки к солнцу:
        # именно это даёт объём вместо пятна.
        self.assertIn("cloud_layer_density(low_p + sun_offset, billow)", shader)
        self.assertIn("cloud_sharpness", shader)
        self.assertIn("cloud_type", shader)

    def test_horizon_haze_replaces_hard_ground_cut(self):
        shader = read("shaders/sky_day_sunset.gdshader")
        self.assertIn(
            "float haze_band = exp(-max(elevation, 0.0) / max(haze_height, 0.001));",
            shader,
        )
        below = shader.split("if (elevation < 0.0) {")[1].split("float luma")[0]
        self.assertIn("vec3 far_ground = mix(", below)
        self.assertIn("haze_tinted", below)
        self.assertIn("sky_color = mix(far_ground, sky_color, sink);", below)
        # Дальние облака тоже съедает дымка, иначе они «висят» над краем.
        self.assertIn("cloud_color = mix(cloud_color, haze_tinted, melt * 0.85);", shader)

    def test_cloud_shapes_are_domain_warped(self):
        shader = read("shaders/sky_day_sunset.gdshader")
        # Доменное искажение: без него форма облака повторяется через ячейку
        # шума, и на небе видна регулярная сетка.
        self.assertIn("vec2 warp = vec2(", shader)
        self.assertIn("q += warp * (0.55 + 0.85 * billow);", shader)

    def test_clouds_have_volume(self):
        shader = read("shaders/sky_day_sunset.gdshader")
        # Рост облака вверх: вторая выборка слоя на 22 % выше.
        self.assertIn("float cloud_layer_rise(vec2 p, float billow) {", shader)
        self.assertIn("return cloud_layer_density(p * 1.22, billow);", shader)
        low = shader.split("// --- нижний слой")[1].split("// Диск рисуется")[0]
        self.assertIn("rise_density = cloud_layer_rise(low_p, billow);", low)
        # Толщина задаёт свет: верх и кромка светлее, плотный низ темнее.
        self.assertIn("float thickness = clamp(", low)
        self.assertIn("(1.0 - thickness) * 0.55", low)
        # Серебристая кромка против солнца.
        self.assertIn("float lining = pow(clamp(1.0 - thickness, 0.0, 1.0), 2.0)", low)
        self.assertIn("cloud_color += cloud_lit * lining * 0.20;", low)

    def test_low_power_skips_the_extra_cloud_sample(self):
        shader = read("shaders/sky_day_sunset.gdshader")
        low = shader.split("// --- нижний слой")[1].split("// Диск рисуется")[0]
        self.assertIn("if (cloud_quality > 0.55) {", low)

    def test_layers_melt_into_haze_without_a_seam(self):
        shader = read("shaders/sky_day_sunset.gdshader")
        self.assertIn("float melt = clamp(", shader)
        # Верхняя пелена и перистые тают в том же тоне, что и кучевые.
        self.assertIn("high_color = mix(high_color, haze_tinted, melt);", shader)
        self.assertIn("vec3 cirrus_color = mix(cloud_lit * 0.92, haze_tinted, melt);", shader)
        # Нижний слой растворяется в дымке широкой полосой, а не обрывом.
        self.assertIn("mask *= smoothstep(0.002, mix(0.07, 0.18, coverage), elevation);", shader)

    def test_low_layer_yields_to_the_high_veil(self):
        shader = read("shaders/sky_day_sunset.gdshader")
        self.assertIn("float high_layer_mask = 0.0;", shader)
        self.assertIn("high_layer_mask = high_mask;", shader)
        low = shader.split("// --- нижний слой")[1].split("// Диск рисуется")[0]
        # Где пелена уже закрыла небо, кучевые не спорят с ней вторым слоем.
        self.assertIn("mask *= 1.0 - high_layer_mask * 0.45;", low)

    def test_sun_does_not_burn_through_clouds(self):
        shader = read("shaders/sky_day_sunset.gdshader")
        self.assertIn("float low_layer_mask = 0.0;", shader)
        # Диск рисуется после кучевых, но гаснет под ними: иначе солнце
        # висело бы плоской наклейкой поверх облака.
        self.assertIn("low_layer_mask = mask;", shader)
        self.assertIn("* (1.0 - low_layer_mask * 0.85);", shader)

    def test_sky_gradient_has_enough_steps(self):
        tres = read("data/stage/day_sky_material.tres")
        # 8 ступеней на канал давали на небе заметные полосы: гладкий градиент
        # читался «плоским». 12 — ещё ретро, но без лесенки.
        self.assertIn("shader_parameter/color_levels = 12.0", tres)

    def test_sun_hides_behind_overcast(self):
        shader = read("shaders/sky_day_sunset.gdshader")
        self.assertIn("float cloud_occlusion = 1.0 - clamp(cloud_amount, 0.0, 1.0) * 0.7;", shader)
        self.assertIn("sun_visibility * cloud_occlusion", shader)

    def test_shared_material_carries_new_fields(self):
        tres = read("data/stage/day_sky_material.tres")
        for name in MATERIAL_PARAMS:
            self.assertIn(
                f"shader_parameter/{name} = ",
                tres,
                f"в общем материале неба нет {name}",
            )
        # Старого поля больше нет: шейдер не знает cloud_speed.
        self.assertNotIn("shader_parameter/cloud_speed = ", tres)


class NightSkyTest(unittest.TestCase):
    """Ночное небо — не две заливки: у него тоже есть глубина."""

    def shader(self) -> str:
        return read("shaders/night_sky.gdshader")

    def test_horizon_has_a_glow_band(self):
        shader = self.shader()
        # Без мягкой полосы у земли небо читается плоской заливкой.
        self.assertIn("sky_color += sky_horizon_color.rgb * exp(-elevation / 0.11) * 0.16;", shader)

    def test_stars_vary_in_size_and_temperature(self):
        shader = self.shader()
        self.assertIn("float size = mix(0.02, 0.055, hash_2d(cell + 5.1));", shader)
        self.assertIn("vec3 star_tint = mix(vec3(1.0, 0.83, 0.68), vec3(0.74, 0.85, 1.0)", shader)

    def test_milky_way_band_gives_the_zenith_depth(self):
        shader = self.shader()
        self.assertIn("uniform float milky_way_strength", shader)
        self.assertIn("float band = 1.0 - smoothstep(0.02, 0.34, abs(dot(eye_dir,", shader)
        self.assertIn("sky_color = mix(sky_color, milky_way_color.rgb, milky_way * 0.35);", shader)

    def test_night_clouds_lie_on_a_plane_and_drift(self):
        shader = self.shader()
        self.assertIn("uniform float night_cloud_amount", shader)
        self.assertIn("vec2 plane = eye_dir.xz * (night_cloud_height / max(eye_dir.y, 0.06));", shader)
        self.assertIn("night_cloud_wind * (TIME * night_cloud_speed)", shader)
        # Кромку облака серебрит луна.
        self.assertIn("float moon_light = pow(max(dot(moon_dir, eye_dir), 0.0), 3.0);", shader)
        self.assertIn("vec3 cloud = night_cloud_color.rgb * (0.72 + 0.85 * moon_light);", shader)

    def test_stage_hands_weather_to_the_night_sky(self):
        stage = read("scripts/rally_stage.gd")
        self.assertIn('night_material.set_shader_parameter("night_cloud_amount", night_clouds)', stage)
        self.assertIn("night_clouds = clampf(0.10 + weather.cloudiness * 0.55, 0.0, 1.0)", stage)
        self.assertIn('night_material.set_shader_parameter("night_cloud_wind", night_wind)', stage)
        # «КАК НА ТРАССЕ» (weather == null) не должно падать: есть запасное
        # значение и без погоды.
        self.assertIn("var night_clouds: float = 0.22", stage)

    def test_moon_is_two_halos_and_hides_behind_clouds(self):
        shader = self.shader()
        # Без света в сцене normalize(LIGHT0_DIRECTION) — это NaN.
        self.assertIn(
            "vec3 moon_dir = LIGHT0_ENABLED ? normalize(LIGHT0_DIRECTION) : vec3(0.0, 1.0, 0.0);",
            shader,
        )
        self.assertNotIn("normalize(LIGHT0_DIRECTION)", shader.split("vec3 moon_dir")[1].split("\n", 1)[1])
        self.assertIn("float wide = pow(max(moon_dot, 0.0), 18.0) * 0.09;", shader)
        self.assertIn("float disc = smoothstep(0.99965, 0.99980, moon_dot);", shader)
        self.assertIn("(1.0 - cloud_dim * 0.85)", shader)


class WeatherCloudFieldsTest(unittest.TestCase):
    def test_config_declares_cloud_group(self):
        config = read("scripts/data/rally_weather_config.gd")
        self.assertIn('@export_group("Облака и дымка")', config)
        for name in WEATHER_FIELDS:
            self.assertRegex(
                config,
                rf"var {name}: float = ",
                f"в RallyWeatherConfig нет поля {name}",
            )

    def test_every_preset_sets_cloud_shape(self):
        presets = weather_presets()
        self.assertGreaterEqual(len(presets), 7)
        for name, values in presets.items():
            for key, value in values.items():
                self.assertIsNotNone(value, f"{name}: не задано {key}")

    def test_weather_conditions_look_different(self):
        presets = weather_presets()
        # Ясно: мало облаков, кучевые, воздух прозрачный.
        self.assertLess(presets["clear"]["cloudiness"], 0.3)
        self.assertGreater(presets["clear"]["cloud_billow"], 0.6)
        self.assertLess(presets["clear"]["haze"], 0.3)
        # Пасмурно: сплошной навес из пелены.
        self.assertGreater(presets["overcast"]["cloudiness"], 0.85)
        self.assertLess(presets["overcast"]["cloud_billow"], 0.3)
        # Туман: неба почти не видно, дымка максимальная.
        self.assertGreaterEqual(presets["fog"]["haze"], 0.95)
        self.assertLessEqual(presets["fog"]["high_clouds"], 0.1)
        # Гроза: рваные кучевые и самый быстрый ветер.
        self.assertGreater(presets["storm"]["cloud_billow"], 0.6)
        self.assertGreater(presets["storm"]["cloud_speed_scale"], presets["overcast"]["cloud_speed_scale"])
        self.assertGreaterEqual(presets["storm"]["cloudiness"], 0.99)
        # Ветер у погоды разный: облака не бегут одинаково в любой пресет.
        speeds = {name: values["cloud_speed_scale"] for name, values in presets.items()}
        self.assertGreater(len(set(speeds.values())), 3, "у погоды должен быть разный ветер")


class StageSkyWiringTest(unittest.TestCase):
    def stage(self) -> str:
        return read("scripts/rally_stage.gd")

    def test_stage_pushes_weather_to_sky_material(self):
        stage = self.stage()
        for name in (
            "cloud_amount",
            "cloud_type",
            "cloud_sharpness",
            "cloud_base_height",
            "cloud_wind_angle",
            "cloud_wind_speed",
            "cloud_high_amount",
            "cirrus_amount",
            "haze_amount",
            "haze_color",
            "cloud_quality",
        ):
            self.assertIn(
                f'mat.set_shader_parameter("{name}"',
                stage,
                f"этап не передаёт {name} в небо",
            )
        # Погода погоды не «сбрасывает» ручные значения материала: пишем в
        # закэшированный дубликат.
        self.assertIn("var mat := _day_sky_mat", stage)

    def test_cloud_height_is_not_multiplied_twice(self):
        stage = self.stage()
        # Высота читается из ИСХОДНОГО материала: дубликат уже хранит
        # результат прошлого тика, и множитель погоды накладывался бы на себя.
        self.assertIn(
            'var manual: Variant = _day_sky_mat_source.get_shader_parameter("cloud_base_height")',
            stage,
        )

    def test_haze_colour_matches_scene_fog(self):
        stage = self.stage()
        self.assertIn(
            "if not _configure_day_sky(sky, sky_top, sky_horizon, day_ground, fog_color, fog_density):",
            stage,
        )
        self.assertIn('mat.set_shader_parameter("haze_color", fog_color)', stage)
        self.assertIn("haze = clampf(haze + fog_density * 16.0, 0.0, 1.0)", stage)

    def test_low_power_drops_one_cloud_octave(self):
        for rel in ("scripts/rally_stage.gd", "scripts/arcade/arcade_stage.gd"):
            text = read(rel)
            self.assertIn(
                'mat.set_shader_parameter("cloud_quality", 0.4 if GameSettings.is_low_power_runtime() else 1.0)',
                text,
                f"{rel}: слабые устройства должны получать дешёвое небо",
            )

    def test_arcade_uses_the_same_day_sky(self):
        arcade = read("scripts/arcade/arcade_stage.gd")
        self.assertIn(
            'const DAY_SKY_MATERIAL_PATH := "res://data/stage/day_sky_material.tres"',
            arcade,
        )
        self.assertIn("func _configure_day_sky(", arcade)
        self.assertIn('mat.set_shader_parameter("cloud_amount", clouds)', arcade)
        self.assertIn("if not _configure_day_sky(", arcade)
        # Процедурное небо осталось только запасным вариантом.
        self.assertIn("var day_mat := ProceduralSkyMaterial.new()", arcade)


if __name__ == "__main__":
    unittest.main()
