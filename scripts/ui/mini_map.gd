## Мини-карта спецучастка. Рисует осевую линию, старт/финиш, контрольные
## точки, машину и «пройденный» отрезок. Поддерживает единый пиксельный стиль
## HUD через RallyHudStyle / pixel_mode.
##
## Режимы карты (map_mode):
##   MINI — малая мини-карта HUD: весь маршрут вписывается в панель (север вверх).
##   FULL — полноэкранная карта: по умолчанию весь маршрут; зум 50/100/150 м
##           центрируется на машине (север вверх).
##   GTA  — динамическая мини-карта в стиле GTA: центр на машине, карта поворачивается
##           по направлению движения, зум 50/100/150 м.
## Приближение (zoom_level): FIT — весь маршрут; M150/M100/M50 — по короткой
## стороне панели видно 150/100/50 метров вокруг машины.
@tool
class_name MiniMap
extends Control

enum MapMode {
	MINI,
	FULL,
	GTA,
}

enum ZoomLevel {
	FIT,
	M150,
	M100,
	M50,
}

signal mode_changed(mode: MapMode)
signal zoom_changed(level: ZoomLevel)

@export var hud_style: RallyHudStyle:
	set(v):
		if hud_style != null and hud_style.changed.is_connected(_on_hud_style_changed):
			hud_style.changed.disconnect(_on_hud_style_changed)
		hud_style = v
		if hud_style != null and not hud_style.changed.is_connected(_on_hud_style_changed):
			hud_style.changed.connect(_on_hud_style_changed)
		_apply_hud_style_sync()

@export_group("Стиль")
@export var pixel_mode: bool = false:
	set(v):
		pixel_mode = v
		texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST if pixel_mode else CanvasItem.TEXTURE_FILTER_LINEAR
		queue_redraw()
@export var background_color: Color = Color(0.04, 0.055, 0.08, 0.72)
@export var grid_color: Color = Color(1.0, 1.0, 1.0, 0.03)
@export var border_color: Color = Color(1.0, 1.0, 1.0, 0.12)
@export var route_color: Color = Color(0.85, 0.90, 0.96, 0.55)
@export var route_glow_color: Color = Color(0.0, 0.0, 0.0, 0.45)
@export var checkpoint_color: Color = Color(0.98, 0.82, 0.25, 0.9)
@export var start_color: Color = Color(0.30, 0.88, 1.0, 1.0)
@export var finish_color: Color = Color(1.0, 0.45, 0.12, 1.0)
@export var progress_color: Color = Color(1.0, 0.52, 0.12, 1.0)
@export var car_color: Color = Color(1.0, 1.0, 1.0, 1.0)
@export var show_grid: bool = true
@export var show_route: bool = true
@export var show_checkpoints: bool = true
@export var show_car: bool = true
@export_range(0.5, 4.0, 0.1) var route_line_width: float = 2.2
@export_group("Призрак")
## Показывать маркер машины-призрака на мини-карте.
@export var show_ghost: bool = true:
	set(v):
		show_ghost = v
		queue_redraw()
@export var ghost_color: Color = Color(0.24, 0.90, 1.0, 0.92):
	set(v):
		ghost_color = v
		queue_redraw()
@export var ghost_outline_color: Color = Color(0.0, 0.0, 0.0, 0.72):
	set(v):
		ghost_outline_color = v
		queue_redraw()
@export_range(2.0, 20.0, 0.2) var ghost_marker_size: float = 6.2:
	set(v):
		ghost_marker_size = v
		queue_redraw()
@export_range(0.5, 5.0, 0.1) var ghost_outline_width: float = 1.6
@export_group("Режимы карты")
## MINI — малая мини-карта HUD (весь маршрут). FULL — полноэкранная карта.
## GTA — динамическая мини-карта: центр на машине, поворот по направлению,
## зум 50/100/150 м.
@export var map_mode: MapMode = MapMode.MINI:
	set(v):
		if map_mode == v:
			return
		map_mode = v
		if v == MapMode.GTA and zoom_level == ZoomLevel.FIT:
			zoom_level = ZoomLevel.M150
		_compute_transform()
		queue_redraw()
		mode_changed.emit(v)
