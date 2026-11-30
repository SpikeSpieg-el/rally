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
##
## Настройка — через инспектор и сцены, не кодом (docs/AGENTS_DATA_DRIVEN_RU.md):
##  - автозагрузка теперь сцена scenes/vr/vr_mode.tscn: корень с этим скриптом,
##    под ним XRViewport (SubViewport, UPDATE_DISABLED до включения VR) и риг
##    DriverXR — инстанс scenes/vr/vr_driver_rig.tscn (XROrigin3D, HeadMount,
##    Headset, Overlay, SeatDebug, контроллеры);
##  - все числа — посадка, камера шлема, зритель лобби, рендер и качество
##    картинки, плашка, пороги ввода, отладка — в ресурсе RallyVRDebugSettings,
##    файл data/vr/default_vr_debug.tres, поле **Debug Settings** узла DriverXR.
## Игровое меню (главное, гараж, трасса, старт) — в шлеме: панель RallyVRMenuPanel
## под головой, управление стиком, лучом и кнопками контроллера.
extends Node

signal mode_changed(enabled: bool)
signal session_started

## Мир лобби для меню: тот же этап, что в фоне титульного экрана.
const LOBBY_SCENE := "res://scenes/menu/menu_stage.tscn"
## Период обновления панели отладки в шлеме, с (внутренняя каденция, не настройка).
const DEBUG_REFRESH := 0.25

var enabled := false
var requested := false
var interface: XRInterface
var xr_viewport: SubViewport
var rig: RallyVRDriverRig
var head_mount: Node3D
var headset: XRCamera3D
var left: XRController3D
var right: XRController3D
var overlay: Label3D
var debug_info: Label3D
var seat_marker: MeshInstance3D
var lobby: Node3D
var stage: Node3D
var car: RallyCar
## Игровое меню в шлеме (узел MenuPanel в риге): лобби — открыто, заезд — по кнопке меню.
var menu: RallyVRMenuPanel
var _pressed: Dictionary = {}
## Сглаженная ориентация рига («корпус за машиной»): догоняет машину с ограничением.
var _body_basis := Basis.IDENTITY
var _body_ready := false
var _session_signals := false
var _default_physics_ticks := 120
var _debug_accum := 0.0
## Посадка водителя: SETTLING — ждём устойчивую позу (или таймаут),
## SEATED — зафиксирована по позе трекинга, LOCKED — жёсткая фиксация глаз
## в маркере кабины (позиция шлема компенсируется целиком, каждый кадр).
enum SeatState { SETTLING, SEATED, LOCKED }
var _seat_state: SeatState = SeatState.SETTLING
## Поза, по которой зафиксирована посадка (SEATED): позиция рига считается от
## неё, поэтому правка seat_offset в инспекторе применяется без перекалибровки.
var _seat_locked_pose := Vector3.ZERO
## Поза, от которой копится окно устойчивости калибровки; ZERO — окна нет.
var _settle_pose := Vector3.ZERO
## Сколько секунд поза стоит на месте с начала окна устойчивости.
var _settle_time := 0.0
## Сколько секунд длится текущая попытка калибровки (с входа в SETTLING):
## по нему работает запасной таймаут seat_calibration_timeout.
var _settle_total := 0.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_default_physics_ticks = int(
			ProjectSettings.get_setting("physics/common/physics_ticks_per_second", 120))
	get_tree().scene_changed.connect(_on_scene_changed)
	# Viewport и риг — статичные узлы сцены scenes/vr/vr_mode.tscn.
	xr_viewport = get_node_or_null("XRViewport") as SubViewport
	rig = get_node_or_null("XRViewport/DriverXR") as RallyVRDriverRig
	_bind_rig_nodes()


