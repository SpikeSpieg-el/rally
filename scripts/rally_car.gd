# Rally adaptation of Godot Easy Vehicle Physics (MIT).
# Base: https://github.com/L3w1s6/infinite-rally/tree/main/Addons/gevp
# See res://scripts/gevp/LICENSE for the original copyright and license.
class_name RallyCar
extends "res://scripts/gevp/vehicle.gd"

signal camera_mode_changed(new_mode: int)

enum CameraMode { CHASE_3RD, HOOD, COCKPIT_1ST }
enum DrivetrainMode { AWD, RWD, FWD }

# Геометрия импортированной модели (центр колеса, клиренс кузова) живёт в
# RallyCarFeelConfig — data/car/default_car_feel.tres — и правится в инспекторе.
const DEFAULT_FEEL_PATH := "res://data/car/default_car_feel.tres"
# Визуальные вмятины кузова: порог удара, форма и список машин — в ресурсе,
# чтобы править их в инспекторе, а не в коде.
const DEFAULT_DAMAGE_VISUAL_PATH := "res://data/car/default_damage_visual.tres"
# Эффекты удара (тряска камеры, искры, обломки, звук, вибрация) — тоже ресурсом.
const DEFAULT_IMPACT_FX_PATH := "res://data/car/default_impact_fx.tres"
# Выстрелы пламени из выхлопа (textures/fire.png) — тоже ресурсом.
const DEFAULT_EXHAUST_FLAME_PATH := "res://data/car/default_exhaust_flame.tres"
const CarSetupType = preload("res://scripts/data/rally_car_setup.gd")
const FeelConfigType = preload("res://scripts/data/rally_car_feel_config.gd")
const CarVisuals = preload("res://scripts/car_visual_customization.gd")
const WheelType = preload("res://scripts/gevp/wheel.gd")
const LayoutType = preload("res://scripts/ui/rally_screen_layout.gd")
const GameSettingsType = preload("res://scripts/ui/game_settings.gd")
const DustFx = preload("res://scripts/effects/rally_dust_fx.gd")
const Sway = preload("res://scripts/effects/rally_speed_sway.gd")

# Базовое сцепление. Множители конфигурации машины и трассы применяются поверх.
# Шины начинают создавать боковую силу раньше и сохраняют тягу на гравии.
# Итоговые значения дополнительно зависят от сетапа и покрытия трассы.
const BASE_STIFFNESS := {"Road": 5.0, "Dirt": 3.8, "Grass": 2.6}
const BASE_COF := {"Road": 1.50, "Dirt": 1.25, "Grass": 1.0}
const BASE_ROLLING := {"Road": 1.0, "Dirt": 1.20, "Grass": 1.5}
const BASE_LATERAL := {"Road": 0.0, "Dirt": 0.04, "Grass": 0.06}
const BASE_LONGITUDINAL := {"Road": 0.90, "Dirt": 0.85, "Grass": 0.75}
## Ключи таблиц трения GEVP ("Road"/"Dirt"/"Grass") — в имена видов покрытия,
## которые отдаёт RoadSurface.surface_kind() и ждут звук и эффекты.
const SURFACE_KIND_BY_TYPE := {"Road": "asphalt", "Dirt": "gravel", "Grass": "grass"}
## Ручник: доля сцепления задней оси в полном зажатии и скорости отклика, 1/с.
const HANDBRAKE_GRIP: float = 0.55
const HANDBRAKE_ENGAGE_RESPONSE: float = 16.0
const HANDBRAKE_RELEASE_RESPONSE: float = 7.0
## На какой скорости ещё можно включить задний ход из первой передачи.
const REVERSE_SHIFT_MAX_KMH: float = 15.0
## Базовое торможение двигателем: момент при закрытом дросселе, Н·м на каждую
## 1000 об/мин сверх холостых. Сетап задаёт множитель к нему (engine_brake_scale).
## 5.0 вместе с motor_drag даёт около 58 Н·м на 7000 об/мин — порядок величины
## настоящего мотора 2–2.5 л. Больше — сильнее замедление на сбросе газа, но
## задняя ось (RWD и AWD с упором назад) заметнее доворачивает машину в повороте.
const BASE_MOTOR_BRAKE: float = 5.0
## Опорное ускорение для перегрузок: замена «g» без магических чисел.
const FEEL_GRAVITY: float = 9.81

@export_group("Внешнее управление")
## ИИ управляет педалями/рулём; физика и повреждения остаются обычными.
## Клавиатура, камера и отдача геймпада принадлежат только игроку.
@export var external_control: bool = false

@export_group("Кинематограф / запись")
## Для отдельной сцены меню: входные действия берутся у указанного узла,
## физика подвески и двигателя остаётся той же, что в настоящем заезде.
@export var cinematic_mode: bool = false
@export var cinematic_input_path: NodePath

@export_group("Инспектор: ощущение машины")
## Сглаживание, камера, геометрия модели. Пусто — res://data/car/default_car_feel.tres.
@export var feel: FeelConfigType = null
## Профиль эффектов (пыль, грязь, брызги). Пусто — res://data/stage/default_fx_profile.tres.
@export var fx: RallyFxProfile = null
## Визуальные вмятины кузова и следы на краске: порог удара, глубина, радиус,
## сгущение сетки, царапины. Пусто — res://data/car/default_damage_visual.tres.
## На здоровье, урон и физику эти поля не влияют.
@export var damage_visual_config: RallyDamageVisualConfig = null
## Эффекты удара: тряска и рывок камеры, искры, обломки, звук, вибрация.
## Пусто — res://data/car/default_impact_fx.tres.
@export var impact_fx_config: RallyImpactFxConfig = null
## Выстрелы пламени из выхлопа турбомотора: когда стреляет, длина, цвет,
## вспышка, где трубы. Пусто — res://data/car/default_exhaust_flame.tres.
@export var exhaust_flame_config: RallyExhaustFlameConfig = null
## Пятна крови на кузове. Пусто — res://scenes/effects/blood_stains.tscn.
@export var blood_stains_scene: PackedScene

@export_group("Визуальная модель")
## Корень внешней модели; кузовные меши отмечаются группой rally_body_fx.
@export var body_model_path: NodePath
## Для моделей, геометрия которых откалибрована под старую формулу высоты.
@export var align_model_to_wheels: bool = false
## Текстуры ливрей именно этой машины, по порядку пунктов в гараже.
## Пустой список сохраняет исходный материал модели.
@export var livery_textures: Array[Texture2D] = []
## Названия в том же порядке; если имени нет, используется имя файла.
@export var livery_names: Array[String] = []
## Устаревшее поле: теперь выбор определяется списком livery_textures.
@export var use_livery_presets: bool = false

@export_group("Конфигурация машины")
## Если назначено здесь — используется эта конфигурация (удобно при F6 на сцене машины).
@export var setup_override: CarSetupType = null
## Радиус импортированной 3D-модели колеса. Визуал масштабируется под физический радиус.
@export_range(0.10, 1.0, 0.001) var wheel_visual_radius: float = 0.438

@export_group("Rally Drivetrain")
@export_enum("AWD 38:62", "RWD 0:100", "FWD 100:0") var drivetrain_mode: int = DrivetrainMode.AWD
@export_range(0.0, 1.0, 0.01) var awd_front_torque: float = 0.38

@export_group("Управление на скорости")
## На скорости ограничиваем угол передних колёс, а не приклеиваем машину к дороге.
@export_range(0.1, 1.0, 0.01) var high_speed_steering_scale: float = 0.48
@export_range(0.0, 150.0, 1.0, "suffix:km/h") var steering_limit_start_kmh: float = 30.0
@export_range(20.0, 250.0, 1.0, "suffix:km/h") var steering_limit_full_kmh: float = 120.0

@export_group("Камера: общий обзор")
## Начальный вид; во время заезда переключается клавишей C.
@export_enum("Сзади", "Капот", "Кабина") var initial_camera_mode: int = CameraMode.CHASE_3RD
@export_range(45.0, 110.0, 1.0, "suffix:°") var hood_fov: float = 74.0
@export_range(45.0, 110.0, 1.0, "suffix:°") var cockpit_fov: float = 76.0
## Дополнительный угол обзора на скорости для вида от капота, 0 — постоянный FOV.
@export_range(0.0, 20.0, 0.5, "suffix:°") var inside_speed_fov_bonus: float = 5.0
## Отдельная прибавка FOV на скорости для кабины: заметнее капота, но без тряски.
@export_range(0.0, 20.0, 0.5, "suffix:°") var cockpit_speed_fov_bonus: float = 10.0
## Смещение взгляда от ускорений: 0 — строго по маркеру CamCockpit.
@export_range(0.0, 1.0, 0.05) var cockpit_motion_strength: float = 0.35
@export_range(0.0, 10.0, 0.5, "suffix:°") var cockpit_roll_degrees: float = 2.0
## Сила живой камеры сзади: занос в повороте и «дыхание» на скорости.
## 0 — спокойная камера. Тряски здесь нет намеренно.
@export_range(0.0, 1.0, 0.05) var chase_motion_strength: float = 0.55

@export_group("Action Camera")
## Если включено — позиция и ракурс камеры берутся напрямую из узла CamChase на сцене!
@export var use_cam_chase_from_scene: bool = true
@export var chase_distance: float = 5.8
@export var chase_height: float = 1.55
@export var chase_target_height: float = 0.0
@export var chase_lookahead: float = 2.2
@export_range(0.0, 1.0, 0.01) var chase_velocity_follow: float = 0.15
@export var chase_yaw_response: float = 8.0
## Боковое смещение камеры при повороте руля (0.0 = отключено, чтобы не было рывков).
@export var chase_corner_offset: float = 0.0
@export var chase_collision_radius: float = 0.28
@export_range(45.0, 110.0, 1.0, "suffix:°") var chase_min_fov: float = 72.0
@export_range(45.0, 120.0, 1.0, "suffix:°") var chase_max_fov: float = 88.0

@export_group("Портрет (телефон)")
## Камера в портрете смотрит вдоль узкой стороны: по горизонтали видно
## меньше, чем в альбоме, и машина с трассой не помещаются в кадр.
## Эти надбавки возвращают обзор, не трогая физику и не включая «рыбий глаз»
## на ПК: множители 1.0 вне портрета.
@export_range(0.0, 30.0, 1.0, "suffix:°") var portrait_fov_bonus: float = 12.0
## Камера сзади ближе и ниже: в узком кадре далёкая машина — точка на экране.
@export_range(0.4, 1.0, 0.01) var portrait_chase_distance_scale: float = 0.86
@export_range(0.4, 1.0, 0.01) var portrait_chase_height_scale: float = 0.92

@export_group("Mouse Look")
@export var mouse_look_enabled: bool = true
@export_range(0.0005, 0.01, 0.0005) var mouse_sensitivity: float = 0.0025
@export var mouse_auto_return_delay: float = 1.5
# Скорости возврата взгляда здесь нет намеренно: она одна на весь «свободный
# обзор» и живёт в RallyCarFeelConfig.mouse_return_speed — см. f().
@export var chase_min_pitch_deg: float = -5.0
@export var chase_max_pitch_deg: float = 45.0
@export var inside_max_yaw_deg: float = 110.0
@export var inside_min_pitch_deg: float = -35.0
@export var inside_max_pitch_deg: float = 35.0

@export_group("Контроллер")
## Скорость обзора правым стиком, градусов в секунду.
@export_range(30.0, 360.0, 5.0, "suffix:°/с") var gamepad_look_speed: float = 160.0
@export var gamepad_look_enabled: bool = true
@export var gamepad_rumble_enabled: bool = true
@export_range(0.0, 1.0, 0.05) var gamepad_rumble_on_shift: float = 0.30
@export_range(0.0, 1.0, 0.05) var gamepad_rumble_on_reset: float = 0.55


@onready var gravel_particles: GPUParticles3D = $GravelParticles
@onready var active_camera: Camera3D = $Cameras/ActiveCamera
@onready var cam_chase: Marker3D = $Cameras/CamChase
@onready var cam_hood: Marker3D = $Cameras/CamHood
@onready var cam_cockpit: Marker3D = $Cameras/CamCockpit
@onready var wipers: Node3D = _resolve_wipers()

var spawn_transform: Transform3D = Transform3D.IDENTITY
var camera_mode: int = CameraMode.CHASE_3RD:
	set(value):
		var clamped := clampi(value, CameraMode.CHASE_3RD, CameraMode.COCKPIT_1ST)
		if camera_mode == clamped:
			return
		camera_mode = clamped
		_sync_interior_visibility()
		camera_mode_changed.emit(camera_mode)
var current_rpm: float = 900.0
var speed_mps: float = 0.0
var speed_kmh: float = 0.0
var driving_feedback_active: bool = true
var steer_input: float = 0.0
var manual_mode: bool = false
var transmission_mode: int = CarSetupType.Transmission.AUTOMATIC
var shift_notice: String = ""
var shift_notice_time: float = 0.0
var g_force_offset: Vector3 = Vector3.ZERO
var camera_yaw: float = 0.0
var camera_position: Vector3 = Vector3.ZERO
var camera_initialized: bool = false
## Выключатель «живой» камеры для меню паузы. 0 — камера строго по маркеру.
## Грубой тряски нет: медленный занос, крен, мягкая инерция и микро-вибрация
## кузова (доли процента из `VisualEffects/Speed`).
var camera_feel_strength: float = 1.0
## Медленная фаза «дыхания» камеры на скорости; не тряска, а плавная волна.
var _feel_time: float = 0.0
## Ускорение кузова в его собственной системе, сглаженное, м/с².
var _feel_local_accel: Vector3 = Vector3.ZERO
## Насколько машина поворачивает, °/с; плюс — влево.
var _feel_yaw_rate_deg: float = 0.0
## Сглаженный занос камеры в повороте, радианы.
var _feel_lean: float = 0.0
## Сглаженный крен кузова в кадре, радианы.
var _feel_roll: float = 0.0
## Сглаженный сдвиг дистанции камеры от продольной перегрузки, м.
var _feel_pull: float = 0.0
## Сглаженные перегрузки и упреждения заноса по осям кузова.
var _feel_previous_basis: Basis = Basis.IDENTITY
var _feel_previous_velocity: Vector3 = Vector3.ZERO
## Текущая шероховатость покрытия под колёсами (для геймпада и звука).
var _surface_roughness_value: float = 0.0
## Сглаженный множитель сцепления задней оси под ручником (1 — без ручника).
## Сглаживается он, а не `current_cof` колеса: см. `_update_handbrake_grip()`.
var _handbrake_grip_scale: float = 1.0
## Поток частиц на обочине: живёт в машине, пока включён в конфиге.
var speed_motes: GPUParticles3D = null

var _body_model: Node3D = null
var _body_mesh: MeshInstance3D = null
var _taillight_l: SpotLight3D = null
var _taillight_r: SpotLight3D = null
var _taillight_glow: OmniLight3D = null
var _taillight_lens_materials: Array[StandardMaterial3D] = []
var _center_brake_light: MeshInstance3D = null
var _center_brake_mat: StandardMaterial3D = null
var _brake_light_level: float = 0.0

# Переменные для сохранения точного ракурса CamChase со сцены
var _scene_chase_local_pos: Vector3 = Vector3(0.0, 1.55, -5.8)
var _scene_chase_look_dir_local: Vector3 = Vector3(0.0, -0.12, 1.0).normalized()
var _scene_pivot_height: float = 0.0
var _smoothed_cam_dist: float = 5.8
var _smoothed_slope_y: float = 0.0

