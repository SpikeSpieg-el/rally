## Графика и экран: режим окна, разрешение, VSync, FPS, MSAA, масштабирование,
## тени, анизотропная фильтрация и ретро-экран PS1.
## Всё сохраняется в user://rally_game.cfg ([video]) и применяется сразу:
## дисплейные параметры — через DisplayServer/Engine/Viewport, ретро —
## через сцену заезда (apply_graphics_settings / apply_ps1_setting).
class_name RallyGameSettings
extends VBoxContainer

const MiniMapType = preload("res://scripts/ui/mini_map.gd")
const Ui = preload("res://scripts/ui/settings_ui.gd")
const UiThemeType = preload("res://scripts/data/rally_ui_theme.gd")

const SETTINGS_PATH := "user://rally_game.cfg"

signal ps1_enabled_changed(enabled: bool)
signal graphics_changed

## Пресеты разрешения для оконного режима (индекс — в конфиге).
const RESOLUTIONS: Array[Vector2i] = [
	Vector2i(1280, 720),
	Vector2i(1920, 1080),
	Vector2i(2560, 1440),
	Vector2i(3840, 2160),
]
const RESOLUTION_LABELS: Array[String] = ["1280 × 720", "1920 × 1080", "2560 × 1440", "3840 × 2160"]
## Лимиты FPS: 0 — без ограничения.
const FPS_VALUES: Array[int] = [0, 30, 60, 120, 144, 240]
const FPS_LABELS: Array[String] = ["Без ограничения", "30", "60", "120", "144", "240"]
## MSAA: индекс совпадает с Viewport.MSAA_3D_* (0=выкл, 1=2x, 2=4x, 3=8x).
const MSAA_LABELS: Array[String] = ["Выкл", "2x", "4x", "8x"]
## Масштабирование 3D: совпадает с Viewport.Scaling3DMode (0=билинейная, 1=FSR, 2=FSR2).
const SCALING_LABELS: Array[String] = ["Билинейная", "FSR", "FSR2"]
# Keep indices 0..2 compatible with existing saves; append Off.
const SHADOW_LABELS: Array[String] = ["Низкое", "Среднее", "Высокое", "Выкл"]
const QUALITY_LABELS: Array[String] = ["Производительность", "Сбалансировано", "Высокое"]
const PHYSICS_VALUES: Array[int] = [60, 120]
const PHYSICS_LABELS: Array[String] = ["60 Гц · меньше нагрузка CPU", "120 Гц · точнее подвеска"]
const SHADOW_SIZES: Array[int] = [1024, 2048, 4096, 1024]
const ANISO_LABELS: Array[String] = ["Выкл", "2x", "4x", "8x", "16x"]
## В браузере стартуем с 72 % масштаба 3D (ПК — 100 %). Это потолок: если FPS
## падает, web_render_governor.gd опускает масштаб, но не ниже WEB_MIN_SCALE.
const WEB_DEFAULT_SCALE := 0.72
const WEB_MIN_SCALE := 0.5
## Палитра ретро: -1 — как на трассе, 0 — без ограничения, 5..8 — бит/канал.
const PALETTE_VALUES: Array[int] = [-1, 0, 5, 6, 7, 8]
const PALETTE_LABELS: Array[String] = ["Как на трассе", "Без ограничения", "RGB555 (5 бит)", "6 бит", "7 бит", "8 бит"]
## Тип мини-карты: 0 — весь маршрут (север вверх), 1 — приближённая (север вверх),
## 2 — динамическая (GTA, поворот по ходу движения).
const MINIMAP_MODE_LABELS: Array[String] = [
	"Весь маршрут (север вверх)",
	"Приближённая (север вверх)",
	"Динамическая (GTA)",
]
const MINIMAP_ZOOM_VALUES: Array[int] = [
	MiniMapType.ZoomLevel.M150,
	MiniMapType.ZoomLevel.M100,
	MiniMapType.ZoomLevel.M50,
]
const MINIMAP_ZOOM_LABELS: Array[String] = ["150 м", "100 м", "50 м"]

