# Звук двигателя и машины.
#
# Раньше здесь был генератор, который рисовал «пилообразную» гармонику с
# частотой rpm/60*2 — из-за этого звук был тонким и пискливым. Теперь
# используется банк заранее рассчитанных лупов: физическая модель выхлопной
# системы (импульсы выпуска -> 1D-волновод трубы -> глушитель) плюс шум
# механизма, турбина и индукция. Лупы лежат в res://audio/engine, они
# бесшовные и сделаны по той же сетке оборотов, что и реальный мотор.
#
# Что можно менять без правки кода:
#   * res://audio/engine/engine_<об/мин>_<light|full>.wav — сами лупы
#     (перегенерировать: python3 tools/render_engine_audio.py);
#   * res://audio/vehicle/*.wav — гравий, ветер, хлопки, сброс турбины;
#   * экспортируемые ниже уровни громкости и дистанции.
#
# Формат имени лупа: engine_<об/мин>_light.wav (сброс газа, холостые) и
# engine_<об/мин>_full.wav (полный газ). Если файла нет — этот режим
# молча пропускается, машина всё равно едет.
class_name RallyEngineSound
extends Node3D

## Хлопок в выхлопе на сброс газа турбомотора: сила 0..1 (1 — со сбросом
## турбины). По нему стреляет пламя из труб (ExhaustFlameFx).
signal exhaust_pop(strength: float)

const CarType = preload("res://scripts/rally_car.gd")
const AudioSettingsType = preload("res://scripts/audio/rally_audio.gd")

const ENGINE_DIR := "res://audio/engine/"
const VEHICLE_DIR := "res://audio/vehicle/"
## Реестр машин: при прямом запуске сцены звук читает его сам.
const CONFIG_PATH := "res://data/rally_game_config.tres"

## Сетка оборотов, для которой сделаны лупы. Должна совпадать с той, что
## использует tools/render_engine_audio.py.
const RPM_GRID := [900, 970, 1050, 1130, 1220, 1320, 1430, 1540, 1670, 1800, 1940, 2100,
	2270, 2450, 2640, 2850, 3080, 3330, 3600, 3880, 4190, 4530, 4890, 5280,
	5710, 6160, 6660, 7190, 7600]

## Всё, что отличает мотор одной машины от другой (папка лупов, сетка
## оборотов, папка одиночных звуков, поправка громкости и питч событий),
## описано в ресурсе машины: data/vehicles/<id>.tres. Новый мотор не требует
## правок в этом скрипте. Гравий и ветер — шум дороги, он общий.

## Режимы нагрузки: «light» — холостые/сброс газа, «full» — полный газ.
const BANKS := ["light", "full"]

## Длительность кроссфейда между двумя лупами, с.
const CROSSFADE_TIME := 0.09
## Насколько допустимо тянуть тон лупа оборотными (питч-коррекция).
## Сетка логарифмическая, поэтому реальный разброс не превышает ~4.2 %.
const PITCH_LIMIT := 0.06
## Гистерезис переключения лупа: новый луп берём, только если он ближе к
## текущим оборотам хотя бы на столько (относительная разница ошибок).
## Без этого звук дёргается на границах сетки и звучит «заикающимся».
const SWITCH_MARGIN := 0.03
## Минимальный интервал между переключениями лупа, с.
const MIN_SWITCH_INTERVAL := 0.12
## Максимальная скорость изменения тона (доля/с): без неё на резком
## изменении оборотов слышены щелчки пересэмплинга.
const PITCH_SLEW := 1.2
## На сколько дБ приглушается двигатель при переключении передачи.
const SHIFT_DUCK_DB := 2.5
## Как быстро машина уступает место музыке и возвращает громкость, когда
## радио выключено. Плавно, без «дыхания» ограничителя на каждом треке.
const MUSIC_DUCK_RESPONSE := 3.0
## Сколько одновременных одиночных звуков (хлопки, сброс турбины, передача).
const EVENT_SLOTS := 8
## Пауза перед повторным хлопком в выхлопе, с.
const POP_COOLDOWN := 0.6
## Пауза перед повторным сбросом турбины, с.
const BOV_COOLDOWN := 1.0
## Где стоит выхлоп относительно центра машины.
const EXHAUST_OFFSET := Vector3(0.0, 0.45, -1.85)

## Тон шума дороги под покрытием: гравий — база, остальное смещает
## громкость/питч базового слоя, а «spray» — на сколько дБ тише россыпь
## (на асфальте камням не разлетаться, в грязи летит тяжелее и ниже).
const SURFACE_TIMBRE := {
	"gravel": {"gain_db": 0.0, "pitch": 1.0, "spray": 0.0},
	"mud": {"gain_db": 1.0, "pitch": 0.84, "spray": -2.0},
	"snow": {"gain_db": -2.0, "pitch": 1.08, "spray": -6.0},
	"asphalt": {"gain_db": -7.0, "pitch": 1.3, "spray": -9.0},
	"grass": {"gain_db": -4.0, "pitch": 0.9, "spray": -6.0},
}


## Состояние одного банка лупов: два игрока, между которыми идёт кроссфейд.
class EngineBank:
	var bank_name: String = ""
	var players: Array = []
	var cur: int = 0
	var prev: int = -1
	var fade: float = 1.0
	var index: Array = [-1, -1]
	var pitch: Array = [1.0, 1.0]
	var cooldown: float = 0.0


