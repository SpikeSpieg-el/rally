# godot --headless --path . --script res://tests/north_arc_dressing_cache.gd
# Actual 16.6 km route, no rendering benchmark or generated prop meshes.
extends SceneTree

const Network = preload("res://scripts/road_network.gd")
const Spawn = preload("res://scripts/data/rally_spawn_layout.gd")

class CountingStage extends "res://scripts/rally_stage.gd":
	var sample_calls := 0
	func _ready() -> void:
		set_process(false)
	func _dressing_samples() -> Dictionary:
		sample_calls += 1
		return super._dressing_samples()
	func _power_pole_arm_height() -> float:
		return 12.0

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var stage := CountingStage.new()
	stage.track = load("res://data/tracks/stage_north_arc.tres").duplicate(true) as RallyTrackConfig
	stage.network = Network.build_sparse(stage.track.road_curve)
	stage.spawn_layout = Spawn.new()
	stage.spawn_layout.stage_dressing = true
	stage.spawn_layout.roadside_fans = true
	root.add_child(stage)
	stage._prepare_dressing_plan()
	var fans: Array = stage._dressing_fans.duplicate(true)
	var fog: PackedFloat32Array = stage._dressing_fog.duplicate()
	var ok: bool = stage.sample_calls == 1 and stage.network.total_length > 16000.0
	for id in range(ceili(stage.network.total_length / 128.0)):
		stage._prepare_dressing_plan()
	ok = ok and stage.sample_calls == 1 and stage._dressing_fans == fans and stage._dressing_fog == fog
	stage._clear_generated()
	ok = ok and not stage._dressing_plan_ready and not stage._dressing_corners_ready
	stage._prepare_dressing_plan()
	ok = ok and stage.sample_calls == 2 and stage._dressing_fans == fans and stage._dressing_fog == fog
	stage.free()
	print("North Arc dressing cache: ", "OK" if ok else "FAIL")
	quit(0 if ok else 1)
