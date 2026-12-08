@tool
class_name GrassField
extends Node3D

## Травяной ковёр на холмах за обстановкой трассы.
##
## Пропсы травы (`ground_cover_prop_ids`) растут полосой вдоль дороги и дальше
## `max_offset` не заходят: склоны в глубине карты остаются голыми «полями из
## полигонов». Ковёр закрывает всю площадь карты — плотная сетка кустиков,
## собранная в MultiMesh по чанкам, и один шейдер
## `shaders/grass_field.gdshader` на всех.
##
## Всё живое — uniform'ы одного материала: ветер и волна по полю, влага и снег
## из погоды трассы (`RallyWeatherConfig`), колея от машины (`car_trail`).
## Числа живут в RallyStageSettings (группа «Трава на холмах»), здесь только
## сборка и передача значений.
##
## Цена: один MultiMesh на чанк (80 м по умолчанию), поэтому даже на карте
## 800×800 это около сотни узлов. Дальние чанки отсекаются
## `visibility_range_end`, а кустик гаснет по альфе ещё раньше — за счёт
## `far_fade_*` в шейдере, поэтому стена травы не «выскакивает».
##
## Трава ничего не решает в физике: колею видит только шейдер, коллизий у
## кустиков нет.

const SHADER_PATH := "res://shaders/grass_field.gdshader"
const FALLBACK_TEXTURE := "res://textures/environment/grass_1.png"
## Сколько точек недавнего пути машины шейдер держит как колею. Должно
## совпадать с TRAIL_MAX в grass_field.gdshader — это сверяет тест.
const TRAIL_MAX := 5
## Кустик — столько скрещённых карточек: одна карточка «плоская» сбоку.
const BLADE_QUADS := 3
## Отсечка «машина стоит»: на месте колея не тянется, только приминается.
const TRAIL_MIN_KMH := 3.0
## Класть кустик чуть ниже земли: подошва не висит над склоном.
const GROUND_SINK := 0.06

## Сколько кустиков реально стоит в мире (отладка и тесты).
var instance_count: int = 0
## Сколько чанков MultiMesh собрано.
var chunk_count: int = 0

var _material: ShaderMaterial = null
var _mesh: ArrayMesh = null
## Недавний путь машины: (x, z, сила приминания). [0] — сама машина.
var _trail: Array[Vector3] = []
var _trail_data := PackedVector4Array()
var _trail_dirty: bool = true
var _press_radius: float = 2.2
var _trail_recover: float = 0.075
var _wind_strength: float = 1.0
var _draw_distance: float = 150.0