var _loading: bool = false
var _window_mode: OptionButton
var _resolution: OptionButton
var _vsync: CheckButton
var _fps: OptionButton
var _msaa: OptionButton
var _scaling: OptionButton
var _scaling_scale: HSlider
var _scaling_scale_value: Label
var _quality: OptionButton
var _physics: OptionButton
var _shadows: OptionButton
var _aniso: OptionButton
var _ps1_toggle: CheckButton
var _retro_strength: HSlider
var _retro_strength_value: Label
var _retro_resolution: HSlider
var _retro_resolution_value: Label
var _retro_snap: HSlider
var _retro_snap_value: Label
var _palette: OptionButton
var _dithering: CheckButton
var _retro_rows: Array[Control] = []


# --- Статическое хранилище -------------------------------------------------

static func _cfg() -> ConfigFile:
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_PATH)
	return cfg


static func _read(key: String, fallback: Variant) -> Variant:
	return _cfg().get_value("video", key, fallback)


static func _write(key: String, value: Variant) -> void:
	var cfg := _cfg()
	cfg.set_value("video", key, value)
	cfg.save(SETTINGS_PATH)


static func ps1_enabled() -> bool:
	return bool(_read("ps1_retro_enabled", true))


static func set_ps1_enabled(enabled: bool) -> void:
	_write("ps1_retro_enabled", enabled)


static func retro_strength() -> float:
	return float(_read("retro_strength", 1.0))


static func retro_resolution_height() -> int:
	return int(_read("retro_resolution_height", 270))


static func retro_vertex_snap() -> float:
	return float(_read("retro_vertex_snap", 0.15))


static func retro_color_bits() -> int:
	return int(_read("retro_color_bits", -1))


static func retro_dithering() -> bool:
	return bool(_read("retro_dithering", true))


static func window_mode() -> int:
	return int(_read("window_mode", 0))


static func resolution_index() -> int:
	return clampi(int(_read("resolution_index", 1)), 0, RESOLUTIONS.size() - 1)


static func vsync_enabled() -> bool:
	return bool(_read("vsync_enabled", true))


static func max_fps() -> int:
	return int(_read("max_fps", 0))


static func msaa_index() -> int:
	return clampi(int(_read("msaa_index", 0)), 0, 3)


static func scaling_mode() -> int:
	return clampi(int(_read("scaling_mode", 0)), 0, 2)


static func scaling_scale() -> float:
	var fallback := WEB_DEFAULT_SCALE if is_low_power_runtime() else 1.0
	return clampf(float(_read("scaling_scale", fallback)), WEB_MIN_SCALE, 1.0)


static func shadow_quality() -> int:
	return clampi(int(_read("shadow_quality", 1)), 0, 3)


static func render_quality() -> int:
	return clampi(int(_read("render_quality", 2)), 0, 2)


static func physics_hz() -> int:
	var saved := int(_read("physics_hz", 120))
	return 60 if is_low_power_runtime() or saved == 60 else 120


static func anisotropic_index() -> int:
	return clampi(int(_read("anisotropic_index", 0)), 0, 4)


static func minimap_mode() -> int:
	return clampi(int(_read("minimap_mode", 0)), 0, 2)


static func set_minimap_mode(mode: int) -> void:
	_write("minimap_mode", clampi(mode, 0, 2))


static func minimap_zoom() -> int:
	var z := int(_read("minimap_zoom", MiniMapType.ZoomLevel.M150))
	if not MINIMAP_ZOOM_VALUES.has(z):
		return MiniMapType.ZoomLevel.M150
	return z


static func set_minimap_zoom(zoom: int) -> void:
	var clamped := zoom if MINIMAP_ZOOM_VALUES.has(zoom) else MiniMapType.ZoomLevel.M150
	_write("minimap_zoom", clamped)


static func apply_minimap_setting(mini_map: MiniMapType) -> void:
	if mini_map == null:
		return
	var mode := minimap_mode()
	if mode == 2:
		mini_map.set_map_mode(MiniMapType.MapMode.GTA)
		mini_map.set_zoom_level(minimap_zoom() as MiniMapType.ZoomLevel)
	elif mode == 1:
		mini_map.set_map_mode(MiniMapType.MapMode.MINI)
		mini_map.set_zoom_level(minimap_zoom() as MiniMapType.ZoomLevel)
	else:
		mini_map.set_map_mode(MiniMapType.MapMode.MINI)
		mini_map.set_zoom_level(MiniMapType.ZoomLevel.FIT)