# Переменные для обзора мышью
var mouse_yaw: float = 0.0
var mouse_pitch: float = 0.0
var smoothed_mouse_yaw: float = 0.0
var smoothed_mouse_pitch: float = 0.0
var mouse_idle_timer: float = 10.0

## Какая машина собрана в этой сцене: id из data/vehicles/*.tres. Нужна звуку
## и отладке — сцена машины одна, а кузовов и моторов несколько.
var vehicle_id: String = "mitsubishi"
var active_setup: CarSetupType = null
var track_grip_scale: float = 1.0
var track_rolling_scale: float = 1.0
var track_offroad_grip: float = 0.6

## Необязательный «провайдер» точки сброса: сцена заезда подставляет сюда
## поиск ближайшей точки трассы, чтобы R возвращал машину на дорогу,
## а не на старт.
var tire_marks: Node = null
const SurfaceEffectsType = preload("res://scripts/surface_effects.gd")
const BloodFxType = preload("res://scripts/effects/rally_blood_fx.gd")
var surface_effects: SurfaceEffectsType = null
var blood_fx: BloodFxType = null
## Визуальные вмятины и следы на кузове. Ставится любой машине, у которой есть
## меши в группе rally_body_fx (список vehicle_ids настройки пуст — все машины);
## в витрине и у исключённых машин остаётся null.
var damage_visual: CarDamageVisual = null
## Эффекты удара (камера, частицы, звук, вибрация). null — выключены.
var impact_fx: CarImpactFx = null
## Выстрелы пламени из выхлопа. null — в витрине или у исключённых машин.
var exhaust_flames: ExhaustFlameFx = null
var _damage_prev_velocity := Vector3.ZERO
var _damage_cooldown := 0.0
var precipitation_rain: float = 0.0
var precipitation_snow: float = 0.0
var reset_provider: Callable = Callable()
## Поставщик педалей/руля для external_control; null никогда не читает Input.
var input_provider: Node = null
## Cosmetic LOD only. Wheels, drivetrain and collision solver never use this flag.
var external_detail: bool = true
var _external_fx_clock: float = 0.0

## Нижняя граница падения в мировых координатах. Сцена заезда может
## переопределить её через провайдер ниже: на сгенерированной трассе дорога
## уходит на десятки метров ниже нуля, и жёсткий порог −20 м бесконечно
## сбрасывал машину на одном месте.
var fall_limit_y: float = -20.0
## Необязательный провайдер нижней границы: считается от земли ПОД машиной,
## а не от абсолютного нуля мира.
var fall_limit_provider: Callable = Callable()
## Корень салона для low-power вида (см. `_sync_interior_visibility`).
var _interior_root: Node3D = null


## Called BEFORE add_child: remote interiors must not execute _ready or create
## dashboard/radio/charm nodes. Never remove the chassis, wheels or collision shapes.
func prepare_external_visuals() -> void:
	if not external_control:
		return
	for node_name in ["RallyCockpit", "WindshieldWipers", "Wipers"]:
		for node in find_children(node_name, "Node3D", true, false):
			if not is_instance_valid(node):
				continue
			node.get_parent().remove_child(node)
			node.free()
	# Keep real dents, but not tens of thousands of subdivided cosmetic vertices
	# and layered dirt/scratch shaders for every opponent.
	damage_visual_config = damage_config().duplicate() as RallyDamageVisualConfig
	damage_visual_config.subdivide_enabled = false
	damage_visual_config.marks_enabled = false
	damage_visual_config.follow_attached_parts = false
	impact_fx_config = impact_config().duplicate() as RallyImpactFxConfig
	impact_fx_config.shake_enabled = false
	impact_fx_config.rumble_enabled = false
	impact_fx_config.hitstop_enabled = false
	impact_fx_config.sparks_amount = mini(impact_fx_config.sparks_amount, 20)
	impact_fx_config.debris_amount = mini(impact_fx_config.debris_amount, 6)
	impact_fx_config.glass_amount = mini(impact_fx_config.glass_amount, 6)
	impact_fx_config.dust_amount = mini(impact_fx_config.dust_amount, 4)
	impact_fx_config.scrape_sparks_per_sec = minf(impact_fx_config.scrape_sparks_per_sec, 30.0)
	for node in find_children("*", "Light3D", true, false):
		var light := node as Light3D
		light.shadow_enabled = false
		if light is SpotLight3D or light is OmniLight3D:
			light.set("distance_fade_enabled", true)
			light.set("distance_fade_begin", 45.0)
			light.set("distance_fade_length", 20.0)
	for node in find_children("*", "GeometryInstance3D", true, false):
		(node as GeometryInstance3D).visibility_range_end = 260.0


func set_external_detail(value: bool) -> void:
	if external_detail == value:
		return
	external_detail = value
	if not value and is_instance_valid(gravel_particles):
		gravel_particles.emitting = false
		gravel_particles.amount_ratio = 0.0
	if is_instance_valid(tire_marks):
		tire_marks.set_process(value)
		tire_marks.call("break_trails")


func _enter_tree() -> void:
	if external_control:
		for node in find_children("*", "Camera3D", true, false):
			(node as Camera3D).current = false


func _ready() -> void:
	add_to_group("rally_car")
	# Машина — игровая сцена: кузов, колёса и физика уже в ней.
	var game: Node = get_node_or_null("/root/RallyGame")
	if not cinematic_mode and not external_control and game != null and game.has_method("get_race_vehicle_id"):
		vehicle_id = String(game.call("get_race_vehicle_id"))
	if spawn_transform == Transform3D.IDENTITY:
		spawn_transform = global_transform

	_load_feel()
	_configure_gevp()
	_resolve_setup()
	if active_setup != null:
		apply_setup(active_setup)
	else:
		_adjust_wheel_mounts()

	super._ready()
	_apply_drivetrain()
	_refresh_grip_tuning()
	motor_rpm = idle_rpm
	motor_is_redline = false
	current_rpm = idle_rpm
	current_gear = 0 if manual_clutch_control else 1
	requested_gear = current_gear
	_setup_gravel_particles()
	_apply_visual_setup()
	# После покраски: компонент запоминает материалы поверхностей кузова такими,
	# какими их оставила ливрея, и не мешает смене краски позже.
	_install_damage_visual()
	_install_exhaust_flames()
	_setup_brake_lights()
	if not external_control:
		surface_effects = SurfaceEffectsType.new()
		surface_effects.fx = fx_config()
		surface_effects.name = "SurfaceEffects"
		add_child(surface_effects)
		surface_effects.install(self)
		blood_fx = _make_blood_fx()
		if blood_fx != null:
			blood_fx.name = "BloodFx"
			add_child(blood_fx)
			blood_fx.install(self)
		if wipers != null and wipers.has_method("setup"):
			wipers.setup(self)

		_setup_speed_motes()
	_reset_camera_feel()
	_cache_interior_nodes()
	_sync_interior_visibility()
	_trim_low_power_lights()

	# Считываем положение и угол наклона узла CamChase со сцены
	_capture_scene_camera_setup()

	camera_mode = clampi(initial_camera_mode, CameraMode.CHASE_3RD, CameraMode.COCKPIT_1ST)
	if active_camera != null:
		active_camera.top_level = (camera_mode == CameraMode.CHASE_3RD)
		if not cinematic_mode and not external_control:
			active_camera.make_current()
		_reset_action_camera()
		_apply_initial_camera_fov()
		if camera_mode != CameraMode.CHASE_3RD:
			_update_cameras(0.0)

	if mouse_look_enabled and not cinematic_mode and not external_control:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


## Запоминает, где стоит CamChase (и куда он смотрит) в редакторе Godot
func _capture_scene_camera_setup() -> void:
	var model: Node3D = _find_body_model()
	if model != null:
		if align_model_to_wheels:
			# Откалиброванная под Evo формула — поведение не меняем.
			_scene_pivot_height = model.position.y + f().model_wheel_center_y + f().camera_pivot_clearance
		else:
			# Чужие модели (Subaru и т.д.) масштабируются и свёрстаны иначе:
			# берём реальную середину кузова в координатах машины.
			_scene_pivot_height = _model_aabb_center_y(model)
	else:
		_scene_pivot_height = chase_target_height

	if not use_cam_chase_from_scene or cam_chase == null:
		_scene_chase_local_pos = Vector3(0.0, chase_height, -chase_distance)
		var fallback_target := Vector3(0.0, _scene_pivot_height + 0.15, chase_lookahead)
		_scene_chase_look_dir_local = (fallback_target - _scene_chase_local_pos).normalized()
		return

	_scene_chase_local_pos = to_local(cam_chase.global_position)

	var inv_car_basis: Basis = global_transform.basis.orthonormalized().inverse()
	var chase_fwd_local: Vector3 = (inv_car_basis * (-cam_chase.global_transform.basis.z)).normalized()
	var active_fwd_local: Vector3 = Vector3.ZERO
	if active_camera != null:
		active_fwd_local = (inv_car_basis * (-active_camera.global_transform.basis.z)).normalized()

	if chase_fwd_local.z > 0.2:
		_scene_chase_look_dir_local = chase_fwd_local
	elif active_fwd_local.z > 0.2:
		_scene_chase_look_dir_local = active_fwd_local
	else:
		var target_ahead_local := Vector3(0.0, _scene_pivot_height + 0.15, chase_lookahead)
		_scene_chase_look_dir_local = (target_ahead_local - _scene_chase_local_pos).normalized()


## Корень модели выбирается в сцене, а не по имени или размерам меша.
func _find_body_model() -> Node3D:
	return get_node_or_null(body_model_path) as Node3D if not body_model_path.is_empty() else null


## Середина визуального кузова по высоте в координатах машины: объединяет AABB
## всех мешей модели с их трансформами. Используется как высота точки орбиты
## chase-камеры для моделей, отличных от Evo.
func _model_aabb_center_y(model: Node3D) -> float:
	var car_inv: Transform3D = global_transform.affine_inverse()
	var min_y: float = INF
	var max_y: float = -INF
	for mesh_holder in model.find_children("*", "MeshInstance3D", true, false):
		var mesh_inst := mesh_holder as MeshInstance3D
		if mesh_inst.mesh == null:
			continue
		var local_aabb: AABB = car_inv * (mesh_inst.global_transform * mesh_inst.mesh.get_aabb())
		min_y = minf(min_y, local_aabb.position.y)
		max_y = maxf(max_y, local_aabb.position.y + local_aabb.size.y)
	if max_y <= min_y:
		return f().model_wheel_center_y + f().camera_pivot_clearance
	return (min_y + max_y) * 0.5


## Поставить компоненты повреждений: вмятины со следами на кузове и эффекты
## удара. Работает на любой машине: вмятинам нужен только меш кузова в группе
## rally_body_fx. Список машин и выключатели — в ресурсах настройки
## (пустой vehicle_ids — все машины). В кинематографической витрине кузов не бьётся.
func _install_damage_visual() -> void:
	if damage_visual != null or impact_fx != null or cinematic_mode:
		return
	var tuning := damage_config()
	var fx_tuning := impact_config()
	var wants_dents: bool = tuning.enabled and tuning.applies_to(vehicle_id)
	var wants_fx: bool = fx_tuning.applies_to(vehicle_id)
	if not wants_dents and not wants_fx:
		return
	var model: Node3D = _find_body_model()
	if wants_dents and model != null:
		damage_visual = CarDamageVisual.new()
		damage_visual.name = "DamageVisual"
		add_child(damage_visual)
		damage_visual.setup(model, self, tuning)
		if damage_visual.panel_count() == 0:
			# Кузовных панелей с группой rally_body_fx нет: мять нечего.
			damage_visual.queue_free()
			damage_visual = null
	if wants_fx:
		impact_fx = CarImpactFx.new()
		impact_fx.name = "ImpactFx"
		add_child(impact_fx)
		impact_fx.setup(self, fx_tuning, _rumble)
	if damage_visual == null and impact_fx == null:
		# Возвращаем всё как было: у машины без повреждений физика прежняя.
		contact_monitor = false
		max_contacts_reported = 0
		return
	# Физика не отдаёт контакты, пока их запись не включена. На поведение машины
	# это не влияет — solver и так считает столкновения, — но даёт точку удара.
	contact_monitor = true
	max_contacts_reported = tuning.max_contacts
	_damage_prev_velocity = linear_velocity


## Подменить настройки вмятин и эффектов удара — так сцена этапа задаёт их
## для всей гонки (группа «Удары и разрушения (гонка)» у корня этапа).
## null — оставить настройку машины. Компоненты переставляются заново.
func apply_impact_settings(fx_settings: RallyImpactFxConfig, damage_settings: RallyDamageVisualConfig) -> void:
	var fx_same: bool = fx_settings == null or fx_settings == impact_fx_config
	var dents_same: bool = damage_settings == null or damage_settings == damage_visual_config
	if fx_same and dents_same:
		return
	if fx_settings != null:
		impact_fx_config = fx_settings
	if damage_settings != null:
		damage_visual_config = damage_settings
	if not is_inside_tree():
		# Компоненты поставит _ready() уже с новыми настройками.
		return
	if damage_visual != null:
		damage_visual.clear_damage()
		remove_child(damage_visual)
		damage_visual.queue_free()
		damage_visual = null
	if impact_fx != null:
		impact_fx.clear()
		remove_child(impact_fx)
		impact_fx.queue_free()
		impact_fx = null
	_install_damage_visual()


## Шаг физики. Сигнатура без типа возврата — ровно как у предка (Vehicle),
## иначе GDScript не примет переопределение.
func _integrate_forces(state : PhysicsDirectBodyState3D):
	super._integrate_forces(state)
	if damage_visual != null or impact_fx != null:
		_update_damage_visual(state)