## Идентификатор машины, чей мотор звучит, для отладки отдельной сцены.
## Пусто — берём выбранную в гараже (или машину по умолчанию при F6).
@export var engine_override: String = ""

@export_group("Громкость")
@export var enabled: bool = true
## Общая громкость звука машины, дБ. Запас до 0 dBFS оставлен под музыку:
## в кабине двигатель, гравий, ветер и радио больше не складываются в пики.
@export var master_volume_db: float = -3.0
@export var engine_volume_db: float = -5.0
@export var road_volume_db: float = -16.0
@export var wind_volume_db: float = -24.0
@export var events_volume_db: float = -4.0
## Мягкий ducking машины, пока играет радио. Ноль — выключить подавление.
@export_range(-8.0, 0.0, 0.1) var music_duck_db: float = -3.0

@export_group("Вид камеры")
## В кабине мотор рядом, поэтому усиление больше не нужно: избыточный
## «близкий» звук был главной причиной перегруза и хрипа от первого лица.
@export var cockpit_engine_boost_db: float = -1.0
@export var cockpit_road_boost_db: float = 1.0
@export var cockpit_wind_boost_db: float = 0.0
## Вид сзади компенсирует общий запас громкости, оставаясь тише кабины.
@export var chase_engine_boost_db: float = 1.0

@export_group("Скорость: ветер и дорога")
## Ветер — главный звуковой признак скорости и при этом не укачивает.
## Полная громкость ветра на этой скорости, км/ч.
@export_range(40.0, 400.0, 1.0, "suffix:км/ч") var wind_full_kmh: float = 190.0
## Насколько ветер ускоряется (тон) к максимальной скорости.
@export_range(0.0, 2.0, 0.05) var wind_pitch_gain: float = 0.55
## Громкость шума дороги на полной скорости, дБ (обычно глубокий минус).
@export var road_full_kmh: float = 150.0
## Компенсация ветра для вида сзади: камера дальше от стекла, но скорость
## должна читаться так же уверенно, как в кабине.
@export var chase_wind_boost_db: float = 2.5
## Компенсация шума дороги для вида сзади.
@export var chase_road_boost_db: float = 1.5

@export_group("Предел сцепления")
## Сколько дБ добавляется к шуму дороги при полном скольжении: поверх
## базового лупа включается слой «россыпи» — камни из-под скользящих колёс.
@export_range(0.0, 24.0, 0.5) var slip_boost_db: float = 12.0
## Питч слоя россыпи относительно базового тона дороги: выше — разлетающиеся
## камни, а не накат.
@export_range(1.0, 3.0, 0.05) var slip_spray_pitch: float = 1.45
## Доля скольжения (0..1, тот же канал, что HUD-бар заноса), с которой
## россыпь начинает слышаться.
@export_range(0.0, 0.5, 0.01) var slip_onset: float = 0.12

@export_group("Расстояние")
## Радиус источника звука, м. Меньше — тише на расстоянии.
@export var unit_size: float = 4.0
@export var max_distance: float = 70.0
## Как звук затухает с расстоянием. Квадратичное затухание — физичное:
## из кабины мотор слышно близко, сзади — далеко и тихо.
@export_enum("Обратная", "Обратная квадратичная", "Логарифмическая", "Без затухания")
var attenuation_model: int = AudioStreamPlayer3D.ATTENUATION_INVERSE_SQUARE_DISTANCE
## Фильтр низких частот для удалённого звука: из-за капота мотор звучит
## глуше, чем в кабине.
@export var attenuation_lowpass_hz: float = 4000.0
@export var attenuation_lowpass_db: float = -18.0

var _banks: Array = []
var _streams: Dictionary = {}
## Активный банк мотора: сетка оборотов, папка с лупами и то, насколько
## громче/тише он звучит относительно записанного лупа.
var _rpm_grid: Array = RPM_GRID
var _engine_dir: String = ENGINE_DIR
var _events_dir: String = VEHICLE_DIR
var _engine_trim_db: float = 0.0
var _engine_event_pitch_value: float = 1.0
var _load_engine_key: String = ""
var _road_stream: AudioStream = null
var _wind_stream: AudioStream = null
var _road_player: AudioStreamPlayer3D = null
var _spray_player: AudioStreamPlayer3D = null
var _wind_player: AudioStreamPlayer3D = null
var _event_players: Array = []
var _bov_streams: Array = []
var _pop_streams: Array = []
var _shift_stream: AudioStream = null

## Rivals use ONE distance-gated voice, not the player's full RPM banks,
## road/slip/wind loops and event pool. This changes audio only.
var _remote_player: AudioStreamPlayer3D
var _remote_rpm := 3500.0
var _remote_clock := 0.0
var _audio_ready: bool = false
var _load: float = 0.0
var _prev_throttle: float = 0.0
var _prev_gear: int = 0
var _boost: float = 0.0
var _pop_cooldown: float = 0.0
var _bov_cooldown: float = 0.0
var _duck: float = 0.0
var _music_duck: float = 0.0
## Сглаженное скольжение (0..1), текущее покрытие и его темпра — состояние
## слоя россыпи и базового шума дороги.
var _slip_amount: float = 0.0
var _surface_kind: String = "gravel"
var _timbre_gain_db: float = 0.0
var _timbre_pitch: float = 1.0
var _spray_surface_db: float = 0.0
var _muted: bool = false
var _radio_node: Node = null
var _audio_settings: Node = null

