## Дорожная сеть спецучастка: построена из одной кривой (Curve3D).
##
## Один раз считаются:
##   * плотная выборка осевой линии (позиция, накопленное расстояние, касательная);
##   * поле «расстояние до оси дороги» и «километраж по трассе» для сетки рельефа.
##
## Поле считается в три шага:
##   1) засев точными расстояниями в ячейках рядом с осевой линией;
##   2) chamfer-проход, чтобы каждая ячейка знала ближайший участок дороги;
##   3) уточнение по настоящим отрезкам (+-N точек) — расстояние и километраж
##      получаются гладкими, без «ступенек» дискретной сетки. Именно из-за
##      ступенек в старом генераторе дорога и рельеф разъезжались.
@tool
class_name RoadNetwork
extends RefCounted

## Значение «дороги рядом нет».
const FAR: float = 100000.0
## Порог «углы ячейки указывают на разные витки трассы» (м километража).
## См. along_road(): усреднять такие километражи нельзя — получаются впадины.
const ALONG_JUMP: float = 30.0

## Точки осевой линии (x, y, z) примерно через 1 м.
var samples := PackedVector3Array()
## Накопленное расстояние по трассе до каждой точки (м).
var sample_dists := PackedFloat32Array()
## Горизонтальные единичные касательные.
var sample_dirs := PackedVector3Array()
## Полная длина осевой линии (м).
var total_length: float = 0.0
## Габарит осевой линии в плане (x, z).
var bounds: Rect2 = Rect2()
## Диапазоны сэмплов каждой кривой: (первый индекс, последний индекс).
## У одной кривой — один диапазон, как раньше.
var curve_ranges: Array[Vector2i] = []
## Отрезки, соединяющие конец одной кривой с началом следующей (индекс i =
## отрезок samples[i] -> samples[i+1]). Их нет в геометрии: поле и индексы
## обязаны их пропускать, иначе в полях между дорогами появится «фантом».
var boundary_segments: Dictionary = {}
## Номер кривой для каждого сэмпла (кривые нумеруются по порядку добавления).
## Нужно, чтобы смешение у перекрёстка исключало из «других дорог» СВОЮ кривую — иначе стык лент полотнасчитал бы себя соседним сам себе.
var curve_of_sample := PackedInt32Array()

# Поле расстояний (прямоугольник покрывает весь рельеф).
var cell: float = 2.0
var origin: Vector2 = Vector2.ZERO
var cols: int = 0
var rows: int = 0
var field_dist := PackedFloat32Array()
var field_along := PackedFloat32Array()
var field_site := PackedInt32Array()

# «Региональный» рельеф: сильно размытая высота дороги на грубой сетке.
# Нужен как база для земли — гладкая по всей карте, без стенок между
# ветками шпильки.
var regional := PackedFloat32Array()
var regional_cell: float = 12.0
var regional_cols: int = 0
var regional_rows: int = 0
var regional_origin := Vector2.ZERO


## Построить дорожную сеть.
## curve     — осевая линия (x/z — план, y — высота);
## area      — прямоугольник рельефа в плане (x, z);
## cell_size — шаг сетки поля.
static func build(curve: Curve3D, area: Rect2, cell_size: float) -> RoadNetwork:
	return build_multi([curve], area, cell_size)


## Сеть дорог: несколько кривых конкатенируются со сквозным километражом.
## Границы кривых помечаются в boundary_segments, чтобы поле и полотно
## не строили фантомный отрезок между концами разных дорог.
static func build_multi(curves: Array, area: Rect2, cell_size: float) -> RoadNetwork:
	var net := RoadNetwork.new()
	net._sample_curves(curves)
	net._build_field(area, cell_size)
	return net


# Long stages do not allocate a distance field covering the whole rectangle.
const SPARSE_CELL := 64.0
const SPARSE_FAR_CELL := 1024.0
const SPARSE_STRIDE := 8
const REGIONAL_NODE_LIMIT := 2048
var sparse: bool = false
var _segments: Dictionary = {}
var _sparse_ends: Dictionary = {}
var _far_segments: Dictionary = {}
var _regional_nodes: Dictionary = {}
var _regional_order: Array[Vector2i] = []
var _regional_next: int = 0
var _last_query := Vector2(INF, INF)
var _last_result := Vector2(FAR, 0.0)

static func build_sparse(curve: Curve3D) -> RoadNetwork:
	return build_sparse_multi([curve])


