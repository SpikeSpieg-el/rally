## Race coordinator. The stage owns the clock, start, finish and restart.
## Drivers share route analysis and independently perceive a frame snapshot.
class_name AiRaceManager
extends Node

signal standings_updated(standings: Array)
signal rival_finished(profile: AiRivalProfile, time: float, rank: int)
signal race_finished(results: Array)
## Emitted at the real player finish, even when the HUD is disabled.
signal tactics_learned(report: Array)

const Profile = preload("res://scripts/ai/ai_rival_profile.gd")
const Rival = preload("res://scripts/ai/ai_rival.gd")
const Memory = preload("res://scripts/ai/ai_rival_memory.gd")
const RouteAnalysis = preload("res://scripts/track/route_analysis.gd")
const BASE_VMAX := 55.0
## Decisions are held between ticks; the real vehicle solver still runs EVERY physics step.
const THINK_INTERVAL := 0.05
const PROJECTION_CELL := 128.0

@export var roster: Array[AiRivalProfile] = []
@export_range(0, 10, 1) var rival_count: int = 5
@export var learn_from_player: bool = true
@export var show_standings: bool = true
var visuals_enabled: bool = true
var memory := Memory.new()
var rivals: Array[AiRival] = []
var samples: Dictionary = {}
var safe_speed := PackedFloat32Array()
var turns := PackedFloat32Array()
var widths := PackedFloat32Array()
var buckets: Array[String] = []

var last_tactical_report: Array = []

## Tests/replays can set a fixed seed. Production gets fresh decisions per start.
var seed_override: int = -1
var race_seed: int = 0

var _player: Node3D
var _track: Resource
var _stage_id: String
var _step: float = 2.0
var _start_s: float = 0.0
var _finish_s: float = 0.0
var _player_s: float = 0.0
var _player_lateral: float = 0.0
var _player_lateral_speed: float = 0.0
var _player_speed: float = 0.0
var _race_time: float = 0.0
var _player_finished := false
var _training_saved := false
var _experience_saved := false
var _complete := false
var _player_finish_time: float = 0.0
var _player_observations: Dictionary = {}
var _height_fn: Callable
var _hud: CanvasLayer
var _title: Label
var _rows: Array[Label] = []
var _hud_timer: float = 0.0
var _tactics_label: Label
var _player_valid: bool = false
var _race_rng := RandomNumberGenerator.new()
var _brain_last_usec := 0
var _brain_peak_usec := 0
var _brain_ticks := 0
var _projection_segments_tested := 0
var _think_elapsed := 0.0
var _projection_cells: Dictionary = {}
var _demo_elapsed: float = 0.0
var _demo_advance: float = 0.0
var _demo_clean: bool = true
var _demo_pending: Array[Dictionary] = []