@onready var car: CarType = get_parent() as CarType


func _ready() -> void:
	_radio_node = get_node_or_null("/root/RallyRadio")
	_audio_settings = get_node_or_null("/root/RallyAudio")
	# Без звукового устройства (headless, CI) игра работает, но молчит.
	if DisplayServer.get_name() == "headless" or AudioServer.get_driver_name() == "Dummy":
		return
	_audio_ready = true
	_apply_engine(_resolved_vehicle_id())
	if car != null and car.external_control:
		_build_remote_player()
		return
	_load_streams()
	_build_players()
	if car != null:
		_prev_gear = car.current_gear
		_prev_throttle = car.throttle_input


func _exit_tree() -> void:
	if _remote_player != null:
		_remote_player.stop()
	for player in _event_players:
		var event_audio := player as AudioStreamPlayer3D
		if event_audio != null:
			event_audio.stop()
	for bank in _banks:
		for entry in bank.players:
			# Своё имя, а не audio: одноимённая переменная в соседнем блоке —
			# предупреждение CONFUSABLE_LOCAL_DECLARATION.
			var bank_audio := entry as AudioStreamPlayer3D
			if bank_audio != null:
				bank_audio.stop()
	if _road_player != null:
		_road_player.stop()
	if _spray_player != null:
		_spray_player.stop()
	if _wind_player != null:
		_wind_player.stop()


# ---------------------------------------------------------------------------
# Какой мотор звучит
# ---------------------------------------------------------------------------


## Машина, которую нужно озвучить: поле из инспектора, иначе выбранная в
## гараже, иначе машина сцены, иначе машина по умолчанию из конфига.
## Пустой id не возвращаем никогда — иначе звук молча уехал бы на дефолт,
## даже когда игрок выбрал другую машину.
func _resolved_vehicle_id() -> String:
	var wanted := _engine_id_from_context()
	if not wanted.is_empty():
		return wanted
	var config := _game_config()
	return config.default_vehicle_id() if config != null else "mitsubishi"


## Идентификатор машины, чей мотор звучит. Приоритет: поле в инспекторе,
## затем выбранная в гараже машина, затем RallyGame. При прямом запуске
## сцены (F6) звучит мотор машины этой сцены.
func _engine_id_from_context() -> String:
	if not engine_override.is_empty():
		return engine_override
	# Звук — дочерний узел машины, поэтому его _ready() выполняется РАНЬШЕ
	# _ready() самой машины: local-поле vehicle_id ещё не выставлено. Сначала
	# спрашиваем RallyGame, иначе Subaru один кадр звучал бы мотором Lancer.
	if car != null and car.external_control:
		return car.vehicle_id
	var game: Node = get_node_or_null("/root/RallyGame")
	if game != null and game.has_method("get_race_vehicle_id"):
		var race_id := String(game.call("get_race_vehicle_id"))
		if not race_id.is_empty():
			return race_id
	if car != null and "vehicle_id" in car:
		return String(car.get("vehicle_id"))
	return ""


## Переключает банк лупов и папку ассетов под выбранный мотор.
## Всё берётся из ресурса машины: папки, сетка оборотов, громкость и питч.
## Неизвестная машина звучит банком по умолчанию (Mitsubishi).
func _apply_engine(engine_id: String) -> void:
	_load_engine_key = engine_id
	var vehicle: RallyVehicle = _vehicle_resource(engine_id)
	if vehicle == null:
		_rpm_grid = RPM_GRID
		_engine_dir = ENGINE_DIR
		_events_dir = VEHICLE_DIR
		_engine_trim_db = 0.0
		_engine_event_pitch_value = 1.0
		return
	_rpm_grid = vehicle.rpm_grid(RPM_GRID)
	_engine_dir = vehicle.loops_dir(ENGINE_DIR)
	# Папка событий может быть не заполнена или битой: тогда остаются общие
	# звуки машины, иначе на сбросе газа была бы тишина.
	var events: String = vehicle.events_dir(VEHICLE_DIR)
	_events_dir = events if ResourceLoader.exists(events + "start.wav") else VEHICLE_DIR
	_engine_trim_db = vehicle.engine_trim_db
	_engine_event_pitch_value = vehicle.engine_event_pitch


## Ресурс машины из конфига игры: оттуда берутся звук, модель и пресеты.
func _vehicle_resource(engine_id: String) -> RallyVehicle:
	var config: RallyGameConfig = _game_config()
	if config == null or engine_id.is_empty():
		return null
	return config.vehicle(engine_id)


## Конфиг игры: у RallyGame он уже загружен, при F6 читаем файл сами.
func _game_config() -> RallyGameConfig:
	var game: Node = get_node_or_null("/root/RallyGame")
	if game != null and "config" in game:
		var loaded: RallyGameConfig = game.get("config") as RallyGameConfig
		if loaded != null:
			return loaded
	if ResourceLoader.exists(CONFIG_PATH):
		return load(CONFIG_PATH) as RallyGameConfig
	return null


