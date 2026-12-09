@tool
class_name GrassField
extends Node3D

## Травяной ковёр под машиной: поле едет за ней чанками.
##
## Пропсы травы (`ground_cover_prop_ids`) растут полосой вдоль дороги, а
## склоны в глубине карты оставались голыми «полями из полигонов». Статичный
## ковёр на всю карту проблему не решал: на 4-километровую трассу нужен
## миллион кустиков, и бюджет размазывался в редкие «кусты». Поэтому поле
## собирается чанками вокруг машины: видимый круг радиусом
## `grass_field_draw_distance` всегда плотный, а дальше травы и не видно
## (её режет `far_fade_*` в шейдере).
##
## Кустик — три скрещённые карточки высотой по колено, поставленные по
## мировой сетке с дрожанием; плотность задана в кустиках на метр
## (`grass_field_density`), поэтому поле одинаково густое и у дороги, и на
## холмах. Чанк — один `MultiMesh`, содержимое чанка зависит только от его
## координат, поэтому при переезде ничего не «перескакивает».
##
## Всё живое — uniform'ы одного материала: ветер и волна по полю, влага и снег
## из погоды трассы (`RallyWeatherConfig`), колея от машины (`car_trail`).
## Числа живут в RallyStageSettings (группа «Трава на холмах»), здесь только
## сборка и передача значений.
##
## Трава ничего не решает в физике: колею видит только шейдер, коллизий у
## кустиков нет.

const SHADER_PATH := "res://shaders/grass_field.gdshader"
const FALLBACK_TEXTURE := "res://textures/environment/grass_1.png"
## Сколько точек недавнего пути машины шейдер держит как колею. Должно
## совпадать с TRAIL_MAX в grass_field.gdshader — это сверяет тест.
const TRAIL_MAX := 5
## Кустик — столько скрещённых карточек: одна карточка «плоская» сбоку.
## Было 3 — 6 треугольников на кустик, стало 2 — 4 триса, ~33% экономии
## на fill-rate и вертексе при той же кроне (угол 90° достаточно).
const BLADE_QUADS := 2
## Отсечка «машина стоит»: на месте колея не тянется, только приминается.
const TRAIL_MIN_KMH := 3.0
## Класть кустик чуть ниже земли: подошва не висит над склоном.
const GROUND_SINK := 0.06
## Нижняя граница стороны чанка, м: мельче — точнее отсечение, но больше
## узлов MultiMesh в поле.
const MIN_CHUNK := 20.0
## Сколько чанков поле достраивает за кадр: больше — быстрее заполняется,
## но заметнее подёргивание кадра.
const CHUNKS_PER_FRAME := 1
## Потолок шага сетки, м: на слабой машине поле редеет, но не исчезает.
const MAX_STEP := 3.0
## Что собрать на экране загрузки, м: остальной круг достроится само за
## несколько кадров, пока машина стоит на старте.
const PRIME_RADIUS := 110.0

## Сколько кустиков реально стоит в мире (отладка и тесты).
var instance_count: int = 0
## Сколько чанков MultiMesh собрано.
var chunk_count: int = 0
## Сколько чанков ещё ждёт сборки (0 — поле заполнено вокруг машины).
var pending_chunks: int = 0
## Шаг сетки поля, м (для лога и тестов).
var step_size: float:
	get:
		return _step
## Радиус круга травы вокруг машины, м.
var draw_distance: float:
	get:
		return _draw_distance

var _material: ShaderMaterial = null
var _mesh: ArrayMesh = null
## Недавний путь машины: (x, z, сила приминания). [0] — сама машина.
var _trail: Array[Vector3] = []
var _trail_data := PackedVector4Array()
var _trail_dirty: bool = true
var _press_radius: float = 2.2
var _trail_recover: float = 0.075
var _wind_strength: float = 1.0

# Сборка: запоминается в setup(), чтобы чанки можно было строить и в кадре.
var _height_at: Callable
var _field_at: Callable
var _draw_distance: float = 150.0
var _chunk: float = 32.0
var _step: float = 1.0
var _cells: int = 32
var _height_range: Vector2 = Vector2(0.35, 0.75)
var _width_range: Vector2 = Vector2(0.45, 0.75)
var _slope_limit: float = 34.0
var _patch_strength: float = 0.25
var _clump_growth: float = 1.35
var _max_chunks: int = 160

## Собранные чанки: Vector2i -> MultiMeshInstance3D (null — чанк пустой).
var _chunks: Dictionary = {}
## Очередь сборки: сначала ближние кольца вокруг машины.
var _wanted: Array[Vector2i] = []
var _wanted_index: int = 0
var _focus_cell := Vector2i(1 << 30, 1 << 30)