func setup(
	route_samples: Dictionary,
	stage_id: String,
	player: Node3D,
	track_config: Resource,
	start_s: float,
	finish_s: float,
	height_fn: Callable
) -> void:
	samples = route_samples
	if float(samples.get("length", 0.0)) <= 1.0 or player == null:
		return
	_stage_id = stage_id
	_player = player
	_track = track_config
	_step = float(samples["step"])
	_start_s = clampf(start_s, 0.0, float(samples["length"]) - 1.0)
	_finish_s = clampf(finish_s, _start_s + 1.0, float(samples["length"]))
	_height_fn = height_fn
	_build_route()
	if roster.is_empty():
		roster = Profile.default_roster()
	# Stable identities and lineup per track, without mutating shared Resources.
	var pool: Array[AiRivalProfile] = roster.duplicate()
	var rng := RandomNumberGenerator.new()
	rng.seed = stage_id.hash()
	for i in range(pool.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var temp := pool[i]
		pool[i] = pool[j]
		pool[j] = temp
	var rear_slots := maxi(0, floori((_start_s - 1.0) / 8.0))
	var front_slots := maxi(0, floori((_finish_s - 4.0 - _start_s) / 8.0))
	var capacity := mini(10, mini(pool.size(), rear_slots + front_slots))
	for i in range(clampi(rival_count, 0, capacity)):
		var rival := Rival.new()
		rival.profile = pool[i]
		rival.name = "Rival_" + rival.profile.id
		rival.samples = samples
		rival.step = _step
		rival.safe_speed = safe_speed
		rival.turns = turns
		rival.widths = widths
		rival.buckets = buckets
		rival.visuals_enabled = visuals_enabled
		rival.surface_height = _height_fn
		rival.road_owner = get_parent() as Node3D
		rival.track_config = _track
		rival.project_motion = project_player
		rival.rescue_clear = _rescue_clear.bind(rival)
		add_child(rival)
		rivals.append(rival)
	if show_standings:
		_build_hud()
	restart()


func _rescue_clear(world_point: Vector3, requester: AiRival) -> bool:
	if is_instance_valid(_player) and world_point.distance_to(_player.global_position) < 7.0:
		return false
	for rival in rivals:
		if rival != requester and is_instance_valid(rival.driver.car):
			if world_point.distance_to(rival.driver.car.global_position) < 7.0:
				return false
	return true


## Streamer retains physical road/terrain around every real car, no offscreen ghosts.
func physics_focuses() -> Array[Vector3]:
	var result: Array[Vector3] = []
	for rival in rivals:
		if is_instance_valid(rival.driver.car):
			result.append((get_parent() as Node3D).to_local(rival.driver.car.global_position))
	return result


func _build_route() -> void:
	_build_projection_index()
	var points: PackedVector3Array = samples["points"]
	var n := points.size()
	safe_speed.resize(n)
	turns.resize(n)
	widths.resize(n)
	buckets.clear()
	# Curvature measured over approximately 12 m regardless of sampling step.
	var window := maxi(1, roundi(6.0 / _step))
	for i in range(n):
		var a := maxi(0, i - window)
		var b := mini(n - 1, i + window)
		var turn := RouteAnalysis.signed_turn(
			RouteAnalysis.direction_at(points, a), RouteAnalysis.direction_at(points, b)
		)
		var along := float(i) * _step
		var surface := "gravel"
		widths[i] = 4.2
		if _track != null:
			surface = str(_track.get("surface_name"))
			if _track.has_method("section_at"):
				var section: Resource = _track.call("section_at", along)
				if section != null:
					surface = str(section.get("surface_name"))
			if _track.has_method("half_width_at"):
				widths[i] = float(_track.call("half_width_at", along))
		var key := Memory.surface_key(surface)
		var grip := 8.0
		match key:
			"asphalt":
				grip = 11.5
			"mud":
				grip = 5.0
			"snow":
				grip = 4.0
			"ice":
				grip = 2.0
		var radius := float(b - a) * _step / maxf(absf(turn), 0.0008)
		safe_speed[i] = clampf(sqrt(grip * radius), 6.0, BASE_VMAX)
		turns[i] = turn
		buckets.append(Memory.bucket(key, turn))


## Backward braking envelope: see the corner BEFORE reaching it, v²=u²+2as.
## Pace is applied once. Experience modifies only the relevant surface/turn.
func make_target(profile: AiRivalProfile) -> PackedFloat32Array:
	var result := PackedFloat32Array()
	result.resize(safe_speed.size())
	for i in range(result.size()):
		var surface := buckets[i].get_slice("/", 0)
		var affinity := float(profile.surface_affinity.get(surface, 1.0))
		var skill := (
			lerpf(0.6, 1.0, profile.corner_skill) if safe_speed[i] < BASE_VMAX - 1.0 else 1.0
		)
		result[i] = (
			safe_speed[i]
			* skill
			* profile.pace
			* affinity
			* memory.multiplier(profile.id, buckets[i])
		)
	var policy_cache: Dictionary = {}
	for i in range(result.size() - 2, -1, -1):
		if not policy_cache.has(buckets[i]):
			policy_cache[buckets[i]] = memory.policy(profile.id, buckets[i])
		var policy: Dictionary = policy_cache[buckets[i]]
		var braking := (
			profile.brake
			* clampf(0.7 + profile.brake_bias * 0.22 + float(policy["braking"]) * 0.15, 0.4, 0.95)
		)
		result[i] = minf(result[i], sqrt(result[i + 1] * result[i + 1] + 2.0 * braking * _step))
	return result


func restart() -> void:
	_brain_last_usec = 0
	_brain_peak_usec = 0
	_brain_ticks = 0
	_projection_segments_tested = 0
	_think_elapsed = 0.0
	if seed_override >= 0:
		race_seed = seed_override
	else:
		_race_rng.randomize()
		race_seed = _race_rng.randi()
	_demo_elapsed = 0.0
	_demo_advance = 0.0
	_demo_clean = true
	_demo_pending.clear()
	_player_valid = false
	last_tactical_report.clear()
	_race_time = 0.0
	_player_s = _start_s
	_player_lateral = 0.0
	_player_lateral_speed = 0.0
	_player_speed = 0.0
	_player_finished = false
	_training_saved = false
	_experience_saved = false
	_complete = false
	_player_finish_time = 0.0
	_player_observations.clear()
	for i in range(rivals.size()):
		var rival := rivals[i]
		rival.target = make_target(rival.profile)
		rival.policies.clear()
		for key in buckets:
			if not rival.policies.has(key):
				rival.policies[key] = memory.policy(rival.profile.id, key)
		# Single-file stagger ON the route, not ten cars spread off the road.
		# On short start aprons, stagger ahead instead of extrapolating into terrain.
		# One unique slot per car: rear slots then forward slots, never mirror
		# into another car when the start is near the beginning of the route.
		var rear_slots := maxi(0, floori((_start_s - 1.0) / 8.0))
		var grid_s := (
			_start_s - float(i + 1) * 8.0
			if i < rear_slots
			else _start_s + float(i - rear_slots + 1) * 8.0
		)
		var idx := clampi(int(grid_s / _step), 0, widths.size() - 1)
		var offset := minf(0.65, maxf(0.0, widths[idx] - 1.2)) * (-1.0 if i % 2 == 0 else 1.0)
		rival.reset(grid_s, offset, race_seed)
		rival.tactics.reset(rival.profile, memory.tactical_record(rival.profile.id), race_seed)
	_update_hud()


## Called ONLY from the unpaused, live stage, with the same race clock.
func tick(delta: float, race_time: float, running: bool) -> void:
	if samples.is_empty() or not is_instance_valid(_player) or _complete:
		return
	for rival in rivals:
		rival.driver.active = running or _player_finished
	if not running and not _player_finished:
		_think_elapsed = 0.0
		return
	_think_elapsed += delta
	if _think_elapsed + 0.000001 < THINK_INTERVAL:
		return
	# No catch-up loop on a slow frame: avoid an AI spiral of death.
	delta = _think_elapsed
	_think_elapsed = 0.0
	var brain_started := Time.get_ticks_usec()
	_brain_ticks += 1
	for rival in rivals:
		rival.observe_motion(delta)
	var old_s := _player_s
	var local_pos := _player.position
	# Player and manager are siblings in the stage's local coordinate system.
	var near := project_player(local_pos, _player_s)
	if not _player_finished:
		_player_s = float(near["distance"])
		var old_lateral := _player_lateral
		_player_lateral = float(near["offset"])
		_player_lateral_speed = clampf(
			(_player_lateral - old_lateral) / maxf(delta, 0.0001), -5.0, 5.0
		)
		var advance := _player_s - old_s
		_player_speed = maxf(0.0, advance / maxf(delta, 0.0001))
		var idx := clampi(int(_player_s / _step), 0, widths.size() - 1)
		_player_valid = (
			race_time >= 1.0
			and delta > 0.0
			and delta <= 0.25
			and advance >= -0.2
			and advance <= BASE_VMAX * 1.25 * delta
			and float(near["gap"]) <= widths[idx] - 1.0
		)
		_collect_demonstration(delta, near, _player_s - old_s)
	# After the player finishes, keep rivals running to get actual final results.
	_race_time = race_time if not _player_finished else _race_time + delta
	var traffic: Array = [
		{
			"id": "player",
			"s": float(near["distance"]),
			"lateral": float(near["offset"]),
			"lateral_speed": _player_lateral_speed,
			"speed": _player_speed,
			"finished": _player_finished
		}
	]
	for rival in rivals:
		traffic.append(
			{
				"id": rival.profile.id,
				"s": rival.s,
				"lateral": rival.lateral,
				"lateral_speed": rival.lateral_speed,
				"speed": rival.speed,
				"finished": rival.finished
			}
		)
	var player_snapshot := _tactical_player_snapshot()
	var ctx := {
		"race_time": _race_time,
		"finish_s": _finish_s,
		"traffic": traffic,
		"player": player_snapshot if learn_from_player else {}
	}
	for rival in rivals:
		rival.update(delta, ctx)
	for rival in rivals:
		if rival.finished and not rival.recorded:
			rival.recorded = true
			if _training_saved:
				memory.record_finish(_stage_id, rival.profile.id, rival.finish_time)
				memory.save()
			var standings := compute_standings()
			for entry: Dictionary in standings:
				if entry["profile_id"] == rival.profile.id:
					rival_finished.emit(rival.profile, rival.finish_time, int(entry["rank"]))
	_hud_timer += delta
	if _hud_timer > 0.15:
		_hud_timer = 0.0
		_update_hud()
	if _player_finished and _all_finished():
		_complete = true
		_update_hud()
		race_finished.emit(compute_standings())
	_brain_last_usec = Time.get_ticks_usec() - brain_started
	_brain_peak_usec = maxi(_brain_peak_usec, _brain_last_usec)


## Diagnostics, not a claim about GPU time or achieved FPS. Remote debugger or
## benchmark scenes can sample this without enabling an always-on HUD overlay.
func performance_snapshot() -> Dictionary:
	return {
		"fps": Engine.get_frames_per_second(),
		"brain_last_ms": float(_brain_last_usec) / 1000.0,
		"brain_peak_ms": float(_brain_peak_usec) / 1000.0,
		"brain_ticks": _brain_ticks,
		"projection_segments": _projection_segments_tested,
		"physics_ms": Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0,
		"draw_calls": Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
		"scene_nodes": Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
	}


## Context depends on road geometry, not track ID. No raw input enters tactics.
func _tactical_player_snapshot() -> Dictionary:
	var idx := clampi(int(_player_s / _step), 0, buckets.size() - 1)
	var window := maxi(1, int(25.0 / _step))
	var before := safe_speed[maxi(0, idx - window)]
	var after := safe_speed[mini(safe_speed.size() - 1, idx + window)]
	var phase := "steady"
	if after < safe_speed[idx] * 0.95:
		phase = "entry"
	elif before < safe_speed[idx] * 0.95:
		phase = "exit"
	return {
		"valid": _player_valid,
		"finished": _player_finished,
		"context": buckets[idx] + "/" + phase,
		"s": _player_s,
		"lateral": _player_lateral,
		"lateral_speed": _player_lateral_speed,
		"speed": _player_speed,
		"turn": turns[idx],
		"limit": maxf(0.1, widths[idx] - 1.15),
		"safe_speed": safe_speed[idx]
	}


## Continuous segment projection (nearest sample alone quantizes speed).
## Local progress window avoids switching to the next leg of a hairpin.
func project_player(local_pos: Vector3, previous_s: float) -> Dictionary:
	var points: PackedVector3Array = samples["points"]
	var center := clampi(int(previous_s / _step), 0, points.size() - 2)
	var window := maxi(8, ceili(60.0 / _step))
	var result := _project_segments(
		local_pos, maxi(0, center - window), mini(points.size() - 2, center + window)
	)
	# A real rescue/reset can move beyond the local window. It is excluded from
	# imitation by the distance-per-frame guard in _collect_demonstration.
	if float(result["gap"]) > 25.0:
		result = _project_indexed(local_pos, result)
	# Finishers remain solid obstacles. Project their physical run-out beyond
	# the final sample rather than leaving every stopped car at the finish line.
	var end := points[points.size() - 1]
	var tangent := (end - points[points.size() - 2]).normalized()
	var extension := (local_pos - end).dot(tangent)
	if float(result["distance"]) >= float(samples["length"]) - 0.1 and extension > 0.0:
		result["distance"] = float(samples["length"]) + extension
		result["gap"] = absf(float(result["offset"]))
	return result


func _build_projection_index() -> void:
	_projection_cells.clear()
	var points: PackedVector3Array = samples["points"]
	for i in range(points.size() - 1):
		var a := Vector2(points[i].x, points[i].z) / PROJECTION_CELL
		var b := Vector2(points[i + 1].x, points[i + 1].z) / PROJECTION_CELL
		for z in range(floori(minf(a.y, b.y)), floori(maxf(a.y, b.y)) + 1):
			for x in range(floori(minf(a.x, b.x)), floori(maxf(a.x, b.x)) + 1):
				var key := Vector2i(x, z)
				if not _projection_cells.has(key):
					_projection_cells[key] = []
				_projection_cells[key].append(i)


## Exact fallback after offroad/rescue, with spatial lower-bound pruning. A
## crashed rival must not rescan 16,000 segments on every decision tick.
func _project_indexed(local_pos: Vector3, initial: Dictionary) -> Dictionary:
	var best := initial
	var best_sq := float(best["gap"]) * float(best["gap"])
	for key: Vector2i in _projection_cells:
		var low := Vector2(key) * PROJECTION_CELL
		var dx := local_pos.x - clampf(local_pos.x, low.x, low.x + PROJECTION_CELL)
		var dz := local_pos.z - clampf(local_pos.z, low.y, low.y + PROJECTION_CELL)
		if dx * dx + dz * dz >= best_sq:
			continue
		for index: int in _projection_cells[key]:
			var candidate := _project_segments(local_pos, index, index)
			var distance_sq := float(candidate["gap"]) * float(candidate["gap"])
			if distance_sq < best_sq:
				best = candidate
				best_sq = distance_sq
	return best


func _project_segments(local_pos: Vector3, first: int, last: int) -> Dictionary:
	_projection_segments_tested += maxi(0, last - first + 1)
	var points: PackedVector3Array = samples["points"]
	var best := INF
	var result := {"distance": 0.0, "gap": INF, "offset": 0.0}
	for i in range(first, last + 1):
		var start := Vector2(points[i].x, points[i].z)
		var segment := Vector2(points[i + 1].x, points[i + 1].z) - start
		var from_start := Vector2(local_pos.x, local_pos.z) - start
		var blend := clampf(
			from_start.dot(segment) / maxf(segment.length_squared(), 0.00001), 0.0, 1.0
		)
		var diff := from_start - segment * blend
		var gap_sq := diff.length_squared()
		if gap_sq < best:
			best = gap_sq
			var direction := segment.normalized()
			result = {
				"distance": (float(i) + blend) * _step,
				"gap": sqrt(gap_sq),
				"offset": diff.dot(Vector2(direction.y, -direction.x))
			}
	return result


## Fixed observation intervals prevent FPS-dependent acceleration estimates.
## Samples are quarantined for 1 s; a subsequent crash/offroad/reset discards
## recent evidence, so a fast corner entry followed by failure isn't imitated.
func _collect_demonstration(delta: float, near: Dictionary, advance: float) -> void:
	if not learn_from_player or delta <= 0.0:
		return
	var idx := clampi(int(_player_s / _step), 0, safe_speed.size() - 1)
	var clean := (
		advance >= 0.0
		and advance <= BASE_VMAX * 1.25 * delta
		and float(near["gap"]) <= widths[idx] - 1.0
	)
	_demo_elapsed += delta
	_demo_advance += maxf(0.0, advance)
	_demo_clean = _demo_clean and clean
	if not clean:
		_demo_pending.clear()
	if _demo_elapsed < 0.1:
		return
	var interval := _demo_elapsed
	var measured_speed := _demo_advance / interval
	var ratio := measured_speed / maxf(safe_speed[idx], 1.0)
	var valid := _demo_clean and ratio >= 0.6 and ratio <= 1.10
	_demo_elapsed = 0.0
	_demo_advance = 0.0
	_demo_clean = true
	if not valid:
		_demo_pending.clear()
		return
	var headway := 0.0
	var in_traffic := false
	var closest := INF
	for rival in rivals:
		var gap := rival.s - _player_s
		if not rival.finished and gap > 3.0 and gap < 60.0 and gap < closest:
			if absf(rival.lateral - _player_lateral) < 2.0:
				closest = gap
				in_traffic = true
				headway = clampf((gap / maxf(measured_speed, 5.0) - 1.2) / 1.2, -1.0, 1.0)
	# +line = toward apex, normalized to available road space.
	var line := 0.0
	if absf(turns[idx]) > 0.035:
		line = clampf(
			_player_lateral * signf(turns[idx]) / maxf(widths[idx] - 1.15, 0.1), -1.0, 1.0
		)
	var controls := Vector2.ZERO
	if _player.get("brake_input") != null:
		controls.x = clampf(float(_player.get("brake_input")), 0.0, 1.0)
	if _player.get("throttle_input") != null:
		controls.y = clampf(float(_player.get("throttle_input")), 0.0, 1.0)
	var lookahead_idx := mini(idx + maxi(1, int(25.0 / _step)), safe_speed.size() - 1)
	var approaching := safe_speed[lookahead_idx] < safe_speed[idx] * 0.95
	_demo_pending.append(
		{
			"key": buckets[idx],
			"seconds": interval,
			"pace": ratio,
			"braking": -controls.x if approaching else 0.0,
			"throttle": controls.y * 2.0 - 1.0,
			"line": line,
			"headway": headway,
			"traffic_seconds": interval if in_traffic else 0.0,
			"age": 0.0
		}
	)
	for pending in _demo_pending:
		pending["age"] += interval
	while not _demo_pending.is_empty() and float(_demo_pending[0]["age"]) >= 1.0:
		_commit_demonstration(_demo_pending.pop_front())


func _commit_demonstration(sample: Dictionary) -> void:
	var key := str(sample["key"])
	var rec: Dictionary = _player_observations.get(
		key,
		{
			"seconds": 0.0,
			"pace": 0.0,
			"braking": 0.0,
			"throttle": 0.0,
			"line": 0.0,
			"headway": 0.0,
			"traffic_seconds": 0.0
		}
	)
	var seconds := float(sample["seconds"])
	rec["seconds"] += seconds
	for channel: String in ["pace", "braking", "throttle", "line"]:
		rec[channel] += float(sample[channel]) * seconds
	rec["headway"] += float(sample["headway"]) * float(sample["traffic_seconds"])
	rec["traffic_seconds"] += float(sample["traffic_seconds"])
	_player_observations[key] = rec


func demonstration_summary() -> Dictionary:
	var demos: Dictionary = {}
	for key: String in _player_observations:
		var rec: Dictionary = _player_observations[key]
		var seconds := float(rec["seconds"])
		if seconds < 2.0:
			continue
		var summary: Dictionary = {
			"seconds": seconds, "traffic_seconds": float(rec["traffic_seconds"])
		}
		for channel: String in ["pace", "braking", "throttle", "line"]:
			summary[channel] = float(rec[channel]) / seconds
		summary["headway"] = float(rec["headway"]) / maxf(float(rec["traffic_seconds"]), 0.1)
		demos[key] = summary
	return demos


## Only the real stage finish calls this; proximity to route end cannot finish.
## Save observed experience now, even if the player leaves the results instantly.
func finish_player(seconds: float) -> void:
	if _player_finished:
		return
	_player_finished = true
	_player_finish_time = seconds
	_player_s = _finish_s
	_race_time = seconds
	if not _training_saved:
		var demos := demonstration_summary()
		for rival in rivals:
			memory.learn_player(rival.profile, demos, race_seed)
			# Own mistakes are applied AFTER imitation and cannot be cancelled
			# by copying a confident player. Never train twice from one sample.
			memory.learn(_stage_id, rival.profile, rival.telemetry, rival.finish_time, {})
			if learn_from_player:
				memory.save_tactics(rival.profile.id, rival.tactics.records)
				last_tactical_report.append(
					{
						"name": rival.profile.display_name,
						"observations": rival.tactics.observations,
						"attempts": rival.tactics.attempts,
						"successes": rival.tactics.successes,
						"failures": rival.tactics.failures
					}
				)
			rival.tactics.lose_sight()
		_experience_saved = memory.save() == OK
		for entry: Dictionary in last_tactical_report:
			entry["saved"] = _experience_saved
		tactics_learned.emit(last_tactical_report.duplicate(true))
		_training_saved = true
	_update_hud()


func _all_finished() -> bool:
	for rival in rivals:
		if not rival.finished:
			return false
	return true


func compute_standings() -> Array:
	var list: Array = []
	for rival in rivals:
		list.append(
			{
				"name": rival.profile.display_name,
				"profile_id": rival.profile.id,
				"finished": rival.finished,
				"time": rival.finish_time,
				"is_player": false,
				"s": rival.s
			}
		)
	list.append(
		{
			"name": "Вы",
			"profile_id": "player",
			"finished": _player_finished,
			"time": _player_finish_time,
			"is_player": true,
			"s": _player_s
		}
	)
	list.sort_custom(
		func(a: Dictionary, b: Dictionary) -> bool:
			if bool(a["finished"]) and bool(b["finished"]):
				return float(a["time"]) < float(b["time"])
			if bool(a["finished"]) != bool(b["finished"]):
				return bool(a["finished"])
			return float(a["s"]) > float(b["s"])
	)
	for i in range(list.size()):
		list[i]["rank"] = i + 1
	return list


func _build_hud() -> void:
	_hud = CanvasLayer.new()
	_hud.layer = 5
	add_child(_hud)
	var panel := PanelContainer.new()
	panel.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	panel.offset_left = -280.0
	panel.offset_right = -16.0
	panel.offset_top = 190.0
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud.add_child(panel)
	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(box)
	_title = Label.new()
	_title.text = "СОПЕРНИКИ · ГОНКА"
	_title.add_theme_font_size_override("font_size", 16)
	box.add_child(_title)
	_tactics_label = Label.new()
	_tactics_label.add_theme_font_size_override("font_size", 14)
	_tactics_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_tactics_label.custom_minimum_size.x = 250.0
	box.add_child(_tactics_label)
	for i in range(rivals.size() + 1):
		var row := Label.new()
		row.add_theme_font_size_override("font_size", 16)
		box.add_child(row)
		_rows.append(row)


func _update_hud() -> void:
	var standings := compute_standings()
	standings_updated.emit(standings)
	if _hud == null:
		return
	_title.text = "ИТОГИ · ИИ" if _complete else "СОПЕРНИКИ · ГОНКА"
	var seen := 0
	var tried := 0
	var won := 0
	for rival in rivals:
		seen += rival.tactics.observations
		tried += rival.tactics.attempts
		won += rival.tactics.successes
	_tactics_label.text = (
		"Наблюдения: %d · Атаки: %d · Успех: %d%s"
		% [
			seen,
			tried,
			won,
			(
				(" · Опыт сохранён" if _experience_saved else " · Ошибка сохранения")
				if _training_saved
				else ""
			)
		]
	)
	_tactics_label.visible = learn_from_player
	for i in range(standings.size()):
		var entry: Dictionary = standings[i]
		var suffix := ""
		if bool(entry["finished"]):
			var seconds := float(entry["time"])
			suffix = "%d:%05.2f" % [int(seconds / 60.0), fmod(seconds, 60.0)]
		elif not bool(entry["is_player"]):
			# A distance gap is honest; dividing by current speed isn't a time delta.
			suffix = "%+d м" % roundi(float(entry["s"]) - _player_s)
		_rows[i].text = "%d. %s  %s" % [i + 1, str(entry["name"]), suffix]
		_rows[i].modulate = Color(1.0, 0.9, 0.4) if bool(entry["is_player"]) else Color.WHITE