## Собрать поле в прямоугольнике `rect` (мировые XZ, внутри рельефа).
## `height_at` — высота земли, `field_at` — плотность травы в точке (0 — нет).
## Возвращает false, если ставить нечего (нет шейдера, нулевая площадь).
## Функция асинхронная: длинная сборка отдаёт кадр экрану загрузки.
func build(
	cfg: RallyStageSettings,
	budget: int,
	rect: Rect2,
	height_at: Callable,
	field_at: Callable
) -> bool:
	clear()
	if cfg == null or rect.size.x <= 8.0 or rect.size.y <= 8.0:
		return false
	if not height_at.is_valid():
		return false
	var density: float = maxf(cfg.grass_field_density, 0.0)
	if density <= 0.0:
		return false
	var shader := load(SHADER_PATH) as Shader
	if shader == null:
		push_warning("GrassField: не найден шейдер %s" % SHADER_PATH)
		return false
	_mesh = _make_blade_mesh()
	if _mesh == null:
		return false
	_material = ShaderMaterial.new()
	_material.shader = shader
	_configure_material(cfg)
	_press_radius = maxf(0.4, cfg.grass_field_press_radius)
	_trail_recover = maxf(0.0, cfg.grass_field_trail_recover)
	_wind_strength = maxf(0.0, cfg.grass_field_wind_strength)

	# Шаг сетки — по плотности у дороги. Дальше плотность падает (полоса
	# `field_at`), а бюджет добирается разрежением: см. пробу ниже.
	var step: float = maxf(1.0 / sqrt(density), 0.35)
	budget = maxi(256, budget)

	# Чанки: крупнее карта — крупнее чанк, чтобы число узлов осталось в бюджете.
	var chunk: float = maxf(24.0, cfg.grass_field_chunk_size)
	var max_chunks: int = maxi(1, cfg.grass_field_max_chunks)
	var cols: int = maxi(1, ceili(rect.size.x / chunk))
	var rows: int = maxi(1, ceili(rect.size.y / chunk))
	while cols * rows > max_chunks:
		chunk *= 1.2
		cols = maxi(1, ceili(rect.size.x / chunk))
		rows = maxi(1, ceili(rect.size.y / chunk))

	var slope_limit: float = clampf(cfg.grass_field_slope_limit, 1.0, 89.0)
	var patch_strength: float = clampf(cfg.grass_field_patch_strength, 0.0, 0.95)
	var height_range: Vector2 = Vector2(
		maxf(0.05, minf(cfg.grass_field_height.x, cfg.grass_field_height.y)),
		maxf(0.05, maxf(cfg.grass_field_height.x, cfg.grass_field_height.y))
	)
	var width_range: Vector2 = Vector2(
		maxf(0.05, minf(cfg.grass_field_width.x, cfg.grass_field_width.y)),
		maxf(0.05, maxf(cfg.grass_field_width.x, cfg.grass_field_width.y))
	)
	var ilen: int = maxi(1, ceili(rect.size.x / step))
	var jlen: int = maxi(1, ceili(rect.size.y / step))
	# Огромная карта (потоковая трасса на десятки километров) иначе перебирает
	# миллионы клеток на загрузке: шаг поля растёт, ковёр редеет, но остаётся.
	var cell_cap: int = maxi(4096, cfg.grass_field_max_cells)
	while ilen * jlen > cell_cap and step < 6.0:
		step *= 1.2
		ilen = maxi(1, ceili(rect.size.x / step))
		jlen = maxi(1, ceili(rect.size.y / step))
	var clump_growth: float = clampf(cfg.grass_field_clump_growth, 1.0, 3.0)
	# Проба: редкая сетка (каждая 4-я строка и столбец) показывает, сколько
	# кустиков выйдет на самом деле. Дальше они разрежаются равномерно, чтобы
	# бюджет не растягивал шаг и не убивал плотность у дороги.
	const PROBE := 4
	# Карта занятых крупных клеток из той же пробы. Поле — полоса вдоль дороги:
	# без этой маски вторая (плотная) сетка перебирает километры пустых склонов
	# и тратит на них кадры загрузки.
	var probe_cols: int = maxi(1, ceili(float(ilen) / float(PROBE)))
	var probe_rows: int = maxi(1, ceili(float(jlen) / float(PROBE)))
	var occupied := PackedByteArray()
	occupied.resize(probe_cols * probe_rows)
	var taken_rows := PackedByteArray()
	taken_rows.resize(probe_rows)
	var probe_hits: int = 0
	var pj: int = 0
	for j in range(0, jlen, PROBE):
		var pz: float = rect.position.y + (float(j) + 0.5) * step
		var pi: int = 0
		for i in range(0, ilen, PROBE):
			var px: float = rect.position.x + (float(i) + 0.5) * step
			var probe: Vector2 = field_at.call(px, pz) if field_at.is_valid() else Vector2.ONE
			if probe.x <= 0.0 or _hash01(px * 11.7, pz * 5.3) > probe.x:
				pi += 1
				continue
			probe_hits += 1
			occupied[pj * probe_cols + pi] = 1
			taken_rows[pj] = 1
			pi += 1
		pj += 1
		if pj % 64 == 0:
			# Проба тоже длинная: на большой карте отдаём кадр, иначе экран
			# загрузки замирает ещё до первой травинки.
			await get_tree().process_frame
			if not is_inside_tree():
				return false
	await get_tree().process_frame
	if not is_inside_tree():
		return false
	var estimated: float = float(probe_hits) * float(PROBE * PROBE)
	var keep: float = 1.0 if estimated <= float(budget) else float(budget) / estimated
	# Ячейка -> массив трансформаций и массив custom-данных (Array, а не
	# Packed*Array: packed-типы возвращаются из словаря копией).
	var buckets: Dictionary = {}
	for j in range(jlen):
		# Пустой крупный ряд пропускаем целиком: трава есть только в полосе.
		if taken_rows[int(float(j) / float(PROBE))] == 0:
			continue
		if j % 24 == 23:
			# Сборка поля не должна замораживать экран загрузки: раз в 24 ряда
			# отдаём кадр (поле на большой карте — сотни тысяч проб).
			await get_tree().process_frame
			if not is_inside_tree():
				return false
		var z0: float = rect.position.y + float(j) * step
		var mask_row: int = int(float(j) / float(PROBE)) * probe_cols
		for i in range(ilen):
			if occupied[mask_row + int(float(i) / float(PROBE))] == 0:
				continue
			var x0: float = rect.position.x + float(i) * step
			# Дрожание сетки: без него поле читается рядами.
			var x: float = x0 + _hash01(x0 * 0.731, z0 * 1.137) * step
			var z: float = z0 + _hash01(x0 * 1.313, z0 * 0.617) * step
			if x >= rect.end.x or z >= rect.end.y:
				continue
			# Плотность поля: 0 — травы нет (полотно, вода, за полосой),
			# 1 — как задано настройкой. Второй компонент — «дальность» 0..1.
			var info: Vector2 = field_at.call(x, z) if field_at.is_valid() else Vector2.ONE
			if info.x <= 0.0:
				continue
			# Разрежение под бюджет: тот же хеш, что в пробе, чтобы поле не
			# «переезжало» при изменении бюджета.
			if _hash01(x * 11.7, z * 5.3) > info.x * keep:
				continue
			var ground: float = float(height_at.call(x, z))
			# Склон: на скалах трава не держится и «стоит» торчком из камня.
			var dx: float = float(height_at.call(x + 0.5, z)) - float(height_at.call(x - 0.5, z))
			var dz: float = float(height_at.call(x, z + 0.5)) - float(height_at.call(x, z - 0.5))
			if rad_to_deg(atan(Vector2(dx, dz).length())) > slope_limit:
				continue
			# Крупные пятна высоты: где-то трава по пояс, где-то по колено.
			var patch: float = _patch01(x, z, 18.0, 3.7)
			var patch_scale: float = lerpf(1.0 - patch_strength, 1.0 + patch_strength, patch)
			var h1: float = _hash01(x * 3.11 + 5.7, z * 2.73)
			var h2: float = _hash01(x * 7.31, z * 4.19 + 3.3)
			var h3: float = _hash01(x * 1.91 + 9.1, z * 6.43 + 1.7)
			# Дальняя трава — крупные редкие кустики: на 150 м один и тот же
			# силуэт всё равно не разобрать, а карточек в кадре меньше.
			var far: float = clampf(info.y, 0.0, 1.0)
			var clump: float = lerpf(1.0, clump_growth, far)
			var blade_height: float = lerpf(height_range.x, height_range.y, h1) * patch_scale * lerpf(1.0, 1.2, far)
			var blade_width: float = lerpf(width_range.x, width_range.y, h2) * clump
			# Сухие пятна кластерами по 12 м: ровный зелёный ковёр скучен.
			var dry: float = clampf(_patch01(x, z, 12.0, 11.3) * 1.6 - 0.35, 0.0, 1.0)
			var blade_basis := Basis(Vector3.UP, h3 * TAU) * Basis.from_scale(
				Vector3(blade_width, blade_height, blade_width)
			)
			var cx: int = clampi(int((x - rect.position.x) / chunk), 0, cols - 1)
			var cz: int = clampi(int((z - rect.position.y) / chunk), 0, rows - 1)
			var key: int = cz * cols + cx
			# Dictionary в Godot 4 не бывает null: у .get() обязано быть
			# значение по умолчанию, иначе «assign Nil to Dictionary».
			var bucket: Dictionary = buckets.get(key, {})
			if bucket.is_empty():
				bucket = {"xform": [], "custom": []}
				buckets[key] = bucket
			var xform_list: Array = bucket["xform"]
			var custom_list: Array = bucket["custom"]
			xform_list.append(Transform3D(blade_basis, Vector3(x, ground - GROUND_SINK, z)))
			# INSTANCE_CUSTOM: (фаза ветра, жёсткость, запас высоты, сухость).
			custom_list.append(Color(h1, h2, clampf(patch_scale * 0.5, 0.0, 1.0), dry))
	var built: int = 0
	for key in buckets:
		var payload: Dictionary = buckets[key]
		_build_chunk(int(key), payload, cols, chunk, rect)
		built += 1
		if built % 16 == 15:
			await get_tree().process_frame
			if not is_inside_tree():
				return false
	return instance_count > 0