## Подготовить поле: шейдер, материал, шаг сетки, размер чанка.
## `height_at` — высота земли, `field_at` — плотность травы в точке (0 — нет).
## Возвращает false, если ставить нечего (нет шейдера, нулевая плотность).
func setup(
	cfg: RallyStageSettings,
	budget: int,
	height_at: Callable,
	field_at: Callable
) -> bool:
	clear()
	if cfg == null or not height_at.is_valid():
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
	_height_at = height_at
	_field_at = field_at
	_configure_material(cfg)
	_press_radius = maxf(0.4, cfg.grass_field_press_radius)
	_trail_recover = maxf(0.0, cfg.grass_field_trail_recover)
	_wind_strength = maxf(0.0, cfg.grass_field_wind_strength)
	_slope_limit = clampf(cfg.grass_field_slope_limit, 1.0, 89.0)
	_patch_strength = clampf(cfg.grass_field_patch_strength, 0.0, 0.95)
	_clump_growth = clampf(cfg.grass_field_clump_growth, 1.0, 3.0)
	_height_range = _range(cfg.grass_field_height)
	_width_range = _range(cfg.grass_field_width)
	_chunk = clampf(cfg.grass_field_chunk_size, MIN_CHUNK, 96.0)
	_max_chunks = maxi(4, cfg.grass_field_max_chunks)
	# Плотность задана в кустиках на метр, поэтому шаг сетки — корень из неё.
	# Бюджет не «размазывает» плотность, а бережёт кадр: если видимый круг не
	# влезает в бюджет, шаг растёт. Иначе у дороги поле осталось бы редким.
	var step: float = maxf(1.0 / sqrt(density), 0.30)
	var visible_area: float = PI * _draw_distance * _draw_distance
	while visible_area / (step * step) > float(maxi(512, budget)) and step < MAX_STEP:
		step *= 1.1
	# Шаг подгоняем под размер чанка: целое число клеток в чанке. Иначе сетка
	# у каждого чанка своя и между чанками остаётся пустая полоска — поле
	# читается плиткой 32×32 м.
	_cells = maxi(4, int(roundf(_chunk / step)))
	_step = _chunk / float(_cells)
	return true


## Собрать поле вокруг точки сразу (экран загрузки): видимый круг целиком,
## чтобы на старте не было «лысины» перед машиной.
func prime(center: Vector3) -> void:
	await get_tree().process_frame
	if not is_inside_tree() or _material == null:
		return
	_refill(center)
	var built: int = 0
	while _wanted_index < _wanted.size():
		if _chunks.size() >= _max_chunks:
			break
		if _chunk_gap(_wanted[_wanted_index], center) > PRIME_RADIUS:
			break
		_build_next()
		built += 1
		if built % 4 == 3:
			await get_tree().process_frame
			if not is_inside_tree():
				return
	pending_chunks = _wanted.size() - _wanted_index


## Кадр: достроить недостающие чанки у машины и убрать те, что уехали.
## Вызывается из `_update_grass()` рядом с `tick()`.
func update_focus(center: Vector3) -> void:
	if _material == null:
		return
	var cell := Vector2i(floori(center.x / _chunk), floori(center.z / _chunk))
	if cell != _focus_cell:
		_focus_cell = cell
		_drop_far(center)
		_refill(center)
	var budget: int = CHUNKS_PER_FRAME
	while budget > 0 and _wanted_index < _wanted.size():
		if _chunks.size() >= _max_chunks:
			break
		_build_next()
		budget -= 1
	pending_chunks = _wanted.size() - _wanted_index


## Пересобрать очередь: кольца чанков вокруг машины, ближние — первыми.
func _refill(center: Vector3) -> void:
	_wanted.clear()
	_wanted_index = 0
	var radius: int = int(ceil(_draw_distance / _chunk)) + 1
	var cx0: int = floori(center.x / _chunk)
	var cz0: int = floori(center.z / _chunk)
	for ring in range(radius + 1):
		for cz in range(cz0 - ring, cz0 + ring + 1):
			for cx in range(cx0 - ring, cx0 + ring + 1):
				if maxi(absi(cx - cx0), absi(cz - cz0)) != ring:
					continue
				var key := Vector2i(cx, cz)
				if _chunks.has(key):
					continue
				# Кольцо по клеткам — квадрат, а видно круг: углы не нужны.
				if _chunk_gap(key, center) > _draw_distance:
					continue
				_wanted.append(key)


## Чанки, которые больше не видно, отдать обратно: память и узлы не копятся.
func _drop_far(center: Vector3) -> void:
	var limit: float = _draw_distance + _chunk * 1.5
	var gone: Array[Vector2i] = []
	for key in _chunks:
		if _chunk_gap(key, center) > limit:
			gone.append(key)
	for key in gone:
		_free_chunk(key)


