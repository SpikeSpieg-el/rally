## Bounded active world: full route metadata, but only local meshes/colliders.
## CPU terrain data uses one isolated worker on native builds. Web builds use
## the same resumable generator on the main thread; scene/physics/GPU work
## always remains on the main thread.
extends Node3D

# The frame clock is owned by the SceneTree root, not the streamed stage. If
# a completion callback frees the stage while a tick is being emitted, the
# emitter remains alive until queue_free() runs at the end of the frame.
class StreamClock extends Node:
	signal tick

	func _process(_delta: float) -> void:
		tick.emit()

	func cancel() -> void:
		for connection in get_signal_connection_list("tick"):
			disconnect("tick", connection.callable)

var _clock: StreamClock = null

const ROAD_LENGTH := 128.0
const TILE_SIZE := 96.0
const TILE_DIVISIONS := 16
const LOAD_RADIUS := 384.0
const KEEP_RADIUS := 576.0
## Перепланирование (пересчёт приоритетов всех тайлов и дорог) — заметная
## работа на главном потоке. На телефоне шаг 32 м означает новый план каждые
## 0.6 с на 190 км/ч; 48 м и 1.25 с дают вдвое меньше планов при том же
## запасе подгрузки (радиус 384 м всё равно больше любого шага).
const MOBILE_REPLAN_DISTANCE := 48.0
const MOBILE_REPLAN_SECONDS := 1.25
const GameSettings = preload("res://scripts/ui/game_settings.gd")


# У любой стриминговой трассы заранее загружаем коридор вдоль маршрута,
# а не огромный круг вокруг машины. При скорости 200 км/ч — до ~950 м.
const LIVE_LOOKAHEAD_MIN := 640.0
const LIVE_LOOKAHEAD_MAX := 960.0
const LIVE_LOOKAHEAD_SECONDS := 6.0
const DECOR_PRIORITY_OFFSET := 22000.0
const BACKGROUND_DECOR_PRIORITY := 1000000.0
const TERRAIN_SLICE_USEC := 1800
const LOADING_SLICE_USEC := 6000
const TerrainJob = preload("res://scripts/stream_terrain_job.gd")
const TerrainCache = preload("res://scripts/stream_terrain_cache.gd")

var stage
var roads: Dictionary = {}
var tiles: Dictionary = {}
var _road_index: Dictionary = {}
var _road_centres: Dictionary = {}
var _wanted_roads: Dictionary = {}
var _wanted_tiles: Dictionary = {}
# Separate player visibility from remote AI requests. Their prop collision must
# still be generated, but it must not starve the player's approaching scenery.
var _player_decor_priorities: Dictionary = {}
var _player_forest_priorities: Dictionary = {}
var _forest_key := Vector2i(2147483647, 2147483647)
var _pending: Array[Dictionary] = []
# Retired nodes stay available for a quick reversal until they are actually
# freed. Destroying a whole old region in a single frame causes another hitch.
var _retired_roads: Dictionary = {}
var _retired_tiles: Dictionary = {}
var _retire_queue: Array[Dictionary] = []
var _retire_enqueued: Dictionary = {}
var _jobs_since_retire: int = 0
var _ground_material: Material
var _road_busy: bool = false
var _terrain_busy: bool = false
var _terrain_key := Vector2i(2147483647, 2147483647)
var _busy: bool:
	get:
		return _road_busy or _terrain_busy
# Decoration may take many frames; it must never block road/terrain jobs.
var _decor_busy: bool = false
var _decor_id: int = -1
var _priming: bool = true
var _last_position := Vector3(INF, INF, INF)
var _refresh_clock: float = 0.0
var _holding_car: bool = false
var _saved_freeze: bool = false
var _saved_velocity := Vector3.ZERO
var _saved_angular_velocity := Vector3.ZERO
var _hold_release_physics_frame: int = 0
# Set false before initialize() to exercise the single-threaded Web path.
var allow_worker: bool = true
var _terrain_sampler: Node3D = null
var _terrain_cache = TerrainCache.new()
# Separate main-thread cache: the worker owns _terrain_cache exclusively.
var _scenery_height_cache = TerrainCache.new()
var _terrain_task_id: int = -1
var _stopping: bool = false
var _restarting_focus: bool = false
var _terrain_work_max_usec: int = 0
var _terrain_upload_max_usec: int = 0
var _terrain_collider_max_usec: int = 0