static func build_sparse_multi(curves: Array) -> RoadNetwork:
	var net := RoadNetwork.new()
	net.sparse = true
	net._sample_curves(curves)
	# Restart the stride at each road. A global stride can straddle a curve
	# boundary and index a kilometre-long imaginary chord through the world.
	for road_range in net.curve_ranges:
		for i in range(road_range.x, road_range.y, SPARSE_STRIDE):
			var j: int = mini(i + SPARSE_STRIDE, road_range.y)
			net._sparse_ends[i] = j
			var mid: Vector3 = (net.samples[i] + net.samples[j]) * 0.5
			var key := Vector2i(floori(mid.x / SPARSE_CELL), floori(mid.z / SPARSE_CELL))
			if not net._segments.has(key):
				net._segments[key] = []
			net._segments[key].append(i)
			var far_key := Vector2i(floori(mid.x / SPARSE_FAR_CELL), floori(mid.z / SPARSE_FAR_CELL))
			if not net._far_segments.has(far_key):
				net._far_segments[far_key] = []
			net._far_segments[far_key].append(i)
	return net

# Each terrain worker needs its own query/regional caches. The route arrays and
# bucket index are built once and are immutable afterwards; sharing them avoids
# copying the 100 km route or mutating the main thread's caches.
func sparse_reader() -> RoadNetwork:
	var reader := RoadNetwork.new()
	reader.sparse = sparse
	reader.samples = samples
	reader.sample_dists = sample_dists
	reader.sample_dirs = sample_dirs
	reader.total_length = total_length
	reader.bounds = bounds
	reader.curve_ranges = curve_ranges
	reader.boundary_segments = boundary_segments
	reader.curve_of_sample = curve_of_sample
	reader._segments = _segments
	reader._sparse_ends = _sparse_ends
	reader._far_segments = _far_segments
	return reader


## Сколько дорог в сети (1 — обычная трасса).
func curve_count() -> int:
	return curve_ranges.size()


## Длина отдельной дороги сети (м).
func curve_length(curve_index: int) -> float:
	if curve_index < 0 or curve_index >= curve_ranges.size():
		return 0.0
	var r: Vector2i = curve_ranges[curve_index]
	if r.y <= r.x:
		return 0.0
	return sample_dists[r.y] - sample_dists[r.x]


## Сквозной километраж начала отдельной дороги сети (м).
func curve_start_distance(curve_index: int) -> float:
	if curve_index < 0 or curve_index >= curve_ranges.size():
		return 0.0
	return sample_dists[curve_ranges[curve_index].x]


## Оба индекса сэмплов принадлежат одной дороге (не через границу сети).
func _same_curve(i: int, j: int) -> bool:
	for boundary in boundary_segments:
		if int(boundary) >= mini(i, j) and int(boundary) < maxi(i, j):
			return false
	return true


func _sparse_sample(x: float, z: float) -> Vector2:
	var p := Vector2(x, z)
	if p == _last_query:
		return _last_result
	if samples.size() < 2:
		return Vector2(p.distance_to(Vector2(samples[0].x, samples[0].z)), 0.0) if not samples.is_empty() else Vector2(FAR, 0.0)
	var key := Vector2i(floori(x / SPARSE_CELL), floori(z / SPARSE_CELL))
	var best_squared: float = INF
	var best_index: int = -1
	# Compare squared distances in the hot loop; sqrt and interpolation are
	# needed only for the winning metre-scale segment, not every candidate.
	for ring in range(0, 17):
		for dz in range(-ring, ring + 1):
			for dx in range(-ring, ring + 1):
				if ring > 0 and absi(dx) != ring and absi(dz) != ring:
					continue
				var bucket := key + Vector2i(dx, dz)
				# Midpoint-indexed chords can extend beyond the cell. Pad by a
				# whole stride, just like the far index; never discard a winner.
				if _sparse_cell_distance_squared(bucket, x, z) >= best_squared:
					continue
				for index in _segments.get(bucket, []):
					var i: int = int(index)
					var a: Vector3 = samples[i]
					var b: Vector3 = samples[int(_sparse_ends[i])]
					var sx: float = b.x - a.x
					var sz: float = b.z - a.z
					var length_squared: float = sx * sx + sz * sz
					var t: float = clampf(((x - a.x) * sx + (z - a.z) * sz) / length_squared, 0.0, 1.0) if length_squared > 0.000001 else 0.0
					var ex: float = x - (a.x + sx * t)
					var ez: float = z - (a.z + sz * t)
					var squared: float = ex * ex + ez * ez
					if squared < best_squared:
						best_squared = squared
						best_index = i
		if best_index >= 0 and sqrt(best_squared) + 8.0 < float(ring) * SPARSE_CELL:
			break
		if best_index < 0 and ring >= 4:
			# A teleport away from the route used to scan all 100 km of
			# samples for every terrain vertex. Use the coarse occupied-cell
			# index instead, with bounding-box pruning.
			best_index = _far_nearest_segment(x, z)
			break
	# Refine against the original metre-spaced segments, not an 8 m chord.
	best_squared = INF
	var best_along: float = 0.0
	for i in range(maxi(0, best_index - SPARSE_STRIDE), mini(samples.size() - 1, best_index + SPARSE_STRIDE * 2)):
		if boundary_segments.has(i):
			continue
		var a: Vector3 = samples[i]
		var b: Vector3 = samples[i + 1]
		var sx: float = b.x - a.x
		var sz: float = b.z - a.z
		var length_squared: float = sx * sx + sz * sz
		var t: float = clampf(((x - a.x) * sx + (z - a.z) * sz) / length_squared, 0.0, 1.0) if length_squared > 0.000001 else 0.0
		var ex: float = x - (a.x + sx * t)
		var ez: float = z - (a.z + sz * t)
		var squared: float = ex * ex + ez * ez
		if squared < best_squared:
			best_squared = squared
			best_along = lerpf(sample_dists[i], sample_dists[i + 1], t)
	_last_query = p
	_last_result = Vector2(sqrt(best_squared), best_along)
	return _last_result