## Погода трассы: ветер, влага, снег и цвет солнца едут в шейдер поля.
## Вызывается из _configure_world() — там же, где обновляются полотно и земля.
func apply_weather(wind_speed: float, wind_direction_deg: float, wetness: float, snow_cover: float, sun_color: Color) -> void:
	if _material == null:
		return
	var wind: float = maxf(wind_speed, 0.0)
	# Штиль всё равно шевелит поле: полностью замершая трава читается картинкой.
	_material.set_shader_parameter("wind_speed", clampf(0.9 + wind * 0.14, 0.2, 6.0))
	_material.set_shader_parameter("wind_strength", _wind_strength * clampf(0.35 + wind * 0.07, 0.05, 2.0))
	_material.set_shader_parameter("gust_amount", clampf(0.25 + wind * 0.028, 0.0, 1.0))
	var radians: float = deg_to_rad(wind_direction_deg)
	_material.set_shader_parameter("wind_direction", Vector2(cos(radians), sin(radians)))
	_material.set_shader_parameter("wetness", clampf(wetness, 0.0, 1.0))
	_material.set_shader_parameter("snow_cover", clampf(snow_cover, 0.0, 1.0))
	_material.set_shader_parameter("sun_color", Vector3(sun_color.r, sun_color.g, sun_color.b))


