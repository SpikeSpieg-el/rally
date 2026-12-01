"""Open-world data, authoring, and integration checks (no Godot required)."""
import math
from pathlib import Path
import re
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'tools'))
import author_openworld_countryside as country
import author_openworld_landscape as landscape


class OpenWorldLandscapeTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.track = (ROOT / 'data/tracks/stage_openworld.tres').read_text()
        cls.samples = {name: country.sample_written(str(ROOT / 'data/tracks' /
                       ('stage_openworld_%s.tres' % name))) for name in country.ORDER}
        cls.river = country.sample_written(str(ROOT / 'data/tracks/stage_openworld_river.tres'))

    def test_keeps_all_roads_and_free_world(self):
        extras = re.search(r'^extra_road_curves = (.*)$', self.track, re.M).group(1)
        self.assertEqual(extras.count('ExtResource('), 38)
        for name in country.ORDER:
            self.assertIn('stage_openworld_%s.tres' % name, self.track)
        for field in ('free_roam = true', 'spawn_route_markers = false',
                      'spawn_checkpoints = false', 'countryside_terrain = true'):
            self.assertIn(field, self.track)

    def test_bridges_are_real_crossings_on_different_roads(self):
        bridges = landscape.bridge_crossings(self.samples, self.river)
        self.assertEqual(len(bridges), 3)
        self.assertEqual(len({name for name, _, _ in bridges}), 3)
        self.assertEqual(self.track.count('use_world_anchor = true'), len(bridges))
        for name, along, point in bridges:
            self.assertGreater(along, 0)
            self.assertLess(min(math.dist(point[:2], p[:2]) for p in self.river), 1.1)
            self.assertLess(min(math.dist(point[:2], p[:2]) for p in self.samples[name]), 1.1)
            water = min(self.river, key=lambda p: math.dist(point[:2], p[:2]))[2]
            self.assertGreater(point[2] - water, 3.0)

    def test_lakes_are_between_roads_not_cut_into_them(self):
        points = [p for road in self.samples.values() for p in road[::4]]
        for x, z, rx, rz in landscape.LAKES:
            distance = min(math.hypot((p[0] - x) / rx, (p[1] - z) / rz) for p in points)
            self.assertGreater(distance, 1.3, 'lake overlaps a road')
        self.assertEqual(self.track.count('water = true'), 3)

    def test_authoring_is_idempotent_and_keeps_network(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / 'data/tracks').mkdir(parents=True)
            (root / 'data/stage').mkdir(parents=True)
            with patch.object(landscape, 'ROOT', root):
                first = landscape.apply_landscape(self.track, self.samples)
                second = landscape.apply_landscape(first, self.samples)
            self.assertEqual(first, second)
            self.assertEqual(first.count('id="Land_Bridge_'), 3)
            self.assertEqual(first.count('id="Land_Lake_'), 3)
            self.assertEqual(first.count('id="land_river"'), 1)

    def test_world_profile_is_rolling_not_flat_or_spiky(self):
        heights = []
        for x in range(-2200, 2201, 50):
            for z in range(-1800, 1801, 50):
                height = country.terrain(x, z)
                heights.append(height)
                self.assertLess(abs(country.terrain(x + 1, z) - height), 0.1)
                self.assertLess(abs(country.terrain(x, z + 1) - height), 0.1)
        self.assertGreater(max(heights) - min(heights), 15)

    def test_dense_forests_are_spatial_and_stream_independently(self):
        config = (ROOT / 'data/stage/openworld_scenery.tres').read_text()
        self.assertIn('world_forest = true', config)
        self.assertGreaterEqual(sum(1 for spot in country.BIOME_SPOTS if spot[3] == 0), 6)
        stream = (ROOT / 'scripts/world_streamer.gd').read_text()
        self.assertIn('if job.kind == "forest":\n\t\t_decor_busy = true', stream)
        stage = (ROOT / 'scripts/rally_stage.gd').read_text()
        forest = stage.split('func _spawn_world_forest(', 1)[1].split('\nfunc ', 1)[0]
        for needle in ('cfg.biome_zone_at', 'world_streamer.terrain_height',
                       '_lake_blocks', 'river_network.blocks', '_add_prop_colliders',
                       'await stream_clock.tick'):
            self.assertIn(needle, forest)

    def test_sparse_indices_never_span_curve_boundaries(self):
        source = (ROOT / 'scripts/road_network.gd').read_text()
        self.assertIn('for road_range in net.curve_ranges:', source)
        self.assertIn('mini(i + SPARSE_STRIDE, road_range.y)', source)
        refine = source.split('# Refine against the original', 1)[1].split('\nfunc ', 1)[0]
        self.assertIn('if boundary_segments.has(i):\n\t\t\tcontinue', refine)
        self.assertIn('reader._sparse_ends = _sparse_ends', source)

    def test_editor_selects_roads_without_replacing_primary(self):
        source = (ROOT / 'addons/rally_track_studio/studio.gd').read_text()
        self.assertIn('next_curve = roads[selected_road_index]', source)
        self.assertNotRegex(source, r'track\.road_curve\s*=(?!=)')
        for name in ('select_road', 'add_road_branch', 'apply_terrain_patches', 'set_free_roam'):
            self.assertIn('func %s(' % name, source)
        self.assertIn('track.free_roam):\n\t\treturn markers', source)
        self.assertIn('undo.add_undo_method(self, "apply_terrain_patches", track, before)', source)


if __name__ == '__main__':
    unittest.main()