## Найти настоящий удар — не грунт под колёсами — и помять кузов в точке
## контакта, показать эффекты удара или царапать краску при скольжении вдоль
## препятствия. Сила удара — потеря скорости кузова за кадр (или импульс
## контакта, если он больше). Здесь только картинка и звук: состояние машины
## не меняется.
func _update_damage_visual(state: PhysicsDirectBodyState3D) -> void:
	var tuning := damage_config()
	var fx_tuning := impact_config()
	var step: float = state.step
	var velocity: Vector3 = state.linear_velocity
	var lost: Vector3 = _damage_prev_velocity - velocity
	_damage_prev_velocity = velocity
	_damage_cooldown = maxf(0.0, _damage_cooldown - step)
	var contacts: int = state.get_contact_count()
	if contacts == 0:
		return
	var car_xform: Transform3D = state.transform
	var to_car: Transform3D = car_xform.affine_inverse()
	var lost_len: float = lost.length()
	var lost_dir: Vector3 = lost / lost_len if lost_len > 0.0001 else Vector3.ZERO
	var roof_y := INF
	if damage_visual != null and tuning.roof_contact_height < 1.0:
		var bounds: AABB = damage_visual.body_bounds()
		roof_y = bounds.position.y + bounds.size.y * tuning.roof_contact_height
	var inv_mass: float = state.inverse_mass
	# Берём контакт, чья нормаль сильнее всего совпадает с направлением потери
	# скорости (с поправкой на импульс): это и есть виновник удара. Грунт под
	# днищем отсекаем по вертикальной составляющей нормали — приземления и
	# кочки кузов не мнут, — но контакт выше линии крыши (машина на крыше или
	# на боку) мнёт кузов при любой нормали.
	var best := -1
	var best_weight := 0.0
	var best_into := Vector3.ZERO
	var best_impulse_dv := 0.0
	for i in range(contacts):
		var normal: Vector3 = state.get_contact_local_normal(i)
		var contact_world: Vector3 = state.get_contact_local_position(i)
		var high: bool = (to_car * contact_world).y > roof_y
		if absf(normal.y) > tuning.ground_normal_y and not high:
			continue
		# Нормаль разворачиваем внутрь кузова: от точки контакта к центру машины.
		var into: Vector3 = normal
		if into.dot(car_xform.origin - contact_world) < 0.0:
			into = -into
		var impulse_dv := 0.0
		if tuning.use_contact_impulse:
			impulse_dv = state.get_contact_impulse(i).length() * inv_mass
		var alignment: float = maxf(into.dot(-lost_dir), 0.0) if lost_len > 0.0001 else 0.0
		var weight: float = alignment * lost_len + impulse_dv + 0.001
		if weight > best_weight:
			best_weight = weight
			best = i
			best_into = into
			best_impulse_dv = impulse_dv
	if best < 0:
		return
	var point_world: Vector3 = state.get_contact_local_position(best)
	var dv: float = maxf(lost_len * maxf(best_into.dot(-lost_dir), 0.35), best_impulse_dv)
	# Friction is relative motion at the contact, not road speed. Two cars
	# rubbing doors at 100 km/h must not sound like grinding a wall at 100.
	var contact_velocity: Vector3 = (state.get_contact_local_velocity_at_position(best)
		- state.get_contact_collider_velocity_at_position(best))
	var tangent: Vector3 = contact_velocity - best_into * contact_velocity.dot(best_into)
	var slide_speed: float = tangent.length()
	var hit := false
	if impact_fx != null and dv >= fx_tuning.min_dv_mps:
		hit = impact_fx.impact(point_world, best_into, dv, velocity)
	if damage_visual != null and _damage_cooldown <= 0.0 and dv >= tuning.min_dv_mps:
		_damage_cooldown = tuning.cooldown_sec
		hit = true
		# Металл мнётся внутрь кузова по нормали контакта, с поправкой на то,
		# куда ушла скорость: удар в угол сминает его наискось.
		var push_world: Vector3 = best_into
		if lost_len > 0.0001:
			push_world = (best_into * 0.65 + (-lost_dir) * 0.35).normalized()
		damage_visual.apply_impact(to_car * point_world, to_car.basis * push_world, dv,
			to_car.basis * tangent)
	if hit:
		return
	# Скольжение вдоль забора: царапина тянется по кузову, искры и скрежет.
	if damage_visual != null and slide_speed >= tuning.scrape_min_speed_mps:
		var intensity: float = clampf(slide_speed / (tuning.scrape_min_speed_mps * 4.0), 0.0, 1.0)
		damage_visual.add_scrape(to_car * point_world, to_car.basis * best_into,
			to_car.basis * tangent, intensity, step)
	if impact_fx != null:
		impact_fx.scrape(point_world, best_into, slide_speed, contact_velocity)


func _unhandled_input(event: InputEvent) -> void:
	if cinematic_mode or external_control:
		return
	if not mouse_look_enabled:
		return
	# Godot превращает касание в мышиное событие (device = DEVICE_ID_EMULATION).
	# Без этой проверки палец на кнопке захватывал курсор и крутил камеру.
	if event.device == InputEvent.DEVICE_ID_EMULATION:
		return

	if event is InputEventKey and event.is_action_pressed("ui_cancel") and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		return

	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		elif event.button_index == MOUSE_BUTTON_MIDDLE:
			recenter_look()

	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		mouse_yaw -= event.relative.x * mouse_sensitivity
		mouse_idle_timer = 0.0

		if camera_mode == CameraMode.CHASE_3RD:
			mouse_pitch += event.relative.y * mouse_sensitivity
			mouse_yaw = wrapf(mouse_yaw, -PI, PI)
			mouse_pitch = clampf(mouse_pitch, deg_to_rad(chase_min_pitch_deg), deg_to_rad(chase_max_pitch_deg))
		else:
			mouse_pitch -= event.relative.y * mouse_sensitivity
			var max_yaw: float = deg_to_rad(inside_max_yaw_deg)
			mouse_yaw = clampf(mouse_yaw, -max_yaw, max_yaw)
			mouse_pitch = clampf(mouse_pitch, deg_to_rad(inside_min_pitch_deg), deg_to_rad(inside_max_pitch_deg))


## Подставить настройки ощущения (из сцены или из файла по умолчанию).
func _load_feel() -> void:
	if feel != null:
		return
	if ResourceLoader.exists(DEFAULT_FEEL_PATH):
		feel = ResourceLoader.load(DEFAULT_FEEL_PATH) as FeelConfigType
	if feel == null:
		feel = FeelConfigType.new()


## Настройки ощущения (никогда null).
func f() -> FeelConfigType:
	if feel == null:
		_load_feel()
	return feel


## Пересобрать готовые эффекты под текущий профиль: облако пыли за кормой и
## всё, что делает SurfaceEffects. Нужно, когда профиль подставляет сцена —
## к этому моменту частицы уже собраны под дефолт самой машины.
func refresh_fx_profile() -> void:
	_setup_gravel_particles()
	if surface_effects != null:
		surface_effects.fx = fx_config()
		surface_effects.refresh_profile()


## Профиль эффектов (никогда null).
func fx_config() -> RallyFxProfile:
	if fx == null:
		if ResourceLoader.exists("res://data/stage/default_fx_profile.tres"):
			fx = ResourceLoader.load("res://data/stage/default_fx_profile.tres") as RallyFxProfile
		if fx == null:
			fx = RallyFxProfile.new()
	return fx


## Настройка эффектов удара (никогда null): поле сцены, иначе ресурс по
## умолчанию из data/car/.
func exhaust_flame_settings() -> RallyExhaustFlameConfig:
	if exhaust_flame_config == null:
		if ResourceLoader.exists(DEFAULT_EXHAUST_FLAME_PATH):
			exhaust_flame_config = ResourceLoader.load(DEFAULT_EXHAUST_FLAME_PATH) as RallyExhaustFlameConfig
		if exhaust_flame_config == null:
			exhaust_flame_config = RallyExhaustFlameConfig.new()
	return exhaust_flame_config


## Ставит выстрелы пламени из выхлопа. Турбина проверяется на каждом выстреле
## (пресет мотора меняется в меню), поэтому узел ставится всем подходящим машинам.
## Пламя — только картинка: на физику, мощность и звук не влияет.
func _install_exhaust_flames() -> void:
	if exhaust_flames != null:
		exhaust_flames.clear()
		remove_child(exhaust_flames)
		exhaust_flames.queue_free()
		exhaust_flames = null
	var settings := exhaust_flame_settings()
	if cinematic_mode or external_control or not settings.enabled:
		return
	if not settings.vehicle_ids.is_empty() and not settings.vehicle_ids.has(vehicle_id):
		return
	exhaust_flames = ExhaustFlameFx.new()
	exhaust_flames.name = "ExhaustFlames"
	add_child(exhaust_flames)
	exhaust_flames.setup(self, settings, get_node_or_null("EngineAudio"))


## Подменить настройку пламени из выхлопа (null — оставить как есть).
func apply_exhaust_flame_settings(settings: RallyExhaustFlameConfig) -> void:
	if settings == null or settings == exhaust_flame_config:
		return
	exhaust_flame_config = settings
	if is_inside_tree():
		_install_exhaust_flames()


func impact_config() -> RallyImpactFxConfig:
	if impact_fx_config == null:
		if ResourceLoader.exists(DEFAULT_IMPACT_FX_PATH):
			impact_fx_config = ResourceLoader.load(DEFAULT_IMPACT_FX_PATH) as RallyImpactFxConfig
		if impact_fx_config == null:
			impact_fx_config = RallyImpactFxConfig.new()
	return impact_fx_config


## Настройка визуальных вмятин (никогда null): поле сцены, иначе ресурс по
## умолчанию из data/car/. Правится в инспекторе, на урон и физику не влияет.
func damage_config() -> RallyDamageVisualConfig:
	if damage_visual_config == null:
		if ResourceLoader.exists(DEFAULT_DAMAGE_VISUAL_PATH):
			damage_visual_config = ResourceLoader.load(DEFAULT_DAMAGE_VISUAL_PATH) as RallyDamageVisualConfig
		if damage_visual_config == null:
			damage_visual_config = RallyDamageVisualConfig.new()
	return damage_visual_config


func _make_blood_fx() -> BloodFxType:
	var packed: PackedScene = blood_stains_scene
	if packed == null and ResourceLoader.exists("res://scenes/effects/blood_stains.tscn"):
		packed = load("res://scenes/effects/blood_stains.tscn") as PackedScene
	if packed != null:
		var node := packed.instantiate()
		if node is BloodFxType:
			return node as BloodFxType
	return BloodFxType.new()


func _configure_gevp() -> void:
	front_left_wheel = $Wheel_FL
	front_right_wheel = $Wheel_FR
	rear_left_wheel = $Wheel_RL
	rear_right_wheel = $Wheel_RR

	steering_speed = 6.0
	countersteer_speed = 9.0
	steering_speed_decay = 0.24
	steering_slip_assist = 0.38
	countersteer_assist = 0.25
	steering_exponent = 1.20
	max_steering_angle = deg_to_rad(35.0)
	front_steering_ratio = 1.0
	rear_steering_ratio = 0.0

	throttle_speed = 7.0
	braking_speed = 14.0
	front_brake_bias = 0.66
	# Задний ход включается только водителем (shift_down), а не удержанием тормоза.
	automatic_reverse_on_brake = false
	# TCS ограничивает пробуксовку плавно, не выключая тягу целиком.
	traction_control_max_slip = 0.65

	# Стабилизацию выключаем здесь, на старте заезда; дальше её владелец —
	# настройка машины, и reset_to_spawn() её не перезаписывает.
	enable_stability = false
	stability_yaw_engage_angle = 0.10
	stability_yaw_strength = 0.0
	stability_yaw_ground_multiplier = 1.0
	stability_upright_spring = 0.0
	stability_upright_damping = 0.0

	max_torque = 470.0
	max_rpm = 7600.0
	idle_rpm = 900.0
	motor_drag = 0.004
	motor_brake = BASE_MOTOR_BRAKE
	motor_moment = 0.30
	clutch_out_rpm = 2300.0
	max_clutch_torque_ratio = 1.65
	# Больше момента на низах: машине не хватало мощности на подъём.
	torque_curve = Curve.new()
	torque_curve.add_point(Vector2(0.0, 0.55))
	torque_curve.add_point(Vector2(0.50, 1.0))
	torque_curve.add_point(Vector2(1.0, 0.70))

	gear_ratios = [3.6, 2.4, 1.75, 1.35, 1.08, 0.88]
	final_drive = 4.1
	reverse_ratio = 3.4
	shift_time = 0.18
	automatic_transmission = true
	automatic_time_between_shifts = 700.0
	gear_inertia = 0.02

	front_torque_split = awd_front_torque
	variable_torque_split = false
	front_locking_differential_engage_torque = 120.0
	rear_locking_differential_engage_torque = 180.0
	front_torque_vectoring = 0.0
	rear_torque_vectoring = 0.0

	vehicle_mass = 1230.0
	# Смещение веса назад — меньше подрессорник под утюжком.
	front_weight_distribution = 0.53
	center_of_gravity_height_offset = -0.16
	inertia_multiplier = 1.0

	front_spring_length = 0.30
	rear_spring_length = 0.32
	front_resting_ratio = 0.55
	rear_resting_ratio = 0.55
	front_damping_ratio = 0.56
	rear_damping_ratio = 0.62
	front_bump_damp_multiplier = 0.75
	front_rebound_damp_multiplier = 1.35
	rear_bump_damp_multiplier = 0.75
	rear_rebound_damp_multiplier = 1.35
	front_arb_ratio = 0.20
	rear_arb_ratio = 0.14
	front_camber = 0.012
	rear_camber = 0.012
	front_toe = 0.003
	rear_toe = 0.002
	front_bump_stop_multiplier = 1.2
	rear_bump_stop_multiplier = 1.2

	contact_patch = 0.22
	braking_grip_multiplier = 1.05
	wheel_to_body_torque_multiplier = 0.6
	tire_stiffnesses = BASE_STIFFNESS.duplicate()
	coefficient_of_friction = BASE_COF.duplicate()
	rolling_resistance = BASE_ROLLING.duplicate()
	lateral_grip_assist = BASE_LATERAL.duplicate()
	longitudinal_grip_ratio = BASE_LONGITUDINAL.duplicate()
	front_tire_radius = 0.438
	rear_tire_radius = 0.438
	front_tire_width = 245.0
	rear_tire_width = 245.0
	front_wheel_mass = 15.0
	rear_wheel_mass = 15.0

	# База совпадает с дефолтами RallyCarSetup; сетап задаёт свои значения
	# в группе «Аэродинамика». Линейное демпфирование кузова выключено в сцене
	# (linear_damp_mode = Replace), поэтому потолок скорости задаёт воздух.
	coefficient_of_drag = 0.45
	air_density = 1.225
	frontal_area = 2.2


func _resolve_setup() -> void:
	if setup_override != null:
		active_setup = setup_override
		return
	if external_control:
		return
	var game: Node = get_node_or_null("/root/RallyGame")
	if game == null:
		return
	var selected: Variant = game.get("current_setup")
	if selected is CarSetupType:
		active_setup = selected