func initialize(owner_stage: Node3D, start: Vector3) -> void:
	stage = owner_stage
	var started: int = Time.get_ticks_msec()
	_clock = StreamClock.new()
	_clock.name = "StreamingFrameClock"
	_clock.process_mode = Node.PROCESS_MODE_ALWAYS
	# Emit after the streamer has made its scheduling decision for this frame.
	_clock.process_priority = 1000
	get_tree().root.add_child(_clock)
	set_process(true)
	_ground_material = stage._make_ground_material()
	if allow_worker and not OS.has_feature("web") and not OS.has_feature("nothreads") and not Engine.is_editor_hint() and stage.has_method("_make_streaming_terrain_sampler"):
		_terrain_sampler = stage._make_streaming_terrain_sampler()
	# A cheap spatial index of road chunks, including neighbouring switchbacks.
	var count: int = ceili(stage.network.total_length / ROAD_LENGTH)
	for id in range(count):
		_road_centres[id] = stage.network.point_at((float(id) + 0.5) * ROAD_LENGTH)
		var distance: float = float(id) * ROAD_LENGTH
		while distance <= minf(stage.network.total_length, float(id + 1) * ROAD_LENGTH):
			var point: Vector3 = stage.network.point_at(distance)
			var key := _tile_key(point)
			if not _road_index.has(key):
				_road_index[key] = {}
			_road_index[key][id] = true
			distance += 16.0
	_request(start, LOAD_RADIUS)
	var total: int = _pending.size()
	while not _pending.is_empty():
		await _run_job()
		stage._report_progress(lerpf(0.15, 0.8, 1.0 - float(_pending.size()) / float(maxi(1, total))), "Ближайшие повороты и рельеф…")
		await _clock.tick
	if stage.s_spawn().guardrails:
		var guardrail = stage.s_props().by_id(stage.s_spawn().guardrail_prop_id)
		if guardrail != null:
			stage._bake_prop_mesh(guardrail)
			await _clock.tick
			if _stopping:
				return
	# Baking prop scenes reads meshes and creates materials. Do it while the
	# loading screen is visible, not the first time a new tree appears in game.
	if stage.track.procedural_scenery and stage.has_method("_bake_prop_mesh"):
		var library = stage.s_props()
		var props: Array = library.active_props()
		var scenery = stage.s_scenery()
		var companion_ids: Array[String] = scenery.undergrowth_prop_ids.duplicate()
		if companion_ids.is_empty() and not scenery.undergrowth_prop_id.is_empty():
			companion_ids.append(scenery.undergrowth_prop_id)
		for companion_id in companion_ids:
			var companion = library.by_id(companion_id)
			if companion != null and not props.has(companion):
				props.append(companion)
		for ground_cover in library.ground_cover_props(scenery.ground_cover_prop_ids):
			if not props.has(ground_cover):
				props.append(ground_cover)
		var grass_ids: Array[String] = scenery.grass_prop_ids.duplicate()
		for grass_id in scenery.extra_grass_prop_ids:
			if not grass_ids.has(grass_id):
				grass_ids.append(grass_id)
		for grass_id in grass_ids:
			var grass = library.by_id(grass_id)
			if grass != null and grass.scene != null and not props.has(grass):
				props.append(grass)
		for prop in props:
			stage._bake_prop_mesh(prop)
			stage._report_progress(0.8, "Подготовка деревьев, травы и камней…")
			await _clock.tick
			if _stopping:
				return
	# Prime the SAME visual corridor used during driving, on authored as well
	# as procedural routes. Never reveal an empty first bend after loading.
	_request(start, LOAD_RADIUS)
	while not _pending.is_empty():
		await _run_job()
		if _stopping:
			return
		stage._report_progress(0.8, "Подготовка объектов перед стартом…")
		await _clock.tick
	print("Streamed start: %d ms; %d road chunks; %d terrain tiles; no global distance field" % [Time.get_ticks_msec() - started, roads.size(), tiles.size()])
	# Expand in the background once the start area is safe.
	_last_position = Vector3(INF, INF, INF)
	_priming = false
	set_process(true)

func _tile_key(point: Vector3) -> Vector2i:
	return Vector2i(floori(point.x / TILE_SIZE), floori(point.z / TILE_SIZE))

# Match the exact triangles used by streamed terrain, even before a tile has
# finished loading. Never read the worker's cache from the main thread.
func terrain_height(x: float, z: float) -> float:
	var cell: float = TILE_SIZE / float(TILE_DIVISIONS)
	var gx: int = floori(x / cell)
	var gz: int = floori(z / cell)
	var u: float = x / cell - float(gx)
	var v: float = z / cell - float(gz)
	var key := Vector2i(floori(float(gx) / TILE_DIVISIONS), floori(float(gz) / TILE_DIVISIONS))
	var body = tiles.get(key, _retired_tiles.get(key))
	var heights := PackedFloat32Array()
	if is_instance_valid(body) and body.has_meta("terrain_heights"):
		heights = body.get_meta("terrain_heights")
	var h00: float
	var h10: float
	var h01: float
	var h11: float
	if not heights.is_empty():
		var halo: int = TILE_DIVISIONS + 3
		var lx: int = gx - key.x * TILE_DIVISIONS + 1
		var lz: int = gz - key.y * TILE_DIVISIONS + 1
		var index: int = lz * halo + lx
		h00 = heights[index]
		h10 = heights[index + 1]
		h01 = heights[index + halo]
		h11 = heights[index + halo + 1]
	else:
		h00 = _scenery_vertex_height(Vector2i(gx, gz), cell)
		h10 = _scenery_vertex_height(Vector2i(gx + 1, gz), cell)
		h01 = _scenery_vertex_height(Vector2i(gx, gz + 1), cell)
		h11 = _scenery_vertex_height(Vector2i(gx + 1, gz + 1), cell)
	if u + v <= 1.0:
		return h00 + u * (h10 - h00) + v * (h01 - h00)
	return h11 * (u + v - 1.0) + h10 * (1.0 - v) + h01 * (1.0 - u)