func _sparse_cell_distance_squared(key: Vector2i, x: float, z: float) -> float:
	var min_x: float = float(key.x) * SPARSE_CELL - SPARSE_STRIDE
	var min_z: float = float(key.y) * SPARSE_CELL - SPARSE_STRIDE
	var dx: float = x - clampf(x, min_x, min_x + SPARSE_CELL + SPARSE_STRIDE * 2.0)
	var dz: float = z - clampf(z, min_z, min_z + SPARSE_CELL + SPARSE_STRIDE * 2.0)
	return dx * dx + dz * dz


func _far_cell_distance_squared(key: Vector2i, x: float, z: float) -> float:
	# Chords are indexed by midpoint; the extra stride covers both endpoints.
	var min_x: float = float(key.x) * SPARSE_FAR_CELL - SPARSE_STRIDE
	var min_z: float = float(key.y) * SPARSE_FAR_CELL - SPARSE_STRIDE
	var dx: float = x - clampf(x, min_x, min_x + SPARSE_FAR_CELL + SPARSE_STRIDE * 2.0)
	var dz: float = z - clampf(z, min_z, min_z + SPARSE_FAR_CELL + SPARSE_STRIDE * 2.0)
	return dx * dx + dz * dz


func _far_bucket_nearest(key: Vector2i, x: float, z: float, current: Vector2) -> Vector2:
	var best_squared: float = current.x
	var best_index: int = int(current.y)
	for index in _far_segments.get(key, []):
		var i: int = int(index)
		var a: Vector3 = samples[i]
		var b: Vector3 = samples[int(_sparse_ends[i])]
		var sx: float = b.x - a.x
		var sz: float = b.z - a.z
		var length_squared: float = sx * sx + sz * sz
		var t: float = clampf(((x - a.x) * sx + (z - a.z) * sz) / length_squared, 0.0, 1.0) if length_squared > 0.000001 else 0.0
		var dx: float = x - (a.x + sx * t)
		var dz: float = z - (a.z + sz * t)
		var squared: float = dx * dx + dz * dz
		if squared < best_squared:
			best_squared = squared
			best_index = i
	return Vector2(best_squared, float(best_index))


func _far_nearest_segment(x: float, z: float) -> int:
	if _far_segments.is_empty():
		return 0
	var nearest_key := Vector2i.ZERO
	var nearest_squared: float = INF
	for key in _far_segments:
		var lower_bound: float = _far_cell_distance_squared(key, x, z)
		if lower_bound < nearest_squared:
			nearest_squared = lower_bound
			nearest_key = key
	var best := _far_bucket_nearest(nearest_key, x, z, Vector2(INF, -1))
	for key in _far_segments:
		if key != nearest_key and _far_cell_distance_squared(key, x, z) <= best.x:
			best = _far_bucket_nearest(key, x, z, best)
	return maxi(0, int(best.y))

func _regional_node(key: Vector2i) -> float:
	if not _regional_nodes.has(key):
		var hit: Vector2 = _sparse_sample(float(key.x) * 96.0, float(key.y) * 96.0)
		# Evict one entry instead of clearing the whole cache while driving;
		# a full clear both stalls and makes all the nearby samples cold again.
		if _regional_order.size() < REGIONAL_NODE_LIMIT:
			_regional_order.append(key)
		else:
			_regional_nodes.erase(_regional_order[_regional_next])
			_regional_order[_regional_next] = key
			_regional_next = (_regional_next + 1) % REGIONAL_NODE_LIMIT
		_regional_nodes[key] = height_at_along(hit.y)
	return float(_regional_nodes[key])