## Мотор сменился (например, игрок пересобрал сцену) — перезагружаем банк.
func _refresh_engine_if_needed() -> void:
	var wanted: String = _resolved_vehicle_id()
	if wanted == _load_engine_key:
		return
	for bank in _banks:
		for entry in bank.players:
			var player := entry as AudioStreamPlayer3D
			if player != null:
				player.stop()
				player.stream = null
		bank.cur = 0
		bank.prev = -1
		bank.fade = 1.0
		bank.index = [-1, -1]
		bank.pitch = [1.0, 1.0]
	_streams.clear()
	_apply_engine(wanted)
	_load_streams()


## Питч одиночных событий из ресурса машины: у боксера хлопки ниже.
func _engine_event_pitch() -> float:
	return _engine_event_pitch_value


# ---------------------------------------------------------------------------
# Загрузка ресурсов
# ---------------------------------------------------------------------------


func _load_streams() -> void:
	for rpm in _rpm_grid:
		for bank_name in BANKS:
			var path := "%sengine_%04d_%s.wav" % [_engine_dir, int(rpm), str(bank_name)]
			var stream := _load_loop(path)
			if stream != null:
				_streams["%04d_%s" % [int(rpm), str(bank_name)]] = stream

	_road_stream = _load_loop(VEHICLE_DIR + "gravel_road.wav")
	_wind_stream = _load_loop(VEHICLE_DIR + "wind.wav")
	_bov_streams.clear()
	_pop_streams.clear()
	for i in range(3):
		var bov := _load_oneshot(_events_dir + "bov_%02d.wav" % (i + 1))
		if bov != null:
			_bov_streams.append(bov)
	for i in range(6):
		var pop := _load_oneshot(_events_dir + "pop_%02d.wav" % (i + 1))
		if pop != null:
			_pop_streams.append(pop)
	_shift_stream = _load_oneshot(_events_dir + "shift.wav")


func _load_loop(path: String) -> AudioStream:
	if not ResourceLoader.exists(path):
		return null
	var resource: Resource = ResourceLoader.load(path)
	if resource == null:
		return null
	var wav := resource as AudioStreamWAV
	if wav != null:
		# Включаем бесшовное воспроизведение принудительно: не зависит от
		# настроек импорта и от того, есть ли в файле блок smpl.
		wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
		wav.loop_begin = 0
		var frames := int(wav.get_length() * float(wav.mix_rate))
		if frames > 1:
			wav.loop_end = frames
	return resource as AudioStream


func _load_oneshot(path: String) -> AudioStream:
	if not ResourceLoader.exists(path):
		return null
	var resource: Resource = ResourceLoader.load(path)
	var wav := resource as AudioStreamWAV
	if wav != null:
		# Одиночный звук не должен повторяться: если бы он остался
		# зацикленным, хлопок в выхлопе превратился бы в непрерывный треск.
		wav.loop_mode = AudioStreamWAV.LOOP_DISABLED
		wav.loop_begin = 0
		wav.loop_end = 0
	return resource as AudioStream


# ---------------------------------------------------------------------------
# Игроки
# ---------------------------------------------------------------------------


func _build_players() -> void:
	for bank_name in BANKS:
		var bank := EngineBank.new()
		bank.bank_name = str(bank_name)
		for i in range(2):
			var player := _make_player("Engine_%s_%d" % [str(bank_name), i])
			player.position = EXHAUST_OFFSET
			bank.players.append(player)
		_banks.append(bank)

	if _road_stream != null:
		_road_player = _make_player("RoadLoop", "surface")
		_road_player.stream = _road_stream
		_road_player.position = Vector3(0.0, 0.1, -1.4)
		_road_player.play()
		# Слой предела: тот же луп, но выше по тону и включается только от
		# скольжения — базовый шум наката при этом не «дышит».
		_spray_player = _make_player("SlipSpray", "surface")
		_spray_player.stream = _road_stream
		_spray_player.position = _road_player.position
		_spray_player.play()
	if _wind_stream != null:
		_wind_player = _make_player("WindLoop", "wind")
		_wind_player.stream = _wind_stream
		_wind_player.position = Vector3.ZERO
		_wind_player.play()

	for i in range(EVENT_SLOTS):
		var player := _make_player("Event_%d" % i, "effects")
		player.position = EXHAUST_OFFSET
		_event_players.append(player)


func _make_player(node_name: String, channel: String = "engine") -> AudioStreamPlayer3D:
	var player := AudioStreamPlayer3D.new()
	player.name = node_name
	# Шина Vehicle отделена от Music: свой лимитер и запас по громкости.
	# Внутри Vehicle у каждого слоя своя шина-регулятор (настройки звука).
	player.bus = _bus_for(channel)
	player.unit_size = unit_size
	player.max_distance = max_distance
	# Затухание по квадрату расстояния: из кабины мотор слышно близко,
	# сзади — далеко и тихо. Обратная зависимость (как в Godot по умолчанию)
	# на дистанции камеры почти не влияла, и звук был слишком громким.
	player.attenuation_model = attenuation_model as AudioStreamPlayer3D.AttenuationModel
	player.attenuation_filter_cutoff_hz = attenuation_lowpass_hz
	player.attenuation_filter_db = attenuation_lowpass_db
	player.max_db = 0.0  # No near-listener boost above the authored mix.
	player.max_polyphony = 1
	player.volume_db = -60.0
	add_child(player)
	return player


