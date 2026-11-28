## Опциональный PC OpenXR режим. Шлем рендерит с момента включения VR:
## в менюах показываем лобби (этап из фона титульного экрана), а в загруженном
## заезде — кабину. Экран ПК не трогаем: корневой viewport остаётся обычным,
## поэтому мышь, меню и HUD рендерятся и работают как раньше.
##
## Как это устроено (по исходникам Godot 4.x):
##  - рендер в шлем идёт из viewport'а с use_xr; стерео-viewport не рисует 2D
##    (view_count > 1), поэтому use_xr включаем НЕ на корневом viewport, а на
##    выделенном SubViewport — иначе с монитора пропадают меню и HUD;
##  - размер/стерео у такого viewport'а управляет XRServer (_check_xr_size);
##  - стерео-viewport рендерит через свою текущую камеру, поэтому XRCamera3D
##    делаем current внутри этого viewport'а — камера ПК остаётся камерой root;
##  - own_world_3d выключен: viewport видит общий мир — и лобби меню, и мир
##    заезда, где 3D живёт прямо в корневом мире.
extends Node

signal mode_changed(enabled: bool)
signal session_started

## Мир лобби для меню: тот же этап, что в фоне титульного экрана.
const LOBBY_SCENE := "res://scenes/menu/menu_stage.tscn"
## Стартовая высота глаз над полом (reference space «Local Floor») до первой
## калибровки посадки по факту трекинга.
const DEFAULT_EYE_HEIGHT := 1.6

var enabled := false
var requested := false
var interface: XRInterface
var xr_viewport: SubViewport
var rig: XROrigin3D
var head_mount: Node3D
var headset: XRCamera3D
var left: XRController3D
var right: XRController3D
var overlay: Label3D
var lobby: Node3D
var stage: Node3D
var car: RallyCar
var _pressed: Dictionary = {}
var _session_signals := false
var _seat_calibrated := false
var _default_physics_ticks := 120


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_default_physics_ticks = int(ProjectSettings.get_setting("physics/common/physics_ticks_per_second", 120))
	get_tree().scene_changed.connect(_on_scene_changed)


## Включить VR / OpenXR. OpenXR уже инициализирован при старте проекта
## (xr/openxr/enabled=true); здесь начинается сессия: выделенный viewport
## рендерит в шлем сразу, вместе с текущей сценой — не только в заезде.
func start() -> bool:
	if requested:
		return true
	interface = XRServer.find_interface("OpenXR")
	if interface == null:
		return false
	requested = true
	if not interface.is_initialized() and not interface.initialize():
		requested = false
		return false
	enabled = true
	mode_changed.emit(true)
	# OpenXR сам ведёт кадры по частоте шлема: V-Sync движка с этим конфликтует.
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	_connect_session_signals()
	_build_viewport()
	_build_rig()
	# Сессия начнётся, как только viewport начнёт рендер в шлем.
	xr_viewport.use_xr = true
	_enter_current_scene.call_deferred()
	return true


func stop() -> void:
	enabled = false
	_detach_race()
	_detach_lobby()
	requested = false
	if xr_viewport != null:
		xr_viewport.use_xr = false
		xr_viewport.queue_free()
		xr_viewport = null
	rig = null
	head_mount = null
	headset = null
	left = null
	right = null
	overlay = null
	# Restore V-Sync and the physics rate for desktop mode.
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED)
	Engine.physics_ticks_per_second = _default_physics_ticks
	_disconnect_session_signals()
	if interface != null:
		interface.uninitialize()
	interface = null
	mode_changed.emit(false)


## scene_changed не передаёт аргументов: текущую сцену берём из дерева.
func _on_scene_changed() -> void:
	if requested:
		_enter_current_scene.call_deferred()


func _enter_current_scene() -> void:
	if not requested or xr_viewport == null:
		return
	var scene: Node = get_tree().current_scene
	if scene == null:
		return
	var race_car := scene.get_node_or_null("RallyCar") as RallyCar
	if race_car != null:
		_detach_lobby()
		_attach_race(scene as Node3D, race_car)
	else:
		_attach_lobby()


# ------------------------------------------------------------------- сцены

## Заезд: шлем садится в кабину. Rig живёт под XR-viewport'ом и каждый кадр
## синхронизируется с маркером кабины — узлы сцены не трогаем.
func _attach_race(scene: Node3D, race_car: RallyCar) -> void:
	stage = scene
	car = race_car
	_seat_calibrated = false
	if head_mount != null:
		# Шлем трекается от пола: опускаем точку старта, чтобы глаза сели
		# ровно в маркер кабины. Уточняется по факту трекинга (_seat_calibrate)
		# и по кнопке рецентрирования шлема (_on_pose_recentered).
		head_mount.position = Vector3(0.0, -DEFAULT_EYE_HEIGHT, 0.0)
	car.camera_mode = RallyCar.CameraMode.COCKPIT_1ST