func _sample_curve(curve: Curve3D) -> void:
	_sample_curves([curve])


## Выборка нескольких кривых в один массив. Километраж сквозной: каждая
## следующая кривая продолжает нумерацию предыдущей. Касательные считаются
## внутри кривой (на стыке не смешиваются), границы фиксируются в
## `boundary_segments`, чтобы поле и индексы не строили фантомный отрезок.
func _sample_curves(curves: Array) -> void:
	samples.clear()
	sample_dists.clear()
	sample_dirs.clear()
	curve_ranges.clear()
	boundary_segments.clear()
	curve_of_sample.clear()
	total_length = 0.0
	var min_x: float = INF
	var min_z: float = INF
	var max_x: float = -INF
	var max_z: float = -INF
	var curve_index: int = 0
	for curve_value in curves:
		var curve := curve_value as Curve3D
		if curve == null:
			continue
		var length: float = curve.get_baked_length()
		if length <= 0.01:
			continue
		var start_index: int = samples.size()
		var count: int = maxi(2, ceili(length) + 1)
		for i in range(count):
			var d: float = minf(length, float(i) * length / float(count - 1))
			samples.append(curve.sample_baked(d))
			sample_dists.append(total_length + d)
			curve_of_sample.append(curve_index)
		var end_index: int = samples.size() - 1
		curve_ranges.append(Vector2i(start_index, end_index))
		if start_index > 0:
			boundary_segments[start_index - 1] = true
		for i in range(start_index, end_index + 1):
			var p: Vector3 = samples[i]
			min_x = minf(min_x, p.x)
			max_x = maxf(max_x, p.x)
			min_z = minf(min_z, p.z)
			max_z = maxf(max_z, p.z)
			var ahead: Vector3 = samples[mini(i + 1, end_index)]
			var behind: Vector3 = samples[maxi(i - 1, start_index)]
			var dir: Vector3 = ahead - behind
			dir.y = 0.0
			if dir.length() < 0.0001:
				dir = Vector3.FORWARD
			sample_dirs.append(dir.normalized())
		total_length += length
		curve_index += 1
	if samples.is_empty():
		samples.append(Vector3.ZERO)
		sample_dists.append(0.0)
		curve_of_sample.append(0)
		sample_dirs.append(Vector3.FORWARD)
		curve_ranges.append(Vector2i(0, 0))
		total_length = 0.01
		bounds = Rect2(Vector2.ZERO, Vector2.ZERO)
		return
	bounds = Rect2(Vector2(min_x, min_z), Vector2(max_x - min_x, max_z - min_z))


