@tool
class_name GrassField
extends Node3D

## Травяной ковёр под машиной: поле едет за ней чанками.
##
## Пропсы травы (`ground_cover_prop_ids` обстановки) растут полосой вдоль
## дороги, а склоны в глубине карты оставались голыми «полями из полигонов».
## Статичный ковёр на всю карту проблему не решал: на 4-километровую трассу
## нужен миллион кустиков, и бюджет размазывался в редкие «кусты». Поэтому поле
## собирается чанками вокруг машины: видимый круг радиусом `draw_distance`
## всегда плотный, а дальше травы и не видно (её режет `far_fade_*` в шейдере).
##
## ЧТО ставится полем — решает ресурс `RallyGrassFieldConfig`
## (`data/stage/default_grass_field.tres`): список `objects` (сцены + веса),
## а если он пуст — встроенный кустик из трёх скрещённых карточек. Все
## «ручки» (плотность, размер чанка, досягаемость, ветер, палитра) живут там
## же: открыть .tres в инспекторе и поправить, без правки кода.
##
## Плотность задана в кустиках на метр (`density`), поэтому поле одинаково
## густое и у дороги, и на холмах. Чанк — по одному MultiMesh на каждый вид;
## содержимое чанка зависит только от его координат, поэтому при переезде
## ничего не «перескакивает».
##
## Всё живое — uniform'ы материалов поля: ветер и волна по полю, влага и снег
## из погоды трассы, колея от машины (`car_trail`).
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
## Нижняя граница стороны чанка, м: мельче — точнее отсечение, но больше
## узлов MultiMesh в поле.
const MIN_CHUNK := 20.0
## Бюджет достройки поля на один кадр, микросекунды: вместо фиксированного
## «чанк в кадр» — сколько успеваем, но не меньше одного чанка, чтобы
## заполнение не вставало. Кадр не рвёт, поле успевает за машиной.
const BUILD_BUDGET_USEC := 2500
## Жёсткий потолок чанков за кадр: страховка, если чанки окажутся дешёвыми.
const MAX_CHUNKS_PER_FRAME := 4
## Потолок шага сетки, м: на слабой машине поле редеет, но не исчезает.
const MAX_STEP := 3.0
## Что собрать на экране загрузки, м: остальной круг достроится само за
## несколько кадров, пока машина стоит на старте.
const PRIME_RADIUS := 90.0

## Сколько кустиков реально стоит в мире (отладка и тесты).
var instance_count: int = 0
## Сколько непустых чанков собрано.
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

var _shader: Shader = null
## Все материалы поля (встроенный + все поверхности объектов): ветер,
## погода и колея едут в них одним списком.
var _materials: Array[ShaderMaterial] = []
## Материал встроенного кустика (null в режиме объектов).
var _builtin_material: ShaderMaterial = null
var _builtin_mesh: ArrayMesh = null
## Режим «встроенный кустик»: список objects пуст.
var _builtin_mode: bool = true
var _entries: Array[RallyGrassFieldEntry] = []
## По индексу _entries: запечённый меш (с материалами поверхностей) либо null.
var _entry_meshes: Array[Mesh] = []
## Суммарный вес для детерминированного выбора вида по хешу.
var _entry_total_weight: float = 0.0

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

## Собранные чанки: Vector2i -> список узлов чанка (пусто — чанк без травы).
var _chunks: Dictionary = {}
## Очередь сборки: сначала ближние кольца вокруг машины.
var _wanted: Array[Vector2i] = []
var _wanted_index: int = 0
var _focus_cell := Vector2i(1 << 30, 1 << 30)
## Конфиг, с которым собрано поле (для entry_allowed и тестов).
var _cfg: RallyGrassFieldConfig = null