func _scenery_vertex_height(lattice: Vector2i, cell: float) -> float:
	var cached = _scenery_height_cache.get_sample(lattice)
	if cached != null:
		return cached.z
	var x: float = float(lattice.x) * cell
	var z: float = float(lattice.y) * cell
	var distance: float = stage.network.distance_to_road(x, z)
	var along: float = stage.network.along_road(x, z)
	# TerrainJob stores heights as float32, so round the fallback identically.
	var height: float = PackedFloat32Array([stage._height_with_sample(x, z, distance, along) - stage._road_ditch(distance)])[0]
	_scenery_height_cache.put_sample(lattice, Vector3(distance, along, height))
	return height

# Returns {} when the streamed tile is not currently loaded (avoids expensive
# distance-field searches during editor brush hover).
func cached_tile_height(x: float, z: float) -> Dictionary:
	var cell: float = TILE_SIZE / float(TILE_DIVISIONS)
	var gx: int = floori(x / cell)
	var gz: int = floori(z / cell)
	var u: float = x / cell - float(gx)
	var v: float = z / cell - float(gz)
	var key := Vector2i(floori(float(gx) / TILE_DIVISIONS), floori(float(gz) / TILE_DIVISIONS))
	var body = tiles.get(key, _retired_tiles.get(key))
	if not is_instance_valid(body) or not body.has_meta("terrain_heights"):
		return {}
	var heights: PackedFloat32Array = body.get_meta("terrain_heights")
	if heights.is_empty():
		return {}
	var halo: int = TILE_DIVISIONS + 3
	var lx: int = gx - key.x * TILE_DIVISIONS + 1
	var lz: int = gz - key.y * TILE_DIVISIONS + 1
	var index: int = lz * halo + lx
	var h00: float = heights[index]
	var h10: float = heights[index + 1]
	var h01: float = heights[index + halo]
	var h11: float = heights[index + halo + 1]
	var h: float
	if u + v <= 1.0:
		h = h00 + u * (h10 - h00) + v * (h01 - h00)
	else:
		h = h11 * (u + v - 1.0) + h10 * (1.0 - v) + h01 * (1.0 - u)
	return {"height": h}

func _tile_centre(key: Vector2i) -> Vector3:
	return Vector3((float(key.x) + 0.5) * TILE_SIZE, 0.0, (float(key.y) + 0.5) * TILE_SIZE)

func _plan_distance_squared(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x, a.z).distance_squared_to(Vector2(b.x, b.z))

