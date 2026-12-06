"""Source contracts + bounding-box proof; runtime coverage lives in .gd tests.

These checks are NOT measurements of frame time or game FPS.
"""
from pathlib import Path
import math
import random
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


def function(source, name):
    return re.split(r"\n(?:static )?func ", source.split("func " + name + "(", 1)[1])[0]


class StreamingVisualBudget(unittest.TestCase):
    def test_authored_tracks_get_the_same_lookahead_and_start_decor(self):
        source = read("scripts/world_streamer.gd")
        request = function(source, "_request")
        self.assertNotIn("stage.track.procedural", request)
        self.assertIn("LIVE_LOOKAHEAD_SECONDS", request)
        prime = function(source, "initialize")
        self.assertEqual(prime.count("_request(start, LOAD_RADIUS)"), 2)
        self.assertIn('"Подготовка объектов перед стартом…"', prime)

    def test_ai_cannot_promote_offscreen_props_ahead_of_player_props(self):
        source = read("scripts/world_streamer.gd")
        request = function(source, "_request")
        self.assertLess(request.index("_player_decor_priorities[id] ="),
                        request.index('stage.get_node_or_null("AiRace")'))
        for func in (request, function(source, "_run_job")):
            self.assertIn("_player_decor_priorities.get(id, BACKGROUND_DECOR_PRIORITY)", func)
        self.assertIn("_player_forest_priorities.get(key, BACKGROUND_DECOR_PRIORITY)",
                      function(source, "_build_tile"))
        self.assertIn('"kind": "decor"', function(source, "_run_job"))
        # Distant trees/guardrails still get collision, only their priority changes.
        self.assertNotIn("if not _priming and _player_decor_priorities.has(id)", source)

    def test_suspended_parent_is_not_retired_or_requeued(self):
        request = function(read("scripts/world_streamer.gd"), "_request")
        self.assertIn("key != _forest_key", request)
        self.assertIn("if id != _decor_id and not _wanted_roads.has(id)", request)
        self.assertIn("if key != _forest_key and not _wanted_tiles.has(key)", request)

    def test_wheels_keep_one_explicit_raycast_after_steering(self):
        wheel = read("scripts/gevp/wheel.gd")
        self.assertIn("enabled = false", function(wheel, "initialize"))
        force = function(wheel, "process_forces")
        self.assertEqual(force.count("force_raycast_update()"), 1)
        self.assertLess(force.index("force_raycast_update()"), force.index("has_ground_contact()"))
        vehicle = function(read("scripts/gevp/vehicle.gd"), "_physics_process")
        self.assertLess(vehicle.index("process_steering(delta)"), vehicle.index("process_forces(delta)"))

    def test_uniform_contacts_skip_projection_but_sections_and_zones_do_not(self):
        contact = function(read("scripts/rally_stage.gd"), "surface_contact")
        self.assertIn("not track.route_sections.is_empty()", contact)
        self.assertIn("not grass and s_fx().grip_zones_enabled", contact)
        self.assertIn("network != null and needs_along else 0.0", contact)
        self.assertIn("surface_state.imprint(p, kind, load_ratio, slip, speed, delta)", contact)

    def test_contact_sampling_no_longer_allocates_a_weight_dictionary(self):
        source = read("scripts/road_surface.gd")
        self.assertNotIn("_weights(point)", function(source, "sample"))
        imprint = function(source, "imprint")
        self.assertLess(imprint.index('var slip_work := _p('), imprint.index("for key in weights:"))

    def test_sparse_bucket_bound_never_discards_a_better_chord(self):
        source = read("scripts/road_network.gd")
        self.assertIn("_sparse_cell_distance_squared(bucket, x, z) >= best_squared",
                      function(source, "_sparse_sample"))
        bound = function(source, "_sparse_cell_distance_squared")
        self.assertIn("SPARSE_CELL - SPARSE_STRIDE", bound)
        self.assertIn("SPARSE_CELL + SPARSE_STRIDE * 2.0", bound)
        rng = random.Random(451)
        # Chords are <= 8 m and indexed by their midpoint; include negative
        # coordinates, cell seams and far/off-road queries.
        for _ in range(10000):
            mx, mz = rng.uniform(-2000, 2000), rng.uniform(-2000, 2000)
            angle, length = rng.uniform(-math.pi, math.pi), rng.uniform(0, 8)
            sx, sz = math.cos(angle) * length, math.sin(angle) * length
            ax, az = mx - sx / 2, mz - sz / 2
            x, z = mx + rng.uniform(-100, 100), mz + rng.uniform(-100, 100)
            t = max(0, min(1, ((x - ax) * sx + (z - az) * sz) / max(length**2, 1e-20)))
            actual = (x - ax - sx * t)**2 + (z - az - sz * t)**2
            low_x, low_z = math.floor(mx / 64) * 64 - 8, math.floor(mz / 64) * 64 - 8
            dx = x - max(low_x, min(x, low_x + 80))
            dz = z - max(low_z, min(z, low_z + 80))
            self.assertLessEqual(dx * dx + dz * dz, actual + 1e-8)


if __name__ == "__main__":
    unittest.main()