## Подготовить поле: шейдер, материалы, шаг сетки, размер чанка.
## `height_at` — высота земли, `field_at` — плотность травы в точке (0 — нет).
## `ps1_enabled` — выключатель PS1-дрожания вершин (из настроек трассы).
## `resolution_height` — внутренняя высота рендера для привязки вершин.
## Возвращает false, если ставить нечего (нет шейдера, нулевая плотность).
func setup(
	cfg: RallyGrassFieldConfig,
	budget: int,
	height_at: Callable,
	field_at: Callable,
	ps1_enabled: bool = true,
	resolution_height: int = 270
) -> bool:
	clear()
	if cfg == null or not height_at.is_valid():
		return false
	var density: float = maxf(cfg.density, 0.0)
	if density <= 0.0:
		return false
	_shader = load(SHADER_PATH) as Shader
	if _shader == null:
		push_warning("GrassField: не найден шейдер %s" % SHADER_PATH)
		return false
	_cfg = cfg
	_height_at = height_at
	_field_at = field_at
	# Объекты заполнения: запекаем сцены один раз на весь заезд.
	_entries = cfg.active_objects()
	_entry_meshes.clear()
	_entry_total_weight = 0.0
	for entry in _entries:
		var baked: Mesh = _bake_entry_mesh(entry)
		_entry_meshes.append(baked)
		if baked == null:
			push_warning("GrassField: не удалось запечь сцену вида '%s' — вид пропущен" % entry.id)
			continue
		_entry_total_weight += entry.weight
	_builtin_mode = _entry_meshes.is_empty() or _entry_total_weight <= 0.0
	if _builtin_mode:
		_prepare_builtin_material(cfg)
		_builtin_mesh = _make_blade_mesh()
		if _builtin_mesh == null or _builtin_material == null:
			return false
	else:
		# Дальше по коду «один меш — одна запись в _entry_meshes»:
		# выбрасываем незапекшиеся виды, чтобы индексы совпадали.
		var kept_entries: Array[RallyGrassFieldEntry] = []
		var kept_meshes: Array[Mesh] = []
		for i in range(_entries.size()):
			if _entry_meshes[i] != null:
				kept_entries.append(_entries[i])
				kept_meshes.append(_entry_meshes[i])
		_entries = kept_entries
		_entry_meshes = kept_meshes
	# Общие uniform'ы: дальность, привязка, погода — у всех материалов поля.
	_snap_resolution(cfg, ps1_enabled, resolution_height)
	for sm in _materials:
		sm.set_shader_parameter("press_height", clampf(cfg.press_depth, 0.0, 1.5))
	_press_radius = maxf(0.4, cfg.press_radius)
	_trail_recover = maxf(0.0, cfg.trail_recover)
	_wind_strength = maxf(0.0, cfg.wind_strength)
	_slope_limit = clampf(cfg.slope_limit, 1.0, 89.0)
	_patch_strength = clampf(cfg.patch_strength, 0.0, 0.95)
	_clump_growth = clampf(cfg.clump_growth, 1.0, 3.0)
	_height_range = _range(cfg.height)
	_width_range = _range(cfg.width)
	_chunk = clampf(cfg.chunk_size, MIN_CHUNK, 96.0)
	_max_chunks = maxi(4, cfg.max_chunks)
	_draw_distance = maxf(cfg.draw_distance, 20.0)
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
	if not is_inside_tree() or _materials.is_empty():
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
## Вызывается из `_update_grass()` рядом с `tick()`. Достройка ограничена
## бюджетом микросекунд на кадр, чтобы переезд не рвал картинку.
func update_focus(center: Vector3) -> void:
	if _materials.is_empty():
		return
	var cell := Vector2i(floori(center.x / _chunk), floori(center.z / _chunk))
	if cell != _focus_cell:
		_focus_cell = cell
		_drop_far(center)
		_refill(center)
	var deadline: int = Time.get_ticks_usec() + BUILD_BUDGET_USEC
	var built: int = 0
	while _wanted_index < _wanted.size() and built < MAX_CHUNKS_PER_FRAME:
		if _chunks.size() >= _max_chunks:
			break
		if built > 0 and Time.get_ticks_usec() >= deadline:
			break
		_build_next()
		built += 1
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
	var nodes: Array = _chunks.get(key, [])
	for node in nodes:
		if node == null:
			continue
		instance_count = maxi(0, instance_count - (node as MultiMeshInstance3D).multimesh.instance_count)
		remove_child(node)
		node.queue_free()
	if not nodes.is_empty():
		chunk_count = maxi(0, chunk_count - 1)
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
## не «перескакивает» и не мерцает. Высоты земли сперва снимаем в локальную
## сетку (cells+2)² — уклон и посадка читают её, а не дёргают callable на
## каждую карточку; это была главная статья расходов старой сборки.
func _build_chunk(key: Vector2i) -> void:
	var rect: Rect2 = _chunk_rect(key)
	# 1) Высоты сеткой: с запасом в одну клетку по краям для уклона.
	var side: int = _cells + 2
	var heights := PackedFloat32Array()
	heights.resize(side * side)
	for jz in range(side):
		var z: float = rect.position.y - _step + float(jz) * _step
		for ix in range(side):
			var x: float = rect.position.x - _step + float(ix) * _step
			heights[jz * side + ix] = float(_height_at.call(x, z))
	# 2) Кандидаты по клеткам — по одному корзину на каждый вид.
	var buckets := {}
	var bucket_order: Array[int] = []
	var low_y: float = INF
	var high_y: float = -INF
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
			var gz: int = j + 1
			var gx: int = i + 1
			var ground: float = heights[gz * side + gx]
			# Склон из той же сетки: на скалах трава не держится и «стоит»
			# торчком из камня.
			var dhx: float = heights[gz * side + gx + 1] - heights[gz * side + gx - 1]
			var dhz: float = heights[(gz + 1) * side + gx] - heights[(gz - 1) * side + gx]
			var slope_deg: float = rad_to_deg(atan(Vector2(dhx, dhz).length() * 0.5 / _step))
			# Крупные пятна высоты: где-то трава по пояс, где-то по колено.
			var patch: float = _patch01(x, z, 18.0, 3.7)
			var patch_scale: float = lerpf(1.0 - _patch_strength, 1.0 + _patch_strength, patch)
			var h1: float = _hash01(x * 3.11 + 5.7, z * 2.73)
			var h2: float = _hash01(x * 7.31, z * 4.19 + 3.3)
			var h3: float = _hash01(x * 1.91 + 9.1, z * 6.43 + 1.7)
			var far: float = clampf(info.y, 0.0, 1.0)
			var clump: float = lerpf(1.0, _clump_growth, far)
			# Сухие пятна кластерами по 12 м: ровный зелёный ковёр скучен.
			var dry: float = clampf(_patch01(x, z, 12.0, 11.3) * 1.6 - 0.35, 0.0, 1.0)
			# Вид и размер.
			var entry_index: int = -1
			var scale_xz: float
			var scale_y: float
			var yaw: float
			var lift: float = 0.0
			if _builtin_mode:
				if slope_deg > _slope_limit:
					continue
				var blade_height: float = (
					lerpf(_height_range.x, _height_range.y, h1)
					* patch_scale * lerpf(1.0, 1.15, far)
				)
				var blade_width: float = lerpf(_width_range.x, _width_range.y, h2) * clump
				scale_xz = blade_width
				scale_y = blade_height
				yaw = h3 * TAU
			else:
				entry_index = _pick_entry(slope_deg, ground, x, z)
				if entry_index < 0:
					continue
				var entry: RallyGrassFieldEntry = _entries[entry_index]
				var base: float = lerpf(entry.size.x, entry.size.y, h1) * patch_scale * clump
				scale_xz = base * lerpf(entry.width_jitter.x, entry.width_jitter.y, h2)
				scale_y = base * lerpf(entry.height_jitter.x, entry.height_jitter.y, h1 * 0.5 + h3 * 0.5)
				yaw = h3 * TAU if entry.random_yaw else 0.0
				lift = entry.y_offset * base
			var item_basis := Basis(Vector3.UP, yaw) * Basis.from_scale(
				Vector3(scale_xz, scale_y, scale_xz)
			)
			var origin := Vector3(x, ground - GROUND_SINK + lift, z)
			var key_idx: int = 0 if _builtin_mode else entry_index
			if not buckets.has(key_idx):
				buckets[key_idx] = {"xforms": [] as Array[Transform3D], "customs": [] as Array[Color]}
				bucket_order.append(key_idx)
			(buckets[key_idx]["xforms"] as Array[Transform3D]).append(Transform3D(item_basis, origin))
			# INSTANCE_CUSTOM: (фаза ветра, жёсткость, запас высоты, сухость).
			(buckets[key_idx]["customs"] as Array[Color]).append(
				Color(h1, h2, clampf(patch_scale * 0.5, 0.0, 1.0), dry)
			)
			low_y = minf(low_y, origin.y)
			high_y = maxf(high_y, origin.y)
	# Пустой чанк тоже запоминаем: иначе его будут пересобирать каждый кадр.
	_chunks[key] = []
	if buckets.is_empty():
		return
	var centre := Vector3(
		rect.position.x + _chunk * 0.5,
		(low_y + high_y) * 0.5,
		rect.position.y + _chunk * 0.5
	)
	var reach: float = _chunk * 0.75 + 2.0
	var box := AABB(
		Vector3(-reach, low_y - 2.0 - centre.y, -reach),
		Vector3(reach * 2.0, maxf(high_y - low_y, 1.0) + 6.0, reach * 2.0)
	)
	# По одному MultiMesh на вид: узлов в полтора-два раза больше, чем было,
	# но каждый со своим живым материалом (альфа, палитра сцены).
	var nodes: Array = []
	var total: int = 0
	for key_idx in bucket_order:
		var bucket: Dictionary = buckets[key_idx]
		var xforms: Array = bucket["xforms"] as Array
		var mesh: Mesh = _builtin_mesh if _builtin_mode else _entry_meshes[key_idx]
		var count: int = xforms.size()
		if count <= 0 or mesh == null:
			continue
		var multimesh := MultiMesh.new()
		multimesh.transform_format = MultiMesh.TRANSFORM_3D
		multimesh.use_custom_data = true
		multimesh.mesh = mesh
		multimesh.instance_count = count
		for i in range(count):
			var xform: Transform3D = xforms[i]
			xform.origin -= centre
			multimesh.set_instance_transform(i, xform)
			multimesh.set_instance_custom_data(i, (bucket["customs"] as Array)[i])
		var instance := MultiMeshInstance3D.new()
		instance.name = "Grass_%d_%d_%d" % [key.x, key.y, key_idx]
		instance.position = centre
		instance.multimesh = multimesh
		# Кустик — карточки: в теневом проходе они дают кашу, а тень от травы
		# всё равно не читается на скорости.
		instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		# Чанк живёт дольше своего дальнего предела: кустики гаснут по альфе, а
		# узел уезжает только вместе с кругом вокруг машины.
		instance.visibility_range_end = _draw_distance + _chunk
		instance.visibility_range_end_margin = 20.0
		instance.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
		instance.custom_aabb = box
		add_child(instance)
		nodes.append(instance)
		total += count
	_chunks[key] = nodes
	if total <= 0:
		_chunks[key] = []
		return
	instance_count += total
	chunk_count += 1