func _request(centre_pos: Vector3, radius: float = LOAD_RADIUS) -> void:
	_last_position = centre_pos
	_wanted_roads.clear()
	_wanted_tiles.clear()
	_pending.clear()
	_player_decor_priorities.clear()
	_player_forest_priorities.clear()
	var tile_priorities: Dictionary = {}
	var road_priorities: Dictionary = {}
	var centre: Vector2i = _tile_key(centre_pos)
	var forward := Vector2.ZERO
	var velocity := Vector3.ZERO
	if stage.car != null:
		velocity = stage.global_transform.basis.inverse() * stage.car.linear_velocity
		if Vector2(velocity.x, velocity.z).length_squared() > 4.0:
			forward = Vector2(velocity.x, velocity.z).normalized()
	var reach: int = ceili(radius / TILE_SIZE) + 1
	for z in range(-reach, reach + 1):
		for x in range(-reach, reach + 1):
			var key: Vector2i = centre + Vector2i(x, z)
			var tile_centre: Vector3 = _tile_centre(key)
			var distance_squared: float = _plan_distance_squared(centre_pos, tile_centre)
			if distance_squared > pow(radius + TILE_SIZE * 0.71, 2.0):
				continue
			var offset := Vector2(tile_centre.x - centre_pos.x, tile_centre.z - centre_pos.z)
			var priority: float = distance_squared - offset.dot(forward) * 180.0
			if key == centre:
				priority -= 2000000.0
			tile_priorities[key] = priority

	# Дополнительный коридор следует изгибам, а не направлению взгляда:
	# шпильки и подъёмы подгружаются даже когда они за ближайшим поворотом.
	if stage.track != null and stage.network.distance_to_road(centre_pos.x, centre_pos.z) < 80.0:
		var along: float = stage.network.along_road(centre_pos.x, centre_pos.z)
		var tangent: Vector3 = stage.network.direction_at(along)
		var direction: float = -1.0 if velocity.length_squared() > 4.0 and velocity.dot(tangent) < -1.0 else 1.0
		var speed: float = Vector2(velocity.x, velocity.z).length()
		var ahead: float = clampf(LIVE_LOOKAHEAD_MIN + speed * LIVE_LOOKAHEAD_SECONDS, LIVE_LOOKAHEAD_MIN, LIVE_LOOKAHEAD_MAX)
		var total: float = stage.network.total_length
		var distance := 0.0
		while distance <= ahead:
			var target: float = clampf(along + direction * distance, 0.0, total)
			var target_point: Vector3 = stage.network.point_at(target)
			var target_key := _tile_key(target_point)
			var route_priority: float = 20000.0 + distance * 100.0
			var road_id: int = mini(floori(target / ROAD_LENGTH), ceili(total / ROAD_LENGTH) - 1)
			if road_id >= 0:
				road_priorities[road_id] = minf(float(road_priorities.get(road_id, INF)), route_priority)
			for dz in range(-1, 2):
				for dx in range(-1, 2):
					var key := target_key + Vector2i(dx, dz)
					var cost: float = route_priority + float(dx * dx + dz * dz) * 6000.0
					tile_priorities[key] = minf(float(tile_priorities.get(key, INF)), cost)
			if target <= 0.0 and direction < 0.0 or target >= total and direction > 0.0:
				break
			distance += TILE_SIZE * 0.5

	# Snapshot player-only visibility BEFORE adding remote physics focuses.
	# Linear distance priorities prevent nearby props from starving behind the
	# squared-distance terrain backlog. Centre collision jobs still win.
	for key in tile_priorities:
		var visual_distance: float = sqrt(_plan_distance_squared(centre_pos, _tile_centre(key)))
		_player_forest_priorities[key] = DECOR_PRIORITY_OFFSET + visual_distance * 80.0
		for id in _road_index.get(key, {}):
			var visual_distance_road: float = sqrt(_plan_distance_squared(centre_pos, _road_centres[id]))
			_player_decor_priorities[id] = DECOR_PRIORITY_OFFSET + maxf(0.0, visual_distance_road - ROAD_LENGTH) * 80.0
	for id in road_priorities:
		_player_decor_priorities[id] = minf(float(_player_decor_priorities.get(id, INF)), float(road_priorities[id]))

	# AI runs the same rigid-body physics even outside the player's load radius.
	# Union small physical corridors into this one request (not separate requests
	# that would clear each other's wanted sets). Car executors hold safely until
	# is_area_ready() and two physics frames confirm colliders are registered.
	var race: Node = stage.get_node_or_null("AiRace")
	if race != null and race.has_method("physics_focuses"):
		for focus: Vector3 in race.call("physics_focuses"):
			var focus_along: float = stage.network.along_road(focus.x, focus.z)
			for distance in range(-48, 145, 48):
				var along := clampf(focus_along + float(distance), 0.0, stage.network.total_length)
				var point: Vector3 = focus if distance == 0 else stage.network.point_at(along)
				var cost := -500000.0 if distance == 0 else 10000.0 + absf(float(distance)) * 120.0
				# Cover the safety square, not an unconditional 3x3 tile block
				# at EVERY path point. Full-resolution colliders stay unchanged.
				var low := _tile_key(point - Vector3(24.0, 0.0, 24.0))
				var high := _tile_key(point + Vector3(24.0, 0.0, 24.0))
				for z in range(low.y, high.y + 1):
					for x in range(low.x, high.x + 1):
						var key := Vector2i(x, z)
						tile_priorities[key] = minf(float(tile_priorities.get(key, INF)), cost)
				var road_id := mini(floori(along / ROAD_LENGTH), ceili(stage.network.total_length / ROAD_LENGTH) - 1)
				if road_id >= 0:
					road_priorities[road_id] = minf(float(road_priorities.get(road_id, INF)), cost)

	for key in tile_priorities:
		_wanted_tiles[key] = true
		if _retired_tiles.has(key):
			tiles[key] = _retired_tiles[key]
			_retired_tiles.erase(key)
		if not tiles.has(key) and key != _terrain_key:
			_pending.append({"kind": "terrain", "key": key, "priority": tile_priorities[key]})
		elif tiles.has(key) and stage.s_scenery().world_forest and key != _forest_key and not tiles[key].has_meta("world_forest"):
			_pending.append({"kind": "forest", "key": key, "priority": float(_player_forest_priorities.get(key, BACKGROUND_DECOR_PRIORITY))})
		for id in _road_index.get(key, {}):
			_wanted_roads[id] = true
	for id in road_priorities:
		_wanted_roads[id] = true
	for id in _wanted_roads:
		if _retired_roads.has(id):
			roads[id] = _retired_roads[id]
			_retired_roads.erase(id)
		var road_centre: Vector3 = _road_centres[id]
		var offset := Vector2(road_centre.x - centre_pos.x, road_centre.z - centre_pos.z)
		var priority: float = _plan_distance_squared(centre_pos, road_centre) - offset.dot(forward) * 180.0
		priority = minf(priority, float(road_priorities.get(id, INF)))
		if not roads.has(id):
			_pending.append({"kind": "road", "key": id, "priority": priority - TILE_SIZE * TILE_SIZE})
		elif not roads[id].has_meta("decorated") and id != _decor_id:
			_pending.append({"kind": "decor", "key": id, "priority": float(_player_decor_priorities.get(id, BACKGROUND_DECOR_PRIORITY))})
	_sort_pending()
	for key in tiles.keys():
		if key != _forest_key and not _wanted_tiles.has(key) and _plan_distance_squared(centre_pos, _tile_centre(key)) > KEEP_RADIUS * KEEP_RADIUS:
			_schedule_retirement("terrain", key, tiles[key])
			tiles.erase(key)
	for id in roads.keys():
		if id != _decor_id and not _wanted_roads.has(id) and _plan_distance_squared(centre_pos, _road_centres[id]) > KEEP_RADIUS * KEEP_RADIUS:
			_schedule_retirement("road", id, roads[id])
			roads.erase(id)