## В браузере и на мобильной ОС по умолчанию используем более лёгкий рендер:
## WebGL 2 и телефон не должны стартовать с настольными 120 тиками физики.
static func is_low_power_runtime() -> bool:
	return OS.has_feature("web") or OS.has_feature("mobile")


static func apply_platform_defaults(viewport: Viewport = null) -> void:
	if not is_low_power_runtime():
		apply_display(viewport)
		return
	Engine.max_fps = 60
	Engine.physics_ticks_per_second = 60
	ProjectSettings.set_setting("rendering/scaling_3d/mode", 0)
	ProjectSettings.set_setting("rendering/scaling_3d/scale", 0.72)
	ProjectSettings.set_setting(
		"rendering/lights_and_shadows/directional_shadow/size", SHADOW_SIZES[0]
	)
	if viewport != null:
		viewport.msaa_3d = 0
		viewport.scaling_3d_mode = 0
		viewport.scaling_3d_scale = WEB_DEFAULT_SCALE
	# Сохранённые настройки должны действовать с первого кадра, а не только
	# после правки в меню: иначе перезагрузка страницы сбрасывала бы их.
	apply_display(viewport)


static func disable_low_power_light_shadows(root: Node) -> void:
	if root == null or not is_low_power_runtime():
		return
	for node in root.find_children("*", "Light3D", true, false):
		var light := node as Light3D
		if light != null:
			light.shadow_enabled = false


## Применить дисплейные параметры к движку. Вызывать из _ready меню/заезда.
static func apply_display(viewport: Viewport = null) -> void:
	var low_power := is_low_power_runtime()
	var fps_limit := max_fps()
	if low_power:
		fps_limit = 60 if fps_limit <= 0 else mini(fps_limit, 60)
	Engine.max_fps = fps_limit
	Engine.physics_ticks_per_second = physics_hz()
	if DisplayServer.get_name() != "headless" and not OS.has_feature("web"):
		DisplayServer.window_set_vsync_mode(
			DisplayServer.VSYNC_ENABLED if vsync_enabled() else DisplayServer.VSYNC_DISABLED
		)
		var mode := window_mode()
		if mode == 2:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
		elif mode == 1:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
			DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, true)
		else:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
			DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, false)
			DisplayServer.window_set_size(RESOLUTIONS[resolution_index()])
	var effective_scale: float = scaling_scale()
	var effective_scaling_mode: int = 0 if low_power else scaling_mode()
	var effective_shadow_quality: int = 0 if low_power else shadow_quality()
	ProjectSettings.set_setting("rendering/scaling_3d/mode", effective_scaling_mode)
	ProjectSettings.set_setting("rendering/scaling_3d/scale", effective_scale)
	ProjectSettings.set_setting(
		"rendering/lights_and_shadows/directional_shadow/size", SHADOW_SIZES[effective_shadow_quality]
	)
	# ProjectSettings alone does not reallocate the live renderer's atlas.
	RenderingServer.directional_shadow_atlas_set_size(SHADOW_SIZES[effective_shadow_quality], true)
	ProjectSettings.set_setting("rendering/textures/anisotropic_filtering_level", anisotropic_index())
	if viewport != null:
		# MSAA — выбор пользователя и на вебе (по умолчанию выключен).
		viewport.msaa_3d = msaa_index()
		viewport.scaling_3d_mode = effective_scaling_mode
		viewport.scaling_3d_scale = effective_scale
		viewport.anisotropic_filtering_level = anisotropic_index() as Viewport.AnisotropicFiltering
		viewport.mesh_lod_threshold = 3.0 if render_quality() == 0 else (2.0 if render_quality() == 1 else 1.0)


# --- UI --------------------------------------------------------------------

## Ключи [video], которые сбрасывает кнопка «Сбросить» на вкладке графики.
## Мини-карта живёт на вкладке «Камера и HUD» и сбрасывается там.
const GRAPHICS_KEYS: Array[String] = [
	"window_mode", "resolution_index", "vsync_enabled", "max_fps", "msaa_index",
	"scaling_mode", "scaling_scale", "shadow_quality", "anisotropic_index",
	"render_quality", "physics_hz",
	"ps1_retro_enabled", "retro_strength", "retro_resolution_height",
	"retro_vertex_snap", "retro_color_bits", "retro_dithering",
]

