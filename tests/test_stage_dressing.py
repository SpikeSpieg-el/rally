"""Static guards for the special-stage dressing (spectators, bunting, ЛЭП).

Godot is not required: these checks pin the integration points so the
dressing cannot silently fall out of either world-building path
(streamed chunks and the single-build path) again, and so every dressing
prop stays an editable scene instead of script-built geometry.
"""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]

DRESSING_PROPS = [
    "braking_marker", "safety_net", "marshal_tent", "light_tower", "generator",
    "parked_car", "service_car", "broken_car", "traffic_cone",
    "finish_warning_sign", "stop_sign", "warning_triangle", "forester_house",
    "gate_sign", "bunting_post", "bunting_tape", "power_pole", "mud_patch",
    "fog_patch", "spectator_person", "camera_flash", "camper", "camper_tent",
    "campfire", "spectator_crowd", "helicopter",
]


def read(relative: str) -> str:
    return (ROOT / relative).read_text(encoding="utf-8")


class StageDressingTest(unittest.TestCase):
    def test_planner_and_runtime_nodes_exist(self):
        for relative in (
            "scripts/track/stage_dressing.gd",
            "scripts/track/spectator_crowd.gd",
            "scripts/track/spectator_person.gd",
            "scripts/track/helicopter.gd",
            "scripts/effects/rally_blood_fx.gd",
            "scripts/effects/rally_blood_burst.gd",
            "shaders/car_blood.gdshader",
            "scenes/effects/blood_burst.tscn",
            "scenes/effects/blood_stains.tscn",
            "scenes/editor/spectator_lab.tscn",
            "tests/stage_dressing.gd",
        ):
            self.assertTrue((ROOT / relative).is_file(), relative)

    def test_every_dressing_prop_is_an_editable_scene(self):
        library = read("data/stage/default_prop_library.tres")
        for prop_id in DRESSING_PROPS:
            scene = ROOT / "scenes" / "props" / f"{prop_id}.tscn"
            self.assertTrue(scene.is_file(), f"нет сцены пропса {prop_id}")
            self.assertIn(f'id = "{prop_id}"', library, prop_id)
            self.assertIn(f"res://scenes/props/{prop_id}.tscn", library, prop_id)

    def test_stage_places_scenes_not_script_boxes(self):
        stage = read("scripts/rally_stage.gd")
        self.assertIn("func _place_prop(", stage)
        self.assertIn("StageDressing.roadside_fans(", stage)
        for prop_id in (
            "braking_marker", "spectator_crowd", "spectator_person", "parked_car",
            "power_pole", "fog_patch", "forester_house", "broken_car",
            "warning_triangle", "marshal_tent", "light_tower", "generator",
            "service_car", "traffic_cone", "finish_warning_sign", "stop_sign",
            "gate_sign", "helicopter", "mud_patch",
        ):
            self.assertIn(f'"{prop_id}"', stage, prop_id)
        # Массовые пропсы (столбы ЛЭП, секции забора) идут через тот же
        # запечённый MultiMesh из редактируемой сцены.
        self.assertIn('func _dressing_multimesh(', stage)
        # Ленты на колышках и оранжевые сетки кусками по 6 м больше не ставятся:
        # на повороте они распадались на видимые «три части».
        self.assertNotIn('"bunting_tape"', stage)
        self.assertNotIn('"safety_net"', stage)
        self.assertIn('func _dressing_corner_fence(', stage)
        # The old script-built dressing helpers must not come back.
        for gone in ("func _dressing_box(", "func _dressing_label(", "func _dressing_car(", "func _dressing_house("):
            self.assertNotIn(gone, stage, gone)

    def test_stage_builds_dressing_on_both_paths(self):
        stage = read("scripts/rally_stage.gd")
        self.assertIn("_spawn_stage_dressing(0.0, -1.0, null)", stage)
        self.assertIn("_spawn_start_finish_dressing()", stage)
        streamer = read("scripts/world_streamer.gd")
        self.assertIn("stage._spawn_stage_dressing(", streamer)

    def test_scenery_uses_clustered_density(self):
        stage = read("scripts/rally_stage.gd")
        self.assertIn("StageDressing.cluster_factor(distance, track.terrain_seed)", stage)
        self.assertIn("attempt_chance * cluster", stage)

    def test_crowd_scene_composes_people_camp_and_flashes(self):
        Crowd_scene = read("scenes/props/spectator_crowd.tscn")
        for token in ("spectator_person.tscn", "camera_flash.tscn", "camper.tscn",
                      "camper_tent.tscn", "campfire.tscn", "spectator_crowd.gd"):
            self.assertIn(token, Crowd_scene, token)
        Crowd = read("scripts/track/spectator_crowd.gd")
        for token in ("_flash_timers", "_photographers", "Campfire/FireLight", "func setup(", "_arm_people"):
            self.assertIn(token, Crowd, token)
        person_scene = read("scenes/props/spectator_person.tscn")
        for token in ("spectator_person.gd", "Hitbox", "CapsuleShape3D"):
            self.assertIn(token, person_scene, token)
        person = read("scripts/track/spectator_person.gd")
        for token in (
            "func crush(", "splatter_blood", "BloodFx.spray",
            'set_deferred("monitoring", false)', "_throw_onto_road", "_add_puddle",
            "blood_puddle.gdshader",
            'set_deferred("monitoring", true)',
            'set_deferred("monitorable", true)',
        ):
            self.assertIn(token, person, token)
        self.assertNotIn("_hitbox.monitoring =", person)
        self.assertNotIn("_hitbox.monitorable =", person)
        blood = read("scripts/effects/rally_blood_fx.gd")
        for token in (
            "func add_splat(", "func spray(", "car_blood.gdshader", "burst_scene",
            "BloodLayer", "Decal", "GPUParticlesCollisionBox3D", "BloodGlassSmear",
            "ensure_particle_blocker",
        ):
            self.assertIn(token, blood, token)
        self.assertNotIn('"glass"', blood)
        self.assertNotIn('"window"', blood)
        burst = read("scenes/effects/blood_burst.tscn")
        self.assertIn("GPUParticles3D", burst)
        self.assertIn("inherit_velocity_ratio", burst)
        self.assertIn("collision_mode", burst)
        self.assertIn("COLLISION_HIDE_ON_CONTACT", read("scripts/effects/rally_blood_burst.gd"))
        self.assertIn("inherit_velocity_ratio", read("scripts/effects/rally_blood_burst.gd"))
        self.assertIn("rally_blood_fx.gd", read("scenes/effects/blood_stains.tscn"))
        self.assertIn("@export", person)
        shader = read("shaders/car_blood.gdshader")
        self.assertIn("uniform vec3 splat_pos[8];", shader)
        self.assertNotIn("uniform vec3 splat_pos[8] =", shader)
        # Люди и вспышки — текстуры-файлы, которые можно перерисовать.
        for name in ("spectator_red", "spectator_yellow", "spectator_blue",
                     "spectator_green", "spectator_orange", "spectator_white", "camera_flash"):
            self.assertTrue((ROOT / "textures" / "sprites" / f"{name}.png").is_file(), name)

    def test_helicopter_is_a_scene_with_script_only_animating(self):
        heli_scene = read("scenes/props/helicopter.tscn")
        for token in ("helicopter.gd", "Rotor", "Beacon", "SearchCone", "Searchlight"):
            self.assertIn(token, heli_scene, token)
        heli = read("scripts/track/helicopter.gd")
        self.assertNotIn("BoxMesh.new()", heli)
        self.assertNotIn("_make_person", read("scripts/track/spectator_crowd.gd"))

    def test_spawn_layout_exposes_dressing_switches(self):
        layout = read("scripts/data/rally_spawn_layout.gd")
        for name in (
            "stage_dressing", "spectator_spacing", "spectator_max_spots",
            "spectator_crowd_size", "roadside_fans", "roadside_fan_spacing",
            "roadside_fan_max", "roadside_fan_keep_chance", "roadside_fan_eager_chance",
            "helicopter", "corner_fence", "corner_fence_prop_id", "corner_fence_offset",
            "corner_fence_before", "corner_fence_after", "corner_fence_collisions",
        ):
            self.assertIn(f"var {name}", layout, name)


