## Настройки геймпада в меню паузы.
##
## Сам узел создаёт строки программно, чтобы не раздувать сцену HUD: здесь
## только статус подключённого контроллера, вибрация, мёртвая зона и кривая
## руля. Все значения живут в автозагрузке ControllerManager и сохраняются в
## user://rally_controller.cfg.
extends VBoxContainer

const CONTROLLER_PATH := "/root/ControllerManager"
const UiThemeType = preload("res://scripts/data/rally_ui_theme.gd")
const Ui = preload("res://scripts/ui/settings_ui.gd")

## Палитра и размеры строк. Пусто — res://data/ui/default_ui_theme.tres.
@export var ui_theme: UiThemeType = null
## Вид окна настроек: разделы и строки как на остальных вкладках
## (settings_ui.gd). Выключено — компактный вид для панели паузы HUD.
@export var overlay_style: bool = false

var controller: Node = null
var status_label: Label = null
var vibration_check: Button = null
var driving_check: Button = null
var triggers_check: Button = null
var trigger_slider: HSlider = null
var strength_slider: HSlider = null
var deadzone_slider: HSlider = null
var curve_slider: HSlider = null
var test_button: Button = null
var lightbar_button: Button = null
var _loading: bool = false


## Палитра (никогда null): сцена может подставить свою.
func theme_cfg() -> UiThemeType:
	if ui_theme == null:
		if ResourceLoader.exists("res://data/ui/default_ui_theme.tres"):
			ui_theme = ResourceLoader.load("res://data/ui/default_ui_theme.tres") as UiThemeType
		if ui_theme == null:
			ui_theme = UiThemeType.new()
	return ui_theme


func _ready() -> void:
	controller = get_node_or_null(CONTROLLER_PATH)
	_build()
	_connect_signals()
	_sync()


func _build() -> void:
	if overlay_style:
		_build_overlay()
		return
	var t := theme_cfg()
	add_theme_constant_override("separation", t.controller_separation)

	var title := Label.new()
	title.name = "Title"
	title.text = "КОНТРОЛЛЕР"
	title.add_theme_color_override("font_color", t.accent_soft)
	title.add_theme_font_size_override("font_size", t.font_hud_label)
	add_child(title)

	status_label = Label.new()
	status_label.name = "Status"
	status_label.text = "ПОИСК ГЕЙМПАДА…"
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_label.add_theme_color_override("font_color", t.text_secondary)
	status_label.add_theme_font_size_override("font_size", t.font_hud_small)
	add_child(status_label)

	var vibration_row := HBoxContainer.new()
	vibration_row.name = "VibrationRow"
	vibration_row.add_theme_constant_override("separation", t.row_separation)
	add_child(vibration_row)

	vibration_check = CheckBox.new()
	vibration_check.name = "VibrationToggle"
	vibration_check.text = "ВИБРАЦИЯ"
	vibration_check.focus_mode = Control.FOCUS_ALL
	vibration_check.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vibration_check.add_theme_color_override("font_color", t.text_primary)
	vibration_check.add_theme_font_size_override("font_size", t.font_hud_label)
	vibration_row.add_child(vibration_check)

	test_button = Button.new()
	test_button.name = "TestButton"
	test_button.text = "ТЕСТ"
	test_button.focus_mode = Control.FOCUS_ALL
	test_button.custom_minimum_size = Vector2(t.controller_button_width, t.controller_button_height)
	test_button.add_theme_font_size_override("font_size", t.font_hud_small)
	vibration_row.add_child(test_button)

	driving_check = CheckBox.new()
	driving_check.name = "DrivingVibrationToggle"
	driving_check.text = "ВИБРАЦИЯ ОТ ДОРОГИ"
	driving_check.add_theme_font_size_override("font_size", t.font_hud_label)
	add_child(driving_check)

	triggers_check = CheckBox.new()
	triggers_check.name = "AdaptiveTriggersToggle"
	triggers_check.text = "АДАПТИВНЫЕ ТРИГГЕРЫ (DUALSENSE)"
	triggers_check.add_theme_font_size_override("font_size", t.font_hud_label)
	add_child(triggers_check)
	trigger_slider = _add_slider_row("TriggerStrength", "СИЛА ТРИГГЕРОВ", 0.0, 100.0, 1.0, 70.0, "%")

	strength_slider = _add_slider_row("Strength", "СИЛА ВИБРАЦИИ", 0.0, 100.0, 1.0, 85.0, "%")
	deadzone_slider = _add_slider_row("Deadzone", "МЁРТВАЯ ЗОНА", 3.0, 40.0, 1.0, 12.0, "%")
	curve_slider = _add_slider_row("Curve", "ОТКЛИК РУЛЯ", 100.0, 250.0, 5.0, 125.0, "x")

	var actions_row := HBoxContainer.new()
	actions_row.name = "ActionsRow"
	actions_row.add_theme_constant_override("separation", t.row_separation)
	add_child(actions_row)

	lightbar_button = Button.new()
	lightbar_button.name = "LightbarButton"
	lightbar_button.text = "ЦВЕТ ПОДСВЕТКИ"
	lightbar_button.focus_mode = Control.FOCUS_ALL
	lightbar_button.custom_minimum_size = Vector2(0.0, t.controller_lightbar_height)
	lightbar_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lightbar_button.add_theme_font_size_override("font_size", t.font_hud_small)
	actions_row.add_child(lightbar_button)


