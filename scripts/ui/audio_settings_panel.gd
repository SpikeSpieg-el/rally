## Вкладка «ЗВУК» окна настроек.
##
## Громкость по каналам (общая, музыка, двигатель, дорога, ветер, турбо и
## выхлоп, удары), радио, устройство вывода, динамический диапазон, моно и
## поведение в фоне. Сами значения живут в автозагрузке RallyAudio
## (user://rally_game.cfg, секция [audio]) и применяются к шинам сразу —
## ползунок слышно, пока его двигаешь, в том числе в паузе заезда.
extends VBoxContainer

const AudioType = preload("res://scripts/audio/rally_audio.gd")
const Ui = preload("res://scripts/ui/settings_ui.gd")
const UiThemeType = preload("res://scripts/data/rally_ui_theme.gd")

## Каналы громкости: ключ RallyAudio, подпись, подсказка.
const VOLUME_ROWS := [
	["master", "Общая громкость", "Громкость всей игры."],
	["music", "Музыка (радио)", "Громкость радио RALLY FM в меню и в заезде."],
	["engine", "Двигатель", "Мотор на всех оборотах и нагрузках."],
	["surface", "Дорога и шины", "Шорох покрытия, гравий и россыпь камней при заносе."],
	["wind", "Ветер", "Шум набегающего воздуха — главный признак скорости."],
	["effects", "Турбо, выхлоп и КПП", "Сброс турбины, хлопки выхлопа и щелчки переключений."],
	["impacts", "Удары и столкновения", "Удары кузова, скрежет и ломающиеся препятствия."],
]

## Палитра. Пусто — res://data/ui/default_ui_theme.tres.
var ui_theme: UiThemeType = null

var audio: Node = null
var radio: Node = null
var _sliders: Dictionary = {}
var _values: Dictionary = {}
var _muted: CheckButton
var _mute_unfocused: CheckButton
var _radio_enabled: CheckButton
var _ducking: CheckButton
var _now_playing: Label
var _next_track: Button
var _device: OptionButton
var _device_names: PackedStringArray = PackedStringArray()
var _dynamic_range: OptionButton
var _mono: CheckButton
var _loading: bool = false
## Изменение пришло из этого же окна: перечитывать все контролы не нужно.
var _self_change: bool = false


func _ready() -> void:
	audio = get_node_or_null("/root/RallyAudio")
	radio = get_node_or_null("/root/RallyRadio")
	var t := Ui.theme_cfg(ui_theme)
	add_theme_constant_override("separation", t.row_separation)
	if audio == null:
		Ui.note(self, "Звуковые настройки недоступны: автозагрузка RallyAudio не найдена.", t)
		return
	_build(t)
	audio.connect("settings_changed", _on_audio_settings_changed)
	if radio != null:
		if radio.has_signal("track_changed"):
			radio.connect("track_changed", _on_track_changed)
		if radio.has_signal("state_changed"):
			radio.connect("state_changed", _on_radio_state_changed)
	visibility_changed.connect(_on_visibility_changed)
	sync()


func _build(t: UiThemeType) -> void:
	Ui.section(self, "Громкость", t)
	for entry in VOLUME_ROWS.slice(0, 2):
		_build_volume(entry, t)
	_muted = Ui.toggle(self, "Выключить весь звук", t, "Мгновенно заглушить игру, не трогая ползунки.")
	_muted.toggled.connect(_on_flag_toggled.bind("muted"))

	Ui.section(self, "Машина", t)
	for entry in VOLUME_ROWS.slice(2):
		_build_volume(entry, t)

	Ui.section(self, "Радио", t)
	_radio_enabled = Ui.toggle(self, "Радио включено", t, "То же, что клавиша M в заезде. Выбор сохраняется.")
	_radio_enabled.toggled.connect(_on_flag_toggled.bind("radio_enabled"))
	_ducking = Ui.toggle(self, "Приглушать машину под музыку", t,
		"Пока играет радио, двигатель и дорога звучат чуть тише, чтобы музыку было слышно.")
	_ducking.toggled.connect(_on_flag_toggled.bind("music_ducking"))
	var playing_row := Ui.row(self, "Сейчас играет", t)
	_now_playing = Label.new()
	_now_playing.name = "NowPlaying"
	_now_playing.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_now_playing.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_now_playing.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_now_playing.clip_text = true
	_now_playing.add_theme_color_override("font_color", t.text_secondary)
	_now_playing.add_theme_font_size_override("font_size", t.font_overlay_label)
	playing_row.add_child(_now_playing)
	_next_track = Button.new()
	_next_track.name = "NextTrack"
	_next_track.text = "СЛЕДУЮЩИЙ ▶▶"
	_next_track.tooltip_text = "Переключить трек (клавиша N в заезде)."
	_next_track.focus_mode = Control.FOCUS_ALL
	_next_track.add_theme_font_size_override("font_size", t.font_button_small)
	_next_track.pressed.connect(_on_next_track)
	playing_row.add_child(_next_track)
	if radio == null:
		_radio_enabled.get_parent().visible = false
		playing_row.visible = false

	Ui.section(self, "Вывод", t)
	_device = Ui.option(self, "Устройство вывода", [], t,
		"Колонки, наушники или HDMI. «По умолчанию» следует за системой.")
	_device.item_selected.connect(_on_device_selected)
	if not AudioType.supports_output_device_selection():
		# В браузере и на телефоне устройство выбирает система.
		_device.get_parent().visible = false
	_dynamic_range = Ui.option(self, "Динамический диапазон", AudioType.DYNAMIC_RANGE_LABELS, t,
		"Широкий — как задумано. Средний и ночной выравнивают громкость: тихое громче, удары тише.")
	_dynamic_range.item_selected.connect(_on_dynamic_range_selected)
	_mono = Ui.toggle(self, "Моно-звук", t, "Свести левый и правый каналы — для одного наушника или динамика.")
	_mono.toggled.connect(_on_flag_toggled.bind("mono"))
	_mute_unfocused = Ui.toggle(self, "Без звука в фоне", t, "Глушить игру, когда окно не в фокусе.")
	_mute_unfocused.toggled.connect(_on_flag_toggled.bind("mute_unfocused"))


