# godot --headless --path . --script res://tests/streaming_visual_budget.gd
# Real scheduler/clock, cheap geometry. Not a GPU/FPS benchmark.
extends SceneTree

const Network = preload("res://scripts/road_network.gd")
const Track = preload("res://scripts/data/rally_track_config.gd")
const Spawn = preload("res://scripts/data/rally_spawn_layout.gd")
const Scenery = preload("res://scripts/data/rally_scenery_config.gd")

class FastStreamer extends "res://scripts/world_streamer.gd":
	func _build_tile(key: Vector2i) -> void:
		var tile := Node3D.new()
		add_child(tile)
		tiles[key] = tile

class Race extends Node:
	func physics_focuses() -> Array[Vector3]:
		return [Vector3(0, 0, 2000), Vector3(0, 0, 2500), Vector3(0, 0, 3000), Vector3(0, 0, 3500), Vector3(0, 0, 4000)]

class FakeStage extends Node3D:
	var network
	var track = Track.new()
	var spawn = Spawn.new()
	var scenery = Scenery.new()
	var car = null
	var _stage_live := false
	var is_paused := false
	var decorated: Array[float] = []
	var forest_calls := 0
	func s_spawn():
		return spawn
	func s_scenery():
		return scenery
	func _make_ground_material() -> Material:
		return StandardMaterial3D.new()
	func _report_progress(_value: float, _status: String) -> void:
		pass
	func _build_road(_light: bool, _from: float, _to: float, _start: float, _end: float, _parent: Node3D) -> void:
		pass
	func _spawn_procedural_scenery(_light: bool, start: float, _end: float, _parent: Node3D) -> void:
		decorated.append(start)
	func _spawn_world_forest(tile: Node3D, _size: float, clock) -> void:
		forest_calls += 1
		# Deliberately set completion metadata late, to exercise in-flight guard.
		await clock.tick
		await clock.tick
		tile.set_meta("world_forest", true)

var failures := 0

func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: " + message)

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	for procedural in [false, true]:
		var stage := FakeStage.new()
		var curve := Curve3D.new()
		curve.add_point(Vector3.ZERO)
		curve.add_point(Vector3(0, 0, 5000))
		stage.network = Network.build_sparse(curve)
		stage.track.procedural = procedural
		stage.track.procedural_scenery = true
		stage.track.spawn_edge_posts = false
		stage.spawn.guardrails = false
		stage.scenery.world_forest = false
		var race := Race.new()
		race.name = "AiRace"
		root.add_child(stage)
		var streamer := FastStreamer.new()
		stage.add_child(streamer)
		await streamer.initialize(stage, Vector3(0, 0, 14))
		check(streamer.roads.has(4) and streamer.roads[4].has_meta("decorated"), "first 512 m decorated before loading ends, procedural=" + str(procedural))
		check(streamer._player_decor_priorities.has(5), "lookahead on authored and procedural routes")
		# Introduce five distant cars after priming, like the real stage setup.
		stage.add_child(race)
		streamer.roads[4].remove_meta("decorated")
		streamer._request(Vector3(0, 0, 14))
		# Build only geometry; this also exercises priorities assigned when a
		# NEW road completes, not only priorities for already-existing chunks.
		while true:
			var geometry := -1
			for i in range(streamer._pending.size()):
				if streamer._pending[i].kind in ["terrain", "road"]:
					geometry = i
					break
			if geometry < 0:
				break
			streamer._jobs_since_retire = 0
			await streamer._run_job(geometry)
		for focus: Vector3 in race.physics_focuses():
			var id := floori(focus.z / streamer.ROAD_LENGTH)
			check(streamer.roads.has(id), "remote AI road collision requested")
			check(not streamer._player_decor_priorities.has(id), "remote road outside visual corridor")
			var queued := false
			for job: Dictionary in streamer._pending:
				if job.kind == "decor" and job.key == id:
					queued = true
					check(job.priority >= streamer.BACKGROUND_DECOR_PRIORITY, "remote props have background priority")
			check(queued, "remote props/collisions are deferred, not removed")
		check(streamer._pending[0].kind == "decor" and streamer._pending[0].key == 4, "player's approaching props win over five AI corridors")
		# Resume a suspended forest once, do not retire its parent on teleport.
		streamer._clock.set_process(false)
		stage.scenery.world_forest = true
		var key := streamer._tile_key(Vector3(0, 0, 14))
		var tile: Node3D = streamer.tiles[key]
		streamer._pending = [{"kind": "forest", "key": key, "priority": 0.0}]
		streamer._jobs_since_retire = 0
		streamer._run_job()
		streamer._request(Vector3(0, 0, 14))
		for job: Dictionary in streamer._pending:
			check(not (job.kind == "forest" and job.key == key), "in-flight forest not re-enqueued")
		streamer._request(Vector3(10000, 0, 10000))
		check(streamer.tiles.has(key), "suspended forest parent pinned")
		streamer._clock.tick.emit()
		streamer._clock.tick.emit()
		check(tile.has_meta("world_forest") and stage.forest_calls == 1, "forest completes exactly once")
		streamer._request(Vector3(10000, 0, 10000))
		check(not streamer.tiles.has(key), "finished forest can retire normally")
		stage.free()
	print("Streaming visual budget: %d failures" % failures)
	quit(0 if failures == 0 else 1)
