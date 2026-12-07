"""Wiring contracts for race-frame stalls; not a Windows input reproduction."""
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


def function(source, name):
    return re.split(r"\n(?:static )?func ", source.split("func " + name + "(", 1)[1])[0]


class RaceHitches(unittest.TestCase):
    def test_weather_refresh_does_not_revisit_the_entire_scene(self):
        stage = read("scripts/rally_stage.gd")
        weather = function(stage, "_configure_world")
        self.assertNotIn("RaceGraphics.apply(self)", weather)
        self.assertIn("RaceGraphics.apply(world_environment)", weather)
        self.assertIn("RaceGraphics.apply(sun_light)", weather)
        self.assertIn("RaceGraphics.apply(self)", function(stage, "apply_graphics_settings"))
        self.assertIn("RaceGraphics.apply(chunk)", function(stage, "apply_chunk_graphics"))

    def test_streamer_waits_for_sliced_dressing(self):
        streamer = function(read("scripts/world_streamer.gd"), "_run_decor")
        self.assertIn("await stage._spawn_stage_dressing(", streamer)
        self.assertIn("root, _clock)", streamer)
        self.assertLess(streamer.index("await stage._spawn_stage_dressing("),
                        streamer.index('root.set_meta("decorated", true)'))
        stage = function(read("scripts/rally_stage.gd"), "_build_world_async")
        self.assertIn("await _spawn_stage_dressing(0.0, -1.0, null)", stage)

    def test_dressing_budget_checks_and_parent_guards_cover_all_major_loops(self):
        block = function(read("scripts/rally_stage.gd"), "_spawn_stage_dressing")
        self.assertIn("stream_clock = null", block)
        self.assertEqual(block.count("await stream_clock.tick"), 5)
        self.assertEqual(block.count("not is_instance_valid(container)"), 5)
        self.assertEqual(block.count("Time.get_ticks_usec() >= slice_deadline"), 5)
        # Collision and visual builders have not been removed to avoid stalls.
        for token in ("_dressing_corner_fence(", "_dressing_multimesh(",
                      '"spectator_crowd"', '"spectator_person"', '"fog_patch"'):
            self.assertIn(token, block)

    def test_hitch_detection_uses_wall_time_without_disk_io_on_hot_path(self):
        source = read("scripts/debug/race_hitch_monitor.gd")
        sample = function(source, "sample")
        self.assertIn("if not active:", sample)
        self.assertIn("_previous_usec = -1", sample)
        self.assertIn("now_usec - previous", sample)
        self.assertIn("REPORT_INTERVAL_USEC", sample)
        self.assertNotIn("FileAccess", sample)
        self.assertNotIn("print(", sample)
        stage = function(read("scripts/rally_stage.gd"), "_process")
        self.assertIn("Time.get_ticks_usec()", stage)
        self.assertIn("not is_paused and get_window().has_focus()", stage)
        self.assertIn("if hitch_usec > 0:", stage)
        self.assertIn("world_streamer.statistics()", stage)

    def test_report_is_bounded_and_does_not_add_error_spam(self):
        source = read("scripts/debug/race_hitch_monitor.gd")
        self.assertIn('user://race_hitches.jsonl', source)
        self.assertIn("MAX_LOG_BYTES", function(source, "report"))
        self.assertIn("FileAccess.WRITE", function(source, "report"))
        self.assertIn('"frame_gap_ms"', source)
        self.assertIn('"engine"', source)
        self.assertNotIn("push_error(", source)
        self.assertNotIn("push_warning(", source)

    def test_no_engine_error_suppression_or_input_reset_workaround(self):
        for path in ("scripts/debug/race_hitch_monitor.gd", "scripts/world_streamer.gd",
                     "scripts/rally_stage.gd"):
            source = read(path)
            for forbidden in ("Input.flush_buffered_events(", "Input.parse_input_event(",
                              "Input.release_pressed_events(", "Engine.print_error_messages = false"):
                self.assertNotIn(forbidden, source)


if __name__ == "__main__":
    unittest.main()