func _build_volume(entry: Array, t: UiThemeType) -> void:
	var key: String = entry[0]
	var parts := Ui.slider(self, String(entry[1]), 0.0, 1.0, 0.05, t, String(entry[2]))
	var bar := parts[0] as HSlider
	bar.get_parent().name = key.to_pascal_case()
	bar.value_changed.connect(_on_volume_changed.bind(key))
	_sliders[key] = bar
	_values[key] = parts[1]


## Перечитать значения из RallyAudio (после сброса или изменения извне).
func sync() -> void:
	if audio == null:
		return
	_loading = true
	for key: String in _sliders:
		var value := float(audio.call("volume", key))
		(_sliders[key] as HSlider).set_value_no_signal(value)
		(_values[key] as Label).text = Ui.percent(value)
	_muted.set_pressed_no_signal(bool(audio.call("get_setting", "muted")))
	_mute_unfocused.set_pressed_no_signal(bool(audio.call("get_setting", "mute_unfocused")))
	_radio_enabled.set_pressed_no_signal(bool(audio.call("get_setting", "radio_enabled")))
	_ducking.set_pressed_no_signal(bool(audio.call("get_setting", "music_ducking")))
	_mono.set_pressed_no_signal(bool(audio.call("get_setting", "mono")))
	_dynamic_range.select(int(audio.call("get_setting", "dynamic_range")))
	_refresh_devices()
	_refresh_radio()
	_update_enabled_state()
	_loading = false


func _on_audio_settings_changed() -> void:
	if not _self_change:
		sync()


func _store(key: String, value: Variant) -> void:
	_self_change = true
	audio.call("set_setting", key, value)
	_self_change = false


func reset_to_defaults() -> void:
	if audio != null:
		audio.call("reset_to_defaults")
	sync()


func _refresh_devices() -> void:
	if _device == null or not _device.get_parent().visible:
		return
	_device.clear()
	_device_names = audio.call("output_devices")
	if not _device_names.has("Default"):
		_device_names.insert(0, "Default")
	var wanted := String(audio.call("get_setting", "output_device"))
	var selected := 0
	for i in range(_device_names.size()):
		var device_name := _device_names[i]
		_device.add_item("По умолчанию (система)" if device_name == "Default" else device_name)
		if device_name == wanted:
			selected = i
	_device.select(selected)


func _refresh_radio() -> void:
	if _now_playing == null or radio == null:
		return
	var track: Dictionary = radio.get("current_track") if radio.get("current_track") is Dictionary else {}
	if track.is_empty():
		_now_playing.text = "—"
	else:
		var artist := String(track.get("artist", ""))
		var title := String(track.get("title", ""))
		_now_playing.text = title if artist.is_empty() else "%s — %s" % [artist, title]
	var muted := bool(radio.get("is_muted"))
	_now_playing.modulate.a = 0.5 if muted else 1.0
	_next_track.disabled = muted or track.is_empty()


## Полностью заглушённый звук делает остальные ползунки неактивными на вид.
func _update_enabled_state() -> void:
	var muted := _muted.button_pressed
	for key: String in _sliders:
		var line := (_sliders[key] as HSlider).get_parent() as Control
		line.modulate.a = 0.45 if muted and key != "master" else 1.0
	_ducking.disabled = not _radio_enabled.button_pressed


func _on_volume_changed(value: float, key: String) -> void:
	(_values[key] as Label).text = Ui.percent(value)
	if _loading or audio == null:
		return
	_store(key, clampf(value, 0.0, 1.0))


func _on_flag_toggled(pressed: bool, key: String) -> void:
	if _loading or audio == null:
		return
	_store(key, pressed)
	_update_enabled_state()
	_refresh_radio()


func _on_device_selected(index: int) -> void:
	if _loading or audio == null or index < 0 or index >= _device_names.size():
		return
	_store("output_device", String(_device_names[index]))


func _on_dynamic_range_selected(index: int) -> void:
	if _loading or audio == null:
		return
	_store("dynamic_range", index)


func _on_next_track() -> void:
	if radio != null and radio.has_method("skip_track"):
		radio.call("skip_track")


func _on_track_changed(_track: Dictionary) -> void:
	_refresh_radio()


func _on_radio_state_changed(_playing: bool, _is_muted: bool) -> void:
	# Радио переключили клавишей M, пока окно открыто.
	if audio != null and _radio_enabled != null:
		_loading = true
		_radio_enabled.set_pressed_no_signal(bool(audio.call("get_setting", "radio_enabled")))
		_update_enabled_state()
		_loading = false
	_refresh_radio()


func _on_visibility_changed() -> void:
	# Наушники могли подключить, пока окно было закрыто.
	if is_visible_in_tree():
		sync()
