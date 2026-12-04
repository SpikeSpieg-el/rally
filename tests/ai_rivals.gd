# godot --headless --path . --script res://tests/ai_rivals.gd
## Real-GDScript contracts. All simulations disable meshes, use isolated saves,
## and drive the exact production brain (not a Python copy of the algorithm).
extends SceneTree

const Profile = preload("res://scripts/ai/ai_rival_profile.gd")
const Memory = preload("res://scripts/ai/ai_rival_memory.gd")
const Manager = preload("res://scripts/ai/ai_race_manager.gd")
const Analysis = preload("res://scripts/track/route_analysis.gd")
const Track = preload("res://scripts/data/rally_track_config.gd")
const GameState = preload("res://scripts/game_state.gd")

var _failures := 0
var _serial := 0
var _paths: Array[String] = []
var _stages: Array[Node3D] = []


func _initialize() -> void:
	call_deferred("_run")


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures += 1
		printerr("FAIL: " + message)


func _path() -> String:
	_serial += 1
	var path := "user://ai_rivals_unit_%d.cfg" % _serial
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	_paths.append(path)
	return path


func _manager(count: int = 1, surface: String = "Гравий") -> AiRaceManager:
	var stage := Node3D.new()
	root.add_child(stage)
	_stages.append(stage)
	var player := Node3D.new()
	stage.add_child(player)
	var curve := Curve3D.new()
	curve.add_point(Vector3.ZERO)
	curve.add_point(Vector3(0, 0, 300))
	var track := Track.new()
	track.surface_name = surface
	var manager := Manager.new()
	manager.seed_override = 321
	manager.visuals_enabled = false
	manager.show_standings = false
	manager.rival_count = count
	manager.memory.save_path = _path()
	stage.add_child(manager)
	manager.setup(
		Analysis.sample_curve(curve, 2.0, 4000),
		"unit_track",
		player,
		track,
		14.0,
		300.0,
		Callable()
	)
	return manager


func _run() -> void:
	_test_roster()
	_test_learning()
	_test_braking_and_risk()
	_test_projection_and_lifecycle()
	_test_tactics()
	_test_framerate()
	_test_settings()
	_test_selective_imitation()
	_test_race_variation()
	_test_observation_quarantine()
	for stage in _stages:
		stage.free()
	for path in _paths:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
	print("AI rivals: %d failures" % _failures)
	quit(0 if _failures == 0 else 1)


func _test_roster() -> void:
	var profiles := Profile.default_roster()
	_check(profiles.size() == 10, "ten archetypes")
	var ids: Dictionary = {}
	for profile in profiles:
		_check(not ids.has(profile.id), "unique identity " + profile.id)
		ids[profile.id] = true
		_check(profile.vehicle_id in ["mitsubishi", "subaru", "golf"], "real vehicle id")
		_check(profile.learning_rate > 0.0, "all archetypes can learn")
	var manager := _manager(10)
	_check(manager.rivals.size() == 10, "all ten can spawn")
	for rival in manager.rivals:
		var idx := clampi(int(rival.s / rival.step), 0, rival.widths.size() - 1)
		_check(rival.s >= 0.0 and rival.s < 300.0, "grid remains inside route")
		_check(absf(rival.lateral) + 1.0 <= rival.widths[idx], "grid within road width")