## Кадр: тянем колею за машиной и распрямляем её хвост.
func tick(delta: float, car_position: Vector3, speed_kmh: float) -> void:
	if _material == null:
		return
	if _decay_trail(delta):
		_trail_dirty = true
	if speed_kmh > TRAIL_MIN_KMH:
		var point := Vector2(car_position.x, car_position.z)
		if _trail.is_empty():
			_trail.append(Vector3(point.x, point.y, 1.0))
			_trail_dirty = true
		else:
			var head: Vector3 = _trail[0]
			var moved: float = Vector2(head.x - point.x, head.y - point.y).length()
			if moved >= maxf(_press_radius * 1.2, 1.5):
				_trail.insert(0, Vector3(point.x, point.y, 1.0))
				while _trail.size() > TRAIL_MAX:
					_trail.pop_back()
			else:
				_trail[0] = Vector3(point.x, point.y, 1.0)
			_trail_dirty = true
	if _trail_dirty:
		_write_trail()


## Убрать поле и забыть колею (пересборка мира, смена трассы).
func clear() -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()
	instance_count = 0
	chunk_count = 0
	_trail.clear()
	_trail_dirty = true
	_material = null
	_mesh = null


## Материал поля: один на все чанки, поэтому обновляется один раз.
func _configure_material(cfg: RallyStageSettings) -> void:
	if _material == null:
		return
	var texture: Texture2D = cfg.grass_field_texture
	if texture == null:
		texture = load(FALLBACK_TEXTURE) as Texture2D
	_material.set_shader_parameter("albedo_texture", texture)
	_material.set_shader_parameter("alpha_cutoff", clampf(cfg.grass_field_alpha_cutoff, 0.05, 0.95))
	_material.set_shader_parameter("base_color", _vec3(cfg.grass_field_color))
	_material.set_shader_parameter("tip_color", _vec3(cfg.grass_field_tip_color))
	_material.set_shader_parameter("dry_color", _vec3(cfg.grass_field_dry_color))
	_material.set_shader_parameter("color_variation", clampf(cfg.grass_field_color_variation, 0.0, 1.0))
	_material.set_shader_parameter("wave_scale", clampf(cfg.grass_field_wave_scale, 0.01, 1.0))
	_material.set_shader_parameter("press_height", clampf(cfg.grass_field_press_depth, 0.0, 1.5))
	_draw_distance = maxf(cfg.grass_field_draw_distance, 20.0)
	var fade: float = clampf(cfg.grass_field_fade_distance, 1.0, _draw_distance - 1.0)
	_material.set_shader_parameter("far_fade_end", _draw_distance)
	_material.set_shader_parameter("far_fade_start", _draw_distance - fade)
	_material.set_shader_parameter(
		"vertex_snap", clampf(cfg.grass_field_vertex_snap, 0.0, 1.0) if cfg.ps1_enabled else 0.0
	)
	_material.set_shader_parameter("resolution_y", float(cfg.retro_resolution_height))


