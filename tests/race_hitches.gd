# godot --headless --path . --script res://tests/race_hitches.gd
# Detection policy + a deliberately slow dressing fixture. No Win32 repro.
extends SceneTree

const Monitor = preload("res://scripts/debug/race_hitch_monitor.gd")
const Streamer = preload("res://scripts/world_streamer.gd")
const Network = preload("res://scripts/road_network.gd")
const Track = preload("res://scripts/data/rally_track_config.gd")
const Spawn = preload("res://scripts/data/rally_spawn_layout.gd")

class SlowDressing extends "res://scripts/rally_stage.gd":
	var placements := 0
	func _ready() -> void:
		set_process(false)
	func _prepare_dressing_plan() -> void:
		pass
	func _get_dressing_corners() -> Array:
		return []
	func _dressing_frame(distance: float, offset: float, _side: float) -> Array:
		return [Vector3(distance, 0, offset), Vector3.BACK, Vector3.RIGHT]
	func _place_prop(container: Node3D, _id: String, pos: Vector3, yaw: float, _visual: bool = false) -> Node3D:
		# Test-only CPU load, at least one budget per placement. The game code
		# never spins or sleeps to enforce its budget.
		var until: int = Time.get_ticks_usec() + 2000
		while Time.get_ticks_usec() < until:
			pass
		placements += 1
		var prop := Node3D.new()
		prop.position = pos
		prop.rotation.y = yaw
		container.add_child(prop)
		return prop

var failures := 0

func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: " + message)

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var monitor := Monitor.new()
	check(monitor.sample(0, true) == 0, "initial sample ignored")
	check(monitor.sample(16000, true) == 0, "ordinary frame ignored")
	check(monitor.sample(316000, true) == 300000, "real-time hitch detected")
	check(monitor.sample(616000, true) == 0, "repeated hitch rate-limited")
	check(monitor.sample(5616000, true) == 5000000, "later hitch can report")
	check(monitor.sample(6000000, false) == 0, "pause/loading/unfocus resets baseline")
	check(monitor.sample(20000000, true) == 0, "resume is not a loading hitch")
	check(monitor.sample(20016000, true) == 0, "normal frame after resume ignored")
	var stage := SlowDressing.new()
	stage.track = Track.new()
	stage.spawn_layout = Spawn.new()
	var curve := Curve3D.new()
	curve.add_point(Vector3.ZERO)
	curve.add_point(Vector3(0, 0, 2000))
	stage.network = Network.build_sparse(curve)
	root.add_child(stage)
	stage.generated = Node3D.new()
	stage.add_child(stage.generated)
	var chunk := Node3D.new()
	stage.generated.add_child(chunk)
	for i in range(12):
		stage._dressing_fans.append({"distance": float(20 + i), "side": 1.0})
	var clock := Streamer.StreamClock.new()
	root.add_child(clock)
	var before := Engine.get_process_frames()
	await stage._spawn_stage_dressing(0.0, 128.0, chunk, clock)
	check(stage.placements == 12, "all deterministic props still generated")
	check(Engine.get_process_frames() > before, "heavy streamed dressing yielded to frames")
	stage.placements = 0
	before = Engine.get_process_frames()
	await stage._spawn_stage_dressing(0.0, 128.0, chunk)
	check(stage.placements == 12 and Engine.get_process_frames() == before, "non-streaming caller remains immediate")
	clock.free()
	stage.free()
	print("Race hitches: %d failures" % failures)
	quit(0 if failures == 0 else 1)