func _build_field(area: Rect2, cell_size: float) -> void:
	cell = maxf(0.5, cell_size)
	origin = area.position
	cols = maxi(2, ceili(area.size.x / cell) + 1)
	rows = maxi(2, ceili(area.size.y / cell) + 1)
	var count: int = cols * rows
	field_dist.resize(count)
	field_along.resize(count)
	field_dist.fill(FAR)
	field_along.fill(0.0)
	field_site.resize(count)
	field_site.fill(-1)

	var seg_count: int = samples.size() - 1
	if seg_count < 1:
		return

	# 1) Засев: ячейки вокруг каждого отрезка осевой линии.
	for i in range(seg_count):
		if boundary_segments.has(i):
			continue
		var a: Vector3 = samples[i]
		var b: Vector3 = samples[i + 1]
		var ax: float = (a.x - origin.x) / cell
		var az: float = (a.z - origin.y) / cell
		var bx: float = (b.x - origin.x) / cell
		var bz: float = (b.z - origin.y) / cell
		var lo_x: int = maxi(0, int(floor(minf(ax, bx))) - 1)
		var hi_x: int = mini(cols - 1, int(ceilf(maxf(ax, bx))) + 1)
		var lo_z: int = maxi(0, int(floor(minf(az, bz))) - 1)
		var hi_z: int = mini(rows - 1, int(ceilf(maxf(az, bz))) + 1)
		var a2 := Vector2(a.x, a.z)
		var b2 := Vector2(b.x, b.z)
		for gz in range(lo_z, hi_z + 1):
			var row_offset: int = gz * cols
			for gx in range(lo_x, hi_x + 1):
				var p := Vector2(origin.x + float(gx) * cell, origin.y + float(gz) * cell)
				var result: Vector3 = _nearest_on_segment(p, a2, b2, sample_dists[i], sample_dists[i + 1])
				var index: int = row_offset + gx
				if result.x < field_dist[index]:
					field_dist[index] = result.x
					field_along[index] = result.y
					field_site[index] = i

	# 2) Chamfer: распространяем ближайший участок на всю сетку.
	_chamfer_pass(false)
	_chamfer_pass(true)

	# 3) Уточнение по настоящим отрезкам вокруг найденного участка.
	#    Дальним ячейкам точность не нужна (там рельеф уже полностью свой),
	#    поэтому их пропускаем — сборка карты заметно быстрее.
	var window: int = 5
	var refine_limit: float = 90.0
	for gz in range(rows):
		var row_offset: int = gz * cols
		var z: float = origin.y + float(gz) * cell
		for gx in range(cols):
			var index: int = row_offset + gx
			var site: int = field_site[index]
			if site < 0 or field_dist[index] > refine_limit:
				continue
			var p := Vector2(origin.x + float(gx) * cell, z)
			# ВАЖНО: along берём всегда из найденного отрезка, а не «если
			# стало ближе». У ячеек, до которых доехал chamfer, field_along
			# остаётся нулём-заглушкой; при точном совпадении расстояния
			# условие «строго меньше» не срабатывало, и высота земли
			# считалась по высоте старта трассы (y = 0) — получались
			# вертикальные шипы в 25–70 м у кромки дороги.
			var found_dist: float = INF
			var best_along: float = field_along[index]
			for k in range(maxi(0, site - window), mini(seg_count, site + window + 1)):
				var a: Vector3 = samples[k]
				var b: Vector3 = samples[k + 1]
				var result: Vector3 = _nearest_on_segment(
					p, Vector2(a.x, a.z), Vector2(b.x, b.z), sample_dists[k], sample_dists[k + 1]
				)
				if result.x < found_dist:
					found_dist = result.x
					best_along = result.y
			field_dist[index] = minf(field_dist[index], found_dist)
			field_along[index] = best_along

	_build_regional(area)


## Гладкая база рельефа: высота дороги, размытая на десятки метров.
func _build_regional(area: Rect2) -> void:
	regional_cell = maxf(cell * 5.0, 10.0)
	regional_origin = area.position - Vector2(regional_cell, regional_cell)
	regional_cols = maxi(3, ceili(area.size.x / regional_cell) + 3)
	regional_rows = maxi(3, ceili(area.size.y / regional_cell) + 3)
	var count: int = regional_cols * regional_rows
	regional.resize(count)
	for gz in range(regional_rows):
		var z: float = regional_origin.y + float(gz) * regional_cell
		for gx in range(regional_cols):
			var x: float = regional_origin.x + float(gx) * regional_cell
			# Высота дороги в этой точке (до оси дороги далеко — всё равно
			# берём ближайшую точку трассы: это «региональный уровень»).
			regional[gz * regional_cols + gx] = height_at_along(along_road(x, z))
	# Размытие: 40 проходов раздельного box-фильтра — как широкая гауссиана.
	for pass_index in range(40):
		regional = _blur_separable(regional, regional_cols, regional_rows)


## Один проход раздельного box-фильтра. Возвращает новый массив: Packed-массивы
## в GDScript передаются по значению, менять их «на месте» из функции нельзя.
func _blur_separable(values: PackedFloat32Array, width: int, height: int) -> PackedFloat32Array:
	var result := values.duplicate()
	var temp := values.duplicate()
	# по строкам
	for y in range(height):
		var row: int = y * width
		for x in range(width):
			var left: float = temp[row + maxi(0, x - 1)]
			var center: float = temp[row + x]
			var right: float = temp[row + mini(width - 1, x + 1)]
			result[row + x] = left * 0.25 + center * 0.5 + right * 0.25
	temp = result.duplicate()
	# по столбцам
	for y in range(height):
		var up: int = maxi(0, y - 1) * width
		var mid: int = y * width
		var down: int = mini(height - 1, y + 1) * width
		for x in range(width):
			result[mid + x] = temp[up + x] * 0.25 + temp[mid + x] * 0.5 + temp[down + x] * 0.25
	return result


## Возвращает (расстояние до отрезка, километраж в точке проекции, 0).
func _nearest_on_segment(p: Vector2, a: Vector2, b: Vector2, dist_a: float, dist_b: float) -> Vector3:
	var ab: Vector2 = b - a
	var len2: float = ab.length_squared()
	if len2 < 0.000001:
		return Vector3(p.distance_to(a), dist_a, 0.0)
	var t: float = clampf((p - a).dot(ab) / len2, 0.0, 1.0)
	var closest: Vector2 = a + ab * t
	return Vector3(p.distance_to(closest), lerpf(dist_a, dist_b, t), 0.0)