func _build_chunk(key: int, bucket: Dictionary, cols: int, chunk: float, rect: Rect2) -> void:
	var xforms: Array = bucket["xform"]
	var customs: Array = bucket["custom"]
	var count: int = xforms.size()
	if count <= 0 or _material == null or _mesh == null:
		return
	@warning_ignore("integer_division")
	var cx: int = key % cols
	@warning_ignore("integer_division")
	var cz: int = key / cols
	# Своя система отсчёта у чанка: float не «плывёт» на краю большой карты.
	var centre := Vector3(
		rect.position.x + (float(cx) + 0.5) * chunk,
		0.0,
		rect.position.y + (float(cz) + 0.5) * chunk
	)
	for i in range(count):
		var point: Transform3D = xforms[i]
		centre.y += point.origin.y
	centre.y /= float(count)
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_custom_data = true
	multimesh.mesh = _mesh
	multimesh.instance_count = count
	# Габарит чанка считаем сами: смещение вершин в шейдере (ветер, колея) в
	# AABB меша не входит, и без запаса кустик мигает на краю кадра.
	var low_y: float = INF
	var high_y: float = -INF
	for i in range(count):
		var xform: Transform3D = xforms[i]
		xform.origin -= centre
		low_y = minf(low_y, xform.origin.y)
		high_y = maxf(high_y, xform.origin.y)
		multimesh.set_instance_transform(i, xform)
		var custom: Color = customs[i]
		multimesh.set_instance_custom_data(i, custom)
	var reach: float = chunk * 0.75 + 2.0
	var box := AABB(
		Vector3(-reach, low_y - 2.0, -reach),
		Vector3(reach * 2.0, maxf(high_y - low_y, 1.0) + 6.0, reach * 2.0)
	)
	var instance := MultiMeshInstance3D.new()
	instance.name = "Grass_%d_%d" % [cx, cz]
	instance.position = centre
	instance.multimesh = multimesh
	instance.material_override = _material
	# Кустик — две-три карточки: в теневом проходе они дают кашу, а тень от
	# травы всё равно не читается на скорости.
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# Чанк живёт дольше своего дальнего предела: кустики гаснут по альфе, а
	# узел исчезает, когда в нём уже нечего показывать.
	instance.visibility_range_end = _draw_distance + chunk
	instance.visibility_range_end_margin = 20.0
	instance.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
	instance.custom_aabb = box
	add_child(instance)
	instance_count += count
	chunk_count += 1


