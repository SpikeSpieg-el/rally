## Автозагрузка RallyGame. Держит выбор меню между сценами и рекорды.
## Карты больше не генерируются случайно: у каждой трассы свой ресурс
## (data/tracks/*.tres) и свой рекорд по id трассы.
##
## Здесь же живут ПОГОДА, ХАРАКТЕР ТРАССЫ и сид «Живой ленты»:
##   * погода и профиль полотна выбираются в меню и запоминаются в
##     user://rally_conditions.cfg;
##   * сид процедурной трассы сохраняется там же, поэтому «перегенерировать»
##     можно сколько угодно — последний сид переживёт перезапуск игры,
##     а трасса по нему всегда собирается заново один в один.
extends Node

const GameConfigType = preload("res://scripts/data/rally_game_config.gd")
const CarSetupType = preload("res://scripts/data/rally_car_setup.gd")
const GameSettingsType = preload("res://scripts/ui/game_settings.gd")
const CarModels = preload("res://scripts/car_models.gd")
const CarCustomization = preload("res://scripts/car_customization.gd")
const WebRenderGovernor = preload("res://scripts/ui/web_render_governor.gd")
## Варианты времени суток в меню: как на трассе, утро, день, вечер, ночь.
const TIME_CHOICE_COUNT := 5
## Коробка из главного меню: 0 — автомат, 1 — ручная, 2 — ручная + сцепление.
## Совпадает с RallyCarSetup.Transmission, поэтому индекс передаётся в машину как есть.
const TRANSMISSION_CHOICE_COUNT := 3

signal selection_changed
signal race_started
## Изменилась погода или характер трассы.
signal conditions_changed
## У «Живой ленты» сменился и сохранён сид генерации.
signal live_seed_changed(track_id: String, seed_value: int)

@export_file("*.tres") var config_path: String = "res://data/rally_game_config.tres"
@export var records_path: String = "user://rally_records.cfg"
## Настройки условий заезда и сохранённые сиды. Не в res:// — файл пишется
## во время игры (в экспортированной сборке res:// только для чтения).
@export var conditions_path: String = "user://rally_conditions.cfg"

var config: GameConfigType = null
var track_index: int = 0
var setup_index: int = 0
var vehicle_id: String = "mitsubishi"
var weather_index: int = 0
## Время суток из меню: 0 — как на трассе, 1 — утро, 2 — день, 3 — вечер, 4 — ночь.
var time_index: int = 0
## Коробка передач игрока. Не часть пресета машины: задаётся отдельно в меню.
var transmission_index: int = 0
var profile_index: int = 0
var current_track: Resource = null
var current_setup: Resource = null
var current_weather: Resource = null
var current_profile: Resource = null
var last_time: float = 0.0
var is_new_record: bool = false
## Только заезд, запущенный из меню, подменяет сценический setup_override.
## При прямом F6 настройки машины, назначенные в сцене, остаются приоритетными.
var _race_uses_selected_setup: bool = false
var _records := ConfigFile.new()
var _conditions := ConfigFile.new()

## Режим гонки с ИИ-соперниками (общие обучающиеся гонщики, см. scripts/ai/).
## false — классический тайм-триал без соперников (как раньше).
var ai_race_enabled: bool = true
var ai_rival_count: int = 5

# Марафон живёт только в текущей сессии; выбранный в меню сид не меняется.
var marathon_seeds: Array[int] = []
var marathon_times: Array[float] = []
var marathon_index: int = 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	GameSettingsType.apply_platform_defaults(get_viewport())
	# Браузер/телефон: авто-снижение масштаба 3D при просадке FPS. На ПК не создаём.
	if GameSettingsType.is_low_power_runtime():
		var governor := WebRenderGovernor.new()
		governor.name = "WebRenderGovernor"
		add_child(governor)
	load_config()
	load_records()
	load_conditions()
	track_index = clampi(config.default_track_index, 0, maxi(0, config.track_count() - 1)) if config != null else 0
	setup_index = clampi(config.default_setup_index, 0, maxi(0, config.setup_count() - 1)) if config != null else 0
	weather_index = 0
	profile_index = 0
	if config != null:
		weather_index = clampi(
			config.default_weather_index, 0, maxi(0, config.weather_count() - 1)
		)
		profile_index = clampi(
			config.default_profile_index, 0, maxi(0, config.profile_count() - 1)
		)
	_restore_saved_selection()
	_apply_saved_live_seeds()


