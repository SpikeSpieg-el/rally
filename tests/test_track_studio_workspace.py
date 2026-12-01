"""Два пространства студии: «Старт–финиш» и открытая сеть дорог.

Статические проверки того, что важно для сборки общей перетекающей сети
открытого мира: enum Workspace, чипы режимов, общие узлы (снап, совместное
перетаскивание, одна отмена), радиусы в настройках и то, что панели читают
chip_modes()/workspace, а не жёсткий mode_names. Раллийный спецучасток
должен остаться прежним.

Запуск: python3 -m unittest tests.test_track_studio_workspace
"""
import os
import re
import unittest

from tests.test_track_studio import read, exports, members, code_only

MODES = "addons/rally_track_studio/studio_modes.gd"
STUDIO = "addons/rally_track_studio/studio.gd"
VIEW = "addons/rally_track_studio/studio_view.gd"
PLUGIN = "addons/rally_track_studio/plugin.gd"
DOCK = "addons/rally_track_studio/dock.gd"
SETTINGS = "scripts/data/rally_track_studio_settings.gd"
TRES = "data/editor/track_studio.tres"


def func_body(source, name):
    """Тело функции: от объявления до следующей строки верхнего уровня."""
    lines = source.split("\n")
    for index, line in enumerate(lines):
        if not re.match(r"^func %s\(" % re.escape(name), line):
            continue
        body = []
        for follow in lines[index + 1:]:
            if follow and not follow.startswith("\t"):
                break
            body.append(follow)
        return "\n".join(body)
    return ""


class WorkspaceModesTest(unittest.TestCase):
    """Перечисление пространств и настройки сети."""

    def test_workspace_enum_exists(self):
        source = read(MODES)
        self.assertRegex(source, r"enum Workspace \{ RALLY, OPENWORLD \}")

    def test_settings_have_workspace_fields(self):
        found = exports(read(SETTINGS))
        for name in ("workspace_names", "openworld_mode_names", "hints_openroad",
                     "junction_snap_radius", "junction_link_radius"):
            self.assertIn(name, found, "поле настроек не экспортируется: %s" % name)

    def test_openworld_modes_have_no_zones(self):
        source = read(SETTINGS)
        rally = re.search(r"mode_names: PackedStringArray = PackedStringArray\(\[\s*\"([^\"]+)\"", source)
        self.assertIsNotNone(rally)
        self.assertEqual(rally.group(1), "ТРАССА", "раллийный список начинается с «ТРАССА»")
        self.assertIn('"ЗОНЫ"', source, "в раллийных режимах остаются зоны")
        open_block = re.search(
            r"openworld_mode_names: PackedStringArray = PackedStringArray\(\[(.*?)\]\)",
            source, re.S)
        self.assertIsNotNone(open_block)
        self.assertNotIn("ЗОНЫ", open_block.group(1), "в открытой сети нет режима зон")
        for name in ("ДОРОГИ", "ПОЛОТНО", "ЛЕС", "ЗЕМЛЯ"):
            self.assertIn(name, open_block.group(1))

    def test_workspace_names(self):
        source = read(SETTINGS)
        block = re.search(
            r"workspace_names: PackedStringArray = PackedStringArray\(\[(.*?)\]\)",
            source, re.S)
        self.assertIsNotNone(block)
        self.assertIn("СТАРТ", block.group(1))
        self.assertIn("ОТКРЫТЫЙ МИР", block.group(1))

    def test_saved_tres_keeps_rally_mode_names(self):
        # Трекер превью читает mode_names из .tres: файл не трогаем.
        self.assertIn("ЗЕМЛЯ", read(TRES))