func apply_setup(setup_resource: CarSetupType) -> void:
	if setup_resource == null:
		return
	active_setup = setup_resource
	# Коробка выбирается игроком в главном меню, а не в пресете машины.
	set_transmission_mode(_player_transmission_mode(setup_resource.transmission_mode))
	drivetrain_mode = clampi(setup_resource.drivetrain, 0, 2)
	awd_front_torque = setup_resource.awd_front_torque
	max_torque = setup_resource.max_torque
	max_rpm = setup_resource.max_rpm
	# Холостой ход не может быть выше середины отсечки: иначе мотор «висит»
	# на оборотах и машина сама ползёт со старта.
	idle_rpm = clampf(setup_resource.idle_rpm, 500.0, max_rpm * 0.6)
	motor_brake = BASE_MOTOR_BRAKE * setup_resource.engine_brake_scale
	final_drive = setup_resource.final_drive
	if not setup_resource.gear_ratios.is_empty():
		gear_ratios = setup_resource.gear_ratios.duplicate()
	traction_control_max_slip = setup_resource.traction_control_max_slip
	brake_force_multiplier = setup_resource.brake_force_multiplier
	front_brake_bias = setup_resource.front_brake_bias
	var engine_curve: Curve = null
	if setup_resource.torque_curve != null:
		engine_curve = setup_resource.torque_curve.duplicate() as Curve
	else:
		# Пресет мотора может задать характер кривой без ручной Curve.
		engine_curve = setup_resource.build_torque_curve()
	if engine_curve != null:
		torque_curve = engine_curve
	vehicle_mass = setup_resource.vehicle_mass
	front_weight_distribution = setup_resource.front_weight_distribution
	center_of_gravity_height_offset = setup_resource.center_of_gravity_height_offset
	coefficient_of_drag = setup_resource.coefficient_of_drag
	frontal_area = setup_resource.frontal_area
	front_spring_length = setup_resource.front_spring_length
	rear_spring_length = setup_resource.rear_spring_length
	front_resting_ratio = setup_resource.front_resting_ratio
	rear_resting_ratio = setup_resource.rear_resting_ratio
	front_damping_ratio = setup_resource.front_damping_ratio
	rear_damping_ratio = setup_resource.rear_damping_ratio
	front_arb_ratio = setup_resource.front_arb_ratio
	rear_arb_ratio = setup_resource.rear_arb_ratio
	front_bump_damp_multiplier = setup_resource.bump_damp_multiplier
	rear_bump_damp_multiplier = setup_resource.bump_damp_multiplier
	front_rebound_damp_multiplier = setup_resource.rebound_damp_multiplier
	rear_rebound_damp_multiplier = setup_resource.rebound_damp_multiplier
	front_tire_radius = setup_resource.tire_radius
	rear_tire_radius = setup_resource.tire_radius
	front_tire_width = setup_resource.tire_width
	rear_tire_width = setup_resource.tire_width
	max_steering_angle = deg_to_rad(setup_resource.max_steering_angle_deg)
	if not use_cam_chase_from_scene:
		chase_distance = setup_resource.chase_distance
		chase_height = setup_resource.chase_height
	front_torque_split = awd_front_torque
	_adjust_wheel_mounts()

	if is_ready:
		# GEVP.initialize() добавляет оси и колёса в массивы; повторное
		# применение сетапа не должно дублировать их и тормозное усилие.
		axles.clear()
		wheel_array.clear()
		drive_wheels.clear()
		drive_axles_inertia = 0.0
		average_drive_wheel_radius = 0.0
		initialize()
		_apply_drivetrain()
		_refresh_grip_tuning()
		_apply_visual_setup()
		_capture_scene_camera_setup()
	else:
		_refresh_grip_tuning()


func _adjust_wheel_mounts() -> void:
	var front_rest: float = front_spring_length * (1.0 - front_resting_ratio)
	var rear_rest: float = rear_spring_length * (1.0 - rear_resting_ratio)
	var front_y: float = front_tire_radius + front_rest - f().model_body_ground_clearance
	var rear_y: float = rear_tire_radius + rear_rest - f().model_body_ground_clearance
	for node in [front_left_wheel, front_right_wheel]:
		if node is Node3D:
			(node as Node3D).position.y = front_y
	for node in [rear_left_wheel, rear_right_wheel]:
		if node is Node3D:
			(node as Node3D).position.y = rear_y


func apply_track_grip(grip_scale: float, rolling_scale: float, offroad_grip: float = 0.6) -> void:
	track_grip_scale = maxf(0.05, grip_scale)
	track_rolling_scale = maxf(0.05, rolling_scale)
	track_offroad_grip = clampf(offroad_grip, 0.05, 1.0)
	_refresh_grip_tuning()


## Единый запрос контакта: накат/колея + существующие локальные скользкие зоны.
func surface_contact(point: Vector3, grass: bool, load_ratio: float, slip: float, surface_speed_mps: float, delta: float) -> Dictionary:
	var stage := _surface_owner()
	if stage != null and stage.has_method("surface_contact"):
		return stage.call("surface_contact", point, grass, load_ratio, slip, surface_speed_mps, delta)
	return {"grip": 1.0, "rolling": 1.0, "depth": 0.0}


## Вызывается колесом только при контакте с полотном, не с землёй/препятствиями.
func live_surface_grip(point: Vector3) -> float:
	var stage := _surface_owner()
	if stage != null and stage.has_method("live_surface_grip"):
		return float(stage.call("live_surface_grip", point))
	return 1.0


func _surface_owner() -> Node:
	var ancestor := get_parent()
	while ancestor != null:
		if ancestor.has_method("surface_contact"):
			return ancestor
		ancestor = ancestor.get_parent()
	return null


func _get_surface_cof(surface_name: String) -> float:
	if not surface_name.is_empty() and coefficient_of_friction.has(surface_name):
		return float(coefficient_of_friction[surface_name])
	if coefficient_of_friction.has("Dirt"):
		return float(coefficient_of_friction["Dirt"])
	return float(coefficient_of_friction.get("Road", 1.25))


func _refresh_grip_tuning() -> void:
	var grip: float = track_grip_scale
	var stiffness: float = 1.0
	var rolling: float = track_rolling_scale
	if active_setup != null:
		grip *= active_setup.grip_scale
		stiffness = active_setup.tire_stiffness_scale
		rolling *= active_setup.rolling_resistance_scale
	tire_stiffnesses = {}
	coefficient_of_friction = {}
	rolling_resistance = {}
	lateral_grip_assist = {}
	longitudinal_grip_ratio = {}
	for key in BASE_COF.keys():
		tire_stiffnesses[key] = float(BASE_STIFFNESS[key]) * stiffness
		# offroad_grip — отношение сцепления травы к гравийному полотну.
		var base_cof: float = float(BASE_COF["Dirt"]) * track_offroad_grip if key == "Grass" else float(BASE_COF[key])
		coefficient_of_friction[key] = base_cof * grip
		rolling_resistance[key] = float(BASE_ROLLING[key]) * rolling
		lateral_grip_assist[key] = float(BASE_LATERAL[key])
		longitudinal_grip_ratio[key] = float(BASE_LONGITUDINAL[key])
	for wheel: WheelType in wheel_array:
		wheel.tire_stiffnesses = tire_stiffnesses
		wheel.coefficient_of_friction = coefficient_of_friction
		wheel.rolling_resistance = rolling_resistance
		wheel.lateral_grip_assist = lateral_grip_assist
		wheel.longitudinal_grip_ratio = longitudinal_grip_ratio
		var surface: String = str(wheel.surface_type)
		if surface.is_empty() or not coefficient_of_friction.has(surface):
			surface = "Dirt"
		# Ручник живёт в `_handbrake_grip_scale`: смена сетапа/трассы не должна
		# выдавать задней оси полный грип посреди сглаженного возврата.
		var base_scale: float = 1.0
		if rear_axle != null and wheel in rear_axle.wheels:
			base_scale = _handbrake_grip_scale
		wheel.current_cof = float(coefficient_of_friction.get(surface, 1.0)) * base_scale
		wheel.current_rolling_resistance = float(rolling_resistance.get(surface, 1.0))
		wheel.current_lateral_grip_assist = float(lateral_grip_assist.get(surface, 0.0))
		wheel.current_longitudinal_grip_ratio = float(longitudinal_grip_ratio.get(surface, 0.5))
		wheel.current_tire_stiffness = 1000000.0 + 8000000.0 * float(tire_stiffnesses.get(surface, 1.0))
	# Сила тормозов рассчитывается по сцеплению и должна обновляться после
	# применения ресурса трассы, уже после инициализации колёс.
	if is_ready and not wheel_array.is_empty():
		calculate_brake_force()


func get_spawn_height_offset() -> float:
	var fl_wheel: Node3D = front_left_wheel
	if fl_wheel == null:
		fl_wheel = get_node_or_null("Wheel_FL") as Node3D
	if fl_wheel == null:
		return 0.1
	var rest_length: float = front_spring_length * (1.0 - front_resting_ratio)
	return rest_length + front_tire_radius - fl_wheel.position.y


func _apply_visual_setup() -> void:
	for wheel_name in ["Wheel_FL", "Wheel_FR", "Wheel_RL", "Wheel_RR"]:
		var wheel_node := get_node_or_null(wheel_name)
		if wheel_node == null:
			continue
		var visual := wheel_node.get_node_or_null("WheelVisual") as Node3D
		if visual == null:
			continue
		var front: bool = wheel_name == "Wheel_FL" or wheel_name == "Wheel_FR"
		var radius: float = front_tire_radius if front else rear_tire_radius
		var width: float = front_tire_width if front else rear_tire_width
		visual.scale = CarVisuals.wheel_scale(radius, width, wheel_visual_radius)
		if active_setup != null:
			for child in visual.get_children():
				if child is MeshInstance3D:
					CarVisuals.apply_wheel(child, active_setup)

	var model := _find_body_model()
	if model != null and align_model_to_wheels:
		model.position.y = front_tire_radius - f().model_body_ground_clearance - f().model_wheel_center_y + f().model_height_offset
	if active_setup != null:
		# Покраска нужна и машине без собственных ливрей (Golf R32): у неё тон
		# и покрытие ложатся на заводскую краску кузова (см. apply_body).
		CarVisuals.apply_body(model, active_setup, livery_textures)
		CarVisuals.apply_headlights(self, active_setup)
		# Брелок на зеркале — из пресета (индекс вида; -1 — без брелока).
		CarVisuals.apply_charm(self, active_setup)
	elif not livery_textures.is_empty():
		CarVisuals.ensure_body_material(model)
	_apply_brake_light_energy()


func _setup_brake_lights() -> void:
	_body_model = _find_body_model()
	_body_mesh = null
	_taillight_l = null
	_taillight_r = null
	_taillight_glow = null
	_taillight_lens_materials.clear()
	_center_brake_light = null
	_center_brake_mat = null
	if _body_model == null:
		return
	_body_mesh = CarVisuals.body_mesh(_body_model) if not livery_textures.is_empty() else null
	if not livery_textures.is_empty():
		CarVisuals.ensure_body_material(_body_model)
	_taillight_l = _brake_node("TaillightL") as SpotLight3D
	_taillight_r = _brake_node("TaillightR") as SpotLight3D
	_taillight_glow = _brake_node("TaillightGlow") as OmniLight3D
	for lens_name in ["TaillightLensL", "TaillightLensR"]:
		var lens := _brake_node(lens_name) as MeshInstance3D
		var lens_mat := _prepare_taillight_lens(lens)
		if lens_mat != null:
			_taillight_lens_materials.append(lens_mat)
	_center_brake_light = _brake_node("CenterBrakeLight") as MeshInstance3D
	if _center_brake_light != null:
		var source_mat: Material = _center_brake_light.material_override
		if source_mat == null and _center_brake_light.mesh != null and _center_brake_light.mesh.get_surface_count() > 0:
			source_mat = _center_brake_light.mesh.surface_get_material(0)
		if source_mat is StandardMaterial3D:
			_center_brake_mat = (source_mat as StandardMaterial3D).duplicate() as StandardMaterial3D
			_center_brake_light.material_override = _center_brake_mat
	_apply_brake_light_energy()


## Узел стоп-сигналов: сначала в корне внешней модели, затем где угодно в машине.
## Свет ставят по-разному: у Lancer он вложен в модель, у Subaru и Golf висит на
## корне сцены, — а гаснуть и загораться должен у всех одинаково.
func _brake_node(node_name: String) -> Node:
	var in_model: Node = _body_model.get_node_or_null(node_name) if _body_model != null else null
	if in_model != null:
		return in_model
	return find_child(node_name, true, false)


func _prepare_taillight_lens(lens: MeshInstance3D) -> StandardMaterial3D:
	if lens == null:
		return null
	var source_mat: Material = lens.material_override
	if source_mat == null and lens.mesh != null and lens.mesh.get_surface_count() > 0:
		source_mat = lens.mesh.surface_get_material(0)
	if not source_mat is StandardMaterial3D:
		return null
	var lens_mat := (source_mat as StandardMaterial3D).duplicate() as StandardMaterial3D
	if lens_mat == null:
		return null
	lens_mat.emission_enabled = true
	lens.material_override = lens_mat
	return lens_mat


func _update_brake_lights(delta: float) -> void:
	if _body_model == null or not _body_model.visible:
		return
	var brake_press: float = maxf(clampf(brake_input, 0.0, 1.0), clampf(handbrake_input, 0.0, 1.0))
	var target_level: float = 1.0 if is_braking else brake_press
	if delta <= 0.0:
		_brake_light_level = target_level
	else:
		_brake_light_level = lerpf(
			_brake_light_level,
			target_level,
			_response_weight(f().brake_light_response, delta)
		)
	_apply_brake_light_energy()


func _apply_brake_light_energy() -> void:
	var feel_cfg: FeelConfigType = f()
	var t: float = clampf(_brake_light_level, 0.0, 1.0)
	var spot_energy: float = lerpf(feel_cfg.taillight_idle_energy, feel_cfg.taillight_brake_energy, t)
	if _taillight_l != null:
		_taillight_l.light_energy = spot_energy
	if _taillight_r != null:
		_taillight_r.light_energy = spot_energy
	var glow_energy: float = lerpf(
		feel_cfg.taillight_glow_idle_energy,
		feel_cfg.taillight_glow_brake_energy,
		t
	)
	if _taillight_glow != null:
		_taillight_glow.light_energy = glow_energy
	for lens_mat in _taillight_lens_materials:
		lens_mat.emission_energy_multiplier = glow_energy
	if _center_brake_mat != null:
		_center_brake_mat.emission_energy_multiplier = lerpf(
			feel_cfg.center_brake_idle_energy,
			feel_cfg.center_brake_brake_energy,
			t
		)
	if _body_mesh != null:
		var body_mat := _body_mesh.material_override as StandardMaterial3D
		if body_mat != null and body_mat.emission_enabled:
			body_mat.emission_energy_multiplier = lerpf(
				feel_cfg.body_emission_idle,
				feel_cfg.body_emission_brake,
				t
			)