## Пульт VR: ресурс берём у рига (поле **Debug Settings** в scenes/vr/vr_mode.tscn),
## пусто — data/vr/default_vr_debug.tres.
func s_settings() -> RallyVRDebugSettings:
	if rig != null:
		return rig.s_settings()
	if ResourceLoader.exists(RallyVRDebugSettings.DEFAULT_PATH):
		return load(RallyVRDebugSettings.DEFAULT_PATH) as RallyVRDebugSettings
	return RallyVRDebugSettings.new()


## Включить VR / OpenXR. OpenXR уже инициализирован при старте проекта
## (xr/openxr/enabled=true); здесь начинается сессия: выделенный viewport
## рендерит в шлем сразу, вместе с текущей сценой — не только в заезде.
func start() -> bool:
	if requested:
		return true
	interface = XRServer.find_interface("OpenXR")
	if interface == null:
		return false
	if xr_viewport == null:
		push_error("VRMode: в сцене scenes/vr/vr_mode.tscn нет узла XRViewport")
		return false
	requested = true
	# Множитель разрешения должен быть выставлен ДО initialize (так требует
	# OpenXRInterface.render_target_size_multiplier).
	_apply_render_settings()
	if not interface.is_initialized() and not interface.initialize():
		requested = false
		return false
	enabled = true
	mode_changed.emit(true)
	# OpenXR сам ведёт кадры по частоте шлема: V-Sync движка с этим конфликтует.
	if s_settings().disable_vsync:
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	# Foveation доступно только после initialize (свойство OpenXRInterface).
	_apply_foveation()
	# use_xr включаем последним: сессия начнётся, как только viewport начнёт
	# рендер в шлем.
	xr_viewport.use_xr = true
	_enter_current_scene.call_deferred()
	return true


func stop() -> void:
	enabled = false
	if menu != null:
		menu.close()
	_detach_race()
	_detach_lobby()
	requested = false
	if xr_viewport != null:
		xr_viewport.use_xr = false
		# Риг и viewport живут в сцене автозагрузки — не удаляем их, только
		# выключаем рендер в шлем до следующего включения VR.
		xr_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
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
	_seat_reset()
	if head_mount != null:
		# HeadMount — только держатель камеры и плашки. OpenXR в Godot 4.7
		# рисует кадр не от XRCamera3D, а от XROrigin3D (XRServer.world_origin),
		# поэтому посадку компенсируем в риге (_update_seat), а mount держим
		# нулевым. Иначе сдвиг mount в кадр не попадает и глаза остаются на
		# высоте трекинга над маркером — «камера на крыше».
		head_mount.position = Vector3.ZERO
	if menu != null:
		menu.set_race_mode(true)
	if rig != null and race_car.cam_cockpit != null:
		# Стартовая оценка до первого кадра _process: глаза на default_eye_height
		# над маркером, дальше _update_seat уточняет по трекингу.
		# Корпус ставится сразу, без сглаживания: первый кадр заезда не догоняет.
		_body_ready = false
		_drive_rig(race_car.cam_cockpit.global_transform, 0.0)
		rig.global_position = race_car.cam_cockpit.global_position \
				+ rig.global_transform.basis * (s_settings().seat_offset - _seat_initial_pose())
	if headset != null and is_instance_valid(headset):
		# Лобби приносит свою кинокамеру и забирает current у XR-viewport'а.
		# В заезде камерой шлема должен рендерить именно XRCamera3D, иначе
		# стерео-кадр не соберётся или пойдёт из чужой камеры.
		headset.make_current()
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
		# Риг (XROrigin3D) уже стоит на земле в _place_lobby_view, глаза
		# поднимаются на высоту трекинга над ним.
		head_mount.position = Vector3.ZERO
		_seat_reset()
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
		overlay.text = s_settings().overlay_menu_text
	if menu != null:
		# В лобби меню в шлеме открыто всегда: без него выбрать нечего.
		menu.set_race_mode(false)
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


