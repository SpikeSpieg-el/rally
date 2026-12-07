## Автозагрузка RallyAudio: пользовательские настройки звука.
##
## Хранит громкости по каналам, mute, режим вывода и прочее в
## user://rally_game.cfg (секция [audio]) и применяет их к аудио-шинам.
##
## Дерево шин (см. default_bus_layout.tres; недостающие шины создаются здесь):
##   Master ── Music                 радио (громкость ведёт RallyRadio)
##          └─ Vehicle ── Engine     двигатель
##                     ├─ Surface    дорога, гравий, россыпь при заносе
##                     ├─ Wind       ветер
##                     ├─ Effects    турбо, хлопки выхлопа, переключения
##                     └─ Impacts    удары, скрежет, ломающиеся препятствия
##
## Источники звука выбирают шину через `bus_for("engine")` и т.п.: если шины
## нет (старый bus layout, тест без автозагрузки), звук уходит в Vehicle/Master.
extends Node

signal settings_changed

const SETTINGS_PATH := "user://rally_game.cfg"
const SECTION := "audio"

## Регуляторы громкости. `bus` — шина, которой управляет ползунок;
## `parent` — куда шина отправляет звук, если её приходится создавать.
const CHANNELS: Array[Dictionary] = [
	{"id": "master", "bus": "Master", "parent": ""},
	{"id": "music", "bus": "Music", "parent": "Master"},
	{"id": "engine", "bus": "Engine", "parent": "Vehicle"},
	{"id": "surface", "bus": "Surface", "parent": "Vehicle"},
	{"id": "wind", "bus": "Wind", "parent": "Vehicle"},
	{"id": "effects", "bus": "Effects", "parent": "Vehicle"},
	{"id": "impacts", "bus": "Impacts", "parent": "Vehicle"},
]

## Значения по умолчанию: 100 % = микс как задумано, без изменений.
const DEFAULTS := {
	"master": 1.0,
	"music": 1.0,
	"engine": 1.0,
	"surface": 1.0,
	"wind": 1.0,
	"effects": 1.0,
	"impacts": 1.0,
	"muted": false,
	"mute_unfocused": false,
	"radio_enabled": true,
	"music_ducking": true,
	"dynamic_range": 0,
	"mono": false,
	"output_device": "Default",
}

## Динамический диапазон: 0 — широкий (как есть), 1 — средний, 2 — ночной.
const DYNAMIC_RANGE_LABELS: Array[String] = ["Широкий", "Средний", "Ночной режим"]
## Параметры компрессора на Master для каждого режима (кроме «широкого»).
const DYNAMIC_RANGE_PRESETS := {
	1: {"threshold": -18.0, "ratio": 3.0, "gain": 3.0, "attack_us": 20000.0, "release_ms": 250.0},
	2: {"threshold": -30.0, "ratio": 8.0, "gain": 9.0, "attack_us": 8000.0, "release_ms": 300.0},
}

const COMPRESSOR_NAME := "RallyAudio Compressor"
const MONO_NAME := "RallyAudio Mono"
const SILENT_DB := -80.0

# EQ6 bands: 32, 100, 320, 1000, 3200, 10000 Hz. Engine body stays
# audible while sub-rumble and scratchy broadband layers leave it room.
const CABIN_EQ := {
	"engine": [-6.0, 2.0, 1.0, 0.0, -2.5, -8.0],
	"surface": [-9.0, -3.0, -1.0, -2.0, -5.0, -10.0],
	"wind": [-12.0, -6.0, -2.0, -2.0, -5.0, -9.0],
	"effects": [-6.0, 1.0, 0.0, 0.0, -2.0, -5.0],
	"impacts": [-6.0, 0.0, 0.0, -1.0, -4.0, -8.0],
}
const VIEW_BASE := &"rally_audio_view_base"
const VIEW_MODE := &"rally_audio_view_mode"

var _values: Dictionary = {}
var _window_focused: bool = true


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	load_settings()
	ensure_buses()
	apply()


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_APPLICATION_FOCUS_OUT:
			_window_focused = false
			_apply_master()
		NOTIFICATION_APPLICATION_FOCUS_IN:
			_window_focused = true
			_apply_master()


# ---------------------------------------------------------------------------
# Статические помощники (работают и без автозагрузки)
# ---------------------------------------------------------------------------