## Приближение: FIT — весь маршрут; M150/M100/M50 — видимый отрезок
## 150/100/50 м по короткой стороне панели вокруг машины.
@export var zoom_level: ZoomLevel = ZoomLevel.FIT:
	set(v):
		if zoom_level == v:
			return
		zoom_level = v
		_compute_transform()
		queue_redraw()
		zoom_changed.emit(v)

@export_group("Геометрия и тени")
## Скругление карточки, px.
@export_range(0, 40, 1) var corner_radius: int = 10
@export_range(0, 4, 1) var border_width: int = 1
@export var shadow_color: Color = Color(0, 0, 0, 0.28)
@export_range(0, 32, 1) var shadow_size: int = 8
@export var shadow_offset: Vector2 = Vector2(0, 3)
## Подложка под маркерами старта/финиша и машины.
@export var marker_outline_color: Color = Color(0, 0, 0, 0.6)
@export_range(0.0, 20.0, 0.1) var start_marker_radius: float = 3.8
@export_range(0.0, 20.0, 0.1) var checkpoint_radius: float = 2.5
@export_range(0.0, 40.0, 0.1) var car_marker_size: float = 7.5

var route: PackedVector2Array = PackedVector2Array()
## Все дороги сети (открытый мир): каждая — своя ломаная, без соединяющих
## линий между дорогами. При одной дороге routes == [route].
var routes: Array = []
var checkpoints: PackedVector2Array = PackedVector2Array()
var start_point: Vector2 = Vector2.ZERO
var finish_point: Vector2 = Vector2.ZERO
var car_position: Vector2 = Vector2.ZERO
var car_heading: float = 0.0
var has_car: bool = false
var ghost_position: Vector2 = Vector2.ZERO
var ghost_heading: float = 0.0
var has_ghost: bool = false
var progress: float = 0.0
var _has_progress: bool = false

var _screen: PackedVector2Array = PackedVector2Array()
## Экранные ломаные всех дорог сети (кэш _compute_transform): каждая дорога
## рисуется своей линией, без соединителей между дорогами.
var _screens: Array = []
var _scale: float = 1.0
var _offset: Vector2 = Vector2.ZERO
## Поворот карты в радианах: 0 — север вверх; в GTA-режиме — поворот
## по направлению движения, чтобы мышь/машина всегда смотрели «вверх».
var _rotation: float = 0.0
## Кэш «пройденного» отрезка: `slice()` в каждом кадре создавал новый массив
## на 1400 точек, а в браузере это заметная работа сборщика мусора. Пересчёт
## — только когда машина реально перешла на следующую точку маршрута.
var _passed: PackedVector2Array = PackedVector2Array()
var _passed_index: int = -1
## StyleBoxFlat панели: раньше новый ресурс создавался при каждой отрисовке.
var _panel_style: StyleBoxFlat = StyleBoxFlat.new()
var _panel_style_key: String = ""


func _ready() -> void:
	clip_contents = true
	_apply_hud_style_sync()


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		_compute_transform()
		queue_redraw()


func set_hud_style(style_res: RallyHudStyle) -> void:
	hud_style = style_res


func _on_hud_style_changed() -> void:
	_apply_hud_style_sync()