func _sort_pending() -> void:
	_pending.sort_custom(func(a: Dictionary, b: Dictionary): return float(a.priority) < float(b.priority))


func _schedule_retirement(kind: String, key, node: Node) -> void:
	var retired: Dictionary = _retired_tiles if kind == "terrain" else _retired_roads
	retired[key] = node
	var instance_id: int = node.get_instance_id()
	# A reclaimed node can be retired again before its old queue entry is
	# visited. Keep one entry per node even under repeated reversals/teleports.
	if not _retire_enqueued.has(instance_id):
		_retire_enqueued[instance_id] = true
		_retire_queue.append({"kind": kind, "key": key, "node": node, "instance_id": instance_id})


func _retire_one() -> bool:
	# Reclaimed chunks leave stale entries. Bound their cleanup too, even if a
	# player repeatedly teleports between two areas before the queue drains.
	for _attempt in range(mini(8, _retire_queue.size())):
		var item: Dictionary = _retire_queue.pop_front()
		_retire_enqueued.erase(item.instance_id)
		var retired: Dictionary = _retired_tiles if item.kind == "terrain" else _retired_roads
		# The player may have returned before the node was destroyed.
		if retired.get(item.key) != item.node:
			continue
		retired.erase(item.key)
		if is_instance_valid(item.node):
			item.node.queue_free()
		return true
	return false

func _has_tile_collider(tile_node: Node) -> bool:
	if not is_instance_valid(tile_node) or tile_node.is_queued_for_deletion() or not tile_node.is_inside_tree():
		return false
	for child in tile_node.get_children():
		if child is CollisionShape3D and (child as CollisionShape3D).shape != null:
			return true
	return false


func _has_road_collider(road_node: Node) -> bool:
	if not is_instance_valid(road_node) or road_node.is_queued_for_deletion() or not road_node.is_inside_tree():
		return false
	var surface := road_node.get_node_or_null("RoadSurface") as StaticBody3D
	if surface == null or surface.is_queued_for_deletion() or not surface.is_inside_tree():
		return false
	for child in surface.get_children():
		if child is CollisionShape3D and (child as CollisionShape3D).shape != null:
			return true
	return false


func is_area_ready(centre_pos: Vector3, margin: float = 16.0) -> bool:
	if _stopping or stage == null or stage.network == null or stage.track == null:
		return false
	var min_tile := _tile_key(centre_pos - Vector3(margin, 0.0, margin))
	var max_tile := _tile_key(centre_pos + Vector3(margin, 0.0, margin))
	for tz in range(min_tile.y, max_tile.y + 1):
		for tx in range(min_tile.x, max_tile.x + 1):
			var key := Vector2i(tx, tz)
			if not tiles.has(key) or not _has_tile_collider(tiles[key]):
				return false
	var distance: float = stage.network.distance_to_road(centre_pos.x, centre_pos.z)
	var along: float = stage.network.along_road(centre_pos.x, centre_pos.z)
	var total: float = stage.network.total_length
	var corridor: float = stage.track.half_width_at(along) + stage.track.road_shoulder + 6.0
	if distance <= corridor and total > 0.0:
		var max_id: int = maxi(0, ceili(total / ROAD_LENGTH) - 1)
		var min_along: float = clampf(along - margin, 0.0, total)
		var max_along: float = clampf(along + margin, 0.0, total)
		var id_start: int = mini(floori(min_along / ROAD_LENGTH), max_id)
		var id_end: int = mini(floori(max_along / ROAD_LENGTH), max_id)
		for road_id in range(id_start, id_end + 1):
			if not roads.has(road_id) or not _has_road_collider(roads[road_id]):
				return false
	return true