func load_config() -> void:
	if config != null:
		return
	if ResourceLoader.exists(config_path):
		var loaded: Resource = ResourceLoader.load(config_path)
		if loaded is GameConfigType:
			config = loaded
			if not config.records_path.is_empty():
				records_path = config.records_path
	if config == null:
		config = GameConfigType.new()
	# Новые сцены rally_car*.tscn становятся машинами сами.
	CarModels.sync_registry(config)


func load_records() -> void:
	_records.clear()
	_records.load(records_path)


func save_records() -> void:
	_records.save(records_path)


# ------------------------------------------------------- условия и сиды


func load_conditions() -> void:
	_conditions.clear()
	_conditions.load(conditions_path)
	_migrate_legacy_garage()


func save_conditions() -> Error:
	return _conditions.save(conditions_path)


## Выбор из прошлой сессии (трасса, сетап, погода, профиль) — если он есть.
func _restore_saved_selection() -> void:
	if _conditions.has_section("selection"):
		var saved_vehicle := String(_conditions.get_value("selection", "vehicle_id", ""))
		vehicle_id = saved_vehicle if config != null and config.has_vehicle(saved_vehicle) \
				else _default_vehicle()
		track_index = clampi(
			int(_conditions.get_value("selection", "track_index", track_index)),
			0, maxi(0, track_count() - 1)
		)
		setup_index = clampi(
			int(_conditions.get_value("selection", "setup_index", setup_index)),
			0, maxi(0, setup_count() - 1)
		)
		var selected_custom := String(_conditions.get_value("selection", "setup_custom_id", ""))
		var custom_position := _custom_ids(vehicle_id).find(selected_custom)
		if not selected_custom.is_empty() and custom_position >= 0:
			setup_index = config.setup_count(vehicle_id) + custom_position
		weather_index = clampi(
			int(_conditions.get_value("selection", "weather_index", weather_index)),
			0, maxi(0, weather_count() - 1)
		)
		profile_index = clampi(
			int(_conditions.get_value("selection", "profile_index", profile_index)),
			0, maxi(0, profile_count() - 1)
		)
		time_index = clampi(
			int(_conditions.get_value("selection", "time_index", time_index)),
			0, TIME_CHOICE_COUNT - 1
		)
		transmission_index = clampi(
			int(_conditions.get_value("selection", "transmission_index", transmission_index)),
			0, TRANSMISSION_CHOICE_COUNT - 1
		)
	ai_race_enabled = _conditions.get_value("ai", "enabled", true)
	ai_rival_count = clampi(int(_conditions.get_value("ai", "count", 5)), 0, 10)
	current_track = get_track(track_index)
	current_setup = get_custom_setup(setup_index)
	current_weather = get_weather(weather_index)
	current_profile = get_profile(profile_index)


func _save_selection() -> void:
	_conditions.set_value("selection", "track_index", track_index)
	_conditions.set_value("selection", "vehicle_id", vehicle_id)
	_conditions.set_value("selection", "setup_index", setup_index)
	var custom_position := setup_index - config.setup_count(vehicle_id) if config != null else -1
	var ids := _custom_ids(vehicle_id)
	_conditions.set_value("selection", "setup_custom_id", String(ids[custom_position]) if custom_position >= 0 and custom_position < ids.size() else "")
	_conditions.set_value("selection", "weather_index", weather_index)
	_conditions.set_value("selection", "profile_index", profile_index)
	_conditions.set_value("selection", "time_index", time_index)
	_conditions.set_value("selection", "transmission_index", transmission_index)
	_conditions.set_value("ai", "enabled", ai_race_enabled)
	_conditions.set_value("ai", "count", ai_rival_count)
	save_conditions()