## Выбрать вид по весам среди тех, кто пригоден по уклону и высоте.
## Детерминированно от (x, z): тот же вид в той же точке после перезапуска.
func _pick_entry(slope_deg: float, ground_y: float, x: float, z: float) -> int:
	var total: float = 0.0
	var allowed: PackedInt32Array = PackedInt32Array()
	for i in range(_entries.size()):
		if not _cfg.entry_allowed(_entries[i], slope_deg, ground_y):
			continue
		allowed.append(i)
		total += _entries[i].weight
	if allowed.is_empty() or total <= 0.0:
		return -1
	var pick: float = _hash01(x * 5.17 + 1.3, z * 3.71 + 7.9) * total
	var acc: float = 0.0
	for i in allowed:
		acc += _entries[i].weight
		if pick <= acc:
			return i
	return allowed[allowed.size() - 1]


# -------------------------------------------------------- запекание объектов


## Запечь сцену вида в один ArrayMesh: по поверхности на материал, вершины —
## в системе корня сцены. Цвет вершины (R) хранит нормализованную высоту
## (0 у грунта, 1 у самой верхушки вида) — по ней шейдер гнёт карточки,
## поэтому сценам НЕ нужно никаких соглашений по UV.
func _bake_entry_mesh(entry: RallyGrassFieldEntry) -> Mesh:
	if entry == null or entry.scene == null:
		return null
	var root := entry.scene.instantiate() as Node3D
	if root == null:
		return null
	var mats: Array = []
	var groups: Array = []
	_collect_entry_surfaces(root, mats, groups, Transform3D())
	root.free()
	if mats.is_empty():
		return null
	# Нормализуем высоту по всему мешу вида, а не по поверхности:
	# карточка и её «соседний» лист гнутся одинаково.
	var max_y: float = 0.001
	for group in groups:
		var verts: PackedVector3Array = (group as Array)[0] as PackedVector3Array
		for v in verts:
			max_y = maxf(max_y, v.y)
	var mesh := ArrayMesh.new()
	for g in range(mats.size()):
		var group: Array = groups[g] as Array
		var verts: PackedVector3Array = group[0] as PackedVector3Array
		if verts.is_empty():
			continue
		var colors := PackedColorArray()
		colors.resize(verts.size())
		for i in range(verts.size()):
			colors[i] = Color(clampf(verts[i].y / max_y, 0.0, 1.0), 1.0, 1.0, 1.0)
		var surface: Array = []
		surface.resize(Mesh.ARRAY_MAX)
		surface[Mesh.ARRAY_VERTEX] = verts
		surface[Mesh.ARRAY_NORMAL] = group[1]
		surface[Mesh.ARRAY_TEX_UV] = group[2]
		surface[Mesh.ARRAY_COLOR] = colors
		surface[Mesh.ARRAY_INDEX] = group[3]
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, surface)
		mesh.surface_set_material(g, _convert_source_material(mats[g]))
	return mesh


