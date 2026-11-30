"""Регресс-тесты на фризы: VR-камера и тяжёлые кадры удара.

Зачем. Два жалобы из заезда в шлеме: камера «закреплена» (работает только
поворот головы) и при ударе/наезде на зрителей р��з в кадре. Первое — это
выключенная автокалибровка посадки: риг каждый кадр вычитает текущую позу
шлема, и перемещения головы гасятся целиком. Второе — синхронная работа в
кадре удара: генерация звука удара в GDScript, decode PNG деталей тела,
создание меша лужи, обход дерева сцены на каждого зрителя и обход всех
вершин кузова при поиске поверхности под ударом.

Тест статический (без Godot): проверяет, что тяжёлая работа вынесена из
кадра удара в подготовку сцены/машины.
"""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def read(relative: str) -> str:
    return (ROOT / relative).read_text(encoding="utf-8")


def block(source: str, header: str, end: str = "\n\nfunc ") -> str:
    """Кусок исходника между заголовком функции и следующей функцией."""
    start = source.index(header)
    tail = source[start + len(header):]
    stop = tail.find(end)
    return tail if stop < 0 else tail[:stop]


def code_only(source: str) -> str:
    """Исходник без строк-комментариев: проверяем код, а не прозу."""
    lines = [line for line in source.splitlines() if not line.lstrip().startswith("#")]
    return "\n".join(lines)


class VRSixDegreesOfFreedomTest(unittest.TestCase):
    def test_default_settings_enable_seat_calibration(self):
        settings = read("data/vr/default_vr_debug.tres")
        self.assertIn("auto_seat_calibration = true", settings,
                      "без автокалибровки камера компенсирует позу целиком: только повороты")

    def test_locked_mode_is_documented_as_emergency_only(self):
        source = read("scripts/data/vr_debug_settings.gd")
        comment = source.split("@export var auto_seat_calibration", 1)[0]
        self.assertIn("6DoF", comment)
        self.assertIn("к рулю", comment)


class SpectatorCrushFreezeTest(unittest.TestCase):
    def setUp(self):
        self.person = read("scripts/track/spectator_person.gd")

    def test_body_part_textures_are_preloaded_not_loaded_in_crash_frame(self):
        self.assertIn("static func _prewarm_crush_assets()", self.person)
        self.assertIn("static var _part_textures", self.person)
        maker = block(self.person, "func _make_part_node(")
        self.assertNotIn("load(", code_only(maker),
                         "load() в кадре удара декодирует PNG и вешает кадр")
        self.assertIn("_part_texture(", maker)

    def test_blood_puddle_mesh_and_material_are_shared(self):
        self.assertIn("static var _puddle_mesh", self.person)
        self.assertIn("static var _puddle_material", self.person)
        puddle = block(self.person, "func _add_puddle(")
        self.assertNotIn("QuadMesh.new()", puddle)
        self.assertNotIn("ShaderMaterial.new()", puddle)
        self.assertIn("_puddle_mesh_and_material(", puddle)

    def test_car_lookup_is_cached_and_tree_search_is_throttled(self):
        finder = block(self.person, "func _find_car(")
        self.assertIn("_cached_car", finder)
        self.assertIn("_tree_lookup_frame", finder,
                      "find_child по всему дереву на каждого зрителя каждый тик — лишняя работа")
        self.assertIn("Engine.get_physics_frames()", finder)

    def test_spectator_skips_work_when_car_is_far(self):
        physics = block(self.person, "func _physics_process(")
        self.assertIn("watch_range", physics)
        self.assertIn("length_squared() > watch_range * watch_range", physics)

    def test_debris_manager_lookup_is_cached(self):
        manager = block(self.person, "func _debris_manager(")
        self.assertIn("_debris_manager_cache", manager)
        self.assertIn("get_nodes_in_group", manager)

    def test_dropped_part_does_not_break_the_burst_loop(self):
        burst = block(self.person, "func _burst_into_parts(")
        self.assertIn("is_instance_valid(node)", burst,
                      "деталь могла не создаться (бюджет тел) — обращение к освобождённому узлу уронит кадр")


class ImpactFreezeTest(unittest.TestCase):
    def test_crash_sound_is_generated_at_setup_not_in_impact_frame(self):
        source = read("scripts/effects/car_impact_fx.gd")
        rebuild = block(source, "func rebuild(")
        self.assertIn("crash_stream(false)", rebuild)
        self.assertIn("crash_stream(true)", rebuild)
        stream = block(source, "static func crash_stream(")
        self.assertIn("for i in range(frames)", stream,
                      "генерация сэмплов в GDScript должна идти до заезда, а не в кадре удара")

    def test_paint_color_lookup_is_cached(self):
        source = read("scripts/effects/car_impact_fx.gd")
        paint = block(source, "func _paint_color(")
        self.assertIn("_paint_color_valid", paint)
        self.assertIn("find_children", paint)

    def test_break_stream_is_prewarmed_with_debris_manager(self):
        source = read("scripts/track/breakable_debris.gd")
        ready = block(source, "func _ready()")
        self.assertIn("crack_stream()", ready)

    def test_new_rigid_bodies_per_frame_are_capped(self):
        source = read("scripts/track/breakable_debris.gd")
        self.assertIn("const SPAWN_BUDGET_PER_FRAME", source)
        self.assertIn("static func _take_spawn_slot()", source)
        spawn_node = block(source, "func spawn_node(")
        self.assertIn("_take_spawn_slot()", spawn_node)


class DamageVisualFreezeTest(unittest.TestCase):
    def setUp(self):
        self.source = read("scripts/car_damage_visual.gd")

    def test_surface_bounds_cull_far_panels(self):
        self.assertIn("static func _rest_bounds(", self.source)
        find_surface = block(self.source, "func _find_surface(")
        self.assertIn('surf.has("bounds")', find_surface)
        deform = block(self.source, "func _deform(")
        self.assertIn('surf.has("bounds")', deform)

    def test_aabb_has_no_distance_to_method(self):
        # У AABB в Godot нет distance_to(): есть has_point, expand, get_center.
        # Такой вызов — ошибка разбора, файл не грузится вовсе, сцена падает.
        # Расстояние до коробки считаем своей функцией.
        self.assertIn("static func _bounds_distance(", self.source)
        find_surface = block(self.source, "func _find_surface(")
        deform = block(self.source, "func _deform(")
        self.assertIn("_bounds_distance(", find_surface)
        self.assertIn("_bounds_distance(", deform)
        for chunk in (find_surface, deform):
            self.assertNotIn("distance_to(", code_only(chunk),
                             "AABB.distance_to() в Godot не существует")


if __name__ == "__main__":
    unittest.main()