func _detach_race() -> void:
	stage = null
	car = null


## Меню: шлем смотрит лобби — этап с машиной из фона титульного экрана.
## Лобби держится между сменами меню и убирается при входе в заезд.
func _attach_lobby() -> void:
	stage = null
	car = null
	if head_mount != null:
		# В лобби зритель стоит: снимаем посадочную поправку из кабины.
		head_mount.position = Vector3.ZERO
		_seat_calibrated = false
	if (lobby == null or not is_instance_valid(lobby)) and ResourceLoader.exists(LOBBY_SCENE):
		var packed := ResourceLoader.load(LOBBY_SCENE) as PackedScene
		if packed != null:
			lobby = packed.instantiate() as Node3D
			if lobby != null:
				lobby.name = "VRLobby"
				xr_viewport.add_child(lobby)
				_mute_lobby_audio()
				_place_lobby_view.call_deferred()
	if is_instance_valid(overlay):
		overlay.text = "МЕНЮ — УПРАВЛЕНИЕ НА МОНИТОРЕ ПК"
	if headset != null and is_instance_valid(headset):
		# Лобби приносит свою кинематографичную камеру (menu_camera_director
		# делает make_current в _ready) — она забирает current у XR-viewport'а.
		# Возвращаем шлем, иначе рендер идёт из камеры пролёта.
		headset.make_current()


func _detach_lobby() -> void:
	if lobby != null and is_instance_valid(lobby):
		lobby.queue_free()
	lobby = null


## Лобби-дубль не должен шуметь мотором: в менюах звук не нужен. Выключаем
## сам узла двигателя (RallyEngineSound): он сам глушит и игроков, созданных
## позже, когда банк лупов догрузится.
func _mute_lobby_audio() -> void:
	for sound in lobby.find_children("*", "RallyEngineSound", true, false):
		sound.set("enabled", false)


## Позиция зрителя в лобби: сбоку и чуть позади старта машины, лицом к треку.
## Рельеф холмистый — высоту берём лучом по земле.
func _place_lobby_view() -> void:
	if rig == null or lobby == null:
		return
	# Даём физике кадр: машина лобби уже сброшена на спавн водителем.
	await get_tree().physics_frame
	if rig == null or lobby == null or not is_instance_valid(lobby) or not is_instance_valid(rig):
		return
	var menu_car := lobby.get_node_or_null("RallyCar") as Node3D
	if menu_car == null:
		return
	var t := menu_car.global_transform
	var fwd := -t.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized() if fwd.length_squared() > 0.0001 else Vector3.FORWARD
	var right := Vector3(-fwd.z, 0.0, fwd.x)
	var spot := t.origin + right * 4.5 - fwd * 8.0
	var space := rig.get_world_3d().direct_space_state
	if space != null:
		var params := PhysicsRayQueryParameters3D.create(spot + Vector3.UP * 8.0, spot + Vector3.DOWN * 12.0)
		var hit := space.intersect_ray(params)
		if not hit.is_empty():
			spot.y = float(hit["position"].y)
	rig.global_position = spot
	rig.global_transform.basis = Basis.looking_at(fwd, Vector3.UP)


# -------------------------------------------------------------- узлы XR

## Выделенный viewport под рендер в шлем. use_xr здесь, а не на корне:
## стерео-viewport не рисует 2D, и с монитора пропали бы меню и HUD.
## use_xr включаем в start() после сборки rig'а.
func _build_viewport() -> void:
	xr_viewport = SubViewport.new()
	xr_viewport.name = "XRViewport"
	# Размер и стерео этим viewport'ом управляет XRServer (_check_xr_size).
	xr_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(xr_viewport)


func _build_rig() -> void:
	rig = XROrigin3D.new()
	rig.name = "DriverXR"
	xr_viewport.add_child(rig)

	head_mount = Node3D.new()
	head_mount.name = "HeadMount"
	rig.add_child(head_mount)

	headset = XRCamera3D.new()
	headset.name = "Headset"
	headset.far = 850.0
	head_mount.add_child(headset)

	left = XRController3D.new()
	left.name = "Left"
	left.tracker = &"left_hand"
	head_mount.add_child(left)

	right = XRController3D.new()
	right.name = "Right"
	right.tracker = &"right_hand"
	head_mount.add_child(right)

	overlay = Label3D.new()
	overlay.font_size = 32
	overlay.pixel_size = 0.001
	overlay.position = Vector3(0, -0.32, -0.8)
	overlay.no_depth_test = true
	headset.add_child(overlay)

	# Стерео-viewport рендерит через свою текущую камеру: без этого шлем
	# показывает чёрный экран (is_camera(p_viewport->camera) == false).
	headset.make_current()