func _test_learning() -> void:
	var memory := Memory.new()
	memory.save_path = _path()
	var profile := Profile.default_roster()[0]
	var original_pace := profile.pace
	var key := Memory.bucket("Гравий", 0.2)
	memory.learn(
		"track_A",
		profile,
		{key: {"seconds": 20.0, "distance": 200.0, "risk_seconds": 5.0}},
		30.0,
		{}
	)
	var cautious := memory.multiplier(profile.id, key)
	_check(cautious < 1.0, "mistakes REDUCE learned corner risk")
	_check(memory.multiplier(profile.id, "snow/corner") == 1.0, "unobserved surface unchanged")
	_check(memory.multiplier("other_driver", key) == 1.0, "drivers retain independent memories")
	_check(profile.pace == original_pace, "learning never mutates shared Resource")
	_check(memory.save() == OK, "save isolated memory")
	var reloaded := Memory.new()
	reloaded.save_path = memory.save_path
	_check(
		is_equal_approx(reloaded.multiplier(profile.id, key), cautious),
		"experience survives reload"
	)
	reloaded.learn(
		"track_B",
		profile,
		{key: {"seconds": 20.0, "distance": 200.0, "risk_seconds": 0.0}},
		25.0,
		{key: 1.05}
	)
	_check(reloaded.multiplier(profile.id, key) > cautious, "experience transfers to a NEW track")
	_check(
		int(reloaded.get_record("track_A", profile.id)["runs"]) == 1, "track stats stay separate"
	)
	for i in range(1000):
		reloaded.learn(
			"track_B",
			profile,
			{key: {"seconds": 20.0, "distance": 200.0, "risk_seconds": 20.0}},
			0.0,
			{}
		)
	_check(reloaded.multiplier(profile.id, key) >= 0.85, "risk floor bounded")
	reloaded.record_finish("track_B", profile.id, 40.0)
	_check(
		float(reloaded.get_record("track_B", profile.id)["best_time"]) == 25.0,
		"late result never worsens best"
	)
	reloaded.reset_all()
	_check(reloaded.multiplier(profile.id, key) == 1.0, "reset clears experience")
	# Bad numeric values must not feed NaN/huge speed into the brain.
	var corrupt := ConfigFile.new()
	corrupt.set_value("driver/" + profile.id, key, "not a number")
	corrupt.save(memory.save_path)
	var fresh := Memory.new()
	fresh.save_path = memory.save_path
	_check(fresh.multiplier(profile.id, key) == 1.0, "malformed value falls back safely")


func _test_braking_and_risk() -> void:
	var manager := _manager()
	var profile := Profile.new()
	profile.pace = 1.0
	profile.corner_skill = 1.0
	profile.consistency = 0.0
	for i in range(manager.safe_speed.size()):
		manager.safe_speed[i] = 8.0 if float(i) * 2.0 >= 100.0 else 55.0
	var target := manager.make_target(profile)
	_check(target[40] < target[0], "brake BEFORE the corner")
	for i in range(target.size() - 1):
		_check(
			(
				target[i] * target[i]
				<= target[i + 1] * target[i + 1] + 2.0 * profile.brake * 0.7 * 2.0 + 0.02
			),
			"braking envelope respects stopping distance"
		)
	profile.pace = 0.8
	var slower := manager.make_target(profile)
	_check(absf(slower[70] - 8.0 * 0.8) < 0.001, "pace applied exactly ONCE")
	var rival := manager.rivals[0]
	rival.s = 110.0
	rival.speed = 50.0
	rival.safe_speed = manager.safe_speed
	rival.turns[55] = 0.2
	rival.update(0.1, {"finish_s": 300.0, "race_time": 1.0, "traffic": []})
	_check(rival.state == "Исправляет ошибку", "overspeed triggers recovery")
	_check(rival.speed < 50.0, "mistake costs actual speed")


func _test_projection_and_lifecycle() -> void:
	var manager := _manager()
	var near := manager.project_player(Vector3(1.0, 0, 14.25), 14.0)
	_check(absf(float(near["distance"]) - 14.25) < 0.01, "continuous, sub-sample progress")
	var rival := manager.rivals[0]
	var start_s := rival.s
	manager.tick(1.0, 0.0, false)
	_check(rival.s == start_s, "no launch during loading/idle")
	manager.tick(0.1, 0.1, true)
	_check(rival.s > start_s, "starts from authoritative race clock")
	manager.restart()
	_check(
		rival.speed == 0.0 and rival.s == start_s and rival.telemetry.is_empty(),
		"in-place restart resets ALL race state"
	)
	# Enough observed distance/time to train once on a completed player race.
	for i in range(50):
		manager.tick(0.1, float(i + 1) * 0.1, true)
	manager.finish_player(5.0)
	var runs := int(manager.memory.get_record("unit_track", rival.profile.id)["runs"])
	manager.finish_player(5.0)
	_check(
		int(manager.memory.get_record("unit_track", rival.profile.id)["runs"]) == runs,
		"no double training on finish"
	)
	_check(runs == 1, "visited experience saved even if rival has not finished")
	for i in range(1000):
		manager.tick(0.1, 5.0, false)
		if rival.finished:
			break
	_check(rival.finished, "rivals continue to actual finish after player")
	_check(
		int(manager.memory.get_record("unit_track", rival.profile.id)["runs"]) == 1,
		"late finish does not train twice"
	)
	_check(
		float(manager.memory.get_record("unit_track", rival.profile.id)["best_time"]) > 0.0,
		"late finish result persisted"
	)
	var standings := manager.compute_standings()
	_check(bool(standings[0]["is_player"]), "finish times, not distance ties, rank finishers")