## Положение ползунка 0..1 → дБ. Квадратичная кривая ближе к слуху:
## 50 % звучит примерно «вдвое тише», а не почти как 100 %.
static func volume_to_db(value: float) -> float:
	if value <= 0.001:
		return SILENT_DB
	return linear_to_db(clampf(value, 0.0, 1.0) * clampf(value, 0.0, 1.0))


## Шина для канала («engine», «surface», …) с запасными вариантами.
static func bus_for(channel: String) -> StringName:
	for entry: Dictionary in CHANNELS:
		if String(entry.id) == channel and AudioServer.get_bus_index(String(entry.bus)) >= 0:
			return StringName(String(entry.bus))
	if AudioServer.get_bus_index("Vehicle") >= 0:
		return &"Vehicle"
	return &"Master"


## Source-local headroom, not a bus change: UI/music and the player's saved
## channel levels stay untouched. Remote cars never inherit their own camera.
static func vehicle_view_trim(car: Node, channel: String) -> float:
	if not is_instance_valid(car) or not "camera_mode" in car:
		return 0.0
	if "external_control" in car and bool(car.get("external_control")):
		return 0.0
	return view_trim_db(int(car.get("camera_mode")), channel)


static func view_trim_db(camera_mode: int, channel: String) -> float:
	if camera_mode == 0:
		return 0.0
	var cockpit := camera_mode == 2
	match channel:
		"engine":
			return -2.0 if cockpit else -1.0
		"surface":
			return -7.0 if cockpit else -3.0
		"wind":
			return -9.0 if cockpit else -4.0
		"effects":
			return -6.0 if cockpit else -3.0
		"impacts":
			return -7.0 if cockpit else -3.0
	return 0.0


## Change only source-local routing; parent Engine/Surface/etc. still own
## user volume/mute. No distance/pan pumping for the driver's own close loops.
## Point impacts retain spatial direction (stable_local = false).
static func apply_vehicle_view(player: AudioStreamPlayer3D, car: Node,
		channel: String, stable_local: bool = false) -> void:
	if not is_instance_valid(player):
		return
	var mode := 0
	if is_instance_valid(car) and "camera_mode" in car:
		if not ("external_control" in car and bool(car.get("external_control"))):
			mode = int(car.get("camera_mode"))
	if int(player.get_meta(VIEW_MODE, -1)) == mode:
		return
	if not player.has_meta(VIEW_BASE):
		player.set_meta(VIEW_BASE, {
			"attenuation": player.attenuation_model,
			"pan": player.panning_strength,
			"filter_db": player.attenuation_filter_db,
		})
	var base: Dictionary = player.get_meta(VIEW_BASE)
	player.bus = bus_for(channel)
	if mode != 0:
		var cabin_bus := "Cabin" + channel.capitalize()
		if AudioServer.get_bus_index(cabin_bus) >= 0:
			player.bus = StringName(cabin_bus)
	player.attenuation_model = int(base.attenuation) as AudioStreamPlayer3D.AttenuationModel
	player.panning_strength = float(base.pan)
	player.attenuation_filter_db = float(base.filter_db)
	if mode != 0 and stable_local:
		player.attenuation_model = AudioStreamPlayer3D.ATTENUATION_DISABLED
		player.panning_strength = 0.15
		# Cabin EQ, not the distance low-pass, now defines the local timbre.
		player.attenuation_filter_db = 0.0
	player.set_meta(VIEW_MODE, mode)


## Godot's legacy limiter applies makeup = ceiling - threshold BEFORE
## limiting. Equal values make it a unity-gain safety ceiling, not a +7 dB
## loudness effect. Disable its discontinuous soft-clip branch below 0 dBFS.
static func configure_safety_limiter(limiter: AudioEffectLimiter, ceiling: float) -> void:
	limiter.ceiling_db = ceiling
	limiter.threshold_db = ceiling
	limiter.soft_clip_db = 0.0


static func _bus_name(channel: String) -> String:
	for entry: Dictionary in CHANNELS:
		if String(entry.id) == channel:
			return String(entry.bus)
	return ""