## Собрать все MeshInstance3D сцены в группы по материалу, приведя вершины
## и нормали к системе координат корня сцены (сцена инстанцируется ВНЕ дерева).
static func _collect_entry_surfaces(
	node: Node, mats: Array, groups: Array, parent_xform: Transform3D
) -> void:
	if node == null:
		return
	var xform: Transform3D = parent_xform
	if node is Node3D:
		xform = parent_xform * (node as Node3D).transform
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		var src: Mesh = mi.mesh
		if src != null:
			var normal_basis: Basis = xform.basis.inverse().transposed()
			for s in range(src.get_surface_count()):
				var arrays: Array = src.surface_get_arrays(s)
				var verts := PackedVector3Array()
				if arrays[Mesh.ARRAY_VERTEX] is PackedVector3Array:
					verts = arrays[Mesh.ARRAY_VERTEX]
				if verts.is_empty():
					continue
				var src_norms := PackedVector3Array()
				if arrays[Mesh.ARRAY_NORMAL] is PackedVector3Array:
					src_norms = arrays[Mesh.ARRAY_NORMAL]
				var src_uvs := PackedVector2Array()
				if arrays[Mesh.ARRAY_TEX_UV] is PackedVector2Array:
					src_uvs = arrays[Mesh.ARRAY_TEX_UV]
				var src_idx := PackedInt32Array()
				if arrays[Mesh.ARRAY_INDEX] is PackedInt32Array:
					src_idx = arrays[Mesh.ARRAY_INDEX]
				var mat_ref = mi.get_active_material(s)
				var slot: int = mats.find(mat_ref)
				if slot < 0:
					slot = mats.size()
					mats.append(mat_ref)
					groups.append([
						PackedVector3Array(),
						PackedVector3Array(),
						PackedVector2Array(),
						PackedInt32Array(),
					])
				var group: Array = groups[slot] as Array
				var v_out: PackedVector3Array = group[0] as PackedVector3Array
				var n_out: PackedVector3Array = group[1] as PackedVector3Array
				var uv_out: PackedVector2Array = group[2] as PackedVector2Array
				var i_out: PackedInt32Array = group[3] as PackedInt32Array
				var base: int = v_out.size()
				var has_n: bool = src_norms.size() == verts.size()
				var has_uv: bool = src_uvs.size() == verts.size()
				for v in range(verts.size()):
					v_out.append(xform * verts[v])
					n_out.append((normal_basis * (src_norms[v] if has_n else Vector3.UP)).normalized())
					uv_out.append(src_uvs[v] if has_uv else Vector2.ZERO)
				if src_idx.is_empty():
					for v2 in range(verts.size()):
						i_out.append(base + v2)
				else:
					for idx in src_idx:
						i_out.append(base + int(idx))
				group[0] = v_out
				group[1] = n_out
				group[2] = uv_out
				group[3] = i_out
	for child in node.get_children():
		_collect_entry_surfaces(child, mats, groups, xform)


