"""Structural regression budgets, not a substitute for in-engine profiling."""
from pathlib import Path
import re
import unittest

from tools.ai_scene_budget import COSMETIC_ROOTS, ROOT, scene_budget


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


def function(source, name):
    return re.split(r"\n(?:static )?func ", source.split("func " + name + "(", 1)[1])[0]


class AiPerformanceContracts(unittest.TestCase):
    def test_interior_budget_keeps_every_physics_node(self):
        prepare = function(read("scripts/rally_car.gd"), "prepare_external_visuals")
        for name in COSMETIC_ROOTS:
            self.assertIn(f'"{name}"', prepare)
        for scene in sorted((ROOT / "scenes").glob("rally_car*.tscn")):
            with self.subTest(scene=scene.name):
                budget = scene_budget(scene)
                self.assertEqual(budget["physics_before"], budget["physics_after"])
                self.assertLessEqual(budget["nodes_after"], 40)
                self.assertLessEqual(budget["meshes_after"], 18)
                self.assertGreater(budget["meshes_before"], 80)
        driver = function(read("scripts/ai/ai_vehicle_driver.gd"), "build")
        self.assertLess(driver.index("car.prepare_external_visuals()"), driver.index("add_child(car)"))
        self.assertLess(driver.index("car.apply_impact_settings"), driver.index("add_child(car)"))

    def test_cosmetics_do_not_override_physics(self):
        car = read("scripts/rally_car.gd")
        prepare = function(car, "prepare_external_visuals")
        for flag in ("subdivide_enabled", "marks_enabled", "follow_attached_parts", "shadow_enabled"):
            self.assertIn(flag + " = false", prepare)
        for physics in ("mass =", "apply_force", "linear_velocity =", "collision_mask =",
                        "grip_scale =", "freeze =", "current_gear ="):
            self.assertNotIn(physics, prepare)
        ready = function(car, "_ready")
        self.assertIn("if not external_control:\n\t\tsurface_effects =", ready)
        process = function(car, "_physics_process")
        self.assertIn("if external_control and freeze:", process)
        self.assertLess(process.index("super._physics_process(delta)"), process.index("var update_fx"))
        self.assertIn("external_detail and _external_fx_clock >= 0.05", process)
        driver = read("scripts/ai/ai_vehicle_driver.gd")
        self.assertIn("marks.fx.chunk_count = 2", driver)
        self.assertIn("marks.fx.chunk_size = 64", driver)
        # Only rendering/mark processing is gated; the driver never disables body processing.
        detail = function(car, "set_external_detail")
        self.assertNotIn("set_physics_process", detail)
        self.assertNotIn("freeze", detail)

    def test_remote_audio_is_one_voice_not_the_player_bank(self):
        audio = read("scripts/engine_sound.gd")
        ready = function(audio, "_ready")
        self.assertLess(ready.index("_build_remote_player()"), ready.index("_load_streams()"))
        self.assertIn("_build_remote_player()\n\t\treturn", ready)
        build = function(audio, "_build_remote_player")
        self.assertEqual(build.count("_make_player("), 1)
        self.assertNotIn("for ", build)
        self.assertNotIn("_load_streams", build)
        update = function(audio, "_update_remote_player")
        self.assertIn("_remote_clock = 0.1", update)
        self.assertIn("not car.external_detail", update)
        self.assertIn("_remote_player.stop()", update)

    def test_ai_is_budgeted_without_physics_downsampling(self):
        manager = read("scripts/ai/ai_race_manager.gd")
        self.assertIn("const THINK_INTERVAL := 0.05", manager)
        tick = function(manager, "tick")
        self.assertLess(tick.index("THINK_INTERVAL"), tick.index("rival.observe_motion"))
        self.assertNotIn("while ", tick)
        self.assertNotIn("physics_ticks_per_second", manager)
        self.assertIn("_project_indexed(local_pos, result)", function(manager, "project_player"))
        indexed = function(manager, "_project_indexed")
        self.assertIn("dx * dx + dz * dz >= best_sq", indexed)
        self.assertIn("_projection_cells[key]", indexed)
        rival = read("scripts/ai/ai_rival.gd")
        self.assertIn("_spawn_pose(aim_s, line_command, false)", function(rival, "update"))
        self.assertIn("snap_to_surface and surface_height.is_valid()", function(rival, "_spawn_pose"))

    def test_safety_cache_invalidates_on_motion_and_keeps_hold(self):
        driver = read("scripts/ai/ai_vehicle_driver.gd")
        process = function(driver, "_physics_process")
        self.assertIn("_safety_clock = 0.1", process)
        self.assertIn("distance_squared_to(_safety_position) > 36.0", process)
        self.assertIn('"is_area_ready"', process)
        self.assertIn("not _ground_ready", process)
        self.assertIn("car.freeze = true", process)
        self.assertIn("Engine.get_physics_frames() + 2", process)
        self.assertIn("_safety_position = Vector3(INF, INF, INF)", function(driver, "reset"))

    def test_streaming_requests_safety_squares_not_nine_tile_blocks(self):
        streamer = read("scripts/world_streamer.gd")
        ai = function(streamer, "_request").split('stage.get_node_or_null("AiRace")', 1)[1]
        ai = ai.split("for key in tile_priorities:", 1)[0]
        self.assertIn("range(-48, 145, 48)", ai)
        self.assertIn("point - Vector3(24.0, 0.0, 24.0)", ai)
        self.assertIn("point + Vector3(24.0, 0.0, 24.0)", ai)
        self.assertNotIn("range(-1, 2)", ai)
        # A 48 m square always needs at most four 96 m tiles, and contains the
        # 18 m readiness guard. Solver terrain resolution itself is unchanged.
        for x in range(96):
            for z in range(96):
                low = ((x - 24) // 96, (z - 24) // 96)
                high = ((x + 24) // 96, (z + 24) // 96)
                self.assertLessEqual((high[0] - low[0] + 1) * (high[1] - low[1] + 1), 4)
                for dx, dz in ((-18, -18), (-18, 18), (18, -18), (18, 18)):
                    self.assertTrue(low[0] <= (x + dx) // 96 <= high[0])
                    self.assertTrue(low[1] <= (z + dz) // 96 <= high[1])

    def test_grip_zone_contact_reuses_exact_projection(self):
        stage = read("scripts/rally_stage.gd")
        contact = function(stage, "surface_contact")
        self.assertIn("_live_surface_grip_at(p, along)", contact)
        helper = function(stage, "_live_surface_grip_at")
        self.assertNotIn("along_road(", helper)
        self.assertIn("network.along_road(p.x, p.z)", function(stage, "live_surface_grip"))
        self.assertIn("longitudinal * across * loss", helper)


if __name__ == "__main__":
    unittest.main()
