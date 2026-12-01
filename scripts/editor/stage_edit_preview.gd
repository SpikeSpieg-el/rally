## Bounded editor-only preview. Never starts the gameplay streamer, its frame
## clock, forests or physics. Full world generation remains a play-mode task.
@tool
extends RefCounted

const TerrainJob = preload("res://scripts/stream_terrain_job.gd")
const Network = preload("res://scripts/road_network.gd")
const FAST_RADIUS := 160.0
const DETAIL_RADIUS := 240.0
const FAST_DIVISIONS := 40
const DETAIL_DIVISIONS := 96
const SLICE_USEC := 2000
## Обзор всей карты: прямоугольник покрывает всю сеть дорог с полем,
## рельеф — одним грубым мешем, дороги — тонкими лентами.
const OVERVIEW_MARGIN := 500.0
const OVERVIEW_DIVISIONS := 128
const OVERVIEW_ROAD_STEP := 10.0
const OVERVIEW_ROAD_HALF := 3.2
const OVERVIEW_ROAD_LIFT := 0.6


func build(stage: Node3D, curves: Array[Curve3D], focus: Vector3, fast: bool, overview: bool = false) -> void:
	var radius: float = FAST_RADIUS if fast else DETAIL_RADIUS
	var divisions: int = FAST_DIVISIONS if fast else DETAIL_DIVISIONS
	var area := Rect2(Vector2(focus.x - radius, focus.z - radius), Vector2.ONE * radius * 2.0)
	if overview:
		area = _overview_area(curves)
		divisions = OVERVIEW_DIVISIONS
	var tree: SceneTree = stage.get_tree()
	stage._clear_generated()
	var destination: Node3D = stage.generated
	stage.terrain_rect = area
	stage._ground_grid.clear()
	stage._hills_cache.clear()
	stage._setup_noise()
	# Keep all curves in the sparse metadata index so junction heights and
	# chainage match gameplay, but create geometry only inside this small area.
	await tree.process_frame
	if not _alive(stage, destination):
		return
	stage.network = Network.build_sparse_multi(curves)
	stage.start_pos = stage.network.point_at(0.0)
	stage.finish_pos = stage.network.point_at(stage.network.total_length)
	stage._setup_bridges()
	stage.river_network = null
	if not fast and not overview:
		stage._setup_river()
	if stage.terrain_mesh != null:
		stage.terrain_mesh.mesh = null
	if stage.terrain_collider != null:
		stage.terrain_collider.shape = null
	var job = TerrainJob.new(stage, Vector2i.ZERO, area.size.x, divisions)
	job.origin = Vector3(area.position.x, 0.0, area.position.y)
	while not job.advance(SLICE_USEC):
		await tree.process_frame
		if not _alive(stage, destination):
			return
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, job.mesh_arrays())
	var visual := MeshInstance3D.new()
	visual.name = "EditorTerrain"
	visual.mesh = mesh
	visual.position = job.origin
	visual.material_override = stage._make_ground_material()
	visual.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	destination.add_child(visual)
	# CPU grid supports terrain picking/brushes without a single collider.
	var grid := PackedFloat32Array()
	grid.resize(job.width * job.width)
	for z in range(job.width):
		for x in range(job.width):
			grid[z * job.width + x] = job.heights[(z + 1) * job.halo + x + 1]
	stage._ground_grid = grid
	stage._ground_origin = area.position
	stage._ground_cell = job.cell
	stage._ground_cols = job.width
	stage._ground_rows = job.width
	await tree.process_frame
	if not _alive(stage, destination):
		return
	if overview:
		# Обзорный режим: лёгкие ленты всей сети вместо тяжёлых полотен.
		await _build_overview_roads(stage, curves, destination)
		print("Обзор всей карты: %.0f × %.0f м, %d вершин рельефа (сетка %.1f м)" % [
			area.size.x, area.size.y, grid.size(), job.cell])
		return
	var spans: Array = road_spans(stage.network, area.grow(20.0))
	for span in spans:
		await stage._build_road_ribbon(int(span.x), span.y, span.z, true, 0.0, 0.0, destination, false, null, true)
		await tree.process_frame
		if not _alive(stage, destination):
			return
	if not fast:
		stage._build_river(area)
		stage._build_lakes(area)
		stage._spawn_bridges(area)
	print("Editor preview: %.0f × %.0f m, %d terrain vertices, %d road spans; no streamer/forest/colliders" % [area.size.x, area.size.y, grid.size(), spans.size()])