## Палитра. Пусто — res://data/ui/default_ui_theme.tres.
var ui_theme: UiThemeType = null


func _ready() -> void:
	_loading = true
	var t := Ui.theme_cfg(ui_theme)
	add_theme_constant_override("separation", t.row_separation)
	_build_display_section(t)
	_build_performance_section(t)
	_build_retro_section(t)
	_sync_all()
	_loading = false


## Вернуть заводскую графику (кнопка «Сбросить» в подвале окна).
func reset_to_defaults() -> void:
	var cfg := _cfg()
	for key in GRAPHICS_KEYS:
		if cfg.has_section_key("video", key):
			cfg.erase_section_key("video", key)
	cfg.save(SETTINGS_PATH)
	_loading = true
	_sync_all()
	_loading = false
	_apply_live()
	ps1_enabled_changed.emit(ps1_enabled())


func _build_display_section(t: UiThemeType) -> void:
	Ui.section(self, "Экран", t)
	_window_mode = Ui.option(self, "Режим окна", ["Оконный", "Без рамки", "Полный экран"], t)
	_window_mode.item_selected.connect(_on_window_mode_changed)
	_resolution = Ui.option(self, "Разрешение", RESOLUTION_LABELS, t, "Размер окна в оконном режиме.")
	_resolution.item_selected.connect(_on_resolution_changed)
	_vsync = Ui.toggle(self, "Вертикальная синхронизация", t, "VSync: без разрывов кадра, ценой небольшой задержки.")
	_vsync.toggled.connect(_on_vsync_toggled)
	_fps = Ui.option(self, "Лимит FPS", FPS_LABELS, t)
	_fps.item_selected.connect(_on_fps_changed)
	if is_low_power_runtime():
		for index in range(FPS_VALUES.size()):
			if FPS_VALUES[index] == 0 or FPS_VALUES[index] > 60:
				_fps.set_item_disabled(index, true)
		_fps.tooltip_text = "В Web/mobile доступно не более 60 FPS."
		# Размер окна, VSync и полноэкранный режим в браузере задаёт сам браузер.
		# Прячем эти строки, а не оставляем «настройки, которые ничего не меняют».
		_window_mode.get_parent().visible = false
		_resolution.get_parent().visible = false
		_vsync.get_parent().visible = false


func _build_performance_section(t: UiThemeType) -> void:
	Ui.section(self, "Качество", t)
	_quality = Ui.option(self, "Профиль производительности", QUALITY_LABELS, t,
		"Производительность: без теней, SSAO, отражений и объёмного тумана; 80% 3D и 60 Гц физики. Для GTX 1650 / 8 ГБ начните с него.")
	_quality.item_selected.connect(_on_quality_changed)
	_physics = Ui.option(self, "Частота физики", PHYSICS_LABELS, t,
		"60 Гц снижает нагрузку с соперниками, но меняет шаг симуляции. Применяется ко всем машинам одинаково.")
	_physics.item_selected.connect(_on_physics_changed)
	_msaa = Ui.option(self, "Сглаживание (MSAA)", MSAA_LABELS, t)
	_msaa.item_selected.connect(_on_msaa_changed)
	_scaling = Ui.option(self, "Масштабирование 3D", SCALING_LABELS, t,
		"FSR рисует сцену в меньшем разрешении и аккуратно растягивает.")
	_scaling.item_selected.connect(_on_scaling_changed)
	var scale_parts := Ui.slider(self, "Масштаб 3D", 0.5, 1.0, 0.05, t,
		"Реальное разрешение 3D, включая билинейный режим. 80% = 64% пикселей; интерфейс остаётся чётким.")
	_scaling_scale = scale_parts[0] as HSlider
	_scaling_scale_value = scale_parts[1] as Label
	_scaling_scale.value_changed.connect(_on_scaling_scale_changed)
	_shadows = Ui.option(self, "Качество теней", SHADOW_LABELS, t)
	_shadows.item_selected.connect(_on_shadows_changed)
	_aniso = Ui.option(self, "Анизотропная фильтрация", ANISO_LABELS, t, "Чёткость дороги под острым углом.")
	_aniso.item_selected.connect(_on_aniso_changed)
	if is_low_power_runtime():
		# Браузерный рендерер (WebGL 2) работает только с билинейным масштабом,
		# а тени дороги для телефона: строки скрыты, а не показаны серыми.
		_physics.get_parent().visible = false
		_scaling.get_parent().visible = false
		_shadows.get_parent().visible = false
		# Анизотропия в Compatibility (GLES3) не применяется во время работы.
		_aniso.get_parent().visible = false
		_msaa.tooltip_text = "Сглаживание дорогое для телефона; по умолчанию выключено."
		_scaling_scale.tooltip_text = "Потолок масштаба. Если FPS падает, масштаб снижается сам (до 50 %)."
		Ui.note(self, "В браузере тени, SSAO, объёмный туман и FSR отключены для скорости. Масштаб 3D снижается сам, когда FPS проседает.", t)


