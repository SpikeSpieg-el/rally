# godot --headless --path . --script res://tests/streaming_lanes.gd
# Exercise the real scheduler with deliberately delayed terrain/road jobs.
extends SceneTree

const Streamer = preload("res://scripts/world_streamer.gd")
const Network = preload("res://scripts/road_network.gd")
const Track = preload("res://scripts/data/rally_track_config.gd")
const Scenery = preload("res://scripts/data/rally_scenery_config.gd")

class DelayedStreamer extends "res://scripts/world_streamer.gd":
	func _build_tile(key: Vector2i) -> void:
		await _clock.tick
		await _clock.tick
		await _clock.tick
		var tile := Node3D.new()
		add_child(tile)
		tiles[key] = tile

class FakeStage extends Node3D:
	var network
	var track = Track.new()
	var scenery = Scenery.new()
	var car = null
	var _stage_live := false
	var clock
	func s_scenery():
		return scenery
	func _build_road(_light: bool, _a: float, _b: float, _start: float, _end: float, _parent: Node3D) -> void:
		await clock.tick
		await clock.tick

var failures := 0

func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: " + message)

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var stage := FakeStage.new()
	var curve := Curve3D.new()
	curve.add_point(Vector3.ZERO)
	curve.add_point(Vector3(0, 0, 2000))
	stage.network = Network.build_sparse(curve)
	stage.scenery.world_forest = false
	root.add_child(stage)
	var streamer := DelayedStreamer.new()
	stage.add_child(streamer)
	streamer.stage = stage
	streamer._priming = false
	streamer._clock = Streamer.StreamClock.new()
	root.add_child(streamer._clock)
	streamer._clock.set_process(false)
	stage.clock = streamer._clock
	for id in range(ceili(stage.network.total_length / streamer.ROAD_LENGTH)):
		streamer._road_centres[id] = stage.network.point_at((float(id) + 0.5) * streamer.ROAD_LENGTH)
	streamer._pending = [{"kind": "terrain", "key": Vector2i.ZERO, "priority": 0.0}, {"kind": "road", "key": 1, "priority": 1.0}]
	streamer._run_job(0)
	check(streamer._terrain_busy and not streamer._road_busy, "one terrain job started")
	check(streamer._job_can_start(streamer._pending[0]), "road can start while terrain waits")
	streamer._run_job(0)
	check(streamer._terrain_busy and streamer._road_busy, "two independent geometry lanes")
	check(not streamer._job_can_start({"kind": "terrain"}), "no second terrain worker")
	check(not streamer._job_can_start({"kind": "road"}), "no second road coroutine")
	check(streamer._job_can_start({"kind": "decor"}), "decoration has its own lane")
	streamer._clock.tick.emit()
	streamer._clock.tick.emit()
	check(streamer.roads.has(1) and not streamer._road_busy, "road finishes without waiting for terrain")
	check(streamer._terrain_busy, "terrain is still in flight")
	streamer._request(Vector3.ZERO)
	for job: Dictionary in streamer._pending:
		check(not (job.kind == "terrain" and job.key == Vector2i.ZERO), "replan does not duplicate the in-flight tile")
	streamer._clock.tick.emit()
	check(streamer.tiles.has(Vector2i.ZERO) and not streamer._busy, "terrain completes and releases its lane")
	stage.free()
	print("Streaming lanes: %d failures" % failures)
	quit(0 if failures == 0 else 1)
