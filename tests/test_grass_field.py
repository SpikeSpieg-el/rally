"""Текстурная основа травы дополняется лёгкими объёмными MultiMesh-пучками.

Проверки фиксируют разделение ground-шейдера и геометрического прохода,
низкополигональные сцены, независимые плотности, отсечение и отсутствие
кадровой симуляции. Они текстовые, потому что Godot в CI-песочнице может
отсутствовать.
"""
import importlib.util
import re
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
GROUND = ROOT / "shaders" / "forest_ground.gdshader"
COVER = ROOT / "shaders" / "ground_cover.gdshaderinc"
FIELD = ROOT / "scripts" / "track" / "grass_field.gd"
SETTINGS = ROOT / "scripts" / "data" / "rally_stage_settings.gd"
SCENERY_CONFIG = ROOT / "scripts" / "data" / "rally_scenery_config.gd"
PROP_LIBRARY = ROOT / "data" / "stage" / "default_prop_library.tres"
DEFAULT_SCENERY = ROOT / "data" / "stage" / "default_scenery.tres"
DENSE_SCENERY = ROOT / "data" / "stage" / "dense_forest_scenery.tres"
STAGE = ROOT / "scripts" / "rally_stage.gd"
STREAMER = ROOT / "scripts" / "world_streamer.gd"
OLD_SHADER = ROOT / "shaders" / "grass_field.gdshader"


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


def _grass_settings(text: str) -> dict:
    """Имя -> строка значения по умолчанию для grass_field_* ."""
    found = {}
    pattern = r"^@export[^\n]*\bvar\s+(grass_field_\w+)[^\n=]*=\s*([^\n]+)"
    for match in re.finditer(pattern, text, re.M):
        found[match.group(1)] = match.group(2).strip()
    return found


class GrassShaderTest(unittest.TestCase):
    """Растительность — низкая фактура рельефа без прозрачных карточек."""

    def test_cover_is_part_of_the_ground_material(self):
        shader = read(GROUND)
        include = read(COVER)
        self.assertIn('#include "res://shaders/ground_cover.gdshaderinc"', shader)
        self.assertIn("uniform sampler2D grass_cover_texture", include)
        self.assertIn("grass_cover_mask(", include)
        self.assertIn("texture(grass_cover_texture, grass_uv)", shader)
        self.assertIn("albedo = mix(albedo, grass_surface, grass_mask)", shader)

    def test_cover_is_ground_projected_and_has_no_foliage_pipeline(self):
        shader = read(GROUND)
        include = read(COVER)
        self.assertIn("world_pos.xz + vec2(broad_noise - 0.5, fine_noise - 0.5)", shader)
        self.assertIn("* grass_cover_uv_scale;", shader)
        self.assertIn("vertex_info.r", shader)
        self.assertNotIn("ALPHA_SCISSOR_THRESHOLD", shader + include)
        self.assertNotIn("INSTANCE_CUSTOM", shader + include)
        self.assertNotIn("car_trail", shader + include)
        self.assertNotIn("TIME", shader + include)
        self.assertFalse(OLD_SHADER.exists(), "старый шейдер кустиков не должен остаться")

    def test_cover_fades_around_road_and_rocky_slopes(self):
        include = read(COVER)
        self.assertIn("smoothstep(0.16, 0.84, road_influence)", include)
        self.assertIn("1.0 - clamp(rock_amount, 0.0, 1.0)", include)
        self.assertIn("smoothstep(0.42, 0.78, slope)", include)
        self.assertIn("patch_noise", include)

    def test_ground_weather_also_affects_the_grass_surface(self):
        shader = read(GROUND)
        self.assertIn("uniform float wetness", shader)
        self.assertIn("uniform float snow_cover", shader)
        self.assertIn("albedo *= mix(1.0, wet_darken, wetness)", shader)
        self.assertIn("albedo = mix(albedo, snow_color", shader)