## Материал поверхности сцены → ShaderMaterial поля: альбедо и вырезание
## берём из исходного (карточки так и остаются карточками), остальное —
## из конфига. Исходный материал не трогаем.
func _convert_source_material(src) -> ShaderMaterial:
	var sm := ShaderMaterial.new()
	sm.shader = _shader
	var cutoff: float = 0.35
	var scissor: bool = true
	if src is BaseMaterial3D:
		var b := src as BaseMaterial3D
		if b.albedo_texture != null:
			sm.set_shader_parameter("albedo_texture", b.albedo_texture)
		var tint: Color = b.albedo_color
		sm.set_shader_parameter("albedo_modulate", Vector3(tint.r, tint.g, tint.b))
		match b.transparency:
			BaseMaterial3D.TRANSPARENCY_DISABLED:
				scissor = false
			BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR:
				var src_cutoff: float = b.alpha_scissor_threshold if b.alpha_scissor_threshold > 0.0 else 0.35
				cutoff = clampf(src_cutoff, 0.05, 0.95)
			_:
				# Полупрозрачные blend-материалы без сортировки превращаем
				# в alpha scissor: на поле тысячи карточек, иначе артефакты.
				cutoff = 0.35
	else:
		# Не BaseMaterial3D (шейдерный материал автора сцены): красим текстурой
		# белым и вырезаем по альфе, как карточку.
		sm.set_shader_parameter("albedo_modulate", Vector3(1.0, 1.0, 1.0))
	sm.set_shader_parameter("crop_texture", false)
	sm.set_shader_parameter("tint_gradient", 0.0)
	sm.set_shader_parameter("use_scissor", scissor)
	sm.set_shader_parameter("alpha_cutoff", cutoff)
	_materials.append(sm)
	return sm