## Окно настроек: те же контролы, но разложены по разделам общими строками.
func _build_overlay() -> void:
	var t := theme_cfg()
	add_theme_constant_override("separation", t.row_separation)

	Ui.section(self, "Устройство", t)
	status_label = Ui.note(self, "ПОИСК ГЕЙМПАДА…", t)
	status_label.name = "Status"
	status_label.add_theme_color_override("font_color", t.text_secondary)

	Ui.section(self, "Вибрация", t)
	vibration_check = Ui.toggle(self, "Вибрация", t, "Отдача геймпада при ударах и на дороге.")
	vibration_check.name = "VibrationToggle"
	vibration_check.get_parent().name = "VibrationRow"
	strength_slider = _overlay_slider("Strength", "Сила вибрации", 0.0, 100.0, 1.0, t)
	driving_check = Ui.toggle(self, "Вибрация от дороги", t, "Мелкая дрожь от покрытия, оборотов и пробуксовки.")
	driving_check.name = "DrivingVibrationToggle"
	test_button = Ui.action(self, "Проверка", "ТЕСТ ВИБРАЦИИ", t)
	test_button.name = "TestButton"

	Ui.section(self, "Руль и педали", t)
	deadzone_slider = _overlay_slider("Deadzone", "Мёртвая зона руля", 3.0, 40.0, 1.0, t,
		"Сколько хода стика игнорируется в центре.")
	curve_slider = _overlay_slider("Curve", "Отклик руля", 100.0, 250.0, 5.0, t,
		"1.00 — линейно; больше — точнее у центра, резче на краях.")

	Ui.section(self, "DualSense", t)
	triggers_check = Ui.toggle(self, "Адаптивные триггеры", t, "Сопротивление курков газа и тормоза (Linux, USB).")
	triggers_check.name = "AdaptiveTriggersToggle"
	trigger_slider = _overlay_slider("TriggerStrength", "Сила триггеров", 0.0, 100.0, 1.0, t)
	lightbar_button = Ui.action(self, "Подсветка", "СМЕНИТЬ ЦВЕТ", t)
	lightbar_button.name = "LightbarButton"


func _overlay_slider(row_name: String, caption: String, minimum: float, maximum: float, step: float, t: UiThemeType, hint: String = "") -> HSlider:
	var parts := Ui.slider(self, caption, minimum, maximum, step, t, hint)
	var slider := parts[0] as HSlider
	slider.get_parent().name = row_name
	return slider


