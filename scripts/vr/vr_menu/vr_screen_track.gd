## Экран трассы и условий в шлеме: спецучасток, погода, время суток и коробка.
## Всё пишется в RallyGame (select_track / select_weather / select_time /
## select_transmission) — ровно те же методы, что у панели на мониторе.
extends "res://scripts/vr/vr_menu/vr_menu_screen.gd"

@onready var _track_label: Label = $Column/TrackRow/TrackLabel
@onready var _track_prev: Button = $Column/TrackRow/TrackPrev
@onready var _track_next: Button = $Column/TrackRow/TrackNext
@onready var _weather_label: Label = $Column/WeatherRow/WeatherLabel
@onready var _weather_prev: Button = $Column/WeatherRow/WeatherPrev
@onready var _weather_next: Button = $Column/WeatherRow/WeatherNext
@onready var _time_label: Label = $Column/TimeRow/TimeLabel
@onready var _time_prev: Button = $Column/TimeRow/TimePrev
@onready var _time_next: Button = $Column/TimeRow/TimeNext
@onready var _transmission_label: Label = $Column/TransmissionRow/TransmissionLabel
@onready var _transmission_prev: Button = $Column/TransmissionRow/TransmissionPrev
@onready var _transmission_next: Button = $Column/TransmissionRow/TransmissionNext


func _ready() -> void:
	_track_prev.pressed.connect(_step.bind("track_index", "select_track", "track", -1))
	_track_next.pressed.connect(_step.bind("track_index", "select_track", "track", 1))
	_weather_prev.pressed.connect(_step.bind("weather_index", "select_weather", "weather", -1))
	_weather_next.pressed.connect(_step.bind("weather_index", "select_weather", "weather", 1))
	_time_prev.pressed.connect(_step.bind("time_index", "select_time", "time", -1))
	_time_next.pressed.connect(_step.bind("time_index", "select_time", "time", 1))
	_transmission_prev.pressed.connect(_step.bind("transmission_index", "select_transmission", "transmission", -1))
	_transmission_next.pressed.connect(_step.bind("transmission_index", "select_transmission", "transmission", 1))


func refresh() -> void:
	_track_label.text = settings.value_format_track % display_name_of(game_call("get_track", [_index("track_index")]))
	_weather_label.text = settings.value_format_weather % display_name_of(game_call("get_weather", [_index("weather_index")]))
	_time_label.text = settings.value_format_time % _layout_label("time_labels", _index("time_index"))
	_transmission_label.text = settings.value_format_transmission % _layout_label("transmission_labels", _index("transmission_index"))


func _initial_focus() -> Control:
	return _track_next


func _index(key: String) -> int:
	return int(game_value(key))


## Число пунктов списка: трассы и погода — из RallyGame, время и коробка — из подписей
## RallyMenuLayout (как в desktop-гараже).
func _count(source: String) -> int:
	match source:
		"track":
			return int(game_call("track_count"))
		"weather":
			return int(game_call("weather_count"))
		"time":
			return _layout_items("time_labels").size()
		"transmission":
			return _layout_items("transmission_labels").size()
	return 0


func _layout_items(key: String) -> PackedStringArray:
	var layout: Variant = settings.layout()
	if layout == null:
		return PackedStringArray()
	var items: Variant = (layout as Object).get(key)
	return items if items is PackedStringArray else PackedStringArray()


func _layout_label(key: String, index: int) -> String:
	var items := _layout_items(key)
	if index < 0 or index >= items.size():
		return _unknown_name()
	return items[index]


## Шаг по кругу: индекс читается из RallyGame, пишется через его select_*.
func _step(index_key: String, select_method: String, count_source: String, step: int) -> void:
	var count := _count(count_source)
	if count <= 0:
		return
	game_call(select_method, [posmod(_index(index_key) + step, count)])
	refresh()
