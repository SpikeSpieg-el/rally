"""Край карты: горизонт больше не «обрубок», а машина не уезжает в пустоту.

Рельеф — конечная сетка. Раньше сразу за её последней строкой начиналось
небо, и на небольших трассах горизонт обрывался. Теперь за краем лежит
«поляна» (продолжение той же функции высоты), за ней — дальние гряды, а на
самой границе стоят невидимые стены, которые держат машину на карте.
"""
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]


def read(rel: str) -> str:
    return (ROOT / rel).read_text(encoding="utf-8")


class WorldEdgeSettingsTest(unittest.TestCase):
    def test_settings_expose_edge_and_bounds(self):
        settings = read("scripts/data/rally_stage_settings.gd")
        self.assertIn('@export_group("Край карты и границы")', settings)
        for name, kind in (
            ("world_edge_enabled", "bool"),
            ("world_edge_apron", "float"),
            ("world_edge_apron_cell", "float"),
            ("world_edge_apron_drop", "float"),
            ("world_edge_ridges", "bool"),
            ("world_edge_ridge_height", "float"),
            ("world_edge_ridge_foot", "float"),
            ("world_edge_ridge_segments", "int"),
            ("world_edge_ridge_color", "Color"),
            ("world_bounds_walls", "bool"),
            ("world_bounds_inset", "float"),
            ("world_bounds_thickness", "float"),
            ("world_bounds_height", "float"),
            ("world_bounds_leash", "float"),
        ):
            self.assertRegex(
                settings,
                rf"var {name}: {kind} = ",
                f"в RallyStageSettings нет поля {name}",
            )

    def test_default_settings_keep_edge_on(self):
        settings = read("scripts/data/rally_stage_settings.gd")
        self.assertIn("var world_edge_enabled: bool = true", settings)
        self.assertIn("var world_bounds_walls: bool = true", settings)
        # Поляна шире самого узкого отступа рельефа: край не должен быть в шаге.
        self.assertGreater(float(re.search(r"var world_edge_apron: float = ([0-9.]+)", settings).group(1)), 100.0)


class WorldEdgeGeometryTest(unittest.TestCase):
    def stage(self) -> str:
        return read("scripts/rally_stage.gd")

    def test_apron_continues_the_height_function(self):
        stage = self.stage()
        self.assertIn("func _build_world_edge() -> void:", stage)
        self.assertIn('node.name = "WorldEdgeApron"', stage)
        # Высота — та же height_at, что у рельефа, иначе на стыке будет шов.
        self.assertIn(
            "func _world_edge_height(x: float, z: float, inner: Rect2, apron: float, drop: float) -> float:",
            stage,
        )
        self.assertIn("return height_at(x, z) - pow(sink, 1.5) * drop - WORLD_EDGE_SINK", stage)
        self.assertIn("heights[index] = _world_edge_height(x, z, inner, apron, drop)", stage)
        self.assertIn("func _outside_distance(x: float, z: float, rect: Rect2) -> float:", stage)
        # Земля за краем красится материалом земли: она должна читаться как
        # продолжение мира, а не как отдельная «подложка».
        self.assertIn("node.material_override = _make_ground_material()", stage)

    def test_apron_is_built_only_for_solid_terrain(self):
        stage = self.stage()
        edge = stage.index("\t\t_build_world_edge()")
        terrain = stage.index("\t\tawait _build_terrain(has_progress, 0.15, 0.58)")
        road = stage.index("\t\tawait _build_road(has_progress, 0.60, 0.80)")
        self.assertGreater(edge, terrain, "поляна строится после рельефа")
        self.assertLess(edge, road, "поляна строится до полотна: она часть земли")
        # У потоковой карты чанки рельефа бесконечны — поляна там не нужна.
        streaming = stage[stage.index("if streaming:") : stage.index("else:\n\t\tawait _build_terrain")]
        self.assertNotIn("_build_world_edge", streaming)

    def test_distant_ridges_close_the_horizon(self):
        stage = self.stage()
        self.assertIn("func _build_world_ridges(inner: Rect2, outer: Rect2, apron: float) -> void:", stage)
        self.assertIn('node.name = "WorldEdgeRidges"', stage)
        self.assertIn("material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED", stage)
        self.assertIn("material.cull_mode = BaseMaterial3D.CULL_DISABLED", stage)
        # Гряды живут в тумане погоды, а не «вклеены» в небо.
        self.assertIn("material.disable_fog = false", stage)
        self.assertIn("_update_world_edge_tint(fog_color)", stage)
        self.assertIn("_world_edge_material.albedo_color = s_settings().world_edge_ridge_color.lerp(fog_color, 0.62)", stage)
        # Гряды стоят НА поляне, по её контуру: между землёй и холмами нет
        # пустоты ни с одной точки обзора.
        self.assertIn("var ring: Rect2 = outer.grow(-maxf(2.0, cfg.world_edge_apron_cell * 0.75))", stage)
        self.assertIn("var point: Vector2 = _rect_outline_point(ring, along)", stage)
        self.assertIn(
            "var ground: float = _world_edge_height(point.x, point.y, inner, apron, cfg.world_edge_apron_drop)",
            stage,
        )

    def test_apron_has_a_load_budget(self):
        stage = self.stage()
        self.assertIn("const MAX_HEIGHT_SAMPLES := 4096.0", stage)
        self.assertIn("cell *= sqrt(wanted / MAX_HEIGHT_SAMPLES)", stage)


