"""Cabin routing contracts and numeric regression for Godot's legacy limiter.

This is not a rendering/listening test. Runtime bus checks: cabin_mix.gd.
"""
from pathlib import Path
import math
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


def function(source, name):
    return re.split(r"\n(?:static )?func ", source.split("func " + name + "(", 1)[1])[0]


def db(value):
    return 10 ** (value / 20)


def legacy_limiter(value, threshold, ceiling, soft_clip):
    # Godot servers/audio/effects/audio_effect_limiter.cpp:
    # makeup = db_to_linear(ceiling - threshold), followed by soft clip + cap.
    amplitude = abs(value) * db(ceiling - threshold)
    sc = -soft_clip
    if amplitude > db(sc):
        over = 20 * math.log10(amplitude) - ceiling
        multiplier = abs((ceiling - sc) / (ceiling + 25 - sc))
        amplitude = db(sc) + db(over * multiplier)
    return math.copysign(min(db(ceiling), amplitude), value)


def authored_limiters():
    source = read("default_bus_layout.tres")
    result = []
    for block in source.split('[sub_resource type="AudioEffectLimiter"')[1:]:
        block = block.split("\n[", 1)[0]
        values = {key: float(value) for key, value in re.findall(
            r"^(ceiling_db|threshold_db|soft_clip_db) = ([-.\d]+)$", block, re.M)}
        result.append(values)
    return result


class CabinMix(unittest.TestCase):
    def test_all_authored_safety_limiters_have_unity_gain(self):
        effects = authored_limiters()
        self.assertEqual(len(effects), 3)
        for effect in effects:
            self.assertEqual(effect["threshold_db"], effect["ceiling_db"])
            self.assertEqual(effect["soft_clip_db"], 0)
            for value in (0, 0.001, -0.01, 0.1, -0.3, 0.5):
                self.assertAlmostEqual(legacy_limiter(value, effect["threshold_db"],
                    effect["ceiling_db"], effect["soft_clip_db"]), value)
            for value in (1, -1, 10, -10):
                self.assertLessEqual(abs(legacy_limiter(value, effect["threshold_db"],
                    effect["ceiling_db"], effect["soft_clip_db"])), db(effect["ceiling_db"]))

    def test_repro_old_vehicle_master_chain_boosted_quiet_audio_14db(self):
        sample = 0.01
        old = legacy_limiter(legacy_limiter(sample, -10, -3, 2), -8, -1, 2)
        self.assertAlmostEqual(20 * math.log10(old / sample), 14)
        new = legacy_limiter(legacy_limiter(sample, -3, -3, 0), -1, -1, 0)
        self.assertAlmostEqual(new, sample)

    def test_safe_signal_preserves_crest_instead_of_flattening_peaks(self):
        signal = [0.25 * math.sin(i * 2 * math.pi / 128) for i in range(128)]
        new = [legacy_limiter(legacy_limiter(x, -3, -3, 0), -1, -1, 0) for x in signal]
        old = [legacy_limiter(legacy_limiter(x, -10, -3, 2), -8, -1, 2) for x in signal]
        self.assertLess(max(abs(x - y) for x, y in zip(signal, new)), 1e-12)
        self.assertGreater(sum(abs(x) >= db(-1) - 1e-6 for x in old), 0)
        self.assertEqual(sum(abs(x) >= db(-1) for x in new), 0)

    def test_runtime_and_radio_fallback_cannot_restore_makeup_gain(self):
        audio = read("scripts/audio/rally_audio.gd")
        config = function(audio, "configure_safety_limiter")
        self.assertIn("limiter.threshold_db = ceiling", config)
        self.assertIn("limiter.soft_clip_db = 0.0", config)
        self.assertIn("configure_safety_limiter(effect, ceiling)", function(audio, "ensure_buses"))
        radio = function(read("scripts/radio/rally_radio.gd"), "_ensure_bus")
        self.assertIn("limiter.threshold_db = ceiling_db", radio)
        self.assertNotIn("limiter.threshold_db = -10", radio)

    def test_cabin_buses_send_through_original_user_channels(self):
        source = read("scripts/audio/rally_audio.gd")
        cabin = function(source, "_ensure_cabin_buses")
        self.assertIn('_ensure_bus(bus_name, String(bus_for(channel)))', cabin)
        self.assertIn("AudioEffectEQ6.new()", cabin)
        self.assertIn("if found:\n\t\t\tcontinue", cabin)
        self.assertIn('"Rally Cabin EQ"', cabin)
        self.assertNotIn('"Master"', cabin)
        self.assertNotIn("AudioEffectDistortion", cabin)
        self.assertNotIn("AudioEffectCompressor", cabin)

    def test_interior_source_space_is_stable_and_reversible(self):
        source = function(read("scripts/audio/rally_audio.gd"), "apply_vehicle_view")
        for token in ("VIEW_BASE", "VIEW_MODE", "base.attenuation", "base.pan", "base.filter_db",
                      "ATTENUATION_DISABLED", "player.panning_strength = 0.15",
                      "player.attenuation_filter_db = 0.0", 'bool(car.get("external_control"))'):
            self.assertIn(token, source)
        self.assertNotIn("_save", source)
        self.assertNotIn("ensure_buses", source)

    def test_engine_noise_events_and_impacts_use_new_routing(self):
        source = read("scripts/engine_sound.gd")
        self.assertIn("_update_view_mix()", function(source, "_process"))
        mix = function(source, "_update_view_mix")
        for token in ('"engine", true', '_road_player, car, "surface", true',
                      '_spray_player, car, "surface", true', '"wind", true', '"effects", true'):
            self.assertIn(token, mix)
        impacts = function(read("scripts/effects/car_impact_fx.gd"), "_process")
        self.assertIn('apply_vehicle_view(player, _car, "impacts")', impacts)
        self.assertIn('apply_vehicle_view(_scrape_player, _car, "impacts")', impacts)
        self.assertNotIn('"impacts", true', impacts)  # preserve point direction


if __name__ == "__main__":
    unittest.main()