## Создать недостающие шины каналов. Безопасно вызывать сколько угодно раз.
static func ensure_buses() -> void:
	# Vehicle нужна как родитель машинных каналов; RallyRadio выставит ей
	# громкость и лимитер, здесь только гарантируем, что она есть.
	_ensure_bus("Vehicle", "Master")
	for entry: Dictionary in CHANNELS:
		var parent := String(entry.parent)
		if parent.is_empty():
			continue
		_ensure_bus(String(entry.bus), parent)
	_ensure_cabin_buses()
	# Migrate only our authored safety effects, never a user's custom chain.
	for bus_name: String in ["Master", "Music", "Vehicle"]:
		var index := AudioServer.get_bus_index(bus_name)
		var ceiling := -1.0 if bus_name == "Master" else (-2.0 if bus_name == "Music" else -3.0)
		var has_limiter := false
		for slot in range(AudioServer.get_bus_effect_count(index)):
			var effect := AudioServer.get_bus_effect(index, slot) as AudioEffectLimiter
			if effect == null:
				continue
			has_limiter = true
			if effect.resource_name in ["Limiter", bus_name + " Limiter"]:
				configure_safety_limiter(effect, ceiling)
		if not has_limiter:
			var safety := AudioEffectLimiter.new()
			safety.resource_name = bus_name + " Limiter"
			configure_safety_limiter(safety, ceiling)
			AudioServer.add_bus_effect(index, safety)


static func _ensure_cabin_buses() -> void:
	for channel: String in CABIN_EQ:
		var bus_name := "Cabin" + channel.capitalize()
		_ensure_bus(bus_name, String(bus_for(channel)))
		var index := AudioServer.get_bus_index(bus_name)
		# Small reserve for the engine's positive low-mid EQ bands.
		AudioServer.set_bus_volume_db(index, -3.0 if channel == "engine" else -1.0)
		var found := false
		for slot in range(AudioServer.get_bus_effect_count(index)):
			if AudioServer.get_bus_effect(index, slot).resource_name == "Rally Cabin EQ":
				found = true
		if found:
			continue
		var eq := AudioEffectEQ6.new()
		eq.resource_name = "Rally Cabin EQ"
		for band in range(eq.get_band_count()):
			eq.set_band_gain_db(band, float(CABIN_EQ[channel][band]))
		AudioServer.add_bus_effect(index, eq)


static func _ensure_bus(bus_name: String, parent: String) -> void:
	if AudioServer.get_bus_index(bus_name) >= 0:
		return
	AudioServer.add_bus()
	var index := AudioServer.bus_count - 1
	AudioServer.set_bus_name(index, bus_name)
	AudioServer.set_bus_send(index, parent)


static func supports_output_device_selection() -> bool:
	if OS.has_feature("web") or OS.has_feature("mobile"):
		return false
	return AudioServer.get_driver_name() != "Dummy" and DisplayServer.get_name() != "headless"


# ---------------------------------------------------------------------------
# Хранилище
# ---------------------------------------------------------------------------


func load_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_PATH)
	_values.clear()
	for key: String in DEFAULTS:
		var fallback: Variant = DEFAULTS[key]
		var value: Variant = cfg.get_value(SECTION, key, fallback)
		# Повреждённые типы молча заменяются заводскими значениями.
		if typeof(value) != typeof(fallback):
			if typeof(fallback) == TYPE_FLOAT and typeof(value) == TYPE_INT:
				value = float(value)
			else:
				value = fallback
		_values[key] = value
	for entry: Dictionary in CHANNELS:
		var id := String(entry.id)
		_values[id] = clampf(float(_values[id]), 0.0, 1.0)
	_values["dynamic_range"] = clampi(int(_values["dynamic_range"]), 0, DYNAMIC_RANGE_LABELS.size() - 1)


func _save() -> void:
	# Файл общий с графикой (секция [video]): перечитываем его перед записью,
	# чтобы не затереть то, что успело сохранить окно графики.
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_PATH)
	for key: String in _values:
		cfg.set_value(SECTION, key, _values[key])
	cfg.save(SETTINGS_PATH)


func get_setting(key: String) -> Variant:
	if _values.is_empty():
		load_settings()
	return _values.get(key, DEFAULTS.get(key))


func set_setting(key: String, value: Variant) -> void:
	if not DEFAULTS.has(key):
		push_warning("RallyAudio: неизвестная настройка " + key)
		return
	if _values.is_empty():
		load_settings()
	var old: Variant = _values.get(key)
	if typeof(old) == typeof(value) and old == value:
		return
	_values[key] = value
	_save()
	apply()
	settings_changed.emit()


func reset_to_defaults() -> void:
	_values = DEFAULTS.duplicate()
	_save()
	apply()
	settings_changed.emit()


