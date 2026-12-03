## Вся разметка, стили и настройки фона лежат в title_screen.tscn.
##
## СТАРТ открывает 3D-гараж прямо поверх титульника: сначала выбор трассы со
## всеми настройками заезда, потом машина. Промежуточного экрана меню больше
## нет (см. README «Быстрый старт»), НАЗАД в гараже возвращает на титульник.
extends Control

const GameConfigType = preload("res://scripts/data/rally_game_config.gd")
const TrackConfigType = preload("res://scripts/data/rally_track_config.gd")
const TrackGenerator = preload("res://scripts/track_generator.gd")
const CarSetupType = preload("res://scripts/data/rally_car_setup.gd")
const GarageScene = preload("res://scenes/garage_menu.tscn")
const InputSettings = preload("res://scripts/ui/input_settings.gd")
const UiThemeType = preload("res://scripts/data/rally_ui_theme.gd")
const LayoutType = preload("res://scripts/ui/rally_screen_layout.gd")
@export_range(320, 1920, 10) var preview_max_width := 960
@export_range(180, 1080, 10) var preview_max_height := 540
@export_range(5.0, 60.0, 1.0, "suffix:fps") var preview_fps := 30.0
## Web/mobile: фон-заставка обновляется реже и рендерится мельче. Это фон под
## затемнением, а не игровой кадр: 12 FPS и 720×405 неотличимы от 30 FPS,
## но стоят в 2–4 раза дешевле.
const LOW_POWER_PREVIEW_FPS := 12.0
const LOW_POWER_PREVIEW_WIDTH := 720
const LOW_POWER_PREVIEW_HEIGHT := 405
@onready var world_viewport: SubViewport = $WorldViewport
@onready var preview: TextureRect = $Preview
@onready var driver = $WorldViewport/MenuStage/Driver
@onready var start_button: Button = $Menu/Column/Actions/StartButton
@onready var testpad_button: Button = $Menu/Column/Actions/TestPadButton
@onready var settings_button: Button = $Menu/Column/Actions/SettingsButton
@onready var quit_button: Button = $Menu/Column/Actions/QuitButton
var input_settings = null
var vr_button: Button
## Гараж поверх титульника: открывается кнопкой СТАРТ, НАЗАД закрывает.
var garage = null
var config: GameConfigType = null
## Машина, выбранная в гараже: индекс в списке сетапов текущей машины.
var selected_setup: int = 0
var _preview_clock := 0.0
## Размеры шрифтов и высоты кнопок из .tscn: от них считаем крупность для телефона.
var _title_base_size: int = 104
var _button_base_sizes: Dictionary = {}
var _button_base_heights: Dictionary = {}
var _ui_theme: UiThemeType = null


func _ready() -> void:
	get_tree().paused = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	preview.texture = world_viewport.get_texture()
	# Браузер/телефон: фон-заставка — это целый 3D-мир. На телефоне он
	# отъедает кадры у меню, а меню всё равно перекрывает его затемнением.
	# Режем частоту обновления (фон живой, но дешевле) и размер рендера.
	if OS.has_feature("web") or OS.has_feature("mobile"):
		preview_fps = minf(preview_fps, LOW_POWER_PREVIEW_FPS)
		preview_max_width = mini(preview_max_width, LOW_POWER_PREVIEW_WIDTH)
		preview_max_height = mini(preview_max_height, LOW_POWER_PREVIEW_HEIGHT)
	_ui_theme = _load_ui_theme()
	_cache_button_sizes()
	_apply_ui_scale()
	_resize_preview()
	get_viewport().size_changed.connect(_on_viewport_resized)
	start_button.pressed.connect(_open_tracks)
	testpad_button.pressed.connect(_open_test_polygon)
	settings_button.pressed.connect(_open_settings)
	quit_button.pressed.connect(get_tree().quit)
	for button in [start_button, testpad_button, settings_button, quit_button]:
		button.mouse_entered.connect(button.grab_focus)
	# Кнопка есть только тогда, когда полигон прописан в конфиге игры.
	var game: Node = _game()
	testpad_button.visible = game != null and bool(game.call("has_test_polygon"))
	vr_button = Button.new()
	vr_button.name = "VrButton"
	vr_button.text = "РЕЖИМ: ПК (включить VR / OpenXR)"
	vr_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	vr_button.custom_minimum_size = Vector2(0.0, 60.0)
	for state in ["normal", "hover", "pressed", "focus"]:
		if settings_button.has_theme_stylebox_override(state):
			vr_button.add_theme_stylebox_override(state, settings_button.get_theme_stylebox(state))
	if settings_button.has_theme_color_override("font_color"):
		vr_button.add_theme_color_override("font_color", settings_button.get_theme_color("font_color"))
	vr_button.mouse_entered.connect(vr_button.grab_focus)
	vr_button.pressed.connect(_toggle_vr)
	var actions := start_button.get_parent()
	actions.add_child(vr_button)
	actions.move_child(vr_button, quit_button.get_index())
	# Кнопка VR создана кодом уже после расчёта крупности — даём ей тот же
	# размер шрифта, что и остальным.
	_button_base_sizes[vr_button] = 18
	_button_base_heights[vr_button] = 60.0
	_update_focus_neighbors()
	_apply_ui_scale()
	start_button.grab_focus()


