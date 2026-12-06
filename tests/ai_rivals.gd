# godot --headless --path . --script res://tests/ai_rivals.gd
## Policy contracts plus an actual physics scene: isolated saves, real RallyCar.
## Direct pose changes below are test fixtures only, never a production executor.
extends SceneTree

const PlayerTactics = preload("res://scripts/ai/ai_player_tactics.gd")
const Profile = preload("res://scripts/ai/ai_rival_profile.gd")
const Memory = preload("res://scripts/ai/ai_rival_memory.gd")
const Manager = preload("res://scripts/ai/ai_race_manager.gd")
const Analysis = preload("res://scripts/track/route_analysis.gd")
const Track = preload("res://scripts/data/rally_track_config.gd")
const GameState = preload("res://scripts/game_state.gd")


class GroundProbe:
	extends Node
	var queries := 0
	var ready_value := true

	func is_area_ready(_point: Vector3, _margin: float) -> bool:
		queries += 1
		return ready_value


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
	var camera := Camera3D.new()
	camera.name = "TestCamera"
	stage.add_child(camera)
	camera.make_current()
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
	_test_settings()
	_test_selective_imitation()
	_test_race_variation()
	_test_observation_quarantine()
	_test_opponent_observation()
	_test_exploit_feedback()
	_test_tactical_persistence()
	_test_online_counter_adaptation()
	_test_tactical_race_lifecycle()
	_test_tactical_safety()
	_test_performance_contracts()
	for stage in _stages:
		stage.free()
	_stages.clear()
	await _test_physical_executor()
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
		var car := rival.driver.car
		_check(
			car is RallyCar and car.wheel_array.size() == 4,
			"all profiles use real four-wheel physics"
		)
		_check(
			car.external_control and not car.cinematic_mode, "AI does not suppress physical damage"
		)
		_check(car.automatic_transmission, "AI gearbox is independent of player preferences")
		_check(is_equal_approx(car.mass, car.vehicle_mass), "no hidden mass bonus")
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
	_check(rival.speed == 50.0, "brain cannot write measured body speed")
	_check(rival.driver.desired_speed < 50.0, "overspeed requests braking, not a speed override")


func _test_projection_and_lifecycle() -> void:
	var manager := _manager()
	var near := manager.project_player(Vector3(1.0, 0, 14.25), 14.0)
	_check(absf(float(near["distance"]) - 14.25) < 0.01, "continuous, sub-sample progress")
	var rival := manager.rivals[0]
	var start_s := rival.s
	manager.tick(1.0, 0.0, false)
	_check(rival.s == start_s, "no launch during loading/idle")
	manager.tick(0.1, 0.1, true)
	_check(
		rival.driver.active and rival.s == start_s,
		"clock enables physical driver, not rail advance"
	)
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
	manager.tick(0.1, 5.0, false)
	_check(rival.driver.active and not rival.finished, "real physical race continues after player")
	rival.driver.car.global_position = Vector3(0.0, 0.5, 300.0)
	manager.tick(0.1, 5.0, false)
	manager.tick(0.1, 5.0, false)
	_check(not rival.finished, "teleport to the finish cannot earn a result, even on the next tick")
	# Unit fixture: place the body one metre before the finish, then across it.
	rival.driver.car.global_position = Vector3(0.0, 0.5, 299.0)
	manager.tick(0.1, 5.0, false)
	rival.driver.car.global_position.z = 300.0
	manager.tick(0.1, 5.0, false)
	_check(rival.finished, "actual body projection, not elapsed time, determines finish")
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
	_check(
		rival.state == "Обгоняет" and absf(rival.line_command) > 0.0, "free lane: initiates pass"
	)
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