func _add_slider_row(row_name: String, caption: String, minimum: float, maximum: float, step: float, value: float, suffix: String) -> HSlider:
	var t := theme_cfg()
	var row := HBoxContainer.new()
	row.name = row_name
	row.custom_minimum_size = Vector2(0.0, t.controller_row_height)
	row.add_theme_constant_override("separation", t.row_separation)
	add_child(row)

	var label := Label.new()
	label.text = caption
	label.custom_minimum_size = Vector2(t.controller_label_width, 0.0)
	label.add_theme_color_override("font_color", t.text_primary)
	label.add_theme_font_size_override("font_size", t.font_hud_label)
	row.add_child(label)

	var slider := HSlider.new()
	slider.name = "Slider"
	slider.min_value = minimum
	slider.max_value = maximum
	slider.step = step
	slider.value = value
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.focus_mode = Control.FOCUS_ALL
	row.add_child(slider)

	var value_label := Label.new()
	value_label.name = "Value"
	value_label.custom_minimum_size = Vector2(t.controller_value_width, 0.0)
	value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	value_label.add_theme_color_override("font_color", t.text_secondary)
	value_label.add_theme_font_size_override("font_size", t.font_hud_small)
	value_label.set_meta("suffix", suffix)
	row.add_child(value_label)
	return slider


func _connect_signals() -> void:
	vibration_check.toggled.connect(_on_vibration_toggled)
	driving_check.toggled.connect(_on_driving_toggled)
	triggers_check.toggled.connect(_on_triggers_toggled)
	trigger_slider.value_changed.connect(_on_trigger_strength_changed)
	strength_slider.value_changed.connect(_on_strength_changed)
	deadzone_slider.value_changed.connect(_on_deadzone_changed)
	curve_slider.value_changed.connect(_on_curve_changed)
	test_button.pressed.connect(_on_test_pressed)
	lightbar_button.pressed.connect(_on_lightbar_pressed)
	if controller != null:
		if controller.has_signal("settings_changed") and not controller.is_connected("settings_changed", _sync):
			controller.connect("settings_changed", _sync)
		if controller.has_signal("device_list_changed") and not controller.is_connected("device_list_changed", _sync):
			controller.connect("device_list_changed", _sync)
		if controller.has_signal("active_device_changed") and not controller.is_connected("active_device_changed", _on_active_device_changed):
			controller.connect("active_device_changed", _on_active_device_changed)


func _sync() -> void:
	if controller == null:
		status_label.text = "МЕНЕДЖЕР КОНТРОЛЛЕРА НЕДОСТУПЕН"
		return
	_loading = true
	status_label.text = _status_text()
	vibration_check.set_pressed_no_signal(bool(controller.get("vibration_enabled")))
	driving_check.set_pressed_no_signal(bool(controller.get("driving_vibration_enabled")))
	triggers_check.set_pressed_no_signal(bool(controller.get("adaptive_triggers_enabled")))
	trigger_slider.set_value_no_signal(float(controller.get("adaptive_trigger_strength")) * 100.0)
	strength_slider.set_value_no_signal(float(controller.get("vibration_strength")) * 100.0)
	deadzone_slider.set_value_no_signal(float(controller.get("steering_deadzone")) * 100.0)
	curve_slider.set_value_no_signal(float(controller.get("steering_curve")) * 100.0)
	_update_labels()
	_loading = false
	var lightbar_supported: bool = controller.has_method("supports_lightbar") and bool(controller.call("supports_lightbar"))
	# В окне настроек кнопка живёт в строке с подписью — прячем строку целиком.
	var lightbar_target: Control = lightbar_button.get_parent() as Control if overlay_style else lightbar_button
	lightbar_target.visible = lightbar_supported


## Заводские настройки геймпада (кнопка «Сбросить» в подвале окна).
func reset_to_defaults() -> void:
	if controller != null and controller.has_method("reset_settings"):
		controller.call("reset_settings")
	_sync()


