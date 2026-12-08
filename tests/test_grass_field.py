"""Травяной ковёр на холмах и лесополоса по краю карты.

Пропсы травы растут только полосой вдоль полотна, поэтому склоны в глубине
карты оставались голыми «полями из полигонов». Ковёр
(``scripts/track/grass_field.gd`` + ``shaders/grass_field.gdshader``) закрывает
всю площадь рельефа, качается волной от ветра погоды и приминается под
машиной. Лесополоса ставит вдоль вала несколько рядов деревьев: край карты
перестаёт быть краем декораций.

Проверки текстовые: Godot в песочнице нет, а все ошибки здесь — «шейдер не
скомпилировался и молча ничего не рисует» и «uniform выставили с опечаткой».
"""
import importlib.util
import re
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SHADER = ROOT / "shaders" / "grass_field.gdshader"
FIELD = ROOT / "scripts" / "track" / "grass_field.gd"
SETTINGS = ROOT / "scripts" / "data" / "rally_stage_settings.gd"
STAGE = ROOT / "scripts" / "rally_stage.gd"


def read(path: Path) -> str:
    return path.read_text(encoding="utf-8")


def _load_checker():
    spec = importlib.util.spec_from_file_location(
        "check_project_grass", ROOT / "tools" / "check_project.py"
    )
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


CHECK = _load_checker()


def _uniforms(text: str) -> set:
    return set(re.findall(r"^uniform\s+\w+\s+(\w+)", text, re.M))


def _grass_settings(text: str) -> dict:
    """Имя -> строка значения по умолчанию для полей grass_field_*."""
    found = {}
    for match in re.finditer(r"^@export[^\n]*\bvar\s+(grass_field_\w+)[^\n=]*=\s*([^\n]+)", text, re.M):
        found[match.group(1)] = match.group(2).strip()
    return found


class GrassShaderTest(unittest.TestCase):
    """Шейдер поля: волна ветра, своя высота у кустика, колея, погода."""

    def test_shader_is_alpha_cut_foliage(self):
        text = read(SHADER)
        self.assertIn("shader_type spatial;", text)
        self.assertIn("cull_disabled", text)
        self.assertIn("ALPHA_SCISSOR_THRESHOLD", text)
        # Альфа — силуэт из текстуры: полупрозрачных карточек в поле нет.
        self.assertIn("ALPHA = tex.a;", text)

    def test_texture_is_cropped_to_the_tuft(self):
        """В файле пучок нарисован широким «блином» с полями.

        Без кадра текстуры карточка показывает весь файл и читается
        приплюснутым кустом — ровно та жалоба «похожа на кусты».
        """
        text = read(SHADER)
        self.assertIn("uniform vec4 uv_rect", text)
        self.assertIn("mix(uv_rect.x, uv_rect.z, UV.x)", text)
        self.assertIn("mix(uv_rect.w, uv_rect.y, UV.y)", text)
        self.assertIn("texture(albedo_texture, tex_uv)", text)
        self.assertIn("grass_field_texture_rect", read(SETTINGS))
        self.assertIn('set_shader_parameter("uv_rect"', read(FIELD))

    def test_palette_sits_near_the_ground(self):
        """Трава — поверхность склона, а не светлые пятна поверх тёмной земли."""
        shader = read(SHADER)
        self.assertIn("uniform vec3 base_color", shader)
        self.assertIn("uniform vec3 tip_color", shader)
        # Верхушки не улетают в белизну: иначе поле светится шапками.
        tip = re.search(r"uniform vec3 tip_color[^=]*=\s*vec3\(([\d.]+), ([\d.]+), ([\d.]+)\)", shader)
        self.assertIsNotNone(tip)
        for channel in tip.groups():
            self.assertLess(float(channel), 0.40)
        self.assertIn("uniform float translucency", shader)

    def test_wind_runs_as_wave_over_the_world(self):
        text = read(SHADER)
        self.assertIn("dot(world.xz, wind_dir)", text)
        self.assertIn("wave_scale", text)
        self.assertIn("TIME * wind_speed", text)
        self.assertIn("gust", text)

    def test_every_blade_has_its_own_phase_and_height(self):
        text = read(SHADER)
        self.assertIn("INSTANCE_CUSTOM.x", text)
        self.assertIn("INSTANCE_CUSTOM.y", text)
        self.assertIn("INSTANCE_CUSTOM.w", text)
        self.assertIn("varying float v_hue;", text)

    def test_trail_presses_the_grass(self):
        text = read(SHADER)
        self.assertIn("uniform vec4 car_trail[5];", text)
        self.assertIn("car_trail_count", text)
        self.assertIn("press_height", text)
        # Расстояние до отрезка пути, а не до точки: колея — полоса.
        self.assertIn("float trail_distance(", text)
        self.assertIn("out float t", text)

    def test_weather_drives_color_and_shape(self):
        text = read(SHADER)
        self.assertIn("uniform float wetness", text)
        self.assertIn("uniform float snow_cover", text)
        self.assertIn("snow_color", text)

    def test_far_grass_is_cut_by_alpha_not_faded(self):
        text = read(SHADER)
        self.assertIn("far_fade_start", text)
        self.assertIn("far_fade_end", text)
        self.assertIn("mix(0.999, alpha_cutoff, v_fade)", text)

    def test_world_space_offsets_are_returned_to_local_axes(self):
        """Смещение в мире возвращается в оси экземпляра без inverse()."""
        text = read(SHADER)
        self.assertIn("normalize(MODEL_MATRIX[0].xyz)", text)
        self.assertIn("dot(axis_x.xz, offset)", text)
        self.assertNotIn("inverse(MODEL_MATRIX)", text)