## Настройки бесконтактной ИИ-гонки.
func get_ai_race_enabled() -> bool:
	return ai_race_enabled


func get_ai_rival_count() -> int:
	return ai_rival_count


func set_ai_race_enabled(value: bool) -> void:
	ai_race_enabled = value
	_conditions.set_value("ai", "enabled", ai_race_enabled)
	save_conditions()


func set_ai_rival_count(value: int) -> void:
	ai_rival_count = clampi(value, 0, 10)
	_conditions.set_value("ai", "count", ai_rival_count)
	save_conditions()


## Сид, который был сохранён для этой трассы (или fallback).
func get_saved_seed(track_id: String, fallback: int) -> int:
	if track_id.is_empty():
		return fallback
	return int(_conditions.get_value("seeds", track_id, fallback))


## Запомнить сид «Живой ленты». Именно этот вызов делает сид «сохранённым»:
## при следующем запуске трасса соберётся из него же.
func remember_live_seed(track_id: String, seed_value: int) -> void:
	if track_id.is_empty():
		return
	_conditions.set_value("seeds", track_id, seed_value)
	save_conditions()
	live_seed_changed.emit(track_id, seed_value)


## Наложить сохранённый сид на ресурс процедурной трассы.
func apply_saved_seed(track: Resource) -> void:
	if track == null:
		return
	if not bool(track.get("procedural")):
		return
	var track_id: String = String(track.get("id"))
	var current: int = int(track.get("generation_seed"))
	track.set("generation_seed", get_saved_seed(track_id, current))


func _apply_saved_live_seeds() -> void:
	if config == null:
		return
	for track in config.tracks:
		apply_saved_seed(track)


## Новый случайный сид для процедурной трассы. Сид сразу сохраняется,
## поэтому «перегенерировать» не теряет карту: её всегда можно вернуть.
func reroll_live_seed(track: Resource) -> int:
	if track == null:
		return 0
	var current: int = int(track.get("generation_seed"))
	var value: int = current
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	# Один и тот же сид не выдаём дважды подряд: иначе кнопка «не работает».
	for attempt in range(8):
		value = rng.randi_range(1, 999999999)
		if value != current:
			break
	track.set("generation_seed", value)
	remember_live_seed(String(track.get("id")), value)
	return value


## Создаём сразу весь календарь: повторы этапа и рестарт используют тот же сид.
func begin_marathon(count: int) -> bool:
	clear_marathon()
	if count not in [3, 5] or current_track == null or not bool(current_track.get("procedural")):
		return false
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	while marathon_seeds.size() < count:
		var value := rng.randi_range(1, 999999999)
		if not marathon_seeds.has(value):
			marathon_seeds.append(value)
	return true


func clear_marathon() -> void:
	marathon_seeds.clear()
	marathon_times.clear()
	marathon_index = 0


func marathon_active() -> bool:
	return not marathon_seeds.is_empty() and marathon_index < marathon_seeds.size()


func marathon_seed() -> int:
	return marathon_seeds[marathon_index] if marathon_active() else 0


## Считаем результат ровно один раз; повторная кнопка не удвоит время.
func finish_marathon_stage(seconds: float) -> bool:
	if not marathon_active() or not is_finite(seconds) or seconds <= 0.0 or marathon_times.size() != marathon_index:
		return false
	marathon_times.append(seconds)
	return true


func marathon_total() -> float:
	var total := 0.0
	for value in marathon_times:
		total += value
	return total


func marathon_has_next() -> bool:
	return marathon_active() and marathon_times.size() == marathon_index + 1 and marathon_index + 1 < marathon_seeds.size()


func next_marathon_stage() -> bool:
	if not marathon_has_next():
		return false
	marathon_index += 1
	restart_race()
	return true


func get_best_time(key: String) -> float:
	return float(_records.get_value("records", key, 0.0))


## Возвращает true, если это новый рекорд.
func submit_time(key: String, time: float) -> bool:
	var best: float = get_best_time(key)
	if time <= 0.0 or (best > 0.0 and time >= best):
		return false
	_records.set_value("records", key, time)
	save_records()
	return true


