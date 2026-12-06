"""Wiring contracts only; runtime policy checks: combative_rivals_audio.gd."""
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


def function(source, name):
    return re.split(r"\n(?:static )?func ", source.split("func " + name + "(", 1)[1])[0]


class CombativeRivalsAudio(unittest.TestCase):
    def test_factory_field_is_more_combative_without_pace_cheats(self):
        source = read("scripts/ai/ai_rival_profile.gd")
        self.assertIn("out[i].aggression = 0.45 + out[i].aggression * 0.55", source)
        for old in (0.15, 0.3, 0.55, 0.85):
            new = 0.45 + old * 0.55
            self.assertGreater(new, old)
            self.assertLessEqual(new, 1.0)

    def test_defence_has_overlap_recovery_road_and_cooldown_guards(self):
        source = read("scripts/ai/ai_rival.gd")
        block = function(source, "_defensive_line")
        for guard in ("_recovery > 0.0", "limit < 2.2", "absf(turn) >= 0.12",
                      "< 11.0", "gap >= 12.0", "profile.aggression < 0.55",
                      "_defend_cooldown > 0.0", '_passing_lane(traffic, limit, -candidate, candidate)',
                      'bool(other.get("finished", false))'):
            self.assertIn(guard, block)
        self.assertIn("_defend_hold = 1.4", block)
        self.assertIn("_defend_cooldown = 4.0", block)
        self.assertIn("_defend_hold = 0.0", function(source, "reset"))
        update = function(source, "update")
        self.assertIn('state = "Закрывает калитку"', update)
        for cheat in ("apply_force", "linear_velocity =", "global_transform =", "s +="):
            self.assertNotIn(cheat, block + update)

    def test_attacks_reconsider_faster_without_bypassing_occupancy(self):
        source = read("scripts/ai/ai_player_tactics.gd")
        self.assertIn("_rng.randf_range(0.35, 0.75)", source)
        self.assertIn("var required := 1.5 + _profile.caution * 2.0", source)
        self.assertIn("_cooldown = 0.8 + _profile.caution * 1.2", source)
        rival = read("scripts/ai/ai_rival.gd")
        self.assertIn("if is_equal_approx(safe_lane, candidate):", rival)
        self.assertIn("for horizon: float in [0.0, 0.6, 1.2, 2.0]:", rival)

    def test_scrape_uses_relative_point_velocity_not_vehicle_speed(self):
        source = function(read("scripts/rally_car.gd"), "_update_damage_visual")
        self.assertIn("state.get_contact_local_velocity_at_position(best)", source)
        self.assertIn("- state.get_contact_collider_velocity_at_position(best)", source)
        self.assertIn("var tangent: Vector3 = contact_velocity - best_into * contact_velocity.dot(best_into)", source)
        self.assertIn("var slide_speed: float = tangent.length()", source)
        self.assertIn("impact_fx.scrape(point_world, best_into, slide_speed, contact_velocity)", source)
        # A fixed wall still uses the same relative-speed path, not a car-only hack.
        self.assertNotIn("collider is RallyCar", source)

    def test_scrape_quieter_without_removing_sound_or_sparks(self):
        config = read("scripts/data/rally_impact_fx_config.gd")
        self.assertIn("var scrape_volume_db: float = -12.0", config)
        source = read("scripts/effects/car_impact_fx.gd")
        self.assertIn("else scrape_stream()", source)
        self.assertIn("tuning.scrape_volume_db + _audio_trim()", source)
        self.assertIn("_scrape_sparks.emitting = spark_on", source)
        trim = function(source, "_audio_trim")
        self.assertIn("return -6.0", trim)
        self.assertIn('vehicle_view_trim(_car, "impacts")', trim)

    def test_all_local_vehicle_layers_have_interior_headroom(self):
        source = read("scripts/engine_sound.gd")
        for layer in ("engine", "surface", "wind", "effects"):
            self.assertIn(f'AudioSettingsType.vehicle_view_trim(car, "{layer}")', source)
        # Road and slip spray are separate players, both must be reduced.
        self.assertEqual(source.count('vehicle_view_trim(car, "surface")'), 2)
        self.assertIn("player.max_db = 0.0", source)
        impacts = read("scripts/effects/car_impact_fx.gd")
        self.assertIn("player.max_db = 0.0", impacts)
        settings = function(read("scripts/audio/rally_audio.gd"), "vehicle_view_trim")
        self.assertIn('bool(car.get("external_control"))', settings)
        self.assertNotIn("AudioServer.", settings)
        self.assertNotIn("_save", settings)


if __name__ == "__main__":
    unittest.main()