func _build_retro_section(t: UiThemeType) -> void:
	Ui.section(self, "Ретро-экран PS1", t)
	_ps1_toggle = Ui.toggle(self, "Ретро-экран PS1", t, "Пикселизация, ограниченная палитра и дрожание вершин.")
	_ps1_toggle.toggled.connect(_on_ps1_toggled)
	var strength_parts := Ui.slider(self, "Сила эффекта", 0.0, 1.0, 0.05, t)
	_retro_strength = strength_parts[0] as HSlider
	_retro_strength_value = strength_parts[1] as Label
	_retro_strength.value_changed.connect(_on_retro_strength_changed)
	var res_parts := Ui.slider(self, "Ретро-сетка (не масштаб 3D)", 180.0, 720.0, 10.0, t)
	_retro_resolution = res_parts[0] as HSlider
	_retro_resolution_value = res_parts[1] as Label
	_retro_resolution.value_changed.connect(_on_retro_resolution_changed)
	var snap_parts := Ui.slider(self, "Дрожание вершин", 0.0, 1.0, 0.05, t)
	_retro_snap = snap_parts[0] as HSlider
	_retro_snap_value = snap_parts[1] as Label
	_retro_snap.value_changed.connect(_on_retro_snap_changed)
	_palette = Ui.option(self, "Палитра", PALETTE_LABELS, t)
	_palette.item_selected.connect(_on_palette_changed)
	_dithering = Ui.toggle(self, "Дизеринг", t, "Сглаживает переходы ограниченной палитры точечным узором.")
	_dithering.toggled.connect(_on_dithering_toggled)
	_retro_rows = [
		_retro_strength.get_parent() as Control,
		_retro_resolution.get_parent() as Control,
		_retro_snap.get_parent() as Control,
		_palette.get_parent() as Control,
		_dithering.get_parent() as Control,
	]


func _sync_all() -> void:
	var low_power := is_low_power_runtime()
	var effective_fps := max_fps()
	if low_power:
		effective_fps = 60 if effective_fps <= 0 else mini(effective_fps, 60)
	var effective_scale := scaling_scale()
	_window_mode.select(window_mode())
	_resolution.select(resolution_index())
	_resolution.disabled = window_mode() == 2
	_vsync.set_pressed_no_signal(vsync_enabled())
	_fps.select(maxi(0, FPS_VALUES.find(effective_fps)))
	_quality.select(render_quality())
	_physics.select(maxi(0, PHYSICS_VALUES.find(physics_hz())))
	_msaa.select(msaa_index())
	_scaling.select(0 if low_power else scaling_mode())
	_scaling_scale.set_value_no_signal(effective_scale)
	_scaling_scale_value.text = "%d%%" % roundi(effective_scale * 100.0)
	_scaling_scale.editable = true
	_shadows.select(0 if low_power else shadow_quality())
	_aniso.select(anisotropic_index())
	_ps1_toggle.set_pressed_no_signal(ps1_enabled())
	_retro_strength.set_value_no_signal(retro_strength())
	_retro_strength_value.text = "%d%%" % roundi(retro_strength() * 100.0)
	_retro_resolution.set_value_no_signal(float(retro_resolution_height()))
	_retro_resolution_value.text = "%d" % retro_resolution_height()
	_retro_snap.set_value_no_signal(retro_vertex_snap())
	_retro_snap_value.text = "%d%%" % roundi(retro_vertex_snap() * 100.0)
	_palette.select(maxi(0, PALETTE_VALUES.find(retro_color_bits())))
	_dithering.set_pressed_no_signal(retro_dithering())
	_update_retro_rows()