func _connect_session_signals() -> void:
	if interface == null or _session_signals:
		return
	interface.session_begun.connect(_on_session_begun)
	interface.session_visible.connect(_on_session_visible)
	interface.session_focussed.connect(_on_session_focused)
	interface.session_stopping.connect(_on_session_stopping)
	interface.pose_recentered.connect(_on_pose_recentered)
	_session_signals = true


func _disconnect_session_signals() -> void:
	if interface == null or not _session_signals:
		return
	interface.session_begun.disconnect(_on_session_begun)
	interface.session_visible.disconnect(_on_session_visible)
	interface.session_focussed.disconnect(_on_session_focused)
	interface.session_stopping.disconnect(_on_session_stopping)
	interface.pose_recentered.disconnect(_on_pose_recentered)
	_session_signals = false


# -------------------------------------------------------------- обработчики

func _on_session_begun() -> void:
	# OpenXR session started: match physics rate to display refresh rate
	# to avoid jittering (physics interpolation is not used).
	var rate: float = interface.get_display_refresh_rate()
	if rate > 0:
		Engine.physics_ticks_per_second = roundi(rate)
	session_started.emit()


func _on_session_visible() -> void:
	pass


func _on_session_focused() -> void:
	pass


func _on_session_stopping() -> void:
	pass


func _on_pose_recentered() -> void:
	# Игрок рецентрировал шлем: калибруем посадку заново по свежей позе.
	_seat_calibrated = false


func _process(_delta: float) -> void:
	if not enabled or stage == null or rig == null:
		return
	if not is_instance_valid(stage):
		stage = null
		return
	# Аркадные заезды пересоздают RallyCar под выбранную модель — забираем узел
	# заново, если старый исчез.
	if not is_instance_valid(car):
		car = stage.get_node_or_null("RallyCar") as RallyCar
		if car == null:
			return
	# Синхронизируем позицию и рыскание кабины: наклон головы остаётся под
	# управлением OpenXR, иначе трекинг борется с трансформом каждый кадр.
	var marker := car.cam_cockpit
	if marker == null:
		return  # нестандартная машина без маркера кабины
	var t := marker.global_transform
	rig.global_position = t.origin
	var fwd := -t.basis.z
	fwd.y = 0.0
	if fwd.length_squared() > 0.000001:
		rig.global_transform.basis = Basis.looking_at(fwd.normalized(), Vector3.UP)
	if car.camera_mode != RallyCar.CameraMode.COCKPIT_1ST:
		car.camera_mode = RallyCar.CameraMode.COCKPIT_1ST
	_seat_calibrate()
	var paused: bool = bool(stage.get("is_paused"))
	if is_instance_valid(overlay):
		overlay.text = "ПАУЗА — меню на экране ПК" if paused else "%d км/ч   %s" % [roundi(car.speed_kmh), str(car.current_gear)]
	# Godot's default OpenXR action map: triggers and primary thumbsticks.
	# Inject actions so the existing driving physics, gearbox and pause logic
	# continue to use the same input pipeline as keyboard/gamepad.
	var steer := left.get_vector2(&"primary").x if left.get_is_active() else 0.0
	_set_action(&"steer_left", steer, steer > 0.15 and not paused)
	_set_action(&"steer_right", -steer, steer < -0.15 and not paused)
	_set_action(&"throttle", right.get_float(&"trigger"), not paused)
	_set_action(&"brake", left.get_float(&"trigger"), not paused)
	_set_action(&"handbrake", left.is_button_pressed(&"grip_click"), not paused)
	_set_action(&"shift_up", right.is_button_pressed(&"primary_click"), not paused)
	_set_action(&"shift_down", left.is_button_pressed(&"primary_click"), not paused)
	_set_action(&"pause", left.is_button_pressed(&"menu_button") or right.is_button_pressed(&"menu_button"), true)
	# Head rotation is tracked; no artificial steering of the XR camera.


## Приводим нейтральную позу головы к маркеру кабины: как только OpenXR отдаёт
## высоту трекинга, сдвигаем mount на встречную величину. У пассажира глаза
## оказываются ровно там, где на ПК вид кокпита.
func _seat_calibrate() -> void:
	if _seat_calibrated or head_mount == null or headset == null:
		return
	var pose := headset.position
	if pose.length() < 0.05:
		return  # трекинг ещё не отдал позу — проверим в следующем кадре
	head_mount.position = -pose
	_seat_calibrated = true


func _set_action(action: StringName, value: Variant, allowed: bool) -> void:
	var strength: float = float(value) if value is float else (1.0 if value else 0.0)
	var down := allowed and strength > 0.15
	if down:
		Input.action_press(action, clampf(strength, 0.0, 1.0))
	elif _pressed.get(action, false):
		Input.action_release(action)
	_pressed[action] = down
