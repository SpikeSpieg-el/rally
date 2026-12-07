"""Open-world data, authoring, and integration checks (no Godot required)."""
import math
from pathlib import Path
import ast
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
        self.assertEqual(extras.count('ExtResource('), len(country.ORDER) - 1)
        for name in country.ORDER:
            self.assertIn('stage_openworld_%s.tres' % name, self.track)
        for field in ('free_roam = true', 'spawn_route_markers = false',
                      'spawn_checkpoints = false', 'countryside_terrain = true'):
            self.assertIn(field, self.track)

    def test_openworld_resource_enables_water_and_uses_authored_hills(self):
        self.assertIn('river = ExtResource("land_river")', self.track)
        self.assertIn('bridges = Array[ExtResource("land_bridge")]', self.track)
        self.assertIn('terrain_patches = Array[ExtResource("land_patch")]', self.track)
        self.assertIn('id="land_river"', self.track)
        self.assertIn('path="res://data/stage/openworld_river.tres"', self.track)
        bridge_uid = (ROOT / 'scripts/data/rally_bridge_placement.gd.uid').read_text().strip()
        patch_uid = (ROOT / 'scripts/data/rally_terrain_patch.gd.uid').read_text().strip()
        self.assertIn(
            f'uid="{bridge_uid}" path="res://scripts/data/rally_bridge_placement.gd"',
            self.track,
        )
        self.assertIn(
            f'uid="{patch_uid}" path="res://scripts/data/rally_terrain_patch.gd"',
            self.track,
        )
        values = dict(re.findall(r'^(\w+) = (.+)$',
                                 self.track.split('[resource]', 1)[1], re.M))
        # CountryTerrain already provides the broad plateau, escarpment and
        # river valley; a second 24 m ridged-noise layer made unrelated peaks.
        self.assertEqual(float(values['hills_height']), 4.0)
        self.assertEqual(float(values['ridge_height']), 0.0)

    def test_track_resource_keeps_its_uid(self):
        header = self.track.splitlines()[0]
        self.assertRegex(
            header,
            r'^\[gd_resource [^\]]*uid="uid://[^"]+"[^\]]*\]$',
            'сцена ссылается на ресурс по uid, а uid обязан быть ВНУТРИ '
            'скобок тега — атрибут после `]` Godot не парсит')

    def test_all_resource_headers_are_valid_godot_tags(self):
        """Ни один атрибут не висит после закрывающей скобки тега
        [gd_resource ...]: сломанный заголовок валит весь ресурс
        («Parse Error: Unexpected end of file») и все сцены, что на него
        ссылаются. Ошибка однажды проскочила мимо uid-теста."""
        paths = sorted(ROOT.glob('data/**/*.tres')) + sorted(ROOT.glob('scenes/**/*.tscn'))
        self.assertGreater(len(paths), 10)
        for path in paths:
            head = path.read_text(encoding='utf-8').splitlines()[0]
            if not head.startswith('[gd_resource') and not head.startswith('[gd_scene'):
                continue
            self.assertTrue(head.rstrip().endswith(']'),
                            '%s: атрибуты после закрывающей скобки тега: %r'
                            % (path, head[-60:]))

    def test_road_curves_keep_their_uids(self):
        import subprocess
        listed = subprocess.run(
            ['git', 'ls-files', 'data/tracks'], capture_output=True, text=True,
            cwd=str(ROOT)).stdout.split()
        for path in listed:
            if 'stage_openworld_' not in path or path.endswith('river.tres'):
                continue
            head = subprocess.run(['git', 'show', 'HEAD:' + path],
                                  capture_output=True, text=True, cwd=str(ROOT)).stdout
            match = re.search(r'uid="(uid://[^"]+)"', head)
            if not match:
                continue
            current = (ROOT / path).read_text()[:200]
            self.assertIn('uid="%s"' % match.group(1), current,
                          'кривая %s потеряла uid' % path)

    def test_bridges_are_real_crossings_on_different_roads(self):
        bridges = landscape.bridge_crossings(self.samples, self.river)
        self.assertEqual(len(bridges), 6)
        self.assertGreaterEqual(len({name for name, _, _ in bridges}), 5)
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
        self.assertEqual(self.track.count('water = true'), len(landscape.LAKES))

    def test_river_never_runs_along_a_road(self):
        conflicts = landscape.river_road_conflicts(self.samples, self.river)
        self.assertEqual(conflicts, [], 'дорога идёт в русле: %s' % conflicts)

    def test_authoring_is_idempotent_and_keeps_network(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / 'data/tracks').mkdir(parents=True)
            (root / 'data/stage').mkdir(parents=True)
            uid_dir = root / 'scripts/data'
            uid_dir.mkdir(parents=True)
            for name in ('rally_bridge_placement.gd.uid', 'rally_terrain_patch.gd.uid'):
                source = ROOT / 'scripts/data' / name
                (uid_dir / name).write_text(source.read_text())
            with patch.object(landscape, 'ROOT', root):
                first = landscape.apply_landscape(self.track, self.samples)
                second = landscape.apply_landscape(first, self.samples)
            self.assertEqual(first, second)
            self.assertEqual(first.count('id="Land_Bridge_'), 6)
            self.assertEqual(first.count('id="Land_Lake_'), len(landscape.LAKES))
            self.assertEqual(first.count('id="land_river"'), 1)

    def test_world_profile_is_rolling_not_flat_or_spiky(self):
        heights = []
        for x in range(-2200, 2201, 50):
            for z in range(-1800, 1801, 50):
                height = country.terrain(x, z)
                heights.append(height)
                self.assertLess(abs(country.terrain(x + 1, z) - height), 0.1)
                self.assertLess(abs(country.terrain(x, z + 1) - height), 0.1)
        self.assertGreater(max(heights) - min(heights), 25)
        self.assertGreater(max(heights), 10.0, 'плато городка поднято')
        self.assertLess(min(heights), -20.0, 'долина Уиндраша понижена')

    def test_engine_terrain_matches_authoring_terrain(self):
        """Формулы рельефа в движке и в авторинге — одни и те же числа."""
        gd = (ROOT / 'scripts/track/countryside_terrain.gd').read_text()
        bumps_gd = re.findall(r'_bump\(x, z, ([\d.\-eE, ]+)\)', gd)
        self.assertTrue(bumps_gd)
        bumps_py = re.findall(r'bump\(([\d.\-eE, ]+)\)', inspect_source(country.terrain))
        self.assertEqual(sorted(bumps_gd), sorted(bumps_py),
                         'рельеф движка расходится с terrain() авторинга')
        for needle in ('140.0 * sin(x / 700.0) + 60.0 * sin(x / 310.0)',
                       '-18.0 * exp(-dz * dz)',
                       '30.0 * (1.0 - smoothstep(-1550.0, -750.0, x))',
                       '2.0 * sin(x / 240.0 + z / 380.0)'):
            self.assertIn(needle, gd)
        self.assertIn('windrush_center', gd)
        # Ось реки авторинга лежит в долине рельефа: русло заметно ниже
        # СРЕДНЕГО уровня обоих склонов (волны полей усредняются, долина — нет).
        for x in range(-1600, 1601, 250):
            z = country.windrush_center(x)
            bed = country.terrain(x, z)
            for side in (-1.0, 1.0):
                bank = sum(country.terrain(x, z + side * offset)
                           for offset in (250.0, 300.0, 350.0, 400.0)) / 4.0
                self.assertGreater(bank, bed + 6.0,
                                   'русло Уиндраша не в долине при x=%d' % x)

    def test_junction_blending_smooths_road_connections(self):
        stage = (ROOT / 'scripts/rally_stage.gd').read_text()
        self.assertIn('func _apply_junction_blend(', stage)
        self.assertIn('func _junction_surface_height(', stage)
        self.assertIn('const JUNCTION_BLEND_RADIUS := 70.0', stage)
        height_with = stage.split('func _height_with_sample(', 1)[1].split('\nfunc ', 1)[0]
        self.assertIn('_apply_junction_blend(', height_with)
        blend = stage.split('func _apply_junction_blend(', 1)[1].split('\nfunc ', 1)[0]
        for needle in ('smoothstep(corridor, corridor + 6.0, distance)',
                       'lerpf(height, blended, strength)'):
            self.assertIn(needle, blend)
        surface = stage.split('func _junction_surface_height(', 1)[1].split('\nfunc ', 1)[0]
        self.assertIn('network._segments', surface)
        self.assertIn('_blend_height(road_y, base, dist, chord_along)', surface)
        lane = stage.split('func _blend_lane_junction(', 1)[1].split('\nfunc ', 1)[0]
        self.assertIn('track.half_width_at(other_along)', lane)
        self.assertIn('smoothstep(other_corridor, other_corridor + 6.0, other_dist)', lane)
        builder = stage.split('func _build_terrain(', 1)[1].split('\nfunc ', 1)[0]
        self.assertIn('_base_height(x, z, distance)', builder)

    def test_editor_has_whole_map_overview(self):
        preview = (ROOT / 'scripts/editor/stage_edit_preview.gd').read_text()
        self.assertIn('func _overview_area(', preview)
        self.assertIn('func _build_overview_roads(', preview)
        self.assertIn('OVERVIEW_DIVISIONS', preview)
        build = preview.split('func build(', 1)[1].split('\nfunc ', 1)[0]
        self.assertIn('overview: bool = false', build)
        self.assertIn('_build_overview_roads(stage, curves, destination)', build)
        studio = (ROOT / 'addons/rally_track_studio/studio.gd').read_text()
        self.assertIn('rebuild_stage(force_full: bool = false, overview: bool = false)', studio)
        self.assertIn('stage.set("editor_preview_overview", overview)', studio)
        dock = (ROOT / 'addons/rally_track_studio/dock.gd').read_text()
        self.assertIn('"Вся карта"', dock)
        self.assertIn('_on_apply_overview_pressed', dock)
        stage_src = (ROOT / 'scripts/rally_stage.gd').read_text()
        self.assertIn('var editor_preview_overview: bool = false', stage_src)

    def test_dense_forests_are_spatial_and_stream_independently(self):
        config = (ROOT / 'data/stage/openworld_scenery.tres').read_text()
        self.assertIn('world_forest = true', config)
        self.assertGreaterEqual(sum(1 for spot in country.BIOME_SPOTS if spot[3] == 0), 8)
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


def inspect_source(func):
    import inspect
    return inspect.getsource(func)


def _bump_numbers(prefix, source):
    """Числа всех бампов рельефа (построчно, до последней скобки строки).

    В авторинге и движке углы заданы в градусах — сравниваем числа прямо.
    """
    numbers = []
    for line in source.splitlines():
        if prefix not in line:
            continue
        args = line[line.index(prefix) + len(prefix):].rstrip()
        while args.endswith(')'):
            args = args[:-1]
        args = args.replace('math.radians(', '')
        values = tuple(ast.literal_eval(token.strip())
                       for token in args.split(',') if token.strip())
        numbers.append(values)
    return numbers


if __name__ == '__main__':
    unittest.main()