class GrassFieldCodeTest(unittest.TestCase):
    """Сборка поля: чанки MultiMesh, custom-данные, отсечение, без физики."""

    def test_field_builds_multimesh_chunks_with_custom_data(self):
        text = read(FIELD)
        self.assertIn("MultiMesh.new()", text)
        self.assertIn("MultiMesh.TRANSFORM_3D", text)
        self.assertIn("use_custom_data = true", text)
        self.assertIn("set_instance_custom_data(", text)

    def test_field_has_shader_and_blade_mesh(self):
        text = read(FIELD)
        self.assertIn("res://shaders/grass_field.gdshader", text)
        self.assertIn("_make_blade_mesh", text)
        # Кустик — скрещённые карточки, иначе поле плоское сбоку.
        self.assertIn("BLADE_QUADS", text)

    def test_field_keeps_culling_box_around_the_wind(self):
        """Ветер уводит вершины, поэтому габарит чанка считаем сами."""
        text = read(FIELD)
        self.assertIn("instance.custom_aabb = box", text)

    def test_grass_casts_no_shadow_and_has_no_collision(self):
        text = read(FIELD)
        self.assertIn("SHADOW_CASTING_SETTING_OFF", text)
        self.assertNotIn("CollisionShape3D", text)
        self.assertNotIn("StaticBody3D", text)

    def test_density_is_absolute_and_far_clumps_grow(self):
        """Плотность задана в кустиках на метр, а не «на весь бюджет»."""
        text = read(FIELD)
        self.assertIn("grass_field_far_density", read(SETTINGS))
        # Прорежение по тому же хешу: плотность абсолютная, без общего keep.
        self.assertIn("if _hash01(x * 11.7, z * 5.3) > info.x:", text)
        # Дальние кустики крупнее: иначе на 120 м поле читается точками.
        self.assertIn("grass_field_clump_growth", text)
        self.assertIn("var clump: float = lerpf(1.0, _clump_growth, far)", text)

    def test_field_follows_the_car_in_chunks(self):
        """Поле едет за машиной: чанки строятся кольцами и выбрасываются."""
        text = read(FIELD)
        self.assertIn("func update_focus(center: Vector3) -> void:", text)
        self.assertIn("func _refill(center: Vector3) -> void:", text)
        self.assertIn("func _drop_far(center: Vector3) -> void:", text)
        self.assertIn("for ring in range(radius + 1):", text)
        self.assertIn("if _chunk_gap(key, center) > _draw_distance:", text)
        self.assertIn("func _chunk_gap(key: Vector2i, center: Vector3) -> float:", text)
        # На загрузке собираем только ближний круг, остальное достраивается.
        self.assertIn("if _chunk_gap(_wanted[_wanted_index], center) > PRIME_RADIUS:", text)
        # Пустой чанк тоже запоминаем, иначе его пересобирают каждый кадр.
        self.assertIn("_chunks[key] = null", text)
        # Содержимое чанка зависит только от его координат.
        self.assertIn("func _chunk_rect(key: Vector2i) -> Rect2:", text)

    def test_cell_grid_is_shared_between_chunks(self):
        """Шаг подогнан под чанк: иначе между чанками пустая полоска."""
        text = read(FIELD)
        self.assertIn("_cells = maxi(4, int(roundf(_chunk / step)))", text)
        self.assertIn("_step = _chunk / float(_cells)", text)
        self.assertNotIn("rect.has_point(Vector2(x, z))", text)

    def test_step_comes_from_density_and_budget(self):
        """Шаг сетки — корень из плотности; бюджет поднимает шаг, а не режет."""
        text = read(FIELD)
        self.assertIn("var step: float = maxf(1.0 / sqrt(density), 0.30)", text)
        self.assertIn("var visible_area: float = PI * _draw_distance * _draw_distance", text)
        self.assertIn("while visible_area / (step * step) > float(maxi(512, budget)) and step < MAX_STEP:", text)

    def test_placement_is_deterministic(self):
        text = read(FIELD)
        self.assertIn("static func _hash01(", text)
        self.assertIn("static func _patch01(", text)
        self.assertNotIn("randf(", text)

    def test_field_has_no_typed_nil_assignments(self):
        """`var bucket: Dictionary = buckets.get(key)` падало в рантайме.

        Dictionary в Godot 4 не бывает null, поэтому у .get() обязано быть
        значение по умолчанию — иначе «assign Nil to Dictionary» и поле не
        собирается вовсе.
        """
        for path in (FIELD, STAGE):
            errors = CHECK._typed_from_nil(str(path), read(path))
            self.assertEqual(errors, [], path.name)
        self.assertIn("_chunks.get(key, null)", read(FIELD))

    def test_trail_is_limited_and_recovers(self):
        text = read(FIELD)
        self.assertIn("while _trail.size() > TRAIL_MAX", text)
        self.assertIn("_trail_recover", text)
        self.assertIn("_decay_trail(", text)

    def test_trail_max_matches_shader_array(self):
        shader = re.search(r"uniform\s+vec4\s+car_trail\s*\[\s*(\d+)\s*\]", read(SHADER))
        code = re.search(r"const\s+TRAIL_MAX\s*:?=\s*(\d+)", read(FIELD))
        self.assertIsNotNone(shader)
        self.assertIsNotNone(code)
        self.assertEqual(shader.group(1), code.group(1))

    def test_uniforms_without_defaults_are_written_from_code(self):
        """Uniform без значения по умолчанию обязан прийти из кода.

        Иначе у поля будет мусор вместо текстуры или колеи, а движок об этом
        не скажет ни слова.
        """
        text = read(SHADER)
        written = set(re.findall(r'set_shader_parameter\(\s*"(\w+)"', read(FIELD)))
        missing = []
        for match in re.finditer(r"^uniform\s+\w+\s+(\w+)\s*(\[[^\]]*\])?[^;]*;", text, re.M):
            if "=" in match.group(0):
                continue
            if match.group(1) not in written:
                missing.append(match.group(1))
        self.assertEqual(missing, [])


