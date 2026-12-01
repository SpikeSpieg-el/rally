"""Guards for the actual editor compile error and expensive edit-time paths."""
from pathlib import Path
import importlib.util
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('check_project_editor', ROOT / 'tools/check_project.py')
CHECK = importlib.util.module_from_spec(spec)
spec.loader.exec_module(CHECK)


def read(path):
    return (ROOT / path).read_text(encoding='utf-8')


def body(source, name):
    return source.split('func ' + name + '(', 1)[1].split('\nfunc ', 1)[0]


class DynamicArithmeticTest(unittest.TestCase):
    def check(self, declaration, parameter='studio'):
        return CHECK._infer_dynamic_arithmetic('sample.gd', [
            'func draw(' + parameter + ') -> void:', '\t' + declaration])

    def test_reports_the_exact_godot_error(self):
        errors = self.check('var distance := float(section.get("start_distance")) - studio.road_distance_offset()')
        self.assertEqual(len(errors), 1)

    def test_result_annotation_or_operand_cast_is_safe(self):
        for line in [
            'var distance: float = float(section.get("start_distance")) - studio.road_distance_offset()',
            'var distance := float(section.get("start_distance")) - float(studio.road_distance_offset())',
            'var distance := float(studio.road_distance_offset() + 1.0)',
            'var box := Rect2(studio.mouse_pos + Vector2.ONE, Vector2.ONE)',
            'var title := "width %.1f" % (studio.width() * 2.0)',
        ]:
            self.assertEqual(self.check(line), [], line)

    def test_typed_parameters_and_function_scopes(self):
        self.assertEqual(self.check('var distance := 2.0 - studio.width()', 'studio: Studio'), [])
        lines = ['func one(studio):', '\tpass', 'func two(studio: Studio):',
                 '\tvar distance := 2.0 - studio.width()']
        self.assertEqual(CHECK._infer_dynamic_arithmetic('sample.gd', lines), [])

    def test_view_uses_explicit_types_and_has_no_dynamic_arithmetic(self):
        source = read('addons/rally_track_studio/studio_view.gd')
        self.assertIn('var distance: float = float(section.get("start_distance")) - float(studio.road_distance_offset())', source)
        self.assertEqual(CHECK._infer_dynamic_arithmetic('studio_view.gd', source.splitlines()), [])


class EditorPerformanceTest(unittest.TestCase):
    def test_background_save_does_not_rasterize_the_map(self):
        studio = read('addons/rally_track_studio/studio.gd')
        for method in ('tick', 'shutdown', 'set_active'):
            self.assertIn('save_now(false)', body(studio, method))
        self.assertIn('if export_preview and', body(studio, 'save_now'))

    def test_offset_is_cached_outside_per_vertex_queries(self):
        studio = read('addons/rally_track_studio/studio.gd')
        offset = body(studio, 'road_distance_offset')
        self.assertIn('return _road_offset', offset)
        self.assertNotIn('get_effective_curves', offset)
        self.assertNotIn('get_baked_length', offset)
        self.assertIn('_update_road_offset()', body(studio, '_refresh_analysis'))

    def test_fast_editor_path_is_bounded_and_never_starts_gameplay_streamer(self):
        stage = read('scripts/rally_stage.gd')
        world = body(stage, '_build_world_async')
        local = world[world.index('if _editor_local_preview:'):world.index('\t_clear_generated()')]
        self.assertIn('var editor_builder := EditorPreview.new()', local)
        self.assertIn('await editor_builder.build', local)
        self.assertIn('\t\treturn', local)
        self.assertLess(world.index('if _editor_local_preview:'), world.index('WorldStreamer.new()'))
        preview = read('scripts/editor/stage_edit_preview.gd')
        self.assertIn('const FAST_DIVISIONS := 40', preview)
        self.assertIn('while not job.advance(SLICE_USEC)', preview)
        self.assertIn('await tree.process_frame', preview)
        for forbidden in ('WorldStreamer.new()', '_spawn_procedural_scenery(', '_spawn_world_forest(', 'StaticBody3D.new()', 'CollisionShape3D.new()'):
            self.assertNotIn(forbidden, preview)
        self.assertIn('stage._ground_grid = grid', preview)
        self.assertIn('if visual_only:\n\t\treturn', body(stage, '_build_road_ribbon'))

    def test_async_build_is_awaited_and_reentry_guarded(self):
        studio = read('addons/rally_track_studio/studio.gd')
        rebuild = body(studio, 'rebuild_stage')
        self.assertIn('if building or', rebuild)
        self.assertIn('await stage.call("rebuild_preview", fast)', rebuild)
        stage = read('scripts/rally_stage.gd')
        self.assertIn('if editor_preview_building or not is_inside_tree()', body(stage, 'rebuild_preview'))
        self.assertIn('not fast_mode and not _editor_local_preview', body(stage, 'rebuild_preview'))

    def test_drag_and_eco_mode_have_a_small_analysis_budget(self):
        source = body(read('addons/rally_track_studio/studio.gd'), '_refresh_analysis')
        self.assertIn('max_used = mini(max_used, 384)', source)
        self.assertLess(source.index('if light_only or settings.eco_mode:'), source.index('Analysis.find_warnings('))

    def test_saved_settings_include_terrain_button(self):
        config = read('data/editor/track_studio.tres')
        names = re.search(r'^mode_names = (.*)$', config, re.M).group(1)
        self.assertIn('"ЗЕМЛЯ"', names)


if __name__ == '__main__':
    unittest.main()