func reset_for_restart(start_pos_local: Vector3) -> void:
	_holding_car = false
	_saved_freeze = false
	_saved_velocity = Vector3.ZERO
	_saved_angular_velocity = Vector3.ZERO
	_hold_release_physics_frame = 0
	_refresh_clock = 0.0
	if not _stopping and not _busy and is_inside_tree():
		_last_position = start_pos_local
		_request(start_pos_local, LOAD_RADIUS)
	else:
		_last_position = Vector3(INF, INF, INF)


func prepare_for_restart(start_pos_local: Vector3) -> void:
	if _stopping or stage == null:
		return
	_restarting_focus = true
	_holding_car = false
	_saved_freeze = false
	_saved_velocity = Vector3.ZERO
	_saved_angular_velocity = Vector3.ZERO
	_hold_release_physics_frame = 0
	_refresh_clock = 0.0
	_last_position = start_pos_local
	while _busy:
		if _stopping or _clock == null:
			_restarting_focus = false
			return
		await _clock.tick
	_request(start_pos_local, LOAD_RADIUS)
	var retried_request := false
	while not is_area_ready(start_pos_local):
		if _stopping or _clock == null:
			_restarting_focus = false
			return
		if _busy:
			await _clock.tick
			continue
		var next_idx := -1
		for i in range(_pending.size()):
			if _pending[i].kind != "decor" and _pending[i].kind != "forest":
				next_idx = i
				break
		if next_idx < 0:
			if not retried_request:
				retried_request = true
				_request(start_pos_local, LOAD_RADIUS)
				continue
			break
		_jobs_since_retire = 0
		await _run_job(next_idx)
		if _stopping or _clock == null:
			_restarting_focus = false
			return
		if not is_area_ready(start_pos_local):
			await _clock.tick
	# Новые StaticBody3D (Terrain и RoadSurface) добавляются внутри StreamClock._process;
	# даём JoltPhysics3D два физических шага на регистрацию коллайдеров до разморозки машины.
	var tree := get_tree()
	if tree != null and is_inside_tree():
		await tree.physics_frame
		if _stopping or not is_inside_tree():
			_restarting_focus = false
			return
		await tree.physics_frame
		if _stopping or not is_inside_tree():
			_restarting_focus = false
			return
	_restarting_focus = false


func _process(delta: float) -> void:
	if _priming or _stopping or _restarting_focus or stage == null or not stage._stage_live or stage.car == null or stage.is_paused or bool(stage.get("_restarting")):
		return
	# Road/tile data is stage-local; this node itself remains stationary.
	var car_pos: Vector3 = stage.to_local(stage.car.global_position)
	_refresh_clock += delta
	# The frame clock resumes jobs after this scheduling decision. Independent
	# lanes may share a frame, but no lane starts a second job before finishing.
	var replan_distance: float = MOBILE_REPLAN_DISTANCE if GameSettings.is_low_power_runtime() else 32.0
	var replan_seconds: float = MOBILE_REPLAN_SECONDS if GameSettings.is_low_power_runtime() else 1.0
	if not _road_busy and (_plan_distance_squared(car_pos, _last_position) > replan_distance * replan_distance or _refresh_clock > replan_seconds):
		_refresh_clock = 0.0
		_request(car_pos)
	var distance: float = stage.network.distance_to_road(car_pos.x, car_pos.z)
	var along: float = stage.network.along_road(car_pos.x, car_pos.z)
	var road_id: int = floori(along / ROAD_LENGTH)
	road_id = mini(road_id, ceili(stage.network.total_length / ROAD_LENGTH) - 1)
	var needs_road: bool = distance <= stage.track.half_width_at(along) + stage.track.road_shoulder + 2.0
	# Off-road teleports only need ground: the nearest road may be kilometres
	# away and outside the streamed radius, so requiring it would freeze forever.
	var safe: bool = tiles.has(_tile_key(car_pos)) and (not needs_road or roads.has(road_id)) and is_area_ready(car_pos, 6.0)
	if not safe and not _busy and _refresh_clock > 0.1:
		_refresh_clock = 0.0
		_request(car_pos)
	# Teleports/resets must never drop the car through a chunk still loading.
	if not safe:
		if not _holding_car:
			_saved_freeze = stage.car.freeze
			_saved_velocity = stage.car.linear_velocity
			_saved_angular_velocity = stage.car.angular_velocity
			stage.car.freeze = true
			_holding_car = true
		_hold_release_physics_frame = 0
	elif _holding_car:
		var frame: int = int(Engine.get_physics_frames())
		if _hold_release_physics_frame == 0:
			_hold_release_physics_frame = frame + 2
		if frame >= _hold_release_physics_frame:
			stage.car.freeze = _saved_freeze
			stage.car.linear_velocity = _saved_velocity
			stage.car.angular_velocity = _saved_angular_velocity
			_holding_car = false
			_hold_release_physics_frame = 0
	# One new job per frame, but a worker waiting on terrain must not lock out
	# road/scenery preparation. At most one coroutine per lane is in flight.
	var next := -1
	for i in range(_pending.size()):
		if _job_can_start(_pending[i]):
			next = i
			break
	if next >= 0:
		_run_job(next)
	elif not _busy and not _decor_busy:
		_retire_one()