class GrassSettingsTest(unittest.TestCase):
    """Числа поля живут в RallyStageSettings, а не в коде."""

    def test_settings_groups_exist(self):
        text = read(SETTINGS)
        self.assertIn('@export_group("Трава на холмах")', text)
        # Лесополоса — свой блок с подписью (текст подписи может меняться).
        self.assertRegex(text, r'@export_group\("Лесополоса[^"]*"\)')

    def test_defaults_are_playable(self):
        values = _grass_settings(read(SETTINGS))
        for name in (
            "grass_field_enabled",
            "grass_field_density",
            "grass_field_max_instances",
            "grass_field_height",
            "grass_field_width",
            "grass_field_slope_limit",
            "grass_field_draw_distance",
            "grass_field_press_radius",
            "grass_field_press_depth",
            "grass_field_trail_recover",
            "grass_field_texture",
        ):
            self.assertIn(name, values)

    def test_density_and_budget_make_sense(self):
        values = _grass_settings(read(SETTINGS))
        self.assertEqual(values["grass_field_enabled"], "true")
        density = float(values["grass_field_density"])
        self.assertGreater(density, 0.2)
        self.assertLess(density, 4.0)
        self.assertGreaterEqual(int(values["grass_field_max_instances"]), 5000)
        self.assertEqual(values["grass_field_slope_limit"], "34.0")
        self.assertLessEqual(int(values["grass_field_max_instances"]), 400000)
        self.assertGreaterEqual(float(values["grass_field_draw_distance"]), 120.0)
        self.assertGreater(int(values["grass_field_chunk_size"].split(".")[0]), 0)

    def test_chunk_is_the_build_unit(self):
        """Чанк — единица достройки в кадре, и он не мельче разумного."""
        values = _grass_settings(read(SETTINGS))
        self.assertLessEqual(float(values["grass_field_chunk_size"]), 96.0)
        self.assertGreaterEqual(int(values["grass_field_max_chunks"]), 8)
        text = read(FIELD)
        self.assertIn("_chunk = clampf(cfg.grass_field_chunk_size, MIN_CHUNK, 96.0)", text)
        self.assertIn("_max_chunks = maxi(4, cfg.grass_field_max_chunks)", text)
        self.assertIn("const CHUNKS_PER_FRAME := 1", text)

    def test_height_range_is_a_range(self):
        values = _grass_settings(read(SETTINGS))
        low, high = re.findall(r"\d+\.\d+", values["grass_field_height"])
        self.assertLess(float(low), float(high))
        low_w, high_w = re.findall(r"\d+\.\d+", values["grass_field_width"])
        self.assertLess(float(low_w), float(high_w))

    def test_code_only_reads_existing_settings(self):
        self.assertEqual(CHECK.check_settings_consumers(), [])