## Рекорд на контрольной точке (split). Ключ: "<track_id>_cp<i>".
func submit_split(key: String, time: float) -> bool:
	var best: float = get_best_split(key)
	if time <= 0.0 or (best > 0.0 and time >= best):
		return false
	_records.set_value("splits", key, time)
	save_records()
	return true


func get_best_split(key: String) -> float:
	return float(_records.get_value("splits", key, 0.0))


func get_track(index: int) -> Resource:
	return config.get_track(index) if config != null else null


func get_setup(index: int, for_vehicle: String = "") -> Resource:
	var vehicle := for_vehicle if not for_vehicle.is_empty() else self.vehicle_id
	if config == null or index < 0 or index >= setup_count(vehicle):
		return null
	if index < base_setup_count(vehicle):
		return config.get_setup(index, vehicle)
	var ids: Array = _custom_ids(vehicle)
	var offset := index - base_setup_count(vehicle)
	var section := "custom_garage_" + String(ids[offset])
	var base := _find_base(String(_conditions.get_value(section, "base_id", "")), vehicle)
	if base == null:
		return null
	var result := base.duplicate(true) as CarSetupType
	CarCustomization.read_setup(_conditions, section, result, base)
	result.display_name = String(_conditions.get_value(section, "name", base.display_name + " · СВОЙ"))
	result.id = "custom_" + String(ids[offset])
	return result


func get_weather(index: int) -> Resource:
	return config.get_weather(index) if config != null else null


func get_profile(index: int) -> Resource:
	return config.get_profile(index) if config != null else null


func track_count() -> int:
	return config.track_count() if config != null else 0


## Число готовых пресетов выбранной машины.
func base_setup_count(for_vehicle: String = "") -> int:
	var vehicle := for_vehicle if not for_vehicle.is_empty() else self.vehicle_id
	return config.setup_count(vehicle) if config != null else 0


## Все пункты списка для машины: готовые пресеты плюс её собственные записи.
func setup_count(for_vehicle: String = "") -> int:
	if config == null:
		return 0
	var vehicle := for_vehicle if not for_vehicle.is_empty() else self.vehicle_id
	return config.setup_count(vehicle) + _custom_ids(vehicle).size()


func weather_count() -> int:
	return config.weather_count() if config != null else 0


func profile_count() -> int:
	return config.profile_count() if config != null else 0


func select_track(index: int) -> void:
	track_index = clampi(index, 0, maxi(0, track_count() - 1))
	current_track = get_track(track_index)
	_save_selection()
	selection_changed.emit()


## Машина по умолчанию из конфига: первая в списке data/vehicles/*.tres.
func _default_vehicle() -> String:
	return config.default_vehicle_id() if config != null else "mitsubishi"


func select_vehicle(id: String) -> void:
	# Неизвестный id (например, из старого сохранения) — машина по умолчанию.
	vehicle_id = id if config != null and config.has_vehicle(id) else _default_vehicle()
	# Списки пресетов у машин разные: старый индекс мог оказаться за границей
	# списка новой машины, поэтому выбираем ближайший допустимый пункт.
	setup_index = clampi(setup_index, 0, maxi(0, setup_count() - 1))
	current_setup = get_custom_setup(setup_index)
	_save_selection()
	selection_changed.emit()


## Прямой запуск сцены сохраняет сценический автомобиль, как и setup.
func get_race_vehicle_id() -> String:
	return vehicle_id if _race_uses_selected_setup else _default_vehicle()


func select_setup(index: int) -> void:
	setup_index = clampi(index, 0, maxi(0, setup_count() - 1))
	current_setup = get_custom_setup(setup_index)
	_save_selection()
	selection_changed.emit()


## Заводские ресурсы всегда остаются неизменными; пользовательские — отдельные записи.
func get_custom_setup(index: int) -> CarSetupType:
	var selected := get_setup(index) as CarSetupType
	return selected.duplicate(true) as CarSetupType if selected != null else null


