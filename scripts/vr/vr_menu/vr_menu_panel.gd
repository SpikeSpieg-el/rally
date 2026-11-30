## Игровое меню прямо в шлеме: панель перед головой с экранами главного меню,
## гаража, трассы и старта. Панель — узел scenes/vr/menu/vr_menu_panel.tscn
## под HeadMount/Headset: она едет вместе с головой, поэтому меню видно при
## любом повороте, а посадка и 6DoF рига не трогаются.
##
## Управление полностью из шлема, монитор не нужен:
##  - стик (primary) — перемещение фокуса по соседним кнопкам;
##  - луч контроллера — наведение, курок — клик;
##  - A / X — подтвердить фокус, B / Y — назад;
##  - кнопка меню — открыть или закрыть меню в заезде.
##
## В лобби меню открыто всегда. В заезде оно ставит гонку на паузу через дерево
## сцены (вся VR-часть — в автозагрузке VRMode и продолжает работать) и
## закрывает её при «Продолжить». Состояние выбора — только в RallyGame.
class_name RallyVRMenuPanel
extends Node3D

## Меню открыто или закрыто — VRMode прячет плашку и гасит управление машиной.
signal opened
signal closed
## Пользователь выбрал «Выход из VR» на главном экране.
signal exit_vr_requested

const GAME_PATH := "/root/RallyGame"
const SCREEN_MAIN := &"main"
const SCREEN_GARAGE := &"garage"
const SCREEN_TRACK := &"track"
const SCREEN_START := &"start"
## Имя узла-указателя внутри контроллера (см. vr_driver_rig.tscn).
const POINTER_NODE := "Pointer"
const ScreenBase = preload("res://scripts/vr/vr_menu/vr_menu_screen.gd")

## Настройки панели; пусто — data/vr/default_vr_menu.tres.
@export var settings: RallyVRMenuSettings = null
## Экраны, каждый — отдельная сцена. Порядок переходов: main → garage → track → start.
@export var main_screen: PackedScene = null
@export var garage_screen: PackedScene = null
@export var track_screen: PackedScene = null
@export var start_screen: PackedScene = null

@onready var _quad: MeshInstance3D = $Quad
@onready var _viewport: SubViewport = $Screen

var _cfg: RallyVRMenuSettings = null
var _open := false
var _race := false
var _current: Node = null
var _saved_pause := false
var _controllers: Array[XRController3D] = []
var _quad_size := Vector2.ONE
var _hit_controller: XRController3D = null
var _hit_pos := Vector2.ZERO
var _pressing := false
var _stick_action: StringName = &""
var _stick_timer := 0.0
var _button_state: Dictionary = {}


func _ready() -> void:
	# Меню живёт при паузе заезда: обрабатываем ввод и кадры всегда.
	process_mode = Node.PROCESS_MODE_ALWAYS
	_cfg = _settings()
	_apply_layout()
	visible = false
	_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED


## Левый и правый контроллеры рига: лучи, стик и кнопки меню. Правый — первый
## в очереди, если луч попадает в обе руки.
func bind_controllers(left: XRController3D, right: XRController3D) -> void:
	_controllers.clear()
	if right != null:
		_controllers.append(right)
	if left != null:
		_controllers.append(left)


## Режим меню: в заезде панель закрыта (кнопка меню откроет), в лобби открыта.
func set_race_mode(value: bool) -> void:
	_race = value
	if _race:
		close()
	else:
		open()


func is_open() -> bool:
	return _open


func is_race_mode() -> bool:
	return _race


func open() -> void:
	if _open:
		return
	_open = true
	_saved_pause = get_tree().paused
	if _race:
		get_tree().paused = true
	visible = true
	_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_show_screen(SCREEN_MAIN)
	opened.emit()


func close() -> void:
	if not _open:
		return
	_open = false
	_release_press()
	_stick_action = &""
	_button_state.clear()
	for controller in _controllers:
		_set_pointer(controller, 0.0)
	_clear_screen()
	visible = false
	_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	get_tree().paused = _saved_pause
	closed.emit()


func toggle() -> void:
	if _open:
		close()
	else:
		open()


func _settings() -> RallyVRMenuSettings:
	if settings != null:
		return settings
	if ResourceLoader.exists(RallyVRMenuSettings.DEFAULT_PATH):
		var loaded := ResourceLoader.load(RallyVRMenuSettings.DEFAULT_PATH) as RallyVRMenuSettings
		if loaded != null:
			return loaded
	return RallyVRMenuSettings.new()