class StageWiringTest(unittest.TestCase):
    """Этап: сборка после реки и озёр, погода, колея, лесополоса."""

    def test_grass_is_built_after_water(self):
        text = read(STAGE)
        water = text.index("_build_lakes()\n\t_spawn_bridges()")
        grass = text.index("await _build_grass_field()")
        self.assertLess(water, grass)

    def test_long_build_yields_to_the_loading_screen(self):
        """Поле строится кадрами: экран загрузки не должен замирать."""
        text = read(FIELD)
        self.assertIn("await get_tree().process_frame", text)
        self.assertIn("await field.prime(", read(STAGE))

    def test_budget_comes_from_the_stage_and_is_halved_on_weak_machines(self):
        text = read(STAGE)
        self.assertIn("GameSettings.is_low_power_runtime()", text)
        self.assertIn("field.setup(cfg, budget, Callable(self, \"ground_height\")", text)

    def test_field_is_primed_around_the_start(self):
        """На старте круг собирается целиком: иначе перед капотом «лысина»."""
        text = read(STAGE)
        self.assertIn("await field.prime(_grass_center())", text)
        center = text[text.index("func _grass_center() -> Vector3:"):]
        center = center[: center.index("\nfunc ", 1)]
        self.assertIn("car.global_position", center)
        self.assertIn("network.point_at(s_spawn().car_spawn_distance)", center)

    def test_streamed_maps_get_the_carpet_too(self):
        """Потоковая карта (WorldStreamer) травы и полосы леса не строит сама.

        Раньше ковёр собирался только вне потока, и трасса с
        ``stream_world = true`` оставалась голым полигоном — ни травы, ни
        лесополосы. Теперь ковёр строится всегда, кроме ``fast_mode``.
        """
        text = read(STAGE)
        call = text.index("await _build_grass_field()")
        guard = text.rindex("if not fast_mode", 0, call)
        self.assertNotIn("streaming", text[guard:call])
        self.assertIn("streaming", text[text.index("var streaming: bool"):call])
        belt = text[text.index("_build_world_edge_forest()\n", call):]
        self.assertTrue(belt.startswith("_build_world_edge_forest()"))
        self.assertNotIn("streaming", text[guard:call + 80])

    def test_field_follows_the_car_every_frame(self):
        """Поле достраивается вокруг машины, а не стоит на всю карту."""
        text = read(STAGE)
        block = text[text.index("func _update_grass(delta: float) -> void:"):]
        block = block[: block.index("\nfunc ", 1)]
        self.assertIn("_grass_field.update_focus(car_point)", block)
        self.assertIn("_grass_field.tick(delta, car_point, car.speed_kmh)", block)

    def test_empty_skips_are_reported_to_the_console(self):
        """«Пусто» иначе не отличить от «не собралось»: счётчики в консоль."""
        text = read(STAGE)
        self.assertIn('print("GrassField: %d кустиков', text)
        self.assertIn('print("EdgeForest: %d деревьев', text)
        self.assertIn('push_warning("GrassField:', text)
        self.assertIn('push_warning("EdgeForest:', text)

    def test_grass_update_runs_from_process(self):
        text = read(STAGE)
        self.assertIn("\t_update_grass(delta)\n", text)
        self.assertIn("_grass_field.update_focus(", text)

    def test_weather_reaches_the_grass(self):
        text = read(STAGE)
        self.assertIn("_apply_grass_weather()", text)
        self.assertIn("_grass_field.apply_weather(", text)
        # Влага и снег берутся из той же погоды, что полотно и земля.
        self.assertIn("_weather_wetness(), _weather_snow_cover()", text)

    def test_road_and_water_stay_bare(self):
        text = read(STAGE)
        block = text[text.index("func _grass_field_at(x: float, z: float)"):]
        block = block[: block.index("\nfunc ", 1)]
        self.assertIn("_lake_blocks(x, z)", block)
        self.assertIn("river_network.blocks(x, z", block)
        self.assertIn("network.distance_to_road(x, z)", block)
        self.assertIn("grass_field_road_margin", block)
        # За краем полосы трава не исчезает: там редеет до far_density, но
        # голых холмов быть не должно.
        self.assertIn("grass_field_band", block)
        self.assertNotIn("distance > band", block)
        self.assertIn("clampf(cfg.grass_field_far_density, 0.0, 1.0)", block)

    def test_field_is_reset_on_rebuild(self):
        text = read(STAGE)
        clear = text[text.index("func _clear_generated() -> void:"):]
        self.assertIn("_grass_field = null", clear[:1500])
        self.assertIn("_edge_forest = null", clear[:1500])

    def test_edge_forest_uses_baked_library_trees(self):
        text = read(STAGE)
        block = text[text.index("func _build_world_edge_forest() -> void:"):]
        block = block[: block.index("\n## Ветер, влага", 1)]
        self.assertIn("_bake_prop_mesh(prop)", block)
        self.assertIn("MultiMesh.new()", block)
        self.assertIn("EdgeForest", block)
        self.assertIn("world_edge_forest_rows", block)
        # Вода и крутые склоны: дерево не должно стоять в озере.
        self.assertIn("_lake_blocks(point.x, point.y)", block)
        # Деревья не растут на полотне у самого края карты.
        self.assertIn("network.distance_to_road(point.x, point.y) < corridor_half()", block)
        self.assertIn("rad_to_deg(atan(Vector2(dx, dz).length()))", block)