func _test_tactics() -> void:
	var manager := _manager()
	var rival := manager.rivals[0]
	rival.profile = Profile.new()
	rival.profile.aggression = 0.9
	rival.s = 30.0
	rival.speed = 15.0
	rival.lateral = 0.0
	var leader := {"id": "leader", "s": 39.0, "lateral": 0.0, "speed": 10.0}
	rival.update(0.1, {"finish_s": 300.0, "race_time": 1.0, "traffic": [leader]})
	_check(rival.state == "Обгоняет" and absf(rival.lateral) > 0.0, "free lane: initiates pass")
	rival.lateral = 0.0
	for i in range(rival.widths.size()):
		rival.widths[i] = 2.0
	rival.update(0.1, {"finish_s": 300.0, "race_time": 1.1, "traffic": [leader]})
	_check(rival.state == "Ждёт проход", "narrow road: follows instead of passing")

	# A car behind is not blocking NOW, but will occupy the passing lane.
	rival.s = 40.0
	rival.speed = 15.0
	var future_traffic := [
		{"id": "fast_left", "s": 20.0, "lateral": -3.0, "speed": 30.0},
		{"id": "fast_right", "s": 20.0, "lateral": 3.0, "speed": 30.0},
	]
	_check(
		is_inf(rival._passing_lane(future_traffic, 3.0, 0.0)),
		"predictive planning rejects lanes occupied by closing rear traffic"
	)


func _drive_to_finish(dt: float) -> float:
	var manager := _manager()
	var rival := manager.rivals[0]
	rival.profile.consistency = 0.0
	var elapsed := 0.0
	while not rival.finished and elapsed < 90.0:
		elapsed += dt
		rival.update(dt, {"finish_s": 300.0, "race_time": elapsed, "traffic": []})
	return rival.finish_time


func _test_framerate() -> void:
	var fine := _drive_to_finish(1.0 / 120.0)
	var coarse := _drive_to_finish(1.0 / 30.0)
	_check(fine > 0.0 and coarse > 0.0, "both frame rates reach finish")
	_check(absf(fine - coarse) < 0.12, "race times stable between 30 and 120 FPS")


func _test_settings() -> void:
	var game := GameState.new()
	game.conditions_path = _path()
	game.set_ai_race_enabled(false)
	game.set_ai_rival_count(100)
	var cfg := ConfigFile.new()
	_check(cfg.load(game.conditions_path) == OK, "settings file written")
	_check(not bool(cfg.get_value("ai", "enabled", true)), "toggle actually persists")
	_check(int(cfg.get_value("ai", "count", 0)) == 10, "count clamped and persisted")
	game.free()