func _status_text() -> String:
	var has_gamepad: bool = controller.has_method("has_gamepad") and bool(controller.call("has_gamepad"))
	if not has_gamepad:
		return "ГЕЙМПАД НЕ ПОДКЛЮЧЁН • подключите USB/Bluetooth и он определится сам"
	var summary: String = String(controller.call("get_device_summary"))
	var note: String = "Горячее подключение поддерживается"
	if controller.has_method("is_dualsense") and bool(controller.call("is_dualsense")):
		note = "DualSense: вибрация совместимости • триггеры: %s" % String(controller.call("get_trigger_status"))
	return "%s\n%s" % [summary, note]


func _on_active_device_changed(_gamepad_active: bool) -> void:
	if controller != null:
		status_label.text = _status_text()


func _on_vibration_toggled(pressed: bool) -> void:
	if _loading or controller == null:
		return
	controller.set("vibration_enabled", pressed)
	if not pressed and controller.has_method("stop_rumble"):
		controller.call("stop_rumble")
	controller.call("save_settings")


func _on_driving_toggled(pressed: bool) -> void:
	if _loading or controller == null:
		return
	controller.set("driving_vibration_enabled", pressed)
	if not pressed:
		controller.call("stop_rumble")
	controller.call("save_settings")


func _on_triggers_toggled(pressed: bool) -> void:
	if _loading or controller == null:
		return
	controller.set("adaptive_triggers_enabled", pressed)
	controller.call("_restart_trigger_bridge")
	controller.call("save_settings")


func _on_trigger_strength_changed(value: float) -> void:
	_update_label("TriggerStrength", value, "%")
	if _loading or controller == null:
		return
	controller.set("adaptive_trigger_strength", value / 100.0)
	controller.call("save_settings")


func _on_strength_changed(value: float) -> void:
	_update_label("Strength", value, "%")
	if _loading or controller == null:
		return
	controller.set("vibration_strength", value / 100.0)
	controller.call("save_settings")


func _on_deadzone_changed(value: float) -> void:
	_update_label("Deadzone", value, "%")
	if _loading or controller == null:
		return
	controller.set("steering_deadzone", value / 100.0)
	controller.call("apply_settings")
	controller.call("save_settings")


func _on_curve_changed(value: float) -> void:
	_update_label("Curve", value / 100.0, "x")
	if _loading or controller == null:
		return
	controller.set("steering_curve", value / 100.0)
	controller.call("save_settings")


func _on_test_pressed() -> void:
	if controller != null and controller.has_method("test_rumble"):
		controller.call("test_rumble")


func _on_lightbar_pressed() -> void:
	if controller == null or not controller.has_method("supports_lightbar"):
		return
	var palette: Array = controller.call("lightbar_palette")
	if palette.is_empty():
		return
	var raw_current: Variant = controller.get("lightbar_color")
	var current: Color = raw_current if raw_current is Color else Color.WHITE
	var index: int = 0
	var best_distance: float = INF
	for i in range(palette.size()):
		var candidate: Color = palette[i]
		var distance: float = absf(candidate.r - current.r) + absf(candidate.g - current.g) + absf(candidate.b - current.b)
		if distance < best_distance:
			best_distance = distance
			index = i
	controller.call("set_lightbar_color", palette[(index + 1) % palette.size()])


func _update_labels() -> void:
	_update_label("Strength", strength_slider.value, "%")
	_update_label("TriggerStrength", trigger_slider.value, "%")
	_update_label("Deadzone", deadzone_slider.value, "%")
	_update_label("Curve", curve_slider.value / 100.0, "x")


func _update_label(row_name: String, value: float, suffix: String) -> void:
	var label := get_node_or_null("%s/Value" % row_name) as Label
	if label == null:
		return
	if suffix == "%":
		label.text = "%d%%" % roundi(value)
	else:
		label.text = "%.2f%s" % [value, suffix]