func _chamfer_pass(reverse: bool) -> void:
	var offsets := [
		Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1),
		Vector2i(-1, -1), Vector2i(1, -1), Vector2i(-1, 1), Vector2i(1, 1),
	]
	if reverse:
		offsets = [
			Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1),
			Vector2i(1, 1), Vector2i(-1, 1), Vector2i(1, -1), Vector2i(-1, -1),
		]
	var z_start: int = rows - 1 if reverse else 0
	var z_step: int = -1 if reverse else 1
	for step_z in range(rows):
		var gz: int = z_start + step_z * z_step
		var x_start: int = cols - 1 if reverse else 0
		for step_x in range(cols):
			var gx: int = x_start + step_x * (-1 if reverse else 1)
			var index: int = gz * cols + gx
			var best: float = field_dist[index]
			var best_site: int = field_site[index]
			# Километраж тянем вместе с участком. Иначе у всех ячеек, до
			# которых дошёл chamfer, along остаётся нулём-заглушкой.
			var best_along: float = field_along[index]
			for off in offsets:
				var nx: int = gx + off.x
				var nz: int = gz + off.y
				if nx < 0 or nz < 0 or nx >= cols or nz >= rows:
					continue
				var n_index: int = nz * cols + nx
				if field_site[n_index] < 0:
					continue
				var distance: float = cell if (off.x == 0 or off.y == 0) else cell * 1.4142135
				var candidate: float = field_dist[n_index] + distance
				if candidate < best:
					best = candidate
					best_site = field_site[n_index]
					best_along = field_along[n_index]
			field_dist[index] = best
			field_site[index] = best_site
			field_along[index] = best_along


# ---------------------------------------------------------------- запросы


func _bilinear(field: PackedFloat32Array, x: float, z: float) -> float:
	if cols < 2 or rows < 2:
		return FAR
	var fx: float = (x - origin.x) / cell
	var fz: float = (z - origin.y) / cell
	var gx: int = clampi(int(floor(fx)), 0, cols - 2)
	var gz: int = clampi(int(floor(fz)), 0, rows - 2)
	var tx: float = clampf(fx - float(gx), 0.0, 1.0)
	var tz: float = clampf(fz - float(gz), 0.0, 1.0)
	var i00: int = gz * cols + gx
	var top: float = lerpf(field[i00], field[i00 + 1], tx)
	var bottom: float = lerpf(field[i00 + cols], field[i00 + cols + 1], tx)
	return lerpf(top, bottom, tz)


## Расстояние от точки до оси дороги (м).
func distance_to_road(x: float, z: float) -> float:
	if sparse:
		return _sparse_sample(x, z).x
	return _bilinear(field_dist, x, z)


## Расстояние и километраж ПРЯМО В УЗЛЕ сетки (gx, gz), без интерполяции.
##
## Сетка рельефа обычно совпадает с сеткой поля (обе строятся от одного
## прямоугольника с шагом terrain_cell), поэтому сборка рельефа читает узлы
## напрямую: это те же значения, но без двух билинейных выборок на ячейку.
func sample_grid(gx: int, gz: int) -> Vector2:
	if gx < 0 or gz < 0 or gx >= cols or gz >= rows:
		return Vector2(FAR, 0.0)
	var index: int = gz * cols + gx
	var distance: float = field_dist[index]
	var along: float = field_along[index]
	if cols < 2 or rows < 2:
		return Vector2(distance, along)
	# Та же страховка, что в along_road(): если четыре угла ячейки «голосуют»
	# за сильно разные километражи (рядом второй виток шпильки), усреднять
	# нельзя — берём километраж угла, ближайшего к дороге.
	var base: int = mini(gz, rows - 2) * cols + mini(gx, cols - 2)
	var i00: int = base
	var i10: int = base + 1
	var i01: int = base + cols
	var i11: int = i01 + 1
	var a_min: float = minf(minf(field_along[i00], field_along[i10]), minf(field_along[i01], field_along[i11]))
	var a_max: float = maxf(maxf(field_along[i00], field_along[i10]), maxf(field_along[i01], field_along[i11]))
	if a_max - a_min > ALONG_JUMP:
		var best: int = i00
		var best_dist: float = field_dist[i00]
		if field_dist[i10] < best_dist:
			best = i10
			best_dist = field_dist[i10]
		if field_dist[i01] < best_dist:
			best = i01
			best_dist = field_dist[i01]
		if field_dist[i11] < best_dist:
			best = i11
		along = field_along[best]
	return Vector2(distance, along)