func _apply_hud_style_sync() -> void:
	if hud_style == null:
		return
	if hud_style.is_pixel_mode():
		pixel_mode = true
		background_color = hud_style.panel_bg_color
		border_color = hud_style.panel_border_color
		border_width = hud_style.border_width
		corner_radius = hud_style.corner_radius
		shadow_size = hud_style.shadow_size
		grid_color = Color(hud_style.panel_border_color.r, hud_style.panel_border_color.g, hud_style.panel_border_color.b, 0.14)
		progress_color = hud_style.panel_accent_color
		finish_color = hud_style.panel_accent_color
	else:
		pixel_mode = false
		background_color = Color(0.04, 0.055, 0.08, 0.72)
		border_color = Color(1.0, 1.0, 1.0, 0.12)
		border_width = 1
		corner_radius = 10
		shadow_size = 8
		grid_color = Color(1.0, 1.0, 1.0, 0.03)
	queue_redraw()


func set_route(new_route: PackedVector2Array, new_checkpoints: PackedVector2Array, new_start: Vector2, new_finish: Vector2) -> void:
	route.clear()
	var count: int = mini(1400, new_route.size())
	for i in range(count):
		var index: int = roundi(float(i) * float(new_route.size() - 1) / float(maxi(1, count - 1)))
		route.append(new_route[index])
	_has_progress = false
	checkpoints = new_checkpoints
	start_point = new_start
	finish_point = new_finish
	_compute_transform()
	queue_redraw()


## Все дороги сети (открытый мир): каждая — своя ломаная. Маршруты приходят
## уже прореженными (по ≤1400 точек на дорогу, см. RallyStage). При одной
## дороге поведение то же, что у set_route().
func set_routes(new_routes: Array, new_checkpoints: PackedVector2Array, new_start: Vector2, new_finish: Vector2) -> void:
	routes.clear()
	for route_value in new_routes:
		var points := route_value as PackedVector2Array
		if points != null and not points.is_empty():
			routes.append(points)
	route.clear()
	if not routes.is_empty():
		route = routes[0]
	_has_progress = false
	checkpoints = new_checkpoints
	start_point = new_start
	finish_point = new_finish
	_compute_transform()
	queue_redraw()


func set_car(car_pos: Vector2, heading: float) -> void:
	car_position = car_pos
	car_heading = heading
	has_car = true
	# В GTA и зумированных режимах карта следит за машиной: экранные ломаные
	# пересчитываются раз в кадр (маршрут прорежен до ≤1400 точек, это дешёво).
	if map_mode == MapMode.GTA or zoom_meters() > 0.0:
		_compute_transform()
	queue_redraw()


func clear_car() -> void:
	has_car = false
	queue_redraw()


func set_ghost(ghost_pos: Vector2, heading: float, active: bool = true) -> void:
	ghost_position = ghost_pos
	ghost_heading = heading
	has_ghost = active
	queue_redraw()


func clear_ghost() -> void:
	has_ghost = false
	queue_redraw()


func set_progress(val: float) -> void:
	_has_progress = true
	progress = clampf(val, 0.0, 1.0)
	queue_redraw()


func get_map_mode() -> MapMode:
	return map_mode


func get_zoom_level() -> ZoomLevel:
	return zoom_level


func set_map_mode(mode: MapMode) -> void:
	map_mode = mode


func set_zoom_level(level: ZoomLevel) -> void:
	zoom_level = level


## Приближение/отдаление: direction > 0 — впритык (меньше метров), < 0 — подальше.
func cycle_zoom(direction: int) -> void:
	var order: Array = [ZoomLevel.FIT, ZoomLevel.M150, ZoomLevel.M100, ZoomLevel.M50]
	if map_mode == MapMode.GTA:
		# У GTA-мини-карты нет режима «весь маршрут»: от 150 м к 50 м.
		order = [ZoomLevel.M150, ZoomLevel.M100, ZoomLevel.M50]
	var index: int = order.find(zoom_level)
	if index < 0:
		index = 0
	var next: int = clampi(index + direction, 0, order.size() - 1)
	set_zoom_level(order[next] as ZoomLevel)


## Длина видимого отрезка в метрах по короткой стороне панели; 0 — весь маршрут.
func zoom_meters() -> float:
	match zoom_level:
		ZoomLevel.M150:
			return 150.0
		ZoomLevel.M100:
			return 100.0
		ZoomLevel.M50:
			return 50.0
	return 0.0


