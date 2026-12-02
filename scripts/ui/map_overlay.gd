## Полноэкранный оверлей карты (полная карта / зум 50/100/150 м).
##
## Содержит свой экземпляр `MiniMap` в режиме FULL: по умолчанию весь маршрут,
## клавишами зума (или колёсом мыши) — приближение 150/100/50 м вокруг машины
## (север вверх). Открывается из сцены клавишей Tab, закрывается Tab/Esc/✕.
## Оформление подчиняется общему RallyHudStyle, как остальной HUD.
extends Control

signal closed

@export var hud_style: RallyHudStyle:
	set(v):
		if hud_style != null and hud_style.changed.is_connected(_on_hud_style_changed):
			hud_style.changed.disconnect(_on_hud_style_changed)
		hud_style = v
		if hud_style != null and not hud_style.changed.is_connected(_on_hud_style_changed):
			hud_style.changed.connect(_on_hud_style_changed)
		if is_inside_tree():
			apply_hud_style()

var map_view: MiniMap = null

@onready var _panel: PanelContainer = $Panel
@onready var _title: Label = $Panel/Header/Title
@onready var _zoom_label: Label = $Panel/Header/ZoomLabel
@onready var _zoom_out: Button = $Panel/Header/ZoomOut
@onready var _zoom_in: Button = $Panel/Header/ZoomIn
@onready var _close: Button = $Panel/Header/Close


func _ready() -> void:
	map_view = get_node_or_null("Panel/MapView") as MiniMap
	_zoom_out.pressed.connect(_on_zoom_out_pressed)
	_zoom_in.pressed.connect(_on_zoom_in_pressed)
	_close.pressed.connect(_on_close_pressed)
	if map_view != null and map_view.has_signal("zoom_changed"):
		if not map_view.is_connected("zoom_changed", Callable(self, "_on_zoom_changed")):
			map_view.connect("zoom_changed", Callable(self, "_on_zoom_changed"))
	apply_hud_style()


## Размытый тёмный фон за оверлеем, как при открытии карты в GTA.
func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.0, 0.0, 0.0, 0.55))


## Колесо мыши — зум карты (вверх — приближение).
func _gui_input(event: InputEvent) -> void:
	if not visible:
		return
	var mb := event as InputEventMouseButton
	if mb != null and mb.pressed:
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			cycle_zoom(1)
			accept_event()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			cycle_zoom(-1)
			accept_event()


func get_map_view() -> MiniMap:
	return map_view


func is_open() -> bool:
	return visible


func open() -> void:
	if visible:
		return
	visible = true
	if map_view != null:
		map_view.set_map_mode(MiniMap.MapMode.FULL)
		map_view.set_zoom_level(MiniMap.ZoomLevel.FIT)
	_refresh_zoom_label()
	grab_focus()


func close() -> void:
	if not visible:
		return
	visible = false
	closed.emit()


func toggle() -> void:
	if visible:
		close()
	else:
		open()


## direction > 0 — приближение (меньше метров), < 0 — отдаление.
func cycle_zoom(direction: int) -> void:
	if not visible or map_view == null:
		return
	map_view.cycle_zoom(direction)


func set_hud_style(style_res: RallyHudStyle) -> void:
	hud_style = style_res


func _on_hud_style_changed() -> void:
	if is_inside_tree():
		apply_hud_style()


func apply_hud_style() -> void:
	if hud_style != null:
		_panel.add_theme_stylebox_override("panel", hud_style.make_panel_style(false, true))
		for btn in [_zoom_out, _zoom_in, _close]:
			for state in ["normal", "hover", "pressed", "focus"]:
				btn.add_theme_stylebox_override(state, hud_style.make_button_style(state))
		_title.add_theme_color_override("font_color", Color(0.95, 0.97, 1.0, 1.0))
		_zoom_label.add_theme_color_override("font_color", hud_style.panel_accent_color)
		_title.add_theme_font_size_override("font_size", 20)
		_zoom_label.add_theme_font_size_override("font_size", 16)
	else:
		_apply_default_style()
	if map_view != null:
		map_view.set_hud_style(hud_style)
	_refresh_zoom_label()


## Без стиля HUD — нейтральная тёмная панель.
func _apply_default_style() -> void:
	var panel := StyleBoxFlat.new()
	panel.bg_color = Color(0.03, 0.04, 0.06, 0.92)
	panel.border_color = Color(1.0, 1.0, 1.0, 0.14)
	panel.set_border_width_all(2)
	panel.set_corner_radius_all(14)
	panel.content_margin_left = 16.0
	panel.content_margin_top = 14.0
	panel.content_margin_right = 16.0
	panel.content_margin_bottom = 16.0
	_panel.add_theme_stylebox_override("panel", panel)
	_title.add_theme_color_override("font_color", Color(0.95, 0.97, 1.0, 1.0))
	_zoom_label.add_theme_color_override("font_color", Color(1.0, 0.45, 0.05, 1.0))


func _on_zoom_in_pressed() -> void:
	cycle_zoom(1)


func _on_zoom_out_pressed() -> void:
	cycle_zoom(-1)


func _on_close_pressed() -> void:
	close()


func _on_zoom_changed(_level: MiniMap.ZoomLevel) -> void:
	_refresh_zoom_label()


func _refresh_zoom_label() -> void:
	if _zoom_label != null and map_view != null:
		_zoom_label.text = map_view.zoom_label()