func _test_selective_imitation() -> void:
	var memory := Memory.new()
	memory.save_path = _path()
	var key := "gravel/corner"
	var demos := {
		key:
		{
			"seconds": 20.0,
			"pace": 1.06,
			"braking": -0.8,
			"throttle": 0.8,
			"line": 0.7,
			"headway": 0.5,
			"traffic_seconds": 8.0
		}
	}
	var signatures: Dictionary = {}
	for profile in Profile.default_roster():
		memory.learn_player(profile, demos, 91)
		var learned := memory.policy(profile.id, key)
		_check(float(learned["braking"]) < 0.0, "earlier player braking is learned")
		_check(float(learned["throttle"]) > 0.0, "player exit throttle is learned")
		_check(float(learned["line"]) > 0.0, "player apex line is learned")
		_check(float(learned["headway"]) > 0.0, "observed following distance is learned")
		signatures[str(learned)] = true
	_check(signatures.size() == 10, "same player: TEN distinct learning responses")
	var specialist := Profile.new()
	specialist.id = "line_only_test"
	specialist.imitation_weights = PackedFloat32Array([0, 0, 0, 1, 0])
	memory.learn_player(specialist, demos, 91)
	var learned := memory.policy(specialist.id, key)
	_check(float(learned["line"]) > 0.0, "selective attention learns chosen skill")
	_check(float(learned["throttle"]) == 0.0, "ignored skill not copied")
	_check(memory.multiplier(specialist.id, key) == 1.0, "line learning is NOT a speed boost")
	_check(
		float(memory.policy(specialist.id, "snow/corner")["line"]) == 0.0,
		"unknown context is not invented"
	)
	var before := float(learned["line"])
	memory.learn_player(specialist, {key: {"seconds": 0.5, "line": -1.0}}, 1)
	_check(
		float(memory.policy(specialist.id, key)["line"]) == before,
		"short/noisy demonstration ignored"
	)
	memory.save()
	var loaded := Memory.new()
	loaded.save_path = memory.save_path
	_check(
		is_equal_approx(float(loaded.policy(specialist.id, key)["line"]), before),
		"multidimensional policy survives restart"
	)
	var profile := Profile.default_roster()[1]
	memory.learn_player(profile, demos, 22)
	var aggressive_before := float(memory.policy(profile.id, key)["braking"])
	memory.learn(
		"risk_track",
		profile,
		{key: {"seconds": 10.0, "distance": 100.0, "risk_seconds": 5.0}},
		0.0,
		{}
	)
	_check(
		float(memory.policy(profile.id, key)["braking"]) < aggressive_before,
		"own failed experiment overrides imitation with earlier braking"
	)


func _test_race_variation() -> void:
	var first := Memory.new()
	first.save_path = _path()
	var second := Memory.new()
	second.save_path = _path()
	var profile := Profile.default_roster()[0]
	var demos := {"asphalt/corner": {"seconds": 20.0, "line": 0.8}}
	first.learn_player(profile, demos, 10)
	second.learn_player(profile, demos, 20)
	_check(
		first.policy(profile.id, "asphalt/corner") != second.policy(profile.id, "asphalt/corner"),
		"different race seeds give different attention to same evidence"
	)
	var manager := _manager()
	manager.seed_override = 10
	manager.restart()
	var seed_a := manager.race_seed
	manager.restart()
	_check(manager.race_seed == seed_a, "explicit replay seed reproducible")
	manager.seed_override = -1
	manager.restart()
	seed_a = manager.race_seed
	manager.restart()
	_check(manager.race_seed != seed_a, "production restart gets fresh race decisions")
	# Learned controls must affect the production brain, not only a save file.
	var rival := manager.rivals[0]
	rival.profile.consistency = 0.0
	rival.profile.exploration = 0.0
	rival.reset(40.0, 0.0, 10)
	rival.policies = {rival.buckets[20]: {"line": 1.0, "throttle": -1.0}}
	rival.turns[20] = 0.2
	rival.update(0.1, {"race_time": 0.1, "finish_s": 300.0, "traffic": []})
	_check(rival.lateral > 0.0, "learned apex policy reaches steering")
	_check(
		absf(rival.speed - rival.profile.accel * 0.75 * 0.1) < 0.001,
		"learned throttle policy reaches acceleration"
	)


func _test_observation_quarantine() -> void:
	var manager := _manager()
	for i in range(8):
		manager._collect_demonstration(0.1, {"gap": 0.0}, 4.0)
	_check(manager.demonstration_summary().is_empty(), "recent entries not immediately trusted")
	manager._collect_demonstration(0.1, {"gap": 30.0}, 4.0)
	_check(manager._demo_pending.is_empty(), "offroad discards preceding unproven entry")
	for i in range(45):
		manager._collect_demonstration(0.1, {"gap": 0.0}, 4.0)
	_check(
		not manager.demonstration_summary().is_empty(), "sustained clean driving produces evidence"
	)
	manager._collect_demonstration(0.1, {"gap": 0.0}, 200.0)
	_check(manager._demo_pending.is_empty(), "teleport not imitated")
	manager.restart()
	_check(
		manager.demonstration_summary().is_empty() and manager._demo_pending.is_empty(),
		"restart discards partial observations, no stale learning"
	)