class StudioWorkspaceTest(unittest.TestCase):
    """Члены studio.gd и диспетчеризация режимов."""

    def setUp(self):
        self.source = read(STUDIO)
        self.found = members(self.source)

    def test_workspace_members_exist(self):
        for name in ("set_workspace", "chip_modes", "chip_labels", "workspace_name",
                     "junction_nodes", "_snap_to_network", "_capture_junction",
                     "_apply_junction_delta", "_insert_point_on", "_refresh_handles_on",
                     "_nearest_foreign_control", "_nearest_control_on", "_network_editing"):
            self.assertIn(name, self.found, "нет члена studio.gd: %s" % name)
        for field in ("workspace", "workspace_chip_rects", "hover_road",
                      "_drag_members", "_members_before", "_pending_stub",
                      "_junction_cache"):
            self.assertRegex(self.source, r"(?m)^var %s\b" % field,
                             "нет поля studio.gd: %s" % field)

    def test_chip_modes_per_workspace(self):
        body = func_body(self.source, "chip_modes")
        self.assertIn("Modes.Workspace.OPENWORLD", body)
        open_return = re.search(r"OPENWORLD:\s*\n\s*return \[([^\]]+)\]", body)
        self.assertIsNotNone(open_return, "открытая ветка chip_modes не найдена")
        open_chips = open_return.group(1)
        self.assertNotIn("ZONES", open_chips, "в открытой сети нет чипа «ЗОНЫ»")
        for mode in ("ROUTE", "ROAD", "PROPS", "TERRAIN"):
            self.assertIn("Modes.Mode." + mode, open_chips)
        self.assertIn("Modes.Mode.ZONES", body, "раллийная ветка сохраняет «ЗОНЫ»")

    def test_mode_name_reads_chip_labels(self):
        body = func_body(self.source, "mode_name")
        self.assertIn("chip_labels()", body)
        self.assertIn("chip_modes()", body)
        self.assertNotIn("settings.mode_names[mode]", body)

    def test_keys_follow_chips(self):
        body = func_body(self.source, "_on_key")
        self.assertIn("chip_modes()", body, "клавиши 1..N идут через чипы")
        self.assertNotRegex(body, r"KEY_1:", "нет жёсткого KEY_1 в match")
        self.assertNotIn("set_mode(Modes.Mode.ZONES)", body,
                         "режим выбирается чипом, а не жёстким номером")

    def test_set_mode_clamps_to_chips(self):
        body = func_body(self.source, "set_mode")
        self.assertIn("chip_modes()", body)
        self.assertIn("chips.has(value)", body)

    def test_set_workspace_enables_free_roam(self):
        body = func_body(self.source, "set_workspace")
        self.assertIn("Modes.Workspace.OPENWORLD", body)
        self.assertIn("set_free_roam(true)", body)
        self.assertIn("chip_modes()", body)

    def test_scene_switch_detects_openworld(self):
        body = func_body(self.source, "sync_scene")
        self.assertIn("track.free_roam", body)
        self.assertIn("Modes.Workspace.OPENWORLD", body)


class NetworkJunctionTest(unittest.TestCase):
    """Общие узлы: привязка, совместное перетаскивание, одна отмена."""

    def setUp(self):
        self.source = read(STUDIO)

    def test_press_route_builds_common_node(self):
        body = func_body(self.source, "_press_route")
        self.assertIn("_network_editing()", body, "сеть доступна только в открытом мире")
        self.assertIn("_snap_to_network(", body, "клик у чужой дороги привязывается")
        self.assertIn("_insert_point_on(", body, "узел вставляется в чужую кривую")
        self.assertIn("_capture_junction(", body, "соседи запоминаются до правки")
        self.assertIn("_members_before", body)
        self.assertIn("_drag_members", body)
        self.assertIn("_nearest_foreign_control(", body, "клик по чужому узлу переключает дорогу")
        self.assertIn("_pending_stub", body, "заглушка новой дороги заменяется кликом")

    def test_drag_moves_junction_together(self):
        move_body = func_body(self.source, "_move_control")
        self.assertIn("_apply_junction_delta(", move_body)
        height_body = func_body(self.source, "_move_control_height")
        self.assertIn("_apply_junction_delta(", height_body)

    def test_commit_and_cancel_cover_members(self):
        end_body = func_body(self.source, "_end_drag")
        self.assertIn("_members_before", end_body)
        self.assertIn("сдвинуть узел", end_body, "узел — отдельная подпись undo")
        cancel_body = func_body(self.source, "_cancel_drag")
        self.assertIn("for entry in _members_before", cancel_body,
                      "ESC возвращает и чужие кривые")
        commit_sig = re.search(
            r"func _commit_curve\(label: String, before: Dictionary, extra_before: Array = \[\]\)",
            self.source)
        self.assertIsNotNone(commit_sig, "_commit_curve принимает связанные кривые")

    def test_junction_nodes_cached_by_route_version(self):
        body = func_body(self.source, "junction_nodes")
        self.assertIn("_junction_cache_version == route_version", body)
        self.assertIn("junction_link_radius", body)

    def test_snap_uses_settings_radius(self):
        body = func_body(self.source, "_snap_to_network")
        self.assertIn("junction_snap_radius", body)
        capture = func_body(self.source, "_capture_junction")
        self.assertIn("junction_link_radius", capture)