## Позиция зрителя в лобби: сбоку и чуть позади старта машины, лицом к треку
## (смещения — в настройках, группа «Зритель в лобби»). Рельеф холмистый —
## высоту берём лучом по земле.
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
	var s := s_settings()
	var fwd := _flat_forward(menu_car.global_transform)
	var spot := _lobby_spot(menu_car.global_transform, fwd, s)
	rig.global_position = _snap_to_ground(spot, s)
	var basis := Basis.looking_at(fwd, Vector3.UP)
	if s.lobby_yaw_offset_deg != 0.0:
		basis = basis.rotated(Vector3.UP, deg_to_rad(s.lobby_yaw_offset_deg))
	rig.global_transform.basis = basis


## Горизонтальное «вперёд» машины без наклона: смотрим вдоль хода, не вдоль носа.
func _flat_forward(car_transform: Transform3D) -> Vector3:
	var fwd := -car_transform.basis.z
	fwd.y = 0.0
	return fwd.normalized() if fwd.length_squared() > 0.0001 else Vector3.FORWARD


## Точка зрителя: сбоку и позади машины, числа — из настроек лобби.
func _lobby_spot(car_transform: Transform3D, fwd: Vector3, s: RallyVRDebugSettings) -> Vector3:
	var side := Vector3(-fwd.z, 0.0, fwd.x)
	return car_transform.origin + side * s.lobby_side_offset - fwd * s.lobby_back_offset


## Ставим точку на рельеф лучом по земле (параметры луча — из настроек лобби).
func _snap_to_ground(spot: Vector3, s: RallyVRDebugSettings) -> Vector3:
	var space := rig.get_world_3d().direct_space_state
	if space == null:
		return spot
	var params := PhysicsRayQueryParameters3D.create(
			spot + Vector3.UP * s.lobby_ground_ray_up,
			spot + Vector3.DOWN * s.lobby_ground_ray_down)
	var hit := space.intersect_ray(params)
	if hit.is_empty():
		return spot
	var grounded := spot
	grounded.y = float(hit["position"].y)
	return grounded


# -------------------------------------------------------------- узлы XR

## Узлы rig'а живут в сцене scenes/vr/vr_driver_rig.tscn (инстанс под
## XRViewport в scenes/vr/vr_mode.tscn) — привязываем ссылки по именам.
func _bind_rig_nodes() -> void:
	if rig == null:
		push_error("VRMode: в сцене scenes/vr/vr_mode.tscn нет узла XRViewport/DriverXR")
		return
	head_mount = rig.get_node_or_null("HeadMount") as Node3D
	headset = rig.get_node_or_null("HeadMount/Headset") as XRCamera3D
	overlay = rig.get_node_or_null("HeadMount/Headset/Overlay") as Label3D
	debug_info = rig.get_node_or_null("HeadMount/Headset/DebugInfo") as Label3D
	seat_marker = rig.get_node_or_null("SeatDebug") as MeshInstance3D
	left = rig.get_node_or_null("Left") as XRController3D
	right = rig.get_node_or_null("Right") as XRController3D
	menu = rig.get_node_or_null("HeadMount/Headset/MenuPanel") as RallyVRMenuPanel
	if menu != null:
		menu.bind_controllers(left, right)
		menu.opened.connect(_on_menu_toggled)
		menu.closed.connect(_on_menu_toggled)
		menu.exit_vr_requested.connect(_on_menu_exit_requested)
	else:
		push_error("VRMode: в scenes/vr/vr_driver_rig.tscn нет HeadMount/Headset/MenuPanel — меню в шлеме не откроется.")
	if head_mount == null or headset == null:
		# HeadMount — родитель Headset/Overlay/DebugInfo. Без него нет камеры
		# шлема и плашки; посадка теперь живёт в риге (XROrigin3D), поэтому её
		# отсутствие само по себе «крышу» не вызывает, но VR-слой не соберётся.
		push_error("VRMode: в scenes/vr/vr_driver_rig.tscn нет узла HeadMount с Headset (XRCamera3D), Overlay и DebugInfo внутри — шлем и плашка не заработают. Верните узел HeadMount в rig-сцену.")
	elif overlay == null:
		push_error("VRMode: в scenes/vr/vr_driver_rig.tscn нет HeadMount/Headset/Overlay — плашка со скоростью в шлеме не будет обновляться.")