## Свои пресеты хранятся отдельно для каждой машины: правка одной машины не
## должна подменять настройки другой. Старые записи лежат под ключом «ids»
## и принадлежат машине по умолчанию — так их видит прежнее сохранение.
func _custom_ids(for_vehicle: String = "") -> Array:
	var vehicle := for_vehicle if not for_vehicle.is_empty() else self.vehicle_id
	var ids: Variant = _conditions.get_value("custom_garage", _ids_key(vehicle), [])
	return ids if ids is Array else []


func _find_base(id: String, for_vehicle: String = "") -> CarSetupType:
	var target := for_vehicle if not for_vehicle.is_empty() else self.vehicle_id
	if config != null:
		for resource in config.setups_for(target):
			var base := resource as CarSetupType
			if base != null and base.id == id:
				return base
	return null


func get_setup_base(index: int) -> CarSetupType:
	if config == null or index < 0 or index >= setup_count():
		return null
	if index < config.setup_count(vehicle_id):
		return config.get_setup(index, vehicle_id) as CarSetupType
	var ids := _custom_ids(vehicle_id)
	var offset := index - config.setup_count(vehicle_id)
	return _find_base(String(_conditions.get_value("custom_garage_" + String(ids[offset]), "base_id", "")), vehicle_id)


## Ключ списка пользовательских пресетов: у каждой машины свой.
func _ids_key(for_vehicle: String) -> String:
	return "ids" if for_vehicle == _default_vehicle() else for_vehicle + "_ids"


func _copy_conditions() -> ConfigFile:
	var staged := ConfigFile.new()
	for section in _conditions.get_sections():
		for key in _conditions.get_section_keys(section):
			staged.set_value(section, key, _conditions.get_value(section, key))
	return staged


## При создании возвращает новый индекс; при ошибке записи — -1.
func save_user_setup(source_index: int, setup: CarSetupType, name_text: String, create_new: bool) -> int:
	var base := get_setup_base(source_index)
	var clean_name := name_text.strip_edges().substr(0, 60)
	if base == null or setup == null or clean_name.is_empty():
		return -1
	var staged := _copy_conditions()
	var vehicle := vehicle_id
	var ids: Array = _custom_ids(vehicle).duplicate()
	var base_count := config.setup_count(vehicle)
	var index := source_index
	var id: String
	if create_new:
		var serial := int(staged.get_value("custom_garage", "next_id", 1))
		id = str(serial)
		while ids.has(id):
			serial += 1
			id = str(serial)
		staged.set_value("custom_garage", "next_id", serial + 1)
		ids.append(id)
		staged.set_value("custom_garage", _ids_key(vehicle), ids)
		index = base_count + ids.size() - 1
	else:
		if source_index < base_count:
			return -1
		id = String(ids[source_index - base_count])
	var section := "custom_garage_" + id
	staged.set_value(section, "base_id", base.id)
	staged.set_value(section, "name", clean_name)
	CarCustomization.write_setup(staged, section, CarCustomization.normalized_setup(setup, base))
	var error := staged.save(conditions_path)
	if error != OK:
		push_warning("Не удалось сохранить настройки гаража: %s" % error_string(error))
		return -1
	_conditions = staged
	current_setup = get_custom_setup(setup_index)
	selection_changed.emit()
	return index


## Старые garage_<id> переносим в отдельные пользовательские записи один раз.
func _migrate_legacy_garage() -> void:
	if config == null or bool(_conditions.get_value("custom_garage", "legacy_migrated", false)):
		return
	var staged := _copy_conditions()
	var ids: Array = _custom_ids(_default_vehicle()).duplicate()
	var serial := int(staged.get_value("custom_garage", "next_id", 1))
	var old_selection := int(staged.get_value("selection", "setup_index", -1))
	for i in range(config.setup_count()):
		var base := config.get_setup(i) as CarSetupType
		if base == null or not staged.has_section("garage_" + base.id):
			continue
		while ids.has(str(serial)):
			serial += 1
		var id := str(serial)
		serial += 1
		var copy := base.duplicate(true) as CarSetupType
		CarCustomization.read_setup(staged, "garage_" + base.id, copy, base)
		var section := "custom_garage_" + id
		staged.set_value(section, "base_id", base.id)
		staged.set_value(section, "name", base.display_name + " · МОЙ")
		CarCustomization.write_setup(staged, section, copy)
		ids.append(id)
		if old_selection == i:
			staged.set_value("selection", "setup_index", config.setup_count() + ids.size() - 1)
			staged.set_value("selection", "setup_custom_id", id)
	staged.set_value("custom_garage", "ids", ids)
	staged.set_value("custom_garage", "next_id", serial)
	staged.set_value("custom_garage", "legacy_migrated", true)
	# Даже при ошибке записи старые данные остаются нетронутыми и доступны в сессии.
	if staged.save(conditions_path) != OK:
		push_warning("Не удалось перенести старые настройки гаража на диск")
	_conditions = staged