func _job_can_start(job: Dictionary) -> bool:
	match String(job.kind):
		"road":
			return not _road_busy
		"terrain":
			return not _terrain_busy
		"decor", "forest":
			return not _decor_busy
	return false

func _run_job(index: int = 0) -> void:
	if _pending.is_empty() or not _job_can_start(_pending[index]):
		return
	# One bounded retirement step instead of starting construction in this call.
	# Other in-flight lanes may resume later in the frame. Drain a large
	# teleport backlog more aggressively to keep memory bounded.
	var retire_interval: int = 1 if _retired_tiles.size() + _retired_roads.size() > 40 else 3
	if _jobs_since_retire >= retire_interval and _retire_one():
		_jobs_since_retire = 0
		return
	var job: Dictionary = _pending[index]
	_pending.remove_at(index)
	_jobs_since_retire += 1
	if job.kind == "forest":
		_decor_busy = true
		_forest_key = job.key
		if tiles.has(job.key) and not tiles[job.key].has_meta("world_forest"):
			await stage._spawn_world_forest(tiles[job.key], TILE_SIZE, _clock)
			if not _stopping and is_instance_valid(tiles.get(job.key)) and stage.has_method("apply_chunk_graphics"):
				stage.apply_chunk_graphics(tiles[job.key])
		_forest_key = Vector2i(2147483647, 2147483647)
		_decor_busy = false
		return
	if job.kind == "decor":
		_decor_busy = true
		_decor_id = int(job.key)
		await _run_decor(job)
		_decor_busy = false
		_decor_id = -1
		return
	if job.kind == "road" and not roads.has(job.key):
		_road_busy = true
		var id: int = int(job.key)
		var root := Node3D.new()
		root.name = "Road_%04d" % id
		add_child(root)
		await stage._build_road(true, 0.0, 0.0, float(id) * ROAD_LENGTH, float(id + 1) * ROAD_LENGTH, root)
		roads[id] = root
		if not _priming:
			_pending.append({"kind": "decor", "key": id, "priority": float(_player_decor_priorities.get(id, BACKGROUND_DECOR_PRIORITY))})
			_sort_pending()
		_road_busy = false
	elif job.kind == "terrain" and not tiles.has(job.key):
		_terrain_busy = true
		_terrain_key = job.key
		await _build_tile(job.key)
		_terrain_key = Vector2i(2147483647, 2147483647)
		_terrain_busy = false

func _run_decor(job: Dictionary) -> void:
	if roads.has(job.key) and not roads[job.key].has_meta("decorated"):
		var id: int = int(job.key)
		var root: Node3D = roads[id]
		if stage.track.spawn_edge_posts and stage.s_spawn().edge_posts:
			stage._spawn_edge_posts(float(id) * ROAD_LENGTH, float(id + 1) * ROAD_LENGTH, root)
			await _clock.tick
			if _stopping or not is_instance_valid(root):
				return
		if stage.s_spawn().guardrails:
			await stage._spawn_guardrails(float(id) * ROAD_LENGTH, float(id + 1) * ROAD_LENGTH, root, true)
			if _stopping or not is_instance_valid(root):
				return
		if stage.track.procedural_scenery:
			await stage._spawn_procedural_scenery(true, float(id) * ROAD_LENGTH, float(id + 1) * ROAD_LENGTH, root)
		if _stopping or not is_instance_valid(root):
			return
		# Оформление спецучастка едет тем же чанком, что и лес: ленты,
		# зрители и ЛЭП появляются и уезжают вместе с геометрией вокруг.
		if stage.has_method("_spawn_stage_dressing"):
			await stage._spawn_stage_dressing(float(id) * ROAD_LENGTH, float(id + 1) * ROAD_LENGTH, root, _clock)
		if _stopping or not is_instance_valid(root):
			return
		if stage.has_method("apply_chunk_graphics"):
			stage.apply_chunk_graphics(root)
		root.set_meta("decorated", true)