## Шина канала из RallyAudio (Engine/Surface/Wind/Effects), иначе Vehicle.
static func _bus_for(channel: String) -> StringName:
	return AudioSettingsType.bus_for(channel)


# ---------------------------------------------------------------------------
# Основной цикл
# ---------------------------------------------------------------------------


func _process(delta: float) -> void:
	if not _audio_ready or car == null:
		return
	if car.external_control:
		_update_remote_player(delta)
		return
	if not enabled:
		_mute(true)
		return
	_mute(false)
	_refresh_engine_if_needed()
	_update_view_mix()

	# Пока звучит радио, машина чуть уступает ему место в середине микса.
	# Переход плавный: никакого резкого провала при включении трека.
	var duck_target := music_duck_db if _radio_is_playing() and _ducking_enabled() else 0.0
	_music_duck = lerpf(_music_duck, duck_target,
		clampf(delta * MUSIC_DUCK_RESPONSE, 0.0, 1.0))

	var rpm: float = maxf(car.current_rpm, 0.0)
	var throttle: float = clampf(car.throttle_input, 0.0, 1.0)
	var speed: float = maxf(car.speed_kmh, 0.0)

	# Предел сцепления: скольжение и покрытие под колёсами. Скользящее
	# колесо бросает камни — отдельный слой поверх шума наката; темпра
	# базового слоя меняется с покрытием (грязь глухая, асфальт тихий).
	var slip: float = clampf(car.get_average_tire_slip(), 0.0, 1.0)
	_slip_amount = lerpf(_slip_amount, slip, clampf(delta * 12.0, 0.0, 1.0))
	var kind := car.dominant_surface_kind()
	if not kind.is_empty():
		_surface_kind = kind
	var timbre := surface_timbre(_surface_kind)
	_timbre_gain_db = lerpf(_timbre_gain_db, float(timbre["gain_db"]), clampf(delta * 6.0, 0.0, 1.0))
	_timbre_pitch = lerpf(_timbre_pitch, float(timbre["pitch"]), clampf(delta * 6.0, 0.0, 1.0))
	_spray_surface_db = lerpf(_spray_surface_db, float(timbre["spray"]), clampf(delta * 6.0, 0.0, 1.0))

	# Нагрузка: газ плюс доля от оборота. Чем больше нагрузка, тем звонче звук.
	var target_load: float = _engine_load_target(rpm, throttle)
	_load = lerpf(_load, target_load, clampf(delta * 9.0, 0.0, 1.0))

	# На время переключения передачи двигатель приглушается: так щелчок
	# переключения слышно, а не тонет в шуме мотора.
	if car.is_shifting:
		_duck = 1.0
	else:
		_duck = maxf(0.0, _duck - delta * 5.0)

	_update_engine(rpm, delta)
	_update_road(speed)
	_update_wind(speed)
	_update_events(rpm, throttle, delta)


func _build_remote_player() -> void:
	if _rpm_grid.is_empty():
		return
	var index := _grid_index(3500.0)
	_remote_rpm = float(_rpm_grid[index])
	var stream := _load_loop("%sengine_%04d_full.wav" % [_engine_dir, int(_remote_rpm)])
	if stream == null:
		return
	_remote_player = _make_player("RivalEngine")
	_remote_player.stream = stream
	_remote_player.position = EXHAUST_OFFSET
	_remote_player.max_distance = 70.0


func _update_remote_player(delta: float) -> void:
	if _remote_player == null:
		return
	_remote_clock -= delta
	if _remote_clock > 0.0:
		return
	_remote_clock = 0.1
	if not enabled or not car.external_detail or car.freeze:
		_remote_player.stop()
		return
	_remote_player.pitch_scale = clampf(car.current_rpm / maxf(_remote_rpm, 1.0), 0.3, 2.2)
	_remote_player.volume_db = master_volume_db + engine_volume_db + _engine_trim_db - 6.0 \
		+ car.throttle_input * 4.0
	if not _remote_player.playing:
		_remote_player.play()


## Подавление машины под музыку можно выключить в настройках звука.
func _ducking_enabled() -> bool:
	if _audio_settings == null or not _audio_settings.has_method("music_ducking_enabled"):
		return true
	return bool(_audio_settings.call("music_ducking_enabled"))


func _radio_is_playing() -> bool:
	return (_radio_node != null and _radio_node.has_method("is_playing")
		and bool(_radio_node.call("is_playing")))


func _mute(muted: bool) -> void:
	if muted == _muted:
		return
	_muted = muted
	for bank in _banks:
		for entry in bank.players:
			var player := entry as AudioStreamPlayer3D
			if player != null:
				player.volume_db = -60.0
	if _road_player != null:
		_road_player.volume_db = -60.0
	if _spray_player != null:
		_spray_player.volume_db = -60.0
	if _wind_player != null:
		_wind_player.volume_db = -60.0