## Применяем VR-настройки к ригу (камера шлема, плашка, отладка) и к качеству
## стерео-рендера: масштаб мира, MSAA, дебандинг, множитель разрешения.
## Вызывается ДО initialize(): OpenXRInterface.render_target_size_multiplier
## обязан быть выставлен до старта сессии, поэтому смена render_scale требует
## выключить и включить VR.
func _apply_render_settings() -> void:
	var s := s_settings()
	if rig != null:
		rig.apply_settings()
	XRServer.world_scale = s.world_scale
	if xr_viewport != null:
		# Размер и стерео этим viewport'ом управляет XRServer (_check_xr_size),
		# мы задаём только режим обновления и качество картинки.
		xr_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		# int из ресурса приводим к енаму явно, иначе INT_AS_ENUM_WITHOUT_CAST.
		xr_viewport.msaa_3d = s.msaa as Viewport.MSAA
		xr_viewport.use_debanding = s.debanding
	if interface == null:
		return
	if "render_target_size_multiplier" in interface:
		interface.set("render_target_size_multiplier", s.render_scale)


## Foveation (фиксация периферии) — свойство OpenXRInterface, доступное только
## после initialize(): применяется сразу после старта сессии. -1 — не трогать,
## работают настройки проекта (Project Settings → XR → Foveation).
func _apply_foveation() -> void:
	if interface == null:
		return
	var s := s_settings()
	if s.foveation_level_override >= 0 and "foveation_level" in interface:
		interface.set("foveation_level", s.foveation_level_override)
	if s.foveation_dynamic_override >= 0 and "foveation_dynamic" in interface:
		interface.set("foveation_dynamic", s.foveation_dynamic_override > 0)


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
	if rate > 0 and s_settings().sync_physics_to_refresh:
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
	_seat_reset()


## Посадка начинается заново: смена сцены, рецентр шлема или правка режима
## автокалибровки в инспекторе. Режим берём из текущих настроек: правка
## применяются сразу, не дожидаясь следующего заезда.
func _seat_reset() -> void:
	_seat_state = SeatState.LOCKED if not s_settings().auto_seat_calibration \
			else SeatState.SETTLING
	_seat_locked_pose = Vector3.ZERO
	_settle_pose = Vector3.ZERO
	_settle_time = 0.0
	_settle_total = 0.0