func _physics_process(delta: float) -> void:
	# Loading/start holds must not run raycasts, tire forces and VFX on a frozen
	# rival. The driver releases freeze before the next real physics step.
	if external_control and freeze:
		return
	if not cinematic_mode and not external_control and Input.is_action_just_pressed("reset_car"):
		reset_to_spawn()
		return
	if not cinematic_mode and not external_control and Input.is_action_just_pressed("camera_switch"):
		camera_mode = (camera_mode + 1) % 3
		mouse_yaw = 0.0
		mouse_pitch = 0.0
		smoothed_mouse_yaw = 0.0
		smoothed_mouse_pitch = 0.0
		g_force_offset = Vector3.ZERO
		_reset_camera_feel()
		_apply_initial_camera_fov()
		if camera_mode == CameraMode.CHASE_3RD:
			_reset_action_camera()
	if not cinematic_mode and not external_control and Input.is_action_just_pressed("camera_recenter"):
		recenter_look()
	if not cinematic_mode and not external_control and Input.is_action_just_pressed("drivetrain_switch"):
		set_drivetrain_mode((drivetrain_mode + 1) % 3)

	shift_notice_time = maxf(0.0, shift_notice_time - delta)

	# W — всегда газ, S — всегда тормоз, в том числе на задней передаче.
	# На геймпаде триггеры и стик дополнительно проходят через мёртвую зону
	# и кривую отклика из ControllerManager (клавиатура остаётся как была).
	var controller: Node = _controller_manager() if not cinematic_mode and not external_control else null
	if external_control:
		controller = input_provider if is_instance_valid(input_provider) else null
	elif cinematic_mode and not cinematic_input_path.is_empty():
		controller = get_node_or_null(cinematic_input_path)
	if controller != null and controller.has_method("get_throttle_input"):
		throttle_input = float(controller.call("get_throttle_input"))
		brake_input = float(controller.call("get_brake_input"))
		steer_input = float(controller.call("get_steering_input"))
		handbrake_input = float(controller.call("get_handbrake_input"))
		clutch_input = float(controller.call("get_clutch_input")) if controller.has_method("get_clutch_input") else (0.0 if cinematic_mode or external_control else Input.get_action_strength("clutch"))
	elif cinematic_mode or external_control:
		# Отсутствующий источник не должен передавать ввод меню в машину.
		throttle_input = 0.0
		brake_input = 0.0
		steer_input = 0.0
		handbrake_input = 0.0
		clutch_input = 0.0
	else:
		throttle_input = Input.get_action_strength("throttle")
		brake_input = Input.get_action_strength("brake")
		steer_input = Input.get_axis("steer_right", "steer_left")
		handbrake_input = Input.get_action_strength("handbrake")
		clutch_input = Input.get_action_strength("clutch")
	if not manual_clutch_control:
		clutch_input = 0.0
	# Сначала считываем педаль: одновременное нажатие сцепления и передачи
	# должно сработать даже в одном и том же физическом кадре.
	if not cinematic_mode and not external_control:
		_handle_gear_input()
	var limit_end: float = maxf(steering_limit_full_kmh, steering_limit_start_kmh + 1.0)
	var steering_speed_blend: float = smoothstep(steering_limit_start_kmh, limit_end, speed_kmh)
	steering_input = steer_input * lerpf(1.0, high_speed_steering_scale, steering_speed_blend)

	if not cinematic_mode and not external_control:
		_apply_gamepad_look(delta)
	super._physics_process(delta)
	_update_handbrake_grip(delta)
	_update_brake_lights(delta)

	var raw_speed_mps: float = Vector2(linear_velocity.x, linear_velocity.z).length()
	speed_mps = lerpf(speed_mps, raw_speed_mps, _response_weight(f().speed_response, delta))
	speed_kmh = speed_mps * 3.6

	current_rpm = motor_rpm
	# Шероховатость считается до отдачи геймпада: вибрация и звук должны
	# получать покрытие этого кадра, а не предыдущего.
	if not external_control:
		_surface_roughness_value = _surface_roughness()
	if not cinematic_mode and not external_control:
		_update_driving_feedback(controller)
	manual_mode = not automatic_transmission
	_external_fx_clock += delta
	var update_fx: bool = not external_control or (external_detail and _external_fx_clock >= 0.05)
	if update_fx:
		_external_fx_clock = 0.0
		_update_gravel_particles()
	if update_fx and is_instance_valid(tire_marks):
		tire_marks.call("update_wheels", wheel_array, linear_velocity.length())
		if is_instance_valid(surface_effects):
			surface_effects.update(self, wheel_array, str(tire_marks.get("road_surface")), float(tire_marks.get("wetness")), float(tire_marks.get("snow_cover")), delta, precipitation_rain, precipitation_snow)
	if is_instance_valid(blood_fx):
		blood_fx.update(self)

	if not cinematic_mode and not external_control:
		_update_cameras(delta)

	var fall_limit: float = fall_limit_y
	if fall_limit_provider.is_valid():
		var provided: Variant = fall_limit_provider.call()
		if provided is float or provided is int:
			fall_limit = float(provided)
	if global_position.y < fall_limit:
		reset_to_spawn()



## Интенсивность осадков отдельно от влажности/покрова дороги.
func set_precipitation(rain: float, snow: float) -> void:
	precipitation_rain = clampf(rain, 0.0, 1.0)
	precipitation_snow = clampf(snow, 0.0, 1.0)


func _update_driving_feedback(controller: Node) -> void:
	if controller == null or not controller.has_method("update_driving_feedback"):
		return
	if not driving_feedback_active:
		return
	var contacts: int = get_wheel_contact_count()
	var roughness: float = _surface_roughness_value
	controller.call("update_driving_feedback", speed_kmh, motor_rpm / maxf(max_rpm, 1.0), get_average_tire_slip(), contacts > 0, roughness, throttle_input, brake_input, gamepad_rumble_enabled)


func _exit_tree() -> void:
	if external_control:
		return
	var controller := _controller_manager()
	if controller != null and controller.has_method("stop_driving_feedback"):
		controller.call("stop_driving_feedback")

func _handle_gear_input() -> void:
	var direction := 0
	if Input.is_action_just_pressed("shift_up"):
		direction = 1
	elif Input.is_action_just_pressed("shift_down"):
		direction = -1
	if direction == 0:
		return
	if automatic_transmission:
		# Сохранён прежний выбор направления в автомате: Q — R, E — D.
		if direction > 0 and current_gear <= 0:
			_select_gear(1)
		elif direction < 0 and (current_gear == 0 or current_gear == 1):
			_select_gear(-1)
		return
	# Секвентальный ряд: R ↔ N ↔ 1 ↔ 2 …; автомат не вмешивается.
	_select_gear(current_gear + direction)


func _select_gear(target_gear: int) -> void:
	if target_gear == current_gear or is_shifting or target_gear < -1 or target_gear > gear_ratios.size():
		return
	if target_gear == -1 and speed_kmh >= REVERSE_SHIFT_MAX_KMH:
		shift_notice = "ОСТАНОВИТЕСЬ ДЛЯ ЗАДНЕГО ХОДА"
		shift_notice_time = 2.0
		return
	if manual_clutch_control and clutch_input < 0.8:
		shift_notice = "ВЫЖМИТЕ СЦЕПЛЕНИЕ ДЛЯ ПЕРЕКЛЮЧЕНИЯ"
		shift_notice_time = 2.0
		return
	shift_notice_time = 0.0
	direction_request_active = false
	direction_target = 0
	# shift() принимает относительное изменение, поэтому считаем разницу.
	shift(target_gear - current_gear)
	_rumble(0.12, gamepad_rumble_on_shift, 0.08)


## Коробка игрока из RallyGame (автозагрузка, выбор из главного меню или сохранённый).
## Fallback — коробка сетапа, если автозагрузки нет.
func _player_transmission_mode(fallback: int) -> int:
	if external_control:
		return CarSetupType.Transmission.AUTOMATIC
	var game: Node = get_node_or_null("/root/RallyGame")
	if game != null and game.get("transmission_index") != null:
		return int(game.get("transmission_index"))
	return fallback


func set_transmission_mode(mode: int) -> void:
	transmission_mode = clampi(mode, CarSetupType.Transmission.AUTOMATIC, CarSetupType.Transmission.MANUAL_CLUTCH)
	automatic_transmission = transmission_mode == CarSetupType.Transmission.AUTOMATIC
	manual_clutch_control = transmission_mode == CarSetupType.Transmission.MANUAL_CLUTCH
	manual_mode = not automatic_transmission
	if not manual_clutch_control:
		engine_stalled = false
		engine_restart_time = 0.0


func set_drivetrain_mode(mode: int) -> void:
	drivetrain_mode = clampi(mode, DrivetrainMode.AWD, DrivetrainMode.FWD)
	_apply_drivetrain()


func _apply_drivetrain() -> void:
	if front_axle == null or rear_axle == null:
		return

	match drivetrain_mode:
		DrivetrainMode.AWD:
			front_torque_split = awd_front_torque
			front_locking_differential_engage_torque = 120.0
			rear_locking_differential_engage_torque = 180.0
		DrivetrainMode.RWD:
			front_torque_split = 0.0
			front_locking_differential_engage_torque = -1.0
			rear_locking_differential_engage_torque = 220.0
		DrivetrainMode.FWD:
			front_torque_split = 1.0
			front_locking_differential_engage_torque = 180.0
			rear_locking_differential_engage_torque = -1.0

	front_axle.is_drive_axle = drivetrain_mode != DrivetrainMode.RWD
	rear_axle.is_drive_axle = drivetrain_mode != DrivetrainMode.FWD
	front_axle.differential_lock_torque = front_locking_differential_engage_torque
	rear_axle.differential_lock_torque = rear_locking_differential_engage_torque

	drive_wheels.clear()
	drive_axles_inertia = 0.0
	average_drive_wheel_radius = 0.0
	for axle in axles:
		for wheel: WheelType in axle.wheels:
			wheel.is_driven = axle.is_drive_axle
			if axle.is_drive_axle:
				drive_wheels.append(wheel)
				drive_axles_inertia += wheel.wheel_moment
				average_drive_wheel_radius += wheel.tire_radius
	average_drive_wheel_radius /= float(maxi(1, drive_wheels.size()))


## Плавное сцепление задней оси при ручнике.
##
## `Wheel` переписывает `current_cof` из таблицы **только при смене**
## `surface_type` (и разово в `initialize()`). Поэтому каждый такт здесь
## значение собирается заново: табличное сцепление текущего покрытия ×
## сглаженный множитель ручника. Сглаживается только множитель — наезд на
## другое покрытие не сбивает плавный возврат и не даёт «полный грип на кадр»
## посередине заноса с ручником.
func _update_handbrake_grip(delta: float) -> void:
	if rear_axle == null:
		return
	var grip: float = clampf(handbrake_input, 0.0, 1.0)
	var target_scale: float = lerpf(1.0, HANDBRAKE_GRIP, grip)
	var response: float = HANDBRAKE_ENGAGE_RESPONSE if grip > 0.1 else HANDBRAKE_RELEASE_RESPONSE
	_handbrake_grip_scale = lerpf(_handbrake_grip_scale, target_scale, clampf(response * delta, 0.0, 1.0))
	for wheel: WheelType in rear_axle.wheels:
		wheel.current_cof = _get_surface_cof(str(wheel.surface_type)) * _handbrake_grip_scale


## Множитель количества частиц для текущего рантайма. 1.0 на ПК.
func _fx_amount_scale() -> float:
	if external_control:
		return 0.12
	if GameSettingsType.is_low_power_runtime():
		return LOW_POWER_FX_AMOUNT_SCALE
	return 1.0


func _setup_gravel_particles() -> void:
	if gravel_particles == null:
		return
	var cfg := fx_config()
	if not cfg.dust_enabled:
		gravel_particles.emitting = false
		gravel_particles.amount_ratio = 0.0
		return
	# Задний шлейф: не одинокий «шарик», а густое облако с ростом и растворением.
	# В браузере/на телефоне частиц меньше втрое: overdraw полупрозрачных квадов
	# — самая тяжёлая часть пиксельной работы, а профиль эффектов остаётся
	# «как на ПК» (число частиц — это не размер и не цвет клуба).
	gravel_particles.amount = maxi(12, roundi(float(cfg.dust_amount) * _fx_amount_scale()))
	gravel_particles.lifetime = cfg.dust_lifetime
	gravel_particles.local_coords = false
	gravel_particles.fixed_fps = 20 if external_control else maxi(10, cfg.fx_physics_fps)
	gravel_particles.fract_delta = true
	gravel_particles.randomness = 0.5
	gravel_particles.draw_order = GPUParticles3D.DRAW_ORDER_VIEW_DEPTH
	gravel_particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var process_material := ParticleProcessMaterial.new()
	process_material.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	process_material.emission_box_extents = cfg.dust_emission_extents
	process_material.direction = cfg.dust_direction
	process_material.spread = cfg.dust_spread
	process_material.flatness = cfg.dust_flatness
	process_material.initial_velocity_min = cfg.dust_speed_min
	process_material.initial_velocity_max = cfg.dust_speed_max
	process_material.gravity = cfg.dust_gravity
	process_material.scale_min = cfg.dust_scale_min
	process_material.scale_max = cfg.dust_scale_max
	process_material.scale_curve = DustFx.growth_curve(cfg.dust_growth)
	process_material.color = cfg.dust_color
	process_material.color_ramp = DustFx.fade_ramp()
	process_material.angle_min = 0.0
	process_material.angle_max = 360.0
	process_material.angular_velocity_min = -cfg.dust_spin
	process_material.angular_velocity_max = cfg.dust_spin
	process_material.turbulence_enabled = cfg.dust_turbulence > 0.0
	process_material.turbulence_noise_strength = cfg.dust_turbulence
	process_material.turbulence_noise_scale = cfg.dust_turbulence_scale
	process_material.turbulence_influence_min = cfg.dust_turbulence_influence * 0.2
	process_material.turbulence_influence_max = cfg.dust_turbulence_influence
	process_material.inherit_velocity_ratio = cfg.inherit_velocity_ratio
	process_material.lifetime_randomness = cfg.dust_lifetime_randomness
	process_material.damping_min = cfg.dust_damping_min
	process_material.damping_max = maxf(cfg.dust_damping_min, cfg.dust_damping_max)
	gravel_particles.process_material = process_material

	var dust_material := DustFx.puff_material(DustFx.puff_texture(), not cfg.dust_lit)
	var dust_glow: float = cfg.dust_emission + (
		cfg.fx_sparkle_strength * 0.7 if cfg.fx_sparkle_enabled else 0.0
	)
	dust_material.emission_enabled = dust_glow > 0.001
	if dust_material.emission_enabled:
		dust_material.emission = cfg.fx_sparkle_color
		dust_material.emission_energy_multiplier = dust_glow
	var dust_mesh := QuadMesh.new()
	var dust_size := maxf(0.01, cfg.dust_radius)
	dust_mesh.size = Vector2(dust_size, dust_size) * 2.0
	dust_mesh.material = dust_material
	gravel_particles.draw_pass_1 = dust_mesh
	gravel_particles.visibility_aabb = cfg.dust_aabb
	gravel_particles.extra_cull_margin = 8.0
	if external_control:
		gravel_particles.visibility_range_end = 70.0
	gravel_particles.emitting = false


func _update_gravel_particles() -> void:
	if gravel_particles == null or rear_axle == null:
		return
	var cfg := fx_config()
	if not cfg.dust_enabled:
		gravel_particles.emitting = false
		gravel_particles.amount_ratio = 0.0
		return
	var road_name: String = "Гравий"
	var wetness: float = 0.0
	var snow: float = 0.0
	if is_instance_valid(tire_marks):
		road_name = str(tire_marks.get("road_surface"))
		wetness = float(tire_marks.get("wetness"))
		snow = float(tire_marks.get("snow_cover"))
	var rear_slip: float = 0.0
	var gravel_level: int = 0
	var rear_contact: bool = false
	var gravel_contact: bool = false
	var dust_kind: String = ""
	for wheel: WheelType in rear_axle.wheels:
		if not wheel.has_ground_contact():
			continue
		rear_contact = true
		rear_slip = maxf(rear_slip, absf(wheel.slip_vector.x) + absf(wheel.slip_vector.y))
		if is_instance_valid(surface_effects):
			var kind: String = surface_effects.kind_for_wheel(wheel, road_name, snow)
			if kind == "gravel" or kind == "mud" or kind == "snow":
				gravel_contact = true
				dust_kind = kind
				gravel_level = maxi(
					gravel_level,
					surface_effects.effect_level_for(kind, speed_kmh, rear_slip, wetness)
				)
	if handbrake_input > 0.1:
		rear_slip = maxf(rear_slip, cfg.dust_handbrake_slip)
		if gravel_contact and is_instance_valid(surface_effects):
			gravel_level = maxi(
				gravel_level,
				surface_effects.effect_level_for(dust_kind, speed_kmh, rear_slip, wetness)
			)
	# Дополнительный плотный шлейф за кормой: освещается фарами и стоп-сигналами.
	var process := gravel_particles.process_material as ParticleProcessMaterial
	var strength := 0.0
	if rear_contact and gravel_contact:
		var speed_gate: float = smoothstep(cfg.dust_min_speed_kmh * 0.6, cfg.dust_min_speed_kmh, speed_kmh)
		var slip_gate: float = smoothstep(cfg.dust_slip_threshold * 0.5, cfg.dust_slip_threshold, rear_slip)
		var wet_dampen: float = 1.0 if dust_kind != "gravel" else lerpf(1.0, 0.5, clampf(wetness, 0.0, 1.0))
		strength = clampf(maxf(speed_gate, slip_gate) * (0.4 + 0.6 * float(gravel_level) / 3.0) * wet_dampen, 0.0, 1.0)
		if slip_gate <= 0.0 and speed_gate <= 0.0:
			strength = 0.0
	gravel_particles.amount_ratio = strength
	gravel_particles.emitting = strength > 0.0
	if process != null:
		var profile: RallySurfaceFxProfile = null
		if is_instance_valid(surface_effects):
			profile = surface_effects.profile_for_kind(dust_kind)
		var color: Color = cfg.dust_color
		if profile != null:
			color = profile.color_for_wetness(wetness)
			color.a = cfg.dust_color.a
		process.color = color
		process.initial_velocity_max = cfg.dust_speed_max + speed_kmh * 0.012