## Прямоугольник, покрывающий всю сеть дорог с полем вокруг.
func _overview_area(curves: Array[Curve3D]) -> Rect2:
	var bounds := Rect2()
	var first := true
	for curve in curves:
		if curve == null:
			continue
		var points: PackedVector3Array = curve.get_baked_points()
		if points.is_empty():
			continue
		for p in points:
			var point := Vector2(p.x, p.z)
			if first:
				bounds = Rect2(point, Vector2.ZERO)
				first = false
			else:
				bounds = bounds.expand(point)
	if first:
		return Rect2(Vector2(-2500.0, -2500.0), Vector2(5000.0, 5000.0))
	# Квадратный охват, чтобы карту не сплющивало по одной оси.
	var side: float = maxf(bounds.size.x, bounds.size.y) + OVERVIEW_MARGIN * 2.0
	var center: Vector2 = bounds.get_center()
	return Rect2(center - Vector2(side, side) * 0.5, Vector2(side, side))


## Тонкие ленты всей сети: по 3 строки на дорогу с грубым шагом.
## Высота — та же функция мира, поэтому ленты лежат на рельефе.
func _build_overview_roads(stage: Node3D, curves: Array[Curve3D], destination: Node3D) -> void:
	var vertices := PackedVector3Array()
	var indices := PackedInt32Array()
	for curve_index in range(curves.size()):
		var curve := curves[curve_index] as Curve3D
		if curve == null:
			continue
		var length: float = curve.get_baked_length()
		if length <= 1.0:
			continue
		var rows: int = maxi(2, int(length / OVERVIEW_ROAD_STEP) + 1)
		var base: int = vertices.size()
		for row in range(rows):
			var d: float = length * float(row) / float(rows - 1)
			var center: Vector3 = curve.sample_baked(d)
			var ahead: Vector3 = curve.sample_baked(minf(length, d + OVERVIEW_ROAD_STEP))
			var behind: Vector3 = curve.sample_baked(maxf(0.0, d - OVERVIEW_ROAD_STEP))
			var dir := Vector3(ahead.x - behind.x, 0.0, ahead.z - behind.z)
			if dir.length_squared() < 0.000001:
				dir = Vector3.FORWARD
			dir = dir.normalized()
			var side := Vector3(dir.z, 0.0, -dir.x)
			for lane in range(-1, 2):
				var lat: float = float(lane) * OVERVIEW_ROAD_HALF
				var px: float = center.x + side.x * lat
				var pz: float = center.z + side.z * lat
				var y: float = stage.height_at(px, pz) + OVERVIEW_ROAD_LIFT
				vertices.append(Vector3(px, y, pz))
			if row > 0:
				var i0: int = base + (row - 1) * 3
				for lane in range(2):
					indices.append(i0 + lane)
					indices.append(i0 + lane + 1)
					indices.append(i0 + lane + 3)
					indices.append(i0 + lane + 1)
					indices.append(i0 + lane + 4)
					indices.append(i0 + lane + 3)
		await stage.get_tree().process_frame
		if not is_instance_valid(destination) or not destination.is_inside_tree():
			return
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var visual := MeshInstance3D.new()
	visual.name = "OverviewRoads"
	visual.mesh = mesh
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.82, 0.72, 0.55)
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.no_depth_test = false
	visual.material_override = material
	visual.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	destination.add_child(visual)


func _alive(stage: Node3D, destination: Node3D) -> bool:
	return is_instance_valid(stage) and stage.is_inside_tree() and is_instance_valid(destination) and destination.is_inside_tree()


## Select every real road segment intersecting the area, including a segment
## whose two endpoints are outside. No concatenation across road boundaries.
static func road_spans(network: RefCounted, area: Rect2) -> Array[Vector3]:
	var spans: Array[Vector3] = []
	for curve_index in range(network.curve_count()):
		var limits: Vector2i = network.curve_ranges[curve_index]
		var offset: float = network.curve_start_distance(curve_index)
		var start := -1.0
		for i in range(limits.x, limits.y):
			var a: Vector3 = network.samples[i]
			var b: Vector3 = network.samples[i + 1]
			var box := Rect2(Vector2(minf(a.x, b.x), minf(a.z, b.z)), Vector2(absf(b.x - a.x), absf(b.z - a.z))).grow(0.01)
			if area.intersects(box):
				if start < 0.0:
					start = network.sample_dists[i] - offset
			elif start >= 0.0:
				spans.append(Vector3(curve_index, start, network.sample_dists[i] - offset))
				start = -1.0
		if start >= 0.0:
			spans.append(Vector3(curve_index, start, network.curve_length(curve_index)))
	return spans
