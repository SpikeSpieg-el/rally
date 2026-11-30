## Экран старта в шлеме: сводка выбора и кнопка «ПОЕХАЛИ». Старт — одно действие
## панели (start_race), которое запускает тот же RallyGame.start_race(), что и
## кнопка «НА СТАРТ» на мониторе. Повторное нажатие блокируется.
extends "res://scripts/vr/vr_menu/vr_menu_screen.gd"

@onready var _summary_label: Label = $Column/SummaryLabel
@onready var _start_button: Button = $Column/StartButton
@onready var _back_button: Button = $Column/BackButton


func _ready() -> void:
	_start_button.pressed.connect(_on_start_pressed)
	_back_button.pressed.connect(go_to.bind(&"main"))


func refresh() -> void:
	_start_button.disabled = false
	var layout: Variant = settings.layout()
	_summary_label.text = settings.summary_format % [
		display_name_of(game_call("get_track", [int(game_value("track_index"))])),
		_vehicle_label_text(),
		display_name_of(game_call("get_setup", [int(game_value("setup_index"))])),
		display_name_of(game_call("get_weather", [int(game_value("weather_index"))])),
		_layout_text(layout, "time_labels", int(game_value("time_index"))),
		_layout_text(layout, "transmission_labels", int(game_value("transmission_index"))),
	]


func _initial_focus() -> Control:
	return _start_button


func _vehicle_label_text() -> String:
	var config: Variant = game_value("config")
	if config == null:
		return _unknown_name()
	var vehicle: Variant = (config as Object).call("vehicle", str(game_value("vehicle_id")))
	return display_name_of(vehicle)


func _layout_text(layout: Variant, key: String, index: int) -> String:
	if layout == null:
		return _unknown_name()
	var items: Variant = (layout as Object).get(key)
	if not (items is PackedStringArray) or index < 0 or index >= (items as PackedStringArray).size():
		return _unknown_name()
	return (items as PackedStringArray)[index]


func _on_start_pressed() -> void:
	_start_button.disabled = true
	request_action(&"start_race")