func _process(delta: float) -> void:
	# Гараж перекрывает титульник: фон-заставка не обновляется, пока он открыт.
	if garage != null and garage.visible:
		return
	var brightness: float = driver.replay_fade
	preview.modulate = Color(brightness, brightness, brightness, 1.0)
	_preview_clock += delta
	var interval := 1.0 / maxf(preview_fps, 1.0)
	if _preview_clock >= interval:
		_preview_clock = fposmod(_preview_clock, interval)
		world_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE


## Тема меню (никогда null): оттуда печать и крупность для телефона.
func _load_ui_theme() -> UiThemeType:
	if ResourceLoader.exists("res://data/ui/default_ui_theme.tres"):
		var loaded: Resource = ResourceLoader.load("res://data/ui/default_ui_theme.tres")
		if loaded is UiThemeType:
			return loaded as UiThemeType
	return UiThemeType.new()


## Запомнить «ПК-размеры» из сцены: крупность применяется как множитель от
## них, поэтому повторный вызов при повороте не растит текст второй раз.
func _cache_button_sizes() -> void:
	var title := get_node_or_null("Menu/Column/Title") as Label
	if title != null and title.has_theme_font_size_override("font_size"):
		_title_base_size = title.get_theme_font_size("font_size")
	for button in [start_button, testpad_button, settings_button, quit_button]:
		if button != null:
			_button_base_sizes[button] = button.get_theme_font_size("font_size")
			_button_base_heights[button] = button.custom_minimum_size.y


## Выстроить замкнутый цикл фокуса по видимым кнопкам меню.
func _update_focus_neighbors() -> void:
	var actions := start_button.get_parent()
	if actions == null:
		return
	var visible_buttons: Array[Button] = []
	for child in actions.get_children():
		var btn := child as Button
		if btn != null and btn.visible:
			visible_buttons.append(btn)
	var count := visible_buttons.size()
	if count == 0:
		return
	for i in range(count):
		var btn := visible_buttons[i]
		var prev_btn := visible_buttons[(i - 1 + count) % count]
		var next_btn := visible_buttons[(i + 1) % count]
		btn.focus_neighbor_top = btn.get_path_to(prev_btn)
		btn.focus_neighbor_bottom = btn.get_path_to(next_btn)