class GrassFieldCodeTest(unittest.TestCase):
    """Контроллер только выставляет параметры существующего материала."""

    def test_controller_builds_no_grass_geometry_or_runtime_work(self):
        text = read(FIELD)
        self.assertIn("extends RefCounted", text)
        for expensive_path in ("MultiMesh.new()", "ArrayMesh.new()", "MeshInstance3D.new()", "add_child(", "queue_free("):
            self.assertNotIn(expensive_path, text)
        for runtime_update in ("func _process(", "func tick(", "func update_focus(", "func prime("):
            self.assertNotIn(runtime_update, text)

    def test_controller_only_writes_ground_cover_uniforms(self):
        field = read(FIELD)
        cover = read(COVER)
        written = set(re.findall(r'set_shader_parameter\(\s*"(\w+)"', field))
        uniforms = set(re.findall(r"^uniform\s+\w+\s+(\w+)", cover, re.M))
        self.assertEqual(written, uniforms)
        self.assertIn("GROUND_SHADER_PATH", field)
        self.assertIn("grass_cover_amount", field)
        self.assertIn("_material.set_shader_parameter(\"grass_cover_amount\", 0.0)", field)

    def test_controller_uses_configured_tile_not_billboard_alpha(self):
        field = read(FIELD)
        self.assertIn("cfg.grass_field_texture", field)
        self.assertIn("cfg.grass_field_texture_scale", field)
        self.assertIn("cfg.grass_field_patchiness", field)
        self.assertIn("cfg.grass_field_coverage", field)
        self.assertIn("cfg.grass_field_tint", field)
        self.assertIn("FALLBACK_TEXTURE", field)
        self.assertNotIn("grass_field_texture_rect", field)
        self.assertNotIn("alpha_cutoff", field)


class VolumetricGrassDefaultsTest(unittest.TestCase):
    """Пучки снова дают высоту, но остаются низкополигональными MultiMesh-пропсами."""

    def test_builtin_grass_is_batched_3d_geometry_and_decor_stays_separate(self):
        library = read(PROP_LIBRARY)
        for prop_id in ("grass", "grass2", "grass3"):
            marker = f'[sub_resource type="Resource" id="RallyProp_{prop_id}"]'
            self.assertIn(marker, library)
            block = library.split(marker, 1)[1].split("\n[sub_resource ", 1)[0]
            self.assertRegex(block, r"(?m)^weight = 0\.0$")
            self.assertIn("small = true", block)
            self.assertIn("ground_cover = false", block)
            self.assertIn("min_offset = 0.0", block)
            self.assertIn("max_offset = 32.0", block)
            scene = read(ROOT / f"scenes/props/{prop_id}.tscn")
            self.assertIn("CylinderMesh", scene)
            self.assertNotIn("QuadMesh", scene)
            self.assertNotRegex(scene, r"(?m)^radial_segments = [5-9]")
        for prop_id in ("grass2", "grass3"):
            marker = f'[sub_resource type="Resource" id="RallyProp_{prop_id}"]'
            block = library.split(marker, 1)[1].split("\n[sub_resource ", 1)[0]
            self.assertIn("biome_ids = Array[String]", block)

        config = read(SCENERY_CONFIG)
        self.assertIn('var grass_prop_ids: Array[String] = ["grass", "grass2", "grass3"]', config)
        self.assertIn("var grass_density: float = 4.0", config)
        self.assertIn("var extra_grass_prop_ids: Array[String] = []", config)
        self.assertIn("var extra_grass_density: float = 0.0", config)
        self.assertIn("ground_cover_prop_ids: Array[String] = []", config)
        self.assertIn("ground_cover = true", library)  # грибы и цветы остаются декором

    def test_dense_forest_alone_enables_the_extra_grass_pass(self):
        default = read(DEFAULT_SCENERY)
        openworld = read(ROOT / "data/stage/openworld_scenery.tres")
        dense = read(DENSE_SCENERY)
        for text in (default, openworld):
            self.assertRegex(text, r"(?m)^extra_grass_density = 0\.0$")
        self.assertRegex(default, r"(?m)^grass_density = 4\.0$")
        self.assertRegex(openworld, r"(?m)^grass_density = 3\.0$")
        self.assertRegex(dense, r"(?m)^grass_density = 1\.6$")
        self.assertRegex(dense, r"(?m)^extra_grass_density = 1\.2$")
        self.assertIn('extra_grass_prop_ids = Array[String](["grass", "grass2", "grass3"])', dense)
        self.assertIn('extra_grass_biome_ids = Array[String]([])', dense)
        self.assertIn('undergrowth_prop_ids = Array[String](["fern"])', dense)