func _engine_load_target(rpm: float, throttle: float) -> float:
	# Отсечка в физике и сброс нагрузки в звуке используют один флаг.
	if car.motor_is_redline or car.engine_stalled:
		return 0.0
	return clampf(throttle * 0.88 + 0.12 * clampf(rpm / maxf(car.max_rpm, 1.0), 0.0, 1.0), 0.0, 1.0)


func _update_engine(rpm: float, delta: float) -> void:
	# Заглохший двигатель больше не звучит как работающий на холостых.
	# Шум дороги и ветра остаётся слышен, если машина продолжает катиться.
	if car != null and car.engine_stalled:
		for bank in _banks:
			for entry in bank.players:
				var player := entry as AudioStreamPlayer3D
				if player != null:
					player.volume_db = -60.0
		return
	if _streams.is_empty():
		return
	var index := _grid_index(rpm)
	# Равномощностное смешивание режимов нагрузки: суммарная громкость
	# двигателя не «прыгает» при переходе от холостых к полному газу.
	var gains := {"light": sqrt(1.0 - _load), "full": sqrt(_load)}
	# Правка камеры задана в децибелах, поэтому её нельзя умножать на
	# линейную громкость — только складывать.
	var camera_db := (_camera_engine_gain() + AudioSettingsType.vehicle_view_trim(car, "engine") + _music_duck
		- SHIFT_DUCK_DB * _duck)
	for bank in _banks:
		var gain: float = float(gains.get(bank.bank_name, 0.0))
		_update_bank(bank, index, rpm, gain, camera_db, delta)


func _update_bank(bank: EngineBank, index: int, rpm: float, gain: float,
		camera_db: float, delta: float) -> void:
	var key := "%04d_%s" % [int(_rpm_grid[index]), bank.bank_name]
	var stream: AudioStream = _streams.get(key)
	if stream == null:
		return

	bank.cooldown = maxf(0.0, bank.cooldown - delta)

	# Выбор лупа с гистерезисом: на границе двух точек сетки звук не должен
	# прыгать туда-сюда, иначе появляется «заикание».
	var cur_index: int = int(bank.index[bank.cur])
	var target_index := index
	if cur_index >= 0 and target_index != cur_index:
		# Если текущий луп уже не вытягивает тон (резкий разгон), переключаемся
		# сразу: точность тона важнее защиты от дрожания.
		var error_now := absf(rpm / maxf(1.0, float(_rpm_grid[cur_index])) - 1.0)
		var urgent := error_now > PITCH_LIMIT
		if not urgent and (bank.cooldown > 0.0
				or not _worth_switch(cur_index, target_index, rpm)):
			target_index = cur_index

	if int(bank.index[bank.cur]) != target_index:
		_switch_loop(bank, target_index, rpm)

	var volume := master_volume_db + engine_volume_db + _engine_trim_db + camera_db
	var cur_player: AudioStreamPlayer3D = bank.players[bank.cur]
	if bank.prev >= 0:
		var fade: float = minf(1.0, bank.fade + delta / CROSSFADE_TIME)
		bank.fade = fade
		var prev_player: AudioStreamPlayer3D = bank.players[bank.prev]
		# Равномощностный кроссфейд: сумма мощностей двух лупов постоянна,
		# поэтому в момент переключения нет ни провала, ни всплеска громкости.
		cur_player.volume_db = _to_db(gain * sin(fade * PI * 0.5)) + volume
		prev_player.volume_db = _to_db(gain * cos(fade * PI * 0.5)) + volume
		if fade >= 1.0:
			prev_player.stop()
			prev_player.volume_db = -60.0
			bank.index[bank.prev] = -1
			bank.prev = -1
			bank.fade = 1.0
	else:
		cur_player.volume_db = _to_db(gain) + volume

	# Питч-коррекция: тон лупа подтягиваем к текущим оборотам, чтобы звук
	# не «ступенчатовал» по сетке. Скорость изменения ограничена, иначе на
	# резких оборотах слышны щелчки пересэмплинга.
	for i in range(bank.players.size()):
		var idx: int = int(bank.index[i])
		if idx < 0:
			continue
		var player: AudioStreamPlayer3D = bank.players[i]
		var target := _pitch_for(idx, rpm)
		var current := float(bank.pitch[i])
		var step := PITCH_SLEW * delta
		var pitch := clampf(target, current - step, current + step)
		bank.pitch[i] = pitch
		player.pitch_scale = pitch


func _switch_loop(bank: EngineBank, index: int, rpm: float) -> void:
	var key := "%04d_%s" % [int(_rpm_grid[index]), bank.bank_name]
	var stream: AudioStream = _streams.get(key)
	if stream == null:
		return
	var cur := bank.cur
	var other := 1 - cur
	var player: AudioStreamPlayer3D = bank.players[other]
	player.stream = stream
	bank.pitch[other] = _pitch_for(index, rpm)
	player.pitch_scale = float(bank.pitch[other])
	player.volume_db = -60.0
	player.play()
	bank.index[other] = index
	bank.cooldown = MIN_SWITCH_INTERVAL
	if int(bank.index[cur]) >= 0:
		# Обычное переключение: старый луп доигрывает и гаснет.
		bank.prev = cur
		bank.cur = other
		bank.fade = 0.0
	else:
		# Первый запуск: кроссфейд не нужен.
		bank.cur = other
		bank.prev = -1
		bank.fade = 1.0