## Телефон/браузер: заголовок и кнопки крупнее, иначе на ладони они читаются
## как подписи. Значение — шрифт, а не `scale`: текст остаётся резким.
func _apply_ui_scale() -> void:
	if _ui_theme == null:
		return
	var viewport_size := get_viewport().get_visible_rect().size
	var scale_amount: float = LayoutType.ui_scale(viewport_size)
	var menu := get_node_or_null("Menu") as Control
	if menu != null:
		if LayoutType.is_portrait(viewport_size):
			menu.anchor_right = 1.0
			menu.offset_left = 44.0
			menu.offset_right = -44.0
		else:
			menu.anchor_right = 0.38
			menu.offset_left = 80.0
			menu.offset_right = 0.0
	var title := get_node_or_null("Menu/Column/Title") as Label
	if title != null:
		title.add_theme_font_size_override("font_size", roundi(float(_title_base_size) * scale_amount))
	for button in _button_base_sizes.keys():
		var base_size: int = int(_button_base_sizes[button])
		var ctrl := button as Button
		if ctrl == null:
			continue
		ctrl.add_theme_font_size_override("font_size", roundi(float(base_size) * scale_amount))
		var base_height: float = float(_button_base_heights.get(button, 60.0))
		var minimum: Vector2 = ctrl.custom_minimum_size
		minimum.y = roundf(base_height * scale_amount) if scale_amount > 1.0 else base_height
		ctrl.custom_minimum_size = minimum


func _on_viewport_resized() -> void:
	_resize_preview()
	_apply_ui_scale()


func _resize_preview() -> void:
	var viewport_size := get_viewport().get_visible_rect().size
	if viewport_size.x <= 0.0 or viewport_size.y <= 0.0:
		return
	var scale_factor := minf(float(preview_max_width) / viewport_size.x, float(preview_max_height) / viewport_size.y)
	world_viewport.size = Vector2i(maxi(1, roundi(viewport_size.x * scale_factor)), maxi(1, roundi(viewport_size.y * scale_factor)))
	world_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE


func _open_tracks() -> void:
	if garage != null and garage.visible:
		return
	if garage == null:
		garage = GarageScene.instantiate()
		garage.name = "Garage"
		add_child(garage)
		garage.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		garage.back_requested.connect(_on_garage_back)
		garage.controls_requested.connect(_open_settings)
		garage.setup_saved.connect(_on_garage_saved)
		garage.start_requested.connect(_on_garage_start)
	# Гараж перекрывает титульник целиком; колонка меню прячется, чтобы не
	# ловила фокус и не мигала сквозь полупрозрачный фон перехода.
	var menu_column := get_node_or_null("Menu")
	if menu_column != null:
		menu_column.visible = false
	_resolve_config()
	var game: Node = _game()
	var setup_index: int = 0
	if game != null:
		setup_index = clampi(int(game.get("setup_index")), 0, maxi(0, int(game.call("setup_count", _vehicle_id())) - 1))
	selected_setup = setup_index
	# Сохранённая «живая лента» плетётся прямо при открытии гаража — ещё до
	# экрана загрузки заезда. Показываем общий экран загрузки заранее.
	var generated: TrackConfigType = _pending_generated_track()
	if generated != null:
		await _begin_preview_loading(generated, game)
	garage.open(config, selected_setup, game)
	if generated != null:
		await _wait_for_preview_generation(garage)
		if game != null and game.has_method("finish_loading"):
			game.call("finish_loading")


## Процедурная трасса из сохранённого выбора, которую ещё надо сплести.
func _pending_generated_track() -> TrackConfigType:
	if config == null or config.track_count() <= 0:
		return null
	var game: Node = _game()
	var index: int = config.default_track_index
	if game != null and game.get("track_index") != null:
		index = int(game.get("track_index"))
	index = clampi(index, 0, config.track_count() - 1)
	var track := config.get_track(index) as TrackConfigType
	if track == null or not bool(track.get("procedural")):
		return null
	if not (track.get_metadata_curves() as Array).is_empty():
		return null
	# Кэш генератора живёт в этом процессе: если трасса уже сплетена в этой
	# сессии, открытие гаража быстрое и экран загрузки не нужен.
	var cached := TrackGenerator.cached_curve_for(
		int(track.get("generation_seed")),
		float(track.get("procedural_length_min")),
		float(track.get("procedural_length_max")),
		float(track.get("procedural_min_radius")),
		float(track.get("procedural_min_gap"))
	)
	if cached != null:
		return null
	return track


