# godot --headless --path . --script res://tests/editor_preview.gd
# No race scene is needed: build the real editor preview against a small host.
extends SceneTree

const Preview = preload("res://scripts/editor/stage_edit_preview.gd")
const StudioView = preload("res://addons/rally_track_studio/studio_view.gd")
const Studio = preload("res://addons/rally_track_studio/studio.gd")
const Track = preload("res://scripts/data/rally_track_config.gd")
const Settings = preload("res://scripts/data/rally_track_studio_settings.gd")

class PreviewHost extends Node3D:
	var generated := Node3D.new()
	var track = Track.new()
	var network: RefCounted
	var terrain_rect := Rect2()
	var terrain_mesh: MeshInstance3D
	var terrain_collider: CollisionShape3D
	var river_network: RefCounted
	var start_pos := Vector3.ZERO
	var finish_pos := Vector3.ZERO
	var _ground_grid := PackedFloat32Array()
	var _ground_origin := Vector2.ZERO
	var _ground_cell := 1.0
	var _ground_cols := 0
	var _ground_rows := 0
	var _hills_cache := PackedFloat32Array()
	var road_calls: Array[Vector3] = []
	var water_calls := 0

	func _ready() -> void:
		add_child(generated)

	func _clear_generated() -> void:
		for child in generated.get_children():
			generated.remove_child(child)
			child.free()
		road_calls.clear()

	func _setup_noise() -> void:
		pass

	func _setup_bridges() -> void:
		pass

	func _setup_river() -> void:
		pass

	func _height_with_sample(x: float, z: float, _distance: float, _along: float) -> float:
		return x * 0.01 + z * 0.005

	func _road_ditch(_distance: float) -> float:
		return 0.0

	func _make_ground_material() -> Material:
		return StandardMaterial3D.new()

	func _build_road_ribbon(index: int, begin: float, end: float, _light: bool, _from: float, _to: float, _parent: Node3D, _streamed: bool, _clock: Node, visual_only: bool) -> void:
		assert(visual_only, "editor must not build road physics")
		road_calls.append(Vector3(index, begin, end))

	func _build_river(clip: Rect2) -> void:
		assert(clip.has_area())
		water_calls += 1

	func _build_lakes(clip: Rect2) -> void:
		assert(clip.has_area())
		water_calls += 1

	func _spawn_bridges(clip: Rect2) -> void:
		assert(clip.has_area())
		water_calls += 1


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	# This preload/new catches semantic compile errors in the entire studio,
	# not just grammar accepted by gdparse (the original distance := error).
	assert(StudioView.new() != null)
	var host := PreviewHost.new()
	root.add_child(host)
	var near := Curve3D.new()
	near.add_point(Vector3.ZERO)
	near.add_point(Vector3(100.0, 1.0, 0.0))
	var far := Curve3D.new()
	far.add_point(Vector3(1000.0, 10.0, 0.0))
	far.add_point(Vector3(1200.0, 12.0, 0.0))
	var curves: Array[Curve3D] = [near, far]
	var started: int = Engine.get_process_frames()
	var preview := Preview.new()
	await preview.build(host, curves, Vector3(1100.0, 0.0, 0.0), true)
	assert(Engine.get_process_frames() > started, "build must yield to the editor")
	assert(host.network.curve_count() == 2, "retain whole network metadata")
	assert(host._ground_grid.size() == 41 * 41, "fast preview has a fixed small budget")
	assert(host.terrain_rect.size == Vector2(320.0, 320.0))
	assert(host.terrain_rect.has_point(Vector2(1100.0, 0.0)))
	assert(host.road_calls.size() == 1 and int(host.road_calls[0].x) == 1, "preview must follow selected branch, not spawn")
	assert(host.water_calls == 0, "fast mode must skip water")
	assert(host.find_children("*", "CollisionShape3D").is_empty())
	await preview.build(host, curves, Vector3.ZERO, false)
	assert(host._ground_grid.size() == 97 * 97)
	assert(host.road_calls.size() == 1 and int(host.road_calls[0].x) == 0)
	assert(host.water_calls == 3)
	# Width/color drawing must only read a cached offset, even when called for
	# every visible sample. Resource rebinding/analysis refreshes that cache.
	var studio = Studio.new()
	studio.settings = Settings.new()
	studio.track = Track.new()
	studio.track.road_curve = near
	studio.track.extra_road_curves.append(far)
	studio.selected_road_index = 1
	studio._update_road_offset()
	assert(absf(studio.road_distance_offset() - near.get_baked_length()) < 0.01)
	for i in range(1000):
		assert(studio.half_width_at(float(i)) > 0.0)
	host.free()
	print("Editor preview: studio compiles; bounded geometry, selected branch, yielding and cached offsets OK")
	quit()