func select_weather(index: int) -> void:
	weather_index = clampi(index, 0, maxi(0, weather_count() - 1))
	current_weather = get_weather(weather_index)
	_save_selection()
	conditions_changed.emit()


## Время суток: 0 — как на трассе, 1 — утро, 2 — день, 3 — вечер, 4 — ночь.
func select_time(index: int) -> void:
	time_index = clampi(index, 0, TIME_CHOICE_COUNT - 1)
	_save_selection()
	conditions_changed.emit()


## Коробка передач игрока: 0 — автомат, 1 — ручная, 2 — ручная + сцепление.
func select_transmission(index: int) -> void:
	transmission_index = clampi(index, 0, TRANSMISSION_CHOICE_COUNT - 1)
	_save_selection()
	conditions_changed.emit()


func select_profile(index: int) -> void:
	profile_index = clampi(index, 0, maxi(0, profile_count() - 1))
	current_profile = get_profile(profile_index)
	_save_selection()
	conditions_changed.emit()


## Ключ рекорда с учётом условий: на одном и том же спецучастке мокрая
## глина и сухой асфальт — разные заезды, и рекорды у них разные.
func record_key_for(track: Resource) -> String:
	if track == null:
		return ""
	var base: String = ""
	if track.has_method("get_record_key"):
		base = String(track.call("get_record_key"))
	else:
		base = String(track.get("id"))
	var weather_id: String = conditions_id(current_weather)
	var profile_id: String = conditions_id(current_profile)
	if weather_id == "default" and profile_id == "gravel" and time_index == 0:
		# Нейтральные условия — прежний ключ без приставки: рекорды,
		# поставленные до появления погоды, остаются на месте.
		return base
	var key := "%s|%s|%s" % [base, weather_id, profile_id]
	if time_index != 0:
		# День и ночь — отдельные заезды: рекорд у каждого свой.
		key += "|time%d" % time_index
	return key


static func conditions_id(resource: Resource) -> String:
	if resource == null:
		return "default"
	var value: String = String(resource.get("id"))
	return value if not value.is_empty() else "default"


func get_race_setup_override() -> CarSetupType:
	if not _race_uses_selected_setup:
		return null
	return current_setup as CarSetupType


## Заезд запущен из меню. Сцена этапа в этом случае не подменяет выбранную
## трассу своим `track_override`: иначе «Живая лента» ехала бы по ночному
## лесу, потому что делит с ним общую сцену. Прямой запуск сцены (F6) флаг
## не поднимает — там `track_override` остаётся главным.
func is_menu_race() -> bool:
	return _race_uses_selected_setup


## Есть ли тест-полигон в конфиге: от этого зависит кнопка главного экрана.
func has_test_polygon() -> bool:
	return config != null and config.test_track != null


## Прямой вход в тест-полигон. Выбор трассы в меню не меняем: после полигона
## меню откроется на прежней трассе, а не на «тестовой».
func start_test_polygon() -> void:
	if not has_test_polygon():
		return
	clear_marathon()
	current_track = config.test_track
	start_race()