func _build_tile(key: Vector2i) -> void:
	var sampler = _terrain_sampler if _terrain_sampler != null else stage
	var job = TerrainJob.new(sampler, key, TILE_SIZE, TILE_DIVISIONS, _terrain_cache)
	if _terrain_sampler != null:
		_terrain_task_id = WorkerThreadPool.add_task(job.run, false, "Stream terrain data")
		while not WorkerThreadPool.is_task_completed(_terrain_task_id):
			await _clock.tick
			if _stopping:
				return
		WorkerThreadPool.wait_for_task_completion(_terrain_task_id)
		_terrain_task_id = -1
	else:
		var slice_usec: int = LOADING_SLICE_USEC if _priming else TERRAIN_SLICE_USEC
		while not job.advance(slice_usec):
			await _clock.tick
			if _stopping:
				return
	_terrain_work_max_usec = maxi(_terrain_work_max_usec, job.work_usec)
	# GPU upload and physics shape creation can each stall independently. Never
	# combine them with generation (or each other) in one frame. In particular,
	# don't call mesh.create_trimesh_shape(): that reads mesh data back from the
	# rendering server. The collision faces were prepared from the CPU arrays.
	await _clock.tick
	if _stopping:
		return
	var started: int = Time.get_ticks_usec()
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, job.mesh_arrays())
	_terrain_upload_max_usec = maxi(_terrain_upload_max_usec, Time.get_ticks_usec() - started)
	await _clock.tick
	if _stopping:
		return
	started = Time.get_ticks_usec()
	var shape := ConcavePolygonShape3D.new()
	shape.backface_collision = true
	shape.set_faces(job.faces)
	var body := StaticBody3D.new()
	body.name = "Terrain_%d_%d" % [key.x, key.y]
	# Retain the CPU grid for exact prop placement without GPU readback.
	body.set_meta("terrain_heights", job.heights)
	body.position = job.origin
	body.add_to_group("Grass")
	var visual := MeshInstance3D.new()
	visual.mesh = mesh
	visual.material_override = _ground_material
	visual.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	body.add_child(visual)
	var collider := CollisionShape3D.new()
	collider.shape = shape
	body.add_child(collider)
	add_child(body)
	tiles[key] = body
	if not _priming and stage.s_scenery().world_forest:
		_pending.append({"kind": "forest", "key": key, "priority": float(_player_forest_priorities.get(key, BACKGROUND_DECOR_PRIORITY))})
		_sort_pending()
	_terrain_collider_max_usec = maxi(_terrain_collider_max_usec, Time.get_ticks_usec() - started)


func _exit_tree() -> void:
	_stopping = true
	if _clock != null:
		_clock.cancel()
		_clock.queue_free()
		_clock = null
	# Wait only when closing/rebuilding the world, never during gameplay. This
	# ensures the private sampler outlives the one in-flight worker task.
	if _terrain_task_id >= 0:
		WorkerThreadPool.wait_for_task_completion(_terrain_task_id)
		_terrain_task_id = -1
	if _terrain_sampler != null:
		_terrain_sampler.free()
		_terrain_sampler = null

func statistics() -> Dictionary:
	var player_decor_missing := 0
	var background_decor_pending := 0
	for id in _player_decor_priorities:
		if not roads.has(id) or not roads[id].has_meta("decorated"):
			player_decor_missing += 1
	for job in _pending:
		if (job.kind == "decor" or job.kind == "forest") and float(job.priority) >= BACKGROUND_DECOR_PRIORITY:
			background_decor_pending += 1
	return {"road_chunks": roads.size(), "terrain_tiles": tiles.size(),
		"pending_jobs": _pending.size(),
		"player_decor_missing": player_decor_missing,
		"background_decor_pending": background_decor_pending,
		"decor_busy": _decor_busy,
		"retired_nodes": _retired_tiles.size() + _retired_roads.size(), "terrain_triangles": tiles.size() * TILE_DIVISIONS * TILE_DIVISIONS * 2,
		"global_field_cells": stage.network.field_dist.size(),
		"terrain_worker": _terrain_sampler != null,
		"road_busy": _road_busy, "terrain_busy": _terrain_busy,
		"terrain_work_max_ms": float(_terrain_work_max_usec) / 1000.0,
		"terrain_upload_max_ms": float(_terrain_upload_max_usec) / 1000.0,
		"terrain_collider_max_ms": float(_terrain_collider_max_usec) / 1000.0}