func _process(delta: float) -> void:
	if not enabled or stage == null or rig == null:
		return
	if not is_instance_valid(stage) or not stage.is_inside_tree():
		# Смена сцены: старый заезд уже вынут из дерева, но ещё не освобождён.
		# Трансформы недоступны (get_global_transform ругается в консоль) —
		# ждём deferred-перепривязку из _enter_current_scene.
		stage = null
		return
	var s := s_settings()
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
	_drive_rig(t, delta)
	if car.camera_mode != RallyCar.CameraMode.COCKPIT_1ST:
		car.camera_mode = RallyCar.CameraMode.COCKPIT_1ST
	_update_seat(delta, s, t.origin)
	if seat_marker != null and is_instance_valid(seat_marker):
		# Красный шар — точка глаз в координатах рига. В заезде риг стоит так,
		# что эта точка попадает в маркер кабины (CamCockpit) + seat_offset.
		# Обновляем каждый кадр: правка seat_offset в инспекторе видна сразу.
		seat_marker.position = s.seat_offset
	var paused: bool = bool(stage.get("is_paused"))
	if is_instance_valid(overlay):
		var speed_text: String = s.overlay_speed_text % [roundi(car.speed_kmh), str(car.current_gear)]
		overlay.text = s.overlay_pause_text if paused else speed_text
	_update_debug_overlay(s, delta)
	# Godot's default OpenXR action map: triggers and primary thumbsticks.
	# Inject actions so the existing driving physics and gearbox keep using the
	# same input pipeline as keyboard/gamepad. Открытое меню в шлеме (и пауза)
	# гасит управление: стик двигает фокус меню, а не руль. Кнопку меню
	# обрабатывает само меню (RallyVRMenuPanel): пауза заезда — его же.
	if left == null or right == null:
		return
	var driving := not paused and not _menu_open()
	var steer := left.get_vector2(&"primary").x if left.get_is_active() else 0.0
	_set_action(&"steer_left", steer, steer > s.steer_deadzone and driving)
	_set_action(&"steer_right", -steer, steer < -s.steer_deadzone and driving)
	_set_action(&"throttle", right.get_float(&"trigger"), driving)
	_set_action(&"brake", left.get_float(&"trigger"), driving)
	_set_action(&"handbrake", left.is_button_pressed(&"grip_click"), driving)
	_set_action(&"shift_up", right.is_button_pressed(&"primary_click"), driving)
	_set_action(&"shift_down", left.is_button_pressed(&"primary_click"), driving)
	# Head rotation is tracked; no artificial steering of the XR camera.


## Панель отладки в шлеме: FPS шлема, частота обновления, размер кадра рендера
## и статус посадки. Видна только при debug_overlay — подбирать render_scale
## и проверять посадку без логов.
func _update_debug_overlay(s: RallyVRDebugSettings, delta: float) -> void:
	if debug_info == null or not is_instance_valid(debug_info):
		return
	debug_info.visible = s.debug_overlay
	if not s.debug_overlay:
		return
	_debug_accum += delta
	if _debug_accum < DEBUG_REFRESH:
		return
	_debug_accum = 0.0
	var refresh: float = 0.0
	var frame := Vector2i.ZERO
	if interface != null:
		refresh = interface.get_display_refresh_rate()
		frame = interface.get_render_target_size()
	var frame_status: String = _seat_status(s)
	debug_info.text = s.overlay_debug_text % [
		Engine.get_frames_per_second(), refresh, frame.x, frame.y, frame_status,
	]


## Статус посадки для панели отладки: ждём позу, копим окно или уже сидим.
func _seat_status(s: RallyVRDebugSettings) -> String:
	if _seat_state != SeatState.SETTLING:
		return s.debug_seat_done
	if _settle_pose != Vector3.ZERO:
		return s.debug_seat_settling
	return s.debug_seat_wait