# ---------------------------------------------------------------------------
# Удобный доступ
# ---------------------------------------------------------------------------


func volume(channel: String) -> float:
	return float(get_setting(channel))


func set_volume(channel: String, value: float) -> void:
	set_setting(channel, clampf(value, 0.0, 1.0))


## Пользовательская поправка громкости музыки, дБ. Её добавляет RallyRadio
## к своей громкости шины Music (шиной радио управляет само — для mute-фейда).
func music_offset_db() -> float:
	return volume_to_db(volume("music"))


func radio_enabled() -> bool:
	return bool(get_setting("radio_enabled"))


func music_ducking_enabled() -> bool:
	return bool(get_setting("music_ducking"))


func output_devices() -> PackedStringArray:
	if not supports_output_device_selection():
		return PackedStringArray(["Default"])
	return AudioServer.get_output_device_list()


# ---------------------------------------------------------------------------
# Применение к шинам
# ---------------------------------------------------------------------------


func apply() -> void:
	ensure_buses()
	for entry: Dictionary in CHANNELS:
		var id := String(entry.id)
		# Master и Music ведутся отдельно: mute/фокус и фейд радио.
		if id == "master" or id == "music":
			continue
		var index := AudioServer.get_bus_index(String(entry.bus))
		if index < 0:
			continue
		var value := volume(id)
		AudioServer.set_bus_volume_db(index, volume_to_db(value))
		AudioServer.set_bus_mute(index, value <= 0.001)
	_apply_master()
	_apply_dynamic_range()
	_apply_mono()
	_apply_output_device()
	_apply_radio()


func _apply_master() -> void:
	var value := volume("master")
	AudioServer.set_bus_volume_db(0, volume_to_db(value))
	var silent: bool = bool(get_setting("muted")) or value <= 0.001
	if not _window_focused and bool(get_setting("mute_unfocused")):
		silent = true
	AudioServer.set_bus_mute(0, silent)


func _find_effect(bus_index: int, effect_name: String) -> int:
	for i in range(AudioServer.get_bus_effect_count(bus_index)):
		var effect := AudioServer.get_bus_effect(bus_index, i)
		if effect != null and effect.resource_name == effect_name:
			return i
	return -1


func _apply_dynamic_range() -> void:
	var mode := int(get_setting("dynamic_range"))
	var slot := _find_effect(0, COMPRESSOR_NAME)
	if slot < 0:
		if mode == 0:
			return
		var created := AudioEffectCompressor.new()
		created.resource_name = COMPRESSOR_NAME
		# Перед лимитером Master: компрессор выравнивает, лимитер ловит пики.
		AudioServer.add_bus_effect(0, created, 0)
		slot = _find_effect(0, COMPRESSOR_NAME)
	var compressor := AudioServer.get_bus_effect(0, slot) as AudioEffectCompressor
	if compressor == null:
		return
	if DYNAMIC_RANGE_PRESETS.has(mode):
		var preset: Dictionary = DYNAMIC_RANGE_PRESETS[mode]
		compressor.threshold = float(preset.threshold)
		compressor.ratio = float(preset.ratio)
		compressor.gain = float(preset.gain)
		compressor.attack_us = float(preset.attack_us)
		compressor.release_ms = float(preset.release_ms)
	AudioServer.set_bus_effect_enabled(0, slot, mode != 0)


func _apply_mono() -> void:
	var mono := bool(get_setting("mono"))
	var slot := _find_effect(0, MONO_NAME)
	if slot < 0:
		if not mono:
			return
		# StereoEnhance с pan_pullout = 0 сводит левый и правый каналы в центр.
		var created := AudioEffectStereoEnhance.new()
		created.resource_name = MONO_NAME
		created.pan_pullout = 0.0
		created.time_pullout_ms = 0.0
		AudioServer.add_bus_effect(0, created, 0)
		slot = _find_effect(0, MONO_NAME)
	AudioServer.set_bus_effect_enabled(0, slot, mono)


func _apply_output_device() -> void:
	if not supports_output_device_selection():
		return
	var wanted := String(get_setting("output_device"))
	if not output_devices().has(wanted):
		wanted = "Default"
	if AudioServer.output_device != wanted:
		AudioServer.output_device = wanted


func _apply_radio() -> void:
	var radio := get_node_or_null("/root/RallyRadio")
	if radio != null and radio.has_method("set_muted"):
		radio.call("set_muted", not radio_enabled())