## Подпись текущего зума для индикатора в оверлее.
func zoom_label() -> String:
	match zoom_level:
		ZoomLevel.FIT:
			return "ВЕСЬ МАРШРУТ"
		ZoomLevel.M150:
			return "150 м"
		ZoomLevel.M100:
			return "100 м"
		ZoomLevel.M50:
			return "50 м"
	return ""


## Границы всего маршрута по всем дорогам сети (мин. окружность по XZ).
func _route_bounds() -> Rect2:
	var min_x: float = INF
	var min_z: float = INF
	var max_x: float = -INF
	var max_z: float = -INF
	var found: bool = false
	for route_value in routes:
		var points := route_value as PackedVector2Array
		if points == null:
			continue
		for p in points:
			min_x = minf(min_x, p.x)
			max_x = maxf(max_x, p.x)
			min_z = minf(min_z, p.y)
			max_z = maxf(max_z, p.y)
		found = true
	if not found:
		return Rect2()
	return Rect2(min_x, min_z, max_x - min_x, max_z - min_z)


## Зумированный вид: центр на машине (или на центре маршрута, если машины
## ещё нет), масштаб — видимый отрезок метров по короткой стороне панели.
## GTA — карта поворачивается по направлению движения.
func _compute_zoomed_transform(w: float, h: float) -> void:
	var meters: float = zoom_meters()
	if meters <= 0.0:
		meters = 150.0
	var focus: Vector2 = car_position
	if not has_car:
		var bounds := _route_bounds()
		if bounds.size.x > 0.0 and bounds.size.y > 0.0:
			focus = bounds.position + bounds.size * 0.5
	_scale = minf(w, h) / meters
	_rotation = car_heading if map_mode == MapMode.GTA else 0.0
	_offset = Vector2(w, h) * 0.5 - (focus * _scale).rotated(_rotation)
	for route_value in routes:
		var points := route_value as PackedVector2Array
		var screen := PackedVector2Array()
		if points != null:
			for p in points:
				var pt := (p * _scale).rotated(_rotation) + _offset
				screen.append(pt.round() if pixel_mode else pt)
		_screens.append(screen)
	_screen = _screens[0] as PackedVector2Array if not _screens.is_empty() else PackedVector2Array()


func _compute_transform() -> void:
	_screen.clear()
	_screens.clear()
	_scale = 1.0
	_offset = Vector2.ZERO
	_rotation = 0.0
	var w := self.size.x
	var h := self.size.y
	if w <= 1.0 or h <= 1.0:
		return
	if map_mode == MapMode.GTA or zoom_meters() > 0.0:
		_compute_zoomed_transform(w, h)
		# В GTA экранные точки пересчитываются каждый кадр (поворот + следующая
		# за машиной): кэш «пройденного» отрезка по индексу стал бы陈旧.
		if _rotation != 0.0:
			_passed_index = -1
		return
	# MINI / FULL-FIT: весь маршрут вписывается в панель, север вверх.
	var bounds := _route_bounds()
	if bounds.size.x <= 0.0 or bounds.size.y <= 0.0:
		return
	var margin: float = 18.0
	var usable_w: float = maxf(8.0, w - margin * 2.0)
	var usable_h: float = maxf(8.0, h - margin * 2.0)
	_scale = minf(usable_w / bounds.size.x, usable_h / bounds.size.y)
	var center_world := bounds.position + bounds.size * 0.5
	_offset = Vector2(w, h) * 0.5 - center_world * _scale
	for route_value in routes:
		var points := route_value as PackedVector2Array
		var screen := PackedVector2Array()
		if points != null:
			for p in points:
				var pt := p * _scale + _offset
				screen.append(pt.round() if pixel_mode else pt)
		_screens.append(screen)
	_screen = _screens[0] as PackedVector2Array if not _screens.is_empty() else PackedVector2Array()