func _grid_index(rpm: float) -> int:
	var count := _rpm_grid.size()
	if count == 0:
		return 0
	if rpm <= float(_rpm_grid[0]):
		return 0
	if rpm >= float(_rpm_grid[count - 1]):
		return count - 1
	for i in range(count - 1):
		var low := float(_rpm_grid[i])
		var high := float(_rpm_grid[i + 1])
		if rpm < high:
			# Берём ближайшую точку в геометрическом смысле: так питч-коррекция
			# остаётся минимальной на всём диапазоне.
			if rpm * rpm > low * high:
				return i + 1
			return i
	return count - 1


func _worth_switch(current: int, candidate: int, rpm: float) -> bool:
	"""Стоит ли менять луп: кандидат должен быть заметно ближе к оборотам."""
	if rpm <= 0.0:
		return false
	var current_error := absf(rpm - float(_rpm_grid[current])) / rpm
	var candidate_error := absf(rpm - float(_rpm_grid[candidate])) / rpm
	return candidate_error < current_error - SWITCH_MARGIN


func _pitch_for(index: int, rpm: float) -> float:
	var base := float(_rpm_grid[clampi(index, 0, _rpm_grid.size() - 1)])
	if base <= 0.0:
		return 1.0
	# Моторы, которые крутятся выше верхнего сэмпла (атмо 9000 об/мин),
	# продолжают «тянуться» вверх по питчу, а не упираются в потолок:
	# иначе на последней тысяче оборотов звук стоит на месте.
	var top := float(_rpm_grid[_rpm_grid.size() - 1])
	if rpm > top and index == _rpm_grid.size() - 1:
		return clampf(rpm / base, 1.0, 2.0)
	var limit: float = PITCH_LIMIT if rpm <= top else 0.25
	return clampf(rpm / base, 1.0 - limit, 1.0 + limit)


func _to_db(linear: float) -> float:
	if linear <= 0.001:
		return -60.0
	return linear_to_db(clampf(linear, 0.001, 1.0))


# ---------------------------------------------------------------------------
# Дорога и ветер
# ---------------------------------------------------------------------------


func _update_road(speed: float) -> void:
	if _road_player == null:
		return
	var amount: float = clampf(speed / maxf(1.0, road_full_kmh * 0.35), 0.0, 1.0)
	if speed < 1.0:
		amount = 0.0
	var gain: float = amount * amount * (0.45 + 0.55 * clampf(speed / maxf(1.0, road_full_kmh), 0.0, 1.0))
	_road_player.volume_db = (_to_db(gain) + master_volume_db + road_volume_db
		+ _camera_road_gain() + AudioSettingsType.vehicle_view_trim(car, "surface") + _music_duck * 0.55 + _timbre_gain_db)
	_road_player.pitch_scale = clampf((0.75 + speed / 110.0) * _timbre_pitch, 0.6, 2.6)
	_update_slip_spray(speed)


## Слой предела: россыпь из-под скользящих колёс. Растёт от порога
## скольжения до полного заноса; на асфальте почти не слышна — там нечему
## разлетаться. Стоит отдельным игроком на том же лупе с повышенным питчем,
## чтобы не «дышать» громкостью базового слоя.
func _update_slip_spray(speed: float) -> void:
	if _spray_player == null:
		return
	var spray: float = slip_spray_level(_slip_amount, slip_onset)
	if spray <= 0.001:
		_spray_player.volume_db = -60.0
		return
	_spray_player.volume_db = (_to_db(spray) + master_volume_db + road_volume_db
		+ slip_boost_db + _spray_surface_db + _camera_road_gain() + AudioSettingsType.vehicle_view_trim(car, "surface") + _music_duck * 0.55)
	_spray_player.pitch_scale = clampf(
		(0.75 + speed / 110.0) * _timbre_pitch * slip_spray_pitch, 0.8, 3.0)


## Темпра покрытия для шума дороги. Статически — чтобы тесты могли проверить
## таблицу без звукового устройства; неизвестное покрытие звучит как гравий
## (дороги проекта физически гравийные, крайняя группа колеса — "Dirt").
static func surface_timbre(kind: String) -> Dictionary:
	var key := kind.strip_edges().to_lower()
	if SURFACE_TIMBRE.has(key):
		return SURFACE_TIMBRE[key]
	return SURFACE_TIMBRE["gravel"]


## Уровень слоя россыпи: 0 до порога, 1 при сильном скольжении. Гладкий
## барьер — без щелчка на пороге.
static func slip_spray_level(slip: float, onset: float) -> float:
	return smoothstep(onset, 0.55, clampf(slip, 0.0, 1.0))


## Ветер — самый честный признак скорости: он растёт монотонно, но не
## «пищит» на пределе, поэтому тон ограничен сверху.
func _update_wind(speed: float) -> void:
	if _wind_player == null:
		return
	var reference: float = maxf(1.0, wind_full_kmh)
	var amount: float = clampf(speed / reference, 0.0, 1.0)
	# Квадрат даёт тишину на малой скорости и уверенный поток на высокой.
	var gain: float = amount * amount
	_wind_player.volume_db = (_to_db(gain) + master_volume_db + wind_volume_db
		+ _camera_wind_gain() + AudioSettingsType.vehicle_view_trim(car, "wind") + _music_duck * 0.45)
	_wind_player.pitch_scale = clampf(
		0.80 + amount * (0.6 + wind_pitch_gain) * 1.4,
		0.60,
		2.20
	)