func start_race() -> void:
	_race_uses_selected_setup = true
	last_time = 0.0
	is_new_record = false
	get_tree().paused = false
	race_started.emit()
	var track_name: String = ""
	if current_track != null:
		track_name = current_track.get("display_name")
	begin_loading(track_name)
	# Ждём, пока затемнение полностью перекроет меню: сцена этапа не должна
	# «протекать» сквозь старый экран во время генерации трассы.
	var token := _loading_fade_token
	await get_tree().create_timer(0.22, true).timeout
	if token != _loading_fade_token:
		return
	await get_tree().process_frame
	call_deferred("_change_scene", _stage_scene_path())


## Сцена заезда: своя у трассы (участки со своей обстановкой и светом) или
## общая из RallyGameConfig.
func _stage_scene_path() -> String:
	if current_track != null:
		var own: String = String(current_track.get("stage_scene"))
		if not own.is_empty():
			return own
	if config != null and not config.stage_scene.is_empty():
		return config.stage_scene
	return "res://scenes/rally_stage.tscn"


func restart_race() -> void:
	var tree := get_tree()
	var scene: Node = tree.current_scene if tree != null else null
	if scene != null and scene.has_method("can_restart_in_place") and bool(scene.call("can_restart_in_place")):
		last_time = 0.0
		is_new_record = false
		race_started.emit()
		scene.call("restart_in_place")
		return
	start_race()


func goto_menu() -> void:
	clear_marathon()
	_race_uses_selected_setup = false
	get_tree().paused = false
	finish_loading()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	var scene_path: String = config.menu_scene if config != null and not config.menu_scene.is_empty() else "res://scenes/title_screen.tscn"
	call_deferred("_change_scene", scene_path)


func quit_game() -> void:
	get_tree().paused = false
	get_tree().quit()


func _change_scene(scene_path: String) -> void:
	if not ResourceLoader.exists(scene_path):
		push_error("RallyGame: сцена не найдена: " + scene_path)
		return
	get_tree().change_scene_to_file(scene_path)


# ---------------------------------------------------------------- загрузка

## Экран загрузки живёт на этом autoload, поэтому переживает смену сцены:
## его видно и между меню и заездом, пока мир этапа генерируется по кадрам.
var _loading_root: CanvasLayer = null
var _loading_backdrop: ColorRect = null
var _loading_center: CenterContainer = null
var _loading_title: Label = null
var _loading_track: Label = null
var _loading_status: Label = null
var _loading_bar: ProgressBar = null
var _loading_tween: Tween = null
var _loading_fade_token: int = 0


func _build_loading_screen() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 100
	layer.process_mode = Node.PROCESS_MODE_ALWAYS

	var backdrop := ColorRect.new()
	backdrop.color = Color(0.012, 0.022, 0.032, 1.0)
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(backdrop)
	_loading_backdrop = backdrop

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(center)
	_loading_center = center

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	center.add_child(box)

	var eyebrow := Label.new()
	eyebrow.text = "RALLY  •  ЗАГРУЗКА"
	eyebrow.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	eyebrow.add_theme_color_override("font_color", Color(0.98, 0.45, 0.06, 1.0))
	eyebrow.add_theme_font_size_override("font_size", 13)
	box.add_child(eyebrow)

	_loading_title = Label.new()
	_loading_title.text = "ГЕНЕРАЦИЯ СПЕЦУЧАСТКА"
	_loading_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_loading_title.add_theme_color_override("font_color", Color(0.96, 0.97, 0.99, 1.0))
	_loading_title.add_theme_font_size_override("font_size", 30)
	box.add_child(_loading_title)

	_loading_track = Label.new()
	_loading_track.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_loading_track.add_theme_color_override("font_color", Color(0.62, 0.73, 0.83, 1.0))
	_loading_track.add_theme_font_size_override("font_size", 16)
	box.add_child(_loading_track)

	var progress_row := HBoxContainer.new()
	progress_row.add_theme_constant_override("separation", 12)
	box.add_child(progress_row)

	_loading_bar = ProgressBar.new()
	_loading_bar.custom_minimum_size = Vector2(420.0, 18.0)
	_loading_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_loading_bar.min_value = 0.0
	_loading_bar.max_value = 1.0
	_loading_bar.step = 0.001
	_loading_bar.show_percentage = false
	var bar_bg := StyleBoxFlat.new()
	bar_bg.bg_color = Color(0.05, 0.075, 0.10, 1.0)
	bar_bg.set_border_width_all(1)
	bar_bg.border_color = Color(0.32, 0.42, 0.52, 0.6)
	bar_bg.set_corner_radius_all(6)
	var bar_fill := StyleBoxFlat.new()
	bar_fill.bg_color = Color(0.98, 0.45, 0.06, 1.0)
	bar_fill.set_corner_radius_all(6)
	_loading_bar.add_theme_stylebox_override("background", bar_bg)
	_loading_bar.add_theme_stylebox_override("fill", bar_fill)
	progress_row.add_child(_loading_bar)

	var percent := Label.new()
	percent.name = "Percent"
	percent.custom_minimum_size.x = 44.0
	percent.add_theme_color_override("font_color", Color(0.68, 0.78, 0.86, 1.0))
	percent.add_theme_font_size_override("font_size", 13)
	percent.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	percent.text = "0 %"
	_loading_bar.set_meta("percent_label", percent)
	progress_row.add_child(percent)

	_loading_status = Label.new()
	_loading_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_loading_status.add_theme_color_override("font_color", Color(0.55, 0.66, 0.76, 1.0))
	_loading_status.add_theme_font_size_override("font_size", 14)
	box.add_child(_loading_status)

	var note := Label.new()
	note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	note.add_theme_color_override("font_color", Color(0.45, 0.55, 0.64, 0.8))
	note.add_theme_font_size_override("font_size", 12)
	note.text = "Трасса строится прямо сейчас — машина встанет на линию старта."
	box.add_child(note)
	_loading_root = layer
	add_child(_loading_root)