## Мягкая кривая FOV: спокойно на малой скорости, раскрытие — ближе к максимуму.
## Раньше FOV рос линейно с первого километра, и кадр «зумил» на парковке.
func chase_fov_factor() -> float:
	return Sway.speed_fov_factor(speed_kmh, f().speed_reference_kmh, f().fov_speed_ease)


func inside_fov_factor() -> float:
	return Sway.speed_fov_factor(speed_kmh, f().inside_fov_speed_reference_kmh, f().fov_speed_ease)


## Дополнительный угол обзора для портретной раскладки: 0 на ПК и в альбоме,
## `portrait_fov_bonus` в портрете. Экран смотрит вдоль широкой стороны.
func _portrait_fov_bonus() -> float:
	if not LayoutType.is_portrait():
		return 0.0
	return maxf(0.0, portrait_fov_bonus)


## Множитель дистанции камеры сзади: в портрете машина ближе к камере,
## иначе в узком кадре она читается как точка.
func _portrait_distance_scale() -> float:
	if not LayoutType.is_portrait():
		return 1.0
	return clampf(portrait_chase_distance_scale, 0.4, 1.0)


## Множитель высоты камеры сзади: ниже — горизонт ближе к машине, дорога
## видна дальше в глубоком кадре.
func _portrait_height_scale() -> float:
	if not LayoutType.is_portrait():
		return 1.0
	return clampf(portrait_chase_height_scale, 0.4, 1.0)


## Салон машины — 103 MeshInstance3D узла. В видах «сзади» и «капот» его не
## видно ни одного пикселя (камера снаружи), но каждый узел — это draw call
## и вершины, которые WebGL считает каждый кадр. На ПК разница незаметна, а на
## телефоне 100 вызовов — это заметные кадры.
##
## Поэтому в low-power (web/mobile) салон включается только в виде из кабины.
## На ПК поведение прежнее: салон живёт всегда, чтобы тени, отражения и
## «сюрпризы» вроде вида сквозь кузов не менялись.
const INTERIOR_LOW_POWER := true
## Web/mobile: во сколько раз меньше частиц у машины и колёс. Полупрозрачные
## билборды перекрывают друг друга — на мобильном GPU это дороже геометрии.
## 0.35 оставляет видимый шлейф и комья, но режет overdraw почти втрое.
const LOW_POWER_FX_AMOUNT_SCALE := 0.35

func _cache_interior_nodes() -> void:
	if _interior_root != null or not INTERIOR_LOW_POWER:
		return
	if not GameSettingsType.is_low_power_runtime():
		return
	_interior_root = find_child("RallyCockpit", true, false) as Node3D


## Две фары машины пишут тень — это два лишних shadow map в каждом кадре.
## В браузере/на телефоне тень от фар почти не читается (машина едет днём по
## открытой трассе), а стоит как половина солнечной. Гасим только тени фар,
## сами фары светят как раньше: ночью дорога остаётся освещённой.
func _trim_low_power_lights() -> void:
	if not GameSettingsType.is_low_power_runtime():
		return
	for light_name in ["HeadlightL", "HeadlightR"]:
		var light := find_child(light_name, true, false) as Light3D
		if light != null:
			light.shadow_enabled = false


## Показать/спрятать салон под текущий вид. Вне low-power — no-op, поэтому
## на ПК салон виден и в виде сзади, как раньше.
func _sync_interior_visibility() -> void:
	if _interior_root == null:
		return
	_interior_root.visible = camera_mode == CameraMode.COCKPIT_1ST


func _apply_initial_camera_fov() -> void:
	if active_camera == null:
		return
	var portrait_bonus: float = _portrait_fov_bonus()
	match camera_mode:
		CameraMode.CHASE_3RD:
			active_camera.fov = lerpf(chase_min_fov, chase_max_fov, chase_fov_factor()) + portrait_bonus
		CameraMode.HOOD:
			active_camera.fov = hood_fov + inside_speed_fov_bonus * inside_fov_factor() + portrait_bonus
		CameraMode.COCKPIT_1ST:
			active_camera.fov = cockpit_fov + cockpit_speed_fov_bonus * inside_fov_factor() + portrait_bonus


func _resolve_wipers() -> Node3D:
	var node := get_node_or_null("WindshieldWipers") as Node3D
	if node != null:
		return node
	node = get_node_or_null("Wipers") as Node3D
	if node != null:
		return node
	node = find_child("WindshieldWipers", true, false) as Node3D
	if node != null:
		return node
	return find_child("Wipers", true, false) as Node3D


func _update_cameras(delta: float) -> void:
	if external_control:
		return
	if active_camera == null:
		return
	if impact_fx != null:
		# Снять «удар» угла обзора прошлого кадра до сглаживания FOV.
		impact_fx.restore_camera(active_camera)

	mouse_idle_timer += delta
	if mouse_auto_return_delay > 0.0 and mouse_idle_timer >= mouse_auto_return_delay:
		var return_weight: float = _response_weight(f().mouse_return_speed, delta)
		mouse_yaw = lerp_angle(mouse_yaw, 0.0, return_weight)
		mouse_pitch = lerpf(mouse_pitch, 0.0, return_weight)

	var look_smooth: float = 1.0 if delta <= 0.0 else _response_weight(f().look_response, delta)
	smoothed_mouse_yaw = lerp_angle(smoothed_mouse_yaw, mouse_yaw, look_smooth)
	smoothed_mouse_pitch = lerpf(smoothed_mouse_pitch, mouse_pitch, look_smooth)

	_update_speed_feel(delta)
	active_camera.top_level = (camera_mode == CameraMode.CHASE_3RD)
	match camera_mode:
		CameraMode.CHASE_3RD:
			_update_action_camera(delta)
		CameraMode.HOOD:
			if cam_hood != null:
				active_camera.global_transform = cam_hood.global_transform
				active_camera.rotate_object_local(Vector3.UP, smoothed_mouse_yaw)
				active_camera.rotate_object_local(Vector3.RIGHT, smoothed_mouse_pitch)
		CameraMode.COCKPIT_1ST:
			_update_cockpit_camera(delta)

	if camera_mode != CameraMode.CHASE_3RD:
		var base_fov: float = cockpit_fov if camera_mode == CameraMode.COCKPIT_1ST else hood_fov
		var fov_bonus: float = cockpit_speed_fov_bonus if camera_mode == CameraMode.COCKPIT_1ST else inside_speed_fov_bonus
		var target_fov: float = base_fov + fov_bonus * inside_fov_factor() + _portrait_fov_bonus()
		var fov_weight: float = 1.0 if delta <= 0.0 else _response_weight(f().inside_fov_response, delta)
		active_camera.fov = lerpf(active_camera.fov, target_fov, fov_weight)

	_apply_camera_shake(delta)


## Микро-вибрация камеры на скорости: дрожь кузова, а не «стиральная доска».
##
## Числа (сила % и частота Гц) — в узле `VisualEffects/Speed`; этап отдаёт их
## через `speed_shake_offset()` / `speed_shake_angles()`. Здесь только масштаб:
## ползунок «Ощущение скорости» в паузе (`camera_feel_strength`) и
## `speed_feel_strength` из профиля камеры. 0 % — кадр неподвижен.
##
## Смещение — сдвиг самой камеры в её собственных осях (метры дрожи кузова),
## углы — локальным поворотом на доли градуса. Применяется ПОСЛЕ look_at и
## проверки стен и не копит состояние: положение камеры каждый кадр считается
## заново, поэтому дрожь не «уезжает» и не ломает прицел.
## `h_offset`/`v_offset` для этого не годятся: они переключают камеру на
## фрустум и меряются у ближней плоскости, а не в метрах вибрации кузова.
func _apply_camera_shake(delta: float) -> void:
	if active_camera == null:
		return
	if impact_fx != null and delta > 0.0:
		impact_fx.apply_camera(active_camera, camera_mode != CameraMode.CHASE_3RD)
	var shake_scale: float = camera_feel_strength * f().speed_feel_strength
	if shake_scale <= 0.001 or delta <= 0.0:
		return
	var stage := get_parent()
	if stage == null or not stage.has_method("speed_shake_offset"):
		return
	var offset: Vector3 = stage.call("speed_shake_offset", speed_kmh, _feel_time)
	var angles: Vector3 = stage.call("speed_shake_angles", speed_kmh, _feel_time)
	if not offset.is_zero_approx():
		active_camera.global_position += active_camera.global_transform.basis * offset * shake_scale
	if not angles.is_zero_approx():
		active_camera.rotate_object_local(Vector3.RIGHT, angles.x * shake_scale)
		active_camera.rotate_object_local(Vector3.UP, angles.y * shake_scale)
		active_camera.rotate_object_local(Vector3.FORWARD, angles.z * shake_scale)


func _update_action_camera(delta: float) -> void:
	var car_forward: Vector3 = global_transform.basis.z.normalized()
	var car_yaw: float = camera_yaw
	if Vector2(car_forward.x, car_forward.z).length_squared() > 0.0001:
		car_yaw = atan2(car_forward.x, car_forward.z)

	var desired_yaw: float = car_yaw
	var planar_velocity := Vector3(linear_velocity.x, 0.0, linear_velocity.z)
	var planar_speed: float = planar_velocity.length()

	if planar_speed > 4.0 and planar_velocity.normalized().dot(car_forward) > 0.0:
		var velocity_yaw: float = atan2(planar_velocity.x, planar_velocity.z)
		var follow_start: float = f().camera_velocity_follow_start_kmh
		var follow_span: float = maxf(1.0, f().camera_velocity_follow_full_kmh - follow_start)
		var follow_amount: float = chase_velocity_follow * clampf((speed_kmh - follow_start) / follow_span, 0.0, 1.0)
		desired_yaw = lerp_angle(car_yaw, velocity_yaw, follow_amount)

	if not camera_initialized or delta <= 0.0:
		camera_yaw = desired_yaw
		camera_initialized = true
	else:
		camera_yaw = lerp_angle(camera_yaw, desired_yaw, _response_weight(chase_yaw_response, delta))

	# Опорная точка привязана напрямую к кузову без отставания по координатам,
	# чтобы машина НИКОГДА не дёргалась и не "телепортировалась" в кадре при поворотах.
	var pivot: Vector3 = global_position + Vector3(0.0, _scene_pivot_height, 0.0)

	var effective_yaw: float = camera_yaw + smoothed_mouse_yaw
	var is_freelooking: float = clampf(
		absf(smoothed_mouse_yaw) * f().freelook_influence + absf(smoothed_mouse_pitch) * f().freelook_influence,
		0.0,
		1.0
	)

	var camera_forward := Vector3(sin(effective_yaw), 0.0, cos(effective_yaw))
	# camera_local_x соответствует +basis.x машины (Vector3.UP x forward),
	# а camera_right — визуальному правому боку при взгляде вдоль camera_forward.
	var camera_local_x: Vector3 = Vector3.UP.cross(camera_forward).normalized()
	var camera_right: Vector3 = -camera_local_x
	# Скоростной фактор — та же плавная кривая, что у FOV: один язык во всех
	# местах, где камера реагирует на скорость.
	var speed_factor: float = chase_fov_factor()

	var distance_scale: float = _portrait_distance_scale()
	var height_scale: float = _portrait_height_scale()
	var base_back_dist: float = maxf(1.0, -_scene_chase_local_pos.z) if use_cam_chase_from_scene else chase_distance
	base_back_dist *= distance_scale
	var base_height_diff: float = (_scene_chase_local_pos.y - _scene_pivot_height) if use_cam_chase_from_scene else (chase_height - _scene_pivot_height)
	base_height_diff *= height_scale
	var base_side_offset: float = _scene_chase_local_pos.x if use_cam_chase_from_scene else 0.0

	var base_elevation: float = atan2(base_height_diff, base_back_dist)
	var base_radius: float = Vector2(base_back_dist, base_height_diff).length()
	# Дистанция «плывёт»: на разгоне машина отъезжает от камеры, на торможении
	# камера догоняет. Это единственное смещение, которое читается как скорость
	# и при этом не трясёт кадр.
	var feel_pull: float = _chase_feel_scale() * _feel_pull
	var speed_gain: float = lerpf(1.0, 1.0 + f().camera_speed_distance_gain, speed_factor)
	var desired_dist: float = maxf(
		f().camera_min_distance + chase_collision_radius,
		base_radius * speed_gain + feel_pull
	)
	var total_pitch: float = clampf(
		base_elevation + smoothed_mouse_pitch,
		deg_to_rad(f().camera_pitch_min_deg),
		deg_to_rad(f().camera_pitch_max_deg)
	)

	var orbit_dir: Vector3 = (-camera_forward * cos(total_pitch) + Vector3.UP * sin(total_pitch)).normalized()
	var side_vec: Vector3 = (
		camera_local_x * base_side_offset * (1.0 - is_freelooking)
		+ camera_right * true_steering_amount * chase_corner_offset * speed_factor * (1.0 - is_freelooking)
	)

	var ideal_cam_pos: Vector3 = pivot + orbit_dir * desired_dist + side_vec

	# Проверка стен: отключаем попадание луча в Area3D (триггеры/чекпоинты) и саму машину,
	# а дистанцию сглаживаем, чтобы камера не прыгала мгновенно.
	var query := PhysicsRayQueryParameters3D.create(pivot, ideal_cam_pos, 3, [get_rid()])
	query.collide_with_areas = false
	query.hit_from_inside = false
	var hit: Dictionary = get_world_3d().direct_space_state.intersect_ray(query)
	var target_dist: float = desired_dist
	if not hit.is_empty():
		var hit_dist: float = pivot.distance_to(hit["position"]) - chase_collision_radius
		target_dist = clampf(hit_dist, f().camera_min_distance, desired_dist)

	if delta <= 0.0:
		_smoothed_cam_dist = target_dist
	else:
		var dist_speed: float = f().camera_pull_in_speed if target_dist < _smoothed_cam_dist else f().camera_push_out_speed
		_smoothed_cam_dist = lerpf(_smoothed_cam_dist, target_dist, _response_weight(dist_speed, delta))

	camera_position = pivot + orbit_dir * _smoothed_cam_dist + side_vec

	var min_cam_y: float = pivot.y - f().camera_pivot_clearance
	if camera_position.y < min_cam_y:
		camera_position.y = min_cam_y

	# Плавный учёт наклона машины на горках
	var target_slope_y: float = car_forward.y * f().slope_follow
	if delta <= 0.0:
		_smoothed_slope_y = target_slope_y
	else:
		_smoothed_slope_y = lerpf(_smoothed_slope_y, target_slope_y, _response_weight(f().slope_response, delta))

	# Точка взгляда всегда отсчитывается от стабильного центра (pivot),
	# а точка фокуса при обзоре мышью лежит ровно на пересечении луча взгляда CamChase
	# с центральной вертикальной осью машины — без клевка при начале движения мыши.
	var look_dist: float = base_back_dist + chase_lookahead
	var default_look_dir_world: Vector3 = (
		camera_forward * _scene_chase_look_dir_local.z
		+ Vector3.UP * (_scene_chase_look_dir_local.y + _smoothed_slope_y)
		+ camera_local_x * _scene_chase_look_dir_local.x
	).normalized()
	var ideal_unblocked_pos: Vector3 = (
		pivot
		- camera_forward * base_back_dist
		+ Vector3.UP * base_height_diff
		+ camera_local_x * base_side_offset * (1.0 - is_freelooking)
	)
	var default_look_target: Vector3 = ideal_unblocked_pos + default_look_dir_world * look_dist

	var ray_to_center_dist: float = base_back_dist / maxf(0.15, default_look_dir_world.dot(camera_forward))
	var freelook_focus_y: float = clampf(
		base_height_diff + default_look_dir_world.y * ray_to_center_dist,
		f().freelook_focus_min,
		f().freelook_focus_max
	)
	var freelook_target: Vector3 = pivot + Vector3(0.0, freelook_focus_y, 0.0)
	var look_target: Vector3 = default_look_target.lerp(freelook_target, is_freelooking)

	active_camera.global_position = camera_position
	if active_camera.global_position.distance_squared_to(look_target) > 0.001:
		active_camera.look_at(look_target, Vector3.UP)

	_apply_chase_feel(delta > 0.0)

	var target_fov: float = lerpf(chase_min_fov, chase_max_fov, chase_fov_factor()) + _portrait_fov_bonus()
	var fov_weight: float = 1.0 if delta <= 0.0 else _response_weight(f().chase_fov_response, delta)
	active_camera.fov = lerpf(active_camera.fov, target_fov, fov_weight)