class GrassCheckProjectTest(unittest.TestCase):
    """Правила check_project.py: сверка uniform'ов, констант и настроек."""

    def test_repository_pairs_are_consistent(self):
        self.assertEqual(CHECK.check_shader_code_pairs(), [])

    def test_unknown_shader_parameter_is_reported(self):
        original = (CHECK.ROOT, CHECK.SHADER_CODE_PAIRS)
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / "shaders").mkdir()
            (root / "scripts").mkdir()
            (root / "shaders" / "s.gdshader").write_text(
                "shader_type spatial;\nuniform vec3 base_color = vec3(1.0);\n", encoding="utf-8"
            )
            (root / "scripts" / "c.gd").write_text(
                'func f():\n\tm.set_shader_parameter("base_colour", Color.WHITE)\n', encoding="utf-8"
            )
            CHECK.ROOT = str(root)
            CHECK.SHADER_CODE_PAIRS = [("shaders/s.gdshader", "scripts/c.gd")]
            try:
                errors = CHECK.check_shader_code_pairs()
            finally:
                CHECK.ROOT, CHECK.SHADER_CODE_PAIRS = original
        self.assertEqual(len(errors), 1)
        self.assertIn("base_colour", errors[0])

    def test_unset_uniform_without_default_is_reported(self):
        original = (CHECK.ROOT, CHECK.SHADER_CODE_PAIRS)
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / "shaders").mkdir()
            (root / "scripts").mkdir()
            (root / "shaders" / "s.gdshader").write_text(
                "shader_type spatial;\nuniform vec4 trail[4];\n", encoding="utf-8"
            )
            (root / "scripts" / "c.gd").write_text("func f():\n\tpass\n", encoding="utf-8")
            CHECK.ROOT = str(root)
            CHECK.SHADER_CODE_PAIRS = [("shaders/s.gdshader", "scripts/c.gd")]
            try:
                errors = CHECK.check_shader_code_pairs()
            finally:
                CHECK.ROOT, CHECK.SHADER_CODE_PAIRS = original
        self.assertEqual(len(errors), 1)
        self.assertIn("trail", errors[0])

    def test_array_size_mismatch_is_reported(self):
        original = (CHECK.ROOT, CHECK.SHADER_ARRAY_PAIRS, CHECK.SHADER_CODE_PAIRS)
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / "shaders").mkdir()
            (root / "scripts").mkdir()
            (root / "shaders" / "s.gdshader").write_text(
                "shader_type spatial;\nuniform vec4 trail[5];\n", encoding="utf-8"
            )
            (root / "scripts" / "c.gd").write_text("const TRAIL_MAX := 4\n", encoding="utf-8")
            CHECK.ROOT = str(root)
            CHECK.SHADER_CODE_PAIRS = []
            CHECK.SHADER_ARRAY_PAIRS = [("shaders/s.gdshader", "scripts/c.gd", "trail", "TRAIL_MAX")]
            try:
                errors = CHECK.check_shader_code_pairs()
            finally:
                CHECK.ROOT, CHECK.SHADER_ARRAY_PAIRS, CHECK.SHADER_CODE_PAIRS = original
        self.assertEqual(len(errors), 1)
        self.assertIn("TRAIL_MAX", errors[0])

    def test_unknown_settings_field_is_reported(self):
        original = (CHECK.ROOT, CHECK.SETTINGS_CONSUMERS)
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / "scripts" / "data").mkdir(parents=True)
            (root / "scripts" / "data" / "s.gd").write_text(
                "@export var grass_field_density: float = 0.05\n", encoding="utf-8"
            )
            (root / "scripts" / "c.gd").write_text(
                "func f(cfg):\n\treturn cfg.grass_field_densitty\n", encoding="utf-8"
            )
            CHECK.ROOT = str(root)
            CHECK.SETTINGS_CONSUMERS = [("scripts/c.gd", "scripts/data/s.gd")]
            try:
                errors = CHECK.check_settings_consumers()
            finally:
                CHECK.ROOT, CHECK.SETTINGS_CONSUMERS = original
        self.assertEqual(len(errors), 1)
        self.assertIn("grass_field_densitty", errors[0])


if __name__ == "__main__":
    unittest.main()