func _free_chunk(key: Vector2i) -> void:
	var node: MultiMeshInstance3D = _chunks.get(key, null)
	if node != null:
		instance_count = maxi(0, instance_count - node.multimesh.instance_count)
		chunk_count = maxi(0, chunk_count - 1)
		remove_child(node)
		node.queue_free()
	_chunks.erase(key)


func _build_next() -> void:
	while _wanted_index < _wanted.size():
		var key: Vector2i = _wanted[_wanted_index]
		_wanted_index += 1
		if not _chunks.has(key):
			_build_chunk(key)
			return


## Насколько близко чанк подходит к точке, м (0 — точка внутри чанка).
func _chunk_gap(key: Vector2i, center: Vector3) -> float:
	var rect: Rect2 = _chunk_rect(key)
	var nearest := Vector2(
		clampf(center.x, rect.position.x, rect.end.x),
		clampf(center.z, rect.position.y, rect.end.y)
	)
	return nearest.distance_to(Vector2(center.x, center.z))


func _chunk_rect(key: Vector2i) -> Rect2:
	return Rect2(
		Vector2(float(key.x) * _chunk, float(key.y) * _chunk),
		Vector2(_chunk, _chunk)
	)


## Собрать один чанк: кустики по мировой сетке с дрожанием.
## Содержимое зависит только от координат чанка, поэтому при переезде поле
## не «перескакивает» и не мерцает.
func _build_chunk(key: Vector2i) -> void:
	var rect: Rect2 = _chunk_rect(key)
	var xforms: Array = []
	var customs: Array = []
	for j in range(_cells):
		var z0: float = rect.position.y + float(j) * _step
		for i in range(_cells):
			var x0: float = rect.position.x + float(i) * _step
			# Дрожание сетки: без него поле читается рядами. Точка не может
			# «уехать» в чужой чанк: клетка целиком принадлежит одному.
			var x: float = x0 + _hash01(x0 * 0.731, z0 * 1.137) * _step
			var z: float = z0 + _hash01(x0 * 1.313, z0 * 0.617) * _step
			# Плотность поля: 0 — травы нет (полотно, вода, скала), 1 — как
			# задано настройкой. Второй компонент — «дальность» 0..1.
			var info: Vector2 = _field_at.call(x, z) if _field_at.is_valid() else Vector2.ONE
			if info.x <= 0.0:
				continue
			# Прорежение по тому же хешу, что и дрожание: поле детерминировано.
			if _hash01(x * 11.7, z * 5.3) > info.x:
				continue
			var ground: float = float(_height_at.call(x, z))
			# Склон: на скалах трава не держится и «стоит» торчком из камня.
			var dx: float = float(_height_at.call(x + 0.5, z)) - float(_height_at.call(x - 0.5, z))
			var dz: float = float(_height_at.call(x, z + 0.5)) - float(_height_at.call(x, z - 0.5))
			if rad_to_deg(atan(Vector2(dx, dz).length())) > _slope_limit:
				continue
			# Крупные пятна высоты: где-то трава по пояс, где-то по колено.
			var patch: float = _patch01(x, z, 18.0, 3.7)
			var patch_scale: float = lerpf(1.0 - _patch_strength, 1.0 + _patch_strength, patch)
			var h1: float = _hash01(x * 3.11 + 5.7, z * 2.73)
			var h2: float = _hash01(x * 7.31, z * 4.19 + 3.3)
			var h3: float = _hash01(x * 1.91 + 9.1, z * 6.43 + 1.7)
			# Дальняя трава — крупнее и реже: тот же силуэт на 120 м не
			# разобрать, а карточек в кадре меньше.
			var far: float = clampf(info.y, 0.0, 1.0)
			var clump: float = lerpf(1.0, _clump_growth, far)
			var blade_height: float = lerpf(_height_range.x, _height_range.y, h1) * patch_scale * lerpf(1.0, 1.15, far)
			var blade_width: float = lerpf(_width_range.x, _width_range.y, h2) * clump
			# Сухие пятна кластерами по 12 м: ровный зелёный ковёр скучен.
			var dry: float = clampf(_patch01(x, z, 12.0, 11.3) * 1.6 - 0.35, 0.0, 1.0)
			var blade_basis := Basis(Vector3.UP, h3 * TAU) * Basis.from_scale(
				Vector3(blade_width, blade_height, blade_width)
			)
			xforms.append(Transform3D(blade_basis, Vector3(x, ground - GROUND_SINK, z)))
			# INSTANCE_CUSTOM: (фаза ветра, жёсткость, запас высоты, сухость).
			customs.append(Color(h1, h2, clampf(patch_scale * 0.5, 0.0, 1.0), dry))
	# Пустой чанк тоже запоминаем: иначе его будут пересобирать каждый кадр.
	_chunks[key] = null
	var count: int = xforms.size()
	if count <= 0 or _material == null or _mesh == null:
		return
	var sum_y: float = 0.0
	for i in range(count):
		var point: Transform3D = xforms[i]
		sum_y += point.origin.y
	var centre := Vector3(
		rect.position.x + _chunk * 0.5,
		sum_y / float(count),
		rect.position.y + _chunk * 0.5
	)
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
	var reach: float = _chunk * 0.75 + 2.0
	var box := AABB(
		Vector3(-reach, low_y - 2.0, -reach),
		Vector3(reach * 2.0, maxf(high_y - low_y, 1.0) + 6.0, reach * 2.0)
	)
	var instance := MultiMeshInstance3D.new()
	instance.name = "Grass_%d_%d" % [key.x, key.y]
	instance.position = centre
	instance.multimesh = multimesh
	instance.material_override = _material
	# Кустик — три карточки: в теневом проходе они дают кашу, а тень от травы
	# всё равно не читается на скорости.
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# Чанк живёт дольше своего дальнего предела: кустики гаснут по альфе, а
	# узел уезжает только вместе с кругом вокруг машины.
	instance.visibility_range_end = _draw_distance + _chunk
	instance.visibility_range_end_margin = 20.0
	instance.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
	instance.custom_aabb = box
	add_child(instance)
	_chunks[key] = instance
	instance_count += count
	chunk_count += 1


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
	_chunks.clear()
	_wanted.clear()
	_wanted_index = 0
	_focus_cell = Vector2i(1 << 30, 1 << 30)
	instance_count = 0
	chunk_count = 0
	pending_chunks = 0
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
	# Второй вид полянок — grass3: ~38% кустиков из него (см. шейдер species-хеш).
	var texture_alt: Texture2D = null
	if "grass_field_texture_alt" in cfg and cfg.grass_field_texture_alt != null:
		texture_alt = cfg.grass_field_texture_alt
	if texture_alt == null:
		texture_alt = load("res://textures/environment/grass_3.png") as Texture2D
	_material.set_shader_parameter("albedo_texture_alt", texture_alt)
	# Кадр текстуры едет в шейдер как (x0, y_верх, x1, y_низ): Rect2 хранит
	# ширину/высоту, а vec4 ждёт вторую границу.
	var frame: Rect2 = cfg.grass_field_texture_rect
	_material.set_shader_parameter("uv_rect", Vector4(
		frame.position.x,
		frame.position.y,
		frame.position.x + frame.size.x,
		frame.position.y + frame.size.y
	))
	_material.set_shader_parameter("alpha_cutoff", clampf(cfg.grass_field_alpha_cutoff, 0.05, 0.95))
	_material.set_shader_parameter("base_color", _vec3(cfg.grass_field_color))
	_material.set_shader_parameter("tip_color", _vec3(cfg.grass_field_tip_color))
	_material.set_shader_parameter("dry_color", _vec3(cfg.grass_field_dry_color))
	_material.set_shader_parameter("color_variation", clampf(cfg.grass_field_color_variation, 0.0, 1.0))
	_material.set_shader_parameter("wave_scale", clampf(cfg.grass_field_wave_scale, 0.01, 1.0))
	_material.set_shader_parameter("press_height", clampf(cfg.grass_field_press_depth, 0.0, 1.5))
	_material.set_shader_parameter("translucency", clampf(cfg.grass_field_translucency, 0.0, 1.0))
	_draw_distance = maxf(cfg.grass_field_draw_distance, 20.0)
	var fade: float = clampf(cfg.grass_field_fade_distance, 1.0, _draw_distance - 1.0)
	_material.set_shader_parameter("far_fade_end", _draw_distance)
	_material.set_shader_parameter("far_fade_start", _draw_distance - fade)
	_material.set_shader_parameter(
		"vertex_snap", clampf(cfg.grass_field_vertex_snap, 0.0, 1.0) if cfg.ps1_enabled else 0.0
	)
	_material.set_shader_parameter("resolution_y", float(cfg.retro_resolution_height))


## Кустик: несколько скрещённых карточек 1×1 м с корнем в (0,0,0).
## UV.y = 0 у корня — по нему шейдер считает вес качания и режет текстуру.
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


## Пара «минимум/максимум» из Vector2-настройки: порядок в редакторе не важен.
static func _range(value: Vector2) -> Vector2:
	return Vector2(
		maxf(0.05, minf(value.x, value.y)),
		maxf(0.05, maxf(value.x, value.y))
	)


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