# ---------------------------------------------------------------------------
# События: сброс турбины, хлопки, переключение передачи
# ---------------------------------------------------------------------------


func _update_events(rpm: float, throttle: float, delta: float) -> void:
	_pop_cooldown = maxf(0.0, _pop_cooldown - delta)
	_bov_cooldown = maxf(0.0, _bov_cooldown - delta)

	# Наддув оцениваем по оборотам и газу: точное давление в игре не
	# моделируется, но для звука хватает.
	var boost_target: float = clampf(rpm / 6500.0, 0.0, 1.0) * throttle
	_boost = lerpf(_boost, boost_target, clampf(delta * 3.0, 0.0, 1.0))

	var shifting: bool = car.is_shifting
	# Хлопки в выхлопе бывают только на сброс газа: если сыпать ими
	# постоянно, звук превращается в треск и мотор «захлёбывается».
	var lifted: bool = _prev_throttle > 0.5 and throttle < 0.1
	if lifted and not shifting and _turbo_enabled():
		# Пламя стреляет независимо от того, свободен ли канал звука.
		if _boost > 0.3:
			exhaust_pop.emit(1.0)
		elif rpm > 3000.0:
			exhaust_pop.emit(0.75)
		if _boost > 0.3 and _bov_cooldown <= 0.0 and not _bov_streams.is_empty():
			_play_event(_bov_streams[randi() % _bov_streams.size()], 0.7, 0.06)
			_bov_cooldown = BOV_COOLDOWN
			_boost *= 0.2
		elif rpm > 3000.0 and _pop_cooldown <= 0.0 and not _pop_streams.is_empty():
			_play_event(_pop_streams[randi() % _pop_streams.size()], 0.6, 0.12)
			_pop_cooldown = POP_COOLDOWN
	_prev_throttle = throttle

	var gear: int = car.current_gear
	if gear != _prev_gear:
		_prev_gear = gear
		if _shift_stream != null:
			_play_event(_shift_stream, 0.9, 0.0)


## У атмосферного мотора нет blow-off и «антилаг»-хлопков: пресет мотора
## выключает их одним флагом turbo = false.
func _turbo_enabled() -> bool:
	if car == null or car.active_setup == null:
		return true
	return car.active_setup.turbo


func _play_event(stream: AudioStream, volume: float, pitch_jitter: float = 0.0) -> void:
	if stream == null:
		return
	for entry in _event_players:
		var player := entry as AudioStreamPlayer3D
		if player == null or player.playing:
			continue
		player.stream = stream
		player.volume_db = (master_volume_db + events_volume_db + _to_db(volume)
			+ _music_duck * 0.25 + AudioSettingsType.vehicle_view_trim(car, "effects"))
		# У боксера хлопки и сброс турбины звучат ниже: тембр глубже.
		player.pitch_scale = _engine_event_pitch() * (1.0 + randf_range(-pitch_jitter, pitch_jitter))
		player.play()
		return
	# Все слоты заняты — лучше пропустить звук, чем оборвать уже играющий:
	# обрыв слышен как щелчок.


# ---------------------------------------------------------------------------
# Камера
# ---------------------------------------------------------------------------


func _update_view_mix() -> void:
	for bank in _banks:
		for player in bank.players:
			AudioSettingsType.apply_vehicle_view(player, car, "engine", true)
	AudioSettingsType.apply_vehicle_view(_road_player, car, "surface", true)
	AudioSettingsType.apply_vehicle_view(_spray_player, car, "surface", true)
	AudioSettingsType.apply_vehicle_view(_wind_player, car, "wind", true)
	for player in _event_players:
		AudioSettingsType.apply_vehicle_view(player, car, "effects", true)


func _camera_engine_gain() -> float:
	if car == null:
		return 0.0
	match car.camera_mode:
		0:  # вид сзади
			return chase_engine_boost_db
		1:  # капот
			return 0.0
		2:  # кабина
			return cockpit_engine_boost_db
	return 0.0


func _camera_road_gain() -> float:
	if car == null:
		return 0.0
	match car.camera_mode:
		0:
			return chase_road_boost_db
		1:
			return 1.0
		2:
			return cockpit_road_boost_db
	return 0.0


func _camera_wind_gain() -> float:
	if car == null:
		return 0.0
	match car.camera_mode:
		0:
			return chase_wind_boost_db
		1:
			return 0.0
		2:
			return cockpit_wind_boost_db
	return 0.0


func reset_state() -> void:
	_load = 0.0
	_prev_throttle = 0.0
	_prev_gear = car.current_gear if car != null else 0
	_boost = 0.0
	_pop_cooldown = 0.0
	_bov_cooldown = 0.0
	_duck = 0.0
	_slip_amount = 0.0
	_timbre_gain_db = 0.0
	_timbre_pitch = 1.0
	_spray_surface_db = 0.0
	for player in _event_players:
		var event_audio := player as AudioStreamPlayer3D
		if event_audio != null:
			event_audio.stop()