class CornerFenceTest(unittest.TestCase):
    def test_fence_is_one_continuous_chain(self):
        stage = read("scripts/rally_stage.gd")
        fence = stage.split("func _dressing_corner_fence", 1)[1].split("\nfunc ", 1)[0]
        # Шаг укладки — длина модуля из самой сцены забора, не константа в коде.
        self.assertIn("mesh.get_aabb().size.x", fence)
        # Секция тянется по хорде между двумя точками грунта, как у отбойника.
        self.assertIn("GuardrailPlacement.offset_point(", fence)
        self.assertIn("transforms.append(_fence_span_transform(a, b, module))", fence)
        self.assertIn("visibility_range_end = cfg.corner_fence_visibility_range", fence)
        self.assertIn("mesh.get_aabb().transformed(transforms[0])", fence)
        self.assertIn("local_transform.origin -= visual_origin", fence)
        self.assertIn("visual.position = visual_origin", fence)
        # Не залезаем на обочину соседнего витка шпильки.
        self.assertIn("_guardrail_span_is_clear(", fence)
        # Где уже стоит отбойник, второй барьер в тот же ряд не ставим.
        self.assertIn("cfg.corner_fence_skip_guardrail", fence)
        self.assertIn("GuardrailPlacement.outer_side(", fence)
        span = stage.split("func _fence_span_transform", 1)[1].split("\nfunc ", 1)[0]
        # Y остаётся вертикальной: стойки не заваливаются на подъёме.
        self.assertIn("Basis(delta / maxf(0.1, module), Vector3.UP, across)", span)
        self.assertIn("Vector3.FORWARD", span)

    def test_fence_was_not_rewritten_as_tape(self):
        stage = read("scripts/rally_stage.gd")
        for gone in ('"bunting_post"', '"bunting_tape"', '"safety_net"', "tape_colors"):
            self.assertNotIn(gone, stage, gone)

    def test_fence_prop_is_an_editable_scene_with_posts(self):
        scene = read("scenes/props/wooden_fence.tscn")
        for token in (
            "Mesh_rail_top", "Mesh_rail_low", "Mesh_post_a", "Mesh_post_b",
            "Mesh_post_c", "FenceShape", "StaticBody3D",
        ):
            self.assertIn(token, scene, token)
        # Перекладины идут по локальной X — по ней и режется шаг укладки.
        self.assertIn("size = Vector3(2.6, 0.14, 0.08)", scene)