## Совпадает ли сетка рельефа с сеткой поля дороги. Если да, расстояние и
## километраж можно читать напрямую через sample_grid().
func matches_grid(grid_origin: Vector2, grid_cell: float, grid_cols: int, grid_rows: int) -> bool:
	return (
		cols == grid_cols
		and rows == grid_rows
		and is_equal_approx(cell, grid_cell)
		and is_equal_approx(origin.x, grid_origin.x)
		and is_equal_approx(origin.y, grid_origin.y)
	)


## Километраж по трассе (м) для этой точки плана.
##
## Тонкость: если четыре угла сеточной ячейки «голосуют» за сильно разные
## километражи (рядом второй виток шпильки или лестница серпантина),
## билинейное усреднение изобретает километраж ПОСЕРЕДИНЕ — и высота дороги
## в этой точке уходит в несуществующую впадину. Поэтому при расхождении
## углов больше ALONG_JUMP берём километраж угла, ближайшего к дороге:
## оба варианта — настоящие высоты трассы, выдуманных не остаётся.
func along_road(x: float, z: float) -> float:
	if sparse:
		return _sparse_sample(x, z).y
	if cols < 2 or rows < 2:
		return 0.0
	var fx: float = (x - origin.x) / cell
	var fz: float = (z - origin.y) / cell
	var gx: int = clampi(int(floor(fx)), 0, cols - 2)
	var gz: int = clampi(int(floor(fz)), 0, rows - 2)
	var tx: float = clampf(fx - float(gx), 0.0, 1.0)
	var tz: float = clampf(fz - float(gz), 0.0, 1.0)
	var i00: int = gz * cols + gx
	var i10: int = i00 + 1
	var i01: int = i00 + cols
	var i11: int = i01 + 1
	var a_min: float = minf(minf(field_along[i00], field_along[i10]), minf(field_along[i01], field_along[i11]))
	var a_max: float = maxf(maxf(field_along[i00], field_along[i10]), maxf(field_along[i01], field_along[i11]))
	if a_max - a_min > ALONG_JUMP:
		# Углы disagree: ближе к дороге — правдивее.
		var best: int = i00
		var best_dist: float = field_dist[i00]
		if field_dist[i10] < best_dist:
			best = i10
			best_dist = field_dist[i10]
		if field_dist[i01] < best_dist:
			best = i01
			best_dist = field_dist[i01]
		if field_dist[i11] < best_dist:
			best = i11
		return field_along[best]
	var top: float = lerpf(field_along[i00], field_along[i10], tx)
	var bottom: float = lerpf(field_along[i01], field_along[i11], tx)
	return lerpf(top, bottom, tz)


## Гладкая базовая высота рельефа в точке плана.
func regional_height(x: float, z: float) -> float:
	if sparse:
		var f := Vector2(x, z) / 96.0
		var key := Vector2i(floori(f.x), floori(f.y))
		var t: Vector2 = f - Vector2(key)
		var sparse_top: float = lerpf(_regional_node(key), _regional_node(key + Vector2i(1, 0)), t.x)
		var sparse_bottom: float = lerpf(_regional_node(key + Vector2i(0, 1)), _regional_node(key + Vector2i(1, 1)), t.x)
		return lerpf(sparse_top, sparse_bottom, t.y)
	if regional.is_empty() or regional_cols < 2 or regional_rows < 2:
		return height_at_along(along_road(x, z))
	var fx: float = (x - regional_origin.x) / regional_cell
	var fz: float = (z - regional_origin.y) / regional_cell
	var gx: int = clampi(int(floor(fx)), 0, regional_cols - 2)
	var gz: int = clampi(int(floor(fz)), 0, regional_rows - 2)
	var tx: float = clampf(fx - float(gx), 0.0, 1.0)
	var tz: float = clampf(fz - float(gz), 0.0, 1.0)
	var i00: int = gz * regional_cols + gx
	var top: float = lerpf(regional[i00], regional[i00 + 1], tx)
	var bottom: float = lerpf(regional[i00 + regional_cols], regional[i00 + regional_cols + 1], tx)
	return lerpf(top, bottom, tz)


## Индекс отрезка для километража d: наибольший i в [lo, hi] с
## sample_dists[i] <= d (не дальше hi-1). Бинпоиск по сквозному километражу:
## при нескольких кривых с разным шагом выборки линейное отображение
## «длина -> индекс» уплывает на десятки метров, а бинпоиск точен всегда.
## На одной кривой результат совпадает со старым линейным (шаг там равномерный).
func _index_at_distance_range(d: float, lo: int, hi: int) -> int:
	var target: float = clampf(d, sample_dists[lo], sample_dists[hi])
	var a: int = lo
	var b: int = hi
	while a < b:
		var mid: int = (a + b + 1) / 2
		if sample_dists[mid] <= target:
			a = mid
		else:
			b = mid - 1
	return mini(a, hi - 1)