## Экран загрузки должен прорисоваться до блокирующего плетения карты.
func _begin_preview_loading(track: TrackConfigType, game: Node) -> void:
	if game == null or not game.has_method("begin_loading"):
		return
	game.call("begin_loading", String(track.get("display_name")))
	game.call("set_loading_progress", 0.02, "Плетём карту трассы…")
	# Фейд в game_state.gd длится 0.22 с — даём ему закончиться.
	await get_tree().create_timer(0.26, true).timeout


## В гараже две мини-карты: ждём, пока обе доплетут сохранённую трассу.
func _wait_for_preview_generation(garage: Node) -> void:
	var elapsed := 0.0
	while elapsed < 20.0:
		var pending := false
		for preview in garage.find_children("*", "Control", true, false):
			if preview.has_method("is_generating") and bool(preview.call("is_generating")):
				pending = true
				break
		if not pending:
			return
		await get_tree().process_frame
		elapsed += get_process_delta_time()


## Возврат из гаража: снова титульник с кнопками.
func _on_garage_back() -> void:
	var menu_column := get_node_or_null("Menu")
	if menu_column != null:
		menu_column.visible = true
	if garage != null:
		garage.visible = false
	start_button.grab_focus()


func _on_garage_saved(index: int) -> void:
	selected_setup = index
	var game: Node = _game()
	if game != null:
		game.call("select_setup", index)


## Старт из гаража: трасса и условия уже записаны панелью гаража (prepare_race),
## здесь остаётся закрепить сетап именно того пресета, с которого нажали «Старт».
func _on_garage_start(index: int, tuned_setup: CarSetupType) -> void:
	selected_setup = index
	var game: Node = _game()
	if game != null:
		game.call("select_setup", index)
		if garage != null:
			garage.prepare_race()
		game.set("current_setup", tuned_setup)
		game.call("start_race")
		return
	var scene_path: String = ""
	if config != null:
		scene_path = config.stage_scene
	if garage != null:
		# garage нетипизирован: вызов вернёт Variant, := не выведет тип.
		var track = garage.current_track()
		if track != null and not track.stage_scene.is_empty():
			scene_path = track.stage_scene
	if not scene_path.is_empty():
		get_tree().change_scene_to_file(scene_path)


## Прямой вход в тест-полигон: ни выбора трассы, ни гаража — сразу заезд.
func _open_test_polygon() -> void:
	var game: Node = _game()
	if game != null and game.has_method("start_test_polygon"):
		game.call("start_test_polygon")


func _game() -> Node:
	return get_node_or_null("/root/RallyGame")


## Конфиг гаража: из RallyGame или ресурс проекта; никогда не null.
func _resolve_config() -> void:
	if config != null:
		return
	var game: Node = _game()
	if game != null:
		var loaded: Variant = game.get("config")
		if loaded is GameConfigType:
			config = loaded
	if config == null:
		if ResourceLoader.exists("res://data/rally_game_config.tres"):
			var resource: Resource = ResourceLoader.load("res://data/rally_game_config.tres")
			if resource is GameConfigType:
				config = resource
	if config == null:
		config = GameConfigType.new()


func _vehicle_id() -> String:
	var game: Node = _game()
	var fallback: String = config.default_vehicle_id() if config != null else "mitsubishi"
	if game == null:
		return fallback
	var id := String(game.get("vehicle_id")) if game.get("vehicle_id") != null else fallback
	return id if config != null and config.has_vehicle(id) else fallback


func _open_settings() -> void:
	if input_settings == null:
		input_settings = InputSettings.new()
		input_settings.name = "InputSettings"
		add_child(input_settings)
	# Гараж мог быть добавлен позже окна: настройки всегда поверх.
	move_child(input_settings, get_child_count() - 1)
	input_settings.open()

func _toggle_vr() -> void:
	if VRMode.requested:
		VRMode.stop()
		vr_button.text = "РЕЖИМ: ПК (включить VR / OpenXR)"
	elif VRMode.start():
		vr_button.text = "РЕЖИМ: VR (вернуться к ПК)"
	else:
		vr_button.text = "OpenXR не найден — подключите Pico 4 к SteamVR"