func _to_screen(p: Vector2) -> Vector2:
	var v := p * _scale
	if _rotation != 0.0:
		v = v.rotated(_rotation)
	var pt := v + _offset
	return pt.round() if pixel_mode else pt


func _draw() -> void:
	var w := self.size.x
	var h := self.size.y
	var rect := Rect2(Vector2.ZERO, Vector2(w, h))

	draw_style_box(_panel_box(), rect)

	if show_grid:
		_draw_grid(rect)

	if route.is_empty() and routes.is_empty():
		return

	if _screen.is_empty() and _screens.is_empty():
		_compute_transform()

	var aa := not pixel_mode
	if show_route:
		# Каждая дорога сети — своя линия; соединители между дорогами не рисуем.
		for screen_value in _screens:
			var screen_points := screen_value as PackedVector2Array
			if screen_points != null and screen_points.size() >= 2:
				draw_polyline(screen_points, route_glow_color, route_line_width + 3.0, aa)
				draw_polyline(screen_points, route_color, route_line_width, aa)

	# «Пройденный» отрезок имеет смысл только на одиночной дороге.
	if routes.size() <= 1 and has_car and _screen.size() >= 2:
		var along_index: int = clampi(roundi(progress * float(_screen.size() - 1)), 0, _screen.size() - 1) if _has_progress else _nearest_route_index(car_position)
		if along_index >= 1:
			if along_index != _passed_index or _passed.size() != along_index + 1:
				_passed = _screen.slice(0, along_index + 1)
				_passed_index = along_index
			draw_polyline(_passed, progress_color, route_line_width + 0.8, aa)

	if show_checkpoints:
		for cp in checkpoints:
			var point := _to_screen(cp)
			if pixel_mode:
				var r := checkpoint_radius
				draw_rect(Rect2(point - Vector2(r, r), Vector2(r * 2.0, r * 2.0)), checkpoint_color, true)
			else:
				draw_circle(point, checkpoint_radius, checkpoint_color)

	var sp := _to_screen(start_point)
	var fp := _to_screen(finish_point)
	if pixel_mode:
		var sr := start_marker_radius
		draw_rect(Rect2(sp - Vector2(sr + 1.0, sr + 1.0), Vector2((sr + 1.0) * 2.0, (sr + 1.0) * 2.0)), marker_outline_color, true)
		draw_rect(Rect2(sp - Vector2(sr, sr), Vector2(sr * 2.0, sr * 2.0)), start_color, true)
		draw_rect(Rect2(fp - Vector2(sr + 1.0, sr + 1.0), Vector2((sr + 1.0) * 2.0, (sr + 1.0) * 2.0)), marker_outline_color, true)
		draw_rect(Rect2(fp - Vector2(sr, sr), Vector2(sr * 2.0, sr * 2.0)), finish_color, true)
	else:
		draw_circle(sp, start_marker_radius + 1.2, marker_outline_color)
		draw_circle(sp, start_marker_radius, start_color)
		draw_circle(fp, start_marker_radius + 1.2, marker_outline_color)
		draw_circle(fp, start_marker_radius, finish_color)

	if show_ghost and has_ghost:
		var ghost_screen := _to_screen(ghost_position)
		var gs: float = ghost_marker_size
		var g_pts := PackedVector2Array([
			Vector2(0.0, -gs),
			Vector2(gs * 0.65, gs * 0.65),
			Vector2(0.0, gs * 0.3),
			Vector2(-gs * 0.65, gs * 0.65)
		])
		var g_rot := PackedVector2Array()
		for p in g_pts:
			g_rot.append(ghost_screen + p.rotated(-ghost_heading + _rotation))
		draw_circle(ghost_screen, gs * 0.85, ghost_outline_color)
		draw_colored_polygon(g_rot, ghost_color)

	if show_car and has_car:
		var car_screen := _to_screen(car_position)
		var s: float = car_marker_size
		var pts := PackedVector2Array([
			Vector2(0.0, -s),
			Vector2(s * 0.65, s * 0.65),
			Vector2(0.0, s * 0.3),
			Vector2(-s * 0.65, s * 0.65)
		])
		var rotated := PackedVector2Array()
		for p in pts:
			rotated.append(car_screen + p.rotated(-car_heading + _rotation))
		draw_circle(car_screen, s * 0.85, marker_outline_color)
		draw_colored_polygon(rotated, car_color)