## Размер и положение панели: перед головой, высота по пропорциям экрана.
func _apply_layout() -> void:
	var viewport_size := Vector2(_cfg.panel_viewport_size)
	var aspect := viewport_size.y / maxf(1.0, viewport_size.x)
	var mesh := _quad.mesh as QuadMesh
	if mesh == null:
		mesh = QuadMesh.new()
		_quad.mesh = mesh
	_quad_size = Vector2(_cfg.panel_width_m, _cfg.panel_width_m * aspect)
	mesh.size = _quad_size
	_viewport.size = _cfg.panel_viewport_size
	position = Vector3(0.0, _cfg.panel_height_m, -_cfg.panel_distance_m)
	var material := _quad.material_override as StandardMaterial3D
	if material != null:
		material.albedo_texture = _viewport.get_texture()


func _process(delta: float) -> void:
	# Кнопки опрашиваем всегда: кнопка меню в заезде открывает панель из закрытого
	# состояния. А A/B и стик — только когда меню открыто.
	_update_buttons()
	if not _open:
		return
	_update_pointer()
	_update_stick(delta)


# ------------------------------------------------------------------ экраны

func _show_screen(screen_id: StringName) -> void:
	var packed := _packed_for(screen_id)
	if packed == null:
		push_error("VR-меню: не задана сцена экрана «%s» в панели" % screen_id)
		return
	_clear_screen()
	var screen := packed.instantiate() as ScreenBase
	if screen == null:
		push_error("VR-меню: сцена экрана «%s» должна наследовать vr_menu_screen.gd" % screen_id)
		return
	screen.setup(_cfg, _game(), _race)
	screen.navigate_requested.connect(_show_screen)
	screen.action_requested.connect(_on_screen_action)
	_viewport.add_child(screen)
	_current = screen
	screen.on_enter()


func _packed_for(screen_id: StringName) -> PackedScene:
	match screen_id:
		SCREEN_MAIN:
			return main_screen
		SCREEN_GARAGE:
			return garage_screen
		SCREEN_TRACK:
			return track_screen
		SCREEN_START:
			return start_screen
	return null


func _clear_screen() -> void:
	if _current != null and is_instance_valid(_current):
		_current.queue_free()
	_current = null


## Действия экранов: всё, что меняет заезд или выводит из VR, идёт через панель.
func _on_screen_action(action: StringName) -> void:
	match action:
		&"resume":
			if _race:
				close()
		&"restart":
			close()
			_game_call("restart_race")
		&"main_menu":
			close()
			_game_call("goto_menu")
		&"start_race":
			# Старт асинхронный: лобби-меню остаётся на экране до смены сцены.
			_game_call("clear_marathon")
			_game_call("start_race")
		&"exit_vr":
			exit_vr_requested.emit()


func _game() -> Node:
	return get_node_or_null(GAME_PATH)


func _game_call(method: String) -> void:
	var game := _game()
	if game != null and game.has_method(method):
		game.call(method)


# ------------------------------------------------------------- указатель

## Пересечение луча контроллера с плоскостью панели. Попадание — только с
## лицевой стороны (нормаль панели смотрит на голову).
func _ray_hit(controller: XRController3D) -> Dictionary:
	var origin := controller.global_position
	var dir := -controller.global_basis.z
	var normal := _quad.global_basis.z
	var facing := dir.dot(normal)
	if facing >= 0.0:
		return {}
	var distance := (_quad.global_position - origin).dot(normal) / facing
	if distance <= 0.0 or distance > _cfg.pointer_length_m:
		return {}
	var local := _quad.global_transform.affine_inverse() * (origin + dir * distance)
	if absf(local.x) > _quad_size.x * 0.5 or absf(local.y) > _quad_size.y * 0.5:
		return {}
	var uv := Vector2(local.x / _quad_size.x + 0.5, 0.5 - local.y / _quad_size.y)
	return {"distance": distance, "pos": uv * Vector2(_viewport.size)}


func _update_pointer() -> void:
	var chosen: XRController3D = null
	var chosen_hit: Dictionary = {}
	for controller in _controllers:
		if not controller.get_is_active():
			_set_pointer(controller, 0.0)
			continue
		var hit := _ray_hit(controller)
		if hit.is_empty():
			_set_pointer(controller, _cfg.pointer_length_m)
			continue
		_set_pointer(controller, float(hit["distance"]))
		if chosen == null or _prefers(controller, chosen):
			chosen = controller
			chosen_hit = hit
	if chosen != null:
		_hit_controller = chosen
		_hit_pos = chosen_hit["pos"]
		_push_motion(_hit_pos)
	var trigger_down := chosen != null and _is_trigger_down(chosen)
	if trigger_down and not _pressing:
		_pressing = true
		_push_click(_hit_pos, true)
	elif not trigger_down and _pressing:
		_release_press()