func _test_physical_executor() -> void:
	var manager := _manager()
	var stage := manager.get_parent() as Node3D
	var ground := StaticBody3D.new()
	ground.add_to_group("Dirt")
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(200.0, 1.0, 600.0)
	shape.shape = box
	shape.position = Vector3(0.0, -0.5, 200.0)
	ground.add_child(shape)
	stage.add_child(ground)
	var wall := StaticBody3D.new()
	var wall_shape := CollisionShape3D.new()
	var wall_box := BoxShape3D.new()
	wall_box.size = Vector3(100.0, 5.0, 1.0)
	wall_shape.shape = wall_box
	wall.add_child(wall_shape)
	wall.position = Vector3(0.0, 2.0, 30.0)
	stage.add_child(wall)
	var rival := manager.rivals[0]
	var car := rival.driver.car
	_check(
		car is RallyCar and car.external_control and not car.cinematic_mode,
		"rival is a real RallyCar, not cinematic/ghost physics"
	)
	_check(
		car.collision_layer != 0 and car.collision_mask != 0,
		"rival has real contact with cars and the world"
	)
	_check(stage.get_node("TestCamera").is_current(), "rivals never take the player camera")
	car.contact_monitor = true
	car.max_contacts_reported = maxi(car.max_contacts_reported, 8)
	car.global_position.y += 1.5
	var original := car.global_position
	Input.action_press("throttle")
	Input.action_press("steer_left")
	for i in range(6):
		manager.tick(1.0 / 60.0, 0.0, false)
		await physics_frame
	Input.action_release("throttle")
	Input.action_release("steer_left")
	_check(
		car.throttle_input == 0.0 and car.steer_input == 0.0,
		"player inputs never leak into the rival"
	)
	_check(car.global_position.distance_to(original) < 0.01, "grid stays parked before start")
	var maximum_s := rival.s
	var touched_wall := false
	for i in range(600):
		manager.tick(1.0 / 60.0, float(i + 1) / 60.0, true)
		await physics_frame
		maximum_s = maxf(maximum_s, rival.s)
		touched_wall = touched_wall or wall in car.get_colliding_bodies()
	_check(maximum_s > original.z + 2.0, "engine torque physically drives the car")
	_check(
		car.global_position.y < original.y - 0.5 and car.global_position.y > -1.0,
		"gravity and wheel suspension keep the car on the ground"
	)
	_check(touched_wall, "wall test actually reaches a physical body contact")
	_check(maximum_s < 31.0, "solid wall stops the body instead of rail motion through it")
	var parked := car.global_position
	paused = true
	for i in range(3):
		await process_frame
	paused = false
	_check(car.global_position.distance_to(parked) < 0.01, "pause stops rival body simulation")
	manager.restart()
	_check(
		rival.driver.car == car and car.freeze and car.linear_velocity == Vector3.ZERO,
		"restart reuses and resets the actual rigid body"
	)
	_stages.erase(stage)
	stage.free()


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
	_check(rival.line_command > 0.0, "learned apex policy reaches steering target")
	_check(
		is_equal_approx(
			rival.driver.throttle_scale, clampf(rival.profile.accel / 10.0 * 0.75, 0.3, 1.0)
		),
		"learned throttle policy reaches physical pedal limit"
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


func _tactical_player(along: float = 30.0) -> Dictionary:
	return {
		"valid": true,
		"finished": false,
		"context": "gravel/sweep/entry",
		"s": along,
		"lateral": -2.0,
		"lateral_speed": 0.0,
		"speed": 10.0,
		"limit": 3.0,
		"turn": 0.1,
		"safe_speed": 20.0
	}


func _tactical_own(player_s: float = 30.0) -> Dictionary:
	return {
		"s": player_s - 15.0,
		"lateral": 0.0,
		"limit": 3.0,
		"turn": 0.1,
		"desired": 18.0,
		"recovery": 0.0
	}


func _trained_tactician() -> AiPlayerTactics:
	var agent := PlayerTactics.new()
	var profile := Profile.new()
	profile.aggression = 0.8
	profile.caution = 0.2
	profile.exploration = 0.0
	agent.reset(profile, {}, 20)
	for i in range(100):
		var player := _tactical_player(30.0 + float(i))
		agent.tick(0.1, _tactical_own(float(player["s"])), player)
	agent._decision_clock = 0.0
	agent.tick(0.1, _tactical_own(130.0), _tactical_player(130.0))
	return agent


func _test_opponent_observation() -> void:
	var agent := PlayerTactics.new()
	var profile := Profile.new()
	agent.reset(profile, {}, 20)
	var player := _tactical_player()
	var own := _tactical_own()
	for i in range(20):
		player["valid"] = false
		agent.tick(0.1, own, player)
	_check(agent.records.is_empty(), "invalid/offroad observations not learned")
	player["valid"] = true
	player["s"] = 200.0
	for i in range(20):
		agent.tick(0.1, own, player)
	_check(agent.records.is_empty(), "distant player not observed telepathically")
	player["s"] = 30.0
	agent.tick(0.1, own, player)
	_check(agent.proposal().is_empty(), "one glimpse not enough to infer a weakness")
	var trained := _trained_tactician()
	var records := trained.records
	_check(records.has("gravel/sweep/entry"), "nearby behaviour learned online before finish")
	_check(float(records["gravel/sweep/entry"]["line"]) < -0.5, "repeated outside habit detected")
	_check(
		trained.proposal().get("action", "") == "inside",
		"selects the side player keeps leaving open"
	)
	_check(
		trained.observations > 0 and trained.attempts == 0, "proposal is NOT an attempted overtake"
	)
	# Mirrored road: normalized inside/outside memory transfers, physical lane flips.
	trained.lose_sight()
	player = _tactical_player()
	player["turn"] = -0.1
	player["lateral"] = 2.0
	trained._decision_clock = 0.0
	trained.tick(0.2, own, player)
	_check(
		float(trained.proposal().get("lane_sign", 0.0)) < 0.0,
		"mirrored corner uses mirrored open lane"
	)
	own["limit"] = 1.5
	trained._decision_clock = 0.0
	trained.tick(0.2, own, player)
	_check(trained.proposal().is_empty(), "no tactical attack on too narrow a road")


func _test_exploit_feedback() -> void:
	var agent := _trained_tactician()
	var plan := agent.proposal()
	agent.accept(plan)
	agent.accept(plan)
	_check(agent.attempts == 1, "committed attempt counted once")
	for i in range(12):
		var player := _tactical_player(130.0 + float(i))
		var own := _tactical_own(float(player["s"]))
		own["s"] = float(player["s"]) + 8.0
		own["lateral"] = 3.0
		agent.tick(0.1, own, player)
	_check(agent.successes == 1, "sustained separated pass yields positive feedback")
	_check(
		float(agent.records["gravel/sweep/entry"]["inside_wins"]) > 0.0,
		"only the attempted action receives success evidence"
	)
	var failed := _trained_tactician()
	failed.accept(failed.proposal())
	for i in range(90):
		var player := _tactical_player(130.0 + float(i))
		failed.tick(0.1, _tactical_own(float(player["s"])), player)
	_check(
		failed.failures == 1 and failed.successes == 0,
		"unsuccessful eight-second attempt is penalized"
	)
	_check(
		float(failed.records["gravel/sweep/entry"]["inside_losses"]) > 0.0,
		"failed tactic devalued online"
	)
	var outcomes := PlayerTactics.empty_record()
	outcomes["seconds"] = 30.0
	outcomes["inside_losses"] = 20.0
	outcomes["outside_wins"] = 5.0
	var informed := PlayerTactics.new()
	var neutral := Profile.new()
	neutral.exploration = 0.0
	informed.reset(neutral, {"gravel/sweep/entry": outcomes}, 20)
	informed.tick(0.1, _tactical_own(), _tactical_player())
	_check(
		informed.proposal().get("action", "") == "outside",
		"measured outcomes change action choice even before a fresh line sample"
	)

	var lost := _trained_tactician()
	lost.accept(lost.proposal())
	var unseen := _tactical_player(130.0)
	unseen["valid"] = false
	lost.tick(0.1, _tactical_own(130.0), unseen)
	_check(
		lost.successes == 0 and lost.failures == 0, "teleport/loss of sight not rewarded or blamed"
	)
	lost.cancel_attempt()
	_check(lost.failures == 0, "third-party blockage not attributed to player weakness")


func _test_tactical_persistence() -> void:
	var memory := Memory.new()
	memory.save_path = _path()
	var agent := _trained_tactician()
	memory.save_tactics("observer", agent.records)
	memory.save()
	var loaded := Memory.new()
	loaded.save_path = memory.save_path
	var records := loaded.tactical_record("observer")
	_check(not records.is_empty(), "opponent model survives application restart")
	_check(loaded.tactical_record("another_driver").is_empty(), "no instant sharing between rivals")
	var restored := PlayerTactics.new()
	restored.reset(Profile.new(), records, 20)
	restored.records["gravel/sweep/entry"]["line"] = 0.8
	_check(
		float(records["gravel/sweep/entry"]["line"]) < 0.0,
		"live model is a deep copy; aborted race cannot mutate save"
	)
	memory.save_tactics("bad", {"test": {"line": "broken", "seconds": INF, "inside_wins": 1e8}})
	var clean: Dictionary = memory.tactical_record("bad")["test"]
	_check(
		float(clean["line"]) == 0.0 and float(clean["seconds"]) == 0.0, "corrupt evidence rejected"
	)
	_check(float(clean["inside_wins"]) == 32.0, "outcome confidence is bounded")
	memory.reset_all()
	_check(
		memory.tactical_record("observer").is_empty(),
		"reset clears tactical as well as imitation memory"
	)


func _test_online_counter_adaptation() -> void:
	var agent := _trained_tactician()
	_check(agent.proposal().get("action", "") == "inside", "original habit invites inside pass")
	for i in range(450):
		var player := _tactical_player(130.0 + float(i))
		player["lateral"] = 2.0
		agent.tick(0.1, _tactical_own(float(player["s"])), player)
	agent._decision_clock = 0.0
	var defended := _tactical_player(580.0)
	defended["lateral"] = 2.0
	agent.tick(0.1, _tactical_own(580.0), defended)
	_check(
		float(agent.records["gravel/sweep/entry"]["line"]) > 0.3,
		"new defence replaces stale habit online"
	)
	_check(
		agent.proposal().get("action", "") == "outside",
		"changed player behaviour changes chosen attack"
	)
	# Identical evidence doesn't imply identical willingness to attack.
	var example := PlayerTactics.empty_record()
	example["seconds"] = 4.0
	example["line"] = -0.9
	var brave := Profile.new()
	brave.caution = 0.1
	brave.aggression = 0.9
	brave.exploration = 0.0
	var cautious := Profile.new()
	cautious.caution = 0.95
	cautious.aggression = 0.1
	cautious.exploration = 0.0
	var attacker := PlayerTactics.new()
	var waiter := PlayerTactics.new()
	attacker.reset(brave, {"gravel/sweep/entry": example}, 20)
	waiter.reset(cautious, {"gravel/sweep/entry": example}, 20)
	attacker.tick(0.1, _tactical_own(), _tactical_player())
	waiter.tick(0.1, _tactical_own(), _tactical_player())
	_check(
		not attacker.proposal().is_empty() and waiter.proposal().is_empty(),
		"aggressive rival exploits earlier; cautious rival waits for more evidence"
	)


func _test_tactical_race_lifecycle() -> void:
	var manager := _manager()
	var rival := manager.rivals[0]
	rival.tactics.records = _trained_tactician().records.duplicate(true)
	manager.restart()
	_check(
		rival.tactics.records.is_empty(), "unfinished race tactical learning discarded on restart"
	)
	rival.tactics.records = _trained_tactician().records.duplicate(true)
	rival.tactics.observations = 50
	manager.finish_player(10.0)
	var saved := manager.memory.tactical_record(rival.profile.id)
	_check(not saved.is_empty(), "real player finish persists online opponent learning")
	_check(
		int(manager.last_tactical_report[0]["observations"]) == 50,
		"results expose actual observed samples"
	)
	manager.finish_player(10.0)
	_check(
		manager.last_tactical_report.size() == 1, "duplicate finish not counted as extra learning"
	)
	manager.restart()
	_check(
		not rival.tactics.records.is_empty() and rival.tactics.attempts == 0,
		"completed experience retained, pending attempts cleared"
	)
	manager.learn_from_player = false
	rival.tactics.records.clear()
	manager.finish_player(10.0)
	_check(
		manager.memory.tactical_record(rival.profile.id) == saved,
		"disabled learning doesn't overwrite tactical save"
	)


func _test_tactical_safety() -> void:
	var manager := _manager()
	var rival := manager.rivals[0]
	rival.profile.consistency = 0.0
	rival.profile.exploration = 0.0
	var known := _trained_tactician().records
	rival.reset(30.0, 0.0, 20, known)
	var player := _tactical_player(45.0)
	var traffic: Array = [
		{"id": "player", "s": 45.0, "lateral": -2.0, "speed": 10.0, "finished": false}
	]
	var ctx := {"race_time": 1.0, "finish_s": 300.0, "traffic": traffic, "player": player}
	var speed_before := rival.speed
	rival.update(0.1, ctx)
	_check(
		rival.tactics.attempts == 1 and rival.line_command > 0.0,
		"actual driver executes a safe learned opening"
	)
	_check(
		rival.speed == speed_before and rival.driver.throttle_scale <= 1.0,
		"tactical insight only changes pedal/steering requests, never speed"
	)
	rival.reset(30.0, 0.0, 20, known)
	traffic.append({"id": "blocker_left", "s": 30.0, "lateral": -3.0, "speed": 0.0})
	traffic.append({"id": "blocker_right", "s": 30.0, "lateral": 3.0, "speed": 0.0})
	ctx["traffic"] = traffic
	rival.update(0.1, ctx)
	_check(rival.tactics.attempts == 0, "predicted occupied lanes veto tactical hypothesis")
	rival.reset(30.0, 0.0, 20, known)
	for i in range(rival.widths.size()):
		rival.widths[i] = 2.0
	ctx["traffic"] = [traffic[0]]
	rival.update(0.1, ctx)
	_check(rival.tactics.attempts == 0, "narrow road vetoes a learned opening")


func _test_performance_contracts() -> void:
	var manager := _manager(3)
	for rival in manager.rivals:
		var car := rival.driver.car
		_check(car.find_child("RallyCockpit", true, false) == null, "no remote cockpit draw nodes")
		_check(
			car.surface_effects == null and car.blood_fx == null and car.speed_motes == null,
			"no remote per-wheel particle pools or layered dirt/blood passes"
		)
		_check(car.damage_config().subdivide_enabled == false, "no remote cosmetic mesh explosion")
		_check(car.tire_marks.get_child_count() == 4, "only two remote trail chunks, not sixteen")
		for node in car.find_children("*", "Light3D", true, false):
			_check(
				not (node as Light3D).shadow_enabled, "rivals never multiply headlight shadow maps"
			)
	var rival := manager.rivals[0]
	manager.tick(0.02, 0.02, true)
	manager.tick(0.02, 0.04, true)
	_check(
		rival.driver.active and manager._brain_ticks == 0,
		"start is immediate; thinking is budgeted"
	)
	manager.tick(0.02, 0.06, true)
	_check(manager._brain_ticks == 1, "one decision batch after 50 ms, not one per render frame")
	manager.tick(0.5, 0.56, true)
	_check(manager._brain_ticks == 2, "a slow frame never starts a catch-up loop")
	var queries := {"count": 0}
	rival.surface_height = func(_x: float, _z: float) -> float:
		queries["count"] += 1
		return 0.0
	rival.update(0.1, {"finish_s": 300.0, "race_time": 1.0, "traffic": []})
	_check(queries["count"] == 0, "steering aim never samples procedural ground height")
	rival._spawn_pose(20.0, 0.0)
	_check(queries["count"] == 1, "explicit spawn/rescue still snaps to real terrain")
	var rng := RandomNumberGenerator.new()
	rng.seed = 42
	for i in range(50):
		var point := Vector3(rng.randf_range(-500.0, 500.0), 0.0, rng.randf_range(-100.0, 500.0))
		var initial := manager._project_segments(point, 0, 2)
		var indexed := manager._project_indexed(point, initial)
		var exact := manager._project_segments(point, 0, manager.turns.size() - 2)
		_check(
			absf(float(indexed["gap"]) - float(exact["gap"])) < 0.001,
			"indexed rescue projection matches exhaustive distance"
		)
		_check(
			absf(float(indexed["distance"]) - float(exact["distance"])) < 0.001,
			"index pruning does not invent route progress"
		)
	var probe := GroundProbe.new()
	manager.add_child(probe)
	rival.driver._streamer = probe
	rival.driver.reset(rival._spawn_pose(20.0, 0.0))
	for i in range(10):
		rival.driver._physics_process(0.001)
	_check(probe.queries == 1, "stationary readiness reuses the short safety cache")
	probe.ready_value = false
	rival.driver.car.global_position.x += 10.0
	rival.driver._physics_process(0.001)
	_check(
		probe.queries == 2 and rival.driver.car.freeze,
		"motion/rescue invalidates readiness immediately and holds over missing colliders"
	)