## StyleBoxFlat панели, пересобранный только при смене свойств.
func _panel_box() -> StyleBoxFlat:
	var key := "%s|%s|%d|%d|%s|%d|%s" % [
		background_color, border_color, border_width, 0 if pixel_mode else corner_radius,
		shadow_color, 0 if pixel_mode else shadow_size, shadow_offset
	]
	if key == _panel_style_key:
		return _panel_style
	_panel_style_key = key
	_panel_style.bg_color = background_color
	_panel_style.border_color = border_color
	_panel_style.set_border_width_all(border_width)
	_panel_style.set_corner_radius_all(0 if pixel_mode else corner_radius)
	_panel_style.shadow_color = shadow_color
	_panel_style.shadow_size = 0 if pixel_mode else shadow_size
	_panel_style.shadow_offset = shadow_offset
	return _panel_style


func _nearest_route_index(p: Vector2) -> int:
	var best: int = 0
	var best_dist: float = INF
	var sp := _to_screen(p)
	for i in range(_screen.size()):
		var d: float = sp.distance_squared_to(_screen[i])
		if d < best_dist:
			best_dist = d
			best = i
	return best


func _draw_grid(rect: Rect2) -> void:
	if _rotation != 0.0:
		# GTA: сетка вращается вместе с картой, как на мини-карте GTA.
		_draw_grid_rotated(rect)
		return
	if pixel_mode:
		var step := 24.0
		var x := step
		while x < rect.size.x - 4.0:
			draw_line(Vector2(x, 6.0), Vector2(x, rect.size.y - 6.0), grid_color, 1.0)
			x += step
		var y := step
		while y < rect.size.y - 4.0:
			draw_line(Vector2(6.0, y), Vector2(rect.size.x - 6.0, y), grid_color, 1.0)
			y += step
		return
	var cx: float = rect.size.x * 0.5
	var cy: float = rect.size.y * 0.5
	draw_line(Vector2(cx, 10.0), Vector2(cx, rect.size.y - 10.0), grid_color, 1.0)
	draw_line(Vector2(10.0, cy), Vector2(rect.size.x - 10.0, cy), grid_color, 1.0)


## GTA: сетка вращается вместе с картой вокруг центра панели.
func _draw_grid_rotated(rect: Rect2) -> void:
	var cx: float = rect.size.x * 0.5
	var cy: float = rect.size.y * 0.5
	var step: float = 24.0
	if not pixel_mode:
		step = 48.0
	var endpoints := PackedVector2Array()
	var x: float = step
	while x < rect.size.x - 4.0:
		endpoints.append(Vector2(x, 8.0))
		endpoints.append(Vector2(x, rect.size.y - 8.0))
		x += step
	var y: float = step
	while y < rect.size.y - 4.0:
		endpoints.append(Vector2(8.0, y))
		endpoints.append(Vector2(rect.size.x - 8.0, y))
		y += step
	for i in range(0, endpoints.size(), 2):
		var a := _rotate_around(endpoints[i], cx, cy)
		var b := _rotate_around(endpoints[i + 1], cx, cy)
		draw_line(a, b, grid_color, 1.0)


func _rotate_around(p: Vector2, cx: float, cy: float) -> Vector2:
	return Vector2(cx, cy) + (p - Vector2(cx, cy)).rotated(_rotation)