## Какой луч вести: во время нажатия — тот же контроллер, иначе тот, где курок нажат.
func _prefers(candidate: XRController3D, current: XRController3D) -> bool:
	if _pressing:
		return candidate == _hit_controller
	return _is_trigger_down(candidate) and not _is_trigger_down(current)


func _is_trigger_down(controller: XRController3D) -> bool:
	return controller.get_float(_cfg.trigger_input) >= _cfg.trigger_click_threshold


func _release_press() -> void:
	if _pressing:
		_pressing = false
		_push_click(_hit_pos, false)


## Луч контроллера: узел Pointer (цилиндр рига высотой 1 м вдоль Y) поворачивается
## на 90° по X и растягивается до длины length вдоль -Z от контроллера.
func _set_pointer(controller: XRController3D, length: float) -> void:
	var pointer := controller.get_node_or_null(POINTER_NODE) as Node3D
	if pointer == null:
		return
	pointer.visible = _open and controller.get_is_active()
	var shown := maxf(length, 0.01)
	var laid := Basis(Vector3.RIGHT, deg_to_rad(90.0)) * Basis.from_scale(Vector3(1.0, shown, 1.0))
	pointer.transform = Transform3D(laid, Vector3(0.0, 0.0, -shown * 0.5))


func _push_motion(pos: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = pos
	event.global_position = pos
	# У MouseButtonMask нет члена «none» в 4.7: пустая маска — это 0.
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if _pressing else 0
	_viewport.push_input(event, true)


func _push_click(pos: Vector2, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.position = pos
	event.global_position = pos
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
	_viewport.push_input(event, true)


# ------------------------------------------------------ стик и кнопки

## Стик двигает фокус: первый шаг сразу, затем повтор с паузой и интервалом.
func _update_stick(delta: float) -> void:
	var stick := Vector2.ZERO
	for controller in _controllers:
		if controller.get_is_active():
			var value := controller.get_vector2(_cfg.nav_stick_input)
			if value.length() > stick.length():
				stick = value
	var action := _stick_direction(stick)
	if action == &"":
		_stick_action = &""
		_stick_timer = 0.0
		return
	if action != _stick_action:
		_stick_action = action
		_stick_timer = _cfg.stick_repeat_delay
		_send_action(action)
		return
	_stick_timer -= delta
	if _stick_timer <= 0.0:
		_stick_timer = _cfg.stick_repeat_interval
		_send_action(action)


func _stick_direction(stick: Vector2) -> StringName:
	if stick.length() < _cfg.stick_threshold:
		return &""
	if absf(stick.x) >= absf(stick.y):
		return &"ui_right" if stick.x > 0.0 else &"ui_left"
	return &"ui_up" if stick.y > 0.0 else &"ui_down"


func _update_buttons() -> void:
	# Фронты читаем всегда, чтобы A/B, удерживаемые при открытии, не стреляли
	# лишний раз; действия шлют только открытому меню.
	var accept := _rising(&"accept", _any_button(_cfg.accept_input))
	var back := _rising(&"back", _any_button(_cfg.back_input))
	var menu := _rising(&"menu", _any_button(_cfg.menu_input))
	if _open:
		if accept:
			_send_action(&"ui_accept")
		if back:
			_send_action(&"ui_cancel")
	if menu and _race:
		toggle()


func _any_button(button: StringName) -> bool:
	for controller in _controllers:
		if controller.get_is_active() and controller.is_button_pressed(button):
			return true
	return false


## Фронт нажатия: true только в кадр, когда кнопка стала нажатой.
func _rising(key: StringName, down: bool) -> bool:
	var was: bool = _button_state.get(key, false)
	_button_state[key] = down
	return down and not was


## Действие Godot (ui_*) в окно меню: нажатие и отпускание в одном кадре.
func _send_action(action: StringName) -> void:
	for pressed in [true, false]:
		var event := InputEventAction.new()
		event.action = action
		event.pressed = pressed
		event.strength = 1.0 if pressed else 0.0
		_viewport.push_input(event, true)
