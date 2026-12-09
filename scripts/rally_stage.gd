## Одна универсальная сцена заезда.
##
## Трасса задана кривой в узле Route (Path3D) и параметрами ресурса
## data/tracks/*.tres. Меши земли и полотна собираются из них, а ассеты
## лежат обычными узлами в Props и ManualProps — их видно и можно двигать
## прямо в 3D-вьюпорте.
##
## Инвариант, из-за которого дорога больше не может пробить рельеф:
## высота ЛЮБОЙ точки мира считается одной функцией _height_at():
##     высота = высота_оси_дороги + рельеф * плавный_переход(расстояние_до_дороги)
## Внутри полотна переход = 0, поэтому земля ровно равна дороге, а за обочиной
## плавно (не круче embankment_slope_deg) уходит в холмы.
##
## Редактор: скрипт помечен @tool. В инспекторе есть две кнопки —
## «Пересобрать трассу» (пересчитать меши по текущей кривой) и «Посадить
## ассеты на землю» (поставить ассеты из Props/ManualProps на меш земли).
## Свои объекты кладутся руками в ManualProps — генератор их не трогает.
##
## ПРАВИЛО РЕДАКТИРУЕМОСТИ (для людей и агентов): этот скрипт НЕ хранит
## настроек. Числа, цвета, размеры и пороги эффектов берутся из ресурсов,
## которые видны в инспекторе корня сцены:
##   settings      — RallyStageSettings (PS1, скорость, осадки, окружение,
##                   материалы обстановки, редактор);
##   spawn_layout  — RallySpawnLayout (старт/финиш, столбики, КПП, знаки,
##                   точка появления и «спасение» машины);
##   fx_profile    — RallyFxProfile (следы шин, грязь, брызги, пыль,
##                   скользкие полосы, физика колеи);
##   scenery       — RallySceneryConfig (какой лес/камни и как часто).
## Если поле пустое, подставляется файл из res://data/stage/. Меняйте
## значения в инспекторе — код подхватит их при следующей сборке (кнопка
## «Пересобрать трассу»).
@tool
class_name RallyStage
extends Node3D

## Подавление автопересборки в редакторе (когда работает плагин «Студия трассы»).
var editor_suspend_auto_rebuild: bool = false

const CarType = preload("res://scripts/rally_car.gd")
const InputSettings = preload("res://scripts/ui/input_settings.gd")
const MapOverlay = preload("res://scripts/ui/map_overlay.gd")
const GameSettings = preload("res://scripts/ui/game_settings.gd")
const HitchMonitor = preload("res://scripts/debug/race_hitch_monitor.gd")
const TrackConfigType = preload("res://scripts/data/rally_track_config.gd")
const CarSetupType = preload("res://scripts/data/rally_car_setup.gd")
const CarModels = preload("res://scripts/car_models.gd")
const WeatherType = preload("res://scripts/data/rally_weather_config.gd")
const ProfileType = preload("res://scripts/data/rally_track_profile.gd")
const GameConfigType = preload("res://scripts/data/rally_game_config.gd")
const RoadNetworkType = preload("res://scripts/road_network.gd")
const RoadSurfaceType = preload("res://scripts/road_surface.gd")
var surface_state = RoadSurfaceType.new()
## Профиль эффектов назначен в самой сцене этапа (а не взят из data/stage/).
var _fx_profile_from_scene: bool = false

const TireMarksType = preload("res://scripts/tire_marks.gd")
const GroundShader = preload("res://shaders/forest_ground.gdshader")
const RoadShader = preload("res://shaders/gravel_road.gdshader")
const CountrysideTerrain = preload("res://scripts/track/countryside_terrain.gd")
const RiverWaterShader = preload("res://shaders/river_water.gdshader")
const RiverConfigType = preload("res://scripts/data/rally_river_config.gd")
const RiverNetworkType = preload("res://scripts/track/river_network.gd")
const GroundTexture = preload("res://textures/environment/forest_floor.png")
const GravelTexture = preload("res://textures/environment/gravel.png")
const NeedleTexture = preload("res://textures/environment/needles.png")
const RockTexture = preload("res://textures/environment/rock.png")
const BarkTexture = preload("res://textures/environment/bark.png")
const SpeedShader = preload("res://shaders/speed_fx.gdshader")
const RainLensShader = preload("res://shaders/rain_drops.gdshader")
const Ps1Materials = preload("res://scripts/ps1_materials.gd")
const NightSkyShader = preload("res://shaders/night_sky.gdshader")
const RoadSignScene = preload("res://scenes/props/road_sign.tscn")
const StageSettingsType = preload("res://scripts/data/rally_stage_settings.gd")
const PropLOD = preload("res://scripts/track/prop_lod.gd")
const SpawnLayoutType = preload("res://scripts/data/rally_spawn_layout.gd")
const FxProfileType = preload("res://scripts/data/rally_fx_profile.gd")
const SceneryType = preload("res://scripts/data/rally_scenery_config.gd")
const PropLibraryType = preload("res://scripts/data/rally_prop_library.gd")
const RouteAnalysis = preload("res://scripts/track/route_analysis.gd")
const AiRaceManagerType = preload("res://scripts/ai/ai_race_manager.gd")
const PlanPreview = preload("res://scripts/track/stage_plan_preview.gd")
const StageDressing = preload("res://scripts/track/stage_dressing.gd")
const SpectatorCrowd = preload("res://scripts/track/spectator_crowd.gd")
const HelicopterType = preload("res://scripts/track/helicopter.gd")
const VisualEffectsType = preload("res://scripts/effects/rally_visual_effects.gd")
const VisualEffectsScene = preload("res://scenes/effects/visual_effects.tscn")
const SpeedFeelType = preload("res://scripts/effects/rally_speed_feel.gd")
const SpeedFeelScene = preload("res://scenes/effects/speed_effect.tscn")
const GhostLookType = preload("res://scripts/effects/rally_ghost_look.gd")
const GhostLookScene = preload("res://scenes/effects/ghost_racer.tscn")
const ScreenLookType = preload("res://scripts/effects/rally_screen_look.gd")
const RallyHudType = preload("res://scripts/ui/rally_hud.gd")
const SpriteSpeedometerType = preload("res://scripts/ui/sprite_speedometer.gd")

## Файлы-«пульты» по умолчанию (если поле в сцене пустое).
const DEFAULT_SETTINGS_PATH := "res://data/stage/default_stage_settings.tres"
## Общий дневной материал неба: его подхватывают сцены, чьи встроенные
## настройки собраны до появления поля day_sky_material.
const DAY_SKY_MATERIAL_PATH := "res://data/stage/day_sky_material.tres"
## Значения из shader'а sky_day_sunset: нужны, когда в материале неба поле не
## задано (в шейдере остаётся дефолт, из GDScript его не прочитать).
const DEFAULT_CLOUD_BASE_HEIGHT := 950.0
const DEFAULT_HAZE_AMOUNT := 0.32
## Потолок скорости, выше которого физика уже сломалась: удар о край, провал
## в коллизии, телепорт. 110 м/с — это 396 км/ч, в игре недостижимо, зато такой
## «полёт» гасится, а не уносит машину на полтысячи.
const MAX_SANE_SPEED_MPS := 110.0
## Подсказки у границы карты: сначала «предупреждение», у вала — «упёрся».
const EDGE_NOTICE_NEAR := "КРАЙ КАРТЫ — РАЗВОРАЧИВАЙТЕСЬ"
const EDGE_NOTICE_TOUCHING := "ДАЛЬШЕ КРАЙ КАРТЫ — ВОЗВРАТ НА ТРАССУ"
## Насколько поляна за краем карты лежит НИЖЕ рельефа: на общей границе меши
## не спорят за пиксель.
const WORLD_EDGE_SINK := 0.02
const DEFAULT_SPAWN_PATH := "res://data/stage/default_spawn_layout.tres"
const DEFAULT_FX_PATH := "res://data/stage/default_fx_profile.tres"
const DEFAULT_SCENERY_PATH := "res://data/stage/default_scenery.tres"
const DEFAULT_PROP_LIBRARY_PATH := "res://data/stage/default_prop_library.tres"
const DEFAULT_BREAKABLES_PATH := "res://data/stage/default_breakables.tres"
const PropCollision = preload("res://scripts/track/prop_collision.gd")
const BreakableProps = preload("res://scripts/track/breakable_props.gd")
## Чисел на одну коллизию пропса: вид, x, y, z, поворот, ширина, высота.
const COLLIDER_STRIDE := 7
const HUD_REFRESH: float = 0.08

@export_group("Данные (перетащите ресурсы в инспектор)")
@export var game_config: GameConfigType = null
@export var track_override: TrackConfigType = null
@export var car_setup_override: CarSetupType = null

@export_group("Совместимость со старыми настройками")
## Старый общий ресурс. Новые визуальные настройки живут в VisualEffects и HUD/RetroScreen.
@export var settings: StageSettingsType = null
@export_storage var legacy_effects_imported: bool = false
@export_tool_button("Перенести старый ресурс в эффекты сцены") var import_legacy_button = import_legacy_effects
## Старт/финиш, столбики, арки КПП, знаки поворотов, спавн и спасение машины.
@export var spawn_layout: SpawnLayoutType = null
## Следы шин, грязь на кузове, брызги, пыль, скользкие полосы, физика колеи.
@export var fx_profile: FxProfileType = null
## Что и как часто генерируется вдоль трассы (лес, камни, подлесок).
@export var scenery: SceneryType = null
## Библиотека ассетов обстановки: какие сцены ставить и с какими правилами.
@export var prop_library: PropLibraryType = null

@export_group("Удары и разрушения (гонка)")
## Эффекты удара машины в этой гонке: тряска и рывок камеры, искры, обломки,
## звук, вибрация. Пусто — у каждой машины свои (поле impact_fx_config в её
## сцене, по умолчанию res://data/car/default_impact_fx.tres).
@export var impact_fx_override: RallyImpactFxConfig = null
## Вмятины и следы на кузове в этой гонке. Пусто — настройка машины.
@export var damage_visual_override: RallyDamageVisualConfig = null
## Разрушаемые пропсы (дощатый забор, щиты, таблички, конусы): обломки, щепки,
## треск, потеря скорости машиной. Пусто — res://data/stage/default_breakables.tres.
@export var breakables: RallyBreakableConfig = null

@export_group("Материалы (правятся прямо в сцене)")
## Материал земли. Пусто — создаётся из шейдера и настроек (рекомендуется).
@export var ground_material_override: Material = null
## Материал полотна. Пусто — создаётся из шейдера и настроек.
@export var road_material_override: Material = null

@export_group("Редактор")
@export_tool_button("Пересобрать трассу") var rebuild_button = rebuild_preview
@export_tool_button("Посадить ассеты на землю") var snap_button = snap_props_to_ground
@export_tool_button("Обновить план PNG") var export_plan_button = export_plan_preview

@onready var world_environment: WorldEnvironment = get_node_or_null("WorldEnvironment") as WorldEnvironment
@onready var sun_light: DirectionalLight3D = get_node_or_null("SunLight") as DirectionalLight3D
@onready var terrain: StaticBody3D = get_node_or_null("Terrain") as StaticBody3D
## Меш и коллизия земли создаются в рантайме (см. _ensure_terrain_parts):
## иначе редактор вшивает запечённый меш в .tscn при каждом сохранении.
var terrain_mesh: MeshInstance3D = null
var terrain_collider: CollisionShape3D = null
@onready var generated: Node3D = get_node_or_null("Generated") as Node3D
@onready var hud: CanvasLayer = get_node_or_null("HUD") as CanvasLayer

var track: TrackConfigType = null
var setup: CarSetupType = null
## Погода и «характер трассы» текущего заезда (из автозагрузки RallyGame).
var weather: WeatherType = null
## Время суток из меню: 0 — как на трассе, 1 — утро, 2 — день, 3 — вечер, 4 — ночь.
var time_choice: int = 0
var track_profile: ProfileType = null
var car: CarType = null
var network: RoadNetworkType = null
## Река карты: чистая геометрия русла (см. scripts/track/river_network.gd).
## Её же читает потоковый рельеф в рабочем потоке — только чтение.
var river_network: RiverNetworkType = null
## Центры мостов в мире и радиусы их пролётов: внутри радиуса рельеф
## прорезается до дна, а не держит насыпь полотна.
var _bridge_points := PackedVector3Array()
var _bridge_radii := PackedFloat32Array()
## Расширение русла под мостом и радиус его сглаживания.
var _bridge_scales := PackedFloat32Array()
var _bridge_widen_radii := PackedFloat32Array()
var _river_material: ShaderMaterial = null
const EditorPreview = preload("res://scripts/editor/stage_edit_preview.gd")
const RaceGraphics = preload("res://scripts/ui/race_graphics.gd")
const WorldStreamer = preload("res://scripts/world_streamer.gd")
const RoadDecalsType = preload("res://scripts/road_decals.gd")
const STREAM_SLICE_USEC := 1800
## Выше этой скорости эффект обязан быть виден: иначе один раз предупреждаем.
const SPEED_FX_REPORT_KMH := 110.0
var world_streamer: WorldStreamer = null
var editor_preview_building: bool = false
## Обзорный предпросмотр: вся карта одним мешем (см. stage_edit_preview.gd).
## Ставится студией перед «Вся карта» и сбрасывается после сборки.
var editor_preview_overview: bool = false
var _editor_preview_focus := Vector3.ZERO
var _editor_preview_has_focus: bool = false
var _editor_local_preview: bool = false
## Пятна и лужи на полотне (лужи, грязь, снежный накат, лёд) — см. road_decals.gd.
var road_decals: RoadDecalsType = null
var terrain_rect: Rect2 = Rect2()
var start_pos: Vector3 = Vector3.ZERO
var finish_pos: Vector3 = Vector3.ZERO
var start_dir: Vector3 = Vector3.FORWARD
var finish_dir: Vector3 = Vector3.FORWARD

var checkpoints: Array = []
var cp_triggered: Array[bool] = []
var cp_times: Array[float] = []
var last_cp_index: int = -1

var stage_time: float = 0.0
var timer_running: bool = false
var stage_finished: bool = false
var is_paused: bool = false
var best_time: float = 0.0
var is_new_record: bool = false
var speed_fx_material: ShaderMaterial = null
var fx_nodes: VisualEffectsType = null
## Осадки (дождь/снег) летят вокруг машины, а не по всей карте.
var _weather_particles: GPUParticles3D = null
## Поправки погоды, уже вложенные в track.* (см. _apply_conditions_to_track).
var _baked_grip: float = 1.0
var _baked_rolling: float = 1.0
var _baked_offroad: float = 1.0
## Материал земли живёт столько же, сколько сцена: инспекторские правки
## не теряются при пересборке трассы.
var _ground_material: ShaderMaterial = null
## Карта пространственных биомов для шейдера земли (см. biome_map).
var _biome_map: ImageTexture = null
## Материал полотна тоже переиспользуется между пересборками.
var _road_material: ShaderMaterial = null
var _stream_road_material_ready: bool = false
var _dressing_corners: Array = []
var _dressing_corners_ready: bool = false
var _dressing_plan_ready: bool = false
var _dressing_fans: Array = []
var _dressing_fog := PackedFloat32Array()
var _dressing_spectators: Array = []
var _dressing_powerlines: Array = []
var _dressing_arm_height: float = 0.0
var _edge_post_mesh: Mesh = null
var _edge_cap_mesh: Mesh = null
## Условия уже наложены на копию трассы: повторный _resolve_track не должен
## умножать сцепление и кочки второй раз.
var _track_prepared := false
var _marathon_transitioning := false
var _restarting := false
var _hud_ready := false
## Мир этапа готов, физика/HUD можно тикать (await в _ready разбил старт на кадры).
var _stage_live := false
## Один раз за заезд объясняем в консоли, почему эффект скорости молчит.
var _speed_fx_reported := false
## Единственный источник чисел эффекта скорости для этого заезда.
var _speed_feel: SpeedFeelType = null
## Единственный источник настроек и сессии призрака / живой дельты.
var _ghost_look: GhostLookType = null
var _last_ghost_state: Dictionary = {}
## Экран со скриптом RallyScreenLook (если он есть в сцене).
var _screen_look: ScreenLookType = null
var delta_widget: Control = null
var _prev_lin_vel: Vector3 = Vector3.ZERO
var _frame_delta: float = 0.016
var _hud_clock: float = 0.0

# Автопересборка в редакторе: как только правка кривой/настроек затихла,
# трасса пересобирается сама (кнопка остаётся для ручного пересчёта).
# Сама задержка — поле settings.auto_rebuild_delay.
var _rebuild_pending: bool = false
var _rebuild_timer: float = 0.0
var _pending_from_track: bool = false
var _opening_editor_preview: bool = false
var _built_curve_signature: float = NAN

var _ground_grid := PackedFloat32Array()
var _ground_origin := Vector2.ZERO
var _ground_cell: float = 2.0
var _ground_cols: int = 0
var _ground_rows: int = 0

## Кеш крупных форм рельефа (холмы и хребты) на грубой сетке.
var _hills_cache := PackedFloat32Array()
var _hills_origin := Vector2.ZERO
var _hills_cell: float = 8.0
var _hills_cols: int = 0
var _hills_rows: int = 0

var _noise_hills: FastNoiseLite = null
var _noise_ridge: FastNoiseLite = null
var _noise_detail: FastNoiseLite = null
var _rng := RandomNumberGenerator.new()
## Запечённые меши ассетов обстановки на время одной сборки (по пути сцены).
var _prop_mesh_cache: Dictionary = {}
var _authored_lod_cache: Dictionary = {}

# HUD-узлы живут в scenes/ui/rally_hud.tscn (разметка правится в редакторе),
# в _setup_hud() мы только находим их по путям и держим ссылки для _update_hud.
var timer_label: Label = null
var hud_controller: RallyHudType = null
var sprite_speedometer: SpriteSpeedometerType = null
var split_label: Label = null
var stage_label: Label = null
var best_label: Label = null
var speed_label: Label = null
var gear_label: Label = null
var drivetrain_label: Label = null
var setup_label: Label = null
var engine_label: Label = null
var rpm_bar: ProgressBar = null
var rpm_caption: Label = null
var telemetry_label: Label = null
var throttle_bar: GaugeBar = null
var brake_bar: GaugeBar = null
var steer_bar: GaugeBar = null
var slip_bar: GaugeBar = null
var suspension_bar: GaugeBar = null
var gforce_bar: GaugeBar = null
var mini_map: MiniMap = null
var map_overlay: MapOverlay = null
var map_view: MiniMap = null
var pause_panel: Control = null
var results_panel: Control = null
var results_label: Label = null
var hint_label: Label = null
var clutch_notice: Label = null
var edge_notice: Label = null
var input_settings = null
var resume_button: Button = null
var again_button: Button = null
var pause_buttons: Array[Button] = []
var speed_rect: ColorRect = null
var _rain_lens_rect: ColorRect = null
var _rain_lens_mat: ShaderMaterial = null
# Дневное небо: общий материал проекта (когда в settings пусто) и его
# закэшированный дубликат для погодных uniform'ов — см. _configure_day_sky().
var _day_sky_default: ShaderMaterial = null
var _day_sky_mat: ShaderMaterial = null
var _day_sky_mat_source: ShaderMaterial = null
# Край карты: «поляна» и дальние гряды за рельефом + невидимые стены, чтобы
# машина не уезжала в пустоту. См. _build_world_edge()/_build_world_bounds().
var _world_edge_material: StandardMaterial3D = null
var _world_bounds_rect: Rect2 = Rect2()
var _world_bounds_cooldown: float = 0.0
## Насколько машина близка к валу (0 — далеко, 1 — упёрлась): по нему гаснет и
## зажигается подсказка «край карты».
var _world_bounds_warn: float = 0.0
## Сколько секунд машина упирается в вал — после этого её вернут на трассу.
var _world_bounds_push_time: float = 0.0
# Травяной ковёр на холмах (см. _build_grass_field) и лесополоса по краю
# карты (см. _build_world_edge_forest): без них дальние склоны — голый рельеф.
var _grass_field: GrassField = null
var _edge_forest: Node3D = null


func _enter_tree() -> void:
	# Родитель входит в дерево до _ready дочерней машины. Сценический
	# setup_override сохраняется при прямом F6, но заезд из меню обязан
	# использовать выбранную и сохранённую настройку гаража.
	if Engine.is_editor_hint():
		return
	var game: Node = get_node_or_null("/root/RallyGame")
	var selected_setup: CarSetupType = car_setup_override
	if game != null:
		if car_setup_override == null and game.has_method("get_race_setup_override"):
			selected_setup = game.call("get_race_setup_override") as CarSetupType
		if selected_setup == null:
			selected_setup = car_setup_override
		if selected_setup != null:
			game.set("current_setup", selected_setup)
		# Трассу из сцены навязываем только прямому запуску (F6). Заезд из меню
		# обязан ехать то, что выбрано в списке: «Живая лента» использует эту же
		# сцену, и её track_override (ночной лес) иначе подменял выбор.
		if track_override != null and not _game_starts_from_menu(game):
			game.set("current_track", track_override)
	var stage_car := get_node_or_null("RallyCar") as CarType
	if stage_car != null and selected_setup != null:
		stage_car.setup_override = selected_setup


## Подставить «пульты» из res://data/stage/, если в сцене поле пустое.
## В редакторе ресурсы читаются напрямую: правка .tres сразу видна на кнопке
## «Пересобрать трассу», без перезапуска.
func _load_resources() -> void:
	var has_explicit_settings := settings != null
	# Профиль, назначенный прямо в сцене этапа, главнее профиля машины:
	# дефолтный .tres и так общий, а сценический подставляем явно.
	_fx_profile_from_scene = fx_profile != null
	if game_config == null and ResourceLoader.exists("res://data/rally_game_config.tres"):
		game_config = ResourceLoader.load("res://data/rally_game_config.tres") as GameConfigType
	if settings == null:
		settings = _load_resource(DEFAULT_SETTINGS_PATH) as StageSettingsType
	if settings != null:
		settings = settings.duplicate() as StageSettingsType
	if settings == null:
		settings = StageSettingsType.new()
	settings.ps1_enabled = GameSettings.ps1_enabled()
	_bind_visual_effects()
	if fx_nodes != null:
		# Явно назначенный старый ресурс переносим один раз и только в
		# редакторе: в заезде миграция молча меняла бы настроенные числа.
		# Одноразовость отмечает флаг сцены (его ставит и кнопка у корня).
		if has_explicit_settings and not legacy_effects_imported and Engine.is_editor_hint():
			fx_nodes.adopt_from_settings(settings)
			legacy_effects_imported = true
		fx_nodes.sync_to_settings(settings)
		var screen := fx_nodes.screen()
		if screen != null:
			screen.enabled = settings.ps1_enabled
	if spawn_layout == null:
		spawn_layout = _load_resource(DEFAULT_SPAWN_PATH) as SpawnLayoutType
	if spawn_layout == null:
		spawn_layout = SpawnLayoutType.new()
	# Профиль эффектов — общий ресурс проекта, а не «своя копия» на каждый заезд:
	# иначе правки инспектора не доживали бы до следующего запуска трассы.
	if fx_profile == null:
		fx_profile = _load_resource(DEFAULT_FX_PATH) as FxProfileType
	if fx_profile == null:
		fx_profile = FxProfileType.new()
	if scenery == null:
		scenery = _load_resource(DEFAULT_SCENERY_PATH) as SceneryType
	if scenery == null:
		scenery = SceneryType.new()
	if prop_library == null:
		prop_library = _load_resource(DEFAULT_PROP_LIBRARY_PATH) as PropLibraryType
	if prop_library == null:
		prop_library = PropLibraryType.new()
	surface_state.fx = fx_profile


func _bind_visual_effects() -> void:
	if fx_nodes == null:
		fx_nodes = get_node_or_null("VisualEffects") as VisualEffectsType


func _validate_property(property: Dictionary) -> void:
	if property.name == "settings":
		property.usage = PROPERTY_USAGE_STORAGE


func import_legacy_effects() -> void:
	_bind_visual_effects()
	if fx_nodes == null:
		push_warning("В сцене нет узла VisualEffects: переносить настройки некуда.")
		return
	fx_nodes.adopt_from_settings(s_settings())
	fx_nodes.sync_to_settings(settings)
	legacy_effects_imported = true
	fx_nodes.configure_screen(track)
	print("Визуальные настройки перенесены в узлы сцены. Сохраните сцену (Ctrl+S).")


func _sync_visual_settings() -> void:
	_bind_visual_effects()
	if fx_nodes != null and settings != null:
		fx_nodes.sync_to_settings(settings)
		fx_nodes.configure_screen(track)


func _load_resource(path: String) -> Resource:
	if path.is_empty() or not ResourceLoader.exists(path):
		return null
	return ResourceLoader.load(path)


## Настройки сцены (никогда null после _load_resources).
func s_settings() -> StageSettingsType:
	if settings == null:
		_load_resources()
	return settings


func apply_ps1_setting(enabled: bool) -> void:
	if settings != null:
		settings = settings.duplicate() as StageSettingsType
		settings.ps1_enabled = enabled
	_bind_visual_effects()
	var screen_bound := false
	if fx_nodes != null:
		var screen := fx_nodes.screen()
		if screen != null:
			screen_bound = true
			screen.enabled = enabled
			screen.configure_for_track(track)
			screen.apply_user_settings()
			screen.write_settings(settings)
	if speed_fx_material != null and not screen_bound:
		Ps1Materials.configure_post_effect(
			speed_fx_material, enabled and track != null and track.ps1_style,
			s_settings().retro_style_strength, float(s_settings().retro_resolution_height),
			s_settings().color_bits_for(track), s_settings().dither_for(track)
		)

	# Road/terrain materials are shared across streamed chunks. Update them
	# directly; rebuilding meshes or changing physics is not necessary.
	var materials: Array = [_road_material, _ground_material, _river_material]
	if is_instance_valid(world_streamer):
		materials.append(world_streamer._ground_material)
	if is_instance_valid(terrain_mesh):
		materials.append(terrain_mesh.material_override)
	for item in materials:
		var shader_material := item as ShaderMaterial
		if shader_material == null or shader_material.shader == null:
			continue
		for uniform in shader_material.shader.get_shader_uniform_list():
			match String(uniform.name):
				"vertex_snap":
					shader_material.set_shader_parameter("vertex_snap", s_settings().retro_vertex_snap if s_settings().is_retro(track) else 0.0)
				"resolution_y":
					shader_material.set_shader_parameter("resolution_y", float(s_settings().retro_resolution_height))
				"ps1_textures":
					shader_material.set_shader_parameter("ps1_textures", enabled and track != null and track.ps1_style)


## Полный набор графики из окна настроек: окно/разрешение/VSync/FPS,
## MSAA, масштабирование, тени, анизотропия — плюс ретро-экран PS1.
func apply_graphics_settings() -> void:
	GameSettings.apply_display(get_viewport())
	apply_ps1_setting(GameSettings.ps1_enabled())
	GameSettings.apply_minimap_setting(mini_map)
	RaceGraphics.apply(self)


## New streamed blocks inherit the currently selected quality immediately.
func apply_chunk_graphics(chunk: Node) -> void:
	RaceGraphics.apply(chunk)


## Раскладка спавнов (никогда null).
func s_spawn() -> SpawnLayoutType:
	if spawn_layout == null:
		_load_resources()
	return spawn_layout


## Профиль эффектов (никогда null).
func s_fx() -> FxProfileType:
	if fx_profile == null:
		_load_resources()
	return fx_profile


## Конфиг обстановки (никогда null; может переопределяться в конфиге трассы).
func s_scenery() -> SceneryType:
	if track != null and track.scenery_override != null:
		return track.scenery_override
	if scenery == null:
		_load_resources()
	return scenery


## Настройка разрушаемых пропсов (никогда null).
func s_breakables() -> RallyBreakableConfig:
	if breakables == null:
		breakables = _load_resource(DEFAULT_BREAKABLES_PATH) as RallyBreakableConfig
	if breakables == null:
		breakables = RallyBreakableConfig.new()
	return breakables


## Библиотека ассетов обстановки (никогда null).
func s_props() -> PropLibraryType:
	if prop_library == null:
		_load_resources()
	return prop_library


## Заезд едет на сцене выбранной машины. Трасса сама содержит RallyCar (Lancer):
## если выбрана другая машина, её сцена занимает место этого узла — с тем же
## именем и положением, до того как остальные узлы начнут работать.
func _swap_race_car() -> void:
	var game := get_node_or_null("/root/RallyGame")
	if game == null or not game.has_method("get_race_vehicle_id"):
		return
	var scene_path := CarModels.race_scene_path(String(game.call("get_race_vehicle_id")))
	var current := get_node_or_null("RallyCar") as Node3D
	if current == null or scene_path.is_empty() or current.scene_file_path == scene_path:
		return
	var packed := load(scene_path) as PackedScene
	if packed == null:
		push_warning("RallyStage: сцена машины %s не открывается" % scene_path)
		return
	var replacement := packed.instantiate() as Node3D
	if replacement == null:
		return
	replacement.name = "RallyCar"
	replacement.transform = current.transform
	# Пресет, назначенный в _enter_tree, переносим на новую машину.
	replacement.setup_override = current.setup_override
	var index := current.get_index()
	remove_child(current)
	current.free()
	add_child(replacement)
	move_child(replacement, index)


func _ready() -> void:
	add_to_group("rally_stage")
	_load_resources()
	if Engine.is_editor_hint():
		set_process(true)
		if s_settings().preview_in_editor:
			_opening_editor_preview = true
			await rebuild_preview()
			_opening_editor_preview = false
		_watch_sources()
		return
	process_mode = Node.PROCESS_MODE_ALWAYS
	_swap_race_car()
	_resolve_track()
	# На время генерации машина заморожена и _process молчит: физика и
	# телеметрия не тикают по «пустому» миру.
	var car_node := get_node_or_null("RallyCar") as RigidBody3D
	if car_node != null:
		car_node.freeze = true
	await _build_world_async()
	if s_settings().scenery_lod_enabled:
		await _setup_authored_prop_lods()
	_configure_car()
	if track != null and s_settings().is_retro(track) and s_settings().apply_ps1_materials:
		# Только визуальные копии: настройки краски, слои грязи и ресурсы
		# редактора остаются нетронутыми.
		Ps1Materials.apply_nearest(self)
	var marks = TireMarksType.new()
	marks.name = "TireMarks"
	marks.fx = s_fx()
	marks.road_surface = track.surface_name
	marks.snow_cover = _weather_snow_cover()
	marks.wetness = _weather_wetness()
	add_child(marks)
	if car != null:
		car.tire_marks = marks
	_setup_precipitation()
	_maybe_start_ai_race()
	apply_graphics_settings()
	if car_node != null:
		car_node.freeze = false
	_setup_hud()
	_stage_live = true
	_update_hud()
	var game: Node = get_node_or_null("/root/RallyGame")
	if game != null and game.has_method("finish_loading"):
		game.call("finish_loading")


## Optional, contactless AI race. Sample the SAME full road network as the stage.
func _maybe_start_ai_race() -> void:
	var old := get_node_or_null("AiRace")
	if old != null:
		remove_child(old)
		old.queue_free()
	var game: Node = get_node_or_null("/root/RallyGame")
	if game == null or not bool(game.call("get_ai_race_enabled")):
		return
	if track == null or track.free_roam or network == null or car == null:
		return
	var count := int(game.call("get_ai_rival_count"))
	if count <= 0 or not s_spawn().ai_rivals:
		return
	var length: float = network.total_length
	if length <= 2.0:
		return
	var sample_count := clampi(ceili(length / 2.0) + 1, 8, 16000)
	var sample_step := length / float(sample_count - 1)
	var points := PackedVector3Array()
	var distances := PackedFloat32Array()
	for i in range(sample_count):
		var distance := float(i) * sample_step
		points.append(network.point_at(distance))
		distances.append(distance)
	var manager := AiRaceManagerType.new()
	manager.name = "AiRace"
	manager.rival_count = count
	add_child(manager)
	manager.setup({"points": points, "distances": distances, "length": length, "step": sample_step},
		_record_key(), car, track, s_spawn().car_spawn_distance, length, surface_height_at)


func _exit_tree() -> void:
	if get_tree() != null and not Engine.is_editor_hint():
		get_tree().paused = false


## Кнопка «Пересобрать трассу» в инспекторе (и предпросмотр в редакторе).
## Тот же пересчёт запускается автоматически, когда правка кривой затихла.
func rebuild_preview(fast_mode: bool = false) -> void:
	if editor_preview_building or not is_inside_tree():
		return
	var started: int = Time.get_ticks_msec()
	editor_preview_building = true
	_resolve_track()
	await _build_world_async(fast_mode)
	if not is_inside_tree():
		editor_preview_building = false
		return
	editor_preview_building = false
	_built_curve_signature = _curves_signature(_effective_curves())
	_watch_sources()
	if Engine.is_editor_hint() and network != null:
		var curve: Curve3D = _effective_curve()
		print("Трасса пересобрана: %.0f м, точек кривой %d, %.1f с" % [
			network.total_length,
			curve.point_count if curve != null else 0,
			float(Time.get_ticks_msec() - started) / 1000.0,
		])
		if track != null and curve != null and track.road_curve != curve:
			push_warning(
				"Кривая в узле Route отличается от road_curve в %s: мини-карта в меню "
				% track.resource_path + "будет рисовать старую. Назначьте эту же кривую "
				+ "в road_curve трассы (или наоборот)."
			)
	if Engine.is_editor_hint() and not fast_mode and not _editor_local_preview:
		_maybe_export_plan_preview()


func export_plan_preview() -> String:
	_resolve_track()
	if track == null or track.get_metadata_curves().is_empty():
		return ""
	var st := s_settings()
	var preview_dir: String = st.plan_preview_dir if st != null else PlanPreview.DEFAULT_PREVIEWS_DIR
	var preview_width: int = st.plan_preview_width if st != null else PlanPreview.DEFAULT_WIDTH_PX
	var fallback_stem: String = ""
	if not scene_file_path.is_empty():
		fallback_stem = scene_file_path.get_file().get_basename()
	var saved_path: String = PlanPreview.export_for_track(track, preview_dir, preview_width, "", fallback_stem)
	if not saved_path.is_empty():
		print("План этапа сохранён: %s" % saved_path)
	return saved_path


func _maybe_export_plan_preview() -> void:
	var st := s_settings()
	if st == null or not st.auto_export_plan_png:
		return
	if track == null or track.get_metadata_curves().is_empty():
		return
	var fallback_stem: String = ""
	if not scene_file_path.is_empty():
		fallback_stem = scene_file_path.get_file().get_basename()
	var target_path: String = PlanPreview.output_path_for_track(track, st.plan_preview_dir, fallback_stem)
	if target_path.is_empty():
		return
	if _opening_editor_preview and FileAccess.file_exists(ProjectSettings.globalize_path(target_path)):
		return
	PlanPreview.export_for_track(track, st.plan_preview_dir, st.plan_preview_width, target_path, fallback_stem)


## Следит за кривой дороги и настройками трассы: любое изменение ставит
## пересборку в очередь (через settings.auto_rebuild_delay после правки).
func _watch_sources() -> void:
	if not Engine.is_editor_hint():
		return
	var curves: Array[Curve3D] = _effective_curves()
	for curve in curves:
		if curve != null and not curve.changed.is_connected(_queue_rebuild):
			curve.changed.connect(_queue_rebuild)
	if track != null and not track.changed.is_connected(_queue_rebuild_from_track):
		track.changed.connect(_queue_rebuild_from_track)


## Сигнатура кривых: по ней видно, реально ли сдвинулись точки.
func _curves_signature(curves: Array[Curve3D]) -> float:
	var total: float = 0.0
	for curve in curves:
		if curve == null:
			continue
		total += float(curve.point_count)
		for i in range(curve.point_count):
			var p: Vector3 = curve.get_point_position(i)
			total += p.x * 0.7919 + p.y * 1.3171 + p.z * 2.1031 + float(i) * 0.017
	return total


func _queue_rebuild() -> void:
	if editor_suspend_auto_rebuild:
		return
	# Сам пересчёт тяжёлый, поэтому не дёргаем его на каждый сдвиг точки:
	# ждём, пока правка затихнет.
	_rebuild_pending = true
	_rebuild_timer = 0.0


func _queue_rebuild_from_track() -> void:
	if editor_suspend_auto_rebuild:
		return
	_pending_from_track = true
	_rebuild_pending = true
	_rebuild_timer = 0.0


## Ставит все ассеты из узлов Props и ManualProps ровно на землю (по мешу)
## и разворачивает их по склону. Работает в редакторе: результат сохраняется
## в сцене, поэтому расставленные руками объекты остаются на месте.
func snap_props_to_ground() -> void:
	var placed: int = _snap_prop_nodes(true)
	print("Ассеты посажены на землю: %d шт." % placed)


## Ставит каждый ассет ровно на нарисованный меш земли (по XZ-координате).
## Работает и в редакторе, и в игре; результат в редакторе сохраняется в сцене.
func _snap_prop_nodes(include_manual: bool) -> int:
	var total: int = 0
	var roots: Array[String] = ["Props"]
	if include_manual:
		roots.append("ManualProps")
	for node_name in roots:
		var root := get_node_or_null(node_name) as Node3D
		if root == null:
			continue
		total += _snap_children(root)
	return total


## Рекурсивно сажает на землю и вложенные узлы (ветку дерева, щит на столбе),
## а не только прямых детей корня.
func _snap_children(root: Node3D) -> int:
	var total: int = 0
	for child in root.get_children():
		var node3d := child as Node3D
		if node3d == null:
			continue
		if node3d is CollisionShape3D or node3d is Marker3D:
			continue
		if node3d.get_child_count() > 0 and not (node3d is MeshInstance3D):
			# Группа объектов — сажаем каждый лист по отдельности.
			total += _snap_children(node3d)
			continue
		var p: Vector3 = node3d.position
		node3d.position.y = ground_height(p.x, p.z)
		total += 1
	return total


## Заезд пришёл из меню: сцена не диктует трассу, побеждает выбор в списке.
func _game_starts_from_menu(game: Node) -> bool:
	return game != null and game.has_method("is_menu_race") and bool(game.call("is_menu_race"))


func _resolve_track() -> void:
	var game: Node = null if Engine.is_editor_hint() else get_node_or_null("/root/RallyGame")
	if game_config == null and game != null:
		var loaded: Variant = game.get("config")
		if loaded is GameConfigType:
			game_config = loaded
	if game_config == null and ResourceLoader.exists("res://data/rally_game_config.tres"):
		var loaded_config: Resource = ResourceLoader.load("res://data/rally_game_config.tres")
		if loaded_config is GameConfigType:
			game_config = loaded_config
	if Engine.is_editor_hint() or not _track_prepared:
		if track_override != null and not _game_starts_from_menu(game):
			track = track_override
		elif game != null:
			var current: Variant = game.get("current_track")
			if current is TrackConfigType:
				track = current
		if track == null and game_config != null and game_config.get_script() != null:
			var first: Variant = game_config.call("get_track", 0)
			if first is TrackConfigType:
				track = first
		if track == null:
			track = TrackConfigType.new()
	var preparing: bool = not Engine.is_editor_hint() and not _track_prepared
	if preparing:
		# Погода и характер трассы применяются к КОПИИ конфига: исходный
		# .tres в репозитории остаётся нетронутым, а сцепление/ширина/кочки
		# не «накапливаются» от заезда к заезду.
		track = track.duplicate() as TrackConfigType
		_resolve_conditions(game)
		_apply_conditions_to_track()
		_track_prepared = true
	var marathon_running: bool = game != null and game.has_method("marathon_active") and bool(game.call("marathon_active"))
	if preparing and track.procedural and marathon_running:
		track.generation_seed = int(game.call("marathon_seed"))
	if preparing and track.procedural and track.reroll_seed_each_visit and not marathon_running:
		# «Каждый заезд — новая трасса»: новый сид ещё до построения кривой.
		# Сид сразу сохраняется, поэтому трассу можно вернуть по номеру,
		# а рекорды честно считаются по фактическому сиду.
		if game != null and game.has_method("reroll_live_seed"):
			game.call("reroll_live_seed", track)
		else:
			var reroll := RandomNumberGenerator.new()
			reroll.seed = hash("reroll_%d_%d" % [Time.get_ticks_msec(), Time.get_unix_time_from_system()])
			track.generation_seed = reroll.randi_range(1, 999999999)
	if preparing and track.procedural:
		# Тот же сид определяет рельеф, обстановку и характер неровностей.
		track.terrain_seed = track.generation_seed
	if car_setup_override != null:
		setup = car_setup_override
	elif game != null:
		var current_setup: Variant = game.get("current_setup")
		if current_setup is CarSetupType:
			setup = current_setup
	if setup == null and game_config != null and game_config.get_script() != null:
		var first_setup: Variant = game_config.call("get_setup", 0)
		if first_setup is CarSetupType:
			setup = first_setup


## Погода и характер трассы выбраны в меню; автозагрузка RallyGame хранит их
## между сценами. Прямой запуск сцены (F6) работает без них — тогда трасса
## выглядит ровно так, как записана в своём .tres.
func _resolve_conditions(game: Node) -> void:
	if game == null:
		return
	var selected_weather: Variant = game.get("current_weather")
	if selected_weather is WeatherType:
		weather = selected_weather
		# «КАК НА ТРАССЕ» — это отсутствие погоды, а не отдельный эффект:
		# так день/ночь и туман трассы остаются ровно такими, как в .tres.
		if String(weather.id) == "default":
			weather = null
	var selected_profile: Variant = game.get("current_profile")
	if selected_profile is ProfileType:
		track_profile = selected_profile
	var selected_time: Variant = game.get("time_index")
	if selected_time is int:
		time_choice = clampi(selected_time, 0, WeatherType.TimeOfDay.NIGHT)


## Накладывает профиль полотна и поправки погоды на копию конфига трассы.
## Сцепление перемножается: снег по грязи скользит сильнее, чем снег по
## асфальту, и это честно видно в меню (там показывается итог).
##
## Здесь же запоминается, какая именно поправка погоды уже вложена в track.*.
## Контакт колеса (surface_contact) домножает только РАЗНИЦУ с ней: раньше
## снег умножался дважды (0.62 в трассе и 0.62 в контакте — 0.38), и «просто
## снег» превращался в лёд.
func _apply_conditions_to_track() -> void:
	_baked_grip = 1.0
	_baked_rolling = 1.0
	_baked_offroad = 1.0
	if track == null:
		return
	if track_profile != null and track.route_sections.is_empty():
		track_profile.apply_to(track)
	# Маршрут со сценарием сам управляет погодой; без накопления множителей.
	if not track.route_sections.is_empty():
		var first_section = track.section_at(0.0)
		weather = first_section.weather.duplicate() if first_section != null and first_section.weather != null else WeatherType.new()
		return
	if weather == null:
		return
	_baked_grip = weather.grip_scale
	_baked_rolling = weather.rolling_resistance_scale
	_baked_offroad = weather.offroad_grip_scale
	track.grip_scale = clampf(track.grip_scale * weather.grip_scale, 0.2, 2.0)
	track.rolling_resistance_scale = clampf(
		track.rolling_resistance_scale * weather.rolling_resistance_scale, 0.2, 4.0
	)
	track.offroad_grip = clampf(track.offroad_grip * weather.offroad_grip_scale, 0.05, 1.0)


# ---------------------------------------------------------------- сборка мира


## Осевые линии. В РЕДАКТОРЕ первый источник — узел Route (Path3D) прямо
## в сцене: его кривую видно и можно тянуть точками в 3D-вьюпорте.
## В ИГРЕ выбранный ресурс трассы главнее: в Route лежит авторская кривая
## лесного спецучастка, а заездить могли на перевал, северную дугу или
## сгенерированную трассу. У открытого мира кривых несколько (сеть дорог):
## основная из Route/road_curve + дополнительные из extra_road_curves.
func _effective_curves() -> Array[Curve3D]:
	var curves: Array[Curve3D] = []
	if Engine.is_editor_hint() and track_override != null:
		if track_override.road_curve != null:
			curves.append(track_override.road_curve)
		for extra in track_override.extra_road_curves:
			if extra != null:
				curves.append(extra)
		if not curves.is_empty():
			return curves
	if not Engine.is_editor_hint() and track != null:
		for curve in track.get_effective_curves():
			if curve != null:
				curves.append(curve)
		if not curves.is_empty():
			return curves
	var path := get_node_or_null("Route") as Path3D
	if path != null and path.curve != null and path.curve.point_count >= 2:
		curves.append(path.curve)
		return curves
	if track != null and track.road_curve != null:
		curves.append(track.road_curve)
	return curves


func _effective_curve() -> Curve3D:
	var curves: Array[Curve3D] = _effective_curves()
	return curves[0] if not curves.is_empty() else null


## Прямоугольник карты вокруг кривых + отступ terrain_margin.
func _curve_terrain_rect(curves: Array[Curve3D]) -> Rect2:
	var min_x: float = INF
	var min_z: float = INF
	var max_x: float = -INF
	var max_z: float = -INF
	var found: bool = false
	for curve in curves:
		if curve == null:
			continue
		var points: PackedVector3Array = curve.get_baked_points()
		for p in points:
			found = true
			min_x = minf(min_x, p.x)
			max_x = maxf(max_x, p.x)
			min_z = minf(min_z, p.z)
			max_z = maxf(max_z, p.z)
	if not found:
		return Rect2(Vector2(-64, -64), Vector2(128, 128))
	var margin: float = maxf(40.0, track.terrain_margin)
	return Rect2(
		Vector2(min_x - margin, min_z - margin),
		Vector2(max_x - min_x + margin * 2.0, max_z - min_z + margin * 2.0)
	)


func _build_world(fast_mode: bool = false) -> void:
	await _build_world_async(fast_mode)


## Генерация мира в порциях по кадрам: в игре прогресс и статус «живой»
## полосой на экране загрузки (autoload RallyGame); в редакторе — локальный предпросмотр.
func _build_world_async(fast_mode: bool = false) -> void:
	surface_state.clear()
	_sync_visual_settings()
	var game: Node = null if Engine.is_editor_hint() else get_node_or_null("/root/RallyGame")
	var has_progress: bool = game != null and game.has_method("set_loading_progress")
	var curves: Array[Curve3D]
	if track != null and track.procedural:
		# Плетение трассы — тяжёлая синхронная работа: даём кадру
		# прорисоваться ДО неё, чтобы на экране загрузки висел статус,
		# а не молчание.
		if has_progress:
			_report_progress(0.04, "Плетение трассы (сид %d)…" % track.generation_seed)
		await get_tree().process_frame
		curves = _effective_curves()
	else:
		curves = _effective_curves()
	if track == null or curves.is_empty():
		push_warning("RallyStage: нет осевой линии (road_curve в трассе или узел Route/Path3D).")
		return
	# Large maps must not await the gameplay frame clock in the editor.
	# Build only a bounded working area; gameplay still builds the real world.
	var editor_length := 0.0
	if Engine.is_editor_hint():
		for curve in curves:
			editor_length += curve.get_baked_length()
	_editor_local_preview = Engine.is_editor_hint() and (track.stream_world or editor_length >= 5000.0)
	if _editor_local_preview:
		var focus: Vector3 = _editor_preview_focus if _editor_preview_has_focus else curves[0].sample_baked(0.0)
		_apply_baked_props_visibility()
		var editor_builder := EditorPreview.new()
		var overview: bool = editor_preview_overview
		editor_preview_overview = false
		await editor_builder.build(self, curves, focus, fast_mode, overview)
		return
	_clear_generated()
	_apply_baked_props_visibility()
	_setup_noise()
	if has_progress:
		_report_progress(0.08, "Поле дорог и осевая линия…")
		await get_tree().process_frame
	# Границы карты считаем по ТЕМ кривым, что реально используются
	# (узел Route в сцене), иначе правка кривой в 3D не меняла бы размер поля.
	terrain_rect = _curve_terrain_rect(curves)
	var route_length: float = 0.0
	for curve in curves:
		route_length += curve.get_baked_length()
	var streaming: bool = track.stream_world or route_length >= 20000.0 or (not track.use_baked_props and route_length >= 5000.0)
	var effective_cell: float = maxf(1.5, track.terrain_cell)
	if fast_mode and Engine.is_editor_hint():
		effective_cell = maxf(3.0, effective_cell * 2.0)
	network = RoadNetworkType.build_sparse_multi(curves) if streaming else RoadNetworkType.build_multi(curves, terrain_rect, effective_cell)
	var length: float = network.total_length
	start_pos = network.point_at(0.0)
	finish_pos = network.point_at(length)
	start_dir = network.direction_at(0.0)
	finish_dir = network.direction_at(length)
	# Река и мосты считаются ДО рельефа: русло — часть той же функции высоты,
	# что и дорога, поэтому земля, вода и мосты не могут разойтись.
	_setup_bridges()
	_setup_river()
	if not Engine.is_editor_hint():
		# Свет и небо применяем только в игре: иначе редактор помечает сцену
		# изменённой при каждом предпросмотре.
		_configure_world()
	if has_progress:
		await get_tree().process_frame
	var saved_cell: float = track.terrain_cell
	var saved_road_step: float = track.road_step
	if fast_mode and Engine.is_editor_hint():
		track.terrain_cell = effective_cell
		track.road_step = maxf(2.0, saved_road_step * 1.5)
	# Route-wide metadata belongs on the loading screen, never in every chunk.
	_prepare_dressing_plan()
	if streaming:
		if terrain_mesh != null:
			terrain_mesh.mesh = null
		if terrain_collider != null:
			terrain_collider.shape = null
		_ground_grid.clear()
		_hills_cache.clear()
		_prop_mesh_cache.clear()
		world_streamer = WorldStreamer.new()
		world_streamer.name = "StreamedWorld"
		generated.add_child(world_streamer)
		await world_streamer.initialize(self, network.point_at(s_spawn().car_spawn_distance))
	else:
		await _build_terrain(has_progress, 0.15, 0.58)
		# Край карты: «поляна» продолжает рельеф и уводит горизонт в туман.
		# Строится до полотна и стены — по ней же видно, где кончается земля.
		_build_world_edge()
		if has_progress:
			_report_progress(0.60, "Полотно дороги…")
			await get_tree().process_frame
		await _build_road(has_progress, 0.60, 0.80)
	# Невидимые стены ставятся на любой карте (и потоковой тоже): за край
	# рельефа машина не должна попадать никогда.
	_build_world_bounds()
	if fast_mode and Engine.is_editor_hint():
		track.terrain_cell = saved_cell
		track.road_step = saved_road_step
	if not fast_mode:
		if has_progress:
			_report_progress(0.81, "Пятна, лужи и снег на полотне…")
			await get_tree().process_frame
		_build_road_decals()
	if has_progress:
		_report_progress(0.815, "Река и мосты…")
		await get_tree().process_frame
	_build_river()
	_build_lakes()
	_spawn_bridges()
	if not fast_mode:
		# Склоны за обстановкой не должны оставаться голыми: сплошной ковёр
		# травы по карте и плотная лесополоса вдоль вала. Потоковая карта
		# тоже: WorldStreamer возит рельеф и обстановку тайлами, но траву и
		# полосу леса не строит — без этих узлов потоковая трасса оставалась
		# пустым полигоном (см. tests/test_grass_field.py, StageWiringTest).
		if has_progress:
			_report_progress(0.82, "Трава на холмах и лесополоса…")
			await get_tree().process_frame
		await _build_grass_field()
		_build_world_edge_forest()
	if has_progress:
		_report_progress(0.82, "Ассеты, ворота и КПП…")
		await get_tree().process_frame
	if not fast_mode and s_settings().snap_props_on_build and track.use_baked_props:
		# Только «лес» из Props (запечённая обстановка лесной трассы):
		# ручные объекты в ManualProps не двигаем, их можно поставить
		# руками на нужную высоту. У трасс без запечённых пропсов
		# обстановка генерируется своя.
		_snap_prop_nodes(false)
	if s_spawn().spawn_route_markers and track.spawn_route_markers:
		_spawn_route_markers()
	if not fast_mode and not streaming and s_spawn().edge_posts and track.spawn_edge_posts:
		_spawn_edge_posts()
	if not fast_mode and not streaming:
		await _spawn_guardrails(0.0, -1.0, null, has_progress)
	if track.spawn_checkpoints:
		_spawn_checkpoints()
	if not fast_mode and track.procedural_scenery and not streaming:
		if has_progress:
			_report_progress(0.90, "Лес, камни и знаки…")
			await get_tree().process_frame
		await _spawn_procedural_scenery(has_progress)
	if not fast_mode and s_spawn().stage_dressing and not streaming:
		await _spawn_stage_dressing(0.0, -1.0, null)
	if s_spawn().stage_dressing and s_spawn().helicopter and not Engine.is_editor_hint():
		var helicopter_node: Node3D = _place_prop(generated, "helicopter", Vector3.ZERO, 0.0)
		if helicopter_node != null:
			var helicopter := helicopter_node as HelicopterType
			if helicopter != null:
				helicopter.setup(network.point_at(network.total_length * 0.45), track.terrain_seed)
	cp_triggered.resize(checkpoints.size())
	cp_times.clear()
	for i in range(checkpoints.size()):
		cp_triggered[i] = false
		cp_times.append(0.0)
	if has_progress:
		_report_progress(1.0, "Готово")


func _report_progress(value: float, status: String) -> void:
	if Engine.is_editor_hint():
		return
	var game: Node = get_node_or_null("/root/RallyGame")
	if game != null and game.has_method("set_loading_progress"):
		game.call("set_loading_progress", value, status)


func _setup_noise() -> void:
	_noise_hills = _make_noise(track.terrain_seed, track.hills_frequency, 3)
	_noise_ridge = _make_noise(track.terrain_seed + 91, track.ridge_frequency, 4)
	_noise_detail = _make_noise(track.terrain_seed + 173, track.detail_frequency, 2)
	_rng.seed = track.terrain_seed


func _make_noise(seed_value: int, frequency: float, octaves: int) -> FastNoiseLite:
	var noise := FastNoiseLite.new()
	noise.seed = seed_value
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = frequency
	noise.fractal_octaves = octaves
	noise.fractal_lacunarity = 2.0
	noise.fractal_gain = 0.5
	return noise


func _clear_generated() -> void:
	_dressing_plan_ready = false
	_dressing_corners_ready = false
	_dressing_corners.clear()
	_dressing_fans.clear()
	_dressing_fog.clear()
	_dressing_spectators.clear()
	_dressing_powerlines.clear()
	world_streamer = null
	road_decals = null
	_stream_road_material_ready = false
	_edge_post_mesh = null
	_edge_cap_mesh = null
	_biome_map = null
	_world_edge_material = null
	_grass_field = null
	_edge_forest = null
	_world_bounds_rect = Rect2()
	_world_bounds_cooldown = 0.0
	_world_bounds_warn = 0.0
	_world_bounds_push_time = 0.0
	if edge_notice != null:
		edge_notice.visible = false
	if generated == null:
		return
	for child in generated.get_children():
		generated.remove_child(child)
		child.queue_free()


# ---------------------------------------------------------------- высота


## ЕДИНСТВЕННЫЙ источник высоты в мире. Дорога, земля и ассеты — все здесь.
##
##   base = региональный уровень дороги + холмы (холмы включаются с расстоянием)
##   + выемка/насыпь: дорога «врезана» в рельеф и плавно с ним сливается.
##
## Получается height = base + (road_y - base) * (1 - t), где t — плавный
## переход по расстоянию до оси (0 на полотне, 1 вдали). На полотне высота
## ровно равна дороге, вдали — ровно рельефу, а между ними склон не круче
## embankment_slope_deg. Никаких «бугров под большим углом» и клиппинга.
func height_at(x: float, z: float) -> float:
	if network == null:
		return 0.0
	var distance: float = network.distance_to_road(x, z)
	return _height_with_distance(x, z, distance)


func _height_with_distance(x: float, z: float, distance: float) -> float:
	return _height_with_sample(x, z, distance, network.along_road(x, z))


## Terrain streaming already found both values. Reusing them avoids repeating
## the spatial search for each vertex, even when regional-height queries have
## changed the network's one-entry query cache in the meantime.
func _height_with_sample(x: float, z: float, distance: float, along: float) -> float:
	var road_y: float = network.height_at_along(along)
	var base: float = _base_height(x, z, distance)
	var height: float = _blend_height(road_y, base, distance, along)
	height = _apply_junction_blend(x, z, height, base, distance, along)
	return _apply_river(x, z, height, distance)


## Called on the main thread, before streaming starts. Only this detached
## sampler is used by the worker; its noise, track and mutable query caches are
## private. No worker may access the live stage or scene tree.
func _make_streaming_terrain_sampler() -> RallyStage:
	var sampler := RallyStage.new()
	sampler.track = track.duplicate(true) as TrackConfigType
	sampler.network = network.sparse_reader()
	# Река собирается на главном потоке и дальше только читается: у Curve3D
	# внутри есть ленивое запекание, которого в рабочем потоке быть не должно.
	sampler.river_network = river_network
	sampler._bridge_points = _bridge_points
	sampler._bridge_radii = _bridge_radii
	sampler._bridge_scales = _bridge_scales
	sampler._bridge_widen_radii = _bridge_widen_radii
	sampler._setup_noise()
	return sampler


## Высота обочины/земли в коридоре полотна БЕЗ реки: по ней строится лента
## дороги, поэтому мост остаётся настилом, а не провалом в русло.
func _road_shoulder_height(x: float, z: float) -> float:
	if network == null:
		return 0.0
	var distance: float = network.distance_to_road(x, z)
	var along: float = network.along_road(x, z)
	var road_y: float = network.height_at_along(along)
	return _blend_height(road_y, _base_height(x, z, distance), distance, along)


## «Свой» рельеф точки без влияния полотна: региональный уровень + холмы,
## которые проявляются с расстоянием.
func _base_height(x: float, z: float, distance: float) -> float:
	var fade: float = smoothstep(
		track.hills_fade_start,
		track.hills_fade_start + track.hills_fade_length,
		distance
	)
	var base: float = CountrysideTerrain.height_at(x, z) if track.countryside_terrain else network.regional_height(x, z)
	base += _hills_at(x, z) * fade
	for patch in track.terrain_patches:
		if patch != null:
			base = patch.apply_height(x, z, base)
	return base


## Сведение «полотно ↔ рельеф»: на полотне высота ровно дорожная, вдали —
## ровно рельеф, между ними откос не круче embankment_slope_deg.
## Вынесено отдельно, чтобы сборка рельефа могла переиспользовать уже
## посчитанные along/road_y/base, а не считать их второй и третий раз.
func _blend_height(road_y: float, base: float, distance: float, along: float) -> float:
	var corridor: float = track.half_width_at(along) + track.road_shoulder
	var max_slope: float = tan(deg_to_rad(maxf(6.0, track.embankment_slope_deg)))
	var blend_width: float = clampf(
		absf(road_y - base) / maxf(max_slope, 0.05),
		track.embankment_min_width,
		track.embankment_max_width
	)
	var t: float = smoothstep(corridor, corridor + blend_width, distance)
	var height: float = base + (road_y - base) * (1.0 - t)
	var near: float = 1.0 - t
	if near > 0.001:
		# Поперечный уклон полотна (крен к обочинам).
		var lateral_norm: float = clampf(distance / maxf(corridor, 0.01), 0.0, 1.0)
		height -= track.road_camber * lateral_norm * lateral_norm * near
		# Кочки/волны полотна — те же, что в меше дороги.
		height += _surface_bumps_along(along) * near
	return height


# ------------------------------------------------------- соединения дорог

## Радиус смешения высот дорог у перекрёстка (м).
const JUNCTION_BLEND_RADIUS := 70.0
const JUNCTION_ROAD_RADIUS := 18.0


## Бугры на соединениях дорог: у Т-перекрёстка земля строится по полю
## БЛИЖАЙШЕЙ дороги, а у каждой улицы «свой» километраж и свой профиль.
## В кармане перекрёстка (между коридорами улиц) поле переключается с одной
## дороги на другую — поверхность получает ступеньку, а смежные ленты
## полотна в этом месте тянут землю в разные стороны: вырастают бугры.
##
## Лечение: рядом с другими дорогами высота поверхности считается для
## КАЖДОЙ из них (тот же _blend_height по её дистанции и километражу) и
## смешивается по гладкому весу расстояния. Внутри своего коридора вес 0 —
## полотно и обочины не трогаются; дальше поверхность плавно стягивается к
## соседним улицам, и карман перекрёстка становится седлом, а не бугром.
func _apply_junction_blend(x: float, z: float, height: float, base: float,
		distance: float, along: float) -> float:
	if network == null or not network.sparse or network.curve_count() < 2:
		return height
	if distance >= JUNCTION_BLEND_RADIUS:
		return height
	var corridor: float = track.half_width_at(along) + track.road_shoulder
	var strength: float = smoothstep(corridor, corridor + 6.0, distance)
	if strength <= 0.001:
		return height
	var blended: float = _junction_surface_height(x, z, base)
	if is_nan(blended):
		return height
	return lerpf(height, blended, strength)


## Средневзвешенная высота поверхности у всех дорог в радиусе перекрёстка.
## Берём ближайший отрезок каждой отдельной кривой, чтобы дальние сегменты
## и разная плотность точек не утягивали перекрёсток к сырому рельефу.
## Только чтение общих массивов сети: безопасно в рабочем потоке стримера.
func _junction_surface_height(x: float, z: float, base: float) -> float:
	var radius: float = JUNCTION_BLEND_RADIUS
	var key := Vector2i(floori(x / network.SPARSE_CELL), floori(z / network.SPARSE_CELL))
	var ring: int = ceili(radius / network.SPARSE_CELL)
	var per_curve := {}
	for dz in range(-ring, ring + 1):
		for dx in range(-ring, ring + 1):
			var bucket: Array = network._segments.get(key + Vector2i(dx, dz), [])
			for index_value in bucket:
				var i: int = int(index_value)
				var a: Vector3 = network.samples[i]
				var b: Vector3 = network.samples[int(network._sparse_ends[i])]
				var sx: float = b.x - a.x
				var sz: float = b.z - a.z
				var length_squared: float = sx * sx + sz * sz
				var t: float = 0.0
				if length_squared > 0.000001:
					t = clampf(((x - a.x) * sx + (z - a.z) * sz) / length_squared, 0.0, 1.0)
				var px: float = a.x + sx * t
				var pz: float = a.z + sz * t
				var dxp: float = x - px
				var dzp: float = z - pz
				var dist: float = sqrt(dxp * dxp + dzp * dzp)
				if dist >= radius:
					continue
				var c_idx: int = int(network.curve_of_sample[i])
				var prev = per_curve.get(c_idx)
				if prev == null or dist < float(prev[0]):
					var road_y: float = lerpf(a.y, b.y, t)
					var chord_along: float = lerpf(network.sample_dists[i], network.sample_dists[int(network._sparse_ends[i])], t)
					per_curve[c_idx] = [dist, road_y, chord_along]
	var acc: float = 0.0
	var wsum: float = 0.0
	for c_idx in per_curve.keys():
		var entry: Array = per_curve[c_idx]
		var dist: float = float(entry[0])
		var road_y: float = float(entry[1])
		var chord_along: float = float(entry[2])
		var h: float = _blend_height(road_y, base, dist, chord_along)
		var w: float = 1.0 - smoothstep(0.0, radius, dist)
		acc += h * w
		wsum += w
	if wsum <= 0.0001:
		return NAN
	return acc / wsum


## Есть ли рядом с точкой ИНОЯ дорога (не своя) в пределах одного шага
## диагональной сетки. Дешевая предпроверка: чтобы не проводить полный
## обход кольца радиуса JUNCTION_BLEND_RADIUS для каждого вершины полотна
## (полотно лежит на своей дороге, поэтому у него distance_to_road ~ 0 и
## внешняя ворота _apply_junction_blend его не пропускают).
func _near_other_road(x: float, z: float, own_curve: int) -> bool:
	if network == null or not network.sparse:
		return false
	var key := Vector2i(floori(x / network.SPARSE_CELL), floori(z / network.SPARSE_CELL))
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			for index_value in network._segments.get(key + Vector2i(dx, dz), []):
				var i: int = int(index_value)
				if int(network.curve_of_sample[i]) != own_curve:
					return true
	return false


## Расстояние от точки до ближайшего отрезка ИНОЙ дороги в радиусе.
## Возвращает INF, если других дорог в радиусе нет.
func _nearest_other_road_distance(x: float, z: float, own_curve: int) -> float:
	if network == null or not network.sparse:
		return INF
	var radius: float = JUNCTION_BLEND_RADIUS
	var key := Vector2i(floori(x / network.SPARSE_CELL), floori(z / network.SPARSE_CELL))
	var ring: int = ceili(radius / network.SPARSE_CELL) + 1
	var best: float = INF
	for dz in range(-ring, ring + 1):
		for dx in range(-ring, ring + 1):
			for index_value in network._segments.get(key + Vector2i(dx, dz), []):
				var i: int = int(index_value)
				if int(network.curve_of_sample[i]) == own_curve:
					continue
				var a: Vector3 = network.samples[i]
				var b: Vector3 = network.samples[int(network._sparse_ends[i])]
				var sx: float = b.x - a.x
				var sz: float = b.z - a.z
				var length_squared: float = sx * sx + sz * sz
				var t: float = 0.0
				if length_squared > 0.000001:
					t = clampf(((x - a.x) * sx + (z - a.z) * sz) / length_squared, 0.0, 1.0)
				var px: float = a.x + sx * t
				var pz: float = a.z + sz * t
				var dxp: float = x - px
				var dzp: float = z - pz
				var dist: float = sqrt(dxp * dxp + dzp * dzp)
				if dist < best:
					best = dist
	return best


## Смешение высоты ленты полотна у стыка дорог.
##
## Пересекающиеся ленты строятся отдельно, поэтому одной средней высоты в
## точке пересечения недостаточно: частичное смешение начиналось от оси
## соседней дороги и уже у её обочины почти исчезало. На широком перекрёстке
## это оставляло ступеньку между полотнами и бугор на стыке.
##
## Теперь весь коридор дороги-соседа (полотно + обочина) лежит на общей
## высоте всех ближайших дорог; плавное затухание начинается только ЗА
## кромкой коридора. Поэтому любая точка перекрытия двух лент получает один
## и тот же Y независимо от того, какой кривой принадлежит вершина.
## Базу рельефа считает только после дешевой предпроверки _near_other_road.
func _blend_lane_junction(x: float, z: float, own_curve: int, height: float) -> float:
	if network == null or not network.sparse or network.curve_count() < 2:
		return height
	if not _near_other_road(x, z, own_curve):
		return height
	var radius: float = JUNCTION_ROAD_RADIUS
	var key := Vector2i(floori(x / network.SPARSE_CELL), floori(z / network.SPARSE_CELL))
	var ring: int = ceili(radius / network.SPARSE_CELL)
	var per_curve := {}
	var other_dist: float = INF
	var other_along: float = 0.0
	for dz in range(-ring, ring + 1):
		for dx in range(-ring, ring + 1):
			for index_value in network._segments.get(key + Vector2i(dx, dz), []):
				var i: int = int(index_value)
				var a: Vector3 = network.samples[i]
				var end_index: int = int(network._sparse_ends[i])
				var b: Vector3 = network.samples[end_index]
				var sx: float = b.x - a.x
				var sz: float = b.z - a.z
				var length_squared: float = sx * sx + sz * sz
				var t: float = 0.0
				if length_squared > 0.000001:
					t = clampf(((x - a.x) * sx + (z - a.z) * sz) / length_squared, 0.0, 1.0)
				var px: float = a.x + sx * t
				var pz: float = a.z + sz * t
				var dxp: float = x - px
				var dzp: float = z - pz
				var dist: float = sqrt(dxp * dxp + dzp * dzp)
				if dist >= radius:
					continue
				var c_idx: int = int(network.curve_of_sample[i])
				var chord_along: float = lerpf(network.sample_dists[i], network.sample_dists[end_index], t)
				if c_idx != own_curve and dist < other_dist:
					other_dist = dist
					other_along = chord_along
				var prev = per_curve.get(c_idx)
				if prev == null or dist < float(prev[0]):
					per_curve[c_idx] = [dist, lerpf(a.y, b.y, t), chord_along]
	if other_dist >= radius:
		return height
	var other_corridor: float = track.half_width_at(other_along) + track.road_shoulder
	var strength: float = 1.0 - smoothstep(other_corridor, other_corridor + 6.0, other_dist)
	if strength <= 0.001:
		return height
	var acc: float = 0.0
	var wsum: float = 0.0
	for c_idx in per_curve.keys():
		var entry: Array = per_curve[c_idx]
		var dist: float = float(entry[0])
		var w: float = 1.0 - smoothstep(0.0, radius, dist)
		acc += float(entry[1]) * w
		wsum += w
	if wsum <= 0.0001:
		return height
	return lerpf(height, acc / wsum, strength)


## Опустить перекрывающиеся вершины второстепенной дороги/обочины на 2.5-3 см,
## чтобы на перекрёстках полотна не Z-файтили и обочина не резала асфальт.
func _junction_overlap_sink(x: float, z: float, own_curve: int, lat: float, own_half: float) -> float:
	if network == null or not network.sparse or network.curve_count() < 2:
		return 0.0
	if not _near_other_road(x, z, own_curve):
		return 0.0
	var key := Vector2i(floori(x / network.SPARSE_CELL), floori(z / network.SPARSE_CELL))
	var best_dist: float = INF
	var best_curve: int = -1
	var best_along: float = 0.0
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			for index_value in network._segments.get(key + Vector2i(dx, dz), []):
				var i: int = int(index_value)
				var c_idx: int = int(network.curve_of_sample[i])
				if c_idx == own_curve:
					continue
				var a: Vector3 = network.samples[i]
				var b: Vector3 = network.samples[int(network._sparse_ends[i])]
				var sx: float = b.x - a.x
				var sz: float = b.z - a.z
				var length_squared: float = sx * sx + sz * sz
				var t: float = 0.0
				if length_squared > 0.000001:
					t = clampf(((x - a.x) * sx + (z - a.z) * sz) / length_squared, 0.0, 1.0)
				var dxp: float = x - (a.x + sx * t)
				var dzp: float = z - (a.z + sz * t)
				var dist: float = sqrt(dxp * dxp + dzp * dzp)
				if dist < best_dist:
					best_dist = dist
					best_curve = c_idx
					best_along = lerpf(network.sample_dists[i], network.sample_dists[int(network._sparse_ends[i])], t)
	if best_curve < 0:
		return 0.0
	var other_half: float = track.half_width_at(best_along)
	if absf(lat) > own_half:
		if best_dist < other_half + 0.25:
			return -0.03
		return 0.0
	if best_dist < other_half - 0.15:
		if other_half > own_half + 0.05 or (absf(other_half - own_half) <= 0.05 and best_curve < own_curve):
			return -0.025
	return 0.0


# ------------------------------------------------------------- река и мосты


## Мосты из конфига трассы: мировые центры пролётов, их радиусы и параметры
## расширения русла. Считается один раз на сборку, до рельефа.
func _setup_bridges() -> void:
	_bridge_points.clear()
	_bridge_radii.clear()
	_bridge_scales.clear()
	_bridge_widen_radii.clear()
	if track == null or network == null:
		return
	for placement in track.bridges:
		if placement == null or not placement.enabled:
			continue
		var point: Vector3 = network.point_at(_bridge_distance(placement))
		_bridge_points.append(point)
		_bridge_radii.append(maxf(1.0, placement.open_radius))
		_bridge_scales.append(maxf(1.0, placement.channel_scale))
		_bridge_widen_radii.append(maxf(1.0, placement.channel_scale_radius))


## Сеть реки: то же, что дорога, но для русла. Ничего не создаёт в сцене.
func _setup_river() -> void:
	river_network = null
	_river_material = null
	if track == null or track.river == null or not track.river.enabled:
		return
	if track.river.water_curve == null:
		push_warning("RallyStage: у реки нет осевой линии (RallyRiverConfig.water_curve).")
		return
	# Прогрев кривой на главном потоке (см. _make_streaming_terrain_sampler).
	track.river.water_curve.sample_baked(0.0)
	river_network = RiverNetworkType.build(
		track.river, _bridge_points, _bridge_scales, _bridge_widen_radii
	)
	_clamp_river_water()
	_warn_bridge_clearance()


## Вода не может стоять выше земли. Реку рисуют по плану и профилю, который
## не знает про холмы: если уровень выше рельефа, землю под ним не поднять
## (русло только режет), и зеркало улетает в небо, а его кромка падает на
## землю — получаются длинные треугольные «простыни». Поэтому уровень
## опускаем до земли с запасом, сглаживаем и опускаем ещё раз. Поднять
## обратно нельзя: земля под руслом будет вырезана только в _build_terrain.
func _clamp_river_water() -> void:
	if river_network == null or network == null or track == null or track.river == null:
		return
	var samples: PackedVector3Array = river_network.samples
	if samples.size() < 3:
		return
	var depth: float = maxf(0.6, track.river.bed_depth * 0.4)
	var limits := PackedFloat32Array()
	limits.resize(samples.size())
	for i in range(samples.size()):
		var point: Vector3 = samples[i]
		limits[i] = _road_shoulder_height(point.x, point.z) - depth
		if point.y > limits[i]:
			samples[i] = Vector3(point.x, limits[i], point.z)
	# Ступеньки на воде — только пороги, случайных уступов быть не должно.
	for _pass_index in range(3):
		for i in range(1, samples.size() - 1):
			var average: float = (samples[i - 1].y + samples[i].y * 2.0 + samples[i + 1].y) * 0.25
			if average < samples[i].y:
				samples[i] = Vector3(samples[i].x, average, samples[i].z)
	river_network.samples = samples


## Мост, под которым вода подошла к настилу вплотную, — ошибка авторинга,
## а не «так получилось»: предупреждаем сразу при сборке мира. Допуск 0,5 м,
## потому что метраж моста и выборка кривой реки считаются по-разному.
func _warn_bridge_clearance() -> void:
	if river_network == null or network == null:
		return
	for placement in track.bridges:
		if placement == null or not placement.enabled:
			continue
		var center: Vector3 = network.point_at(_bridge_distance(placement))
		var info: Vector3 = river_network.channel_at(center.x, center.z)
		if info.x == INF:
			continue
		var clearance: float = center.y + placement.deck_offset - info.y
		var margin: float = maxf(1.0, placement.water_clearance - 0.5)
		if clearance < margin:
			push_warning(
				"RallyStage: мост '%s' (%d м) — вода всего %.2f м под настилом (ожидалось %.2f м)."
				% [placement.display_name, int(round(placement.distance)), clearance, placement.water_clearance]
			)


## Точка попадает в открытый пролёт моста? Только там рельеф прорезается до
## дна и под полотном: иначе насыпь дороги работала бы плотиной.
func _bridge_open_at(x: float, z: float) -> bool:
	for i in range(_bridge_points.size()):
		var dx: float = x - _bridge_points[i].x
		var dz: float = z - _bridge_points[i].z
		if dx * dx + dz * dz <= _bridge_radii[i] * _bridge_radii[i]:
			return true
	return false


## Русло в функции высоты. Порядок важен: сначала обычный откос полотна, потом
## река — поэтому вода всегда ниже земли, а берега остаются естественными.
func _apply_river(x: float, z: float, height: float, road_distance: float) -> float:
	if river_network == null or track.river == null:
		return height
	var carved: float = river_network.carve(x, z, height, track.river)
	if carved >= height:
		return height
	var keep: float = maxf(0.0, track.river.road_keep_zone)
	var corridor: float = corridor_half()
	if road_distance >= corridor + keep or _bridge_open_at(x, z):
		return carved
	# Без моста насыпь полотна держится: русло уходит под дорогу только там,
	# где стоит мост.
	var t: float = smoothstep(corridor, corridor + maxf(0.1, keep), road_distance)
	return lerpf(height, carved, t)


## Участок дороги, который нельзя закрывать водой: насыпь без моста.
func _water_blocked_at(x: float, z: float) -> bool:
	if network == null or track == null or track.river == null:
		return false
	if _bridge_open_at(x, z):
		return false
	return network.distance_to_road(x, z) < corridor_half() + track.river.road_keep_zone


## Зеркало воды и берега. Строится после рельефа: камни на берегу садятся по
## уже готовой сетке высот.
func _build_river(clip: Rect2 = Rect2()) -> void:
	if river_network == null or track.river == null or generated == null:
		return
	# В потоковом мире сетки высот целиком нет: воду строим без посадки на
	# грунт (иначе кромка «прилипала» бы к первому же загруженному чанку).
	var ground := Callable() if world_streamer != null else Callable(self, "ground_height")
	var mesh: ArrayMesh = river_network.build_water_mesh(
		track.river, Callable(self, "_water_blocked_at"), ground, clip
	)
	if mesh == null:
		return
	var water := MeshInstance3D.new()
	water.name = "River"
	water.mesh = mesh
	water.material_override = _make_river_material()
	water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# Вода в темноте не должна светиться от лунного света сильнее берегов.
	water.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	generated.add_child(water)
	if not Engine.is_editor_hint():
		_spawn_river_banks()


func _make_river_material() -> ShaderMaterial:
	if _river_material != null:
		return _river_material
	var cfg: RiverConfigType = track.river
	_river_material = ShaderMaterial.new()
	_river_material.shader = RiverWaterShader
	_river_material.set_shader_parameter("shallow_color", cfg.shallow_color)
	_river_material.set_shader_parameter("deep_color", cfg.deep_color)
	_river_material.set_shader_parameter("foam_color", cfg.foam_color)
	_river_material.set_shader_parameter("flow_speed", cfg.flow_speed)
	_river_material.set_shader_parameter("foam_amount", cfg.foam_amount)
	_river_material.set_shader_parameter("foam_width", cfg.foam_width)
	_river_material.set_shader_parameter("gloss", cfg.gloss)
	_river_material.set_shader_parameter("opacity", cfg.opacity)
	_river_material.set_shader_parameter("wave_height", cfg.wave_height)
	_river_material.set_shader_parameter("ripple_scale", cfg.ripple_scale)
	_river_material.set_shader_parameter(
		"vertex_snap", s_settings().retro_vertex_snap if s_settings().is_retro(track) else 0.0
	)
	_river_material.set_shader_parameter("resolution_y", float(s_settings().retro_resolution_height))
	_river_material.set_shader_parameter("wetness", _weather_wetness())
	_river_material.set_shader_parameter("snow_cover", _weather_snow_cover())
	return _river_material


## Мосты: модульные сцены из библиотеки на своих метрах трассы. Настил
## ставится чуть ниже гравия, поэтому полотно остаётся проезжей поверхностью,
## а сцена моста даёт парапеты, опоры и арочные пролёты.
func _spawn_bridges(clip: Rect2 = Rect2()) -> void:
	if generated == null or network == null or track == null:
		return
	for placement in track.bridges:
		if placement == null or not placement.enabled:
			continue
		var distance: float = _bridge_distance(placement)
		var center: Vector3 = network.point_at(distance)
		if clip.has_area() and not clip.grow(30.0).has_point(Vector2(center.x, center.z)):
			continue
		var direction: Vector3 = network.direction_at(distance)
		var yaw: float = atan2(-direction.z, direction.x) + deg_to_rad(placement.yaw_offset_deg)
		var spot := Vector3(center.x, center.y + placement.deck_offset, center.z)
		var node: Node3D = _place_prop(generated, placement.prop_id, spot, yaw, clip.has_area())
		if node == null:
			continue
		if not placement.display_name.is_empty():
			node.name = "Bridge_%d" % int(round(placement.distance))


## Камни и подпорные стенки по берегам. Всё — модульные сцены из библиотеки,
## поэтому берег правится в редакторе как обычный пропс.
func _spawn_river_banks() -> void:
	if river_network == null or track.river == null or generated == null:
		return
	# В потоковом мире сетки высот ещё нет: камни сажали бы «в воздух».
	if world_streamer != null:
		return
	var cfg: RiverConfigType = track.river
	var library := s_props()
	var rock: RallyProp = library.by_id(cfg.bank_rock_prop_id)
	var wall: RallyProp = library.by_id(cfg.bank_wall_prop_id)
	if rock == null and wall == null:
		return
	var container := Node3D.new()
	container.name = "RiverBanks"
	generated.add_child(container)
	var rng := RandomNumberGenerator.new()
	rng.seed = track.terrain_seed ^ 51293
	var rock_transforms: Array = []
	var rock_colors: Array = []
	var wall_transforms: Array = []
	var wall_colors: Array = []
	var samples: PackedVector3Array = river_network.samples
	var next_rock: float = 0.0
	var next_wall: float = cfg.bank_wall_margin
	var total: float = 0.0
	for i in range(1, samples.size()):
		var previous: Vector3 = samples[i - 1]
		var point: Vector3 = samples[i]
		var flat: float = Vector2(point.x - previous.x, point.z - previous.z).length()
		total += flat
		var tangent := Vector3(point.x - previous.x, 0.0, point.z - previous.z)
		if tangent.length_squared() < 0.0001:
			continue
		tangent = tangent.normalized()
		var side := Vector3(tangent.z, 0.0, -tangent.x)
		var width_scale: float = river_network.width_scales[i]
		var water_edge: float = cfg.half_width * width_scale
		while total >= next_rock:
			next_rock += maxf(1.0, cfg.bank_rock_spacing) * rng.randf_range(0.6, 1.4)
			if rock == null or rng.randf() > cfg.bank_rock_chance:
				continue
			var side_sign := -1.0 if rng.randf() < 0.5 else 1.0
			var lateral: float = water_edge + cfg.bank_rock_lateral * rng.randf_range(0.4, 1.6)
			var spot := point + side * (lateral * side_sign)
			if _water_blocked_at(spot.x, spot.z):
				continue
			var ground: float = ground_height(spot.x, spot.z)
			var rock_size: float = rng.randf_range(rock.size.x, rock.size.y) * 0.9
			rock_transforms.append(Transform3D(
				Basis(Vector3.UP, rng.randf_range(0.0, TAU)).scaled(Vector3.ONE * rock_size),
				Vector3(spot.x, ground + rock.y_offset * rock_size, spot.z)
			))
			rock_colors.append(Color(1.0, rng.randf_range(0.85, 1.0), 1.0, 1.0))
		while total >= next_wall:
			next_wall += maxf(1.0, cfg.bank_wall_spacing)
			if wall == null or cfg.bank_wall_chance <= 0.0 or rng.randf() > cfg.bank_wall_chance:
				continue
			if total < cfg.bank_wall_margin or total > river_network.total_length - cfg.bank_wall_margin:
				continue
			var side_sign := -1.0 if rng.randf() < 0.5 else 1.0
			var lateral: float = water_edge + cfg.bank_wall_lateral
			var spot := point + side * (lateral * side_sign)
			if _water_blocked_at(spot.x, spot.z):
				continue
			var ground: float = ground_height(spot.x, spot.z)
			wall_transforms.append(Transform3D(
				Basis(Vector3.UP, atan2(-tangent.z, tangent.x)),
				Vector3(spot.x, ground, spot.z)
			))
			wall_colors.append(Color(1.0, 1.0, 1.0, 1.0))
	if rock != null and not rock_transforms.is_empty():
		_dressing_multimesh(container, "RiverBankRocks", rock.id, rock_transforms, rock_colors)
	if wall != null and not wall_transforms.is_empty():
		_dressing_multimesh(container, "RiverBankWalls", wall.id, wall_transforms, wall_colors)


## Высота земли «как она нарисована» — с точностью до треугольника меша
## (треугольники разделены диагональю i10-i01). По ней садятся ассеты, разметка и
## внешняя кромка полотна, поэтому ничего не висит в воздухе и не тонет.
func ground_height(x: float, z: float) -> float:
	if _ground_grid.is_empty() or _ground_cols < 2 or _ground_rows < 2:
		if is_instance_valid(world_streamer):
			return world_streamer.terrain_height(x, z)
		return height_at(x, z)
	var fx: float = (x - _ground_origin.x) / _ground_cell
	var fz: float = (z - _ground_origin.y) / _ground_cell
	if fx < 0.0 or fz < 0.0 or fx > float(_ground_cols - 1) or fz > float(_ground_rows - 1):
		return height_at(x, z)
	var gx: int = clampi(int(floor(fx)), 0, _ground_cols - 2)
	var gz: int = clampi(int(floor(fz)), 0, _ground_rows - 2)
	var u: float = clampf(fx - float(gx), 0.0, 1.0)
	var v: float = clampf(fz - float(gz), 0.0, 1.0)
	var i00: int = gz * _ground_cols + gx
	var h00: float = _ground_grid[i00]
	var h10: float = _ground_grid[i00 + 1]
	var h01: float = _ground_grid[i00 + _ground_cols]
	var h11: float = _ground_grid[i00 + _ground_cols + 1]
	if u + v <= 1.0:
		return h00 + u * (h10 - h00) + v * (h01 - h00)
	return h11 * (u + v - 1.0) + h10 * (1.0 - v) + h01 * (1.0 - u)


## Величины меша полотна из _build_road(): дорога лежит на ROAD_MESH_LIFT
## над землёй и выходит за плечо на ROAD_EDGE_BAND. Держим их здесь, чтобы
## surface_height_at() считала ровно ту же поверхность, что нарисована.
const ROAD_MESH_LIFT := 0.035
const ROAD_EDGE_BAND := 1.5


## Высота НАРИСОВАННОЙ поверхности в точке: верх полотна там, где оно
## нарисовано, и рельеф (с кюветом) — там, где его видно. ground_height под
## дорогой намеренно отдаёт дно кювета (шаг «Кювет» в _build_terrain опускает
## сетку земли и под асфальтом), поэтому всё, что садилось по ней на полотно
## (останки сбитых болельщиков, лужи), тонуло под мешем дороги: на траве
## такое лежит видимо, на дороге — нет.
func surface_height_at(x: float, z: float) -> float:
	var ground: float = ground_height(x, z)
	if network == null or track == null:
		return ground
	var distance: float = network.distance_to_road(x, z)
	var corridor: float = track.half_width_at(network.along_road(x, z)) + track.road_shoulder
	if distance > corridor + ROAD_EDGE_BAND:
		return ground
	var road_y: float = height_at(x, z)
	if distance <= corridor:
		# Плечо и асфальт лежат поверх утопленной земли.
		return maxf(ground, road_y) + ROAD_MESH_LIFT
	# Внешняя кромка: меш полотна плавно спускается с высоты плеча на землю.
	var t: float = (distance - corridor) / ROAD_EDGE_BAND
	return maxf(ground, lerpf(road_y, ground, t)) + ROAD_MESH_LIFT


## Быстрый запрос только готовой сетки, без процедурного поиска вне неё.
func editor_cached_ground_height(x: float, z: float) -> Dictionary:
	if _ground_grid.is_empty() or _ground_cols < 2 or _ground_rows < 2:
		if is_instance_valid(world_streamer) and world_streamer.has_method("cached_tile_height"):
			return world_streamer.cached_tile_height(x, z)
		return {}
	var fx: float = (x - _ground_origin.x) / _ground_cell
	var fz: float = (z - _ground_origin.y) / _ground_cell
	if fx < 0.0 or fz < 0.0 or fx > float(_ground_cols - 1) or fz > float(_ground_rows - 1):
		return {}
	return {"height": ground_height(x, z)}


## Полуширина коридора «дорога + обочина», м.
func corridor_half() -> float:
	return track.road_half_width + track.road_shoulder


## Ширина перехода «полотно → рельеф»: за ней насыпь/выемка уже слилась
## с базовым рельефом. Нужна ограничителю склонов, чтобы он не «сглаживал»
## готовый откос и не делал из него стенку.
func _embankment_width(x: float, z: float, distance: float) -> float:
	return _embankment_width_for_delta(_road_delta(x, z, distance))


## Та же ширина по уже посчитанной разнице «высота дороги − базовый рельеф».
func _embankment_width_for_delta(delta: float) -> float:
	var max_slope: float = tan(deg_to_rad(maxf(6.0, track.embankment_slope_deg)))
	return clampf(
		absf(delta) / maxf(max_slope, 0.05),
		track.embankment_min_width,
		track.embankment_max_width
	)


## Насколько полотно выше (или ниже) «своего» рельефа в этой точке.
func _road_delta(x: float, z: float, distance: float) -> float:
	return network.height_at_along(network.along_road(x, z)) - _base_height(x, z, distance)


## Кювет вдоль кромки: насколько опустить землю в этой точке.
func _road_ditch(distance: float) -> float:
	if track.road_ditch_depth <= 0.0:
		return 0.0
	var corridor: float = track.road_half_width + track.road_shoulder
	var t: float = smoothstep(corridor + 0.5, corridor + 4.0, distance)
	return track.road_ditch_depth * (1.0 - t)


## Базовый рельеф: крупные холмы, хребты и мелкая шершавость.
func _hills_at(x: float, z: float) -> float:
	if _noise_hills == null:
		return 0.0
	# Крупные формы берём из кеша на грубой сетке, мелкую шершавость — точно:
	# у неё длина волны считанные метры, и «размывать» её нельзя.
	return _sample_hills_cache(x, z) + _noise_detail.get_noise_2d(x, z) * track.detail_height


## Только крупные формы (холмы и хребты) — без мелкой шершавости.
func _hills_low_frequency(x: float, z: float) -> float:
	if _noise_hills == null:
		return 0.0
	var value: float = _noise_hills.get_noise_2d(x, z) * track.hills_height
	if track.ridge_height > 0.0:
		var ridge: float = 1.0 - absf(_noise_ridge.get_noise_2d(x, z))
		value += (ridge - 0.5) * 2.0 * track.ridge_height
	return value


## Заполнить кеш крупных форм: холмы и хребты — низкочастотный шум, считать
## его в каждой из сотен тысяч ячеек рельефа незачем. Грубая сетка + билинейная
## интерполяция дают ту же картинку, а шума считается в разы меньше.
func _prepare_hills_cache(origin: Vector2, cell: float, cols: int, rows: int) -> void:
	_hills_cell = maxf(cell * 3.0, 6.0)
	_hills_origin = origin
	_hills_cols = maxi(3, ceili(float(cols) * cell / _hills_cell) + 3)
	_hills_rows = maxi(3, ceili(float(rows) * cell / _hills_cell) + 3)
	_hills_cache.resize(_hills_cols * _hills_rows)
	for gz in range(_hills_rows):
		var z: float = origin.y + float(gz) * _hills_cell
		for gx in range(_hills_cols):
			var x: float = origin.x + float(gx) * _hills_cell
			_hills_cache[gz * _hills_cols + gx] = _hills_low_frequency(x, z)


## Крупные формы из кеша (билинейно). Без кеша — точное значение.
func _sample_hills_cache(x: float, z: float) -> float:
	if _hills_cache.is_empty() or _hills_cols < 2 or _hills_rows < 2:
		return _hills_low_frequency(x, z)
	var fx: float = (x - _hills_origin.x) / _hills_cell
	var fz: float = (z - _hills_origin.y) / _hills_cell
	var gx: int = clampi(int(floor(fx)), 0, _hills_cols - 2)
	var gz: int = clampi(int(floor(fz)), 0, _hills_rows - 2)
	var tx: float = clampf(fx - float(gx), 0.0, 1.0)
	var tz: float = clampf(fz - float(gz), 0.0, 1.0)
	var i00: int = gz * _hills_cols + gx
	var top: float = lerpf(_hills_cache[i00], _hills_cache[i00 + 1], tx)
	var bottom: float = lerpf(_hills_cache[i00 + _hills_cols], _hills_cache[i00 + _hills_cols + 1], tx)
	return lerpf(top, bottom, tz)


const RoadProfile = preload("res://scripts/road_profile.gd")

func _surface_bumps_along(along: float) -> float:
	# Each branch has unrelated chainage; never imprint that profile on junctions.
	if track != null and track.free_roam:
		return 0.0
	var micro_scale: float = 1.0
	var section = track.section_at(along)
	if section != null:
		if section.surface_name == "Асфальт":
			micro_scale = 0.12
		elif section.surface_name == "Снег":
			micro_scale = 0.4
	var length: float = network.total_length if network != null else INF
	var texture_scale := 1.0
	var wavelength: float = track.bumps_wavelength
	if track.procedural:
		var block := floori(along / 550.0)
		var blend := smoothstep(0.0, 1.0, fposmod(along, 550.0) / 550.0)
		texture_scale = lerpf(0.6 + RoadProfile.roll(block, track.generation_seed, 42),
			0.6 + RoadProfile.roll(block + 1, track.generation_seed, 42), blend)
		wavelength *= lerpf(0.85, 1.15, clampf(texture_scale - 0.6, 0.0, 1.0))
	return RoadProfile.sample(along, track.terrain_seed, track.road_feature_height,
		track.road_feature_spacing, track.bumps_amplitude * micro_scale * texture_scale,
		track.bumps_roughness * micro_scale * texture_scale, wavelength, length)


## Нормаль поверхности по нарисованному мешу (для наклона ассетов).
func normal_at(x: float, z: float, eps: float = 1.0) -> Vector3:
	var left: float = ground_height(x - eps, z)
	var right: float = ground_height(x + eps, z)
	var back: float = ground_height(x, z - eps)
	var front: float = ground_height(x, z + eps)
	return Vector3(left - right, 2.0 * eps, back - front).normalized()


# ---------------------------------------------------------------- рельеф


## Узлы меша и коллизии земли. Создаются кодом и намеренно НЕ принадлежат
## сцене (`owner == null`): запечённый меш земли — это мегабайты base64 в
## .tscn, из-за которых сцена ЛЕС2 распухала до десятков мегабайт и медленно
## сохранялась. Геометрия всё равно пересобирается на каждом запуске.
func _ensure_terrain_parts() -> void:
	if terrain == null or not is_instance_valid(terrain):
		terrain = get_node_or_null("Terrain") as StaticBody3D
	if terrain == null:
		return
	if terrain_mesh == null or not is_instance_valid(terrain_mesh):
		terrain_mesh = terrain.get_node_or_null("TerrainMesh") as MeshInstance3D
		if terrain_mesh == null:
			var created_mesh := MeshInstance3D.new()
			created_mesh.name = "TerrainMesh"
			terrain.add_child(created_mesh)
			terrain_mesh = created_mesh
	if terrain_collider == null or not is_instance_valid(terrain_collider):
		terrain_collider = terrain.get_node_or_null("TerrainCollider") as CollisionShape3D
		if terrain_collider == null:
			var created_collider := CollisionShape3D.new()
			created_collider.name = "TerrainCollider"
			created_collider.debug_color = Color(0.0, 0.6, 0.698, 0.02)
			terrain.add_child(created_collider)
			terrain_collider = created_collider
	if terrain_mesh.owner != null:
		terrain_mesh.owner = null
	if terrain_collider.owner != null:
		terrain_collider.owner = null


func _build_terrain(light: bool = false, from_pct: float = 0.0, to_pct: float = 0.0) -> void:
	_ensure_terrain_parts()
	if terrain == null or terrain_mesh == null or terrain_collider == null:
		push_warning("RallyStage: узлы Terrain не найдены.")
		return
	terrain.remove_from_group("Road")
	terrain.add_to_group("Grass")
	terrain_collider.position = Vector3.ZERO
	terrain_collider.rotation = Vector3.ZERO
	var cell: float = maxf(1.0, track.terrain_cell)
	var cols: int = maxi(2, ceili(terrain_rect.size.x / cell) + 1)
	var rows: int = maxi(2, ceili(terrain_rect.size.y / cell) + 1)
	var origin: Vector2 = terrain_rect.position

	# 1) Сетка высот и расстояний до дороги (одна выборка на ячейку).
	#    Если сетка рельефа совпадает с сеткой поля дороги (обычно так и есть:
	#    обе строятся от terrain_rect с шагом terrain_cell), расстояние и
	#    километраж читаются прямо из узлов — без билинейной интерполяции.
	var grid_aligned: bool = network.matches_grid(origin, cell, cols, rows)
	_prepare_hills_cache(origin, cell, cols, rows)
	var heights := PackedFloat32Array()
	var distances := PackedFloat32Array()
	var deltas := PackedFloat32Array()
	heights.resize(cols * rows)
	distances.resize(cols * rows)
	deltas.resize(cols * rows)
	for gz in range(rows):
		var z: float = origin.y + float(gz) * cell
		for gx in range(cols):
			var x: float = origin.x + float(gx) * cell
			var index: int = gz * cols + gx
			var distance: float = 0.0
			var along: float = 0.0
			if grid_aligned:
				var sample: Vector2 = network.sample_grid(gx, gz)
				distance = sample.x
				along = sample.y
			else:
				distance = network.distance_to_road(x, z)
				along = network.along_road(x, z)
			distances[index] = distance
			# Все пути сборки используют один базовый рельеф: авторский профиль,
			# холмы и локальные patches. Иначе нестриминговый предпросмотр
			# игнорировал countryside_terrain и озёра из ресурса трассы.
			var road_y: float = network.height_at_along(along)
			var base: float = _base_height(x, z, distance)
			deltas[index] = road_y - base
			var height: float = _blend_height(road_y, base, distance, along)
			heights[index] = _apply_junction_blend(x, z, height, base, distance, along)
		if light and gz % 24 == 23:
			# Полоса прогресса: примерно до половины этого этапа — сетка высот.
			_report_progress(lerpf(from_pct, to_pct, 0.5 * float(gz + 1) / float(rows)), "Рельеф…")
			await get_tree().process_frame

	# «Крышки» дыры на старте и финише. Поле расстояний считает дыру
	# вокруг ЛИНИИ дороги, поэтому у оконечностей получается полукруг —
	# а лента полотна начинается прямо на оси и этого полукруга не закрывает.
	# Без обработки на старте/финише оставалась бы дырка в земле. Ячейки,
	# где ближайшая точка дороги — сам начальный/конечный отрезок, оставляем
	# как цельную землю (рельефом), и они перекрывают эти крышки.
	var cap := PackedByteArray()
	cap.resize(cols * rows)
	var start_xz: Vector2 = Vector2(start_pos.x, start_pos.z)
	var finish_xz: Vector2 = Vector2(finish_pos.x, finish_pos.z)
	for gz in range(rows):
		var z: float = origin.y + float(gz) * cell
		for gx in range(cols):
			var x: float = origin.x + float(gx) * cell
			var index: int = gz * cols + gx
			var nearest_end: float = minf(
				Vector2(x, z).distance_to(start_xz),
				Vector2(x, z).distance_to(finish_xz)
			)
			var capped: bool = distances[index] >= nearest_end - 1.0
			# Под мостом земля тоже сплошная: дно и берега видны из-под настила,
			# а не «дыра с видом в небо».
			if not capped and _bridge_open_at(x, z):
				capped = true
			cap[index] = 1 if capped else 0

	# 2) Кювет: земля у кромки опускается. Полотно всегда выше земли, поэтому
	#    «протыкания» дороги рельефом не бывает даже на косогорах.
	#    На «крышках» кювета не нужны — там дороги спереди нет.
	var ditch_reach: float = corridor_half() + 5.0
	for index in range(cols * rows):
		if distances[index] < ditch_reach and cap[index] == 0:
			heights[index] -= _road_ditch(distances[index])

	# 3) Лимит склонов: страховка от «стенок» (тесные шпильки, косогоры).
	#    Весь переход «полотно → рельеф» уже задан height_at плавным откосом,
	#    поэтому он — якорь: раньше ограничитель «размазывал» и его, утягивая
	#    землю у дороги на несколько метров вниз и делая из откоса стенку.
	heights = _limit_terrain_slopes(heights, distances, deltas, cols, rows, cell)

	# 4) Русло реки. Прорезается ПОСЛЕ ограничителя склонов — иначе он
	#    «замазывал» бы канал обратно и вода стояла бы на насыпи.
	if river_network != null and track.river != null:
		for gz in range(rows):
			var river_z: float = origin.y + float(gz) * cell
			for gx in range(cols):
				var river_index: int = gz * cols + gx
				heights[river_index] = _apply_river(
					origin.x + float(gx) * cell,
					river_z,
					heights[river_index],
					distances[river_index]
				)
	_ground_grid = heights.duplicate()
	_ground_origin = origin
	_ground_cell = cell
	_ground_cols = cols
	_ground_rows = rows

	# 4) Вершины, нормали, вершинные цвета.
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	vertices.resize(cols * rows)
	normals.resize(cols * rows)
	colors.resize(cols * rows)
	var corridor: float = track.road_half_width + track.road_shoulder
	for gz in range(rows):
		var z: float = origin.y + float(gz) * cell
		for gx in range(cols):
			var x: float = origin.x + float(gx) * cell
			var index: int = gz * cols + gx
			var h: float = heights[index]
			var h_left: float = heights[gz * cols + maxi(0, gx - 1)]
			var h_right: float = heights[gz * cols + mini(cols - 1, gx + 1)]
			var h_back: float = heights[maxi(0, gz - 1) * cols + gx]
			var h_front: float = heights[mini(rows - 1, gz + 1) * cols + gx]
			var normal := Vector3(h_left - h_right, 2.0 * cell, h_back - h_front).normalized()
			vertices[index] = Vector3(x, h, z)
			normals[index] = normal
			# Контракт шейдера: R — «не дорога» (0 = обочина), G — разрешение
			# рисовать камни на склоне, B — разброс оттенка камня.
			var road_influence: float = smoothstep(corridor * 0.85, corridor + 14.0, distances[index])
			var rock: float = smoothstep(corridor + 2.0, corridor + 10.0, distances[index])
			var grain: float = TrackConfigType.hash_noise(x * 7.3 + 11.0, z * 5.1 + 3.0)
			colors[index] = Color(road_influence, rock, grain, 1.0)
		if light and gz % 48 == 47:
			_report_progress(lerpf(from_pct, to_pct, 0.5 + 0.4 * float(gz + 1) / float(rows)), "Рельеф…")
			await get_tree().process_frame

	# 5) Индексы: строго под полотном треугольники не нужны — там лежит лента
	#    дороги (она закрывает дыру и держит коллизию). Считается по сетке
	#    расстояний, без повторных запросов к дороге. На «крышках» старта/
	#    финиша дыру не делаем — там ленты спереди нет, оставляем рельеф.
	var indices := PackedInt32Array()
	indices.resize((rows - 1) * (cols - 1) * 6)
	var index_count := 0
	var hole_distance: float = corridor * 0.92
	# Дыра в земле не может быть шире самого узкого участка ленты.
	for section in track.route_sections:
		if section != null:
			hole_distance = minf(hole_distance, (section.half_width + track.road_shoulder) * 0.92)
	for gz in range(rows - 1):
		for gx in range(cols - 1):
			var i00: int = gz * cols + gx
			var i10: int = i00 + 1
			var i01: int = i00 + cols
			var i11: int = i01 + 1
			var hole_00: bool = distances[i00] < hole_distance and cap[i00] == 0
			var hole_10: bool = distances[i10] < hole_distance and cap[i10] == 0
			var hole_01: bool = distances[i01] < hole_distance and cap[i01] == 0
			var hole_11: bool = distances[i11] < hole_distance and cap[i11] == 0
			if hole_00 and hole_10 and hole_01 and hole_11:
				continue
			indices[index_count] = i00
			indices[index_count + 1] = i10
			indices[index_count + 2] = i01
			indices[index_count + 3] = i10
			indices[index_count + 4] = i11
			indices[index_count + 5] = i01
			index_count += 6
		if light and gz % 48 == 47:
			await get_tree().process_frame
	indices.resize(index_count)

	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	terrain_mesh.mesh = mesh
	terrain_mesh.material_override = _make_ground_material()
	terrain_collider.shape = _make_terrain_collider(
		mesh, heights, cols, rows, cell, origin, distances, cap, hole_distance
	)


# ---------------------------------------------------------------- край карты


## Насколько точка (x, z) вынесена за прямоугольник, м (0 — внутри).
func _outside_distance(x: float, z: float, rect: Rect2) -> float:
	var dx: float = maxf(maxf(rect.position.x - x, x - rect.end.x), 0.0)
	var dz: float = maxf(maxf(rect.position.y - z, z - rect.end.y), 0.0)
	return sqrt(dx * dx + dz * dz)


## Высота поляны в точке: та же height_at, но земля плавно проседает к своему
## краю. Одна формула на сетку поляны и на подошву гряд — иначе между ними
## появился бы уступ.
func _world_edge_height(x: float, z: float, inner: Rect2, apron: float, drop: float) -> float:
	var sink: float = clampf(_outside_distance(x, z, inner) / maxf(apron, 1.0), 0.0, 1.0)
	return height_at(x, z) - pow(sink, 1.5) * drop - WORLD_EDGE_SINK


## Точка на контуре прямоугольника: distance — метры обхода от левого ближнего
## угла (по часовой стрелке в плоскости XZ).
func _rect_outline_point(rect: Rect2, distance: float) -> Vector2:
	var width: float = maxf(rect.size.x, 0.001)
	var height: float = maxf(rect.size.y, 0.001)
	var total: float = 2.0 * (width + height)
	var walk: float = fposmod(distance, total)
	if walk < width:
		return rect.position + Vector2(walk, 0.0)
	walk -= width
	if walk < height:
		return rect.position + Vector2(width, walk)
	walk -= height
	if walk < width:
		return rect.position + Vector2(width - walk, height)
	walk -= width
	return rect.position + Vector2(0.0, height - walk)


## Продолжение земли за границей рельефа — «поляна».
##
## Сетка рельефа конечна, и сразу за её последней строкой начиналось небо:
## на небольших трассах горизонт обрывался «обрубком». Поляна продолжает ту
## же функцию высоты (height_at), плавно проседает к своему краю и уходит в
## туман — стыка «земля/небо» больше нет. Коллизии у неё нет: машину держат
## невидимые стены на границе карты, а не край геометрии.
func _build_world_edge() -> void:
	var cfg := s_settings()
	if not cfg.world_edge_enabled or cfg.world_edge_apron <= 0.0 or generated == null:
		return
	var apron: float = cfg.world_edge_apron
	var cell: float = maxf(4.0, cfg.world_edge_apron_cell)
	var inner: Rect2 = terrain_rect
	var outer: Rect2 = inner.grow(apron)
	# Бюджет: height_at — самый дорогой вызов сборки, а дальний план не обязан
	# быть подробным. Шаг растягивается, пока полоса поляны не влезет и по
	# числу ячеек, и по числу настоящих выборок высоты.
	const MAX_CELLS := 128
	const MAX_HEIGHT_SAMPLES := 4096.0
	var band_area: float = maxf(0.0, outer.get_area() - inner.get_area())
	for _attempt in range(4):
		var wanted: float = band_area / maxf(cell * cell, 1.0)
		var too_wide: bool = maxf(outer.size.x, outer.size.y) / cell > float(MAX_CELLS)
		if not too_wide and wanted <= MAX_HEIGHT_SAMPLES:
			break
		if too_wide:
			cell = maxf(outer.size.x, outer.size.y) / float(MAX_CELLS)
		else:
			cell *= sqrt(wanted / MAX_HEIGHT_SAMPLES)
	var cols: int = maxi(2, ceili(outer.size.x / cell) + 1)
	var rows: int = maxi(2, ceili(outer.size.y / cell) + 1)
	var origin: Vector2 = outer.position
	var total: int = cols * rows
	var heights := PackedFloat32Array()
	heights.resize(total)
	var needed := PackedByteArray()
	needed.resize(total)
	# Внутри прямоугольника уже лежит рельеф: там поляна не нужна и не
	# считается. Вершины «на границе» нужны — по ним стык и держится.
	var inside := PackedByteArray()
	inside.resize(total)
	for gz in range(rows):
		var z: float = origin.y + float(gz) * cell
		for gx in range(cols):
			var x: float = origin.x + float(gx) * cell
			inside[gz * cols + gx] = 1 if inner.has_point(Vector2(x, z)) else 0
	var quads := PackedByteArray()
	quads.resize((rows - 1) * (cols - 1))
	for gz in range(rows - 1):
		for gx in range(cols - 1):
			var i00: int = gz * cols + gx
			var i10: int = i00 + 1
			var i01: int = i00 + cols
			var i11: int = i01 + 1
			var skip: bool = inside[i00] == 1 and inside[i10] == 1 \
				and inside[i01] == 1 and inside[i11] == 1
			quads[gz * (cols - 1) + gx] = 0 if skip else 1
			if not skip:
				needed[i00] = 1
				needed[i10] = 1
				needed[i01] = 1
				needed[i11] = 1
	# Высоты — только там, где поляна реально видна.
	var drop: float = cfg.world_edge_apron_drop
	for gz in range(rows):
		var z: float = origin.y + float(gz) * cell
		for gx in range(cols):
			var index: int = gz * cols + gx
			if needed[index] == 0:
				continue
			var x: float = origin.x + float(gx) * cell
			heights[index] = _world_edge_height(x, z, inner, apron, drop)
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	vertices.resize(total)
	normals.resize(total)
	colors.resize(total)
	for gz in range(rows):
		var z: float = origin.y + float(gz) * cell
		for gx in range(cols):
			var index: int = gz * cols + gx
			var x: float = origin.x + float(gx) * cell
			var h: float = heights[index]
			# Сосед внутри рельефа не считается (needed = 0) — подставляем свою
			# высоту, иначе нормаль на кромке поляны «клюнет» нулём.
			var left_index: int = gz * cols + maxi(0, gx - 1)
			var right_index: int = gz * cols + mini(cols - 1, gx + 1)
			var back_index: int = maxi(0, gz - 1) * cols + gx
			var front_index: int = mini(rows - 1, gz + 1) * cols + gx
			var h_left: float = heights[left_index] if needed[left_index] == 1 else h
			var h_right: float = heights[right_index] if needed[right_index] == 1 else h
			var h_back: float = heights[back_index] if needed[back_index] == 1 else h
			var h_front: float = heights[front_index] if needed[front_index] == 1 else h
			vertices[index] = Vector3(x, h, z)
			normals[index] = Vector3(h_left - h_right, 2.0 * cell, h_back - h_front).normalized()
			# Контракт шейдера земли: R — «это не обочина», G — камни,
			# B — разброс оттенка. У поляны всегда 1: дороги здесь нет.
			colors[index] = Color(1.0, 1.0, TrackConfigType.hash_noise(x * 3.1 + 7.0, z * 2.7 + 1.0), 1.0)
	for gz in range(rows - 1):
		for gx in range(cols - 1):
			if quads[gz * (cols - 1) + gx] == 0:
				continue
			var i00: int = gz * cols + gx
			var i10: int = i00 + 1
			var i01: int = i00 + cols
			var i11: int = i01 + 1
			indices.append(i00)
			indices.append(i10)
			indices.append(i01)
			indices.append(i10)
			indices.append(i11)
			indices.append(i01)
	if indices.is_empty():
		return
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var node := MeshInstance3D.new()
	node.name = "WorldEdgeApron"
	node.mesh = mesh
	node.material_override = _make_ground_material()
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.visibility_range_end = 4000.0
	generated.add_child(node)
	if cfg.world_edge_ridges:
		_build_world_ridges(inner, outer, apron)


## Дальние гряды на кромке поляны: силуэт гор вместо пустого неба за краем.
##
## Раньше это была одна лента `unshaded` с ровной кромкой: свет её не касался,
## поэтому в ночи она оставалась светлой и читалась плоской картонкой на фоне
## тёмного неба. Теперь гряды — обычная освещённая геометрия с нормалями к
## центру карты, силуэт рваный (две октавы шума плюс отдельная «пила» по
## высоте и по выносу), а поясов два: ближний темнее и ниже, дальний выше и
## светлее — он выглядывает из-за ближнего. Воздушная перспектива даёт глубину,
## а не одну ленту.
##
## Занавес идёт по КОНТУРУ поляны, поэтому между землёй и горами нет пустоты
## ни с одной точки обзора. Коллизии нет: задача гряд — закрыть горизонт.
func _build_world_ridges(inner: Rect2, outer: Rect2, apron: float) -> void:
	var cfg := s_settings()
	var segments: int = maxi(12, cfg.world_edge_ridge_segments)
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.roughness = 1.0
	material.metallic = 0.0
	material.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.disable_fog = false
	material.albedo_color = cfg.world_edge_ridge_color
	_world_edge_material = material
	_update_world_edge_tint(_effective_fog_color())
	var centre: Vector2 = inner.get_center()
	# Пояс: отступ от края поляны, множитель высоты, яркость, имя. Дальний
	# пояс выше и светлее — он выглядывает из-за ближнего, и горизонт
	# получает два плана вместо одной ленты.
	var belts: Array = [
		[maxf(2.0, cfg.world_edge_apron_cell * 0.75), 1.0, 0.82, "Near"],
		[maxf(8.0, cfg.world_edge_apron_cell * 2.2), 1.6, 1.06, "Far"],
	]
	for belt in belts:
		var ring: Rect2 = outer.grow(-float(belt[0]))
		var mesh := _make_world_ridge_mesh(
			ring,
			centre,
			inner,
			apron,
			float(belt[1]),
			float(belt[2]),
			maxi(12, int(float(segments) * (1.0 if String(belt[3]) == "Near" else 0.7)))
		)
		if mesh == null:
			continue
		var node := MeshInstance3D.new()
		node.name = "WorldEdgeRidges%s" % String(belt[3])
		node.mesh = mesh
		node.material_override = material
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.visibility_range_end = 6000.0
		generated.add_child(node)


## Меш одного пояса гряд: подошва — плечо — кромка.
##
## Три ряда на станцию дают настоящий профиль склона (низ, полка, пик), а не
## вертикальный забор: на освещённой геометрии видно, где свет, а где тень.
## Нормали смотрят внутрь карты и чуть вверх — к наблюдателю, поэтому горы
## читаются объёмом даже на плоском фоне.
func _make_world_ridge_mesh(
	ring: Rect2,
	centre: Vector2,
	inner: Rect2,
	apron: float,
	height_scale: float,
	brightness: float,
	segments: int
) -> ArrayMesh:
	var total: float = 2.0 * (ring.size.x + ring.size.y)
	if total <= 1.0 or segments < 3:
		return null
	var cfg := s_settings()
	var noise := FastNoiseLite.new()
	noise.seed = track.terrain_seed + 611
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.03
	noise.fractal_octaves = 3
	var saw := FastNoiseLite.new()
	saw.seed = track.terrain_seed + 1511
	saw.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	saw.frequency = 0.11
	saw.fractal_octaves = 1
	var foot_depth: float = maxf(6.0, cfg.world_edge_ridge_foot)
	var step: float = total / float(segments)
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colours := PackedColorArray()
	var indices := PackedInt32Array()
	for i in range(segments + 1):
		var along: float = float(i) * step
		var point: Vector2 = _rect_outline_point(ring, along)
		var ground: float = _world_edge_height(point.x, point.y, inner, apron, cfg.world_edge_apron_drop)
		# Две октавы задают крупный рельеф пояса, «пила» — рваные пики.
		var profile: float = clampf(noise.get_noise_1d(along) * 0.5 + 0.5, 0.0, 1.0)
		var jag: float = clampf(saw.get_noise_1d(along) * 0.5 + 0.5, 0.0, 1.0)
		var top_h: float = cfg.world_edge_ridge_height * height_scale
		top_h *= 0.28 + 0.62 * profile + 0.30 * jag
		var inward := (centre - point)
		if inward.length() < 0.001:
			inward = Vector2.UP
		inward = inward.normalized()
		# Кромка гуляет по выносу: линия гор не «начерчена по линейке».
		var lean: float = (jag - 0.5) * cfg.world_edge_apron_cell * 1.6
		var shoulder: Vector2 = point - inward * lean * 0.35
		var crest: Vector2 = point + inward * lean
		var normal := Vector3(inward.x, 0.35, inward.y).normalized()
		var shade: float = brightness * (0.94 + 0.12 * jag)
		vertices.append(Vector3(point.x, ground - foot_depth, point.y))
		vertices.append(Vector3(shoulder.x, ground + top_h * 0.42, shoulder.y))
		vertices.append(Vector3(crest.x, ground + top_h, crest.y))
		normals.append(normal)
		normals.append(normal)
		normals.append(normal)
		# Вершинный цвет — только яркость: цвет задаёт материал, и его
		# подкрашивает погода (см. _update_world_edge_tint).
		colours.append(Color(0.66, 0.66, 0.66, 1.0) * shade)
		colours.append(Color(0.88, 0.88, 0.88, 1.0) * shade)
		colours.append(Color(1.02, 1.02, 1.02, 1.0) * shade)
	for i in range(segments):
		var first: int = i * 3
		var bottom_a: int = first
		var shoulder_a: int = first + 1
		var crest_a: int = first + 2
		var bottom_b: int = first + 3
		var shoulder_b: int = first + 4
		var crest_b: int = first + 5
		indices.append(bottom_a)
		indices.append(shoulder_a)
		indices.append(bottom_b)
		indices.append(shoulder_a)
		indices.append(shoulder_b)
		indices.append(bottom_b)
		indices.append(shoulder_a)
		indices.append(crest_a)
		indices.append(shoulder_b)
		indices.append(crest_a)
		indices.append(crest_b)
		indices.append(shoulder_b)
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colours
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


## Цвет дальних гряд под погоду: туман и ночь гасят их вместе с остальным
## миром. Без этой подкраски гряды остались бы «наклейкой» из другого дня.
func _update_world_edge_tint(fog_color: Color) -> void:
	if _world_edge_material == null:
		return
	_world_edge_material.albedo_color = s_settings().world_edge_ridge_color.lerp(fog_color, 0.62)


## Невидимые стены по краю карты: машина не уезжает в пустоту.
##
## Стены стоят чуть внутри рельефа (world_bounds_inset), поэтому под ними
## всегда есть земля, а поляна за краем продолжает горизонт. Слой 1 — тот же,
## что у земли: колёса и кузов его видят, декор и триггеры — нет.
func _build_world_bounds() -> void:
	_world_bounds_rect = Rect2()
	var cfg := s_settings()
	if not cfg.world_bounds_walls or generated == null:
		return
	if terrain_rect.size.x < 8.0 or terrain_rect.size.y < 8.0:
		return
	var inset: float = clampf(
		cfg.world_bounds_inset,
		0.0,
		minf(terrain_rect.size.x, terrain_rect.size.y) * 0.45
	)
	var rect: Rect2 = terrain_rect.grow(-inset)
	_world_bounds_rect = rect
	var span: Vector2 = _terrain_height_span()
	var thickness: float = maxf(1.0, cfg.world_bounds_thickness)
	var height: float = span.y - span.x + cfg.world_bounds_height * 2.0
	var center_y: float = (span.x + span.y) * 0.5
	var center: Vector2 = rect.get_center()
	var root := Node3D.new()
	root.name = "WorldBounds"
	generated.add_child(root)
	var body := StaticBody3D.new()
	body.name = "Walls"
	body.collision_layer = 1
	body.collision_mask = 0
	root.add_child(body)
	var walls: Array[Vector3] = [
		# центр и размер коробки: левая, правая, ближняя, дальняя стены.
		Vector3(rect.position.x - thickness * 0.5, center_y, center.y),
		Vector3(rect.end.x + thickness * 0.5, center_y, center.y),
		Vector3(center.x, center_y, rect.position.y - thickness * 0.5),
		Vector3(center.x, center_y, rect.end.y + thickness * 0.5),
	]
	var sizes: Array[Vector3] = [
		Vector3(thickness, height, rect.size.y + thickness * 2.0),
		Vector3(thickness, height, rect.size.y + thickness * 2.0),
		Vector3(rect.size.x + thickness * 2.0, height, thickness),
		Vector3(rect.size.x + thickness * 2.0, height, thickness),
	]
	for i in range(walls.size()):
		var shape := BoxShape3D.new()
		shape.size = sizes[i]
		var collider := CollisionShape3D.new()
		collider.name = "Wall%d" % i
		collider.shape = shape
		collider.position = walls[i]
		body.add_child(collider)
	# Стена невидима, но её место видно: по той же линии стоит вал.
	_build_world_barrier(rect)


## Видимый вал на линии стен: земляной банк со скальной бровкой.
##
## Невидимая стена «посреди поля» читается как баг: машина встаёт, и непонятно
## почему. Вал стоит ровно на линии коллизии — внутренняя подошва на границе
## прямоугольника, — поэтому кузов упирается вплотную к склону, и удар выглядит
## ударом о банк. Контур строится тем же `rect`, что и коробки стен: разъехаться
## они не могут.
##
## Геометрия — не забор из двух плоскостей, а профиль: шесть точек поперёк
## (подошва → крутая бровка → полка → кромка → длинный внешний скат →
## подошва) с шагом `world_bounds_barrier_cell` вдоль границы. Чем мельче
## шаг, тем ближе вал к обычному рельефу: у земли включено плоское
## затенение по производным, и на крупных треугольниках вал читался
## «картонкой». Высота и вынос кромки гуляют шумом, поэтому линия границы не
## выглядит начерченной по линейке.
##
## Материал — земляной, как у поляны: вал ловит тот же свет и туман, а
## вершинный цвет держит контракт шейдера земли (R — «это не обочина»,
## G — камни, B — разброс оттенка).
func _build_world_barrier(rect: Rect2) -> void:
	var cfg := s_settings()
	if not cfg.world_bounds_barrier or generated == null:
		return
	var height: float = cfg.world_bounds_barrier_height
	if height <= 0.5 or rect.size.x <= 4.0 or rect.size.y <= 4.0:
		return
	var width: float = maxf(4.0, cfg.world_bounds_barrier_width)
	var cell: float = clampf(cfg.world_bounds_barrier_cell, 1.5, 40.0)
	var noise := FastNoiseLite.new()
	noise.seed = track.terrain_seed + 907
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.012
	noise.fractal_octaves = 3
	var jag_noise := FastNoiseLite.new()
	jag_noise.seed = track.terrain_seed + 1907
	jag_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	jag_noise.frequency = 0.07
	jag_noise.fractal_octaves = 1
	# Профиль поперёк вала: доля ширины и доля высоты. Крутая бровка у
	# подошвы — то, во что упирается машина, дальше полка и длинный скат.
	var cross_u := PackedFloat32Array([0.0, 0.07, 0.22, 0.45, 0.74, 1.0])
	var cross_h := PackedFloat32Array([-0.02, 0.62, 0.97, 1.0, 0.52, -0.02])
	var cross_row: int = cross_u.size()
	var corners: Array[Vector2] = [
		Vector2(rect.position.x, rect.position.y),
		Vector2(rect.end.x, rect.position.y),
		Vector2(rect.end.x, rect.end.y),
		Vector2(rect.position.x, rect.end.y),
	]
	var centre: Vector2 = rect.get_center()
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colours := PackedColorArray()
	var indices := PackedInt32Array()
	var walked: float = 0.0
	for side in range(4):
		var a: Vector2 = corners[side]
		var b: Vector2 = corners[(side + 1) % 4]
		var edge: Vector2 = b - a
		var length: float = edge.length()
		if length < 0.5:
			continue
		var forward: Vector2 = edge / length
		# Нормаль стороны, направленная НАРУЖУ от центра карты.
		var outward := Vector2(forward.y, -forward.x)
		if (a + edge * 0.5 + outward).distance_to(centre) < (a + edge * 0.5).distance_to(centre):
			outward = -outward
		var steps: int = clampi(int(ceil(length / cell)), 2, 512)
		var first: int = vertices.size()
		for row in range(cross_row):
			for step in range(steps + 1):
				var along: float = walked + length * (float(step) / float(steps))
				var foot: Vector2 = a + forward * (length * (float(step) / float(steps)))
				var breadth: float = clampf(noise.get_noise_1d(along) * 0.5 + 0.5, 0.0, 1.0)
				var jag: float = clampf(jag_noise.get_noise_1d(along) * 0.5 + 0.5, 0.0, 1.0)
				var crest_height: float = height * (0.45 + 0.75 * breadth + 0.20 * jag)
				var u: float = cross_u[row]
				var offset: Vector2 = outward * (width * u)
				var point: Vector2 = foot + offset
				var ground: float = height_at(point.x, point.y)
				var y: float = ground + crest_height * cross_h[row] - WORLD_EDGE_SINK
				vertices.append(Vector3(point.x, y, point.y))
				# Вершинный цвет: R — не обочина, G — камни (больше к бровке
				# и кромке), B — разброс оттенка.
				var hue: float = TrackConfigType.hash_noise(point.x * 1.7 + 11.0, point.y * 2.1 + 5.0)
				var rock: float = clampf(cross_h[row] * 0.85 + (jag - 0.5) * 0.25, 0.0, 1.0)
				colours.append(Color(1.0, rock, hue, 1.0))
		# Нормали — по сетке: сосед вдоль границы и сосед по профилю.
		for row in range(cross_row):
			for step in range(steps + 1):
				var index: int = first + row * (steps + 1) + step
				var step_lo: int = maxi(0, step - 1)
				var step_hi: int = mini(steps, step + 1)
				var row_lo: int = maxi(0, row - 1)
				var row_hi: int = mini(cross_row - 1, row + 1)
				var along_a: Vector3 = vertices[first + row * (steps + 1) + step_lo]
				var along_b: Vector3 = vertices[first + row * (steps + 1) + step_hi]
				var cross_a: Vector3 = vertices[first + row_lo * (steps + 1) + step]
				var cross_b: Vector3 = vertices[first + row_hi * (steps + 1) + step]
				var normal: Vector3 = (along_b - along_a).cross(cross_b - cross_a)
				if normal.length() < 0.0001:
					normal = Vector3(0.0, 1.0, 0.0)
				normal = normal.normalized()
				if normal.dot(Vector3.UP) < 0.0:
					normal = -normal
				normals.append(normal)
		for row in range(cross_row - 1):
			for step in range(steps):
				var i00: int = first + row * (steps + 1) + step
				var i10: int = i00 + 1
				var i01: int = i00 + (steps + 1)
				var i11: int = i01 + 1
				indices.append(i00)
				indices.append(i10)
				indices.append(i01)
				indices.append(i10)
				indices.append(i11)
				indices.append(i01)
				# Обратный обход: материал земли не отключает отсечение задних
				# граней, а сторона вала при таком порядке строк может оказаться
				# «изнанкой». Дублирование дешевле, чем невидимый вал.
				indices.append(i00)
				indices.append(i01)
				indices.append(i10)
				indices.append(i10)
				indices.append(i01)
				indices.append(i11)
		walked += length
	if indices.is_empty() or vertices.is_empty():
		return
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colours
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var node := MeshInstance3D.new()
	node.name = "WorldBoundsBarrier"
	node.mesh = mesh
	node.material_override = _make_ground_material()
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.visibility_range_end = 4000.0
	generated.add_child(node)


## Сплошной травяной ковёр на всей карте.
##
## Пропсы травы растут полосой вдоль полотна, поэтому в глубине карты склоны
## оставались голыми — «поля из полигонов». Ковёр ставит кустики по всей
## площади рельефа (кроме полотна, обочин и воды) и передаёт в шейдер ветер,
## погоду и колею от машины. Сама сборка — в GrassField, здесь только выбор
## места и запреты.
func _build_grass_field() -> void:
	_grass_field = null
	var cfg := s_settings()
	if not cfg.grass_field_enabled or generated == null:
		return
	var field := GrassField.new()
	field.name = "GrassField"
	generated.add_child(field)
	# Слабые машины получают половину кустиков: поле остаётся, кадр дешевле.
	var budget: int = cfg.grass_field_max_instances
	if GameSettings.is_low_power_runtime():
		budget = maxi(4000, int(float(budget) * 0.5))
	if not field.setup(cfg, budget, Callable(self, "ground_height"), Callable(self, "_grass_field_at")):
		push_warning("GrassField: поле не подготовлено (плотность %.2f, бюджет %d)" % [
			cfg.grass_field_density, budget
		])
		field.queue_free()
		return
	_grass_field = field
	_apply_grass_weather()
	# Ковёр едет за машиной чанками: на старте собираем круг вокруг спавна
	# целиком, иначе перед капотом «лысина» до первого кадра.
	await field.prime(_grass_center())
	# Счётчики в консоль: «трава не видна» иначе не отличить от «трава не
	# собрана», а в песочнице рендера нет — остаётся лог.
	print("GrassField: %d кустиков, %d чанков, шаг %.2f м, радиус %.0f м" % [
		field.instance_count, field.chunk_count, field.step_size, field.draw_distance
	])


## Точка, вокруг которой собирается трава: машина, а до её появления — старт
## трассы (там же стоит камера на экране загрузки).
func _grass_center() -> Vector3:
	if car != null:
		return car.global_position
	if network != null:
		return network.point_at(s_spawn().car_spawn_distance)
	return Vector3.ZERO


## Плотность травы в точке: x — доля от заданной плотности (0 — травы нет),
## y — «дальность» 0..1: у полотна поле гуще и мельче, к краю полосы — реже и
## крупнее. За краем полосы трава есть: голых холмов на карте быть не должно.
func _grass_field_at(x: float, z: float) -> Vector2:
	var cfg := s_settings()
	if _lake_blocks(x, z):
		return Vector2.ZERO
	# Русло реки: под водой трава не нужна (и не должна торчать из откоса).
	if river_network != null and river_network.blocks(x, z, 1.0):
		return Vector2.ZERO
	if network == null:
		return Vector2.ONE
	var clearance: float = corridor_half() + maxf(0.0, cfg.grass_field_road_margin)
	var band: float = maxf(clearance + 4.0, cfg.grass_field_band)
	var distance: float = network.distance_to_road(x, z)
	# Полотно, обочина и кювет остаются чистыми.
	if distance < clearance:
		return Vector2.ZERO
	var far: float = clampf((distance - clearance) / maxf(band - clearance, 1.0), 0.0, 1.0)
	var weight: float = lerpf(1.0, clampf(cfg.grass_field_far_density, 0.0, 1.0), far * far)
	return Vector2(weight, far)


## Плотная лесополоса по краю карты: несколько рядов деревьев вдоль вала.
##
## Вал останавливает машину, но за ним читалась пустая поляна — дальние гряды
## далеко, а между валом и небом голый рельеф. Полоса из елей, сосен и берёз
## ставит вдоль границы стену леса: край карты перестаёт быть краем
## декораций. Деревья берутся из библиотеки пропсов и пекутся тем же
## `_bake_prop_mesh`, что и обстановка, — своих мешей у полосы нет.
func _build_world_edge_forest() -> void:
	_edge_forest = null
	var cfg := s_settings()
	if not cfg.world_edge_forest or generated == null:
		return
	var rect: Rect2 = _world_bounds_rect
	if rect.size.x < 16.0 or rect.size.y < 16.0:
		# Вал не построен (или карта крошечная) — полосе не вдоль чего расти.
		push_warning("EdgeForest: нет прямоугольника края карты — лесополоса не поставлена")
		return
	var library := s_props()
	if library == null:
		push_warning("EdgeForest: нет библиотеки пропсов — лесополоса не поставлена")
		return
	var kinds: Array[RallyProp] = []
	var meshes: Array = []
	for id in cfg.world_edge_forest_ids:
		var prop: RallyProp = library.by_id(id)
		if prop == null or kinds.has(prop):
			continue
		var baked: Mesh = _bake_prop_mesh(prop)
		if baked == null:
			continue
		kinds.append(prop)
		meshes.append(baked)
	if kinds.is_empty():
		push_warning("EdgeForest: ни один пропс полосы не испёкся — лесополоса не поставлена")
		return
	var rows: int = clampi(cfg.world_edge_forest_rows, 1, 8)
	var spacing: float = maxf(2.0, cfg.world_edge_forest_spacing)
	var depth: float = maxf(0.0, cfg.world_edge_forest_depth)
	var inset: float = clampf(cfg.world_edge_forest_inset, 0.0, maxf(0.0, minf(rect.size.x, rect.size.y) * 0.4))
	var size_range: Vector2 = Vector2(
		maxf(0.2, minf(cfg.world_edge_forest_size.x, cfg.world_edge_forest_size.y)),
		maxf(0.2, maxf(cfg.world_edge_forest_size.x, cfg.world_edge_forest_size.y))
	)
	var shade_range: Vector2 = Vector2(
		clampf(minf(cfg.world_edge_forest_shade.x, cfg.world_edge_forest_shade.y), 0.1, 1.6),
		clampf(maxf(cfg.world_edge_forest_shade.x, cfg.world_edge_forest_shade.y), 0.1, 1.6)
	)
	var budget: int = maxi(50, cfg.world_edge_forest_max)
	# Ячейка -> индексы вида + трансформ + цвет. Ключ кодирует вид, сторону и
	# отрезок границы: по нему строится отдельный MultiMesh, поэтому дальняя
	# сторона карты отсекается целиком.
	var buckets: Dictionary = {}
	var instances: int = 0
	var corners: Array[Vector2] = [
		Vector2(rect.position.x, rect.position.y),
		Vector2(rect.end.x, rect.position.y),
		Vector2(rect.end.x, rect.end.y),
		Vector2(rect.position.x, rect.end.y),
	]
	var row_step: float = (depth / float(maxi(rows - 1, 1))) if rows > 1 else 0.0
	for side in range(4):
		var a: Vector2 = corners[side]
		var b: Vector2 = corners[(side + 1) % 4]
		var edge: Vector2 = b - a
		var length: float = edge.length()
		if length < spacing:
			continue
		var forward: Vector2 = edge / length
		# Внутрь карты — к её центру: полоса стоит на рельефе, а не на валу.
		var inward: Vector2 = Vector2(-forward.y, forward.x)
		if (a + edge * 0.5 + inward).distance_to(rect.get_center()) > (a + edge * 0.5).distance_to(rect.get_center()):
			inward = -inward
		var steps: int = maxi(1, int(floor(length / spacing)))
		for row in range(rows):
			var offset: float = inset + row_step * float(row)
			for step_index in range(steps + 1):
				if instances >= budget:
					break
				var along: float = length * (float(step_index) / float(steps))
				# Ряды не совпадают по шагу: иначе полоса читается сеткой.
				var jitter_along: float = (TrackConfigType.hash_noise(along * 0.37 + offset, float(side) * 7.0) - 0.5) * spacing * 0.9
				var jitter_in: float = (TrackConfigType.hash_noise(along * 0.71, float(row) * 13.0 + float(side)) - 0.5) * spacing * 0.6
				var point: Vector2 = a + forward * (along + jitter_along) + inward * (offset + jitter_in)
				var roll: float = TrackConfigType.hash_noise(point.x * 1.7 + 3.0, point.y * 2.3 + 9.0)
				# Прорехи: сплошная стена из одинаковых деревьев — забор.
				if roll < 0.12:
					continue
				if not rect.grow(-0.5).has_point(point):
					continue
				if _lake_blocks(point.x, point.y):
					continue
				# Полотно у самого края карты: деревья не растут на асфальте.
				if network != null and network.distance_to_road(point.x, point.y) < corridor_half() + 3.0:
					continue
				var ground: float = ground_height(point.x, point.y)
				var dx: float = height_at(point.x + 0.7, point.y) - height_at(point.x - 0.7, point.y)
				var dz: float = height_at(point.x, point.y + 0.7) - height_at(point.x, point.y - 0.7)
				if rad_to_deg(atan(Vector2(dx, dz).length())) > 40.0:
					continue
				var pick: int = clampi(int(roll * 13.7 * float(kinds.size())) % kinds.size(), 0, kinds.size() - 1)
				var tree_scale: float = lerpf(size_range.x, size_range.y, TrackConfigType.hash_noise(point.x * 3.1, point.y * 1.9))
				var yaw: float = TrackConfigType.hash_noise(point.x * 5.3 + 1.0, point.y * 4.7) * TAU
				var shade: float = lerpf(shade_range.x, shade_range.y, TrackConfigType.hash_noise(point.x * 0.9 + 7.0, point.y * 1.3))
				var tree_basis := Basis(Vector3.UP, yaw) * Basis.from_scale(Vector3(tree_scale, tree_scale, tree_scale))
				# Дерево сажается в землю: подошва ствола не висит над склоном.
				var segment: int = int(float(step_index) / float(steps) * 4.0)
				var key: int = (side * 8 + segment) * maxi(kinds.size(), 1) + pick
				# Dictionary в Godot 4 не бывает null: у .get() обязано быть
				# значение по умолчанию, иначе «assign Nil to Dictionary».
				var bucket: Dictionary = buckets.get(key, {})
				if bucket.is_empty():
					bucket = {"kind": pick, "xform": [], "color": []}
					buckets[key] = bucket
				var tree_xforms: Array = bucket["xform"]
				var tree_colors: Array = bucket["color"]
				tree_xforms.append(Transform3D(tree_basis, Vector3(point.x, ground - 0.15 * tree_scale, point.y)))
				tree_colors.append(Color(shade, shade, shade, 1.0))
				instances += 1
	if buckets.is_empty():
		push_warning("EdgeForest: ряды полосы не дали ни одного дерева")
		return
	var root := Node3D.new()
	root.name = "EdgeForest"
	generated.add_child(root)
	_edge_forest = root
	for key in buckets:
		var bucket: Dictionary = buckets[key]
		var pick: int = int(bucket["kind"])
		var xforms: Array = bucket["xform"]
		var colors: Array = bucket["color"]
		var count: int = xforms.size()
		if count <= 0:
			continue
		var centre := Vector3.ZERO
		for i in range(count):
			var placed: Transform3D = xforms[i]
			centre += placed.origin
		centre /= float(count)
		var multimesh := MultiMesh.new()
		multimesh.transform_format = MultiMesh.TRANSFORM_3D
		multimesh.use_colors = true
		multimesh.mesh = meshes[pick]
		multimesh.instance_count = count
		for i in range(count):
			var xform: Transform3D = xforms[i]
			xform.origin -= centre
			multimesh.set_instance_transform(i, xform)
			var tint: Color = colors[i]
			multimesh.set_instance_color(i, tint)
		var instance := MultiMeshInstance3D.new()
		instance.name = "Belt_%d" % int(key)
		instance.position = centre
		instance.multimesh = multimesh
		instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cfg.world_edge_forest_shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		instance.visibility_range_end = maxf(60.0, cfg.world_edge_forest_range)
		instance.visibility_range_end_margin = 40.0
		instance.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
		root.add_child(instance)
	# Печёные меши полосы больше не нужны: обстановка испечёт свои.
	_prop_mesh_cache.clear()
	# Тот же счётчик в консоль, что и у травы: «пусто» иначе не отличить от
	# «не собралось».
	print("EdgeForest: %d деревьев в %d MultiMesh" % [instances, buckets.size()])


## Ветер, влага, снег и цвет солнца — в шейдер травяного ковра.
func _apply_grass_weather() -> void:
	if _grass_field != null:
		var wind: float = weather.wind_speed if weather != null else 0.0
		var wind_deg: float = weather.wind_direction_deg if weather != null else 55.0
		var sun_color := Color(1.0, 0.93, 0.72, 1.0)
		if sun_light != null:
			sun_color = sun_light.light_color
		_grass_field.apply_weather(wind, wind_deg, _weather_wetness(), _weather_snow_cover(), sun_color)
	_apply_prop_grass_weather()


## То же для пропсов grass2/grass3 — чтобы ковёр и ближняя трава качались синхронно.
func _apply_prop_grass_weather() -> void:
	if generated == null:
		return
	var scenery_root := generated.get_node_or_null("Scenery") as Node3D
	if scenery_root == null:
		return
	var wind: float = weather.wind_speed if weather != null else 0.0
	var wind_deg: float = weather.wind_direction_deg if weather != null else 55.0
	var speed: float = clampf(0.9 + wind * 0.14, 0.2, 6.0)
	var strength: float = clampf(0.35 + wind * 0.07, 0.05, 2.0)
	var gust: float = clampf(0.25 + wind * 0.028, 0.0, 1.0)
	var rad: float = deg_to_rad(wind_deg)
	var dir := Vector2(cos(rad), sin(rad))
	# Собираем уникальные меши grass2/grass3, чтобы не ставить один параметр 40 раз.
	var seen := {}
	for name in ["Grass2", "Grass3"]:
		var group := scenery_root.get_node_or_null(name) as Node3D
		if group == null:
			continue
		for cell in group.get_children():
			if not cell is MultiMeshInstance3D:
				continue
			var mm := (cell as MultiMeshInstance3D).multimesh
			if mm == null or mm.mesh == null:
				continue
			var mesh: Mesh = mm.mesh
			var key: int = mesh.get_instance_id()
			if seen.has(key):
				continue
			seen[key] = true
			for s in range(mesh.get_surface_count()):
				var mat := mesh.surface_get_material(s) as ShaderMaterial
				if mat == null or mat.shader == null:
					continue
				# grass_clump.gdshader uniforms
				if mat.shader.resource_path.ends_with("grass_clump.gdshader"):
					mat.set_shader_parameter("wind_speed", speed)
					mat.set_shader_parameter("wind_strength", strength * 0.95)
					mat.set_shader_parameter("gust_amount", gust)
					mat.set_shader_parameter("wind_direction", dir)


## Колея от машины: шейдер травы приминает кустики вдоль последних метров
## пути, а хвост колеи распрямляется сам (GrassField.tick).
func _update_grass(delta: float) -> void:
	if car == null:
		return
	if _grass_field != null:
		var car_point: Vector3 = car.global_position
		# Сначала достроить чанки у машины, потом тянуть колею: так трава под
		# колёсами уже стоит, когда шейдер получает путь.
		_grass_field.update_focus(car_point)
		_grass_field.tick(delta, car_point, car.speed_kmh)
	_update_prop_grass(delta)


func _update_prop_grass(delta: float) -> void:
	# Приминание пропсов у дороги — лёгкая радиальная зона вокруг машины.
	if generated == null or car == null:
		return
	var scenery_root := generated.get_node_or_null("Scenery") as Node3D
	if scenery_root == null:
		return
	var car_pos: Vector3 = car.global_position
	# Чем быстрее едет, тем шире след (на скорости трава должна «расступаться»)
	var speed_k: float = clampf(car.speed_kmh / 80.0, 0.0, 1.0)
	var radius: float = lerpf(2.6, 4.2, speed_k)
	var strength: float = lerpf(0.55, 1.05, speed_k)
	var seen := {}
	for name in ["Grass2", "Grass3"]:
		var group := scenery_root.get_node_or_null(name) as Node3D
		if group == null:
			continue
		for cell in group.get_children():
			if not cell is MultiMeshInstance3D:
				continue
			var mm := (cell as MultiMeshInstance3D).multimesh
			if mm == null or mm.mesh == null:
				continue
			var mesh: Mesh = mm.mesh
			var key: int = mesh.get_instance_id()
			if seen.has(key):
				continue
			seen[key] = true
			for s in range(mesh.get_surface_count()):
				var mat := mesh.surface_get_material(s) as ShaderMaterial
				if mat == null or mat.shader == null:
					continue
				if mat.shader.resource_path.ends_with("grass_clump.gdshader"):
					mat.set_shader_parameter("car_position", car_pos)
					mat.set_shader_parameter("car_radius", radius)
					mat.set_shader_parameter("car_strength", strength)


## Нижняя и верхняя точки рельефа (x — низ, y — верх): от них считается
## высота стен. Сетка высот уже посчитана, поэтому берём её разрежённо.
func _terrain_height_span() -> Vector2:
	var low: float = INF
	var high: float = -INF
	if _ground_grid.size() > 0:
		var stride: int = maxi(1, int(_ground_grid.size() / 4096))
		var index: int = 0
		while index < _ground_grid.size():
			low = minf(low, _ground_grid[index])
			high = maxf(high, _ground_grid[index])
			index += stride
	if low == INF or high == -INF:
		for corner in [
			terrain_rect.position,
			Vector2(terrain_rect.end.x, terrain_rect.position.y),
			Vector2(terrain_rect.position.x, terrain_rect.end.y),
			terrain_rect.end,
		]:
			var h: float = height_at(corner.x, corner.y)
			low = minf(low, h)
			high = maxf(high, h)
	return Vector2(low, high)


## Страховка от вылета за карту: стены держат машину, но телепорт, прыжок
## через угол или щель не должны оставить её в пустоте.
func _keep_car_in_bounds(delta: float) -> void:
	if _world_bounds_cooldown > 0.0:
		_world_bounds_cooldown = maxf(0.0, _world_bounds_cooldown - delta)
		return
	if car == null or _world_bounds_rect.size.x <= 0.0 or _restarting:
		return
	var leash: float = s_settings().world_bounds_leash
	var point := Vector2(car.global_position.x, car.global_position.z)
	if _world_bounds_rect.grow(leash).has_point(point):
		return
	car.reset_to_spawn()
	_world_bounds_cooldown = 1.0


## Расстояние от точки до границы карты изнутри, м (за краем — отрицательное).
func _world_bounds_inside_distance(point: Vector2) -> float:
	var rect := _world_bounds_rect
	if rect.size.x <= 0.0 or rect.size.y <= 0.0:
		return INF
	var dx: float = minf(point.x - rect.position.x, rect.end.x - point.x)
	var dz: float = minf(point.y - rect.position.y, rect.end.y - point.y)
	return minf(dx, dz)


## Куда от ближайшей стены «наружу»: единичная ось. По ней же считается
## скорость, с которой машина едет в вал.
func _world_bounds_outward(point: Vector2) -> Vector2:
	var rect := _world_bounds_rect
	if rect.size.x <= 0.0 or rect.size.y <= 0.0:
		return Vector2.ZERO
	var left: float = point.x - rect.position.x
	var right: float = rect.end.x - point.x
	var near_side: float = point.y - rect.position.y
	var far_side: float = rect.end.y - point.y
	var closest: float = minf(minf(left, right), minf(near_side, far_side))
	if closest <= left:
		return Vector2.LEFT
	if closest <= right:
		return Vector2.RIGHT
	if closest <= near_side:
		return Vector2(0.0, -1.0)
	return Vector2(0.0, 1.0)


## Граница карты «по-человечески».
##
## Стены и вал держат машину, но сама остановка должна быть понятной: за
## несколько метров до вала HUD пишет «край карты», у вала машину мягко
## отводит (не прилипает), а если давить дальше — вернут на трассу тем же
## спасательным телепортом, что и после падения с обрыва.
##
## Подсказка не «горит» постоянно: на маленьких картах трасса сама проходит
## в полусотне метров от края, и вечное предупреждение только мешало бы. Она
## появляется, когда машина едет К валу, и гаснет, когда отворачивает.
func _update_world_bounds_feedback(delta: float) -> void:
	if edge_notice == null:
		edge_notice = _hud_node("RallyHUD/EdgeNotice") as Label
	var cfg := s_settings()
	var warn_distance: float = maxf(cfg.world_bounds_warn_distance, 0.0)
	var live: bool = (
		car != null
		and _world_bounds_rect.size.x > 0.0
		and not _restarting
		and not stage_finished
	)
	var inside: float = INF
	var closing: float = 0.0
	var outward := Vector2.ZERO
	if live:
		var point := Vector2(car.global_position.x, car.global_position.z)
		inside = _world_bounds_inside_distance(point)
		outward = _world_bounds_outward(point)
		closing = Vector2(car.linear_velocity.x, car.linear_velocity.z).dot(outward)
	var touching: bool = live and inside < 2.0 and inside > -1.0
	var approaching: bool = live and warn_distance > 0.0 and inside < warn_distance
	var heading_in: bool = closing > 1.5 or inside < warn_distance * 0.25
	var near_edge: bool = approaching and (heading_in or touching)
	if near_edge:
		var proximity: float = clampf(1.0 - inside / warn_distance, 0.0, 1.0)
		_world_bounds_warn = lerpf(_world_bounds_warn, proximity, clampf(delta * 5.0, 0.0, 1.0))
	else:
		_world_bounds_warn = maxf(0.0, _world_bounds_warn - delta * 2.5)
	if touching:
		_world_bounds_push_time += delta
		_nudge_from_barrier(cfg, outward)
	else:
		_world_bounds_push_time = maxf(0.0, _world_bounds_push_time - delta * 2.0)
	var return_delay: float = cfg.world_bounds_return_delay
	if touching and return_delay > 0.0 and _world_bounds_push_time >= return_delay:
		_world_bounds_push_time = 0.0
		_world_bounds_warn = 0.0
		_world_bounds_cooldown = 1.0
		car.reset_to_spawn()
	_update_edge_notice(touching)


## Мягкий отскок: у вала машину не «приклеивает» к стене, а отводит в сторону
## трассы. Гасим составляющую скорости в стену и добавляем небольшой отход —
## поэтому удар читается склоном, а не бетонной плитой.
func _nudge_from_barrier(cfg: StageSettingsType, outward: Vector2) -> void:
	var nudge: float = cfg.world_bounds_nudge
	if car == null or nudge <= 0.0 or outward == Vector2.ZERO:
		return
	var velocity: Vector3 = car.linear_velocity
	var planar := Vector2(velocity.x, velocity.z)
	# Скорость «в вал» — проекция НА внешнюю нормаль: едем в стену —
	# положительная. Раньше здесь стоял минус, и отвод срабатывал на машину,
	# которая от стены уже ОТЪЕЗЖАЕТ: он подмешивал ей скорость внутрь карты
	# каждый кадр, то есть удваивал её. Отсюда и «катапульта» на полтысячи.
	var into_wall: float = planar.dot(outward)
	if into_wall <= 0.2:
		return
	planar -= outward * (into_wall + nudge)
	car.linear_velocity = Vector3(planar.x, velocity.y, planar.y)


## Страховка от «катапульты»: если физика всё же разогнала машину выше
## игрового потолка, гасим скорость до него. Лучше потерять скорость, чем
## наблюдать, как кузов улетает на сотни метров в кадре и за кадром.
func _guard_car_speed() -> void:
	if car == null:
		return
	var velocity: Vector3 = car.linear_velocity
	var speed: float = velocity.length()
	if speed <= MAX_SANE_SPEED_MPS:
		return
	car.linear_velocity = velocity * (MAX_SANE_SPEED_MPS / speed)


## Подсказка о крае карты: гаснет по мере приближения к валу и зажигается
## в полную силу, когда машина упёрлась.
func _update_edge_notice(touching: bool) -> void:
	if edge_notice == null:
		return
	if _world_bounds_warn <= 0.02:
		edge_notice.visible = false
		return
	edge_notice.visible = true
	edge_notice.text = EDGE_NOTICE_TOUCHING if touching else EDGE_NOTICE_NEAR
	edge_notice.modulate.a = clampf(0.35 + 0.65 * _world_bounds_warn, 0.0, 1.0)


## Коллизия рельефа: вдали — разрежённая сетка, у полотна — точная.
##
## Разрежённая сетка экономит секунды загрузки, но у полотна она врёт: при
## `terrain_cell` 3 м и `terrain_collider_stride` 2 ячейка коллизии — 6 м, и
## на склоне выреза/насыпи хорда проходит НАД лентой дороги. Видимый меш под
## полотном вырезан дырой, поэтому кочка невидимая: машину подбрасывает на
## ровном месте, «будто утопили дорогу». Замер на «Чёрной долине»
## (`tools/check_road_collision.py --coarse`): земляная коллизия выше ленты на
## 29 % длины трассы, местами до 1,74 м.
##
## Поэтому в полосе у дороги (её ширина — дыра плюс две грубые ячейки)
## коллизия строится по ТОЙ ЖЕ сетке и с ТЕМИ ЖЕ дырами, что и видимый меш:
## что видно — то и твердое, что вырезано — того не существует. Дальше от
## дороги шаг снова грубый.
func _make_terrain_collider(
	mesh: ArrayMesh,
	heights: PackedFloat32Array,
	cols: int,
	rows: int,
	cell: float,
	origin: Vector2,
	distances: PackedFloat32Array,
	caps: PackedByteArray,
	hole_distance: float
) -> Shape3D:
	var stride: int = maxi(1, s_settings().terrain_collider_stride)
	if stride <= 1 and mesh != null:
		var exact := mesh.create_trimesh_shape()
		exact.backface_collision = true
		return exact
	# Полоса точной коллизии у полотна: дыра плюс две грубые ячейки в каждую
	# сторону — дальше хорда уже не достаёт до ленты.
	var near_limit: float = hole_distance + cell * float(stride) * 2.0
	var exact_band: bool = distances.size() == cols * rows and caps.size() == cols * rows
	var grid_cols: int = maxi(2, ceili(float(cols - 1) / float(stride)) + 1)
	var grid_rows: int = maxi(2, ceili(float(rows - 1) / float(stride)) + 1)
	var faces := PackedVector3Array()
	for cz in range(grid_rows - 1):
		var gz0: int = mini(cz * stride, rows - 1)
		var gz1: int = mini(gz0 + stride, rows - 1)
		var z0: float = origin.y + float(gz0) * cell
		var z1: float = origin.y + float(gz1) * cell
		for cx in range(grid_cols - 1):
			var gx0: int = mini(cx * stride, cols - 1)
			var gx1: int = mini(gx0 + stride, cols - 1)
			var near: bool = false
			if exact_band:
				var d00: float = distances[gz0 * cols + gx0]
				var d10: float = distances[gz0 * cols + gx1]
				var d01: float = distances[gz1 * cols + gx0]
				var d11: float = distances[gz1 * cols + gx1]
				near = minf(minf(d00, d10), minf(d01, d11)) < near_limit
			if near:
				# Точные подъячейки: ровно та же сетка и те же дыры, что у
				# видимого меша. Ничего невидимого физика здесь не видит.
				for sz in range(gz0, gz1):
					var fz0: float = origin.y + float(sz) * cell
					var fz1: float = origin.y + float(sz + 1) * cell
					for sx in range(gx0, gx1):
						var i00: int = sz * cols + sx
						var i10: int = i00 + 1
						var i01: int = i00 + cols
						var i11: int = i01 + 1
						if distances[i00] < hole_distance and caps[i00] == 0 \
								and distances[i10] < hole_distance and caps[i10] == 0 \
								and distances[i01] < hole_distance and caps[i01] == 0 \
								and distances[i11] < hole_distance and caps[i11] == 0:
							continue
						var fx0: float = origin.x + float(sx) * cell
						var fx1: float = origin.x + float(sx + 1) * cell
						faces.push_back(Vector3(fx0, heights[i00], fz0))
						faces.push_back(Vector3(fx1, heights[i10], fz0))
						faces.push_back(Vector3(fx0, heights[i01], fz1))
						faces.push_back(Vector3(fx1, heights[i10], fz0))
						faces.push_back(Vector3(fx1, heights[i11], fz1))
						faces.push_back(Vector3(fx0, heights[i01], fz1))
				continue
			var x0: float = origin.x + float(gx0) * cell
			var x1: float = origin.x + float(gx1) * cell
			var h00: float = heights[gz0 * cols + gx0]
			var h10: float = heights[gz0 * cols + gx1]
			var h01: float = heights[gz1 * cols + gx0]
			var h11: float = heights[gz1 * cols + gx1]
			faces.push_back(Vector3(x0, h00, z0))
			faces.push_back(Vector3(x1, h10, z0))
			faces.push_back(Vector3(x0, h01, z1))
			faces.push_back(Vector3(x1, h10, z0))
			faces.push_back(Vector3(x1, h11, z1))
			faces.push_back(Vector3(x0, h01, z1))
	var shape := ConcavePolygonShape3D.new()
	shape.backface_collision = true
	_set_shape_faces(shape, faces)
	return shape


## Ограничитель склонов: если где-то получилась «стенка» круче
## max_terrain_slope_deg, она размазывается на несколько ячеек.
## Работает по списку «грязных» ячеек, поэтому стоит копейки.
func _limit_terrain_slopes(
	heights: PackedFloat32Array,
	distances: PackedFloat32Array,
	deltas: PackedFloat32Array,
	cols: int,
	rows: int,
	cell: float
) -> PackedFloat32Array:
	var max_slope: float = tan(deg_to_rad(clampf(track.max_terrain_slope_deg, 20.0, 75.0)))
	var max_delta: float = cell * max_slope
	var corridor: float = corridor_half()
	var search_reach: float = corridor + track.embankment_max_width
	var anchored := PackedByteArray()
	anchored.resize(cols * rows)
	var dirty := PackedInt32Array()
	for gz in range(rows):
		for gx in range(cols):
			var index: int = gz * cols + gx
			# Якоря — дорога, обочина и весь готовый откос насыпи/выемки.
			if distances[index] < search_reach:
				if distances[index] < corridor + _embankment_width_for_delta(deltas[index]):
					anchored[index] = 1
					continue
			if gz == 0 or gx == 0 or gz == rows - 1 or gx == cols - 1:
				anchored[index] = 1
				continue
			var h: float = heights[index]
			if (
				absf(h - heights[index + 1]) > max_delta
				or absf(h - heights[index - 1]) > max_delta
				or absf(h - heights[index + cols]) > max_delta
				or absf(h - heights[index - cols]) > max_delta
			):
				dirty.append(index)
	var marks := PackedByteArray()
	marks.resize(cols * rows)
	for i in range(dirty.size()):
		marks[dirty[i]] = 1
	var passes: int = 0
	while not dirty.is_empty() and passes < 80:
		passes += 1
		var next := PackedInt32Array()
		for index in dirty:
			marks[index] = 0
			var gx: int = index % cols
			var gz: int = floori(float(index) / float(cols))
			if anchored[index]:
				continue
			for dz in [-1, 0, 1]:
				for dx in [-1, 0, 1]:
					if dx == 0 and dz == 0:
						continue
					var nz: int = gz + dz
					var nx: int = gx + dx
					if nx < 0 or nz < 0 or nx >= cols or nz >= rows:
						continue
					var n_index: int = nz * cols + nx
					var delta: float = heights[index] - heights[n_index]
					var allowed: float = max_delta * (1.4142135 if (dx != 0 and dz != 0) else 1.0)
					if absf(delta) <= allowed:
						continue
					var excess: float = (absf(delta) - allowed) * 0.5
					var sign_value: float = 1.0 if delta > 0.0 else -1.0
					heights[index] -= excess * sign_value
					if not anchored[n_index]:
						heights[n_index] += excess * sign_value
					if marks[n_index] == 0:
						marks[n_index] = 1
						next.append(n_index)
					if marks[index] == 0:
						marks[index] = 1
						next.append(index)
		dirty = next
	return heights


func _make_ground_material() -> ShaderMaterial:
	# Свой материал (из сцены или из настроек) главнее сгенерированного:
	# его шейдер и параметры целиком в инспекторе.
	if ground_material_override is ShaderMaterial:
		return ground_material_override as ShaderMaterial
	var surfaces: RallySurfaceLooks = null
	if fx_nodes != null:
		surfaces = fx_nodes.surfaces()
	if surfaces != null and surfaces.ground_material != null:
		_ground_material = surfaces.ground_material
	elif s_settings().ground_material is ShaderMaterial:
		# Свой материал сцены главнее, но карта биомов в нём — всегда свежая:
		# она выводится из пятен обстановки, а не хранится в сцене.
		# Запечённый снимок устаревает при первой же правке биомов.
		var own: ShaderMaterial = s_settings().ground_material as ShaderMaterial
		own.set_shader_parameter("biome_map", _biome_map_texture())
		own.set_shader_parameter("biome_map_extent", BIOME_MAP_EXTENT)
		return own
	# Сгенерированный материал один на сцену: параметры обновляются, а не
	# создаются заново, поэтому материал не «плодится» при пересборке.
	if _ground_material == null:
		_ground_material = ShaderMaterial.new()
		_ground_material.shader = GroundShader
	var material := _ground_material
	material.set_shader_parameter("ground_texture", GroundTexture)
	material.set_shader_parameter("rock_texture", RockTexture)
	material.set_shader_parameter("ground_texture_smooth", GroundTexture)
	material.set_shader_parameter("rock_texture_smooth", RockTexture)
	material.set_shader_parameter("ps1_textures", track.ps1_style)
	material.set_shader_parameter("ground_color", track.ground_color)
	material.set_shader_parameter("ground_color_2", track.ground_color_2)
	material.set_shader_parameter("road_edge_color", track.shoulder_color)
	material.set_shader_parameter("rock_color", track.rock_color)
	material.set_shader_parameter("surface_roughness", s_settings().ground_surface_roughness)
	material.set_shader_parameter("grain_scale", s_settings().ground_grain_scale)
	material.set_shader_parameter("flat_shading", 1.0 if track.ps1_style and track.flat_shading else 0.0)
	material.set_shader_parameter("vertex_snap", s_settings().retro_vertex_snap if s_settings().is_retro(track) else 0.0)
	material.set_shader_parameter("resolution_y", float(s_settings().retro_resolution_height))
	material.set_shader_parameter("wetness", _weather_wetness())
	material.set_shader_parameter("snow_cover", _weather_snow_cover())
	material.set_shader_parameter("biome_map", _biome_map_texture())
	material.set_shader_parameter("biome_map_extent", BIOME_MAP_EXTENT)
	s_settings().apply_shader_overrides(material, s_settings().ground_shader_overrides)
	return material


## Сторона карты биомов в пикселях и мировой охват (метров по оси).
## Пиксель ≈ 50 м: пятна поселений (120–500 м) рисуются плавными пятнами,
## а пиксельная «клетка» не видна за счёт линейной фильтрации.
const BIOME_MAP_EXTENT: float = 6400.0
const BIOME_MAP_SIZE: int = 128


## Текстура пространственных биомов: RGB — подкраска земли, A — сила.
## Собирается из пятен RallySceneryConfig один раз на сборку; шейдер
## сэмплирует её мировыми координатами, и запечённая земля, и стриминговые
## плитки красятся одинаково — без новых вершинных каналов.
func _biome_map_texture() -> Texture2D:
	if _biome_map != null:
		return _biome_map
	var cfg := s_scenery()
	var image := Image.create_empty(BIOME_MAP_SIZE, BIOME_MAP_SIZE, false, Image.FORMAT_RGBA8)
	image.fill(Color(1, 1, 1, 0))
	var count: int = mini(cfg.biome_spots.size(), cfg.biome_spot_zones.size())
	if count > 0:
		var half: float = BIOME_MAP_EXTENT * 0.5
		var step: float = BIOME_MAP_EXTENT / float(BIOME_MAP_SIZE - 1)
		for py in range(BIOME_MAP_SIZE):
			var z: float = -half + float(py) * step
			for px in range(BIOME_MAP_SIZE):
				var x: float = -half + float(px) * step
				var zone: int = cfg.biome_zone_at(x, z, -1)
				if zone < 0:
					continue
				var biome: RallySceneryBiome = cfg.biome_for_zone(zone)
				if biome == null or biome.ground_tint_strength <= 0.0:
					continue
				var tint: Color = biome.ground_tint
				var strength: float = biome.ground_tint_strength
				var prev := image.get_pixel(px, py)
				# Пятна могут перекрываться: сильный биом пишет поверх.
				if strength >= prev.a:
					image.set_pixel(px, py, Color(tint.r, tint.g, tint.b, strength))
	_biome_map = ImageTexture.create_from_image(image)
	return _biome_map


func _weather_visibility_scale() -> float:
	return weather.visibility_scale if weather != null else 1.0


func _weather_wetness() -> float:
	return weather.wetness if weather != null else 0.0


func _weather_snow_cover() -> float:
	return weather.snow_cover if weather != null else 0.0


# ---------------------------------------------------------------- полотно


## Ленты дорог: по одной на кривую сети. Диапазон [distance_start,
## distance_end] режется по кривым — чанк стриминга, попавший на стык двух
## дорог, строит две ленты, а не воображаемый отрезок между ними.
func _build_road(light: bool = false, from_pct: float = 0.0, to_pct: float = 0.0, distance_start: float = 0.0, distance_end: float = -1.0, chunk_parent: Node3D = null) -> void:
	var length: float = network.total_length
	var end: float = length if distance_end < 0.0 else minf(length, distance_end)
	var destination: Node3D = generated if chunk_parent == null else chunk_parent
	var streamed: bool = light and chunk_parent != null
	var stream_clock = chunk_parent.get_parent()._clock if streamed else null
	for curve_index in range(network.curve_count()):
		var curve_start: float = network.curve_start_distance(curve_index)
		var curve_end: float = curve_start + network.curve_length(curve_index)
		var local_start: float = maxf(distance_start, curve_start) - curve_start
		var local_end: float = minf(end, curve_end) - curve_start
		if local_end - local_start < 0.5:
			continue
		await _build_road_ribbon(curve_index, local_start, local_end, light, from_pct, to_pct, destination, streamed, stream_clock)
		if destination != null and not is_instance_valid(destination):
			return


## Одна лента одной дороги: меш + коллизия. Высота краёв совпадает с землёй
## (та же функция height_at), поэтому стык не просвечивает.
func _build_road_ribbon(curve_index: int, local_start: float, local_end: float, light: bool, from_pct: float, to_pct: float, destination: Node3D, streamed: bool, stream_clock: Node, visual_only: bool = false) -> void:
	var step: float = maxf(0.5, track.road_step)
	if track.bumps_amplitude > 0.0 or track.bumps_roughness > 0.0:
		# Самое короткое локальное пятно — 18 м; больше нет синусоиды,
		# ради которой всё полотно приходилось дробить каждые 0.9 м.
		step = minf(step, 1.5)
	var curve_start: float = network.curve_start_distance(curve_index)
	var span: float = local_end - local_start
	var rows: int = maxi(2, ceili(span / step) + 1)
	var slice_usec: int = 6000 if not _stage_live else STREAM_SLICE_USEC
	var slice_deadline: int = Time.get_ticks_usec() + slice_usec
	var half: float = track.road_half_width
	var corridor: float = half + track.road_shoulder
	var outer: float = corridor + ROAD_EDGE_BAND
	# Поперечные «полосы»: край -> обочина -> кромка -> центр -> …
	var lateral: Array[float] = [-outer, -corridor, -half, -half * 0.5, 0.0, half * 0.5, half, corridor, outer]
	var lanes: int = lateral.size()
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var uvs := PackedVector2Array()
	vertices.resize(rows * lanes)
	normals.resize(rows * lanes)
	colors.resize(rows * lanes)
	uvs.resize(rows * lanes)
	for row in range(rows):
		var local_d: float = local_start + span * float(row) / float(rows - 1)
		var distance: float = curve_start + local_d
		half = track.half_width_at(distance)
		corridor = half + track.road_shoulder
		outer = corridor + ROAD_EDGE_BAND
		lateral = [-outer, -corridor, -half, -half * 0.5, 0.0, half * 0.5, half, corridor, outer]
		var section = track.section_at(distance)
		var center: Vector3 = network.point_at_curve(curve_index, local_d)
		var dir: Vector3 = network.direction_at_curve(curve_index, local_d)
		var side := Vector3(dir.z, 0.0, -dir.x)
		var shade: float = 0.9 + 0.2 * TrackConfigType.hash_noise(distance, track.terrain_seed)
		var surface_height: float = center.y + _surface_bumps_along(distance)
		for lane in range(lanes):
			var lat: float = lateral[lane]
			var point: Vector3 = center + side * lat
			var y: float = 0.0
			if absf(lat) <= half:
				# Полотно: высота осевой линии + крен + кочки (та же формула,
				# что и у земли, поэтому стык не просвечивает).
				var crown: float = track.road_camber * pow(absf(lat) / maxf(corridor, 0.01), 2.0)
				y = surface_height - crown
			elif absf(lat) <= corridor:
				# Обочина: ровно та же функция, что и у земли в коридоре, но БЕЗ
				# русла реки: на мосту обочина — часть настила, а не дно оврага.
				y = _road_shoulder_height(point.x, point.z)
			elif _bridge_open_at(point.x, point.z) and ground_height(point.x, point.z) < surface_height - 0.6:
				# Кромка на мосту не ныряет в ущелье: это борт настила.
				# Проверка по земле оставляет естественную обочину там, где
				# под кромкой обычная насыпь (у торцов настила).
				y = surface_height - 0.12
			else:
				# Внешняя кромка ложится на нарисованный меш земли (кювет),
				# поэтому между дорогой и рельефом нет ни щели, ни стыка.
				y = ground_height(point.x, point.z)
			# Стык дорог: каждая вершина в окрестности иной дороги сходится
			# к общей высоте перекрёстка, иначе пересекающиеся ленты
			# ступенчато накладываются друг на друга (каша и бугры).
			# За кромкой коридора сила смешения и так ~0: там рельеф уже
			# смешивает сам (_apply_junction_blend), поэтому лепить его не нужно.
			if absf(lat) <= corridor:
				y = _blend_lane_junction(point.x, point.z, curve_index, y)
			y += ROAD_MESH_LIFT + _junction_overlap_sink(point.x, point.z, curve_index, lat, half)
			vertices[row * lanes + lane] = Vector3(point.x, y, point.z)
			uvs[row * lanes + lane] = Vector2(lat, distance)

			var base_color: Color = track.road_color * shade
			base_color = base_color.lerp(track.road_color_2, TrackConfigType.hash_noise(distance, float(lane)) * 0.45)
			if section != null:
				base_color = section.road_color * shade
			elif track.procedural:
				# Разные пятна гравия плавно сопровождают меняющуюся фактуру кочек.
				var patch := floori(distance / 550.0)
				var fade := smoothstep(0.0, 1.0, fposmod(distance, 550.0) / 550.0)
				var tint := lerpf(RoadProfile.roll(patch, track.generation_seed, 43), RoadProfile.roll(patch + 1, track.generation_seed, 43), fade)
				base_color = base_color.lerp(track.road_color_2, tint * 0.18)
			var edge_factor: float = clampf((absf(lat) - half * 0.75) / maxf(half * 0.5, 0.01), 0.0, 1.0)
			if absf(lat) > half:
				base_color = base_color.lerp(track.shoulder_color, edge_factor)
			elif absf(lat) > half * 0.62:
				# Светлая кромка — «накатанная» полоса, по ней видно траекторию.
				base_color = base_color.lightened(0.08 * edge_factor)
			if section != null:
				base_color.a = 0.0 if section.surface_name == "Асфальт" else 1.0
			colors[row * lanes + lane] = base_color
		if streamed and Time.get_ticks_usec() >= slice_deadline:
			await stream_clock.tick
			if not is_instance_valid(destination) or not destination.is_inside_tree():
				return
			slice_deadline = Time.get_ticks_usec() + slice_usec
		elif visual_only and Time.get_ticks_usec() >= slice_deadline:
			await get_tree().process_frame
			if not is_instance_valid(destination) or not destination.is_inside_tree():
				return
			slice_deadline = Time.get_ticks_usec() + slice_usec
		elif light and not streamed and row % 200 == 199:
			_report_progress(lerpf(from_pct, to_pct, float(row + 1) / float(rows)), "Полотно дороги…")
			await get_tree().process_frame

	for row in range(rows):
		var d: float = curve_start + local_start + span * float(row) / float(rows - 1)
		# Identical normals at shared chunk boundaries (sample outside the chunk).
		var along: Vector3 = network.direction_at(d) * 2.0
		along.y = network.height_at_along(d + 1.0) + _surface_bumps_along(d + 1.0) - network.height_at_along(d - 1.0) - _surface_bumps_along(d - 1.0)
		for lane in range(lanes):
			var here: int = row * lanes + lane
			var across: Vector3 = vertices[row * lanes + mini(lanes - 1, lane + 1)] - vertices[row * lanes + maxi(0, lane - 1)]
			var normal: Vector3 = along.cross(across)
			if normal.y < 0.0:
				normal = -normal
			normals[here] = normal.normalized() if normal.length() > 0.0001 else Vector3.UP
		if streamed and Time.get_ticks_usec() >= slice_deadline:
			await stream_clock.tick
			if not is_instance_valid(destination) or not destination.is_inside_tree():
				return
			slice_deadline = Time.get_ticks_usec() + slice_usec
		elif visual_only and Time.get_ticks_usec() >= slice_deadline:
			await get_tree().process_frame
			if not is_instance_valid(destination) or not destination.is_inside_tree():
				return
			slice_deadline = Time.get_ticks_usec() + slice_usec

	var indices := PackedInt32Array()
	for row in range(rows - 1):
		for lane in range(lanes - 1):
			var i0: int = row * lanes + lane
			var i1: int = i0 + 1
			var i2: int = i0 + lanes
			var i3: int = i2 + 1
			indices.append(i0)
			indices.append(i1)
			indices.append(i2)
			indices.append(i1)
			indices.append(i3)
			indices.append(i2)
		if streamed and Time.get_ticks_usec() >= slice_deadline:
			await stream_clock.tick
			if not is_instance_valid(destination) or not destination.is_inside_tree():
				return
			slice_deadline = Time.get_ticks_usec() + slice_usec
		elif visual_only and Time.get_ticks_usec() >= slice_deadline:
			await get_tree().process_frame
			if not is_instance_valid(destination) or not destination.is_inside_tree():
				return
			slice_deadline = Time.get_ticks_usec() + slice_usec

	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	if streamed:
		await stream_clock.tick
		if not is_instance_valid(destination) or not destination.is_inside_tree():
			return
	var road_mesh := ArrayMesh.new()
	road_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

	# Configure the shared material only once per streamed world. Rewriting all
	# shader uniforms for every chunk causes unnecessary renderer work.
	var road_material: ShaderMaterial
	if (streamed or visual_only) and _stream_road_material_ready:
		road_material = _road_material
	else:
		road_material = _make_road_material()
		if streamed or visual_only:
			_stream_road_material_ready = true

	var road_visual := MeshInstance3D.new()
	road_visual.name = "RoadMesh"
	road_visual.mesh = road_mesh
	road_visual.material_override = road_material
	road_visual.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if destination != null:
		destination.add_child(road_visual)

	if streamed:
		await stream_clock.tick
		if not is_instance_valid(destination) or not destination.is_inside_tree():
			return
	if visual_only:
		return
	# Коллизия — по всей видимой ленте, включая внешнюю «юбку» (outer):
	# она ложится на землю и плавно уводит край полотна в кювет. Если
	# обрывать коллизию на обочине, под видимым краем остаётся невидимая
	# ступенька в глубину кювета — машина упирается в неё, пытаясь
	# вернуться на трассу.
	# Видимая лента строится по road_step, а коллизия — через строку: шаг
	# строк полотна мелкий (0.9–1.5 м), и физике столько не нужно.
	var row_stride: int = maxi(1, s_settings().road_collider_row_stride)
	var start_rows := PackedInt32Array()
	var collider_row: int = 0
	while collider_row < rows - 1:
		start_rows.append(collider_row)
		collider_row += row_stride
	var faces := PackedVector3Array()
	faces.resize(start_rows.size() * (lanes - 1) * 6)
	var write: int = 0
	for start_row in start_rows:
		var end_row: int = mini(int(start_row) + row_stride, rows - 1)
		for lane in range(0, lanes - 1):
			var i0: int = int(start_row) * lanes + lane
			var i1: int = i0 + 1
			var i2: int = end_row * lanes + lane
			var i3: int = i2 + 1
			faces[write] = vertices[i0]
			faces[write + 1] = vertices[i1]
			faces[write + 2] = vertices[i2]
			faces[write + 3] = vertices[i1]
			faces[write + 4] = vertices[i3]
			faces[write + 5] = vertices[i2]
			write += 6
	var shape := ConcavePolygonShape3D.new()
	shape.backface_collision = true
	_set_shape_faces(shape, faces)
	var road_body := StaticBody3D.new()
	road_body.name = "RoadSurface"
	road_body.add_to_group("Dirt")
	var collider := CollisionShape3D.new()
	collider.shape = shape
	road_body.add_child(collider)
	if destination != null:
		destination.add_child(road_body)


func _make_road_material() -> ShaderMaterial:
	# Материал полотна один на сцену: свой (из сцены/настроек) или
	# сгенерированный — в обоих случаях живёт между пересборками.
	var surfaces: RallySurfaceLooks = null
	if fx_nodes != null:
		surfaces = fx_nodes.surfaces()
	var road_override: Material = road_material_override
	if road_override == null and surfaces != null:
		road_override = surfaces.road_material
	if road_override == null:
		road_override = s_settings().road_material
	if road_override is ShaderMaterial:
		_road_material = road_override as ShaderMaterial
	elif _road_material == null:
		_road_material = ShaderMaterial.new()
	var road_material := _road_material
	if road_material.shader == null:
		road_material.shader = RoadShader
	road_material.set_shader_parameter("section_surfaces", not track.route_sections.is_empty())
	road_material.set_shader_parameter("gravel_texture", GravelTexture)
	road_material.set_shader_parameter("gravel_texture_smooth", GravelTexture)
	road_material.set_shader_parameter("ps1_textures", track.ps1_style)
	road_material.set_shader_parameter("vertex_snap", s_settings().retro_vertex_snap if s_settings().is_retro(track) else 0.0)
	road_material.set_shader_parameter("resolution_y", float(s_settings().retro_resolution_height))
	road_material.set_shader_parameter("road_roughness", s_settings().road_roughness)
	road_material.set_shader_parameter("detail_strength", s_settings().road_detail_strength)
	road_material.set_shader_parameter("track_strength", s_settings().road_track_strength)
	var road_kind: String = surface_state.surface_kind(track.surface_name, false, _weather_snow_cover())
	road_material.set_shader_parameter(
		"loose_relief",
		s_settings().road_loose_relief_asphalt if road_kind == "asphalt" else s_settings().road_loose_relief
	)
	# Мокрое полотно темнее и глянцевее, снег — светлее и матовее.
	road_material.set_shader_parameter("stage_length", network.total_length)
	road_material.set_shader_parameter("zone_offset", _zone_lateral_offset())
	_apply_zone_shader_parameters(road_material)
	s_settings().apply_shader_overrides(road_material, s_settings().road_shader_overrides)
	road_material.set_shader_parameter("wetness", _weather_wetness())
	road_material.set_shader_parameter("snow_cover", _weather_snow_cover())

	return road_material


## Тип полотна именно под колесом: на смешанной трассе брызги и пыль
## переключаются по участкам, а не по общему названию спецучастка.
func surface_kind_at(world_point: Vector3, grass: bool = false) -> String:
	if track == null:
		return surface_state.surface_kind("", grass, _weather_snow_cover())
	var surface_name: String = track.surface_name
	if network != null:
		var p: Vector3 = to_local(world_point)
		var along: float = network.along_road(p.x, p.z)
		var section = track.section_at(along)
		if section != null:
			surface_name = section.surface_name
			grass = network.distance_to_road(p.x, p.z) > track.half_width_at(along) + track.road_shoulder
	return surface_state.surface_kind(surface_name, grass, _weather_snow_cover())


## Контакт вызывается для каждого колеса: point приходит в мировых координатах и
## переводится в локальные координаты этапа перед выбором покрытия и выборкой грунта.
func surface_contact(
	point: Vector3, grass: bool, load_ratio: float, slip: float, speed: float, delta: float
) -> Dictionary:
	if track == null:
		return {
			"grip": 1.0,
			"rolling": 1.0,
			"depth": 0.0,
			"kind": surface_state.surface_kind("", grass, _weather_snow_cover()),
		}
	var p := to_local(point)
	# Four wheels x six cars x 120 Hz: do not project onto the route when
	# neither section materials nor local grip zones use the result.
	var needs_along: bool = not track.route_sections.is_empty() or (not grass and s_fx().grip_zones_enabled)
	var along: float = network.along_road(p.x, p.z) if network != null and needs_along else 0.0
	var section = track.section_at(along) if network != null and not track.route_sections.is_empty() else null
	var surface_name: String = section.surface_name if section != null else track.surface_name
	if section != null:
		grass = network.distance_to_road(p.x, p.z) > track.half_width_at(along) + track.road_shoulder
	var kind: String = surface_state.surface_kind(surface_name, grass, _weather_snow_cover())
	var result: Dictionary = surface_state.sample(p, kind, _weather_wetness())
	result["kind"] = kind
	if section != null:
		if not grass:
			result.grip *= section.grip
			result.rolling *= section.rolling
		if weather != null:
			# Только разница с уже вложенным в трассу множителем: погода не
			# применяется дважды (иначе снег = лёд).
			if grass:
				result.grip *= maxf(0.05, weather.offroad_grip_scale / _baked_offroad)
			else:
				result.grip *= maxf(0.05, weather.grip_scale / _baked_grip)
			result.rolling *= maxf(0.05, weather.rolling_resistance_scale / _baked_rolling)
	if not grass:
		result.grip *= _live_surface_grip_at(p, along)
	surface_state.imprint(p, kind, load_ratio, slip, speed, delta)
	return result


## Локальные скользкие полосы: та же формула используется шейдером дороги.
## Начало и финиш свободны; полосы чередуются по сторонам и оставляют объезд.
func live_surface_grip(world_point: Vector3) -> float:
	var fx := s_fx()
	if not fx.grip_zones_enabled or network == null or track == null:
		return 1.0
	var p: Vector3 = to_local(world_point)
	return _live_surface_grip_at(p, network.along_road(p.x, p.z))


## Same formula for player and rivals; surface_contact already has along.
func _live_surface_grip_at(p: Vector3, along: float) -> float:
	var fx := s_fx()
	if not fx.grip_zones_enabled or network == null or track == null:
		return 1.0
	var start: float = fx.zone_start
	var limit: float = network.total_length - fx.zone_end_margin
	if along < start or along > limit:
		return 1.0
	var period: float = maxf(1.0, fx.zone_period)
	var cell_index: int = floori((along - start) / period)
	var local_along: float = fposmod(along - start, period)
	var center: Vector3 = network.point_at(along)
	var dir: Vector3 = network.direction_at(along)
	var side := Vector3(dir.z, 0.0, -dir.x)
	var lateral: float = (p - center).dot(side)
	var zone_side: float = 1.0 if cell_index % 2 == 0 else -1.0
	var fade: float = maxf(0.05, fx.zone_shader_fade)
	var softness: float = maxf(0.01, fx.zone_shader_softness)
	var length_scale: float = clampf(fx.zone_length / period, 0.0, 1.0)
	var longitudinal: float = smoothstep(0.0, fade, local_along) * (1.0 - smoothstep(period * length_scale - fade, period * length_scale, local_along))
	var across: float = 1.0 - smoothstep(fx.zone_half_width - softness, fx.zone_half_width, absf(lateral - zone_side * _zone_lateral_offset()))
	var loss: float = fx.zone_grip_loss_strong if cell_index % 2 == 0 else fx.zone_grip_loss_weak
	return 1.0 - longitudinal * across * loss


## Все числа скользких полос — в один материал полотна (шейдер совпадает с
## физикой live_surface_grip).
func _apply_zone_shader_parameters(material: ShaderMaterial) -> void:
	var fx := s_fx()
	material.set_shader_parameter("zone_period", fx.zone_period)
	material.set_shader_parameter("zone_start", fx.zone_start)
	material.set_shader_parameter("zone_end_margin", fx.zone_end_margin)
	material.set_shader_parameter("zone_length", fx.zone_length)
	material.set_shader_parameter("zone_half_width", fx.zone_shader_half_width)
	material.set_shader_parameter("zone_softness", fx.zone_shader_softness)
	material.set_shader_parameter("zone_fade", fx.zone_shader_fade)
	material.set_shader_parameter("zone_contrast", fx.zone_shader_contrast)
	material.set_shader_parameter("zone_wet_darken", fx.zone_wet_darken)
	material.set_shader_parameter("zone_dry_lighten", fx.zone_dry_lighten)
	material.set_shader_parameter("puddle_roughness", fx.zone_puddle_roughness)
	material.set_shader_parameter("puddle_mix", fx.zone_puddle_mix)


## Пятна на полотне: генератор берёт вид покрытия под каждое пятно, поэтому на
## гравии появляются мокрые и рыхлые пятна, на асфальте — трещины и лужи, а
## зимой всё полотно получает снежный набор.
func _build_road_decals() -> void:
	road_decals = null
	var cfg := s_settings()
	if generated == null or network == null or track == null or not cfg.road_decals_enabled:
		return
	var decals := RoadDecalsType.new()
	decals.name = "RoadDecals"
	decals.max_decals = cfg.road_decals_max
	decals.density_scale = cfg.road_decals_density_scale
	decals.size_scale = cfg.road_decals_size_scale
	decals.opacity = cfg.road_decals_opacity
	decals.texture_size = cfg.road_decals_texture_size
	decals.fade_begin = cfg.road_decals_fade_begin
	decals.fade_length = cfg.road_decals_fade_length
	decals.mark_grip_zones = cfg.road_decals_mark_grip_zones
	decals.use_normal_maps = cfg.road_decals_use_normal_maps
	decals.use_orm = cfg.road_decals_use_orm
	# Сами пятна — ресурсы (data/stage/road_decals/*.tres), правятся в инспекторе.
	decals.profiles = cfg.road_decal_profiles
	generated.add_child(decals)
	decals.build(network, track, surface_state, _weather_snow_cover(), grip_zone_spans())
	road_decals = decals


## Геометрия скользких полос списком: тот же расчёт, что в live_surface_grip(),
## но по нему декали ставят лужу ровно там, где физика снижает сцепление.
func grip_zone_spans() -> Array:
	var spans: Array = []
	var fx := s_fx()
	if not fx.grip_zones_enabled or network == null or track == null:
		return spans
	var total: float = network.total_length
	var start: float = fx.zone_start
	var limit: float = total - fx.zone_end_margin
	if limit <= start:
		return spans
	var period: float = maxf(1.0, fx.zone_period)
	var span_length: float = clampf(fx.zone_length, 1.0, period)
	var offset: float = _zone_lateral_offset()
	var index: int = 0
	while index < 2048:
		var cell_start: float = start + float(index) * period
		if cell_start > limit:
			break
		spans.append(
			{
				"distance": cell_start + span_length * 0.5,
				"length": span_length,
				"half_width": fx.zone_half_width,
				"offset": offset if index % 2 == 0 else -offset,
				"strong": index % 2 == 0,
			}
		)
		index += 1
	return spans


## Поперечное смещение скользкой полосы от оси дороги, м.
func _zone_lateral_offset() -> float:
	var fx := s_fx()
	if track == null:
		return 0.0
	return minf(track.road_half_width * fx.zone_lateral_fraction, fx.zone_lateral_limit)


func _set_shape_faces(shape: ConcavePolygonShape3D, faces: PackedVector3Array) -> void:
	if shape.has_method("set_faces"):
		shape.call("set_faces", faces)
	else:
		shape.set("data", faces)


# ---------------------------------------------------------------- ассеты


## Запечённые в сцену Props/ManualProps расставлены под лесную трассу:
## перевалу, северной дуге и генерации они не подходят — прячем целиком.
func _apply_baked_props_visibility() -> void:
	for node_name in ["Props", "ManualProps"]:
		var root := get_node_or_null(node_name) as Node3D
		if root != null:
			if not Engine.is_editor_hint() and not track.use_baked_props:
				# The shared scene contains the forest's baked nodes. Do not keep
				# hundreds of invisible meshes/colliders alive on another track.
				remove_child(root)
				root.queue_free()
			else:
				root.visible = track.use_baked_props


## Дополнительный лес и мелкие объекты расставляются по обе стороны маршрута.
## Все позиции детерминированы сидом; ближайший виток дороги всегда остаётся
## свободным. Визуальные объекты разбиты на пространственные MultiMesh-ячейки.
##
## ЧТО растёт — решает библиотека ассетов RallyPropLibrary: у каждого вида своя
## СЦЕНА (открывается и правится в редакторе), вес, размер и правила коллизии.
## Сцена один раз запекается в ArrayMesh — по поверхности на каждый материал —
## и дальше рисуется MultiMesh'ем, поэтому плотность ×30 не превращается
## в ×30 узлов и вызовов отрисовки.
## Сколько ячеек умещается в одном ключе группы «вид + ячейка» (2048 × 2048).
const SCENERY_CELL_SPAN: int = 4194304
## Сдвиг индекса ячейки: отрицательные координаты дают положительный ключ.
const SCENERY_CELL_BIAS: int = 1024
const SCENERY_CELL_WIDTH: int = 2048


## Буфер расстановки: плоские массивы вместо Array[Transform3D].
## На десятках тысяч объектов это и память, и заметное время.
class SceneryBuffer:
	## Чисел на один объект: x, y, z, поворот, масштаб по трём осям, индекс вида.
	const STRIDE: int = 8

	## Геометрия каждого объекта (STRIDE чисел на объект).
	var data := PackedFloat32Array()
	## Ключ группы «вид + пространственная ячейка» для каждого объекта.
	var keys := PackedInt32Array()
	## Сколько объектов записано.
	var count := 0
	## Потолок объектов (0 — без потолка).
	var limit: int = 0

	## Добавить объект. Возвращает false, если сработал потолок.
	func push(
		prop_index: int,
		x: float,
		y: float,
		z: float,
		yaw: float,
		sx: float,
		sy: float,
		sz: float,
		cell: int,
		cell_span: int
	) -> bool:
		if limit > 0 and count >= limit:
			return false
		if (count + 1) * STRIDE > data.size():
			data.resize(maxi(4096, data.size() * 2))
			keys.resize(maxi(512, keys.size() * 2))
		var o: int = count * STRIDE
		data[o] = x
		data[o + 1] = y
		data[o + 2] = z
		data[o + 3] = yaw
		data[o + 4] = sx
		data[o + 5] = sy
		data[o + 6] = sz
		data[o + 7] = float(prop_index)
		keys[count] = prop_index * cell_span + cell
		count += 1
		return true


const SceneryPlacement = preload("res://scripts/data/rally_scenery_placement.gd")
const GuardrailPlacement = preload("res://scripts/data/rally_guardrail_placement.gd")
## Потолок секций забора на один поворот: страховка от ошибки в размере пропса.
const MAX_FENCE_SECTIONS := 400
## Web/mobile: тот же лес, но реже. Множитель действует на все проходы
## (деревья, подлесок, трава), поэтому раскладка остаётся согласованной.
## На ПК не применяется.
const WEB_SCENERY_DENSITY_SCALE := 0.6
## Web/mobile: подлесок и трава (ground cover) — самая большая часть инстансов.
const WEB_COVER_DENSITY_SCALE := 0.5
## Web/mobile: дальность видимости леса и травы. Range 420/240 м рассчитан на
## ПК-монитор; в браузере каждый лишний метр — это вершины, которые WebGL
## обрабатывает в каждом кадре, а туман на телефоне всё равно съедает дальний
## план. Меньше range = меньше инстансов в кадре, без изменения раскладки леса.
const WEB_SCENERY_RANGE_SCALE := 0.72
const WEB_SCENERY_RANGE_SMALL_SCALE := 0.75


## Дальность прорисовки для текущего рантайма: на ПК — как в ресурсе,
## в браузере/на телефоне — короче (см. WEB_SCENERY_RANGE_SCALE).
func _scenery_range(large_value: float, small_value: float) -> Vector2:
	if not GameSettings.is_low_power_runtime():
		return Vector2(large_value, small_value)
	return Vector2(
		large_value * WEB_SCENERY_RANGE_SCALE,
		small_value * WEB_SCENERY_RANGE_SMALL_SCALE
	)


func _spawn_procedural_scenery(light: bool = false, distance_start: float = 0.0, distance_end: float = -1.0, chunk_parent: Node3D = null) -> void:
	if generated == null or network == null:
		return
	var cfg := s_scenery()
	var streamed: bool = light and chunk_parent != null
	var stream_clock = chunk_parent.get_parent()._clock if streamed else null
	var slice_deadline: int = Time.get_ticks_usec() + STREAM_SLICE_USEC
	var library := s_props()
	var pickable := library.active_props()
	var density: float = clampf(track.scenery_density, 0.0, 2.0)
	if GameSettings.is_low_power_runtime():
		density *= WEB_SCENERY_DENSITY_SCALE
	# Спутник (трава, папоротник) в общую «урну» не попадает — у него вес 0,
	# но сцена ему нужна, поэтому он едет в список видов отдельно.
	var kinds: Array[RallyProp] = []
	kinds.assign(pickable)
	var companion_indices: Array[int] = []
	var companion_ids: Array[String] = cfg.undergrowth_prop_ids.duplicate()
	if companion_ids.is_empty() and not cfg.undergrowth_prop_id.is_empty():
		companion_ids.append(cfg.undergrowth_prop_id)
	for companion_id in companion_ids:
		var companion: RallyProp = library.by_id(companion_id)
		if companion == null or companion.scene == null:
			continue
		var companion_index: int = kinds.find(companion)
		if companion_index < 0:
			companion_index = kinds.size()
			kinds.append(companion)
		if companion_indices.find(companion_index) < 0:
			companion_indices.append(companion_index)
	var covers: Array[RallyProp] = library.ground_cover_props(cfg.ground_cover_prop_ids)
	for cover in covers:
		if not kinds.has(cover):
			kinds.append(cover)
	var container := Node3D.new()
	container.name = "Scenery"
	var destination: Node3D = generated if chunk_parent == null else chunk_parent
	destination.add_child(container)

	var rng := RandomNumberGenerator.new()
	rng.seed = track.terrain_seed ^ 8237431 ^ int(distance_start)
	var corridor: float = corridor_half()
	var step: float = maxf(1.0, cfg.sample_step)
	var attempt_count: int = cfg.attempts_for(density)
	var attempt_chance: float = cfg.attempt_chance_for(density, attempt_count)
	var minimum_offset: float = cfg.min_offset_baked if track.use_baked_props else cfg.min_offset_plain
	var jitter: float = step * 0.5 if cfg.along_jitter_full_step else cfg.along_jitter
	var cell_size: float = maxf(1.0, s_settings().scenery_cell_size)
	var placement := SceneryPlacement.new()
	var cover_placement := SceneryPlacement.new()
	var cover_pools: Array = []
	var grass_pools: Array = []
	var zone_pools: Array = []
	# Зоны: базовые четыре + все зоны биомов и пространственных пятен
	# (пашня, деревня, городок — у конфига открытого мира их семь).
	var zone_count: int = 4
	for zone_biome in cfg.biomes:
		if zone_biome != null:
			zone_count = maxi(zone_count, zone_biome.zone + 1)
	if cfg.spatial_biomes:
		for spot_zone in cfg.biome_spot_zones:
			zone_count = maxi(zone_count, spot_zone + 1)
	for zone in range(zone_count):
		var pool: Array[RallyProp] = []
		var biome: RallySceneryBiome = cfg.biome_for_zone(zone)
		for candidate in pickable:
			var is_forest: bool = candidate.category == RallyProp.Category.FOREST
			var zone_ok: bool = SceneryPlacement.allows(candidate, zone) or (cfg.forest_in_all_zones and is_forest)
			var biome_ok: bool = biome == null or candidate.supports_biome(biome.id) or (cfg.forest_in_all_zones and is_forest)
			if zone_ok and biome_ok:
				pool.append(candidate)
		zone_pools.append(pool)
		var cover_pool: Array[RallyProp] = []
		for candidate in covers:
			if biome == null or candidate.supports_biome(biome.id):
				cover_pool.append(candidate)
		cover_pools.append(cover_pool)
		var grass_pool: Array[RallyProp] = []
		for candidate in cover_pool:
			if cfg.extra_grass_prop_ids.has(candidate.id):
				grass_pool.append(candidate)
		grass_pools.append(grass_pool)
	var buffer := SceneryBuffer.new()
	buffer.limit = cfg.max_instances
	# Коллизии крупных пропсов: по COLLIDER_STRIDE чисел на экземпляр (вид,
	# позиция, поворот, масштаб) — форма берётся из библиотеки (PropCollision).
	var trunks := PackedFloat32Array()
	# Разрушаемые пропсы (заборы, щиты) — не в общий MultiMesh, а в свой узел
	# с датчиками: [вид, трансформ, ловит ли машину].
	var breakable_items: Array = []
	var breakables_on: bool = s_breakables().enabled
	# У каждого вида своя «последняя коллизия»: шаг у ели и у покрышек разный.
	var last_collider := PackedFloat32Array()
	last_collider.resize(kinds.size())
	last_collider.fill(-10000.0)

	var distance: float = maxf(cfg.start_margin, distance_start + (4.0 if chunk_parent != null else 0.0))
	var end: float = network.total_length - cfg.end_margin if distance_end < 0.0 else minf(network.total_length - cfg.end_margin, distance_end - 4.0)
	var step_count: int = 0
	var attempts_since_yield: int = 0
	var total_steps: float = maxf(1.0, (network.total_length - cfg.start_margin - cfg.end_margin) / step)
	var full := false
	# Нулевая плотность трассы — леса нет вовсе (ворота и знаки при этом едут).
	while density > 0.0 and distance < end:
		# Кластеризация вместо равномерного «шума по грядкам»: на полянах
		# (cluster ~ 0) крупных пропсов нет совсем, в зарослях плотность
		# почти вдвое выше базовой. Среднее по трассе не растёт.
		var cluster: float = maxf(cfg.cluster_floor, StageDressing.cluster_factor(distance, track.terrain_seed))
		corridor = track.half_width_at(distance) + track.road_shoulder
		var center: Vector3 = network.point_at(distance)
		var dir: Vector3 = network.direction_at(distance)
		var side := Vector3(dir.z, 0.0, -dir.x)
		for side_sign in [-1.0, 1.0]:
			if full:
				break
			var zone: int = SceneryPlacement.zone_at(distance, side_sign, track.terrain_seed, cfg.biome_length)
			for _attempt in range(attempt_count if attempt_chance > 0.0 else 0):
				if streamed and Time.get_ticks_usec() >= slice_deadline:
					await stream_clock.tick
					if not is_instance_valid(container) or not container.is_inside_tree():
						return
					slice_deadline = Time.get_ticks_usec() + STREAM_SLICE_USEC
				if full:
					break
				if rng.randf() > attempt_chance * cluster:
					continue
				# Пространственный биом: зона берётся из мирового пятна
				# (поселения, поля, пустошь), а не из полосы вдоль дороги.
				# Проба ставится до выбора вида: вид зависит от биома, а
				# точка посадки — от вида (его отступы).
				var pool: Array[RallyProp] = zone_pools[zone]
				var spatial_probe := Vector3.ZERO
				if cfg.spatial_biomes:
					var probe: Vector3 = center + side * ((corridor + rng.randf_range(minimum_offset, cfg.max_offset)) * side_sign) \
						+ dir * rng.randf_range(-jitter, jitter)
					spatial_probe = probe
					var probe_zone: int = cfg.biome_zone_at(probe.x, probe.z, zone)
					if probe_zone != zone:
						pool = zone_pools[probe_zone]
				if pool.is_empty():
					continue
				var prop: RallyProp = library.pick(pool, rng.randf())
				if prop == null:
					continue
				# Заборы и гоночный реквизит должны быть редкими акцентами,
				# а не случайной россыпью вдоль всей дороги.
				if (prop.category == RallyProp.Category.FENCE or prop.category == RallyProp.Category.RALLY) and rng.randf() > cfg.roadside_prop_chance:
					continue
				# Между тематическими участками оставляем переход без крупных
				# объектов: jitter не смешивает камни, поле и лес на границе.
				var block_position: float = fposmod(distance, maxf(1.0, cfg.biome_length))
				var skip_seam: bool = prop.category != RallyProp.Category.VEGETATION and not (cfg.forest_in_all_zones and prop.category == RallyProp.Category.FOREST)
				if skip_seam and not cfg.spatial_biomes and (block_position < 8.0 or block_position > maxf(1.0, cfg.biome_length) - 8.0):
					continue
				var prop_index: int = pickable.find(prop)
				var far: float = cfg.max_offset
				if prop.max_offset > 0.0:
					far = minf(far, prop.max_offset)
				if cfg.world_forest and world_streamer != null and prop.category == RallyProp.Category.FOREST:
					far = minf(far, cfg.world_forest_start - corridor)
				# На лесной трассе не дублируем запечённые деревья у дороги.
				var near: float = minimum_offset if prop.min_offset < 0.0 else prop.min_offset
				near = maxf(near, cfg.road_clearance)
				if far < near:
					continue
				var max_band: float = far
				if prop.category == RallyProp.Category.FOREST and cfg.near_road_tree_bias > 0.0 and rng.randf() < cfg.near_road_tree_bias:
					max_band = minf(far, near + 16.0)
				var lateral: float = corridor + rng.randf_range(near, max_band)
				var point: Vector3 = center + side * (lateral * side_sign) + dir * rng.randf_range(-jitter, jitter)
				if cfg.spatial_biomes:
					# Species was chosen for this exact world-space biome. Do not
					# re-roll a different point and put a forest tree in a field.
					point = spatial_probe
					var probe_offset: float = absf((point - center).dot(side)) - corridor
					if probe_offset < near or probe_offset > far:
						continue
				if not terrain_rect.has_point(Vector2(point.x, point.z)):
					continue
				if network.distance_to_road(point.x, point.z) < track.half_width_at(network.along_road(point.x, point.z)) + track.road_shoulder + cfg.road_clearance:
					continue
				# В воду и на береговой откос ничего не сажаем: лес стоит по берегам,
				# а не посреди реки.
				if river_network != null and river_network.blocks(point.x, point.z, cfg.road_clearance):
					continue
				if _bridge_open_at(point.x, point.z) or _lake_blocks(point.x, point.z):
					continue
				var ground: float = ground_height(point.x, point.z)
				var size: float = rng.randf_range(prop.size.x, prop.size.y)
				var width: float = size * rng.randf_range(prop.width_jitter.x, prop.width_jitter.y)
				var height: float = size * rng.randf_range(prop.height_jitter.x, prop.height_jitter.y)
				var spacing_scale: float = cfg.tree_spacing_scale if prop.category == RallyProp.Category.FOREST else 1.0
				var radius: float = clampf(prop.placement_radius * maxf(width, height) * spacing_scale, 0.2, 12.0)
				if not placement.has_space(point, radius):
					continue
				var yaw: float = rng.randf_range(0.0, TAU) if prop.random_yaw else 0.0
				if prop.align_to_road:
					yaw = atan2(-dir.z, dir.x)
					if prop.face_road and side_sign < 0.0:
						yaw += PI  # фасад (+Z) — на дорогу с левой стороны
				if prop.breakable and breakables_on:
					# Забор/щит, который можно снести: свой MultiMesh и датчик.
					var reach: float = prop.collider_max_offset if prop.collider_max_offset > 0.0 else 12.0
					breakable_items.append([prop, Transform3D(Basis(Vector3.UP, yaw) * Basis.from_scale(Vector3(width, height, width)),
						Vector3(point.x, ground + prop.y_offset * size, point.z)), lateral < corridor + reach])
					placement.reserve(point, radius)
				else:
					if not buffer.push(
						prop_index,
						point.x,
						ground + prop.y_offset * size,
						point.z,
						yaw,
						width,
						height,
						width,
						_scenery_cell(point.x, point.z, cell_size),
						SCENERY_CELL_SPAN
					):
						full = true
						break
					placement.reserve(point, radius)
				if prop.has_collider() and lateral < corridor + prop.collider_max_offset and not (prop.breakable and breakables_on):
					if prop.collider_spacing <= 0.0 or distance - last_collider[prop_index] > prop.collider_spacing:
						last_collider[prop_index] = distance
						trunks.append(float(kinds.find(prop)))
						trunks.append(point.x)
						trunks.append(ground + prop.y_offset * size)
						trunks.append(point.z)
						trunks.append(yaw)
						trunks.append(width)
						trunks.append(height)
				# Спутник (трава, папоротник) не имеет физики и не пишет тень.
				if not companion_indices.is_empty() and rng.randf() < prop.undergrowth_chance:
					var ux: float = point.x + rng.randf_range(-cfg.undergrowth_spread, cfg.undergrowth_spread)
					var uz: float = point.z + rng.randf_range(-cfg.undergrowth_spread, cfg.undergrowth_spread)
					# Сдвиг не должен выносить спутника на полотно или на соседний
					# виток трассы — иначе трава торчит из дороги.
					if not terrain_rect.has_point(Vector2(ux, uz)) or network.distance_to_road(ux, uz) < corridor + cfg.road_clearance:
						ux = point.x
						uz = point.z
					var gs: float = rng.randf_range(cfg.undergrowth_size.x, cfg.undergrowth_size.y)
					buffer.push(
						companion_indices[rng.randi_range(0, companion_indices.size() - 1)],
						ux,
						ground_height(ux, uz),
						uz,
						rng.randf_range(0.0, TAU),
						gs * cfg.undergrowth_width_factor,
						gs,
						gs * cfg.undergrowth_width_factor,
						_scenery_cell(ux, uz, cell_size),
						SCENERY_CELL_SPAN
					)
			# Второй независимый проход добавляет только траву, не меняя урну
			# крупных пропсов, цветов и грибов.
			var cover_zone: int = zone
			if cfg.spatial_biomes:
				# Трава следует биому точки у кромки коридора; пятна широкие,
				# поэтому зоной стороны можно аппроксимировать всю полосу.
				var cover_probe: Vector3 = center + side * ((corridor + minimum_offset * 2.0) * side_sign)
				cover_zone = cfg.biome_zone_at(cover_probe.x, cover_probe.z, zone)
			var biome: RallySceneryBiome = cfg.biome_for_zone(cover_zone)
			var biome_density: float = biome.cover_density if biome != null else 1.0
			for cover_pass in range(2):
				var cover_rng := RandomNumberGenerator.new()
				var seed_salt: int = 91753 if cover_pass == 0 else 489127
				cover_rng.seed = hash(Vector3i(roundi(distance * 100.0), int(side_sign), track.terrain_seed ^ seed_salt))
				var cover_pool: Array[RallyProp] = cover_pools[cover_zone] if cover_pass == 0 else grass_pools[cover_zone]
				var cover_density: float = cfg.ground_cover_density if cover_pass == 0 else (cfg.extra_grass_density if cfg.ground_cover_density > 0.0 else 0.0)
				if cover_pass == 0 and GameSettings.is_low_power_runtime():
					cover_density *= WEB_COVER_DENSITY_SCALE
				var scaled_attempts: float = float(cfg.ground_cover_attempts_per_step) * cover_density * density * biome_density * (0.2 + 0.8 * cluster)
				var cover_attempts: int = clampi(ceili(scaled_attempts), 0, cfg.max_attempts_per_step) if not cover_pool.is_empty() else 0
				var cover_chance: float = clampf(cfg.ground_cover_success_chance * scaled_attempts / float(maxi(1, cover_attempts)), 0.0, 1.0)
				for _cover_attempt in range(cover_attempts):
					if full:
						break
					if streamed and Time.get_ticks_usec() >= slice_deadline:
						await stream_clock.tick
						if not is_instance_valid(container) or not container.is_inside_tree():
							return
						slice_deadline = Time.get_ticks_usec() + STREAM_SLICE_USEC
					if cover_rng.randf() > cover_chance:
						continue
					var cover: RallyProp = library.pick_cover(cover_pool, cover_rng.randf())
					if cover == null:
						continue
					var near: float = minimum_offset if cover.min_offset < 0.0 else cover.min_offset
					near = maxf(near, cfg.road_clearance)
					var far: float = minf(cfg.max_offset, cover.max_offset) if cover.max_offset > 0.0 else cfg.max_offset
					if far < near:
						continue
					var cover_point: Vector3 = center + side * ((corridor + cover_rng.randf_range(near, far)) * side_sign)
					cover_point += dir * cover_rng.randf_range(-jitter, jitter)
					if not terrain_rect.has_point(Vector2(cover_point.x, cover_point.z)):
						continue
					if network.distance_to_road(cover_point.x, cover_point.z) < corridor + cfg.road_clearance:
						continue
					if biome != null and cover_rng.randf() > biome.density_at(cover_point.x, cover_point.z, track.terrain_seed):
						continue
					var ground: float = ground_height(cover_point.x, cover_point.z)
					if ground < cover.cover_altitude.x or ground > cover.cover_altitude.y:
						continue
					# Центральная разность на метре, не наклон самой дороги.
					var dx: float = ground_height(cover_point.x + 0.5, cover_point.z) - ground_height(cover_point.x - 0.5, cover_point.z)
					var dz: float = ground_height(cover_point.x, cover_point.z + 0.5) - ground_height(cover_point.x, cover_point.z - 0.5)
					if rad_to_deg(atan(Vector2(dx, dz).length())) > cover.cover_max_slope:
						continue
					var size: float = cover_rng.randf_range(cover.size.x, cover.size.y)
					if biome != null:
						size *= cover_rng.randf_range(biome.cover_size.x, biome.cover_size.y)
					var width: float = size * cover_rng.randf_range(cover.width_jitter.x, cover.width_jitter.y)
					var height: float = size * cover_rng.randf_range(cover.height_jitter.x, cover.height_jitter.y)
					var radius: float = clampf(cover.placement_radius * maxf(width, height), 0.2, 12.0)
					if not placement.has_space(cover_point, radius) or not cover_placement.has_space(cover_point, radius):
						continue
					var yaw: float = cover_rng.randf_range(0.0, TAU) if cover.random_yaw else 0.0
					if cover.align_to_road:
						yaw = atan2(-dir.z, dir.x)
					if not buffer.push(kinds.find(cover), cover_point.x, ground + cover.y_offset * size,
						cover_point.z, yaw, width, height, width,
						_scenery_cell(cover_point.x, cover_point.z, cell_size), SCENERY_CELL_SPAN):
						full = true
						break
					# Трава не вытесняет крупные объекты следующих шагов трассы.
					cover_placement.reserve(cover_point, radius)

		if full:
			break
		step_count += 1
		attempts_since_yield += attempt_count * 2 + cfg.ground_cover_attempts_per_step * ceili((cfg.ground_cover_density + cfg.extra_grass_density) * density) * 2
		if light and not streamed and attempts_since_yield >= cfg.progress_attempts_per_frame:
			attempts_since_yield = 0
			_report_progress(lerpf(0.90, 0.97, minf(1.0, float(step_count) / total_steps)), "Лес, камни и знаки…")
			await get_tree().process_frame
		distance += step
	if chunk_parent == null:
		_prop_mesh_cache.clear()
	if streamed:
		await stream_clock.tick
		if not is_instance_valid(container) or not container.is_inside_tree():
			return
	await _build_scenery_multimeshes(container, buffer, kinds, cell_size, corridor, streamed, stream_clock)
	if streamed:
		await stream_clock.tick
		if not is_instance_valid(container) or not container.is_inside_tree():
			return
	await _add_prop_colliders(container, trunks, kinds, cell_size, streamed, stream_clock)
	if not breakable_items.is_empty() and is_instance_valid(container) and container.is_inside_tree():
		_add_breakable_scenery(container, breakable_items)
	if streamed:
		await stream_clock.tick
		if not is_instance_valid(container) or not container.is_inside_tree():
			return
	await _spawn_corner_signs(container, distance_start, distance_end, streamed, stream_clock)


## Номер пространственной ячейки MultiMesh (часть ключа группы).
func _scenery_cell(x: float, z: float, cell_size: float) -> int:
	var cx: int = clampi(floori(x / cell_size) + SCENERY_CELL_BIAS, 0, SCENERY_CELL_WIDTH - 1)
	var cz: int = clampi(floori(z / cell_size) + SCENERY_CELL_BIAS, 0, SCENERY_CELL_WIDTH - 1)
	return cz * SCENERY_CELL_WIDTH + cx


## Разложить объекты по группам «вид + ячейка» и собрать из каждой MultiMesh.
func _build_scenery_multimeshes(
	container: Node3D,
	buffer: SceneryBuffer,
	kinds: Array[RallyProp],
	cell_size: float,
	corridor: float,
	streamed: bool = false,
	stream_clock = null
) -> void:
	if buffer == null or buffer.count <= 0:
		return
	var cfg := s_settings()
	var shadow_limit: float = corridor + cfg.scenery_shadow_max_offset
	var slice_deadline: int = Time.get_ticks_usec() + STREAM_SLICE_USEC
	var groups: Dictionary = {}
	for i in range(buffer.count):
		var key: int = buffer.keys[i]
		if not groups.has(key):
			groups[key] = []
		(groups[key] as Array).append(i)
		if streamed and i % 32 == 31 and Time.get_ticks_usec() >= slice_deadline:
			await stream_clock.tick
			if not is_instance_valid(container) or not container.is_inside_tree():
				return
			slice_deadline = Time.get_ticks_usec() + STREAM_SLICE_USEC
	var meshes: Array = []
	meshes.resize(kinds.size())
	var roots: Array = []
	roots.resize(kinds.size())
	for key in groups:
		if streamed and Time.get_ticks_usec() >= slice_deadline:
			await stream_clock.tick
			if not is_instance_valid(container) or not container.is_inside_tree():
				return
			slice_deadline = Time.get_ticks_usec() + STREAM_SLICE_USEC
		# Ключ ячейки упакован как prop_index * SPAN + cell: деление целое.
		@warning_ignore("integer_division")
		var prop_index: int = int(key) / SCENERY_CELL_SPAN
		var cell: int = int(key) % SCENERY_CELL_SPAN
		if prop_index < 0 or prop_index >= kinds.size():
			continue
		if meshes[prop_index] == null:
			meshes[prop_index] = _bake_prop_mesh(kinds[prop_index])
		var mesh: Mesh = meshes[prop_index] as Mesh
		if mesh == null:
			continue
		if roots[prop_index] == null:
			var kind_root := Node3D.new()
			kind_root.name = (kinds[prop_index] as RallyProp).group_name()
			container.add_child(kind_root)
			roots[prop_index] = kind_root
		var parent: Node3D = roots[prop_index] as Node3D
		var indices: Array = groups[key] as Array
		var multimesh := MultiMesh.new()
		multimesh.transform_format = MultiMesh.TRANSFORM_3D
		multimesh.use_colors = true
		multimesh.mesh = mesh
		multimesh.instance_count = indices.size()
		# Своя система отсчёта у ячейки: float не «плывёт» на краю карты.
		var chunk_origin := Vector3.ZERO
		for i in indices:
			var o: int = int(i) * SceneryBuffer.STRIDE
			chunk_origin += Vector3(buffer.data[o], buffer.data[o + 1], buffer.data[o + 2])
		chunk_origin /= float(indices.size())
		for n in range(indices.size()):
			var o2: int = int(indices[n]) * SceneryBuffer.STRIDE
			var world := Vector3(buffer.data[o2], buffer.data[o2 + 1], buffer.data[o2 + 2])
			var item_basis := Basis(Vector3.UP, buffer.data[o2 + 3]) * Basis.from_scale(
				Vector3(buffer.data[o2 + 4], buffer.data[o2 + 5], buffer.data[o2 + 6])
			)
			multimesh.set_instance_transform(n, Transform3D(item_basis, world - chunk_origin))
			var shade: float = cfg.scenery_shade_base + cfg.scenery_shade_spread * TrackConfigType.hash_noise(world.x, world.z)
			multimesh.set_instance_color(n, Color(shade, shade, shade, 1.0))
			if streamed and n % 16 == 15 and Time.get_ticks_usec() >= slice_deadline:
				await stream_clock.tick
				if not is_instance_valid(container) or not container.is_inside_tree():
					return
				slice_deadline = Time.get_ticks_usec() + STREAM_SLICE_USEC
		var instance := MultiMeshInstance3D.new()
		var cell_x: int = (cell % SCENERY_CELL_WIDTH) - SCENERY_CELL_BIAS
		@warning_ignore("integer_division")
		var cell_z: int = (cell / SCENERY_CELL_WIDTH) - SCENERY_CELL_BIAS
		instance.name = "Cell_%d_%d" % [cell_x, cell_z]
		instance.position = chunk_origin
		instance.multimesh = multimesh
		instance.lod_bias = cfg.scenery_lod_bias
		# Мелочи исчезают раньше крупных, с запасом на радиус ячейки.
		var small: bool = (kinds[prop_index] as RallyProp).small or (kinds[prop_index] as RallyProp).ground_cover
		var ranges: Vector2 = _scenery_range(cfg.scenery_range_large, cfg.scenery_range_small)
		instance.visibility_range_end = ranges.y if small else ranges.x
		instance.visibility_range_end_margin = cfg.scenery_range_margin
		instance.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		# Дальний лес тень не пишет: за туманом его всё равно не разобрать,
		# а теневой проход при плотности ×30 стоит дорого.
		var centre_x: float = (float(cell_x) + 0.5) * cell_size
		var centre_z: float = (float(cell_z) + 0.5) * cell_size
		if small or network.distance_to_road(centre_x, centre_z) > shadow_limit:
			instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		parent.add_child(instance)


## Коллизии крупных пропсов там, где вид это разрешил. Форма — из
## библиотеки (цилиндр ствола, фигуры сцены, коробка/цилиндр/сфера по
## габаритам меша), с масштабом экземпляра. Фигуры одного размера — общий
## ресурс, кладутся прямо в физический сервер: одно тело на ячейку и ни
## одного узла на дерево, поэтому даже плотный лес собирается быстро.
func _add_prop_colliders(parent: Node3D, trunks: PackedFloat32Array, kinds: Array[RallyProp], cell_size: float, streamed: bool = false, stream_clock = null) -> void:
	if trunks.is_empty():
		return
	var bodies: Dictionary = {}
	var slice_deadline: int = Time.get_ticks_usec() + STREAM_SLICE_USEC
	@warning_ignore("integer_division")
	for i in range(trunks.size() / COLLIDER_STRIDE):
		if streamed and i % 16 == 15 and Time.get_ticks_usec() >= slice_deadline:
			await stream_clock.tick
			if not is_instance_valid(parent) or not parent.is_inside_tree():
				return
			slice_deadline = Time.get_ticks_usec() + STREAM_SLICE_USEC
		var o: int = i * COLLIDER_STRIDE
		var kind: int = int(trunks[o])
		if kind < 0 or kind >= kinds.size():
			continue
		var entries: Array = PropCollision.entries_for(kinds[kind])
		if entries.is_empty():
			continue
		var x: float = trunks[o + 1]
		var z: float = trunks[o + 3]
		var key: int = _scenery_cell(x, z, cell_size)
		if not bodies.has(key):
			var body := StaticBody3D.new()
			body.name = "Trunks_%d" % key
			body.collision_layer = 2 # Препятствия кузова, но не опора подвески.
			body.collision_mask = 0
			parent.add_child(body)
			bodies[key] = body
		var xform := Transform3D(Basis(Vector3.UP, trunks[o + 4]) * Basis.from_scale(
			Vector3(trunks[o + 5], trunks[o + 6], trunks[o + 5])), Vector3(x, trunks[o + 2], z))
		PropCollision.add_instance(bodies[key] as StaticBody3D, entries, xform)


## Разрушаемые пропсы случайной обстановки (дощатые заборы, щиты): один узел
## BreakableProps на контейнер — MultiMesh на вид и датчики у дороги.
func _add_breakable_scenery(container: Node3D, items: Array) -> void:
	var manager := BreakableProps.new()
	manager.name = "Breakables"
	manager.setup(s_breakables())
	var kind_of: Dictionary = {}
	var cfg := s_settings()
	for item in items:
		var prop: RallyProp = item[0]
		if not kind_of.has(prop):
			var breakable_ranges: Vector2 = _scenery_range(cfg.scenery_range_large, cfg.scenery_range_small)
			var range_end: float = breakable_ranges.y if prop.small else breakable_ranges.x
			kind_of[prop] = manager.add_kind(prop, _bake_prop_mesh(prop), range_end, not prop.small)
		manager.add_instance(int(kind_of[prop]), item[1], bool(item[2]))
	container.add_child(manager)
	manager.finalize()


## Запечь сцену пропса в один ArrayMesh: по поверхности на каждый материал.
##
## Меши складываются со своими трансформами, поэтому правка сцены в редакторе
## (меши, материалы, сдвиги, поворот бревна) полностью определяет вид объекта
## в заезде. Результат кешируется на время одной сборки обстановки.
func _bake_prop_mesh(prop: RallyProp) -> Mesh:
	if prop == null or prop.scene == null:
		return null
	var cache_key: String = "%d|%d|%d" % [prop.scene.get_instance_id(), 1 if s_scenery().ps1_filter else 0, 1 if s_settings().scenery_lod_enabled else 0]
	if _prop_mesh_cache.has(cache_key):
		return _prop_mesh_cache[cache_key] as Mesh
	var root := prop.scene.instantiate() as Node3D
	var mesh := ArrayMesh.new()
	if root != null:
		var materials: Array = []
		var groups: Array = []
		_collect_prop_surfaces(root, materials, groups, Transform3D())
		var mid_materials: Array = []
		var mid_groups: Array = []
		var far_materials: Array = []
		var far_groups: Array = []
		if s_settings().scenery_lod_enabled and PropLOD.has_reducible_primitive(root):
			_collect_prop_surfaces(root, mid_materials, mid_groups, Transform3D(), 1)
			_collect_prop_surfaces(root, far_materials, far_groups, Transform3D(), 2)
		for g in range(materials.size()):
			var group: Array = groups[g] as Array
			var surface: Array = []
			surface.resize(Mesh.ARRAY_MAX)
			surface[Mesh.ARRAY_VERTEX] = group[0]
			surface[Mesh.ARRAY_NORMAL] = group[1]
			surface[Mesh.ARRAY_TEX_UV] = group[2]
			surface[Mesh.ARRAY_INDEX] = group[3]
			var lods := {}
			if g < mid_groups.size() and g < far_groups.size() and mid_materials[g] == materials[g] and far_materials[g] == materials[g]:
				var bounds := AABB((group[0] as PackedVector3Array)[0], Vector3.ZERO)
				for vertex in group[0]:
					bounds = bounds.expand(vertex)
				var lod_scale: float = maxf(bounds.size.x, maxf(bounds.size.y, bounds.size.z))
				var mid_surface := _prop_group_surface(mid_groups[g])
				var far_surface := _prop_group_surface(far_groups[g])
				var combined: Dictionary = PropLOD.surface_with_lods(surface, mid_surface, far_surface, lod_scale)
				surface = combined["arrays"]
				lods = combined["lods"]
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, surface, [], lods)
			var material = materials[g]
			if material != null:
				material = (material as Material).duplicate()
			if material is BaseMaterial3D and s_scenery().ps1_filter:
				(material as BaseMaterial3D).texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS
			mesh.surface_set_material(g, material)
		root.free()
	_prop_mesh_cache[cache_key] = mesh
	return mesh


## Собрать все MeshInstance3D пропса в группы по материалу, приведя вершины
## и нормали к системе координат корня сцены.
##
## Трансформы накапливаются вручную, а не через global_transform: сцена
## инстанцируется ВНЕ дерева, где «мировой» трансформ либо не посчитан, либо
## вовсе недоступен.
func _collect_prop_surfaces(node: Node, materials: Array, groups: Array, parent_xform: Transform3D, level: int = 0) -> void:
	if node == null:
		return
	var xform: Transform3D = parent_xform
	if node is Node3D:
		xform = parent_xform * (node as Node3D).transform
	if node is MeshInstance3D:
		var instance := node as MeshInstance3D
		var source: Mesh = instance.mesh
		if source != null:
			source = PropLOD.primitive_at_level(source, level)
			var normal_basis: Basis = xform.basis.inverse().transposed()
			for s in range(source.get_surface_count()):
				var arrays: Array = source.surface_get_arrays(s)
				var vertices := PackedVector3Array()
				if arrays[Mesh.ARRAY_VERTEX] is PackedVector3Array:
					vertices = arrays[Mesh.ARRAY_VERTEX]
				if vertices.is_empty():
					continue
				var source_normals := PackedVector3Array()
				if arrays[Mesh.ARRAY_NORMAL] is PackedVector3Array:
					source_normals = arrays[Mesh.ARRAY_NORMAL]
				var source_uvs := PackedVector2Array()
				if arrays[Mesh.ARRAY_TEX_UV] is PackedVector2Array:
					source_uvs = arrays[Mesh.ARRAY_TEX_UV]
				var source_indices := PackedInt32Array()
				if arrays[Mesh.ARRAY_INDEX] is PackedInt32Array:
					source_indices = arrays[Mesh.ARRAY_INDEX]
				var material = instance.get_active_material(s)
				var slot: int = materials.find(material)
				if slot < 0:
					slot = materials.size()
					materials.append(material)
					groups.append([
						PackedVector3Array(),
						PackedVector3Array(),
						PackedVector2Array(),
						PackedInt32Array(),
					])
				var group: Array = groups[slot] as Array
				var shifted: PackedVector3Array = group[0] as PackedVector3Array
				var normals_out: PackedVector3Array = group[1] as PackedVector3Array
				var uvs_out: PackedVector2Array = group[2] as PackedVector2Array
				var indices_out: PackedInt32Array = group[3] as PackedInt32Array
				var base: int = shifted.size()
				var has_normals: bool = source_normals.size() == vertices.size()
				var has_uvs: bool = source_uvs.size() == vertices.size()
				for v in range(vertices.size()):
					shifted.append(xform * vertices[v])
					normals_out.append(
						(normal_basis * (source_normals[v] if has_normals else Vector3.UP)).normalized()
					)
					uvs_out.append(source_uvs[v] if has_uvs else Vector2.ZERO)
				if source_indices.is_empty():
					for v2 in range(vertices.size()):
						indices_out.append(base + v2)
				else:
					for idx in source_indices:
						indices_out.append(base + int(idx))
				group[0] = shifted
				group[1] = normals_out
				group[2] = uvs_out
				group[3] = indices_out
	for child in node.get_children():
		_collect_prop_surfaces(child, materials, groups, xform, level)


func _prop_group_surface(group: Array) -> Array:
	var surface: Array = []
	surface.resize(Mesh.ARRAY_MAX)
	surface[Mesh.ARRAY_VERTEX] = group[0]
	surface[Mesh.ARRAY_NORMAL] = group[1]
	surface[Mesh.ARRAY_TEX_UV] = group[2]
	surface[Mesh.ARRAY_INDEX] = group[3]
	return surface


## После загрузки сцены включаем те же LOD у обычных ручных узлов. В редакторе
## исходные ресурсы и сцены не изменяются и не засоряют Undo/сохранение.
func _setup_authored_prop_lods() -> void:
	var pending: Array[Node] = []
	for root_name in ["StudioProps", "ManualProps", "Props"]:
		var prop_root := get_node_or_null(root_name)
		if prop_root != null:
			pending.append(prop_root)
	var processed := 0
	while not pending.is_empty():
		var node: Node = pending.pop_back()
		if not is_instance_valid(node):
			continue
		for child in node.get_children():
			pending.append(child)
		if node is MeshInstance3D:
			var visual := node as MeshInstance3D
			var source := visual.mesh
			if source != null and visual.skin == null:
				if not _authored_lod_cache.has(source):
					_authored_lod_cache[source] = PropLOD.mesh_with_lods(source)
				var optimized: Mesh = _authored_lod_cache[source]
				if optimized != source:
					visual.mesh = optimized
				visual.lod_bias = s_settings().scenery_lod_bias
		processed += 1
		if processed % 128 == 0 and is_inside_tree():
			await get_tree().process_frame
			if not is_inside_tree():
				return


## Совместимость: запечённый меш обстановки по id вида (ель, куст, валун, …).
func _make_scenery_mesh(kind: String) -> Mesh:
	return _bake_prop_mesh(s_props().by_id(kind))


func _spawn_corner_signs(parent: Node3D, distance_start: float = 0.0, distance_end: float = -1.0, streamed: bool = false, stream_clock = null) -> void:
	var cfg := s_spawn()
	if not cfg.corner_signs:
		return
	var threshold: float = deg_to_rad(cfg.corner_turn_threshold_deg)
	var last_sign: float = -10000.0
	var distance: float = maxf(cfg.corner_sign_start, ceilf(distance_start / 12.0) * 12.0)
	var end: float = network.total_length - cfg.corner_sign_end if distance_end < 0.0 else minf(distance_end, network.total_length - cfg.corner_sign_end)
	var slice_deadline: int = Time.get_ticks_usec() + STREAM_SLICE_USEC
	while distance < end:
		if streamed and Time.get_ticks_usec() >= slice_deadline:
			await stream_clock.tick
			if not is_instance_valid(parent) or not parent.is_inside_tree():
				return
			slice_deadline = Time.get_ticks_usec() + STREAM_SLICE_USEC
		var turn: float = _turn_ahead(distance, cfg.corner_lookahead)
		if absf(turn) > threshold and distance - last_sign > cfg.corner_sign_spacing:
			var center: Vector3 = network.point_at(distance)
			var dir: Vector3 = network.direction_at(distance)
			var side := Vector3(dir.z, 0.0, -dir.x)
			# side указывает в сторону роста heading, наружу поворота —
			# противоположная сторона.
			var outer: float = -1.0 if turn > 0.0 else 1.0
			var point: Vector3 = center + side * (outer * (track.half_width_at(distance) + track.road_shoulder + cfg.corner_sign_lateral))
			var sign_node: Node3D = RoadSignScene.instantiate()
			sign_node.position = Vector3(point.x, ground_height(point.x, point.z), point.z)
			sign_node.rotation.y = atan2(-dir.x, -dir.z) + deg_to_rad(cfg.corner_sign_yaw_offset)
			sign_node.scale = Vector3.ONE * cfg.corner_sign_scale
			parent.add_child(sign_node)
			last_sign = distance
		distance += 12.0


## Повороты трассы по RallyRouteAnalysis (тот же счёт, что в редакторе
## трассы): вход, угол, радиус, severity 1..6. Кешируется на сборку мира.
func _get_dressing_corners() -> Array:
	if _dressing_corners_ready:
		return _dressing_corners
	_dressing_corners_ready = true
	if network == null or network.total_length < 100.0:
		return _dressing_corners
	var step: float = 10.0
	var count: int = int(network.total_length / step) + 1
	var points := PackedVector3Array()
	var distances := PackedFloat32Array()
	points.resize(count)
	distances.resize(count)
	for i in range(count):
		var d: float = minf(float(i) * step, network.total_length)
		points[i] = network.point_at(d)
		distances[i] = d
	var samples: Dictionary = {"points": points, "distances": distances, "length": network.total_length, "step": step}
	_dressing_corners = RouteAnalysis.find_corners(samples, 45.0, 4.0, 28.0, 170.0)
	return _dressing_corners


## Точка оформления: осевая + боковой отступ. Возвращает [позиция на земле,
## направление трассы, боковой вектор].
func _dressing_frame(distance: float, lateral: float, side_sign: float) -> Array:
	var clamped: float = clampf(distance, 0.0, network.total_length)
	var center: Vector3 = network.point_at(clamped)
	var dir: Vector3 = network.direction_at(clamped)
	var side := Vector3(dir.z, 0.0, -dir.x)
	var point: Vector3 = center + side * (lateral * side_sign)
	return [Vector3(point.x, ground_height(point.x, point.z), point.z), dir, side]


func _dressing_material(color: Color, emission: float = 0.0, unshaded: bool = false) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.9
	if unshaded:
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	if color.a < 0.999:
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.cull_mode = BaseMaterial3D.CULL_DISABLED
	if emission > 0.0:
		material.emission_enabled = true
		material.emission = Color(color.r, color.g, color.b, 1.0)
		material.emission_energy_multiplier = emission
	return material


## Поставить РЕДАКТИРУЕМУЮ сцену пропса из библиотеки (scenes/props/*.tscn)
## по её id. Оформление спецучастка собирается только из таких сцен: код
## отвечает за место и поворот, а внешний вид правится в редакторе сцен.
func _place_prop(container: Node3D, prop_id: String, pos: Vector3, yaw: float, visual_only: bool = false) -> Node3D:
	var prop: RallyProp = s_props().by_id(prop_id)
	if prop == null or prop.scene == null:
		push_warning("RallyStage: нет сцены пропса '%s' в библиотеке" % prop_id)
		return null
	var node := prop.scene.instantiate() as Node3D
	if node == null:
		return null
	node.position = pos
	node.rotation.y = yaw
	if visual_only:
		_strip_static_bodies(node)
		container.add_child(node)
		return node
	container.add_child(node)
	if prop.breakable and s_breakables().enabled:
		# Конус, табличка, щит: неподвижное тело из сцены убираем — пропс
		# сносится целиком или на детали (датчик ловит машину).
		_strip_static_bodies(node)
		_dressing_breakables(container).add_node(prop, node)
	elif prop.wants_placed_collider() and not _has_static_body(node):
		# У сцены нет своего тела — форма из библиотеки (без узла на фигуру).
		var body: StaticBody3D = PropCollision.make_body("PropCollision")
		node.add_child(body)
		PropCollision.add_instance(body, PropCollision.entries_for(prop), Transform3D.IDENTITY)
	return node


## Узел разрушаемых пропсов контейнера оформления (создаётся по требованию,
## собирается сам в конце кадра).
func _dressing_breakables(container: Node3D) -> BreakableProps:
	var existing := container.get_node_or_null("Breakables") as BreakableProps
	if existing != null:
		return existing
	var manager := BreakableProps.new()
	manager.name = "Breakables"
	manager.setup(s_breakables())
	container.add_child(manager)
	return manager


func _has_static_body(node: Node) -> bool:
	if node is StaticBody3D:
		return true
	for child in node.get_children():
		if _has_static_body(child):
			return true
	return false


func _strip_static_bodies(node: Node) -> void:
	for child in node.get_children():
		if child is StaticBody3D:
			node.remove_child(child)
			child.free()
		else:
			_strip_static_bodies(child)


## MultiMesh из ЗАПЕЧЁННОЙ сцены пропса (как весь остальной лес): сотни
## колышков/столбов — один узел, а меш и материалы берутся из .tscn.
func _dressing_multimesh(container: Node3D, mesh_name: String, prop_id: String, transforms: Array, colors: Array) -> void:
	if transforms.is_empty():
		return
	var prop: RallyProp = s_props().by_id(prop_id)
	var mesh: Mesh = _bake_prop_mesh(prop) if prop != null else null
	if mesh == null:
		return
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = not colors.is_empty()
	multimesh.mesh = mesh
	multimesh.instance_count = transforms.size()
	for i in range(transforms.size()):
		multimesh.set_instance_transform(i, transforms[i])
		if not colors.is_empty():
			multimesh.set_instance_color(i, colors[i])
	var instance := MultiMeshInstance3D.new()
	instance.name = mesh_name
	instance.multimesh = multimesh
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	container.add_child(instance)
	# Камни, стенки берега, столбы ЛЭП: та же форма, что у пропса в
	# библиотеке, одним телом на весь набор (без узла на экземпляр).
	var entries: Array = PropCollision.entries_for(prop) if prop.wants_placed_collider() else []
	if entries.is_empty():
		return
	var body: StaticBody3D = PropCollision.make_body(mesh_name + "Collision")
	instance.add_child(body)
	for i in range(transforms.size()):
		PropCollision.add_instance(body, entries, transforms[i])


## Оформление спецучастка на отрезке трассы: дощатый забор на внешнем
## радиусе опасных поворотов, тормозные таблички, следы шин и грязь на апексах, зрительские
## лагеря, ЛЭП, туман в низинах, домик лесника и разбитая машина соперника.
## Вызывается и для всей трассы сразу, и по чанкам стриминга (отрезками).
## Immutable route-wide placement metadata, shared by all 128 m chunks.
## Invalidated on rebuild, including a new route/seed in the editor.
func _prepare_dressing_plan() -> void:
	if _dressing_plan_ready or network == null or not s_spawn().stage_dressing:
		return
	_dressing_plan_ready = true
	var cfg := s_spawn()
	var corners: Array = _get_dressing_corners()
	_dressing_spectators = StageDressing.select_spectator_corners(corners, cfg.spectator_spacing, cfg.spectator_max_spots)
	_dressing_powerlines = StageDressing.powerline_ranges(network.total_length, track.terrain_seed)
	_dressing_arm_height = _power_pole_arm_height() if not _dressing_powerlines.is_empty() else 0.0
	var samples: Dictionary = _dressing_samples()
	_dressing_fog = StageDressing.fog_distances(samples.get("points", PackedVector3Array()), samples.get("distances", PackedFloat32Array()), 420.0, 6)
	if cfg.roadside_fans:
		_dressing_fans = StageDressing.roadside_fans(
			network.total_length, track.terrain_seed, cfg.roadside_fan_spacing, cfg.roadside_fan_max,
			{
				"start_margin": cfg.roadside_fan_start_margin,
				"end_margin": cfg.roadside_fan_end_margin,
				"keep_chance": cfg.roadside_fan_keep_chance,
				"spacing_scale": cfg.roadside_fan_spacing_scale,
				"both_sides_chance": cfg.roadside_fan_both_sides_chance,
				"both_offset": cfg.roadside_fan_both_offset,
				"eager_chance": cfg.roadside_fan_eager_chance,
				"tarmac_chance": cfg.roadside_fan_tarmac_chance,
				"inset": cfg.roadside_fan_inset,
				"eager_inset": cfg.roadside_fan_eager_inset,
				"tarmac_inset": cfg.roadside_fan_tarmac_inset,
				"other_inset": cfg.roadside_fan_other_inset,
				"other_eager_inset": cfg.roadside_fan_other_eager_inset,
				"other_eager_chance": cfg.roadside_fan_other_eager_chance,
			}
		)


func _spawn_stage_dressing(distance_start: float = 0.0, distance_end: float = -1.0, chunk_parent: Node3D = null, stream_clock = null) -> void:
	if generated == null or network == null or not s_spawn().stage_dressing:
		return
	_prepare_dressing_plan()
	var cfg := s_spawn()
	var container := Node3D.new()
	container.name = "StageDressing"
	(generated if chunk_parent == null else chunk_parent).add_child(container)
	var end: float = network.total_length - 40.0 if distance_end < 0.0 else minf(distance_end, network.total_length - 40.0)
	var corridor: float = corridor_half()
	var slice_deadline: int = Time.get_ticks_usec() + STREAM_SLICE_USEC
	var corners: Array = _get_dressing_corners()
	for corner in corners:
		if stream_clock != null and Time.get_ticks_usec() >= slice_deadline:
			await stream_clock.tick
			if not is_instance_valid(container) or not container.is_inside_tree():
				return
			slice_deadline = Time.get_ticks_usec() + STREAM_SLICE_USEC
		var entry: float = float(corner.get("distance", 0.0))
		var severity: int = int(corner.get("severity", 6))
		var direction_sign: float = 1.0 if int(corner.get("direction", 1)) > 0 else -1.0
		var outer_sign: float = -direction_sign
		# Тормозные таблички 150/100/50 перед крутыми поворотами.
		if severity <= 3:
			for marker_distance in StageDressing.braking_marker_distances(entry, network.total_length):
				if marker_distance < distance_start or marker_distance >= end:
					continue
				var back: float = entry - marker_distance
				var frame: Array = _dressing_frame(marker_distance, corridor + 1.1, 1.0)
				var pos: Vector3 = frame[0]
				var dir: Vector3 = frame[1]
				var yaw: float = atan2(-dir.x, -dir.z)
				var marker: Node3D = _place_prop(container, "braking_marker", pos, yaw)
				if marker != null:
					var number := marker.get_node_or_null("Number") as Label3D
					if number != null:
						number.text = str(int(round(back)))
		# Отсечение куска: забор может тянуться дальше лент, поэтому берём
		# максимум из его длины и прежних 55 м.
		if entry + maxf(55.0, cfg.corner_fence_after) < distance_start or entry - 15.0 >= end:
			continue
		# Жирные следы торможения/заноса и грязь с внутреннего апекса.
		if severity <= 3:
			_dressing_skid_marks(container, entry - 70.0, entry + 12.0, distance_start, end)
			var apex_frame: Array = _dressing_frame(entry + 28.0, corridor - 1.4, direction_sign)
			var apex_pos: Vector3 = apex_frame[0]
			_place_prop(container, "mud_patch", Vector3(apex_pos.x, height_at(apex_pos.x, apex_pos.z) + 0.05, apex_pos.z), 0.0)
		# Дощатый забор по внешнему радиусу опасного поворота. Секции тянутся
		# между соседними точками грунта, как у отбойника, поэтому получается
		# одна непрерывная линия — без «трёх кусков» с видимыми стыками, как
		# было у лент на колышках и оранжевых сеток.
		if severity <= 2:
			_dressing_corner_fence(container, entry, outer_sign, distance_start, end)
	# Зрительские лагеря на внешних радиусах выбранных поворотов.
	var spectator_corners: Array = _dressing_spectators
	for spot_index in range(spectator_corners.size()):
		if stream_clock != null and Time.get_ticks_usec() >= slice_deadline:
			await stream_clock.tick
			if not is_instance_valid(container) or not container.is_inside_tree():
				return
			slice_deadline = Time.get_ticks_usec() + STREAM_SLICE_USEC
		var corner: Dictionary = spectator_corners[spot_index]
		var entry: float = float(corner.get("distance", 0.0))
		if entry < distance_start or entry >= end:
			continue
		var direction_sign: float = 1.0 if int(corner.get("direction", 1)) > 0 else -1.0
		var outer_sign: float = -direction_sign
		var frame: Array = _dressing_frame(entry + 20.0, corridor + 9.0, outer_sign)
		var pos: Vector3 = frame[0]
		var side: Vector3 = frame[2]
		var to_road: Vector3 = -side * outer_sign
		var crowd_node: Node3D = _place_prop(container, "spectator_crowd", pos, atan2(-to_road.x, -to_road.z))
		if crowd_node != null:
			crowd_node.name = "Spectators_%02d" % spot_index
			var crowd := crowd_node as SpectatorCrowd
			# spectator_crowd.gd — не @tool: в редакторе его инстанс является
			# placeholder'ом и любой вызов метода даёт ошибку. Сцена уже
			# содержит дефолтную расстановку зрителей для превью.
			if crowd != null and not Engine.is_editor_hint():
				crowd.setup(self, track.terrain_seed + spot_index * 131, cfg.spectator_crowd_size, spot_index % 2 == 0)
		if spot_index % 3 == 1:
			var car_frame: Array = _dressing_frame(entry + 26.0, corridor + 13.0, outer_sign)
			var car_pos: Vector3 = car_frame[0]
			var car_dir: Vector3 = car_frame[1]
			_place_prop(container, "parked_car", car_pos + Vector3(0, 0.05, 0), atan2(car_dir.x, car_dir.z))
	# Болельщики на бровке: стоят по бокам, самые храбрые — почти на полотне.
	if cfg.roadside_fans:
		var fans: Array = _dressing_fans
		for fan_index in range(fans.size()):
			if stream_clock != null and Time.get_ticks_usec() >= slice_deadline:
				await stream_clock.tick
				if not is_instance_valid(container) or not container.is_inside_tree():
					return
				slice_deadline = Time.get_ticks_usec() + STREAM_SLICE_USEC
			var fan: Dictionary = fans[fan_index]
			var fan_distance: float = float(fan.get("distance", 0.0))
			if fan_distance < distance_start or fan_distance >= end:
				continue
			var fan_side: float = float(fan.get("side", 1.0))
			var fan_inset: float = float(fan.get("inset", 0.8))
			var fan_eager: bool = bool(fan.get("eager", false))
			var fan_frame: Array = _dressing_frame(fan_distance, corridor + fan_inset, fan_side)
			var fan_pos: Vector3 = fan_frame[0]
			var fan_side_vec: Vector3 = fan_frame[2]
			var toward_road: Vector3 = -fan_side_vec * fan_side
			toward_road.y = 0.0
			var fan_node: Node3D = _place_prop(
				container, "spectator_person", fan_pos, atan2(-toward_road.x, -toward_road.z)
			)
			if fan_node != null:
				fan_node.name = "RoadsideFan_%03d" % fan_index
				if fan_node.has_method("setup"):
					fan_node.call("setup", self, fan_eager, toward_road)
	# Линия ЛЭП: столбы с перекладинами и провисшие провода.
	for line_range in _dressing_powerlines:
		if stream_clock != null and Time.get_ticks_usec() >= slice_deadline:
			await stream_clock.tick
			if not is_instance_valid(container) or not container.is_inside_tree():
				return
			slice_deadline = Time.get_ticks_usec() + STREAM_SLICE_USEC
		var range_start: float = float(line_range.get("start", 0.0))
		var range_end: float = float(line_range.get("end", 0.0))
		if range_end < distance_start or range_start >= end:
			continue
		var line_side: float = float(line_range.get("side", 1.0))
		var pole_transforms: Array = []
		var tops: Array = []
		var arm_height: float = _dressing_arm_height
		var d: float = maxf(range_start, distance_start)
		while d <= minf(range_end, end):
			var frame: Array = _dressing_frame(d, corridor + 7.5, line_side)
			var pos: Vector3 = frame[0]
			var dir: Vector3 = frame[1]
			var yaw: float = atan2(dir.x, dir.z)
			pole_transforms.append(Transform3D(Basis(Vector3.UP, yaw), pos))
			tops.append(pos + Vector3(0, arm_height, 0))
			d += 42.0
		_dressing_multimesh(container, "PowerlinePoles", "power_pole", pole_transforms, [])
		_dressing_wires(container, tops)
	# Пятна тумана, стелющиеся над полотном в низинах.
	for fog_distance in _dressing_fog:
		if stream_clock != null and Time.get_ticks_usec() >= slice_deadline:
			await stream_clock.tick
			if not is_instance_valid(container) or not container.is_inside_tree():
				return
			slice_deadline = Time.get_ticks_usec() + STREAM_SLICE_USEC
		if fog_distance < distance_start or fog_distance >= end:
			continue
		for layer in range(3):
			var frame: Array = _dressing_frame(fog_distance + float(layer - 1) * 14.0, 0.0, 1.0)
			var pos: Vector3 = frame[0]
			var dir: Vector3 = frame[1]
			var fog: Node3D = _place_prop(container, "fog_patch", Vector3(pos.x, height_at(pos.x, pos.z) + 0.8 + float(layer) * 0.45, pos.z), atan2(dir.x, dir.z))
			if fog != null:
				var fog_mesh := fog.get_node_or_null("Fog") as MeshInstance3D
				if fog_mesh != null:
					fog_mesh.transparency = float(layer) * 0.3
	# Домик лесника со штабелем брёвен — ориентир второй половины трассы.
	var house_distance: float = StageDressing.landmark_distance(network.total_length, track.terrain_seed, 21, 0.52, 0.62)
	if house_distance >= distance_start and house_distance < end:
		var house_side: float = 1.0 if StageDressing.hash01(track.terrain_seed, 24) > 0.5 else -1.0
		var house_frame: Array = _dressing_frame(house_distance, corridor + 17.0, house_side)
		var house_pos: Vector3 = house_frame[0]
		var house_dir: Vector3 = house_frame[1]
		_place_prop(container, "forester_house", house_pos, atan2(-house_dir.x, -house_dir.z) + (0.0 if house_side > 0.0 else PI))
	# Разбитая машина соперника и знак аварийной остановки за 50 м до неё.
	var broken_distance: float = StageDressing.landmark_distance(network.total_length, track.terrain_seed, 22, 0.30, 0.42)
	if broken_distance >= distance_start and broken_distance < end:
		var side_sign: float = 1.0 if StageDressing.hash01(track.terrain_seed, 23) > 0.5 else -1.0
		var frame: Array = _dressing_frame(broken_distance, corridor + 2.2, side_sign)
		var pos: Vector3 = frame[0]
		var dir: Vector3 = frame[1]
		_place_prop(container, "broken_car", pos + Vector3(0, 0.05, 0), atan2(dir.x, dir.z) + 0.35)
	if broken_distance - 50.0 >= distance_start and broken_distance - 50.0 < end:
		var warn_frame: Array = _dressing_frame(broken_distance - 50.0, corridor + 0.8, 1.0)
		var warn_pos: Vector3 = warn_frame[0]
		var warn_dir: Vector3 = warn_frame[1]
		_place_prop(container, "warning_triangle", warn_pos, atan2(-warn_dir.x, -warn_dir.z))


## Выборка осевой для планировщика тумана (тот же шаг, что у поворотов).
func _dressing_samples() -> Dictionary:
	var step: float = 10.0
	var count: int = int(network.total_length / step) + 1
	var points := PackedVector3Array()
	var distances := PackedFloat32Array()
	points.resize(count)
	distances.resize(count)
	for i in range(count):
		var d: float = minf(float(i) * step, network.total_length)
		points[i] = network.point_at(d)
		distances[i] = d
	return {"points": points, "distances": distances}


## Высота крепления проводов — перекладина столба из его сцены, уже с масштабом
## корня (power_pole.tscn: корень 1.915, перекладина Arm на 6.6 м локально).
## Раньше здесь была константа 6.6 м без масштаба: провода висели примерно
## на половине высоты перекладин, и любые правки столба в сцене их не двигали.
func _power_pole_arm_height() -> float:
	var prop: RallyProp = s_props().by_id("power_pole")
	if prop != null and prop.scene != null:
		var root := prop.scene.instantiate() as Node3D
		if root != null:
			var height: float = -1.0
			var arm := root.get_node_or_null("Arm") as Node3D
			if arm != null:
				height = (root.transform * arm.transform).origin.y
			root.free()
			if height > 0.0:
				return height
	return 6.6 * 1.915


## Провода ЛЭП: по два провода на пролёт, каждый — три сегмента с провисом.
func _dressing_wires(container: Node3D, tops: Array) -> void:
	if tops.size() < 2:
		return
	var wire_mesh := BoxMesh.new()
	wire_mesh.size = Vector3(0.03, 0.03, 1.0)
	wire_mesh.surface_set_material(0, _dressing_material(Color(0.05, 0.05, 0.05)))
	for i in range(tops.size() - 1):
		var a: Vector3 = tops[i]
		var b: Vector3 = tops[i + 1]
		var across: Vector3 = (b - a).cross(Vector3.UP).normalized()
		if across.length() < 0.1:
			across = Vector3.RIGHT
		for wire_side in [-0.85, 0.85]:
			var start: Vector3 = a + across * wire_side
			var finish: Vector3 = b + across * wire_side
			for seg in range(3):
				var t0: float = float(seg) / 3.0
				var t1: float = float(seg + 1) / 3.0
				var p0: Vector3 = start.lerp(finish, t0) - Vector3(0, sin(t0 * PI) * 0.9, 0)
				var p1: Vector3 = start.lerp(finish, t1) - Vector3(0, sin(t1 * PI) * 0.9, 0)
				var wire := MeshInstance3D.new()
				wire.mesh = wire_mesh
				wire.position = (p0 + p1) * 0.5
				container.add_child(wire)
				wire.look_at_from_position(wire.position, p1, Vector3.UP)
				wire.scale = Vector3(1.0, 1.0, p0.distance_to(p1))


## Дощатый забор внешнего радиуса опасного поворота.
## Секции кладутся по хорде между двумя точками грунта — тем же приёмом, что
## секции отбойника, — поэтому линия получается непрерывной: соседние модули
## стыкуются вплотную, без щелей и без «сшитых из трёх кусков» лент, которые
## здесь стояли раньше. Где уже стоит отбойник, забор не дублируется.
func _dressing_corner_fence(
	container: Node3D, entry: float, outer_sign: float, range_start: float, range_end: float
) -> void:
	var cfg := s_spawn()
	if container == null or network == null or track == null or not cfg.corner_fence:
		return
	var prop: RallyProp = s_props().by_id(cfg.corner_fence_prop_id)
	if prop == null or prop.scene == null:
		push_warning("RallyStage: нет забора '%s' в библиотеке пропсов" % cfg.corner_fence_prop_id)
		return
	var mesh: Mesh = _bake_prop_mesh(prop)
	if mesh == null or mesh.get_surface_count() == 0:
		return
	# Длину модуля берём из самой сцены забора: правка пропса в редакторе
	# не разъедет шаг укладки и швы между секциями.
	var module: float = maxf(0.5, mesh.get_aabb().size.x)
	var start: float = maxf(entry - cfg.corner_fence_before, range_start)
	var finish: float = minf(entry + cfg.corner_fence_after, range_end)
	if finish - start < module:
		return
	# Модуль нулевой длины или огромный охват не должны давать тысячи секций.
	if (finish - start) / module > MAX_FENCE_SECTIONS:
		return
	var transforms: Array[Transform3D] = []
	# Дощатый забор не прикован: секции — разрушаемые пропсы (датчик вместо
	# твёрдой коробки), от удара разлетаются досками. Выключено в настройке
	# разрушения или у пропса — прежние неподвижные коробки.
	var breakable_fence: bool = prop.breakable and s_breakables().enabled
	var body := StaticBody3D.new()
	body.name = "FenceCollision"
	# Невидимый барьер не оставляем, пока секции не собраны.
	body.collision_layer = 0
	var d: float = start
	while d < finish - 0.05:
		var next: float = minf(d + module, finish)
		var middle: float = (d + next) * 0.5
		if cfg.corner_fence_skip_guardrail and not is_zero_approx(
			GuardrailPlacement.outer_side(
				network, middle, cfg.guardrail_lookahead, cfg.guardrail_turn_threshold_deg
			)
		):
			d = next
			continue
		var a: Vector3 = GuardrailPlacement.offset_point(
			network, track, d, outer_sign, cfg.corner_fence_offset
		)
		var b: Vector3 = GuardrailPlacement.offset_point(
			network, track, next, outer_sign, cfg.corner_fence_offset
		)
		# На мосту место занимают его собственные парапеты.
		if _bridge_open_at(a.x, a.z) or _bridge_open_at(b.x, b.z):
			d = next
			continue
		a.y = ground_height(a.x, a.z)
		b.y = ground_height(b.x, b.z)
		var span: Vector3 = Vector3(b.x - a.x, 0.0, b.z - a.z)
		if span.length_squared() < 0.01 or not _guardrail_span_is_clear(
			a, b, cfg.corner_fence_road_clearance
		):
			d = next
			continue
		transforms.append(_fence_span_transform(a, b, module))
		if cfg.corner_fence_collisions and not breakable_fence:
			var shape := BoxShape3D.new()
			shape.size = GuardrailPlacement.collision_size(a, b)
			var collision := CollisionShape3D.new()
			collision.name = "Section_%04d" % transforms.size()
			collision.shape = shape
			collision.transform = GuardrailPlacement.collision_transform(a, b)
			body.add_child(collision)
		d = next
	if transforms.is_empty():
		body.free()
		return
	if breakable_fence:
		body.free()
		var fence := BreakableProps.new()
		fence.name = "CornerFence"
		fence.setup(s_breakables())
		var kind: int = fence.add_kind(prop, mesh, cfg.corner_fence_visibility_range)
		for section in transforms:
			fence.add_instance(kind, section, cfg.corner_fence_collisions)
		container.add_child(fence)
		fence.finalize()
		return
	# Like streamed breakables, this batch can be far from the stage origin.
	# Rebase the visual to its own geometry so visibility_range measures the
	# fence, not (0, 0, 0); collision shapes retain their original transforms.
	# В Godot 4 AABB трансформируется оператором `AABB * Transform3D`
	# (метод transformed() в API 4.x не существует).
	var local_bounds: AABB = mesh.get_aabb() * transforms[0]
	for i in range(1, transforms.size()):
		local_bounds = local_bounds.merge(mesh.get_aabb() * transforms[i])
	var visual_origin: Vector3 = local_bounds.get_center()
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = mesh
	multimesh.instance_count = transforms.size()
	for i in range(transforms.size()):
		var local_transform: Transform3D = transforms[i]
		local_transform.origin -= visual_origin
		multimesh.set_instance_transform(i, local_transform)
	var visual := MultiMeshInstance3D.new()
	visual.name = "CornerFence"
	visual.position = visual_origin
	visual.multimesh = multimesh
	visual.visibility_range_end = cfg.corner_fence_visibility_range
	visual.visibility_range_end_margin = 30.0
	container.add_child(visual)
	if cfg.corner_fence_collisions:
		# Колёса видят землю под забором, кузов — сам забор.
		body.collision_layer = 2
		container.add_child(body)
	else:
		body.free()


## Секция забора по хорде: ось X растягивается между двумя точками грунта,
## Y остаётся вертикальной — стойки не заваливаются на подъёме и спуске.
func _fence_span_transform(a: Vector3, b: Vector3, module: float) -> Transform3D:
	var delta := b - a
	var across := Vector3(-delta.z, 0.0, delta.x).normalized()
	if across.length_squared() < 0.5:
		across = Vector3.FORWARD
	return Transform3D(Basis(delta / maxf(0.1, module), Vector3.UP, across), (a + b) * 0.5)


## Две жирные полосы следов шин перед поворотом (декаль поверх полотна).
func _dressing_skid_marks(container: Node3D, from_distance: float, to_distance: float, range_start: float, range_end: float) -> void:
	var start: float = maxf(from_distance, range_start)
	var finish: float = minf(to_distance, range_end)
	if finish - start < 8.0:
		return
	for lateral in [-0.85, 0.85]:
		var vertices := PackedVector3Array()
		var indices := PackedInt32Array()
		var index: int = 0
		var d: float = start
		while d <= finish:
			var center: Vector3 = network.point_at(d)
			var dir: Vector3 = network.direction_at(d)
			var side := Vector3(dir.z, 0.0, -dir.x)
			var axis: Vector3 = center + side * lateral
			var left: Vector3 = axis - side * 0.24
			var right: Vector3 = axis + side * 0.24
			vertices.append(Vector3(left.x, height_at(left.x, left.z) + 0.055, left.z))
			vertices.append(Vector3(right.x, height_at(right.x, right.z) + 0.055, right.z))
			if index >= 2:
				indices.append_array([index - 2, index - 1, index, index - 1, index + 1, index])
			index += 2
			d += 6.0
		if vertices.size() < 4:
			continue
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_INDEX] = indices
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(0, _dressing_material(Color(0.03, 0.03, 0.03, 0.30), 0.0, true))
		var instance := MeshInstance3D.new()
		instance.mesh = mesh
		instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		container.add_child(instance)


## Стартово-финишный «городок» из редактируемых сцен пропсов: палатка
## маршалов, световая вышка, генератор, служебная машина и конусы на старте;
## жёлтый знак ФИНИШ за 100 м и красный СТОП после финишного створа.
func _spawn_start_finish_dressing() -> void:
	if generated == null or network == null or not s_spawn().stage_dressing:
		return
	var cfg := s_spawn()
	var container := Node3D.new()
	container.name = "StartFinishDressing"
	generated.add_child(container)
	var finish_distance: float = maxf(0.0, network.total_length - cfg.finish_margin)
	var start_distance: float = minf(cfg.start_distance, finish_distance)
	var corridor: float = corridor_half()
	# СТАРТ: табличка на воротах, палатка, свет, генератор, служебная машина.
	var start_frame: Array = _dressing_frame(start_distance, 0.0, 1.0)
	var gate_pos: Vector3 = start_frame[0]
	var gate_dir: Vector3 = start_frame[1]
	var start_sign: Node3D = _place_prop(container, "gate_sign", gate_pos + Vector3(0, 3.85, 0), atan2(-gate_dir.x, -gate_dir.z))
	if start_sign is Label3D:
		(start_sign as Label3D).text = "СТАРТ"
		(start_sign as Label3D).modulate = cfg.start_gate_color
	var tent_frame: Array = _dressing_frame(start_distance + 6.0, corridor + 4.5, 1.0)
	var tent_pos: Vector3 = tent_frame[0]
	_place_prop(container, "marshal_tent", tent_pos, atan2(gate_dir.x, gate_dir.z))
	var tower_frame: Array = _dressing_frame(start_distance + 2.0, corridor + 3.2, -1.0)
	var tower_pos: Vector3 = tower_frame[0]
	_place_prop(container, "light_tower", tower_pos, atan2(gate_dir.x, gate_dir.z))
	var gen_frame: Array = _dressing_frame(start_distance + 10.0, corridor + 3.6, 1.0)
	var gen_pos: Vector3 = gen_frame[0]
	_place_prop(container, "generator", gen_pos, atan2(gate_dir.x, gate_dir.z))
	var service_frame: Array = _dressing_frame(start_distance + 14.0, corridor + 5.5, -1.0)
	var service_pos: Vector3 = service_frame[0]
	_place_prop(container, "service_car", service_pos + Vector3(0, 0.05, 0), atan2(gate_dir.x, gate_dir.z))
	for cone_index in range(4):
		var cone_frame: Array = _dressing_frame(start_distance - 6.0 + float(cone_index) * 4.0, corridor - 0.4, 1.0)
		var cone_pos: Vector3 = cone_frame[0]
		var cone_dir: Vector3 = cone_frame[1]
		_place_prop(container, "traffic_cone", cone_pos, atan2(cone_dir.x, cone_dir.z))
	# ФИНИШ: жёлтый предупреждающий знак за 100 м и красный СТОП после створа.
	var warn_frame: Array = _dressing_frame(maxf(0.0, finish_distance - 100.0), corridor + 1.1, 1.0)
	var warn_pos: Vector3 = warn_frame[0]
	var warn_dir: Vector3 = warn_frame[1]
	_place_prop(container, "finish_warning_sign", warn_pos, atan2(-warn_dir.x, -warn_dir.z))
	var finish_frame: Array = _dressing_frame(finish_distance, 0.0, 1.0)
	var finish_gate_pos: Vector3 = finish_frame[0]
	var finish_gate_dir: Vector3 = finish_frame[1]
	var finish_sign: Node3D = _place_prop(container, "gate_sign", finish_gate_pos + Vector3(0, 3.85, 0), atan2(-finish_gate_dir.x, -finish_gate_dir.z))
	if finish_sign is Label3D:
		(finish_sign as Label3D).text = "ФИНИШ"
		(finish_sign as Label3D).modulate = cfg.finish_gate_color
	var stop_frame: Array = _dressing_frame(minf(network.total_length - 5.0, finish_distance + 30.0), corridor + 1.1, 1.0)
	var stop_pos: Vector3 = stop_frame[0]
	var stop_dir: Vector3 = stop_frame[1]
	_place_prop(container, "stop_sign", stop_pos, atan2(-stop_dir.x, -stop_dir.z))


## Непрерывный отбойник снаружи крутых поворотов. Не зависит от плотности леса.
func _spawn_guardrails(distance_start: float = 0.0, distance_end: float = -1.0, chunk_parent: Node3D = null, light: bool = false) -> void:
	var cfg := s_spawn()
	if not cfg.guardrails or generated == null or network == null:
		return
	var prop: RallyProp = s_props().by_id(cfg.guardrail_prop_id)
	if prop == null or prop.scene == null:
		return
	var mesh: Mesh = _bake_prop_mesh(prop)
	if mesh == null or mesh.get_surface_count() == 0:
		return
	var destination: Node3D = generated if chunk_parent == null else chunk_parent
	var streamed: bool = chunk_parent != null and light
	var stream_clock = chunk_parent.get_parent()._clock if streamed else null
	var container := Node3D.new()
	container.name = "Guardrails"
	destination.add_child(container)
	var body := StaticBody3D.new()
	body.name = "Collision"
	body.collision_layer = 0 # Не оставляем невидимый барьер, пока собирается MultiMesh.
	if cfg.guardrail_collisions:
		container.add_child(body)
	else:
		body.free()
	var transforms: Array[Transform3D] = []
	var ids := PackedInt32Array()
	var origin := Vector3.ZERO
	var step: float = maxf(0.5, cfg.guardrail_step)
	var end: float = network.total_length - cfg.guardrail_end_margin
	var slice_deadline: int = Time.get_ticks_usec() + STREAM_SLICE_USEC
	for id in GuardrailPlacement.segment_ids(network.total_length, step, cfg.guardrail_end_margin, distance_start, distance_end):
		if light and Time.get_ticks_usec() >= slice_deadline:
			if streamed:
				await stream_clock.tick
			else:
				await get_tree().process_frame
			if not is_instance_valid(container) or not container.is_inside_tree():
				return
			slice_deadline = Time.get_ticks_usec() + STREAM_SLICE_USEC
		var start: float = float(id) * step
		var finish: float = minf(start + step, end)
		var middle: float = (start + finish) * 0.5
		var outer: float = GuardrailPlacement.outer_side(network, middle, cfg.guardrail_lookahead, cfg.guardrail_turn_threshold_deg)
		if is_zero_approx(outer):
			continue
		var a: Vector3 = GuardrailPlacement.offset_point(network, track, start, outer, cfg.guardrail_offset)
		var b: Vector3 = GuardrailPlacement.offset_point(network, track, finish, outer, cfg.guardrail_offset)
		if not _guardrail_span_is_clear(a, b, cfg.guardrail_road_clearance):
			continue
		# На мосту отбойник «нырял» бы в прорезанное русло и работал бы
		# барьером поперёк полотна: там стоят парапеты самого моста.
		if _bridge_open_at(a.x, a.z) or _bridge_open_at(b.x, b.z):
			continue
		a.y = ground_height(a.x, a.z)
		b.y = ground_height(b.x, b.z)
		if Vector2(b.x - a.x, b.z - a.z).length_squared() < 0.01:
			continue
		if transforms.is_empty():
			origin = (a + b) * 0.5
			container.position = origin
		var placement: Transform3D = GuardrailPlacement.span_transform(a, b)
		placement.origin -= origin
		transforms.append(placement)
		ids.append(id)
		if cfg.guardrail_collisions:
			var shape := BoxShape3D.new()
			shape.size = GuardrailPlacement.collision_size(a, b)
			var collision := CollisionShape3D.new()
			collision.name = "Section_%06d" % id
			collision.shape = shape
			var collision_xform: Transform3D = GuardrailPlacement.collision_transform(a, b)
			collision_xform.origin -= origin
			collision.transform = collision_xform
			body.add_child(collision)
	if transforms.is_empty():
		container.free()
		return
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = mesh
	multimesh.instance_count = transforms.size()
	for i in range(transforms.size()):
		multimesh.set_instance_transform(i, transforms[i])
		if light and i % 32 == 31 and Time.get_ticks_usec() >= slice_deadline:
			if streamed:
				await stream_clock.tick
			else:
				await get_tree().process_frame
			if not is_instance_valid(container) or not container.is_inside_tree():
				return
			slice_deadline = Time.get_ticks_usec() + STREAM_SLICE_USEC
	var visual := MultiMeshInstance3D.new()
	visual.name = "Sections"
	visual.multimesh = multimesh
	visual.visibility_range_end = cfg.guardrail_visibility_range
	visual.visibility_range_end_margin = 30.0
	container.add_child(visual)
	if cfg.guardrail_collisions:
		body.collision_layer = 2 # Колёса видят землю под барьером, кузов — барьер.
	container.set_meta("segment_ids", ids)


## Проверяем весь хордовидный пролёт, а не только стойки: соседний виток
## шпильки и короткая дорога под углом не должны пересекать отбойник.
func _guardrail_span_is_clear(a: Vector3, b: Vector3, clearance: float) -> bool:
	for i in range(5):
		var point: Vector3 = a.lerp(b, float(i) * 0.25)
		if not terrain_rect.has_point(Vector2(point.x, point.z)):
			return false
		var nearest: float = network.along_road(point.x, point.z)
		var minimum: float = track.half_width_at(nearest) + track.road_shoulder + clearance
		if network.distance_to_road(point.x, point.z) < minimum:
			return false
	return true


func _turn_ahead(distance: float, lookahead: float) -> float:
	var d0: Vector3 = network.direction_at(distance)
	var d1: Vector3 = network.direction_at(distance + lookahead)
	var h0: float = atan2(d0.x, d0.z)
	var h1: float = atan2(d1.x, d1.z)
	return atan2(sin(h1 - h0), cos(h1 - h0))


# ---------------------------------------------------------------- разметка


func _spawn_route_markers() -> void:
	if generated == null:
		return
	var cfg := s_spawn()
	var container := Node3D.new()
	container.name = "RouteMarkers"
	generated.add_child(container)
	var finish_distance: float = maxf(0.0, network.total_length - cfg.finish_margin)
	_create_gate(container, network.point_at(minf(cfg.start_distance, finish_distance)), network.direction_at(minf(cfg.start_distance, finish_distance)), cfg.start_gate_color)
	_create_gate(container, network.point_at(finish_distance), network.direction_at(finish_distance), cfg.finish_gate_color)
	_spawn_start_finish_dressing()


func _create_gate(container: Node3D, pos: Vector3, dir: Vector3, color: Color) -> void:
	var cfg := s_spawn()
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.emission_enabled = true
	material.emission = color * cfg.gate_emission_multiplier
	material.emission_energy_multiplier = cfg.gate_emission_energy
	var post_mesh := BoxMesh.new()
	post_mesh.size = cfg.gate_post_size
	post_mesh.surface_set_material(0, material)
	var bar_mesh := BoxMesh.new()
	var gate_distance: float = network.along_road(pos.x, pos.z) if network != null else 0.0
	var gate_half: float = track.half_width_at(gate_distance)
	bar_mesh.size = Vector3(gate_half * 2.0 + cfg.gate_width_extra, cfg.gate_bar_thickness, cfg.gate_bar_thickness)
	bar_mesh.surface_set_material(0, material)
	var gate := Node3D.new()
	gate.position = Vector3(pos.x, height_at(pos.x, pos.z), pos.z)
	gate.rotation.y = atan2(dir.x, dir.z)
	for side_sign in [-1.0, 1.0]:
		var post := MeshInstance3D.new()
		post.mesh = post_mesh
		post.position = Vector3(float(side_sign) * (gate_half + cfg.gate_post_lateral), cfg.gate_post_size.y * 0.5, 0.0)
		gate.add_child(post)
	var bar := MeshInstance3D.new()
	bar.mesh = bar_mesh
	bar.position = Vector3(0.0, cfg.gate_bar_height, 0.0)
	gate.add_child(bar)
	container.add_child(gate)


## Красно-белые столбики по обочинам.
func _spawn_edge_posts(distance_start: float = 0.0, distance_end: float = -1.0, chunk_parent: Node3D = null) -> void:
	if generated == null or network == null:
		return
	var cfg := s_spawn()
	var container := Node3D.new()
	container.name = "EdgePosts"
	(generated if chunk_parent == null else chunk_parent).add_child(container)
	# The same post geometry/material is shared by every road chunk.
	if _edge_post_mesh == null or _edge_cap_mesh == null:
		var material := StandardMaterial3D.new()
		material.albedo_color = track.edge_post_color
		material.roughness = cfg.edge_post_roughness
		var post_mesh := BoxMesh.new()
		post_mesh.size = cfg.edge_post_size
		post_mesh.surface_set_material(0, material)
		_edge_post_mesh = post_mesh
		var white := StandardMaterial3D.new()
		white.albedo_color = cfg.edge_post_cap_color
		var cap_mesh := BoxMesh.new()
		cap_mesh.size = cfg.edge_post_cap_size
		cap_mesh.surface_set_material(0, white)
		_edge_cap_mesh = cap_mesh
	var transforms: Array[Transform3D] = []
	var lateral: float = corridor_half() + cfg.edge_post_lateral
	var post_distances: PackedFloat32Array
	if chunk_parent == null:
		post_distances = cfg.resolve_edge_post_distances(network.total_length)
	else:
		var spacing: float = maxf(4.0, cfg.edge_post_spacing)
		var first: float = cfg.edge_post_start + maxf(0.0, ceilf((distance_start - cfg.edge_post_start) / spacing)) * spacing
		while first < minf(distance_end, network.total_length - cfg.edge_post_end):
			post_distances.append(first)
			first += spacing
	for distance in post_distances:
		if distance < distance_start or (distance_end >= 0.0 and distance >= distance_end):
			continue
		lateral = track.half_width_at(distance) + track.road_shoulder + cfg.edge_post_lateral
		var center: Vector3 = network.point_at(distance)
		var dir: Vector3 = network.direction_at(distance)
		var side := Vector3(dir.z, 0.0, -dir.x)
		for side_sign in [-1.0, 1.0]:
			var point: Vector3 = center + side * (lateral * float(side_sign))
			# На мосту столбик стоял бы в воде под пролётом.
			if _bridge_open_at(point.x, point.z):
				continue
			var y: float = ground_height(point.x, point.z)
			transforms.append(Transform3D(Basis(Vector3.UP, atan2(dir.x, dir.z)), Vector3(point.x, y, point.z)))
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = _edge_post_mesh
	multimesh.instance_count = transforms.size()
	for i in range(transforms.size()):
		multimesh.set_instance_transform(i, transforms[i])
	var multimesh_instance := MultiMeshInstance3D.new()
	multimesh_instance.name = "EdgePostMesh"
	multimesh_instance.multimesh = multimesh
	container.add_child(multimesh_instance)
	# Белые «шапки» — второй MultiMesh со сдвигом по высоте.
	var cap_multimesh := MultiMesh.new()
	cap_multimesh.transform_format = MultiMesh.TRANSFORM_3D
	cap_multimesh.mesh = _edge_cap_mesh
	cap_multimesh.instance_count = transforms.size()
	for i in range(transforms.size()):
		var t: Transform3D = transforms[i]
		cap_multimesh.set_instance_transform(i, Transform3D(t.basis, t.origin + Vector3(0.0, cfg.edge_post_cap_height, 0.0)))
	var cap_instance := MultiMeshInstance3D.new()
	cap_instance.name = "EdgePostCaps"
	cap_instance.multimesh = cap_multimesh
	container.add_child(cap_instance)


func _spawn_checkpoints() -> void:
	checkpoints.clear()
	if generated == null or network == null:
		return
	var cfg := s_spawn()
	var distances: PackedFloat32Array = cfg.resolve_checkpoint_distances(
		network.total_length, track.checkpoint_interval, cfg.start_distance
	)
	if distances.is_empty():
		return
	var container := Node3D.new()
	container.name = "Checkpoints"
	generated.add_child(container)
	var material := StandardMaterial3D.new()
	material.albedo_color = cfg.checkpoint_color
	material.emission_enabled = true
	material.emission = cfg.checkpoint_color * cfg.checkpoint_emission_strength
	material.emission_energy_multiplier = cfg.checkpoint_emission_energy
	var post_mesh := BoxMesh.new()
	post_mesh.size = cfg.checkpoint_post_size
	post_mesh.surface_set_material(0, material)
	var banner_mesh := BoxMesh.new()
	banner_mesh.size = Vector3(
		track.road_half_width * 2.0 + cfg.checkpoint_width_extra,
		cfg.checkpoint_bar_thickness,
		cfg.checkpoint_bar_depth
	)
	banner_mesh.surface_set_material(0, material)
	for distance in distances:
		var point: Vector3 = network.point_at(distance)
		var dir: Vector3 = network.direction_at(distance)
		var gate := Node3D.new()
		gate.name = "Checkpoint_%02d" % checkpoints.size()
		gate.position = Vector3(point.x, height_at(point.x, point.z), point.z)
		gate.rotation.y = atan2(dir.x, dir.z)
		for side_sign in [-1.0, 1.0]:
			var post := MeshInstance3D.new()
			post.mesh = post_mesh
			post.position = Vector3(float(side_sign) * (track.road_half_width + cfg.checkpoint_post_lateral), cfg.checkpoint_post_size.y * 0.5, 0.0)
			gate.add_child(post)
		var banner := MeshInstance3D.new()
		banner.mesh = banner_mesh
		banner.position = Vector3(0.0, cfg.checkpoint_bar_height, 0.0)
		gate.add_child(banner)
		container.add_child(gate)
		checkpoints.append({
			"pos": Vector2(point.x, point.z),
			"tangent": Vector2(dir.x, dir.z),
			"distance": distance,
		})


# ---------------------------------------------------------------- окружение


## Дневное небо из шейдера sky_day_sunset. Материал берётся из настроек
## этапа (`day_sky_material`), а при пустом поле — из общего ресурса
## data/stage/day_sky_material.tres: встроенные settings сцен (rally_stage,
## forest, england, openworld, nort) собраны до появления поля и иначе
## молча падали в процедурное небо. Погода двигает uniform'ы: цвета трассы
## с погодной тонировкой, цвет земли и облачность (при осадках — не ниже
## 0.85). Пишем в закэшированный ДУБЛИКАТ: ресурс из инспектора остаётся
## с ручными значениями, а route-погода не плодит материалы раз в секунду.
## false — шейдер недоступен, вызывающий код ставит запасное процедурное.
##
## Погода двигает не только «сколько неба закрыто», но и форму погоды:
## пелена или кучевые (cloud_type), жёсткость кромки, высоту слоя, ветер
## (азимут + скорость) и дымку у горизонта. Без пресета («как на трассе»)
## остаются ручные значения материала — их правит инспектор.
func _configure_day_sky(
	sky: Sky,
	sky_top: Color,
	sky_horizon: Color,
	ground: Color,
	fog_color: Color,
	fog_density: float
) -> bool:
	var cfg := s_settings()
	var source: ShaderMaterial = cfg.day_sky_material
	if source == null:
		if _day_sky_default == null:
			_day_sky_default = load(DAY_SKY_MATERIAL_PATH) as ShaderMaterial
		source = _day_sky_default
	if source == null or source.shader == null:
		return false
	if _day_sky_mat == null or _day_sky_mat_source != source:
		_day_sky_mat = source.duplicate() as ShaderMaterial
		_day_sky_mat_source = source
	var mat := _day_sky_mat
	mat.set_shader_parameter("day_top_color", sky_top)
	mat.set_shader_parameter("day_horizon_color", sky_horizon)
	mat.set_shader_parameter("ground_color", ground)
	if weather != null:
		var clouds := weather.cloudiness
		if weather.has_precipitation():
			clouds = maxf(clouds, 0.85)
		mat.set_shader_parameter("cloud_amount", clouds)
		# Какие именно облака: слоистая пелена или кучевые «барашки».
		mat.set_shader_parameter("cloud_type", weather.cloud_billow)
		mat.set_shader_parameter("cloud_sharpness", weather.cloud_sharpness)
		mat.set_shader_parameter("cloud_base_height", _cloud_base_height() * weather.cloud_height_scale)
		mat.set_shader_parameter("cloud_wind_angle", weather.wind_direction_deg)
		mat.set_shader_parameter("cloud_wind_speed", maxf(weather.wind_speed, 1.5) * weather.cloud_speed_scale)
		mat.set_shader_parameter("cloud_high_amount", weather.high_clouds)
		mat.set_shader_parameter("cirrus_amount", weather.cirrus)
	# Дымка у горизонта обязана совпадать с туманом сцены: иначе на стыке
	# неба и края карты появится шов другого цвета.
	mat.set_shader_parameter("haze_color", fog_color)
	var haze: float = weather.haze if weather != null else DEFAULT_HAZE_AMOUNT
	# Густой туман сам по себе делает воздух мутным — дымка растёт вместе с ним.
	haze = clampf(haze + fog_density * 16.0, 0.0, 1.0)
	mat.set_shader_parameter("haze_amount", haze)
	mat.set_shader_parameter("cloud_quality", 0.4 if GameSettings.is_low_power_runtime() else 1.0)
	sky.sky_material = mat
	return true


## Высота нижнего слоя облаков по умолчанию: ручное значение материала неба,
## если оно задано, иначе базовое из шейдера. Погода умножает его на своё.
## Читаем ИСХОДНЫЙ материал из инспектора: дубликат уже хранит высоту с
## прошлого тика, и множитель погоды накладывался бы сам на себя.
func _cloud_base_height() -> float:
	var base: float = DEFAULT_CLOUD_BASE_HEIGHT
	if _day_sky_mat_source != null:
		var manual: Variant = _day_sky_mat_source.get_shader_parameter("cloud_base_height")
		if manual is float and float(manual) > 60.0:
			base = float(manual)
	return maxf(60.0, base)


func _configure_world() -> void:
	# Погода «КАК НА ТРАССЕ» (weather == null) оставляет всё как в .tres.
	# Все константы постобработки живут в RallyStageSettings (инспектор).
	var cfg := s_settings()
	var low_power_render := GameSettings.is_low_power_runtime()
	var night: bool = WeatherType.resolve_night_choice(time_choice, weather, track.night_mode)
	var explicit_time: int = WeatherType.explicit_time_choice(time_choice, weather)
	var sky_top: Color = _weather_sky_color(track.sky_top_color)
	var sky_horizon: Color = _weather_sky_color(track.sky_horizon_color)
	var fog_color: Color = _effective_fog_color()
	var fog_density: float = track.fog_density
	var fog_near: float = track.fog_near
	var fog_far: float = track.fog_far
	var volumetric: bool = track.volumetric_fog
	var volumetric_density: float = track.volumetric_fog_density
	var ambient_energy: float = track.ambient_energy
	var exposure: float = track.exposure
	var sun_energy: float = track.sun_energy
	var sun_color: Color = track.sun_color
	var ambient_color: Color = track.ambient_color
	var sun_pitch: float = track.sun_pitch
	var sun_yaw: float = track.sun_yaw
	var star_intensity: float = track.star_intensity
	var sky_curve: float = 0.55 if track.ps1_style and track.sky_flat else 0.18
	if explicit_time == WeatherType.TimeOfDay.MORNING:
		sun_energy = cfg.morning_sun_energy
		sun_color = cfg.morning_sun_color
		sun_pitch = cfg.morning_sun_pitch
		sun_yaw = cfg.morning_sun_yaw
		ambient_energy = cfg.morning_ambient_energy
		ambient_color = cfg.morning_ambient_color
		exposure = cfg.morning_exposure
		sky_top = _weather_sky_color(cfg.morning_sky_top)
		sky_horizon = _weather_sky_color(cfg.morning_sky_horizon)
		fog_color = _weather_fog_tint(cfg.morning_fog_color)
		fog_near = cfg.morning_fog_near
		fog_far = cfg.morning_fog_far
		fog_density = cfg.morning_fog_density
		volumetric = cfg.morning_volumetric_fog
		volumetric_density = cfg.morning_volumetric_fog_density
		sky_curve = cfg.morning_sky_curve
	elif explicit_time == WeatherType.TimeOfDay.EVENING:
		sun_energy = cfg.evening_sun_energy
		sun_color = cfg.evening_sun_color
		sun_pitch = cfg.evening_sun_pitch
		sun_yaw = cfg.evening_sun_yaw
		ambient_energy = cfg.evening_ambient_energy
		ambient_color = cfg.evening_ambient_color
		exposure = cfg.evening_exposure
		sky_top = _weather_sky_color(cfg.evening_sky_top)
		sky_horizon = _weather_sky_color(cfg.evening_sky_horizon)
		fog_color = _weather_fog_tint(cfg.evening_fog_color)
		fog_near = cfg.evening_fog_near
		fog_far = cfg.evening_fog_far
		fog_density = cfg.evening_fog_density
		volumetric = cfg.evening_volumetric_fog
		volumetric_density = cfg.evening_volumetric_fog_density
		star_intensity = cfg.evening_star_intensity
	elif explicit_time == WeatherType.TimeOfDay.DAY:
		sun_energy = cfg.day_sun_energy
		sun_color = cfg.day_sun_color
		sun_pitch = cfg.day_sun_pitch
		sun_yaw = cfg.day_sun_yaw
		ambient_energy = cfg.day_ambient_energy
		ambient_color = cfg.day_ambient_color
		exposure = cfg.day_exposure
		sky_top = _weather_sky_color(cfg.day_sky_top)
		sky_horizon = _weather_sky_color(cfg.day_sky_horizon)
		fog_color = _weather_fog_tint(cfg.day_fog_color)
		fog_near = cfg.day_fog_near
		fog_far = cfg.day_fog_far
		fog_density = cfg.day_fog_density
		volumetric = cfg.day_volumetric_fog
		volumetric_density = cfg.day_volumetric_fog_density
	elif explicit_time == WeatherType.TimeOfDay.NIGHT:
		sun_energy = cfg.night_sun_energy
		sun_color = cfg.night_sun_color
		sun_pitch = cfg.night_sun_pitch
		sun_yaw = cfg.night_sun_yaw
		ambient_energy = cfg.night_ambient_energy
		ambient_color = cfg.night_ambient_color
		exposure = cfg.night_exposure
		sky_top = _weather_sky_color(cfg.night_sky_top)
		sky_horizon = _weather_sky_color(cfg.night_sky_horizon)
		fog_color = _weather_fog_tint(cfg.night_fog_color)
		fog_near = cfg.night_fog_near
		fog_far = cfg.night_fog_far
		fog_density = cfg.night_fog_density
		volumetric = cfg.night_volumetric_fog
		volumetric_density = cfg.night_volumetric_fog_density
		star_intensity = cfg.night_star_intensity
	# Запасная ветка для прямого переключения ночного флага при «как на трассе»:
	if night != track.night_mode:
		if explicit_time == WeatherType.TimeOfDay.KEEP:
			if night:
				sun_energy = cfg.night_sun_energy
				sun_color = cfg.night_sun_color
				sun_pitch = cfg.night_sun_pitch
				sun_yaw = cfg.night_sun_yaw
				ambient_energy = cfg.night_ambient_energy
				ambient_color = cfg.night_ambient_color
				exposure = cfg.night_exposure
				sky_top = _weather_sky_color(cfg.night_sky_top)
				sky_horizon = _weather_sky_color(cfg.night_sky_horizon)
				fog_color = _weather_fog_tint(cfg.night_fog_color)
				fog_near = cfg.night_fog_near
				fog_far = cfg.night_fog_far
				fog_density = cfg.night_fog_density
				volumetric = cfg.night_volumetric_fog
				volumetric_density = cfg.night_volumetric_fog_density
				star_intensity = cfg.night_star_intensity
			else:
				sun_energy = cfg.day_sun_energy
				sun_color = cfg.day_sun_color
				sun_pitch = cfg.day_sun_pitch
				sun_yaw = cfg.day_sun_yaw
				ambient_energy = cfg.day_ambient_energy
				ambient_color = cfg.day_ambient_color
				exposure = cfg.day_exposure
				sky_top = _weather_sky_color(cfg.day_sky_top)
				sky_horizon = _weather_sky_color(cfg.day_sky_horizon)
				fog_color = _weather_fog_tint(cfg.day_fog_color)
				fog_near = cfg.day_fog_near
				fog_far = cfg.day_fog_far
				fog_density = cfg.day_fog_density
				volumetric = cfg.day_volumetric_fog
				volumetric_density = cfg.day_volumetric_fog_density
	if weather != null:
		fog_density = clampf(
			fog_density * weather.fog_density_scale + weather.fog_density_add, 0.0, 0.06
		)
		volumetric = volumetric or weather.volumetric_fog
		volumetric_density = clampf(
			volumetric_density * weather.fog_density_scale
			+ weather.fog_density_add * 0.5, 0.0, 0.05
		)
		ambient_energy *= weather.ambient_energy_scale
		exposure *= weather.exposure_scale
		sun_energy *= weather.sun_energy_scale
		sun_color = sun_color.lerp(weather.sun_tint, weather.sun_tint_strength)
	if world_environment != null:
		var env: Environment = null
		if world_environment.environment != null:
			env = world_environment.environment.duplicate() as Environment
		if env == null:
			env = Environment.new()
		var sky := Sky.new()
		if night:
			var night_material := ShaderMaterial.new()
			night_material.shader = NightSkyShader
			night_material.set_shader_parameter("sky_top_color", sky_top)
			night_material.set_shader_parameter("sky_horizon_color", sky_horizon)
			night_material.set_shader_parameter("star_intensity", star_intensity)
			# Ночные облака: «сколько неба закрыто» берём у погоды (в ясную
			# ночь небо почти пустое, в грозу затянуто), ветер — её же.
			var night_clouds: float = 0.22
			var night_wind := Vector2(0.8, 0.6)
			if weather != null:
				night_clouds = clampf(0.10 + weather.cloudiness * 0.55, 0.0, 1.0)
				var night_wind_rad: float = deg_to_rad(weather.wind_direction_deg)
				night_wind = Vector2(cos(night_wind_rad), sin(night_wind_rad))
			night_material.set_shader_parameter("night_cloud_amount", night_clouds)
			night_material.set_shader_parameter("night_cloud_wind", night_wind)
			sky.sky_material = night_material
		else:
			var day_ground := track.ground_color * (
				0.28 if explicit_time == WeatherType.TimeOfDay.MORNING else 0.4
			)
			# Дневное небо — шейдер sky_day_sunset (погода двигает цвета и
			# облачность); без материала в настройках — прежнее процедурное.
			if not _configure_day_sky(sky, sky_top, sky_horizon, day_ground, fog_color, fog_density):
				var day_material := ProceduralSkyMaterial.new()
				day_material.sky_top_color = sky_top
				day_material.sky_horizon_color = sky_horizon
				day_material.ground_bottom_color = day_ground
				day_material.ground_horizon_color = sky_horizon
				day_material.sky_curve = sky_curve
				sky.sky_material = day_material
		env.background_mode = Environment.BG_SKY
		env.background_energy_multiplier = 1.0
		env.sky = sky
		env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		env.ambient_light_color = ambient_color
		env.ambient_light_energy = ambient_energy
		env.tonemap_mode = Environment.TONE_MAPPER_ACES
		env.tonemap_exposure = exposure
		env.glow_enabled = not low_power_render
		env.glow_intensity = cfg.glow_intensity_ps1 if track.ps1_style else cfg.glow_intensity_normal
		env.glow_bloom = cfg.glow_bloom_ps1 if track.ps1_style else cfg.glow_bloom_normal
		env.ssao_enabled = cfg.ssao_enabled and track.screen_space_ao and not low_power_render
		env.ssao_radius = cfg.ssao_radius
		env.ssao_intensity = cfg.ssao_intensity
		# Web/mobile сохраняют обычный depth-туман, но отключают дорогие эффекты.
		env.volumetric_fog_enabled = volumetric and not low_power_render
		env.volumetric_fog_density = volumetric_density
		env.volumetric_fog_albedo = cfg.volumetric_fog_albedo
		if weather != null:
			env.volumetric_fog_albedo = weather.fog_color.lerp(
				cfg.volumetric_fog_albedo, 1.0 - cfg.volumetric_weather_tint
			)
		env.volumetric_fog_anisotropy = cfg.volumetric_fog_anisotropy
		env.volumetric_fog_length = cfg.volumetric_fog_length
		env.fog_enabled = fog_density > 0.0
		env.fog_light_color = fog_color
		if track.ps1_style:
			# Единый туман по расстоянию для земли, машин и деревьев. В Godot
			# плотность depth-тумана — максимальная непрозрачность (не экспонента).
			var fog_begin: float = maxf(0.0, fog_near * _weather_visibility_scale())
			var fog_end: float = maxf(fog_begin + 1.0, fog_far * _weather_visibility_scale())
			env.fog_mode = Environment.FOG_MODE_DEPTH
			env.fog_depth_end = fog_end
			env.fog_depth_begin = fog_begin
			env.fog_depth_curve = cfg.fog_depth_curve
			env.fog_density = cfg.fog_ps1_opacity if fog_density > 0.0 else 0.0
			# Видно небо и луну; в густом тумане горизонт сильнее сливается с ним.
			env.fog_sky_affect = clampf(
				1.0 - 0.65 * _weather_visibility_scale(), cfg.fog_sky_affect_min, cfg.fog_sky_affect_max
			)
		else:
			env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
			env.fog_density = fog_density
			env.fog_sky_affect = 1.0
		world_environment.environment = env
	if sun_light != null:
		sun_light.rotation = Vector3(deg_to_rad(sun_pitch), deg_to_rad(sun_yaw), 0.0)
		sun_light.light_color = sun_color
		sun_light.light_energy = sun_energy
		if low_power_render:
			sun_light.shadow_enabled = false
	# Weather can refresh during driving. Only these two nodes changed;
	# traversing every streamed mesh and rival here needlessly stalls a frame.
	RaceGraphics.apply(world_environment)
	RaceGraphics.apply(sun_light)
	_update_world_edge_tint(fog_color)
	# Трава живёт той же погодой, что полотно и земля: ветер, влага, снег.
	_apply_grass_weather()


## Отладка окружения без перезапуска: перечитывает .tres трассы с диска (мимо
## кэша ресурсов) и заново ставит только небо, туман, солнце, подсветку и
## экспозицию. Геометрия дороги и рельефа этим не пересобирается — для неё
## нужна обычная сборка (Ctrl+R в студии или новый заезд).
## Порядок: сохранить .tres в редакторе → нажать F10 в запущенной игре.
func reload_environment_from_disk() -> bool:
	if track == null or track.resource_path.is_empty():
		return false
	var fresh := ResourceLoader.load(track.resource_path, "", ResourceLoader.CACHE_MODE_IGNORE) as TrackConfigType
	if fresh == null:
		push_warning("Не удалось перечитать трассу: %s" % track.resource_path)
		return false
	track = fresh
	_configure_world()
	print("Окружение обновлено из %s" % track.resource_path)
	return true


func _unhandled_input(event: InputEvent) -> void:
	# Только debug-сборка и не редактор: клавиша F10 не попадает в релиз.
	if Engine.is_editor_hint() or not OS.is_debug_build():
		return
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo or key.keycode != KEY_F10:
		return
	if input_settings != null and input_settings.blocks_actions():
		return
	reload_environment_from_disk()
	get_viewport().set_input_as_handled()


func _weather_sky_color(base: Color) -> Color:
	if weather == null:
		return base
	var result: Color = base.lerp(weather.sky_tint, weather.sky_tint_strength)
	if weather.sky_desaturation > 0.0:
		var luminance: float = result.get_luminance()
		result = result.lerp(
			Color(luminance, luminance, luminance, result.a), weather.sky_desaturation
		)
	return result


func _effective_fog_color() -> Color:
	return _weather_fog_tint(track.fog_color)


## Погода подкрашивает любой базовый цвет тумана: и родной цвет трассы, и цвет
## переключения «День/Ночь». Раньше подкраска жила прямо в _effective_fog_color,
## и переключение времени суток не могло подменить сам туман.
func _weather_fog_tint(base: Color) -> Color:
	if weather == null:
		return base
	return base.lerp(weather.fog_color, weather.fog_color_strength)


## Осадки существуют в мире: генератор обновляет только область рождения,
## частицы не наследуют движение машины и закрываются геометрией сцены.
## Все коэффициенты — из RallyStageSettings; статическая точка входа
## нужна тестам, сцена зовёт _anchor_for() с теми же настройками.
static func precipitation_anchor(car_position: Vector3, velocity: Vector3) -> Vector3:
	var cfg: StageSettingsType = null
	if ResourceLoader.exists(DEFAULT_SETTINGS_PATH):
		cfg = ResourceLoader.load(DEFAULT_SETTINGS_PATH) as StageSettingsType
	if cfg == null:
		cfg = StageSettingsType.new()
	var lead := Vector3(velocity.x, 0.0, velocity.z).limit_length(cfg.anchor_velocity_limit) * cfg.anchor_velocity_lead
	var center := car_position + lead
	# Перемещение области порциями не двигает уже существующие частицы.
	var grid: float = maxf(0.5, cfg.anchor_grid)
	return Vector3(
		roundf(center.x / grid) * grid,
		car_position.y + cfg.anchor_height,
		roundf(center.z / grid) * grid
	)


func _setup_precipitation() -> void:
	if _weather_particles != null:
		_weather_particles.queue_free()
		_weather_particles = null
	if not s_settings().precipitation_enabled:
		return
	if weather == null or not weather.has_precipitation():
		return
	if DisplayServer.get_name() == "headless":
		return
	var particles := _make_precipitation_particles()
	if particles == null:
		return
	if GameSettings.is_low_power_runtime():
		particles.amount = maxi(80, roundi(float(particles.amount) * 0.5))
	add_child(particles)
	if car != null:
		particles.global_position = _anchor_for(car.global_position, car.linear_velocity)
	particles.emitting = true
	_weather_particles = particles


## Мировая точка рождения осадков для позиции/скорости машины. Отдельный
## метод: сцена использует его и в _process, а тесты проверяют без GPU.
func _anchor_for(car_position: Vector3, velocity: Vector3) -> Vector3:
	_bind_visual_effects()
	if fx_nodes != null:
		return fx_nodes.anchor_for(car_position, velocity)
	var cfg := s_settings()
	if cfg == null:
		return precipitation_anchor(car_position, velocity)
	var lead := Vector3(velocity.x, 0.0, velocity.z).limit_length(cfg.anchor_velocity_limit) * cfg.anchor_velocity_lead
	var center := car_position + lead
	var grid: float = maxf(0.5, cfg.anchor_grid)
	return Vector3(
		roundf(center.x / grid) * grid,
		position.y + cfg.anchor_height,
		roundf(center.z / grid) * grid
	)


func _make_precipitation_particles() -> GPUParticles3D:
	_bind_visual_effects()
	if fx_nodes != null:
		return fx_nodes.make_weather_particles(weather)
	# Совместимость с тестами/старым кодом без дерева сцены: временный владелец
	# использует те же сцены эффектов и переносит значения старого ресурса.
	var owner_node := VisualEffectsScene.instantiate() as VisualEffectsType
	owner_node.adopt_from_settings(s_settings())
	var particles := owner_node.make_weather_particles(weather)
	owner_node.free()
	return particles


# ---------------------------------------------------------------- машина


## Отдельно от мокрой или заснеженной дороги: осадки могут уже закончиться.
func _precipitation_levels() -> Vector2:
	if weather == null or not weather.has_precipitation():
		return Vector2.ZERO
	var intensity: float = clampf(weather.precipitation_intensity, 0.0, 1.0)
	if weather.precipitation == WeatherType.Precipitation.RAIN:
		return Vector2(intensity, 0.0)
	if weather.precipitation == WeatherType.Precipitation.SNOW:
		return Vector2(0.0, intensity)
	return Vector2.ZERO


func _configure_car() -> void:
	car = get_node_or_null("RallyCar") as CarType
	if car == null:
		push_warning("RallyStage: узел RallyCar не найден.")
		return
	GameSettings.disable_low_power_light_shadows(self)
	# Машина собирает частицы ещё в своём _ready, поэтому профиль, назначенный
	# в сцене этапа, передаём ей явно и пересобираем готовые эффекты: иначе
	# правки поля Fx Profile в инспекторе не доходили бы до пыли и грязи.
	if _fx_profile_from_scene:
		car.fx = s_fx()
		car.refresh_fx_profile()
	# Фактически применённый машиной ресурс — единственный источник для
	# HUD и этапа, включая сценический override при прямом запуске.
	setup = car.active_setup
	# Удары этой гонки: эффекты и вмятины из полей сцены этапа (если заданы).
	car.apply_impact_settings(impact_fx_override, damage_visual_override)
	car.process_mode = Node.PROCESS_MODE_PAUSABLE
	var precipitation := _precipitation_levels()
	car.set_precipitation(precipitation.x, precipitation.y)
	car.apply_track_grip(track.grip_scale, track.rolling_resistance_scale, track.offroad_grip)
	car.spawn_transform = _make_spawn_transform()
	car.reset_to_spawn()
	# Провайдер сброса появляется только после стартовой расстановки: иначе
	# первая же установка машины уехала бы в «ближайшую точку трассы».
	car.reset_provider = Callable(self, "_rescue_transform")
	# Порог падения считаем от земли, а не от абсолютного нуля: сгенерированная
	# «Живая лента» уходит на десятки метров ниже 0, и старый порог −20 м
	# бесконечно возвращал машину в ту же низкую точку.
	car.fall_limit_provider = Callable(self, "_fall_limit_y")


## Нижняя граница «машина упала в бездну»: на 25 м ниже земли под ней.
## Абсолютный порог здесь не годится — полотно может законно лежать ниже нуля
## (процедурная трасса, перевал), и тогда сброс срабатывал бы каждый кадр.
func _fall_limit_y() -> float:
	if car == null or network == null:
		return -1.0e9
	return height_at(car.global_position.x, car.global_position.z) - s_spawn().car_fall_depth


## Точка сброса по клавише R: ближайшая точка дороги впереди/рядом, чтобы
## машина, застрявшая на обочине или в кювете, вернулась на трассу.
func _rescue_transform() -> Transform3D:
	if network == null:
		return _make_spawn_transform()
	var cfg := s_spawn()
	var here: Vector2 = Vector2(car.global_position.x, car.global_position.z)
	var margin: float = cfg.car_rescue_margin
	var along: float = clampf(network.along_road(here.x, here.y), margin, network.total_length - margin)
	var point: Vector3 = network.point_at(along)
	var dir: Vector3 = network.direction_at(along)
	var y: float = height_at(point.x, point.z) + (car.get_spawn_height_offset() + cfg.car_rescue_height_extra)
	return Transform3D(Basis(Vector3.UP, atan2(dir.x, dir.z)), Vector3(point.x, y, point.z))


func _make_spawn_transform() -> Transform3D:
	var cfg := s_spawn()
	var start: float = 0.0
	if network != null:
		start = clampf(cfg.car_spawn_distance, 0.0, maxf(0.0, network.total_length))
	var point: Vector3 = network.point_at(start) if network != null else Vector3.ZERO
	var dir: Vector3 = network.direction_at(start) if network != null else Vector3.FORWARD
	var height_offset: float = cfg.car_spawn_height_extra
	if car != null:
		height_offset = car.get_spawn_height_offset() + cfg.car_spawn_height_extra
	var y: float = (height_at(point.x, point.z) if network != null else 0.0) + height_offset
	# В проекте forward машины — basis.z (модель смотрит в +Z).
	return Transform3D(Basis(Vector3.UP, atan2(dir.x, dir.z)), Vector3(point.x, y, point.z))


# ---------------------------------------------------------------- HUD
# Разметка HUD живёт в scenes/ui/rally_hud.tscn (инстанс «RallyHUD» внутри
# CanvasLayer «HUD» в rally_stage.tscn). Панели, подписи, шкалы, модалки и
# мини-карта — настоящие узлы: стиль, тексты и позиции правятся в редакторе.
# Ниже — только связывание узлов с игровой логикой. Пути соответствуют
# дереву в rally_hud.tscn — поправьте их, если там переименуете узлы.


func _hud_node(path: String) -> Node:
	if hud == null:
		return null
	return hud.get_node_or_null(path)


## Постобработка 3D до отрисовки интерфейса.
## Эффект скорости во всех сценах настраивается в ОДНОМ месте — узле
## `VisualEffects/Speed` (шаблон `scenes/effects/speed_effect.tscn`).
## Если узла в сцене нет, он создаётся из того же шаблона: второго набора
## настроек (старый ресурс, uniform'ы материала) больше нет.
func _setup_world_effects() -> void:
	_bind_visual_effects()
	_speed_feel = _resolve_speed_feel()
	_ghost_look = _resolve_ghost_look()
	_screen_look = _find_screen_look()
	if _screen_look != null:
		speed_rect = _screen_look
		speed_fx_material = speed_rect.material as ShaderMaterial
		speed_rect.visible = true
		_screen_look.bind_speed(_speed_feel)
		if fx_nodes != null:
			fx_nodes.configure_screen(track)
		else:
			_screen_look.configure_for_track(track)
		if speed_rect.get_parent() == hud and hud.get_node_or_null("RallyHUD") != null:
			hud.move_child(speed_rect, 0)
		_setup_rain_lens()
		return
	# Старый простой ColorRect без скрипта экрана: числа всё равно из узла.
	speed_rect = hud.get_node_or_null("SpeedShaderRect") as ColorRect
	if speed_rect == null:
		speed_rect = ColorRect.new()
		speed_rect.name = "SpeedShaderRect"
		speed_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hud.add_child(speed_rect)
		speed_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		hud.move_child(speed_rect, 0)
		speed_fx_material = ShaderMaterial.new()
		speed_fx_material.shader = SpeedShader
		speed_rect.material = speed_fx_material
	else:
		speed_fx_material = speed_rect.material as ShaderMaterial
	speed_rect.visible = true
	if speed_fx_material != null:
		_apply_speed_uniforms(speed_fx_material)
		var cfg := s_settings()
		Ps1Materials.configure_post_effect(
			speed_fx_material, cfg.is_retro(track), cfg.retro_style_strength,
			float(cfg.retro_resolution_height), cfg.color_bits_for(track), cfg.dither_for(track)
		)
		cfg.apply_shader_overrides(speed_fx_material, cfg.screen_shader_overrides)
	_setup_rain_lens()


## Капли на линзе — экранный слой rain_drops ПОД ретро-фильтром speed_fx
## (порядок слоёв из shaders/README_RU.md). Создаётся один раз при сборке
## HUD, дальше живёт только на uniform'ах: интенсивность из погоды,
## диагональ смаза — из узла Speed.
func _setup_rain_lens() -> void:
	if hud == null or speed_rect == null or speed_rect.get_parent() != hud:
		return
	if _rain_lens_rect != null and is_instance_valid(_rain_lens_rect):
		return
	_rain_lens_rect = ColorRect.new()
	_rain_lens_rect.name = "RainRect"
	_rain_lens_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rain_lens_mat = ShaderMaterial.new()
	_rain_lens_mat.shader = RainLensShader
	_rain_lens_rect.material = _rain_lens_mat
	_rain_lens_rect.visible = false
	hud.add_child(_rain_lens_rect)
	_rain_lens_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	# Ниже SpeedShaderRect — фильтр пикселизует капли, выше панелей HUD нет:
	# вставка перед фильтром оставляет порядок [Rain, Speed, RallyHUD].
	hud.move_child(_rain_lens_rect, speed_rect.get_index())
	if _screen_look != null:
		_rain_lens_mat.set_shader_parameter("resolution_y", float(_screen_look.pixel_height))


## Каждый кадр: капли на линзе — из погоды (только дождь) и из скорости.
## Без осадков слой гасится целиком — кадр не платит за выборку экрана.
func _update_rain_lens(speed_kmh: float) -> void:
	if _rain_lens_mat == null or _rain_lens_rect == null or not is_instance_valid(_rain_lens_rect):
		return
	var base := 0.0
	if weather != null and weather.has_precipitation() \
			and weather.precipitation == WeatherType.Precipitation.RAIN:
		base = clampf(weather.precipitation_intensity, 0.0, 1.0)
	if base <= 0.001:
		_rain_lens_rect.visible = false
		return
	var speed_f := 0.0
	if _speed_feel != null:
		speed_f = _speed_feel.intensity_for(speed_kmh, _track_allows_speed())
	else:
		speed_f = clampf(speed_kmh / 220.0, 0.0, 1.0)
	_rain_lens_rect.visible = true
	# На ходу брызг на стекле ощутимо больше — но ливень важнее лимита.
	_rain_lens_mat.set_shader_parameter("intensity", minf(1.0, base * (1.0 + 0.45 * speed_f)))
	_rain_lens_mat.set_shader_parameter("speed", speed_f)


## Каждый кадр: штрихи мирового дождя наклоняются по относительной
## скорости капли (падение + ветер − скорость машины) и вытягиваются —
## на трассе дождь читается объёмным, а не вертикальным полотном.
func _update_rain_streak(car_velocity: Vector3) -> void:
	if _weather_particles == null or weather == null:
		return
	if weather.precipitation != WeatherType.Precipitation.RAIN:
		return
	var quad := _weather_particles.draw_pass_1 as QuadMesh
	if quad == null:
		return
	var mat := quad.material as ShaderMaterial
	if mat == null or mat.shader == null:
		return
	var fall := 25.0
	var pm := _weather_particles.process_material as ParticleProcessMaterial
	if pm != null:
		fall = (pm.initial_velocity_min + pm.initial_velocity_max) * 0.5
	var wind := Vector3(weather.wind_speed, 0.0, weather.wind_speed * 0.35)
	var relative := wind + Vector3(0.0, -fall, 0.0) - car_velocity
	if relative.length_squared() < 0.25:
		relative = Vector3(0.0, -1.0, 0.0)
	var horizontal := Vector2(relative.x, relative.z).length()
	mat.set_shader_parameter("rain_dir", relative.normalized())
	mat.set_shader_parameter("stretch", clampf(1.0 + horizontal / 25.0, 1.0, 3.0))


## Узел с числами эффекта скорости. Нет в сцене — добавляем из шаблона,
## чтобы эффект был одинаковым везде, а не «где-то есть, где-то нет».
func _resolve_speed_feel() -> SpeedFeelType:
	if fx_nodes != null and fx_nodes.speed() != null:
		return fx_nodes.speed()
	if _speed_feel != null and is_instance_valid(_speed_feel):
		return _speed_feel
	var node := SpeedFeelScene.instantiate() as SpeedFeelType
	node.name = "Speed"
	if fx_nodes != null:
		fx_nodes.add_child(node)
	else:
		add_child(node)
	push_warning(
		"RallyStage: в сцене нет узла VisualEffects/Speed — добавлен из scenes/effects/speed_effect.tscn."
	)
	return node


## Узел настроек призрака и живой дельты. Нет в сцене — создаём из шаблона.
func _resolve_ghost_look() -> GhostLookType:
	if fx_nodes != null and fx_nodes.ghost() != null:
		return fx_nodes.ghost()
	if _ghost_look != null and is_instance_valid(_ghost_look):
		return _ghost_look
	var node := GhostLookScene.instantiate() as GhostLookType
	if node == null:
		return null
	node.name = "Ghost"
	if fx_nodes != null:
		fx_nodes.add_child(node)
	else:
		add_child(node)
	return node


func _setup_ghost_session() -> void:
	if _ghost_look == null or track == null or network == null:
		return
	var game: Node = get_node_or_null("/root/RallyGame")
	var key: String = _record_key()
	var veh_id: String = ""
	if game != null and game.has_method("get_race_vehicle_id"):
		veh_id = String(game.call("get_race_vehicle_id"))
	if veh_id.is_empty() and car != null and not car.scene_file_path.is_empty():
		veh_id = car.scene_file_path.get_file().get_basename()
	var start_along: float = clampf(s_spawn().car_spawn_distance, 0.0, network.total_length)
	var finish_along: float = network.total_length
	var night_flag: bool = WeatherType.resolve_night_choice(time_choice, weather, track.night_mode)
	_ghost_look.begin_session(
		self,
		network,
		key,
		car,
		veh_id,
		start_along,
		finish_along,
		track.target_time,
		night_flag
	)
	var ghost_options := _hud_node("RallyHUD/PausePanel/Box/GhostOptions")
	if ghost_options != null and ghost_options.has_method("initialize"):
		ghost_options.call("initialize", _ghost_look, delta_widget)
	if delta_widget != null:
		delta_widget.set("enabled", _ghost_look.effective_delta_enabled())
		if delta_widget.has_method("clear_runtime"):
			delta_widget.call("clear_runtime")
		if hud_controller != null:
			hud_controller.apply_hud_style()
	_last_ghost_state = _ghost_look.update_runtime(0.0, 0.0, false, false)


## Экранный фильтр: сначала из VisualEffects, потом узел под HUD.
func _find_screen_look() -> ScreenLookType:
	if fx_nodes != null and fx_nodes.screen() != null:
		return fx_nodes.screen()
	if hud == null:
		return null
	return hud.get_node_or_null("SpeedShaderRect") as ScreenLookType


## Числа скорости на материал: только из узла RallySpeedFeel.
func _apply_speed_uniforms(mat: ShaderMaterial) -> void:
	if _speed_feel == null:
		return
	mat.set_shader_parameter("blur_strength", _speed_feel.edge_blur_percent / 100.0)
	mat.set_shader_parameter("vignette_strength", _speed_feel.vignette_percent / 100.0)
	mat.set_shader_parameter("blur_gain", _speed_feel.blur_gain)
	mat.set_shader_parameter("cockpit_scale", _speed_feel.cockpit_scale)
	mat.set_shader_parameter("speed_stretch", _speed_feel.edge_stretch_percent / 100.0)


## Микро-вибрация камеры от скорости: смещение в метрах.
## Числа живут в узле `VisualEffects/Speed` (`RallySpeedFeel`), этап только
## добавляет флаг трассы «эффект разрешён» и не считает ничего своего.
## Масштаб (ползунок «Ощущение скорости» в паузе) применяет камера машины.
func speed_shake_offset(speed_kmh: float, time_sec: float) -> Vector3:
	if _speed_feel == null:
		return Vector3.ZERO
	return _speed_feel.sample_camera_shake_offset(speed_kmh, _track_allows_speed(), time_sec)


## Микро-углы вибрации (pitch, yaw, roll) в радианах — той же природы.
func speed_shake_angles(speed_kmh: float, time_sec: float) -> Vector3:
	if _speed_feel == null:
		return Vector3.ZERO
	return _speed_feel.sample_camera_shake_angles_rad(speed_kmh, _track_allows_speed(), time_sec)


## Флаг трассы «запретить эффект скорости». Нет поля — значит не запрещено.
func _track_allows_speed() -> bool:
	if track == null:
		return true
	var allows: Variant = track.get("enable_speed_fx")
	return bool(allows) if allows != null else true


func _setup_hud() -> void:
	if hud == null:
		return
	if _hud_ready:
		return
	_hud_ready = true
	hud.process_mode = Node.PROCESS_MODE_ALWAYS
	_setup_world_effects()

	# Панель этапа (название трассы задаётся из конфига).
	var stage_title := _hud_node("RallyHUD/StagePanel/StageBox/StageTitle") as Label
	stage_label = _hud_node("RallyHUD/StagePanel/StageBox/StageLabel") as Label
	if stage_title != null:
		stage_title.text = track.display_name

	# Таймер и сплиты.
	hud_controller = _hud_node("RallyHUD") as RallyHudType
	if hud_controller != null:
		hud_controller.bind_vehicle(car)
	timer_label = _hud_node("RallyHUD/TimerPanel/TimerBox/TimerLabel") as Label
	split_label = _hud_node("RallyHUD/TimerPanel/TimerBox/SplitLabel") as Label
	delta_widget = _hud_node("RallyHUD/DeltaPanel") as Control

	# Мини-карта — узел из сцены, экспорты (цвета) editable прямо в инспекторе.
	mini_map = _hud_node("RallyHUD/MiniMap") as MiniMap
	# Полноэкранная карта (оверлей): свои режимы FULL и зум 50/100/150 м.
	map_overlay = _hud_node("RallyHUD/MapOverlay") as MapOverlay
	if map_overlay != null:
		map_view = map_overlay.get_map_view()
	if hud_controller != null:
		if map_overlay != null:
			map_overlay.set_hud_style(hud_controller.get_effective_style())
		if hud_controller.has_signal("hud_style_applied"):
			if not hud_controller.is_connected("hud_style_applied", Callable(self, "_on_hud_style_applied")):
				hud_controller.connect("hud_style_applied", Callable(self, "_on_hud_style_applied"))
	_populate_mini_map()
	GameSettings.apply_minimap_setting(mini_map)

	# Спидометр.
	sprite_speedometer = _hud_node("RallyHUD/SpeedPanel/SpriteSpeedometer") as SpriteSpeedometerType
	if sprite_speedometer != null:
		sprite_speedometer.bind_vehicle(car)
	speed_label = _hud_node("RallyHUD/SpeedPanel/SpeedBox/SpeedLabel") as Label
	gear_label = _hud_node("RallyHUD/SpeedPanel/SpeedBox/GearLabel") as Label
	drivetrain_label = _hud_node("RallyHUD/SpeedPanel/SpeedBox/DrivetrainLabel") as Label
	setup_label = _hud_node("RallyHUD/SpeedPanel/SpeedBox/SetupLabel") as Label
	engine_label = _hud_node("RallyHUD/SpeedPanel/SpeedBox/EngineLabel") as Label
	rpm_bar = _hud_node("RallyHUD/SpeedPanel/SpeedBox/RPMBar") as ProgressBar
	rpm_caption = _hud_node("RallyHUD/SpeedPanel/SpeedBox/RpmCaption") as Label

	# Телеметрия.
	telemetry_label = _hud_node("RallyHUD/TelemetryPanel/TeleBox/TelemetryLabel") as Label
	throttle_bar = _hud_node("RallyHUD/TelemetryPanel/TeleBox/ThrottleBar") as GaugeBar
	brake_bar = _hud_node("RallyHUD/TelemetryPanel/TeleBox/BrakeBar") as GaugeBar
	steer_bar = _hud_node("RallyHUD/TelemetryPanel/TeleBox/SteerBar") as GaugeBar
	slip_bar = _hud_node("RallyHUD/TelemetryPanel/TeleBox/SlipBar") as GaugeBar
	suspension_bar = _hud_node("RallyHUD/TelemetryPanel/TeleBox/SuspensionBar") as GaugeBar
	gforce_bar = _hud_node("RallyHUD/TelemetryPanel/TeleBox/GForceBar") as GaugeBar

	# Пауза / финиш: панели скрыты в сцене, кнопки связываем с обработчиками.
	pause_panel = _hud_node("RallyHUD/PausePanel") as PanelContainer
	var camera_settings := _hud_node("RallyHUD/PausePanel/Box/CameraOptions")
	if camera_settings != null and camera_settings.has_method("initialize"):
		camera_settings.call("initialize", car)
	results_panel = _hud_node("RallyHUD/ResultsPanel") as PanelContainer
	results_label = _hud_node("RallyHUD/ResultsPanel/Box/ResultsLabel") as Label
	var buttons := [
		["RallyHUD/PausePanel/Box/ControlsButton", "controls_pressed"],
		["RallyHUD/PausePanel/Box/ResumeButton", "resume_pressed"],
		["RallyHUD/PausePanel/Box/RestartButton", "restart_pressed"],
		["RallyHUD/PausePanel/Box/MenuButton", "menu_pressed"],
		["RallyHUD/PausePanel/Box/QuitButton", "quit_pressed"],
		["RallyHUD/ResultsPanel/Box/AgainButton", "restart_pressed"],
		["RallyHUD/ResultsPanel/Box/MenuButton", "menu_pressed"],
	]
	pause_buttons.clear()
	for entry in buttons:
		var button := _hud_node(entry[0]) as Button
		if button != null:
			button.focus_mode = Control.FOCUS_ALL
			pause_buttons.append(button)
			if not button.pressed.is_connected(_on_button_pressed):
				button.pressed.connect(_on_button_pressed.bind(entry[1]))
	resume_button = _hud_node("RallyHUD/PausePanel/Box/ResumeButton") as Button
	again_button = _hud_node("RallyHUD/ResultsPanel/Box/AgainButton") as Button

	# Слайдеры и кнопки в модалках тоже должны принимать фокус: иначе
	# стрелками/D-pad в паузе нельзя дойти до настроек.
	for panel in [pause_panel, results_panel]:
		if panel == null:
			continue
		for node in panel.find_children("*", "Control", true, false):
			var control := node as Control
			if control is BaseButton or control is Range:
				control.focus_mode = Control.FOCUS_ALL

	hint_label = _hud_node("RallyHUD/Hint") as Label
	clutch_notice = _hud_node("RallyHUD/ClutchNotice") as Label
	edge_notice = _hud_node("RallyHUD/EdgeNotice") as Label
	var touch_controls := _hud_node("RallyHUD/TouchControls")
	if touch_controls != null and touch_controls.has_signal("pause_requested"):
		var pause_callback := Callable(self, "_on_touch_pause_requested")
		if not touch_controls.is_connected("pause_requested", pause_callback):
			touch_controls.connect("pause_requested", pause_callback)
	_update_input_hint()
	_setup_ghost_session()
	var controller := _controller_manager()
	if controller != null and controller.has_signal("active_device_changed"):
		if not controller.is_connected("active_device_changed", _on_active_input_device_changed):
			controller.connect("active_device_changed", _on_active_input_device_changed)
		if controller.has_signal("bindings_changed") and not controller.is_connected("bindings_changed", _update_input_hint):
			controller.connect("bindings_changed", _update_input_hint)


func _controller_manager() -> Node:
	return get_node_or_null("/root/ControllerManager")


func _on_active_input_device_changed(_gamepad_active: bool) -> void:
	_update_input_hint()


## Подсказка отражает текущие, а не заводские назначения активного устройства.
func _update_input_hint() -> void:
	if hint_label == null:
		return
	var controller := _controller_manager()
	if controller == null or not controller.has_method("binding_label"):
		return
	var device := "gamepad" if bool(controller.get("gamepad_active")) else "keyboard"
	var label := func(action: String) -> String: return String(controller.call("binding_label", action, device))
	hint_label.text = "[%s/%s] ГАЗ/ТОРМОЗ  •  [%s/%s] РУЛЬ  •  [%s] РУЧНИК  •  [%s/%s] КПП" % [
		label.call("throttle"), label.call("brake"), label.call("steer_left"), label.call("steer_right"),
		label.call("handbrake"), label.call("shift_down"), label.call("shift_up"),
	]
	if car != null and car.manual_clutch_control:
		hint_label.text += "  •  [%s] СЦЕПЛЕНИЕ" % label.call("clutch")
	hint_label.text += "  •  [%s] КАМЕРА  •  [%s] ПАУЗА" % [label.call("camera_switch"), label.call("pause")]
	if device == "keyboard":
		hint_label.text += "  •  [%s] ТРЕК  •  [%s] RADIO" % [
			label.call("radio_next"), label.call("radio_toggle")
		]
		hint_label.text += "  •  [%s] КАРТА  •  [%s] GTA-КАРТА  •  [%s/%s] ЗУМ" % [
			label.call("map_toggle"), label.call("map_gta_mode"),
			label.call("map_zoom_out"), label.call("map_zoom_in")
		]


func _on_button_pressed(action: String) -> void:
	match action:
		"controls_pressed":
			_open_input_settings()
		"resume_pressed":
			_on_resume_pressed()
		"restart_pressed":
			_on_restart_pressed()
		"menu_pressed":
			_on_menu_pressed()
		"quit_pressed":
			_on_quit_pressed()


func _update_hud() -> void:
	if car == null:
		return
	if hud_controller != null:
		hud_controller.set_camera_mode(car.camera_mode)
	var stage_time_str := _format_time(stage_time)
	if hud_controller != null:
		hud_controller.update_timer_display(stage_time_str)
	elif timer_label != null:
		timer_label.text = stage_time_str
	if rpm_bar != null:
		rpm_bar.max_value = car.max_rpm
		rpm_bar.value = car.current_rpm
	if rpm_caption != null:
		rpm_caption.text = "%d / %d ОБ/МИН%s" % [roundi(car.current_rpm), roundi(car.max_rpm), " · ОТСЕЧКА" if car.motor_is_redline else ""]
	if setup_label != null:
		var current_setup: CarSetupType = car.active_setup
		setup_label.text = current_setup.display_name if current_setup != null else "СЦЕНИЧЕСКАЯ МАШИНА"
		setup_label.tooltip_text = setup_label.text
	if engine_label != null:
		var active: CarSetupType = car.active_setup
		var engine_name: String = active.engine_name if active != null and not active.engine_name.is_empty() else "ДВИГАТЕЛЬ"
		var turbo_text: String = " · TURBO" if active != null and active.turbo and not engine_name.to_upper().contains("TURBO") else ""
		engine_label.text = "%s · %d Н·м%s" % [engine_name, roundi(car.max_torque), turbo_text]
		engine_label.tooltip_text = engine_label.text
	if stage_label != null:
		var conditions: String = ""
		if weather != null:
			conditions += "  |  %s" % weather.display_name
		if track_profile != null and track.route_sections.is_empty():
			conditions += "  |  %s" % track_profile.display_name
		var surface_label: String = track.surface_name
		if network != null and not track.route_sections.is_empty():
			var p: Vector3 = to_local(car.global_position)
			var along: float = network.along_road(p.x, p.z)
			var section = track.section_at(along)
			if section != null:
				surface_label = "%s · %.1f м · %.1f км · %s" % [section.surface_name, track.half_width_at(along) * 2.0, along / 1000.0, section.title]
		elif network != null and track.procedural:
			var p: Vector3 = to_local(car.global_position)
			var along: float = network.along_road(p.x, p.z)
			surface_label = "%s · %.1f м" % [track.surface_name, track.half_width_at(along) * 2.0]
		var marathon_game: Node = get_node_or_null("/root/RallyGame")
		if marathon_game != null and marathon_game.has_method("marathon_active") and bool(marathon_game.call("marathon_active")):
			conditions += "  |  ЭТАП %d/%d · СИД %d" % [int(marathon_game.get("marathon_index")) + 1, marathon_game.get("marathon_seeds").size(), track.generation_seed]
		stage_label.text = "%s  |  %.0f м  |  %s  |  УРОВЕНЬ %d/5%s" % [
			track.display_name,
			network.total_length if network != null else 0.0,
			surface_label,
			track.difficulty,
			conditions
		]
	if split_label != null:
		if track != null and track.free_roam:
			split_label.text = "СВОБОДНАЯ ЕЗДА"
		elif stage_finished:
			split_label.text = "ФИНИШ!  %s" % _format_time(stage_time)
		elif last_cp_index >= 0 and cp_times[last_cp_index] > 0.0:
			var best_split: float = 0.0
			var game: Node = get_node_or_null("/root/RallyGame")
			if game != null:
				best_split = float(game.call("get_best_split", _split_key(last_cp_index)))
			var line: String = "КПП%d %s" % [last_cp_index + 1, _format_time(cp_times[last_cp_index])]
			if best_split > 0.0:
				line += "  |  РЕКОРД %s" % _format_time(best_split)
			split_label.text = line
		else:
			split_label.text = "ЦЕЛЬ %s" % _format_time(track.target_time)
		if s_settings().show_debug_info:
			split_label.text += "  | cell %.1f" % track.terrain_cell
			# Число, которое реально стоит в материале экрана. 0.00 на 100+ км/ч
			# значит «не дошло до шейдера» — видно прямо в игре, без отладчика.
			split_label.text += "  | fx %s" % _speed_fx_debug_text()
	# Спидометр.
	if speed_label != null:
		speed_label.text = str(int(round(car.speed_kmh))).lpad(3, "0")
	if gear_label != null:
		gear_label.text = "%s  |  %s  |  %s" % [car.get_gear_label(), car.get_transmission_label(), car.get_drivetrain_label()]
	if clutch_notice != null:
		clutch_notice.visible = car.engine_stalled or car.shift_notice_time > 0.0
		if car.engine_stalled:
			clutch_notice.text = "ДВИГАТЕЛЬ ЗАГЛОХ — ВЫЖМИТЕ СЦЕПЛЕНИЕ ДЛЯ ЗАПУСКА"
		elif car.shift_notice_time > 0.0:
			clutch_notice.text = car.shift_notice
	if drivetrain_label != null:
		drivetrain_label.text = car.get_drivetrain_label()
	if sprite_speedometer != null and (
		sprite_speedometer.data_source == SpriteSpeedometerType.DataSource.AUTO
		or sprite_speedometer.data_source == SpriteSpeedometerType.DataSource.VEHICLE_DIRECT
	):
		sprite_speedometer.transmission_text = car.get_transmission_label()
		sprite_speedometer.drivetrain_text = car.get_drivetrain_label()
		sprite_speedometer.set_telemetry(
			car.speed_kmh,
			car.current_rpm,
			car.max_rpm,
			car.get_gear_label(),
			car.motor_is_redline
		)
	# Телеметрия.
	if throttle_bar != null:
		throttle_bar.set_value(car.throttle_amount)
	if brake_bar != null:
		brake_bar.set_value(car.brake_amount)
	if steer_bar != null:
		steer_bar.set_value(car.steering_amount)
	if slip_bar != null:
		slip_bar.set_value(clampf(car.get_average_tire_slip(), 0.0, 1.0))
	if suspension_bar != null:
		suspension_bar.set_value(car.get_max_suspension_compression())
	if gforce_bar != null:
		var accel: Vector3 = (car.linear_velocity - _prev_lin_vel) / maxf(_frame_delta, 0.0001)
		_prev_lin_vel = car.linear_velocity
		gforce_bar.set_value(clampf(Vector2(accel.x, accel.z).length() / 9.81, 0.0, 1.0))
	# Живая дельта и призрак.
	if delta_widget != null and not _last_ghost_state.is_empty():
		if delta_widget.has_method("update_live_delta"):
			delta_widget.call("update_live_delta", _last_ghost_state)
	# Мини-карта (HUD) и карта в оверлее получают одинаковые данные.
	var maps: Array[MiniMap] = []
	if mini_map != null:
		maps.append(mini_map)
	if map_view != null and map_overlay != null and map_overlay.visible:
		maps.append(map_view)
	if not maps.is_empty():
		var forward: Vector3 = car.global_transform.basis.z
		var heading: float = atan2(-forward.x, -forward.z)
		var car_pos := Vector2(car.global_position.x, car.global_position.z)
		for m in maps:
			m.set_car(car_pos, heading)
		if bool(_last_ghost_state.get("ghost_map_active", false)):
			var g_pos := Vector2(_last_ghost_state.get("ghost_pos_xz", Vector2.ZERO))
			var g_head: float = float(_last_ghost_state.get("ghost_heading", 0.0))
			for m in maps:
				m.set_ghost(g_pos, g_head, true)
		else:
			for m in maps:
				m.clear_ghost()
		var progress: float = 0.0
		if network != null and network.total_length > 0.0:
			progress = clampf(
				network.along_road(car.global_position.x, car.global_position.z) / network.total_length,
				0.0, 1.0
			)
		for m in maps:
			m.set_progress(progress)


func _populate_mini_map() -> void:
	if mini_map == null or network == null:
		return
	# Каждая дорога сети — своя ломаная (без линий между дорогами).
	# Бюджет 1400 точек делится по длине кривых.
	var routes: Array = []
	var total: float = maxf(network.total_length, 0.0001)
	for curve_index in range(network.curve_count()):
		var curve_len: float = network.curve_length(curve_index)
		if curve_len < 1.0:
			continue
		var count: int = maxi(2, mini(1400, roundi(1400.0 * curve_len / total)))
		var route := PackedVector2Array()
		for i in range(count):
			var p: Vector3 = network.point_at_curve(curve_index, curve_len * float(i) / float(maxi(1, count - 1)))
			route.append(Vector2(p.x, p.z))
		routes.append(route)
	if routes.is_empty():
		routes.append(PackedVector2Array())
	var cps := PackedVector2Array()
	for cp in checkpoints:
		cps.append(cp["pos"])
	mini_map.set_routes(
		routes,
		cps,
		Vector2(start_pos.x, start_pos.z),
		Vector2(finish_pos.x, finish_pos.z)
	)
	if map_view != null:
		map_view.set_routes(
			routes,
			cps,
			Vector2(start_pos.x, start_pos.z),
			Vector2(finish_pos.x, finish_pos.z)
		)


## Переключение полной карты (оверлей): Tab открывает/закрывает.
func _toggle_map() -> void:
	if map_overlay != null:
		map_overlay.toggle()


## Приближение/отдаление карты: в оверлее — его зум, иначе зум GTA-мини-карты.
func _map_zoom(direction: int) -> void:
	if map_overlay != null and map_overlay.visible:
		map_overlay.cycle_zoom(direction)
	elif mini_map != null and (mini_map.get_map_mode() == MiniMap.MapMode.GTA or mini_map.zoom_meters() > 0.0):
		mini_map.cycle_zoom(direction)


## Переключение динамической мини-карты в стиле GTA на HUD (поворот по ходу,
## зум 50/100/150 м). Полная карта оверлея от этого не трогается.
func _toggle_gta_minimap() -> void:
	if mini_map == null:
		return
	if mini_map.get_map_mode() == MiniMap.MapMode.GTA:
		mini_map.set_map_mode(MiniMap.MapMode.MINI)
	else:
		mini_map.set_map_mode(MiniMap.MapMode.GTA)


## Стиль HUD поменялся (например, из меню паузы): переносим его в оверлей карты.
func _on_hud_style_applied(_pixel_active: bool) -> void:
	if map_overlay != null and hud_controller != null:
		map_overlay.set_hud_style(hud_controller.get_effective_style())


## Рекорд с учётом условий заезда. Погода и профиль полотна меняют сцепление,
## поэтому сухой асфальт и мокрая глина — разные таблицы рекордов.
func _record_key() -> String:
	var game: Node = get_node_or_null("/root/RallyGame")
	if game != null and game.has_method("record_key_for"):
		return String(game.call("record_key_for", track))
	return track.get_record_key()


func _split_key(cp_index: int) -> String:
	return "%s_cp%d" % [_record_key(), cp_index]


func _format_time(seconds: float) -> String:
	var minutes: int = floori(seconds / 60.0)
	var remaining: float = fmod(seconds, 60.0)
	return "%02d:%06.3f" % [minutes, remaining]


# ---------------------------------------------------------------- цикл


var _route_weather_clock: float = 0.0
var _hitch_monitor := HitchMonitor.new()
var _route_particles_intensity: float = -1.0
var _route_weather_complete: WeatherType = null

func _update_route_weather(delta: float) -> void:
	if car == null or network == null or track.route_sections.is_empty():
		return
	_route_weather_clock += delta
	if _route_weather_clock < 1.0:
		return
	_route_weather_clock = 0.0
	var p: Vector3 = to_local(car.global_position)
	var along: float = network.along_road(p.x, p.z)
	var section = track.section_at(along)
	if section == null or section.weather == null:
		return
	var previous = track.route_sections[0].weather
	for candidate in track.route_sections:
		if candidate == section:
			break
		if candidate != null and candidate.weather != null:
			previous = candidate.weather
	if previous == null:
		previous = section.weather
	var blend: float = smoothstep(section.start_distance, section.start_distance + section.transition_length, along)
	if blend >= 1.0 and _route_weather_complete == section.weather:
		return
	_route_weather_complete = section.weather if blend >= 1.0 else null
	var next_weather: WeatherType = section.weather.duplicate() as WeatherType
	for property in section.weather.get_property_list():
		var key: String = property.name
		if (int(property.usage) & PROPERTY_USAGE_SCRIPT_VARIABLE) == 0:
			continue
		if property.type == TYPE_FLOAT:
			next_weather.set(key, lerpf(float(previous.get(key)), float(section.weather.get(key)), blend))
		elif property.type == TYPE_COLOR:
			var raw_color: Variant = previous.get(key)
			var from_color: Color = raw_color if raw_color is Color else Color.WHITE
			next_weather.set(key, from_color.lerp(section.weather.get(key), blend))
	if blend < 0.5:
		next_weather.precipitation = previous.precipitation
	# precipitation хранится как int, поэтому приводим его к enum перед сравнением.
	var previous_precipitation: WeatherType.Precipitation = (
		(weather.precipitation as WeatherType.Precipitation)
		if weather != null else WeatherType.Precipitation.NONE
	)
	var had_weather: bool = weather != null
	var previous_intensity: float = _route_particles_intensity
	weather = next_weather
	_configure_world()
	# Частицы пересоздаются только при заметном изменении, не каждый кадр.
	if not had_weather or previous_precipitation != weather.precipitation or absf(previous_intensity - weather.precipitation_intensity) > 0.02:
		_setup_precipitation()
		_route_particles_intensity = weather.precipitation_intensity
	if _road_material != null:
		_road_material.set_shader_parameter("wetness", _weather_wetness())
		_road_material.set_shader_parameter("snow_cover", _weather_snow_cover())
	if _ground_material != null:
		_ground_material.set_shader_parameter("wetness", _weather_wetness())
		_ground_material.set_shader_parameter("snow_cover", _weather_snow_cover())
	# Снег поверх летнего покрытия — другой набор пятен (накат, лёд, слякоть).
	if road_decals != null:
		road_decals.set_snow_cover(_weather_snow_cover())


func _process(delta: float) -> void:
	if Engine.is_editor_hint():
		_process_editor(delta)
		return
	var hitch_usec: int = _hitch_monitor.sample(Time.get_ticks_usec(),
		_stage_live and not _restarting and not is_paused and get_window().has_focus())
	if hitch_usec > 0:
		var context := {"track": track.resource_path if track != null else "",
			"streaming": world_streamer.statistics() if is_instance_valid(world_streamer) else {}}
		if is_instance_valid(car):
			context["car_position"] = str(car.global_position)
			context["speed_kmh"] = car.speed_kmh
		_hitch_monitor.report(hitch_usec, context)
	if not _stage_live or _restarting:
		# Идёт генерация мира или переключение чанков при рестарте: машину и HUD не трогаем.
		return
	# Меняем только место рождения новых капель. Уже выпавшие частицы
	# остаются в мировых координатах и не перемещаются вместе с машиной.
	if _weather_particles != null and car != null and not get_tree().paused:
		_weather_particles.global_position = _anchor_for(car.global_position, car.linear_velocity)
		_update_rain_streak(car.linear_velocity)
	# Во время переназначения и в кадре закрытия клавиша паузы не должна
	# закрывать саму паузу или запускать повторно назначенное действие.
	if input_settings != null and input_settings.blocks_actions():
		return
	# Режимы карты: открытие полной карты, зум 50/100/150 м, GTA-мини-карта.
	# Обрабатываем в _process (как паузу), чтобы клавиши работали независимо
	# от того, хватил ли оверлей карты событие focus-навигации.
	if Input.is_action_just_pressed("map_toggle"):
		_toggle_map()
	if Input.is_action_just_pressed("map_zoom_in"):
		_map_zoom(1)
	if Input.is_action_just_pressed("map_zoom_out"):
		_map_zoom(-1)
	if Input.is_action_just_pressed("map_gta_mode"):
		_toggle_gta_minimap()
	if Input.is_action_just_pressed("ui_cancel"):
		# По плате GTA: Esc сначала закрывает карту, паузу не трогает.
		if map_overlay != null and map_overlay.visible:
			map_overlay.close()
			return
	if Input.is_action_just_pressed("pause"):
		_set_paused(not is_paused)
		return
	if is_paused:
		# B/○ на геймпаде и Esc на клавиатуре закрывают паузу. Открытое поверх
		# неё окно управления ловит Esc первым; при закрытом Esc снимает паузу.
		if Input.is_action_just_pressed("ui_cancel"):
			if input_settings == null or not input_settings.visible:
				_set_paused(false)
		return
	_update_route_weather(delta)
	# Колея в траве тянется за машиной и распрямляется сзади.
	_update_grass(delta)
	# Машина не должна уехать за край карты даже в обход стен.
	_keep_car_in_bounds(delta)
	# Граница «по-человечески»: подсказка, мягкий отскок и возврат на трассу.
	_update_world_bounds_feedback(delta)
	# Страховка от «катапульты»: скорость выше игровой — это уже баг физики.
	_guard_car_speed()
	# Свободная езда: без таймера, КПП и финиша — просто катаемся.
	var free_roam: bool = track != null and track.free_roam
	if not stage_finished and not free_roam:
		if Input.get_action_strength("throttle") > 0.05:
			timer_running = true
		if timer_running:
			stage_time += delta
		_check_checkpoints()
	var ai_race := get_node_or_null("AiRace") as AiRaceManager
	if ai_race != null:
		ai_race.tick(delta, stage_time, timer_running)
	if not stage_finished and not free_roam:
		_check_finish()
	if _ghost_look != null and car != null and network != null and not stage_finished and not free_roam:
		_last_ghost_state = _ghost_look.update_runtime(delta, stage_time, timer_running, false)
	var speed: float = car.speed_kmh if car != null else 0.0
	var camera_mode: int = car.camera_mode if car != null else 0
	# Единственный путь: узел Speed -> экранный фильтр.
	if _screen_look != null:
		_screen_look.set_preview_speed(speed, camera_mode)
	elif speed_fx_material != null and _speed_feel != null:
		var intensity: float = _speed_feel.intensity_for(speed, _track_allows_speed())
		speed_fx_material.set_shader_parameter("speed_intensity", intensity)
		speed_fx_material.set_shader_parameter("camera_mode", camera_mode)
	_update_rain_lens(speed)
	_report_speed_fx(speed)
	_hud_clock += delta
	if _hud_clock >= HUD_REFRESH:
		_frame_delta = _hud_clock
		_hud_clock = 0.0
		_update_hud()


## Значение, которое стоит в материале экрана, для строки диагностики в HUD.
func _speed_fx_debug_text() -> String:
	if speed_fx_material == null:
		return "нет материала"
	var raw: Variant = speed_fx_material.get_shader_parameter("speed_intensity")
	if raw == null:
		return "нет uniform'а"
	return "%.2f" % float(raw)


## Один раз за заезд: если скорость уже приличная, в консоли появляется либо
## причина молчания, либо подтверждение с числами. Раньше это был тихий ноль,
## и понять, где конфликт настроек, было нельзя.
func _report_speed_fx(speed: float) -> void:
	if _speed_fx_reported or speed_fx_material == null or speed < SPEED_FX_REPORT_KMH:
		return
	var raw: Variant = speed_fx_material.get_shader_parameter("speed_intensity")
	var intensity: float = float(raw) if raw != null else 0.0
	if intensity > 0.001:
		_speed_fx_reported = true
		if _speed_feel != null:
			print(
				"Эффект скорости работает: %.0f км/ч, интенсивность %.2f, узел Speed %s (%.0f→%.0f км/ч, размытие %.1f%%, виньетка %.0f%%)."
				% [
					speed, intensity, _speed_feel.name,
					_speed_feel.start_kmh, _speed_feel.full_kmh,
					_speed_feel.edge_blur_percent, _speed_feel.vignette_percent
				]
			)
		return
	var reason := ""
	if _screen_look != null:
		reason = _screen_look.speed_blocked_reason()
	elif _speed_feel != null and not _track_allows_speed():
		reason = "трасса запрещает эффект: enable_speed_fx = false"
	elif _speed_feel != null:
		reason = _speed_feel.inactive_reason(speed)
	if reason.is_empty():
		reason = "экранный материал не получил speed_intensity"
	_speed_fx_reported = true
	push_warning("Эффект скорости не работает на %.0f км/ч: %s" % [speed, reason])


## Отложенная пересборка в редакторе (см. settings.auto_rebuild_delay).
func _process_editor(delta: float) -> void:
	if editor_suspend_auto_rebuild:
		_rebuild_pending = false
		_rebuild_timer = 0.0
		_pending_from_track = false
		return
	if not _rebuild_pending:
		return
	if Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		# Пока тянем точку мышью — не пересобираем, чтобы редактор не подвисал
		# посреди перетаскивания.
		_rebuild_timer = 0.0
		return
	_rebuild_timer += delta
	if _rebuild_timer < s_settings().auto_rebuild_delay:
		return
	_rebuild_pending = false
	_rebuild_timer = 0.0
	var from_track: bool = _pending_from_track
	_pending_from_track = false
	if not s_settings().preview_in_editor or not is_inside_tree():
		return
	# Кривая могла «измениться» без реального сдвига точек (выделение,
	# повторный клик) — тогда тяжёлый пересчёт не нужен.
	var signature: float = _curves_signature(_effective_curves())
	if not from_track and is_equal_approx(signature, _built_curve_signature):
		return
	rebuild_preview()


func _check_checkpoints() -> void:
	if car == null or not timer_running or (track != null and track.free_roam):
		return
	var forward := car.global_transform.basis.z
	for i in range(checkpoints.size()):
		if cp_triggered[i]:
			continue
		var cp: Dictionary = checkpoints[i]
		var dx: float = car.global_position.x - cp["pos"].x
		var dz: float = car.global_position.z - cp["pos"].y
		if dx * dx + dz * dz < 16.0:
			var tangent := Vector3(cp["tangent"].x, 0.0, cp["tangent"].y)
			if forward.dot(tangent) > 0.3:
				cp_triggered[i] = true
				cp_times[i] = stage_time
				last_cp_index = i
				var game: Node = get_node_or_null("/root/RallyGame")
				if game != null:
					game.call("submit_split", _split_key(i), stage_time)
				if _ghost_look != null:
					var cp_res: Dictionary = _ghost_look.record_checkpoint(i, stage_time)
					if bool(cp_res.get("has_delta", false)) and delta_widget != null and delta_widget.has_method("flash_checkpoint"):
						delta_widget.call("flash_checkpoint", i, float(cp_res.get("delta_sec", 0.0)))
				var controller := _controller_manager()
				if controller != null and controller.has_method("rumble"):
					controller.call("rumble", 0.18, 0.22, 0.10)


func _check_finish() -> void:
	if car == null or not timer_running:
		return
	var dx: float = car.global_position.x - finish_pos.x
	var dz: float = car.global_position.z - finish_pos.z
	var tolerance: float = track.half_width_at(network.total_length) + 4.0
	if dx * dx + dz * dz > tolerance * tolerance:
		return
	var forward := car.global_transform.basis.z
	if forward.dot(finish_dir) > 0.35:
		_finish_stage()


func _finish_stage() -> void:
	if stage_finished:
		return
	stage_finished = true
	var ai_race := get_node_or_null("AiRace") as AiRaceManager
	if ai_race != null:
		ai_race.finish_player(stage_time)
	if car != null:
		car.driving_feedback_active = false
	var feedback_controller := _controller_manager()
	if feedback_controller != null and feedback_controller.has_method("stop_driving_feedback"):
		feedback_controller.call("stop_driving_feedback")
	timer_running = false
	var game: Node = get_node_or_null("/root/RallyGame")
	is_new_record = false
	if game != null:
		is_new_record = bool(game.call("submit_time", _record_key(), stage_time))
		best_time = float(game.call("get_best_time", _record_key()))
	var ghost_summary: String = ""
	if _ghost_look != null:
		var ghost_result: Dictionary = _ghost_look.finish_session(stage_time, is_new_record)
		ghost_summary = String(ghost_result.get("summary_line", ""))
		if delta_widget != null and bool(ghost_result.get("has_prev_ghost", false)) and delta_widget.has_method("update_live_delta"):
			var final_state := _last_ghost_state.duplicate()
			final_state["delta_active"] = _ghost_look.effective_delta_enabled()
			final_state["delta_sec"] = float(ghost_result.get("delta_vs_ghost", 0.0))
			delta_widget.call("update_live_delta", final_state)
	var marathon_running: bool = game != null and game.has_method("marathon_active") and bool(game.call("marathon_active"))
	if marathon_running:
		game.call("finish_marathon_stage", stage_time)
		if again_button != null:
			again_button.text = "СЛЕДУЮЩИЙ ЭТАП  ▶" if bool(game.call("marathon_has_next")) else "В ГЛАВНОЕ МЕНЮ"
	if results_panel != null:
		results_panel.visible = true
		if results_label != null:
			var record_line: String = "НОВЫЙ РЕКОРД!" if is_new_record else "ЛУЧШЕЕ: %s" % _format_time(best_time)
			if marathon_running:
				var completed: int = game.get("marathon_times").size()
				var count: int = game.get("marathon_seeds").size()
				var heading := "МАРАФОН ЗАВЕРШЁН" if completed == count else "МАРАФОН · ЭТАП %d/%d" % [completed, count]
				results_label.text = "%s\nЭТАП  %s\nОБЩЕЕ ВРЕМЯ  %s\nСИД  %d" % [heading, _format_time(stage_time), _format_time(float(game.call("marathon_total"))), track.generation_seed]
			else:
				results_label.text = "%s\n\nВРЕМЯ  %s\n%s" % [track.display_name, _format_time(stage_time), record_line]
			if not ghost_summary.is_empty():
				results_label.text += "\n" + ghost_summary
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if again_button != null:
		again_button.grab_focus()
	var controller := _controller_manager()
	if controller != null and controller.has_method("rumble"):
		controller.call("rumble", 0.45, 0.85, 0.45)


func _on_touch_pause_requested() -> void:
	if stage_finished:
		return
	if input_settings != null and input_settings.blocks_actions():
		return
	_set_paused(not is_paused)


func _set_paused(value: bool) -> void:
	is_paused = value
	get_tree().paused = value
	if pause_panel != null:
		pause_panel.visible = value
	if value:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		if resume_button != null:
			resume_button.grab_focus()
	else:
		if input_settings != null and input_settings.visible:
			input_settings.close()
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if car != null and car.mouse_look_enabled else Input.MOUSE_MODE_VISIBLE
		if not stage_finished and is_inside_tree():
			get_viewport().gui_release_focus()


func _open_input_settings() -> void:
	var hud_root := _hud_node("RallyHUD") as Control
	if hud_root == null:
		return
	if input_settings == null:
		input_settings = InputSettings.new()
		input_settings.name = "InputSettings"
		hud_root.add_child(input_settings)
	# Окно настроек всегда выше карточки радио, панели паузы и HUD.
	hud_root.move_child(input_settings, hud_root.get_child_count() - 1)
	input_settings.open()


func _on_resume_pressed() -> void:
	_set_paused(false)


func can_restart_in_place() -> bool:
	if not _stage_live or _restarting or car == null or not is_instance_valid(car) or network == null or track == null:
		return false
	var game: Node = get_node_or_null("/root/RallyGame")
	var marathon_running: bool = game != null and game.has_method("marathon_active") and bool(game.call("marathon_active"))
	# В режиме «каждый заезд — новая трасса» рестарт перегенерирует сид маршрута.
	if track.procedural and track.reroll_seed_each_visit and not marathon_running:
		return false
	return true


func restart_in_place() -> void:
	if not can_restart_in_place():
		return
	var spawn_xform: Transform3D = _make_spawn_transform()
	var spawn_local: Vector3 = spawn_xform.origin
	if world_streamer != null and not world_streamer.is_area_ready(spawn_local):
		_restart_streamed_async(spawn_xform, spawn_local)
		return
	_apply_instant_restart(spawn_xform)


func _restart_streamed_async(spawn_xform: Transform3D, spawn_local: Vector3) -> void:
	_restarting = true
	is_paused = false
	if get_tree() != null:
		get_tree().paused = false
	if pause_panel != null:
		pause_panel.visible = false
	if results_panel != null:
		results_panel.visible = false
	car.process_mode = Node.PROCESS_MODE_DISABLED
	car.freeze = true
	car.spawn_transform = spawn_xform
	if car.has_method("restart_at_spawn"):
		car.restart_at_spawn()
	else:
		car.reset_to_spawn()
	await world_streamer.prepare_for_restart(spawn_local)
	if not is_inside_tree() or not is_instance_valid(car):
		_restarting = false
		return
	await _apply_instant_restart(spawn_xform)


func _apply_instant_restart(spawn_xform: Transform3D) -> void:
	_restarting = true
	_marathon_transitioning = false
	is_paused = false
	if get_tree() != null:
		get_tree().paused = false
	if world_streamer != null and world_streamer.has_method("reset_for_restart"):
		world_streamer.reset_for_restart(spawn_xform.origin)
	if input_settings != null and input_settings.visible:
		input_settings.close()
	if pause_panel != null:
		pause_panel.visible = false
	if results_panel != null:
		results_panel.visible = false
	if again_button != null:
		again_button.text = "ЗАЕЗД ЗАНОВО"

	_route_weather_clock = 0.0
	_route_weather_complete = null
	_route_particles_intensity = -1.0
	if track != null and not track.route_sections.is_empty():
		var first_section = track.section_at(0.0)
		weather = first_section.weather.duplicate() if first_section != null and first_section.weather != null else WeatherType.new()
		_configure_world()
		_setup_precipitation()
		if _road_material != null:
			_road_material.set_shader_parameter("wetness", _weather_wetness())
			_road_material.set_shader_parameter("snow_cover", _weather_snow_cover())
		if _ground_material != null:
			_ground_material.set_shader_parameter("wetness", _weather_wetness())
			_ground_material.set_shader_parameter("snow_cover", _weather_snow_cover())
		if road_decals != null:
			road_decals.set_snow_cover(_weather_snow_cover())
		if car != null and car.tire_marks != null:
			car.tire_marks.snow_cover = _weather_snow_cover()
			car.tire_marks.wetness = _weather_wetness()

	stage_time = 0.0
	timer_running = false
	stage_finished = false
	var ai_race := get_node_or_null("AiRace") as AiRaceManager
	if ai_race != null:
		ai_race.restart()
	is_new_record = false
	last_cp_index = -1
	for i in range(cp_triggered.size()):
		cp_triggered[i] = false
	for i in range(cp_times.size()):
		cp_times[i] = 0.0
	_prev_lin_vel = Vector3.ZERO
	_last_ghost_state.clear()
	_speed_fx_reported = false
	surface_state.clear()
	var game: Node = get_node_or_null("/root/RallyGame")
	if game != null and game.has_method("get_best_time"):
		best_time = float(game.call("get_best_time", _record_key()))

	var controller := _controller_manager()
	if controller != null and controller.has_method("stop_driving_feedback"):
		controller.call("stop_driving_feedback")

	if car != null:
		var precipitation := _precipitation_levels()
		car.set_precipitation(precipitation.x, precipitation.y)
		# Телепортируем замороженную машину, как при холодном старте в _ready(),
		# и держим её статичной два физических шага до полной синхронизации Jolt.
		car.process_mode = Node.PROCESS_MODE_DISABLED
		car.freeze = true
		car.spawn_transform = spawn_xform
		if car.has_method("restart_at_spawn"):
			car.restart_at_spawn()
		else:
			car.reset_to_spawn()

	if _weather_particles != null and is_instance_valid(_weather_particles) and car != null:
		_weather_particles.global_position = _anchor_for(car.global_position, Vector3.ZERO)
		_weather_particles.restart()
		_weather_particles.emitting = true

	var cam_mode: int = car.camera_mode if car != null else 0
	if _screen_look != null:
		_screen_look.set_preview_speed(0.0, cam_mode)
	elif speed_fx_material != null and _speed_feel != null:
		speed_fx_material.set_shader_parameter("speed_intensity", 0.0)
		speed_fx_material.set_shader_parameter("camera_mode", cam_mode)

	if is_inside_tree() and get_tree() != null:
		for crowd in get_tree().get_nodes_in_group("rally_spectator_crowds"):
			if is_instance_valid(crowd) and crowd.has_method("reset_crowd"):
				crowd.call("reset_crowd")
		for person in get_tree().get_nodes_in_group("rally_spectators"):
			if is_instance_valid(person) and person.has_method("reset_person"):
				person.call("reset_person")

	_setup_ghost_session()
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if car != null and car.mouse_look_enabled else Input.MOUSE_MODE_VISIBLE
	if is_inside_tree():
		get_viewport().gui_release_focus()
	_hud_clock = 0.0
	_update_hud()
	if car != null:
		if is_inside_tree() and get_tree() != null and not Engine.is_editor_hint():
			await get_tree().physics_frame
			if not is_inside_tree() or not is_instance_valid(car):
				_restarting = false
				return
			await get_tree().physics_frame
			if not is_inside_tree() or not is_instance_valid(car):
				_restarting = false
				return
		car.freeze = false
		car.process_mode = Node.PROCESS_MODE_PAUSABLE
	_restarting = false


func _on_restart_pressed() -> void:
	if _marathon_transitioning or _restarting:
		return
	var game: Node = get_node_or_null("/root/RallyGame")
	if game != null:
		if stage_finished and game.has_method("marathon_active") and bool(game.call("marathon_active")):
			_marathon_transitioning = true
			if bool(game.call("marathon_has_next")):
				game.call("next_marathon_stage")
			else:
				game.call("goto_menu")
		else:
			game.call("restart_race")
	elif can_restart_in_place():
		restart_in_place()
	else:
		_reload_scene()


func _on_menu_pressed() -> void:
	if _marathon_transitioning:
		return
	var game: Node = get_node_or_null("/root/RallyGame")
	if game != null:
		game.call("goto_menu")
	else:
		get_tree().change_scene_to_file("res://scenes/title_screen.tscn")


func _on_quit_pressed() -> void:
	var game: Node = get_node_or_null("/root/RallyGame")
	if game != null:
		game.call("quit_game")
	else:
		get_tree().quit()


func _reload_scene() -> void:
	get_tree().paused = false
	get_tree().reload_current_scene()


## Озёра используют ту же локальную правку, что и земля/коллизия/редактор.
func _lake_blocks(x: float, z: float) -> bool:
	for patch in track.terrain_patches:
		if patch != null and patch.water:
			var r := Vector2(maxf(1.0, patch.radius.x), maxf(1.0, patch.radius.y))
			if (Vector2(x - patch.center.x, z - patch.center.z) / r).length() < 1.15:
				return true
	return false


func _build_lakes(clip: Rect2 = Rect2()) -> void:
	if generated == null:
		return
	for patch in track.terrain_patches:
		if patch == null or not patch.water:
			continue
		if clip.has_area() and not clip.intersects(Rect2(Vector2(patch.center.x, patch.center.z) - patch.radius, patch.radius * 2.0)):
			continue
		var surface := SurfaceTool.new()
		surface.begin(Mesh.PRIMITIVE_TRIANGLES)
		var center: Vector3 = patch.center - Vector3.UP * 0.05
		# Concentric rings, rather than one giant fan: skip triangles over a
		# raised bank or road, so subsequent terrain edits cannot flood them.
		for ring in range(8):
			for segment in range(96):
				var points: Array[Vector3] = []
				for corner in [Vector2(ring, segment), Vector2(ring + 1, segment), Vector2(ring + 1, segment + 1), Vector2(ring, segment + 1)]:
					var angle: float = corner.y * TAU / 96.0
					points.append(center + Vector3(cos(angle) * patch.radius.x, 0.0, sin(angle) * patch.radius.y) * corner.x / 8.0)
				for tri in [[0, 2, 1], [0, 3, 2]]:
					var visible_water := true
					for index in tri:
						var p: Vector3 = points[index]
						if height_at(p.x, p.z) > center.y + 0.1:
							visible_water = false
					if not visible_water:
						continue
					for index in tri:
						surface.set_normal(Vector3.UP)
						surface.set_uv(Vector2(points[index].x, points[index].z) / 9.0)
						surface.add_vertex(points[index])
		var lake := MeshInstance3D.new()
		lake.name = "Lake"
		lake.mesh = surface.commit()
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.045, 0.19, 0.22)
		mat.roughness = 0.22
		lake.material_override = mat
		generated.add_child(lake)


## Дальний лес принадлежит тайлу земли, не километражу дороги: можно
## свернуть в чащу и ехать между любыми ветками, не покидая наполненный мир.
func _spawn_world_forest(tile: Node3D, tile_size: float, stream_clock) -> void:
	var cfg := s_scenery()
	if not cfg.world_forest or tile.has_meta("world_forest"):
		return
	tile.set_meta("world_forest", true)
	var root := Node3D.new()
	root.name = "WorldForest"
	tile.add_child(root)
	root.position = -tile.position
	var kinds: Array[RallyProp] = []
	for id in ["fir_tree", "pine_tree", "birch_tree", "fern", "grass"]:
		var prop: RallyProp = s_props().by_id(id)
		if prop != null:
			kinds.append(prop)
	if kinds.size() < 3:
		return
	var buffer := SceneryBuffer.new()
	var trunks := PackedFloat32Array()
	var count: int = maxi(1, floori(tile_size / cfg.world_forest_spacing))
	var spacing: float = tile_size / float(count)
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(Vector3(tile.position.x, float(track.terrain_seed), tile.position.z))
	var deadline: int = Time.get_ticks_usec() + STREAM_SLICE_USEC
	for z in range(count):
		for x in range(count):
			if Time.get_ticks_usec() >= deadline:
				await stream_clock.tick
				if not is_instance_valid(root) or not root.is_inside_tree():
					return
				deadline = Time.get_ticks_usec() + STREAM_SLICE_USEC
			var px: float = tile.position.x + (float(x) + rng.randf_range(0.2, 0.8)) * spacing
			var pz: float = tile.position.z + (float(z) + rng.randf_range(0.2, 0.8)) * spacing
			if cfg.biome_zone_at(px, pz, 2) != 0 or rng.randf() > 0.88:
				continue
			if network.distance_to_road(px, pz) < cfg.world_forest_start or _lake_blocks(px, pz):
				continue
			if river_network != null and river_network.blocks(px, pz, 4.0):
				continue
			var ground: float = world_streamer.terrain_height(px, pz)
			var index: int = rng.randi_range(0, 2)
			var prop: RallyProp = kinds[index]
			var size: float = rng.randf_range(prop.size.x, prop.size.y)
			var yaw: float = rng.randf_range(0.0, TAU)
			var cell: int = _scenery_cell(px, pz, tile_size)
			buffer.push(index, px, ground + prop.y_offset * size, pz, yaw, size, size, size, cell, SCENERY_CELL_SPAN)
			if prop.has_collider():
				trunks.append_array(PackedFloat32Array([float(index), px, ground + prop.y_offset * size, pz, yaw, size, size]))
			for under in range(3, kinds.size()):
				buffer.push(under, px + 1.0, ground, pz + 1.0, yaw, 1.2, 1.2, 1.2, cell, SCENERY_CELL_SPAN)
	await _build_scenery_multimeshes(root, buffer, kinds, tile_size, 0.0, true, stream_clock)
	if is_instance_valid(root) and root.is_inside_tree():
		await _add_prop_colliders(root, trunks, kinds, tile_size, true, stream_clock)


func _bridge_distance(placement: RallyBridgePlacement) -> float:
	if placement.use_world_anchor:
		return network.along_road(placement.world_anchor.x, placement.world_anchor.z)
	return clampf(placement.distance, 0.0, network.total_length)


func set_editor_preview_focus(point: Vector3) -> void:
	_editor_preview_focus = point
	_editor_preview_has_focus = true