class SafetyNetPropTest(unittest.TestCase):
    """Сетка безопасности — один самодостаточный модуль на поворот.

    Раньше это была одиночная панель 1×1 м, которую код растягивал по Z, а
    рядом ставились отдельные колышки и лента. Теперь это такая же секция,
    как забор и отбойник: одна сцена, длина по локальной X, стойки внутри.
    """

    def test_net_is_one_section_along_local_x(self):
        scene = read("scenes/props/safety_net.tscn")
        # Полотно и планки идут по локальной X — по ней секция тянется в заезде.
        self.assertIn("size = Vector3(3, 0.95, 0.02)", scene)
        self.assertIn("size = Vector3(3, 0.08, 0.08)", scene)
        for post in ("Mesh_post_a", "Mesh_post_b", "Mesh_post_c"):
            self.assertIn(post, scene, post)
        # Стойки по краям на 1.455: соседние секции стыкуются вплотную, а
        # AABB по X остаётся ровно 3 м — это и есть шаг укладки в заезде.
        self.assertIn("-1.455, 0.6, 0", scene)
        self.assertIn("1.455, 0.6, 0", scene)
        # Старой одиночной панели, которую приходилось масштабировать, нет.
        self.assertNotIn('name="Panel"', scene)
        for token in ("StaticBody3D", "BoxShape3D", "collision_layer = 2"):
            self.assertIn(token, scene, token)

    def test_net_is_a_library_prop_that_aligns_to_the_road(self):
        library = read("data/stage/default_prop_library.tres")
        self.assertIn("res://scenes/props/safety_net.tscn", library)
        block = library.split('id = "safety_net"', 1)[1].split("[sub_resource", 1)[0]
        self.assertIn("weight = 0.0", block)
        self.assertIn("align_to_road = true", block)
        self.assertIn("random_yaw = false", block)

    def test_net_can_replace_the_fence(self):
        layout = read("scripts/data/rally_spawn_layout.gd")
        lines = layout.splitlines()
        index = next(
            i for i, line in enumerate(lines) if "var corner_fence_prop_id" in line
        )
        hint = "\n".join(lines[max(0, index - 5):index])
        self.assertIn("safety_net", hint)
        self.assertIn("wooden_fence", hint)
        stage = read("scripts/rally_stage.gd")
        fence = stage.split("func _dressing_corner_fence", 1)[1].split("\nfunc ", 1)[0]
        # Шаг укладки читается из сцены пропса, а не зашит под забор.
        self.assertIn("mesh.get_aabb().size.x", fence)


if __name__ == "__main__":
    unittest.main()