class GrassSceneryIntegrationTest(unittest.TestCase):
    """Одна посадка на пучок, пакетная отрисовка и дальнее отсечение."""

    def test_decor_main_grass_and_forest_extra_pass_are_independent(self):
        config = read(SCENERY_CONFIG)
        stage = read(STAGE)
        spawn = stage[stage.index("func _spawn_procedural_scenery("):]
        spawn = spawn[:spawn.index("\n## Номер пространственной ячейки", 1)]
        self.assertIn("cfg.grass_prop_ids", spawn)
        self.assertIn("cfg.extra_grass_prop_ids", spawn)
        self.assertIn("for cover_pass in range(3)", spawn)
        self.assertIn("var pass_density: float = cfg.ground_cover_density", spawn)
        self.assertIn("pass_density = cfg.grass_density", spawn)
        self.assertIn("pass_density = cfg.extra_grass_density", spawn)
        self.assertIn("var pass_track_density: float = density if cover_pass == 0 else maxf(0.6, density)", spawn)
        self.assertNotIn("cfg.ground_cover_density > 0.0", spawn)
        self.assertIn("extra_grass_biome_ids", config)

    def test_grass_is_baked_into_colored_multimeshes_with_shorter_visibility(self):
        stage = read(STAGE)
        build = stage[stage.index("func _build_scenery_multimeshes("):]
        build = build[:build.index("\n## Коллизии крупных", 1)]
        self.assertIn("_bake_prop_mesh(kinds[prop_index])", build)
        self.assertIn("multimesh.use_colors = true", build)
        self.assertIn("GRASS_VISIBILITY_SCALE", build)
        self.assertIn("instance.lod_bias = cfg.scenery_lod_bias", build)
        self.assertIn("if small or network.distance_to_road", build)
        self.assertIn("instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF", build)

    def test_streaming_primes_main_and_extra_grass_meshes(self):
        stream = read(STREAMER)
        self.assertIn("scenery.grass_prop_ids", stream)
        self.assertIn("scenery.extra_grass_prop_ids", stream)
        self.assertIn("stage._bake_prop_mesh(prop)", stream)


class GrassSettingsTest(unittest.TestCase):
    """Текстурный покров земли настраивается отдельно от геометрических пучков."""

    def test_new_settings_group_is_compact_and_playable(self):
        values = _grass_settings(read(SETTINGS))
        expected = {
            "grass_field_enabled",
            "grass_field_coverage",
            "grass_field_patchiness",
            "grass_field_texture_scale",
            "grass_field_tint",
            "grass_field_texture",
        }
        self.assertEqual(set(values), expected)
        self.assertEqual(values["grass_field_enabled"], "true")
        coverage = float(values["grass_field_coverage"])
        self.assertGreater(coverage, 0.0)
        self.assertLessEqual(coverage, 1.0)
        self.assertEqual(values["grass_field_texture"], 'preload("res://textures/environment/grass_blade.png")')

    def test_code_only_reads_existing_settings(self):
        self.assertEqual(CHECK.check_settings_consumers(), [])


