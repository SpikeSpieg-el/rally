"""Regression contracts for route-wide work and live graphics application.

No FPS claims: actual scheduler/renderer checks are in the paired .gd tests.
"""
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


def function(source, name):
    body = re.split(r"\n(?:static )?func " + re.escape(name) + r"\(", source, maxsplit=1)[1]
    return re.split(r"\n(?:static )?func ", body, maxsplit=1)[0]


class NorthArcPerformance(unittest.TestCase):
    def test_chunk_dressing_never_resamples_the_whole_route(self):
        stage = read("scripts/rally_stage.gd")
        chunk = function(stage, "_spawn_stage_dressing")
        for expensive in ("_dressing_samples()", "StageDressing.fog_distances(",
                          "StageDressing.roadside_fans(", "StageDressing.powerline_ranges(",
                          "StageDressing.select_spectator_corners(", "_power_pole_arm_height()"):
            self.assertNotIn(expensive, chunk)
        prepare = function(stage, "_prepare_dressing_plan")
        self.assertIn("if _dressing_plan_ready", prepare)
        self.assertIn("StageDressing.fog_distances(", prepare)
        self.assertIn("StageDressing.roadside_fans(", prepare)
        self.assertIn("for fog_distance in _dressing_fog:", chunk)

    def test_route_plan_invalidates_even_without_generated_nodes(self):
        clear = function(read("scripts/rally_stage.gd"), "_clear_generated")
        self.assertLess(clear.index("_dressing_plan_ready = false"), clear.index("if generated == null:"))
        self.assertIn("_dressing_corners_ready = false", clear)
        self.assertIn("_dressing_fans.clear()", clear)
        self.assertIn("_dressing_fog.clear()", clear)

    def test_plan_is_prepared_before_streaming_starts(self):
        stage = read("scripts/rally_stage.gd")
        build = function(stage, "_build_world_async")
        self.assertLess(build.index("_prepare_dressing_plan()"), build.index("await world_streamer.initialize"))

    def test_terrain_wait_no_longer_serializes_all_geometry(self):
        source = read("scripts/world_streamer.gd")
        lanes = function(source, "_job_can_start")
        self.assertIn('"road":\n\t\t\treturn not _road_busy', lanes)
        self.assertIn('"terrain":\n\t\t\treturn not _terrain_busy', lanes)
        self.assertIn("return not _decor_busy", lanes)
        process = function(source, "_process")
        self.assertIn("_job_can_start(_pending[i])", process)
        self.assertNotIn("if not _busy:\n", process)
        self.assertIn("return _road_busy or _terrain_busy", source)

    def test_inflight_tile_is_not_reenqueued_by_replan(self):
        source = read("scripts/world_streamer.gd")
        self.assertIn("if not tiles.has(key) and key != _terrain_key:", function(source, "_request"))
        run = function(source, "_run_job")
        self.assertLess(run.index("_terrain_key = job.key"), run.index("await _build_tile(job.key)"))
        self.assertIn("not _job_can_start(_pending[index])", run)
        self.assertIn("while _busy:", function(source, "prepare_for_restart"))

    def test_shadow_atlas_and_anisotropy_reach_live_renderer(self):
        settings = read("scripts/ui/game_settings.gd")
        display = function(settings, "apply_display")
        self.assertIn("RenderingServer.directional_shadow_atlas_set_size(", display)
        self.assertIn("viewport.anisotropic_filtering_level =", display)
        self.assertIn("viewport.scaling_3d_scale = effective_scale", display)
        self.assertIn('"Низкое", "Среднее", "Высокое", "Выкл"', settings)
        self.assertIn("0, 3)", function(settings, "shadow_quality"))

    def test_saved_desktop_settings_and_bilinear_slider_are_active(self):
        settings = read("scripts/ui/game_settings.gd")
        startup = function(settings, "apply_platform_defaults")
        self.assertIn("if not is_low_power_runtime():\n\t\tapply_display(viewport)", startup)
        self.assertIn("_scaling_scale.editable = true", function(settings, "_sync_all"))
        self.assertIn("_scaling_scale.editable = true", function(settings, "_on_scaling_changed"))

    def test_physics_change_is_explicit_and_symmetric_not_ai_only(self):
        settings = read("scripts/ui/game_settings.gd")
        self.assertIn('"Частота физики"', settings)
        self.assertIn("Engine.physics_ticks_per_second = physics_hz()", function(settings, "apply_display"))
        preset = function(settings, "_on_quality_changed")
        self.assertIn('_write("physics_hz", 60 if index == 0 else 120)', preset)
        self.assertIn('_write("shadow_quality", [3, 0, 1][index])', preset)
        self.assertIn('"physics_hz"', settings.split("const GRAPHICS_KEYS:", 1)[1])

    def test_quality_overrides_restore_authored_flags_and_cover_new_chunks(self):
        graphics = read("scripts/ui/race_graphics.gd")
        for field in ("glow_enabled", "ssao_enabled", "ssil_enabled", "ssr_enabled", "volumetric_fog_enabled"):
            self.assertIn(field, graphics)
        self.assertIn("geometry.set_meta(BASE, int(geometry.cast_shadow))", graphics)
        self.assertIn("light.set_meta(BASE, light.shadow_enabled)", graphics)
        self.assertIn("bool(light.get_meta(BASE)) and shadows", graphics)
        stage = read("scripts/rally_stage.gd")
        self.assertIn("RaceGraphics.apply(self)", function(stage, "apply_graphics_settings"))
        self.assertIn("RaceGraphics.apply(chunk)", function(stage, "apply_chunk_graphics"))
        self.assertIn("stage.apply_chunk_graphics(root)", function(read("scripts/world_streamer.gd"), "_run_decor"))

    def test_retro_sliders_reach_screen_and_existing_world_materials(self):
        screen = read("scripts/effects/rally_screen_look.gd")
        apply = function(screen, "apply_user_settings")
        for key in ("retro_strength", "retro_resolution_height", "retro_vertex_snap", "retro_color_bits", "retro_dithering"):
            self.assertIn(key, apply)
        self.assertIn("_user_look_base", apply)
        self.assertIn("_user_low_quality", apply)
        self.assertNotIn("render_quality()", function(screen, "_apply_material"))
        stage = function(read("scripts/rally_stage.gd"), "apply_ps1_setting")
        self.assertIn("screen.apply_user_settings()", stage)
        self.assertIn("screen.write_settings(settings)", stage)
        self.assertIn("shader_material.set_shader_parameter(\"vertex_snap\"", stage)
        self.assertIn("and not screen_bound", stage)

    def test_north_arc_drive_covers_props_at_30_simulated_fps(self):
        drive = read("tests/streaming_drive.gd")
        for token in ("--north-arc", "--fps30", "stage_north_arc.tres", "along + 200.0", "missing_props > 0"):
            self.assertIn(token, drive)


if __name__ == "__main__":
    unittest.main()