## Приводим нейтральную позу головы к маркеру кабины — каждый кадр, из
## текущих настроек: правка «Посадки водителя» в инспекторе или в файле
## ресурса применяется сразу, посреди заезда, без перезапуска.
##
## Три состояния (SeatState):
##  - SETTLING (автокалибровка включена): глаза стоят ровно в маркере кабины
##    (плюс seat_offset), а rig ждёт, пока поза шлема простоит
##    seat_settle_time на месте, — и фиксирует её как опорную. Окно
##    обязательно: рантаймы вроде Virtual Desktop отдают первую позу
##    «разогревом» — одноразовая фиксация по маленькой позе сажала камеру
##    над кабиной («крыша» вместо первого лица). Если за
##    seat_calibration_timeout устойчивой позы так и не было (езда, тряска),
##    посадка фиксируется по текущей позе — глаза гарантированно в маркере
##    кабины;
##  - SEATED: rig = маркер - зафиксированная поза + seat_offset, каждый кадр —
##    правка seat_offset видна сразу, трекинг после фиксации естественный
##    и полный 6DoF: глаза = маркер + (текущая поза − зафиксированная),
##    поэтому наклон головы к рулю, вбок и вверх двигает глаза на то же
##    расстояние — это и есть режим вождения по умолчанию;
##  - LOCKED (автокалибровка выключена): rig = маркер - текущая поза +
##    seat_offset каждый кадр — глаза ровно в маркере плюс seat_offset при любой
##    кривой позе рантайма («крыша» и «подпол» невозможны), вращение головы
##    работает, а перемещения головы компенсируются целиком (камера на
##    шарнире: к рулю не приблизиться). Аварийный режим, не для вождения.
##
## Компенсация всегда в XROrigin3D (rig), а не в HeadMount: XR-рендер Godot 4.7
## собирает кадр как world_origin * поза шлема (RendererSceneCull::render_camera),
## а world_origin — это и есть трансформ XROrigin3D. Сдвиг HeadMount в кадр не
## попадает вообще, поэтому глаза оставались на высоте трекинга над маркером.
func _update_seat(delta: float, s: RallyVRDebugSettings, marker_origin: Vector3) -> void:
	if head_mount == null or headset == null or rig == null:
		return
	# Режим правится в инспекторе на лету — переключаем состояние сразу.
	if not s.auto_seat_calibration and _seat_state != SeatState.LOCKED:
		_seat_state = SeatState.LOCKED
	elif s.auto_seat_calibration and _seat_state == SeatState.LOCKED:
		_seat_state = SeatState.SETTLING
		_settle_pose = Vector3.ZERO
		_settle_time = 0.0
		_settle_total = 0.0
	var head_pose := headset.position
	match _seat_state:
		SeatState.SETTLING:
			_settle_total += delta
			if s.seat_calibration_timeout > 0.0 \
					and _settle_total >= s.seat_calibration_timeout:
				# Устойчивой позы не дождались: садимся по тому, что отдал
				# трекинг, — глаза всё равно оказываются в маркере кабины.
				if head_pose.length() >= s.seat_min_pose_length:
					_seat_lock_pose(head_pose)
				else:
					# Трекинга нет вовсе: жёсткая фиксация без трекинга.
					_seat_state = SeatState.LOCKED
			elif head_pose.length() < s.seat_min_pose_length:
				# Трекинг ещё не отдал позу — окно устойчивости не копим.
				_settle_pose = Vector3.ZERO
			elif _settle_pose == Vector3.ZERO \
					or head_pose.distance_to(_settle_pose) > s.seat_settle_tolerance:
				# Поза поехала (разогрев рантайма, игрок двигается): окно заново.
				_settle_pose = head_pose
				_settle_time = 0.0
			elif _settle_time + delta >= s.seat_settle_time:
				_seat_lock_pose(head_pose)
			else:
				_settle_time += delta
		_:
			pass
	# Применяем посадку каждый кадр из ТЕКУЩИХ настроек — правка seat_offset,
	# режимов и таймаута в инспекторе видна сразу, включая кадр фиксации.
	# OpenXR прибавит к позиции рига позу шлема, поэтому:
	#   глаза = rig + поза  =>  rig = маркер - поза + seat_offset.
	var seat_pose := _seat_initial_pose()
	match _seat_state:
		SeatState.LOCKED:
			# Глаза ровно в маркере плюс seat_offset при любой кривой позе.
			seat_pose = head_pose
		SeatState.SEATED:
			# Посадка зафиксирована по позе, трекинг дальше естественный.
			seat_pose = _seat_locked_pose
		SeatState.SETTLING:
			# Пока трекинг не отдал позу (первые кадры) — rig держит стартовую
			# высоту глаз из настроек. Как только поза пришла, глаза встают
			# ровно в маркер кабины: посадка не зависит от оценки
			# default_eye_height (она может врать на полметра), а после
			# фиксации (SEATED) голова трекается целиком.
			if head_pose.length() >= s.seat_min_pose_length:
				seat_pose = head_pose
	rig.global_position = marker_origin \
			+ rig.global_transform.basis * (s.seat_offset - seat_pose)