class BranchAndSelectTest(unittest.TestCase):
    """Ветка новой дороги и выбор дороги без подмены primary-кривой."""

    def setUp(self):
        self.source = read(STUDIO)

    def test_branch_shares_node_with_parent(self):
        body = func_body(self.source, "add_road_branch")
        self.assertIn("_nearest_control_on(", body, "ветка цепляется за общий узел")
        self.assertIn("_insert_point(", body, "узел вставляется в родителя")
        self.assertIn("apply_curve_state", body, "правка родителя в одном undo")
        self.assertIn("_pending_stub = true", body, "заглушка ждёт первый клик")
        self.assertIn("apply_extra_roads", body)

    def test_select_road_clears_network_drag_state(self):
        body = func_body(self.source, "select_road")
        self.assertIn("_pending_stub = false", body)
        self.assertIn("_members_before = []", body)

    def test_apply_extra_roads_resets_stub(self):
        body = func_body(self.source, "apply_extra_roads")
        self.assertIn("_pending_stub = false", body)

    def test_no_primary_curve_replacement(self):
        # Существующее правило: primary road_curve не переприсваивается
        # (сравнения `==` не считаем).
        self.assertNotRegex(code_only(self.source), r"track\.road_curve\s*=(?!=)")


class PanelsWorkspaceTest(unittest.TestCase):
    """Оверлей, тулбар и док читают пространство, а не жёсткий mode_names."""

    def setUp(self):
        self.view = read(VIEW)
        self.plugin = read(PLUGIN)
        self.dock = read(DOCK)

    def test_view_draws_workspace_and_mode_chips(self):
        self.assertIn("workspace_chip_rects", self.view)
        self.assertIn("studio.chip_labels()", self.view)
        self.assertIn("studio.chip_modes()", self.view)
        self.assertNotIn("_st.mode_names[i]", self.view, "чипы берутся из chip_labels")
        self.assertIn("hints_openroad", self.view)
        self.assertIn("Modes.Workspace.OPENWORLD", func_body(self.view, "_mode_hints"))

    def test_view_draws_network_layer(self):
        self.assertIn("func _draw_network(", self.view)
        self.assertIn("studio.junction_nodes()", self.view)
        self.assertIn("_draw_road_handles(", self.view)
        draw_all = func_body(self.view, "draw_all")
        self.assertIn("_draw_network(studio)", draw_all)
        self.assertIn("workspace_chip_rects = []", draw_all)

    def test_plugin_has_workspace_toggle(self):
        for name in ("_workspace_box", "_workspace_buttons", "_on_workspace_toggled"):
            self.assertIn(name, self.plugin)
        self.assertIn("studio.set_workspace(", self.plugin)
        self.assertIn("int(studio.workspace)", self.plugin, "хеш тулбара знает пространство")
        sync = func_body(self.plugin, "_sync_toolbar")
        self.assertIn("chip_modes()", sync, "кнопки режимов следуют за чипами")

    def test_dock_is_workspace_aware(self):
        self.assertIn('preload("res://addons/rally_track_studio/studio_modes.gd")', self.dock)
        self.assertIn("_studio.workspace", self.dock)
        self.assertIn("Новая дорога", self.dock)
        self.assertIn("_rally_only_buttons", self.dock)
        free_roam = func_body(self.dock, "_on_free_roam")
        self.assertIn("set_workspace(Modes.Workspace.RALLY)", free_roam,
                      "снятие free_roam возвращает «Старт–финиш»")


class RallyPreservedTest(unittest.TestCase):
    """Раллийный режим не должен менять поведение."""

    def test_foreign_gating_requires_openworld(self):
        source = read(STUDIO)
        body = func_body(source, "_press_route")
        self.assertIn("if control < 0 and _network_editing():", body,
                      "чужие узлы читаются только в открытой сети")
        network = func_body(source, "_network_editing")
        self.assertIn("Modes.Workspace.OPENWORLD", network)

    def test_rally_hints_and_names_intact(self):
        settings = read(SETTINGS)
        for name in ("hints_route", "hints_road", "hints_props", "hints_zones"):
            self.assertIn(name, exports(settings))
        view = read(VIEW)
        hints = func_body(view, "_mode_hints")
        self.assertIn("_st.hints_route", hints)
        self.assertIn("_st.hints_zones", hints)


if __name__ == "__main__":
    unittest.main()