func _kill_loading_tween() -> void:
	if _loading_tween != null and _loading_tween.is_running():
		_loading_tween.kill()
	_loading_tween = null


func begin_loading(track_name: String = "") -> void:
	if _loading_root == null:
		_build_loading_screen()
	_kill_loading_tween()
	_loading_fade_token += 1
	get_tree().paused = false
	_loading_root.visible = true
	if _loading_backdrop != null:
		_loading_backdrop.modulate.a = 0.0
	if _loading_center != null:
		_loading_center.modulate.a = 0.0
	if _loading_track != null:
		_loading_track.text = String(track_name).to_upper()
	set_loading_progress(0.0, "Подготовка данных трассы…")
	if _loading_backdrop != null and _loading_center != null:
		_loading_tween = create_tween().set_parallel(true)
		_loading_tween.tween_property(_loading_backdrop, "modulate:a", 1.0, 0.22)
		_loading_tween.tween_property(_loading_center, "modulate:a", 1.0, 0.22)


func set_loading_progress(value: float, status: String) -> void:
	if _loading_root == null or not _loading_root.visible:
		return
	if _loading_bar != null:
		_loading_bar.value = clampf(value, 0.0, 1.0)
		var percent: Label = _loading_bar.get_meta("percent_label", null)
		if percent != null:
			percent.text = "%d %%" % int(round(_loading_bar.value * 100.0))
	if _loading_status != null and not status.is_empty():
		_loading_status.text = status


func finish_loading() -> void:
	if _loading_root == null or not _loading_root.visible:
		return
	_kill_loading_tween()
	_loading_fade_token += 1
	var token := _loading_fade_token
	if _loading_backdrop != null and _loading_center != null:
		_loading_tween = create_tween().set_parallel(true)
		_loading_tween.tween_property(_loading_backdrop, "modulate:a", 0.0, 0.24)
		_loading_tween.tween_property(_loading_center, "modulate:a", 0.0, 0.24)
		await get_tree().create_timer(0.24, true).timeout
		# Пока экран угасал, мог начаться новый заезд: не гасим свежий слой.
		if token != _loading_fade_token or _loading_root == null:
			return
	if _loading_root != null:
		_loading_root.visible = false
		if _loading_backdrop != null:
			_loading_backdrop.modulate.a = 1.0
		if _loading_center != null:
			_loading_center.modulate.a = 1.0