func _update_cockpit_camera(delta: float) -> void:
	if cam_cockpit == null:
		return

	var cockpit_feel: float = _cockpit_feel_scale()
	if delta <= 0.0 or is_zero_approx(cockpit_feel):
		g_force_offset = Vector3.ZERO
	else:
		var gain: Vector3 = f().cockpit_g_force_gain
		var limit: Vector3 = f().cockpit_g_force_limit
		var desired_offset := Vector3(
			-_feel_local_accel.x * gain.x,
			-_feel_local_accel.y * gain.y,
			-_feel_local_accel.z * gain.z
		) * cockpit_feel
		desired_offset = Vector3(
			clampf(desired_offset.x, -limit.x, limit.x),
			clampf(desired_offset.y, -limit.y, limit.y),
			clampf(desired_offset.z, -limit.z, limit.z)
		)
		g_force_offset = g_force_offset.lerp(desired_offset, _response_weight(f().cockpit_motion_response, delta))

	# Маркер — источник истины: ни переключение вида, ни отдача его не двигают.
	# Перегрузки и занос применяются только к камере в координатах кузова,
	# плавно и без высокочастотной тряски.
	active_camera.global_transform = cam_cockpit.global_transform
	active_camera.global_position += global_transform.basis * g_force_offset
	active_camera.rotate_object_local(Vector3.UP, smoothed_mouse_yaw)
	active_camera.rotate_object_local(Vector3.RIGHT, smoothed_mouse_pitch)
	active_camera.rotate_object_local(Vector3.FORWARD, true_steering_amount * deg_to_rad(cockpit_roll_degrees) * cockpit_motion_strength)
	if cockpit_feel > 0.0 and delta > 0.0:
		# В кабине та же логика, что сзади: голова запаздывает в повороте, но
		# амплитуда меньше — кабина ближе к кузову и не должна «плавать».
		active_camera.rotate_object_local(Vector3.UP, _feel_lean * cockpit_feel)
		active_camera.rotate_object_local(Vector3.FORWARD, _feel_roll * cockpit_feel)
		active_camera.rotate_object_local(Vector3.RIGHT, _speed_bob_pitch(cockpit_feel))


func _reset_camera_feel() -> void:
	_feel_local_accel = Vector3.ZERO
	_feel_yaw_rate_deg = 0.0
	_feel_lean = 0.0
	_feel_roll = 0.0
	_feel_pull = 0.0
	_feel_time = 0.0
	_feel_previous_basis = global_transform.basis.orthonormalized()
	_feel_previous_velocity = linear_velocity


func _chase_feel_scale() -> float:
	return f().speed_feel_strength * f().chase_feel_scale * chase_motion_strength * camera_feel_strength


func _cockpit_feel_scale() -> float:
	return f().speed_feel_strength * f().cockpit_feel_scale * cockpit_motion_strength * camera_feel_strength


## Шероховатость покрытия под колёсами: считается раз за такт физики и
## используется камерой, геймпадом и звуком без повторного обхода колёс.
func surface_roughness() -> float:
	return _surface_roughness_value


func _surface_roughness() -> float:
	var contacts := 0
	var roughness := 0.0
	for wheel: WheelType in wheel_array:
		if not wheel.has_ground_contact():
			continue
		contacts += 1
		# Развёрнутое покрытие точнее группы коллайдера: на «Асфальте» трассы
		# край всё ещё физически в группе "Dirt". Гравий, грязь и снег — «dirt».
		match surface_kind_of(str(wheel.surface_type), str(wheel.surface_kind)):
			"grass": roughness += f().surface_roughness_grass
			"asphalt": roughness += f().surface_roughness_asphalt
			_: roughness += f().surface_roughness_dirt
	if contacts <= 0:
		return 0.0
	# Реальные неровности полотна: вертикальная «работа» кузова поверх базовой
	# шероховатости покрытия — по кочкам отдача пульсирует, по гладкому
	# асфальту остаётся ровной.
	return clampf(roughness / float(contacts)
		+ clampf(absf(linear_velocity.y) * 0.35, 0.0, 0.8), 0.0, 1.6)


## Один раз за кадр: перегрузки, скорость поворота и сглаженный занос камеры.
## Никакого шума и случайных колебаний: только физика машины, сглаженная
## экспонентой. Именно поэтому картинка не дрожит даже на кочках.
func _update_speed_feel(delta: float) -> void:
	if delta <= 0.0:
		_feel_local_accel = Vector3.ZERO
		return
	var safe_delta: float = maxf(delta, 0.0001)
	_feel_time += delta

	var basis_now: Basis = global_transform.basis.orthonormalized()
	# Ускорение считаем в системе кузова: продольное — «отъехать/догнать»,
	# боковое — занос, вертикальное — мягкая реакция на толчки.
	var world_accel: Vector3 = (linear_velocity - _feel_previous_velocity) / safe_delta
	_feel_previous_velocity = linear_velocity
	var local_accel: Vector3 = basis_now.inverse() * world_accel
	local_accel = local_accel.limit_length(f().speed_accel_limit)
	var accel_weight: float = _response_weight(f().speed_accel_response, delta)
	_feel_local_accel = _feel_local_accel.lerp(local_accel, accel_weight)

	# Скорость поворота: из поворота базиса за кадр, без угловой скорости
	# физики, чтобы не зависеть от того, как её считает движок.
	var relative: Basis = _feel_previous_basis.inverse() * basis_now
	_feel_previous_basis = basis_now
	# Поворот больше 45° за один такт — это телепорт/сброс, а не поворот.
	var turned: float = atan2(relative.z.x, relative.z.z)
	var rate_deg: float = 0.0 if absf(turned) > deg_to_rad(45.0) else rad_to_deg(turned) / safe_delta
	# Плюс — поворот влево (в проекте +X машины тоже влево).
	_feel_yaw_rate_deg = lerpf(_feel_yaw_rate_deg, rate_deg, _response_weight(f().corner_lean_response * 2.0, delta))

	# Скорость, с которой включается ощущение скорости.
	var amount: float = Sway.speed_weight(speed_kmh, f().corner_lean_start_kmh, f().corner_lean_full_kmh)

	var lean_target: float = Sway.lean_angle(
		Sway.corner_lean(
			_feel_yaw_rate_deg,
			_feel_local_accel.x,
			f().corner_lean_rate_share,
			f().corner_lean_invert > 0.5
		),
		f().corner_lean_max_deg,
		amount
	)
	_feel_lean = lerpf(_feel_lean, lean_target, _response_weight(f().corner_lean_response, delta))

	# Крен кузова в кадре: чуть меньше заноса, чтобы поворот читался, а не качал.
	var roll_amount: float = amount * clampf(1.0 - f().corner_lean_rate_share * 0.5, 0.0, 1.0)
	var roll_target: float = Sway.lean_angle(
		Sway.corner_lean(_feel_yaw_rate_deg, _feel_local_accel.x, f().corner_lean_rate_share, false),
		f().corner_roll_max_deg,
		roll_amount
	)
	_feel_roll = lerpf(_feel_roll, roll_target, _response_weight(f().corner_roll_response, delta))

	# Продольная инерция: на разгоне камера отстаёт по дистанции, на торможении
	# подъезжает. Знак берём от продольного ускорения, предел — из конфига.
	var pull_target: float = clampf(
		_feel_local_accel.z / FEEL_GRAVITY * f().speed_pull_gain * base_camera_distance(),
		-f().speed_pull_limit,
		f().speed_pull_limit
	) * amount
	_feel_pull = lerpf(_feel_pull, pull_target, _response_weight(f().speed_pull_response, delta))

	# Придорожный поток — только для вида сзади: в кабине он летел бы сквозь стекло.
	_update_speed_motes(amount if camera_mode == CameraMode.CHASE_3RD else 0.0)


## Базовая дистанция камеры сзади без учёта скорости: нужна для масштаба
## продольной инерции и не зависит от текущего вида.
func base_camera_distance() -> float:
	if use_cam_chase_from_scene:
		return maxf(1.0, -_scene_chase_local_pos.z)
	return maxf(1.0, chase_distance)


## Медленное «дыхание» камеры на скорости — волна ниже одного герца.
## Возвращает угол в радианах; на стоянке ровно ноль.
func _speed_bob_pitch(bob_weight: float) -> float:
	var amount: float = Sway.speed_weight(speed_kmh, f().corner_lean_start_kmh, f().corner_lean_full_kmh)
	var hz: float = f().high_speed_bob_hz
	var amplitude: float = f().high_speed_bob_amplitude
	if amplitude <= 0.0 or amount <= 0.0:
		return 0.0
	# Метры «дыхания» переводим в угол через дистанцию: камера качается вокруг
	# точки взгляда, а не сдвигается вбок.
	var angle: float = Sway.float_bob(_feel_time, hz, amplitude) / base_camera_distance()
	return angle * amount * bob_weight


## Отдача вида сзади: занос камеры и крен кузова идут от реального поворота.
func _apply_chase_feel(active: bool = true) -> void:
	var feel_scale: float = _chase_feel_scale()
	if not active or feel_scale <= 0.0:
		return
	active_camera.rotate_object_local(Vector3.UP, _feel_lean * feel_scale)
	active_camera.rotate_object_local(Vector3.FORWARD, _feel_roll * feel_scale)
	var vertical: float = Sway.vertical_inertia(
		-_feel_local_accel.y, f().vertical_inertia_gain, f().vertical_inertia_limit)
	if not is_zero_approx(vertical):
		active_camera.global_position += Vector3.UP * vertical * feel_scale
	var bob: float = _speed_bob_pitch(feel_scale)
	if not is_zero_approx(bob):
		active_camera.rotate_object_local(Vector3.RIGHT, bob)


## Насколько сейчас плотен придорожный поток (0..1). Нужен звуку и тестам,
## чтобы не читать приватные поля напрямую.
func speed_motes_intensity() -> float:
	if speed_motes == null or not speed_motes.emitting:
		return 0.0
	return clampf(speed_motes.amount_ratio, 0.0, 1.0)


## Поток частиц на обочине. Плотность растёт со скоростью, направление и
## вытягивание берутся из скорости машины: чем быстрее — тем длиннее штрихи.
## `amount` — та же весовая кривая скорости, что и у остальной отдачи: ноль
## выключает поток (в кабине и на капоте), единица даёт полную плотность.
func _update_speed_motes(amount: float) -> void:
	if speed_motes == null:
		return
	var motes: FeelConfigType = f()
	if not motes.speed_motes_enabled or amount <= 0.0:
		speed_motes.emitting = false
		speed_motes.amount_ratio = 0.0
		return
	var intensity: float = clampf(
		Sway.speed_weight(speed_kmh, motes.speed_motes_start_kmh, motes.speed_motes_full_kmh),
		0.0, 1.0
	)
	speed_motes.emitting = intensity > 0.02
	speed_motes.amount_ratio = clampf(intensity, 0.0, 1.0)
	if not speed_motes.emitting:
		return
	var pm := speed_motes.process_material as ParticleProcessMaterial
	if pm == null:
		return
	# Собственная скорость частиц мизерная: поток создаёт движение машины.
	# Кноб `speed_motes_velocity_stretch` задаёт лёгкий снос по ходу движения,
	# чтобы на пределе штрихи «тянулись», но не догоняли камеру.
	var stretch: float = clampf(motes.speed_motes_velocity_stretch, 0.0, 2.0)
	pm.initial_velocity_min = 0.2 + stretch * 0.6
	pm.initial_velocity_max = 1.0 + stretch * 1.4
	# На скорости частицы чуть крупнее: мелкие точки на 200 км/ч не читаются.
	pm.scale_min = lerpf(0.6, 1.0, intensity)
	pm.scale_max = lerpf(1.0, 1.7, intensity)


## Поток частиц собирается из полей конфига один раз при старте заезда.
func _setup_speed_motes() -> void:
	if external_control:
		return
	var motes: FeelConfigType = f()
	if speed_motes != null:
		speed_motes.queue_free()
		speed_motes = null
	if not motes.speed_motes_enabled:
		return
	var particles := GPUParticles3D.new()
	particles.name = "SpeedMotes"
	particles.amount = maxi(1, motes.speed_motes_amount)
	particles.lifetime = maxf(0.1, motes.speed_motes_lifetime)
	particles.local_coords = false
	particles.emitting = false
	particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# Коробка вокруг машины: частицы рождаются в поле зрения камеры сзади и,
	# оставаясь в мире, проносятся мимо — это и есть «поток скорости».
	particles.position = Vector3(0.0, motes.speed_motes_height * 0.5, 0.0)
	particles.visibility_aabb = AABB(
		Vector3(-motes.speed_motes_width, -motes.speed_motes_height, -motes.speed_motes_length),
		Vector3(motes.speed_motes_width * 2.0, motes.speed_motes_height * 3.0, motes.speed_motes_length * 3.0)
	)
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(
		motes.speed_motes_width * 0.5,
		motes.speed_motes_height * 0.5,
		motes.speed_motes_length * 0.5
	)
	# Частицы не наследуют скорость машины: они висят в мире, а мир летит мимо.
	pm.inherit_velocity_ratio = 0.0
	pm.direction = Vector3(0.0, 0.0, 1.0)
	pm.spread = 25.0
	pm.gravity = Vector3(0.0, -0.4, 0.0)
	pm.initial_velocity_min = 0.2
	pm.initial_velocity_max = 1.0
	pm.scale_min = 0.7
	pm.scale_max = 1.2
	pm.color = motes.speed_motes_color
	pm.color_ramp = DustFx.fade_ramp()
	particles.process_material = pm
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE * maxf(0.01, motes.speed_motes_size)
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	material.billboard_keep_scale = true
	material.vertex_color_use_as_albedo = true
	material.albedo_texture = DustFx.puff_texture()
	material.albedo_color = motes.speed_motes_color
	quad.material = material
	particles.draw_pass_1 = quad
	add_child(particles)
	speed_motes = particles


