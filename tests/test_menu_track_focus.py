"""Сегмент выбора трассы не должен терять предпросмотр и выбор.

Выбор трассы — список в левой панели гаража (GarageTrackPanel), а не 3D-доска:
наведение и фокус показывают карточку и карту, не записывая выбор, а клик и
Enter пишут трассу в RallyGame и переводят гараж к машине. Все настройки
заезда живут в том же сегменте и скрыты на экране машины. Поведение
проверяет `tests/menu_track_focus.gd`.
"""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]


def read(rel: str) -> str:
    return (ROOT / rel).read_text(encoding="utf-8")


def function(source: str, header: str) -> str:
    body = source.split(header, 1)[1]
    return body.split("\nfunc ", 1)[0]


class TrackListFocusTest(unittest.TestCase):
    def test_board_is_gone(self):
        self.assertFalse((ROOT / "scripts/garage_track_board.gd").exists(), "скрипт 3D-доски удалён")
        self.assertFalse((ROOT / "scenes/main_menu.tscn").exists(), "промежуточный экран меню удалён")
        showroom = read("scenes/garage_showroom.tscn")
        self.assertNotIn("TrackBoard", showroom)
        self.assertNotIn("track_board", showroom)
        garage = read("scripts/garage_menu.gd")
        self.assertNotIn("_track_board", garage)
        self.assertNotIn("_track_strip", garage)

    def test_panel_builds_list_and_previews_without_committing(self):
        panel = read("scripts/garage_track_panel.gd")
        build = function(panel, "func _build_track_list() -> void:")
        self.assertIn("config.track_count()", build)
        self.assertIn("track_buttons.append(button)", build)
        hover = function(panel, "func _on_track_button_hover(index: int) -> void:")
        self.assertIn("preview_track(index)", hover)
        self.assertNotIn("select_track", hover)
        preview = function(panel, "func preview_track(index: int) -> void:")
        self.assertNotIn("_sync_track", preview)
        self.assertNotIn("select_track(", preview)

    def test_only_press_records_choice_and_switches_phase(self):
        panel = read("scripts/garage_track_panel.gd")
        press = function(panel, "func _on_track_button_pressed(index: int) -> void:")
        self.assertIn("select_track(index)", press)
        self.assertIn("track_chosen.emit(index)", press)
        garage = read("scripts/garage_menu.gd")
        self.assertIn("_track_panel.track_chosen.connect(_on_track_chosen)", garage)
        self.assertIn("_track_panel.track_previewed.connect(_on_track_previewed)", garage)
        chosen = function(garage, "func _on_track_chosen(_index: int) -> void:")
        self.assertIn("_enter_car_phase()", chosen)

    def test_track_settings_live_in_track_segment_only(self):
        garage = read("scripts/garage_menu.gd")
        enter_car = function(garage, "func _enter_car_phase() -> void:")
        self.assertIn("enter_car_mode()", enter_car)
        self.assertNotIn("_track_panel.visible = true", enter_car)
        panel = read("scripts/garage_track_panel.gd")
        enter_track = function(panel, "func enter_track_mode() -> void:")
        self.assertIn("visible = true", enter_track)
        car_mode = function(panel, "func enter_car_mode() -> void:")
        self.assertIn("visible = false", car_mode)
        scene = read("scenes/garage_track_panel.tscn")
        self.assertIn('node name="TracksList"', scene)

    def test_title_opens_garage_directly(self):
        title = read("scripts/title_screen.gd")
        self.assertIn('const GarageScene = preload("res://scenes/garage_menu.tscn")', title)
        open_tracks = function(title, "func _open_tracks() -> void:")
        self.assertIn("GarageScene.instantiate()", open_tracks)
        self.assertIn("garage.start_requested.connect(_on_garage_start)", open_tracks)
        self.assertIn("_enter_track_phase", read("scripts/garage_menu.gd"))
        config = read("scripts/data/rally_game_config.gd")
        self.assertIn('menu_scene: String = "res://scenes/title_screen.tscn"', config)

    def test_engine_check_is_wired_into_ci(self):
        workflow = read(".github/workflows/pages.yml")
        self.assertIn("tests/menu_track_focus.gd", workflow)
        self.assertIn("tests.test_menu_track_focus", workflow)

    def test_engine_test_drives_the_track_segment(self):
        engine = read("tests/menu_track_focus.gd")
        self.assertIn("panel.track_buttons", engine)
        self.assertIn("game.track_index", engine)
        # Доска упоминается только в проверке отсутствия: garage.get("_track_board").
        self.assertNotIn("garage._track_board", engine)


if __name__ == "__main__":
    unittest.main()