## Кустик: несколько скрещённых карточек 1×1 м с корнем в (0,0,0).
## UV.y = 0 у корня — по нему шейдер считает вес качания.
func _make_blade_mesh() -> ArrayMesh:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	for quad in range(BLADE_QUADS):
		var angle: float = PI * float(quad) / float(BLADE_QUADS)
		var half := Vector3(cos(angle), 0.0, sin(angle)) * 0.5
		var base: int = vertices.size()
		vertices.append(-half)
		vertices.append(half)
		vertices.append(half + Vector3.UP)
		vertices.append(-half + Vector3.UP)
		for _step in range(4):
			# Нормаль — вверх: карточка ловит свет как земля, а не как ширма.
			normals.append(Vector3.UP)
		uvs.append(Vector2(0.0, 0.0))
		uvs.append(Vector2(1.0, 0.0))
		uvs.append(Vector2(1.0, 1.0))
		uvs.append(Vector2(0.0, 1.0))
		indices.append_array(PackedInt32Array([base, base + 1, base + 2, base, base + 2, base + 3]))
	var surface: Array = []
	surface.resize(Mesh.ARRAY_MAX)
	surface[Mesh.ARRAY_VERTEX] = vertices
	surface[Mesh.ARRAY_NORMAL] = normals
	surface[Mesh.ARRAY_TEX_UV] = uvs
	surface[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, surface)
	return mesh


## Хвост колеи распрямляется сам: примятая трава встаёт за несколько секунд.
func _decay_trail(delta: float) -> bool:
	if _trail_recover <= 0.0 or _trail.size() <= 1 or delta <= 0.0:
		return false
	var changed: bool = false
	for i in range(1, _trail.size()):
		var point: Vector3 = _trail[i]
		if point.z <= 0.0:
			continue
		_trail[i] = Vector3(point.x, point.y, maxf(point.z - _trail_recover * delta, 0.0))
		changed = true
	while _trail.size() > 1 and _trail[_trail.size() - 1].z <= 0.02:
		_trail.pop_back()
	return changed


## Отдать колею в шейдер. Одна точка тоже годна: шейдер повторяет её, чтобы
## стоящая в траве машина приминала траву под собой.
func _write_trail() -> void:
	if _material == null:
		return
	var count: int = maxi(_trail.size(), 2)
	_trail_data.resize(TRAIL_MAX)
	for i in range(TRAIL_MAX):
		var index: int = mini(i, _trail.size() - 1)
		if _trail.is_empty():
			_trail_data[i] = Vector4.ZERO
			continue
		var point: Vector3 = _trail[index]
		_trail_data[i] = Vector4(point.x, point.y, point.z, _press_radius)
	_material.set_shader_parameter("car_trail", _trail_data)
	_material.set_shader_parameter("car_trail_count", float(count))
	_trail_dirty = false


static func _vec3(color: Color) -> Vector3:
	return Vector3(color.r, color.g, color.b)


## Детерминированный «белый шум» по координате: поле одинаково от сборки к
## сборке, но кустики не повторяют друг друга.
static func _hash01(x: float, z: float) -> float:
	var value: float = sin(x * 12.9898 + z * 78.233) * 43758.5453
	return value - floor(value)


## Гладкое пятно 0..1 с ячейкой `cell` метров: билинейная смесь угловых
## хешей. Квадратные «пятна» по сетке читаются как плитка, поэтому углы
## сглаживаются (smoothstep), а не берутся напрямую.
static func _patch01(x: float, z: float, cell: float, salt: float) -> float:
	var size: float = maxf(cell, 0.5)
	var gx: float = floorf(x / size)
	var gz: float = floorf(z / size)
	var tx: float = clampf(x / size - gx, 0.0, 1.0)
	var tz: float = clampf(z / size - gz, 0.0, 1.0)
	tx = tx * tx * (3.0 - 2.0 * tx)
	tz = tz * tz * (3.0 - 2.0 * tz)
	var h00: float = _hash01(gx * 17.0 + salt, gz * 23.0)
	var h10: float = _hash01((gx + 1.0) * 17.0 + salt, gz * 23.0)
	var h01: float = _hash01(gx * 17.0 + salt, (gz + 1.0) * 23.0)
	var h11: float = _hash01((gx + 1.0) * 17.0 + salt, (gz + 1.0) * 23.0)
	return lerpf(lerpf(h00, h10, tx), lerpf(h01, h11, tx), tz)