func _index_at_distance(d: float) -> int:
	return _index_at_distance_range(d, 0, samples.size() - 1)


func _frac_at_distance(d: float, i: int) -> float:
	var d0: float = sample_dists[i]
	var d1: float = sample_dists[i + 1]
	if d1 <= d0:
		return 0.0
	return clampf((clampf(d, 0.0, total_length) - d0) / (d1 - d0), 0.0, 1.0)


## Высота осевой линии на расстоянии d метров по трассе.
func height_at_along(d: float) -> float:
	if samples.size() < 2:
		return samples[0].y if not samples.is_empty() else 0.0
	var i: int = _index_at_distance(d)
	return lerpf(samples[i].y, samples[i + 1].y, _frac_at_distance(d, i))


## Точка осевой линии на расстоянии d метров от старта.
func point_at(d: float) -> Vector3:
	if samples.is_empty():
		return Vector3.ZERO
	if samples.size() < 2:
		return samples[0]
	var i: int = _index_at_distance(d)
	return samples[i].lerp(samples[i + 1], _frac_at_distance(d, i))


## Горизонтальная касательная на расстоянии d (единичная).
func direction_at(d: float) -> Vector3:
	if sample_dirs.size() < 2:
		return sample_dirs[0] if not sample_dirs.is_empty() else Vector3.FORWARD
	var i: int = _index_at_distance(d)
	var dir: Vector3 = sample_dirs[i].lerp(sample_dirs[i + 1], 0.5)
	if dir.length_squared() < 0.0001:
		dir = sample_dirs[i]
	if dir.length_squared() < 0.0001:
		return Vector3.FORWARD
	return dir.normalized()


## Точка кривой № curve_index на локальном расстоянии local_d (м).
## В отличие от point_at(), на стыке кривых не перескакивает на соседнюю:
## полотно каждой дороги строится по своей кривой.
func point_at_curve(curve_index: int, local_d: float) -> Vector3:
	if curve_index < 0 or curve_index >= curve_ranges.size() or samples.is_empty():
		return point_at(0.0)
	var r: Vector2i = curve_ranges[curve_index]
	if r.y <= r.x:
		return samples[r.x]
	var start_d: float = sample_dists[r.x]
	var target: float = start_d + clampf(local_d, 0.0, sample_dists[r.y] - start_d)
	var i: int = _index_at_distance_range(target, r.x, r.y)
	var d0: float = sample_dists[i]
	var d1: float = sample_dists[i + 1]
	var frac: float = clampf((target - d0) / (d1 - d0), 0.0, 1.0) if d1 > d0 else 0.0
	return samples[i].lerp(samples[i + 1], frac)


## Касательная кривой № curve_index на локальном расстоянии local_d.
func direction_at_curve(curve_index: int, local_d: float) -> Vector3:
	if curve_index < 0 or curve_index >= curve_ranges.size() or sample_dirs.is_empty():
		return direction_at(0.0)
	var r: Vector2i = curve_ranges[curve_index]
	if r.y <= r.x:
		return sample_dirs[r.x]
	var start_d: float = sample_dists[r.x]
	var target: float = start_d + clampf(local_d, 0.0, sample_dists[r.y] - start_d)
	var i: int = _index_at_distance_range(target, r.x, r.y)
	var dir: Vector3 = sample_dirs[i].lerp(sample_dirs[i + 1], 0.5)
	if dir.length_squared() < 0.0001:
		dir = sample_dirs[i]
	if dir.length_squared() < 0.0001:
		return Vector3.FORWARD
	return dir.normalized()


## Высота осевой линии кривой № curve_index на локальном расстоянии local_d.
func height_at_curve(curve_index: int, local_d: float) -> float:
	if curve_index < 0 or curve_index >= curve_ranges.size() or samples.is_empty():
		return height_at_along(0.0)
	var r: Vector2i = curve_ranges[curve_index]
	if r.y <= r.x:
		return samples[r.x].y
	var start_d: float = sample_dists[r.x]
	var target: float = start_d + clampf(local_d, 0.0, sample_dists[r.y] - start_d)
	var i: int = _index_at_distance_range(target, r.x, r.y)
	var d0: float = sample_dists[i]
	var d1: float = sample_dists[i + 1]
	var frac: float = clampf((target - d0) / (d1 - d0), 0.0, 1.0) if d1 > d0 else 0.0
	return lerpf(samples[i].y, samples[i + 1].y, frac)