## Встроенный кустик: одноименный материал с кадром текстуры и палитрой.
func _prepare_builtin_material(cfg: RallyGrassFieldConfig) -> void:
	var texture: Texture2D = cfg.texture
	if texture == null:
		texture = load(FALLBACK_TEXTURE) as Texture2D
	_builtin_material = ShaderMaterial.new()
	_builtin_material.shader = _shader
	_builtin_material.set_shader_parameter("albedo_texture", texture)
	# Кадр текстуры едет в шейдер как (x0, y_верх, x1, y_низ): Rect2 хранит
	# ширину/высоту, а vec4 ждёт вторую границу.
	var frame: Rect2 = cfg.texture_rect
	_builtin_material.set_shader_parameter("uv_rect", Vector4(
		frame.position.x,
		frame.position.y,
		frame.position.x + frame.size.x,
		frame.position.y + frame.size.y
	))
	_builtin_material.set_shader_parameter("alpha_cutoff", clampf(cfg.alpha_cutoff, 0.05, 0.95))
	_builtin_material.set_shader_parameter("crop_texture", true)
	_builtin_material.set_shader_parameter("tint_gradient", 1.0)
	_builtin_material.set_shader_parameter("use_scissor", true)
	_builtin_material.set_shader_parameter("albedo_modulate", Vector3(1.0, 1.0, 1.0))
	_builtin_material.set_shader_parameter("base_color", _vec3(cfg.color))
	_builtin_material.set_shader_parameter("tip_color", _vec3(cfg.tip_color))
	_materials.append(_builtin_material)