class StageWiringTest(unittest.TestCase):
    """Один раз при сборке, тот же материал и для обычных/стриминговых карт."""

    def test_cover_is_configured_after_ground_exists(self):
        stage = read(STAGE)
        water = stage.index("_build_lakes()\n\t_spawn_bridges()")
        cover = stage.index("_build_grass_field()", water)
        self.assertLess(water, cover)
        block = stage[stage.index("func _build_grass_field() -> void:"):]
        block = block[:block.index("\n## ", 1)]
        self.assertIn("var material: ShaderMaterial = _make_ground_material()", block)
        self.assertIn("field.setup(cfg, material)", block)
        self.assertNotIn("await ", block)
        self.assertNotIn("add_child(field)", block)

    def test_streaming_tiles_share_the_stage_ground_material(self):
        self.assertIn("_ground_material = stage._make_ground_material()", read(STREAMER))
        self.assertIn("_make_ground_material()", read(STAGE))
        self.assertIn("field.setup(cfg, material)", read(STAGE))

    def test_there_is_no_per_frame_grass_update(self):
        stage = read(STAGE)
        self.assertNotIn("func _update_grass(", stage)
        self.assertNotIn("func _apply_grass_weather(", stage)
        self.assertNotIn("_update_grass(delta)", stage)
        self.assertNotIn("_apply_grass_weather()", stage)
        self.assertIn("_ground_material.set_shader_parameter(\"wetness\", _weather_wetness())", stage)
        self.assertIn("_ground_material.set_shader_parameter(\"snow_cover\", _weather_snow_cover())", stage)

    def test_ground_material_is_cached_for_weather_updates(self):
        stage = read(STAGE)
        block = stage[stage.index("func _make_ground_material() -> ShaderMaterial:"):]
        block = block[:block.index("\n## Сторона карты биомов", 1)]
        self.assertIn("_ground_material = ground_material_override as ShaderMaterial", block)
        self.assertIn("_ground_material = own", block)
        self.assertIn('own.set_shader_parameter("wetness", _weather_wetness())', block)
        self.assertIn('own.set_shader_parameter("snow_cover", _weather_snow_cover())', block)

    def test_rebuild_clears_the_old_material_parameter(self):
        stage = read(STAGE)
        block = stage[stage.index("func _clear_generated() -> void:"):]
        block = block[:block.index("\n# ----------------------------------------------------------------", 1)]
        self.assertIn("_grass_field.clear()", block)
        self.assertIn("_grass_field = null", block)

    def test_unsupported_custom_ground_material_is_reported(self):
        block = read(STAGE)
        block = block[block.index("func _build_grass_field() -> void:"):]
        block = block[:block.index("\n## ", 1)]
        self.assertIn("field.setup(cfg, material)", block)
        self.assertIn('push_warning("GrassField:', block)
        self.assertIn("3D-пучки идут отдельными MultiMesh", block)

    def test_edge_forest_still_uses_baked_multimeshes(self):
        text = read(STAGE)
        block = text[text.index("func _build_world_edge_forest() -> void:"):]
        block = block[:block.index("\n## Нижняя и верхняя точки", 1)]
        self.assertIn("_bake_prop_mesh(prop)", block)
        self.assertIn("MultiMesh.new()", block)
        self.assertIn("EdgeForest", block)
        self.assertIn("world_edge_forest_rows", block)
        self.assertIn("_lake_blocks(point.x, point.y)", block)
        self.assertIn("network.distance_to_road(point.x, point.y) < corridor_half()", block)
        self.assertIn("rad_to_deg(atan(Vector2(dx, dz).length()))", block)


class GrassCheckProjectTest(unittest.TestCase):
    """Пары uniform'ов и имён ресурсов остаются проверяемыми."""

    def test_repository_pairs_are_consistent(self):
        self.assertEqual(CHECK.check_shader_code_pairs(), [])

    def test_repository_settings_consumers_are_consistent(self):
        self.assertEqual(CHECK.check_settings_consumers(), [])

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

    def test_unset_shader_uniform_is_reported(self):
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
                "@export var grass_field_coverage: float = 0.5\n", encoding="utf-8"
            )
            (root / "scripts" / "c.gd").write_text(
                "func f(cfg):\n\treturn cfg.grass_field_coverge\n", encoding="utf-8"
            )
            CHECK.ROOT = str(root)
            CHECK.SETTINGS_CONSUMERS = [("scripts/c.gd", "scripts/data/s.gd")]
            try:
                errors = CHECK.check_settings_consumers()
            finally:
                CHECK.ROOT, CHECK.SETTINGS_CONSUMERS = original
        self.assertEqual(len(errors), 1)
        self.assertIn("grass_field_coverge", errors[0])


if __name__ == "__main__":
    unittest.main()
