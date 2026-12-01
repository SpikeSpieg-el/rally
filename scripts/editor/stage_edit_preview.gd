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


func build(stage: Node3D, curves: Array[Curve3D], focus: Vector3, fast: bool) -> void:
	var radius: float = FAST_RADIUS if fast else DETAIL_RADIUS
	var divisions: int = FAST_DIVISIONS if fast else DETAIL_DIVISIONS
	var area := Rect2(Vector2(focus.x - radius, focus.z - radius), Vector2.ONE * radius * 2.0)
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
	if not fast:
		stage._setup_river()
	if stage.terrain_mesh != null:
		stage.terrain_mesh.mesh = null
	if stage.terrain_collider != null:
		stage.terrain_collider.shape = null
	var job = TerrainJob.new(stage, Vector2i.ZERO, radius * 2.0, divisions)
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