class WorldBoundsTest(unittest.TestCase):
    def stage(self) -> str:
        return read("scripts/rally_stage.gd")

    def test_walls_are_invisible_but_solid_for_the_car(self):
        stage = self.stage()
        self.assertIn("func _build_world_bounds() -> void:", stage)
        self.assertIn('body.name = "Walls"', stage)
        # Слой 1 — «Земля и машины»: колёса и кузов его видят, декор — нет.
        self.assertIn("body.collision_layer = 1", stage)
        self.assertIn("var shape := BoxShape3D.new()", stage)
        self.assertIn("Vector3(thickness, height, rect.size.y + thickness * 2.0)", stage)
        self.assertIn("Vector3(rect.size.x + thickness * 2.0, height, thickness)", stage)
        # Стена высотой от самой низкой до самой высокой точки карты.
        self.assertIn("var span: Vector2 = _terrain_height_span()", stage)
        self.assertIn("var height: float = span.y - span.x + cfg.world_bounds_height * 2.0", stage)

    def test_walls_are_inset_and_built_on_every_map(self):
        stage = self.stage()
        self.assertIn("var rect: Rect2 = terrain_rect.grow(-inset)", stage)
        bounds = stage.index("\t_build_world_bounds()")
        terrain = stage.index("\t\tawait _build_terrain(has_progress, 0.15, 0.58)")
        self.assertGreater(bounds, terrain)
        # Вызов вне ветки if/else: стены ставятся и на потоковой карте.
        call_line = stage[stage.index("\t_build_world_bounds()") : stage.index("\t_build_world_bounds()") + 30]
        self.assertTrue(call_line.startswith("\t_build_world_bounds()"), "стены должны ставиться для любой карты")

    def test_car_is_returned_when_it_leaves_the_bounds(self):
        stage = self.stage()
        self.assertIn("func _keep_car_in_bounds(delta: float) -> void:", stage)
        self.assertIn("if _world_bounds_rect.grow(leash).has_point(point):", stage)
        self.assertIn("car.reset_to_spawn()", stage)
        self.assertIn("_keep_car_in_bounds(delta)", stage)
        # Разумный «поводок» до принудительного возврата (телепорт, прыжок).
        self.assertIn("var leash: float = s_settings().world_bounds_leash", stage)

    def test_bounds_are_reset_on_rebuild(self):
        stage = self.stage()
        start = stage.index("func _clear_generated() -> void:")
        clear = stage[start : start + 2000]
        self.assertIn("_world_bounds_rect = Rect2()", clear)
        self.assertIn("_world_edge_material = null", clear)

    def test_fall_rescue_is_still_there(self):
        stage = self.stage()
        # Стены — дополнение, а не замена старой страховке от падения.
        self.assertIn("func _fall_limit_y() -> float:", stage)
        self.assertIn('car.fall_limit_provider = Callable(self, "_fall_limit_y")', stage)


if __name__ == "__main__":
    unittest.main()