func _update_retro_rows() -> void:
	for row in _retro_rows:
		row.visible = ps1_enabled()


func _apply_live() -> void:
	apply_display(get_viewport())
	var scene := get_tree().current_scene
	if scene != null and scene.has_method("apply_graphics_settings"):
		scene.call("apply_graphics_settings")
	elif scene != null and scene.has_method("apply_ps1_setting"):
		scene.call("apply_ps1_setting", ps1_enabled())
	graphics_changed.emit()


func _on_window_mode_changed(index: int) -> void:
	if _loading:
		return
	_write("window_mode", index)
	_resolution.disabled = index == 2
	_apply_live()


func _on_resolution_changed(index: int) -> void:
	if _loading:
		return
	_write("resolution_index", index)
	_apply_live()


func _on_vsync_toggled(enabled: bool) -> void:
	if _loading:
		return
	_write("vsync_enabled", enabled)
	_apply_live()


func _on_fps_changed(index: int) -> void:
	if _loading:
		return
	_write("max_fps", FPS_VALUES[index])
	_apply_live()


func _on_quality_changed(index: int) -> void:
	if _loading:
		return
	# One explicit preset; subsequent individual controls remain authoritative.
	_write("render_quality", index)
	_write("physics_hz", 60 if index == 0 else 120)
	_write("scaling_scale", [0.8, 0.9, 1.0][index])
	_write("msaa_index", 0)
	_write("shadow_quality", [3, 0, 1][index])
	_loading = true
	_sync_all()
	_loading = false
	_apply_live()


func _on_physics_changed(index: int) -> void:
	if _loading:
		return
	_write("physics_hz", PHYSICS_VALUES[index])
	_apply_live()


func _on_msaa_changed(index: int) -> void:
	if _loading:
		return
	_write("msaa_index", index)
	_apply_live()


func _on_scaling_changed(index: int) -> void:
	if _loading:
		return
	_write("scaling_mode", index)
	_scaling_scale.editable = true
	_apply_live()


func _on_scaling_scale_changed(value: float) -> void:
	_scaling_scale_value.text = "%d%%" % roundi(value * 100.0)
	if _loading:
		return
	_write("scaling_scale", value)
	_apply_live()


func _on_shadows_changed(index: int) -> void:
	if _loading:
		return
	_write("shadow_quality", index)
	_apply_live()


func _on_aniso_changed(index: int) -> void:
	if _loading:
		return
	_write("anisotropic_index", index)
	_apply_live()


func _on_ps1_toggled(enabled: bool) -> void:
	if _loading:
		return
	set_ps1_enabled(enabled)
	_update_retro_rows()
	_apply_live()
	ps1_enabled_changed.emit(enabled)


func _on_retro_strength_changed(value: float) -> void:
	_retro_strength_value.text = "%d%%" % roundi(value * 100.0)
	if _loading:
		return
	_write("retro_strength", value)
	_apply_live()


func _on_retro_resolution_changed(value: float) -> void:
	_retro_resolution_value.text = "%d" % roundi(value)
	if _loading:
		return
	_write("retro_resolution_height", roundi(value))
	_apply_live()


func _on_retro_snap_changed(value: float) -> void:
	_retro_snap_value.text = "%d%%" % roundi(value * 100.0)
	if _loading:
		return
	_write("retro_vertex_snap", value)
	_apply_live()


func _on_palette_changed(index: int) -> void:
	if _loading:
		return
	_write("retro_color_bits", PALETTE_VALUES[index])
	_apply_live()


func _on_dithering_toggled(enabled: bool) -> void:
	if _loading:
		return
	_write("retro_dithering", enabled)
	_apply_live()