## Общие для всех материалов поля: дальность, привязка к пикселям, свет,
## сухость. Вызывается после сборки списка _materials.
func _snap_resolution(
	cfg: RallyGrassFieldConfig,
	ps1_enabled: bool,
	resolution_height: int
) -> void:
	var fade: float = clampf(cfg.fade_distance, 1.0, _draw_distance - 1.0)
	var snap: float = clampf(cfg.vertex_snap, 0.0, 1.0) if ps1_enabled else 0.0
	for sm in _materials:
		sm.set_shader_parameter("far_fade_end", _draw_distance)
		sm.set_shader_parameter("far_fade_start", _draw_distance - fade)
		sm.set_shader_parameter("vertex_snap", snap)
		sm.set_shader_parameter("resolution_y", float(maxi(60, resolution_height)))
		sm.set_shader_parameter("translucency", clampf(cfg.translucency, 0.0, 1.0))
		sm.set_shader_parameter("dry_color", _vec3(cfg.dry_color))
		sm.set_shader_parameter("color_variation", clampf(cfg.color_variation, 0.0, 1.0))
		sm.set_shader_parameter("wave_scale", clampf(cfg.wave_scale, 0.01, 1.0))

## Погода трассы: ветер, влага, снег и цвет солнца едут в шейдер поля.
## Вызывается из _configure_world() — там же, где обновляются полотно и земля.
func apply_weather(
	wind_speed: float,
	wind_direction_deg: float,
	wetness: float,
	snow_cover: float,
	sun_color: Color
) -> void:
	if _materials.is_empty():
		return
	var wind: float = maxf(wind_speed, 0.0)
	for sm in _materials:
		# Штиль всё равно шевелит поле: полностью замершая трава читается картинкой.
		sm.set_shader_parameter("wind_speed", clampf(0.9 + wind * 0.14, 0.2, 6.0))
		sm.set_shader_parameter("wind_strength", _wind_strength * clampf(0.35 + wind * 0.07, 0.05, 2.0))
		sm.set_shader_parameter("gust_amount", clampf(0.25 + wind * 0.028, 0.0, 1.0))
		var radians: float = deg_to_rad(wind_direction_deg)
		sm.set_shader_parameter("wind_direction", Vector2(cos(radians), sin(radians)))
		sm.set_shader_parameter("wetness", clampf(wetness, 0.0, 1.0))
		sm.set_shader_parameter("snow_cover", clampf(snow_cover, 0.0, 1.0))
		sm.set_shader_parameter("sun_color", Vector3(sun_color.r, sun_color.g, sun_color.b))


## Кадр: тянем колею за машиной и распрямляем её хвост.
func tick(delta: float, car_position: Vector3, speed_kmh: float) -> void:
	if _materials.is_empty():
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
				_trail_dirty = true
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
	_materials.clear()
	_builtin_material = null
	_builtin_mesh = null
	_entries.clear()
	_entry_meshes.clear()
	_entry_total_weight = 0.0
	_builtin_mode = true
	_cfg = null
	_shader = null


## Кустик: несколько скрещённых карточек 1×1 м с корнем в (0,0,0).
## Цвет вершины R = высота 0..1 — по нему шейдер считает вес качания.
func _make_blade_mesh() -> ArrayMesh:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	for quad in range(BLADE_QUADS):
		var angle: float = PI * float(quad) / float(BLADE_QUADS)
		var half := Vector3(cos(angle), 0.0, sin(angle)) * 0.5
		var base: int = vertices.size()
		vertices.append(Vector3(-half.x, 0.0, -half.z))
		vertices.append(Vector3(half.x, 0.0, half.z))
		vertices.append(Vector3(half.x, 1.0, half.z))
		vertices.append(Vector3(-half.x, 1.0, -half.z))
		for i in range(4):
			# Нормаль — вверх: карточка ловит свет как земля, а не как ширма.
			normals.append(Vector3.UP)
			colors.append(Color(0.0, 1.0, 1.0, 1.0) if i < 2 else Color(1.0, 1.0, 1.0, 1.0))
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
	surface[Mesh.ARRAY_COLOR] = colors
	surface[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, surface)
	# Материал ОБЯЗАН быть на поверхности: без него Godot рисует карточки
	# дефолтным белым материалом (белые карточки, без вырезания и ветра).
	if _builtin_material != null:
		mesh.surface_set_material(0, _builtin_material)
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
	if _materials.is_empty():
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
	for sm in _materials:
		sm.set_shader_parameter("car_trail", _trail_data)
		sm.set_shader_parameter("car_trail_count", float(count))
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
