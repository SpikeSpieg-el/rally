## Вкладка «КАМЕРА И HUD» окна настроек.
##
## Камера: те же пять ползунков, что и в паузе, но без привязки к машине.
## Значения пишутся в user://rally_camera.cfg — их читает CameraSettings при
## старте заезда, поэтому настройка из меню работает в гонке без перезапуска.
##
## HUD: тип и масштаб мини-карты (user://rally_game.cfg, [video]); в заезде
## применяются сразу через apply_graphics_settings() сцены.
extends VBoxContainer

const GameSettings = preload("res://scripts/ui/game_settings.gd")
const Ui = preload("res://scripts/ui/settings_ui.gd")
const UiThemeType = preload("res://scripts/data/rally_ui_theme.gd")

const SETTINGS_PATH := "user://rally_camera.cfg"

## Значения по умолчанию — как у RallyCar (см. rally_car.gd).
const DEFAULTS := {
	"CockpitFov": 76.0,
	"ChaseFov": 72.0,
	"Motion": 0.35,
	"SpeedFeel": 1.0,
	"Sensitivity": 2.5,
}
## Ключ, подпись, минимум, максимум, шаг, подсказка.
const ROWS := [
	["CockpitFov", "Угол обзора: кабина", 45.0, 110.0, 1.0, "FOV камеры от первого лица."],
	["ChaseFov", "Угол обзора: сзади", 45.0, 110.0, 1.0, "FOV камеры за машиной."],
	["Motion", "Покачивание камеры", 0.0, 1.0, 0.05, "Насколько камера реагирует на кочки и перегрузки."],
	["SpeedFeel", "Ощущение скорости", 0.0, 1.0, 0.05, "Расширение FOV и эффекты на высокой скорости."],
	["Sensitivity", "Чувствительность мыши", 0.5, 10.0, 0.5, "Скорость обзора мышью."],
]

## Палитра. Пусто — res://data/ui/default_ui_theme.tres.
var ui_theme: UiThemeType = null

var _sliders: Dictionary = {}
var _values: Dictionary = {}
var _minimap_mode: OptionButton
var _minimap_zoom: OptionButton
var _loading: bool = false


func _ready() -> void:
	var t := Ui.theme_cfg(ui_theme)
	add_theme_constant_override("separation", t.row_separation)
	Ui.section(self, "Камера", t)
	for row_data in ROWS:
		_build_row(row_data, t)
	Ui.note(self, "Камера применяется со следующего заезда. Прямо в заезде её можно подстроить в меню паузы.", t)

	Ui.section(self, "Мини-карта", t)
	_minimap_mode = Ui.option(self, "Тип карты", GameSettings.MINIMAP_MODE_LABELS, t,
		"Весь маршрут целиком, приближённая или динамическая — поворачивается по ходу движения.")
	_minimap_mode.item_selected.connect(_on_minimap_mode_changed)
	_minimap_zoom = Ui.option(self, "Масштаб приближения", GameSettings.MINIMAP_ZOOM_LABELS, t)
	_minimap_zoom.item_selected.connect(_on_minimap_zoom_changed)
	_load()


func _build_row(row_data: Array, t: UiThemeType) -> void:
	var key: String = row_data[0]
	var parts := Ui.slider(self, String(row_data[1]), float(row_data[2]), float(row_data[3]), float(row_data[4]), t, String(row_data[5]))
	var slider := parts[0] as HSlider
	slider.get_parent().name = key
	slider.value_changed.connect(_on_changed.bind(key))
	_sliders[key] = slider
	_values[key] = parts[1]


func _load() -> void:
	_loading = true
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_PATH)
	for row_data in ROWS:
		var key: String = row_data[0]
		var slider := _sliders[key] as HSlider
		var saved: float = float(cfg.get_value("camera", key, float(DEFAULTS[key])))
		slider.set_value_no_signal(clampf(saved, slider.min_value, slider.max_value))
		_update_value(key, slider.value)
	_minimap_mode.select(GameSettings.minimap_mode())
	_minimap_zoom.select(maxi(0, GameSettings.MINIMAP_ZOOM_VALUES.find(GameSettings.minimap_zoom())))
	_update_minimap_rows()
	_loading = false


func _update_value(key: String, value: float) -> void:
	var label := _values[key] as Label
	match key:
		"CockpitFov", "ChaseFov":
			label.text = "%d°" % roundi(value)
		"Motion", "SpeedFeel":
			label.text = Ui.percent(value)
		_:
			label.text = "%.1f" % value


func _on_changed(value: float, key: String) -> void:
	_update_value(key, value)
	if _loading:
		return
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_PATH)
	for row_data in ROWS:
		var row_key: String = row_data[0]
		cfg.set_value("camera", row_key, (_sliders[row_key] as HSlider).value)
	cfg.save(SETTINGS_PATH)


func _update_minimap_rows() -> void:
	(_minimap_zoom.get_parent() as Control).visible = GameSettings.minimap_mode() != 0


func _apply_hud_live() -> void:
	var scene: Node = get_tree().current_scene if is_inside_tree() else null
	if scene != null and scene.has_method("apply_graphics_settings"):
		scene.call("apply_graphics_settings")


func _on_minimap_mode_changed(index: int) -> void:
	if _loading:
		return
	GameSettings.set_minimap_mode(index)
	_update_minimap_rows()
	_apply_hud_live()


func _on_minimap_zoom_changed(index: int) -> void:
	if _loading:
		return
	GameSettings.set_minimap_zoom(GameSettings.MINIMAP_ZOOM_VALUES[index])
	_apply_hud_live()


## Вернуть заводскую камеру и мини-карту (кнопка «Сбросить» в подвале окна).
func reset_to_defaults() -> void:
	var cfg := ConfigFile.new()
	for row_data in ROWS:
		var key: String = row_data[0]
		cfg.set_value("camera", key, float(DEFAULTS[key]))
	cfg.save(SETTINGS_PATH)
	GameSettings.set_minimap_mode(0)
	GameSettings.set_minimap_zoom(GameSettings.MINIMAP_ZOOM_VALUES[0])
	_load()
	_apply_hud_live()
