# godot --headless --path . --script res://tests/openworld_landscape.gd
# Runtime regression: disconnected curves must never create imaginary roads.
extends SceneTree

const Network = preload("res://scripts/road_network.gd")
const Stage = preload("res://scripts/rally_stage.gd")
const Patch = preload("res://scripts/data/rally_terrain_patch.gd")
const Country = preload("res://scripts/track/countryside_terrain.gd")
const Studio = preload("res://addons/rally_track_studio/studio.gd")
const Track = preload("res://scripts/data/rally_track_config.gd")
const Spawn = preload("res://scripts/data/rally_spawn_layout.gd")


func _initialize() -> void:
	var first := Curve3D.new()
	first.add_point(Vector3(0.0, 0.0, 0.0))
	first.add_point(Vector3(13.0, 1.0, 0.0))
	var second := Curve3D.new()
	second.add_point(Vector3(1000.0, 20.0, 1000.0))
	second.add_point(Vector3(1021.0, 21.0, 1000.0))
	var third := Curve3D.new()
	third.add_point(Vector3(-1000.0, -10.0, 500.0))
	third.add_point(Vector3(-977.0, -9.0, 500.0))
	var net = Network.build_sparse_multi([first, second, third])
	var reader = net.sparse_reader()
	for index in net._sparse_ends:
		var end: int = net._sparse_ends[index]
		assert(net._same_curve(int(index), end), "coarse chord crossed a road boundary")
	for z in range(-32, 1050, 19):
		for x in range(-1040, 1070, 23):
			var point := Vector2(x, z)
			var expected := INF
			for i in range(net.samples.size() - 1):
				if net.boundary_segments.has(i):
					continue
				var a := Vector2(net.samples[i].x, net.samples[i].z)
				var b := Vector2(net.samples[i + 1].x, net.samples[i + 1].z)
				expected = minf(expected, point.distance_to(Geometry2D.get_closest_point_to_segment(point, a, b)))
			assert(absf(net.distance_to_road(x, z) - expected) < 0.05, "phantom segment in sparse refinement")
			assert(absf(reader.distance_to_road(x, z) - expected) < 0.05, "worker reader differs")
	# Tail segments shorter than the sparse stride remain searchable.
	assert(net.distance_to_road(13.0, 0.0) < 0.01)
	assert(net.distance_to_road(1021.0, 1000.0) < 0.01)
	assert(net.distance_to_road(500.0, 500.0) > 650.0)
	var patch := Patch.new()
	patch.center = Vector3(100.0, 7.0, -100.0)
	patch.radius = Vector2(40.0, 60.0)
	patch.height_offset = 2.0
	assert(is_equal_approx(patch.apply_height(100.0, -100.0, 3.0), 5.0))
	assert(is_equal_approx(patch.apply_height(200.0, -100.0, 3.0), 3.0))
	patch.flatten = true
	assert(is_equal_approx(patch.apply_height(100.0, -100.0, 3.0), 7.0))
	patch.water = true
	patch.height_offset = -3.0
	assert(is_equal_approx(patch.apply_height(100.0, -100.0, 10.0), 4.0))
	for x in range(-2200, 2200, 31):
		assert(absf(Country.height_at(x + 1.0, 200.0) - Country.height_at(x, 200.0)) < 0.1)
	# Across the full paved width of a crossing, both ribbon meshes must resolve
	# to the same height. Partial mixing from the other road's centreline left
	# a step at its shoulder on raised/uneven junctions.
	var horizontal := Curve3D.new()
	horizontal.add_point(Vector3(-40.0, 0.0, 0.0))
	horizontal.add_point(Vector3(40.0, 0.0, 0.0))
	var vertical := Curve3D.new()
	vertical.add_point(Vector3(0.0, 1.0, -40.0))
	vertical.add_point(Vector3(0.0, 1.0, 40.0))
	var crossing_stage = Stage.new()
	crossing_stage.track = Track.new()
	crossing_stage.track.road_half_width = 4.0
	crossing_stage.track.road_shoulder = 1.0
	crossing_stage.network = Network.build_sparse_multi([horizontal, vertical])
	for offset in [0.0, 2.0, 4.0, 5.0]:
		var lateral: float = float(offset)
		var first_height: float = crossing_stage._blend_lane_junction(lateral, 0.0, 0, 0.0)
		var second_height: float = crossing_stage._blend_lane_junction(lateral, 0.0, 1, 1.0)
		assert(absf(first_height - second_height) < 0.001,
			"crossing ribbons disagree inside the road corridor at %.1f m" % lateral)
	crossing_stage.free()
	var studio = Studio.new()
	studio.track = Track.new()
	studio.track.free_roam = true
	studio.spawn = Spawn.new()
	studio.route_ready = true
	assert(studio.zone_markers().is_empty(), "free world must not draw a finish")
	print("Open-world sparse roads, worker reader, terrain patches and no-finish markers: OK")
	quit()