## Ставим риг в точку кабины и поворачиваем по машине. Курс (рыскание) — всегда.
## Крен и тангаж кузова — «корпус за машиной»: лишь доля от реального наклона,
## с пределом и сглаживанием (настройки «Корпус водителя»). Раньше риг брал
## только горизонтальный курс, и при перевороте машина «вращалась вокруг
## неподвижной головы»; полный крен без предела — укачивает, поэтому доля.
## Голова трекается OpenXR поверх риг-трансформа и посадка не меняется: глаза
## по-прежнему rig + поза = маркер + seat_offset (см. _update_seat).
## Этот трансформ OpenXR берёт как XRServer.world_origin, поэтому он и задаёт кадр.
func _drive_rig(marker_transform: Transform3D, delta: float) -> void:
	var s := s_settings()
	var course := Basis.looking_at(_flat_forward(marker_transform), Vector3.UP)
	var frame := course
	if s.seat_yaw_offset_deg != 0.0:
		frame = Basis(Vector3.UP, deg_to_rad(s.seat_yaw_offset_deg)) * course
	var target := frame
	if s.body_follow_enabled:
		target = frame * _body_tilt(marker_transform.basis, course, s)
	if not _body_ready or delta <= 0.0:
		_body_basis = target
		_body_ready = true
	else:
		var weight := 1.0 - exp(-s.body_follow_response * delta)
		_body_basis = _body_basis.slerp(target, weight)
	rig.global_transform = Transform3D(_body_basis.orthonormalized(), marker_transform.origin)


## Доля крена и тангажа кузова относительно курса (course — горизонтальный базис
## без наклона). Углы берём из направления «верха» и «носа» машины в системе
## курса: atan2 не имеет особенности при перевороте, поэтому вверх ногами тоже
## работает. Каждый угол умножается на долю из настроек и режется пределом.
func _body_tilt(car_basis: Basis, course: Basis, s: RallyVRDebugSettings) -> Basis:
	var local := course.inverse() * car_basis.orthonormalized()
	var up_local := local.y
	var nose_local := -local.z
	var roll := atan2(-up_local.x, up_local.y)
	var pitch := atan2(nose_local.y, -nose_local.z)
	var limit := deg_to_rad(s.body_follow_max_deg)
	var roll_out := clampf(roll * s.body_follow_roll, -limit, limit)
	var pitch_out := clampf(pitch * s.body_follow_pitch, -limit, limit)
	# EulerOrder живёт в @GlobalScope: у Basis нет члена EULER_ORDER_*.
	return Basis.from_euler(Vector3(pitch_out, 0.0, roll_out), EULER_ORDER_YXZ)


## Фиксация посадки по позе: глаза встают в маркер кабины плюс seat_offset.
func _seat_lock_pose(pose: Vector3) -> void:
	_seat_locked_pose = pose
	_seat_state = SeatState.SEATED
	_settle_pose = Vector3.ZERO
	_settle_time = 0.0
	_settle_total = 0.0


## Стартовая поза глаз до первой калибровки: высота глаз из настроек
## (seat_offset прибавляется отдельно при расчёте позиции рига).
func _seat_initial_pose() -> Vector3:
	return Vector3.UP * s_settings().default_eye_height


func _menu_open() -> bool:
	return menu != null and menu.is_open()


## Меню открылось или закрылось: плашка скорости под ним не нужна.
func _on_menu_toggled() -> void:
	if is_instance_valid(overlay):
		overlay.visible = not _menu_open()


func _on_menu_exit_requested() -> void:
	stop()


func _set_action(action: StringName, value: Variant, allowed: bool) -> void:
	var strength: float = float(value) if value is float else (1.0 if value else 0.0)
	var down := allowed and strength > s_settings().action_threshold
	if down:
		Input.action_press(action, clampf(strength, 0.0, 1.0))
	elif _pressed.get(action, false):
		Input.action_release(action)
	_pressed[action] = down