func _reset_action_camera() -> void:
	mouse_yaw = 0.0
	mouse_pitch = 0.0
	smoothed_mouse_yaw = 0.0
	smoothed_mouse_pitch = 0.0
	_smoothed_slope_y = 0.0
	var basis_to_use: Basis = global_transform.basis if is_inside_tree() else spawn_transform.basis
	var forward: Vector3 = basis_to_use.z.normalized()
	if Vector2(forward.x, forward.z).length_squared() > 0.0001:
		camera_yaw = atan2(forward.x, forward.z)
	else:
		camera_yaw = 0.0
	var pivot: Vector3 = global_position + Vector3(0.0, _scene_pivot_height, 0.0)

	var base_back_dist: float = maxf(1.0, -_scene_chase_local_pos.z) if use_cam_chase_from_scene else chase_distance
	var base_height_diff: float = (_scene_chase_local_pos.y - _scene_pivot_height) if use_cam_chase_from_scene else (chase_height - _scene_pivot_height)
	_smoothed_cam_dist = Vector2(base_back_dist, base_height_diff).length()

	if use_cam_chase_from_scene and cam_chase != null and is_inside_tree():
		camera_position = cam_chase.global_position
	else:
		camera_position = pivot - forward * chase_distance + Vector3(0.0, chase_height - _scene_pivot_height, 0.0)

	camera_initialized = true
	if active_camera == null:
		return

	active_camera.top_level = (camera_mode == CameraMode.CHASE_3RD)
	if camera_mode != CameraMode.CHASE_3RD:
		return

	active_camera.global_position = camera_position

	var local_x: Vector3 = Vector3.UP.cross(forward).normalized()
	var look_dir: Vector3 = (
		forward * _scene_chase_look_dir_local.z
		+ Vector3.UP * _scene_chase_look_dir_local.y
		+ local_x * _scene_chase_look_dir_local.x
	).normalized()
	var look_target: Vector3 = camera_position + look_dir * 10.0
	if camera_position.distance_squared_to(look_target) > 0.001:
		active_camera.look_at(look_target, Vector3.UP)


func _response_weight(response: float, delta: float) -> float:
	return 1.0 - exp(-maxf(response, 0.0) * maxf(delta, 0.0))


func _controller_manager() -> Node:
	return get_node_or_null("/root/ControllerManager")


func _rumble(weak: float, strong: float, duration: float = 0.12) -> void:
	if cinematic_mode or external_control or not gamepad_rumble_enabled:
		return
	var controller := _controller_manager()
	if controller != null and controller.has_method("rumble"):
		controller.call("rumble", weak, strong, duration)


## Правый стик двигает свободный обзор так же, как мышь, но с постоянной
## угловой скоростью. Работает в погоне и в видах из кабины/с капота.
func _apply_gamepad_look(delta: float) -> void:
	if not mouse_look_enabled or not gamepad_look_enabled:
		return
	var controller := _controller_manager()
	if controller == null or not controller.has_method("get_look_vector"):
		return
	if not bool(controller.get("gamepad_active")):
		return
	var look: Vector2 = controller.call("get_look_vector")
	if look.length_squared() < 0.0001:
		return

	var step: float = deg_to_rad(gamepad_look_speed) * maxf(delta, 0.0)
	mouse_yaw -= look.x * step
	mouse_idle_timer = 0.0
	if camera_mode == CameraMode.CHASE_3RD:
		mouse_pitch += look.y * step
		mouse_yaw = wrapf(mouse_yaw, -PI, PI)
		mouse_pitch = clampf(mouse_pitch, deg_to_rad(chase_min_pitch_deg), deg_to_rad(chase_max_pitch_deg))
	else:
		var max_yaw: float = deg_to_rad(inside_max_yaw_deg)
		mouse_pitch -= look.y * step
		mouse_yaw = clampf(mouse_yaw, -max_yaw, max_yaw)
		mouse_pitch = clampf(mouse_pitch, deg_to_rad(inside_min_pitch_deg), deg_to_rad(inside_max_pitch_deg))


## R3 / средняя кнопка мыши возвращают обзор в центр.
func recenter_look() -> void:
	mouse_yaw = 0.0
	mouse_pitch = 0.0
	smoothed_mouse_yaw = 0.0
	smoothed_mouse_pitch = 0.0
	mouse_idle_timer = 10.0


## Удар по болельщику: пятно крови на кузове и короткий rumble.
func splatter_blood(world_point: Vector3, world_velocity: Vector3) -> void:
	if is_instance_valid(blood_fx):
		blood_fx.add_splat(self, world_point, world_velocity)
	_rumble(0.22, 0.62, 0.18)


func reset_to_spawn() -> void:
	if is_instance_valid(tire_marks):
		tire_marks.call("break_trails")
	var target: Transform3D = spawn_transform
	if reset_provider.is_valid():
		var provided: Variant = reset_provider.call()
		if provided is Transform3D:
			target = provided
	global_transform = target
	force_update_transform()
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	constant_force = Vector3.ZERO
	constant_torque = Vector3.ZERO
	sleeping = false
	if is_inside_tree():
		var body_rid: RID = get_rid()
		if body_rid.is_valid():
			PhysicsServer3D.body_set_state(body_rid, PhysicsServer3D.BODY_STATE_TRANSFORM, target)
			PhysicsServer3D.body_set_state(body_rid, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3.ZERO)
			PhysicsServer3D.body_set_state(body_rid, PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, Vector3.ZERO)
			PhysicsServer3D.body_set_state(body_rid, PhysicsServer3D.BODY_STATE_SLEEPING, false)
	previous_global_position = global_position
	_feel_previous_velocity = Vector3.ZERO
	# Скорость обнулена телепортом, а не ударом: иначе следующий кадр физики
	# увидел бы «потерю» всей скорости и помял бы кузов на ровном месте.
	_damage_prev_velocity = Vector3.ZERO
	local_velocity = Vector3.ZERO
	speed = 0.0
	speed_mps = 0.0
	speed_kmh = 0.0

	throttle_input = 0.0
	brake_input = 0.0
	steering_input = 0.0
	steer_input = 0.0
	handbrake_input = 0.0
	clutch_input = 0.0
	clutch_amount = 0.0
	throttle_amount = 0.0
	brake_amount = 0.0
	brake_force = 0.0
	handbrake_force = 0.0
	steering_amount = 0.0
	true_steering_amount = 0.0
	torque_output = 0.0
	clutch_torque = 0.0
	is_braking = false
	# Ручник отпущен: сглаженный множитель возвращаем сразу, иначе после
	# респавна первое срабатывание ручника начиналось бы с «полусжатого» грипа.
	_handbrake_grip_scale = 1.0
	# `enable_stability` здесь намеренно не трогаем: это настройка машины, а не
	# быстрое состояние кадра. Раньше сброс на трассу жёстко выключал её и любая
	# правка сетапа/инспектора откатывалась после первого нажатия R.
	motor_rpm = idle_rpm
	motor_is_redline = false
	current_rpm = idle_rpm
	current_gear = 0 if manual_clutch_control else 1
	requested_gear = current_gear
	manual_mode = not automatic_transmission
	engine_stalled = false
	engine_restart_time = 0.0
	shift_notice_time = 0.0
	is_shifting = false
	_reset_camera_feel()
	need_clutch = true
	direction_request_active = false
	direction_target = 0
	delta_time = 0.0
	last_shift_delta_time = 0.0
	complete_shift_delta_time = 0.0

	for axle in axles:
		axle.rotation_split = 0.0
		axle.applied_split = 0.0
		axle.suspension_compression_left = 0.0
		axle.suspension_compression_right = 0.0

	for wheel: WheelType in wheel_array:
		wheel.surface_depth = 0.0
		wheel.surface_grip = 1.0
		wheel.surface_rolling = 1.0
		wheel.spin = 0.0
		wheel.spin_velocity_diff = 0.0
		wheel.applied_torque = 0.0
		wheel.force_vector = Vector2.ZERO
		wheel.slip_vector = Vector2.ZERO
		wheel.spring_force = 0.0
		wheel.damping_force = 0.0
		wheel.antiroll_force = 0.0
		wheel.spring_current_length = wheel.spring_length
		wheel.max_spring_length = wheel.spring_length
		wheel.previous_compression = 0.0
		wheel.local_velocity = Vector3.ZERO
		wheel._raw_local_velocity = Vector3.ZERO
		wheel.previous_velocity = Vector3.ZERO
		wheel.previous_global_position = wheel.global_position
		wheel.abs_enable_time = 0.0
		wheel.limit_spin = false
		wheel.force_raycast_update()

	g_force_offset = Vector3.ZERO
	_brake_light_level = 0.0
	_apply_brake_light_energy()
	if gravel_particles != null:
		gravel_particles.emitting = false
	_reset_action_camera()
	_apply_initial_camera_fov()
	if camera_mode != CameraMode.CHASE_3RD:
		_update_cameras(0.0)
	_rumble(0.35, gamepad_rumble_on_reset, 0.25)


## Полный рестарт заезда на линии старта (без вызова reset_provider и без
## перезагрузки сцены: сбрасывает физику, грязь, кровь, следы шин и звук).
func restart_at_spawn() -> void:
	var saved_provider := reset_provider
	reset_provider = Callable()
	reset_to_spawn()
	reset_provider = saved_provider
	driving_feedback_active = true
	shift_notice = ""
	shift_notice_time = 0.0
	steering_exponent_amount = 0.0
	is_up_shifting = false
	tcs_active = false
	stability_active = false
	stability_yaw_torque = 0.0
	stability_torque_vector = Vector3.ZERO
	_surface_roughness_value = 0.0
	_feel_time = 0.0
	_feel_local_accel = Vector3.ZERO
	_feel_yaw_rate_deg = 0.0
	_feel_lean = 0.0
	_feel_roll = 0.0
	_feel_pull = 0.0
	_feel_previous_basis = global_transform.basis
	_smoothed_slope_y = 0.0
	if gravel_particles != null:
		gravel_particles.emitting = false
		gravel_particles.restart()
	if is_instance_valid(surface_effects) and surface_effects.has_method("clear_body_dirt"):
		surface_effects.call("clear_body_dirt")
	if is_instance_valid(blood_fx) and blood_fx.has_method("clear_all"):
		blood_fx.call("clear_all")
	# Новый заезд — целая машина: вмятины, царапины и эффекты удара стираются.
	# Сброс на трассу (R, reset_to_spawn) кузов не чинит.
	if is_instance_valid(damage_visual):
		damage_visual.clear_damage()
	if is_instance_valid(impact_fx):
		impact_fx.clear()
	# Снесённые заборы и таблички встают на место, обломки убираются
	# (если это разрешено в настройке разрушения этапа).
	if is_inside_tree() and not external_control:
		get_tree().call_group("rally_breakable_props", "restore_all")
	if wipers != null and wipers.has_method("reset_wipers"):
		wipers.call("reset_wipers")
	if is_instance_valid(tire_marks) and tire_marks.has_method("clear_marks"):
		tire_marks.call("clear_marks")
	if is_instance_valid(speed_motes):
		speed_motes.emitting = false
		speed_motes.restart()
	var audio := get_node_or_null("EngineAudio")
	if audio != null and audio.has_method("reset_state"):
		audio.call("reset_state")
	if exhaust_flames != null:
		exhaust_flames.clear()


func get_average_tire_slip() -> float:
	# Скольжение одного колеса — наибольшая из осей (боковая/продольная), а не их
	# сумма: модель шины не складывает их в общий бюджет, поэтому сумма завышала
	# телеметрию вдвое и бар заноса показывал «100%» там, где скольжение ≈ 0.5.
	var total_slip: float = 0.0
	for wheel: WheelType in wheel_array:
		total_slip += maxf(absf(wheel.slip_vector.x), absf(wheel.slip_vector.y))
	return total_slip / float(maxi(1, wheel_array.size()))


## Развёрнутое покрытие колеса в словаре звука и эффектов: "gravel", "mud",
## "snow", "asphalt", "grass". `wheel.surface_kind` уже приходит из этапа
## (RoadSurface.surface_kind()), а если этап покрытие не сообщил, ключ таблиц
## GEVP ("Road"/"Dirt"/"Grass") переводится в то же имя — иначе звук получал
## "Dirt" и молча падал в «гравий» по умолчанию.
static func surface_kind_of(surface_type: String, surface_kind: String) -> String:
	var kind := surface_kind.strip_edges().to_lower()
	if not kind.is_empty():
		return kind
	var type := surface_type.strip_edges()
	if SURFACE_KIND_BY_TYPE.has(type):
		return String(SURFACE_KIND_BY_TYPE[type])
	return type.to_lower()


## Преобладающее покрытие под колёсами: "gravel", "mud", "snow",
## "asphalt" или "grass". Пустая строка — колёса сейчас в воздухе (звук и
## эффекты в этом кадре оставляют прошлую темпру, прыжок бывает на кадр).
func dominant_surface_kind() -> String:
	var counts := {}
	for wheel: WheelType in wheel_array:
		if wheel == null or not wheel.has_ground_contact():
			continue
		var kind: String = surface_kind_of(str(wheel.surface_type), String(wheel.surface_kind))
		if kind.is_empty():
			continue
		counts[kind] = int(counts.get(kind, 0)) + 1
	var best := ""
	var best_count := 0
	for kind: String in counts:
		if int(counts[kind]) > best_count:
			best = kind
			best_count = int(counts[kind])
	return best


func get_max_suspension_compression() -> float:
	var maximum: float = 0.0
	for wheel: WheelType in wheel_array:
		if wheel.spring_length > 0.0:
			var compression: float = 1.0 - wheel.spring_current_length / wheel.spring_length
			maximum = maxf(maximum, compression)
	return clampf(maximum, 0.0, 1.0)


func get_drivetrain_label() -> String:
	match drivetrain_mode:
		DrivetrainMode.AWD:
			return "AWD %d:%d" % [roundi(awd_front_torque * 100.0), roundi((1.0 - awd_front_torque) * 100.0)]
		DrivetrainMode.RWD:
			return "RWD 0:100"
		DrivetrainMode.FWD:
			return "FWD 100:0"
	return ""


func get_transmission_label() -> String:
	match transmission_mode:
		CarSetupType.Transmission.MANUAL:
			return "МКПП"
		CarSetupType.Transmission.MANUAL_CLUTCH:
			return "МКПП + СЦ"
		_:
			return "АВТО"


func get_gear_label() -> String:
	if current_gear == -1:
		return "R"
	if current_gear == 0:
		return "N"
	return str(current_gear)


func get_camera_label() -> String:
	match camera_mode:
		CameraMode.CHASE_3RD:
			return "ACTION 3RD"
		CameraMode.HOOD:
			return "КАПОТ"
		CameraMode.COCKPIT_1ST:
			return "КАБИНА"
	return ""
