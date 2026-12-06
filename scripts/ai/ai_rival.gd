## Shared learning/tactical brain. Progress comes from the real RallyCar;
## route analysis chooses inputs, never the car's pose or speed.
class_name AiRival
extends Node3D

const RouteAnalysis = preload("res://scripts/track/route_analysis.gd")
const PlayerTactics = preload("res://scripts/ai/ai_player_tactics.gd")
const VehicleDriver = preload("res://scripts/ai/ai_vehicle_driver.gd")

var profile: AiRivalProfile
var samples: Dictionary = {}
var step: float = 2.0
var target := PackedFloat32Array()
var safe_speed := PackedFloat32Array()
var turns := PackedFloat32Array()
var widths := PackedFloat32Array()
var buckets: Array[String] = []
var s: float = 0.0
var speed: float = 0.0
var lateral: float = 0.0
var lateral_speed: float = 0.0
var finished: bool = false
var finish_time: float = 0.0
var recorded: bool = false
var state: String = "Едет"
var telemetry: Dictionary = {}
var policies: Dictionary = {}
var tactics := PlayerTactics.new()
var visuals_enabled: bool = true
var surface_height: Callable
var driver: VehicleDriver
var road_owner: Node3D
var track_config: Resource
var project_motion: Callable
var rescue_clear: Callable
var line_command := 0.0
var _decision_clock: float = 0.0
var _initiative: float = 0.0
var _preferred_side: float = 1.0
var _attention: float = 0.0
var _defend_hold := 0.0
var _defend_cooldown := 0.0
var _defend_lane := 0.0

var _previous_s := 0.0
var _last_rescues := 0
var _label: Label3D
var _rng := RandomNumberGenerator.new()
var _phase: float = 0.0
var _recovery: float = 0.0


func _ready() -> void:
	driver = VehicleDriver.new()
	add_child(driver)
	driver.build(profile, road_owner, track_config, visuals_enabled)
	driver.rescue_transform = _rescue_transform
	driver.rescue_clear = rescue_clear
	if not visuals_enabled:
		return
	_label = Label3D.new()
	_label.font_size = 30
	_label.pixel_size = 0.008
	_label.modulate = profile.color.lightened(0.25)
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.visibility_range_end = 100.0
	_label.position.y = 2.5
	driver.car.add_child(_label)


func reset(start_s: float, offset: float, race_seed: int, tactical_memory: Dictionary = {}) -> void:
	tactics.reset(profile, tactical_memory, race_seed)
	s = start_s
	speed = 0.0
	lateral = offset
	lateral_speed = 0.0
	finished = false
	recorded = false
	finish_time = 0.0
	_recovery = 0.0
	_previous_s = start_s
	_last_rescues = 0
	line_command = offset
	telemetry.clear()
	_rng.seed = race_seed ^ profile.id.hash()
	_phase = _rng.randf_range(0.0, TAU)
	_decision_clock = 0.0
	_initiative = 0.0
	_attention = 0.0
	_defend_hold = 0.0
	_defend_cooldown = 0.0
	_defend_lane = 0.0
	_preferred_side = -1.0 if _rng.randf() < 0.5 else 1.0
	state = "На старте"
	if driver != null:
		driver.reset(_spawn_pose(start_s, offset))


## ctx includes a snapshot of traffic. All drivers observe the same frame.
func update(delta: float, ctx: Dictionary) -> void:
	if finished:
		driver.desired_speed = 0.0
		return
	if target.is_empty() or delta <= 0.0:
		return
	var idx := clampi(int(s / step), 0, target.size() - 1)
	var limit := maxf(0.0, widths[idx] - 1.15)
	var turn := turns[idx]
	var desired := target[idx]
	_phase += delta * 1.6
	desired *= 1.0 + sin(_phase) * profile.consistency
	var frac := clampf(s / maxf(float(ctx["finish_s"]), 1.0), 0.0, 1.0)
	desired *= 1.0 - profile.fade * frac
	var learned: Dictionary = policies.get(buckets[idx], {}) if idx < buckets.size() else {}
	_decision_clock -= delta
	if _decision_clock <= 0.0:
		# Deliberation is sampled in seconds, never a random draw per frame.
		_decision_clock = _rng.randf_range(0.8, 1.6)
		_initiative = _rng.randf_range(-1.0, 1.0) * profile.exploration
		_attention = _rng.randf_range(-0.15, 0.15) * profile.exploration
	var headway := clampf(
		1.0 - profile.aggression * 0.32 + float(learned.get("headway", 0.0)) * 0.4 - _initiative * 0.15, 0.5, 1.5
	)
	var line_target := (
		signf(turn)
		* (profile.line_bias + float(learned.get("line", 0.0)) * limit * 0.5 + _attention * limit)
	)
	var willingness := clampf(profile.aggression + _initiative * 0.25, 0.0, 1.0)
	state = "Атакует" if profile.aggression > 0.65 else "Держит темп"

	if driver.stuck_time > 2.0 or absf(lateral) > widths[idx] or driver.car.global_basis.y.y < 0.4:
		_recovery = 1.0
	if driver.rescues > _last_rescues:
		_last_rescues = driver.rescues
		_recovery = 4.0
		tactics.cancel_attempt()

	# Observe actual nearby motion, not the player's controls. Disabled learning
	# supplies no opponent snapshot and cannot accumulate tactical evidence.
	var player: Dictionary = ctx.get("player", {})
	tactics.tick(
		delta,
		{
			"s": s,
			"lateral": lateral,
			"limit": limit,
			"turn": turn,
			"desired": desired,
			"recovery": _recovery
		},
		player
	)
	var plan := tactics.proposal()
	# Traffic perception: choose a free lane, otherwise follow at a safe headway.
	var traffic: Array = ctx.get("traffic", [])
	for other: Dictionary in traffic:
		if other.get("id", "") == profile.id:
			continue
		var ahead := float(other["s"]) - s
		if ahead <= 0.0 or ahead > 8.0 + speed * headway * (1.0 - profile.aggression * 0.4):
			continue
		if absf(float(other["lateral"]) - lateral) > 2.1:
			continue
		var lane := _passing_lane(traffic, limit, float(other["lateral"]))
		if absf(lane) <= limit and absf(turn) < 0.25 and willingness > 0.25:
			line_target = lane
			state = "Обгоняет"
			# Wait until clear laterally, rather than driving through the leader.
			if absf(lateral - float(other["lateral"])) < 2.0:
				desired = minf(
					desired, maxf(0.0, float(other["speed"]) + (ahead - lerpf(6.0, 4.2, willingness) * headway) * 0.8)
				)
		else:
			desired = minf(
				desired, maxf(0.0, float(other["speed"]) + (ahead - lerpf(6.0, 4.2, willingness) * headway) * 0.7)
			)
			state = "Ждёт проход"

	# A hypothesis never bypasses road/grip/occupancy constraints. Commit a lane
	# across decision ticks, rather than weaving back to the racing line midway.
	if not plan.is_empty() and limit >= 2.2 and absf(turn) < 0.25 and _recovery <= 0.0:
		var candidate := float(plan["lane_sign"]) * limit
		var safe_lane := _passing_lane(traffic, limit, float(player.get("lateral", 0.0)), candidate)
		if is_equal_approx(safe_lane, candidate):
			line_target = candidate
			state = str(plan["reason"])
			tactics.accept(plan)
		else:
			var third_party: Array = []
			for entry: Dictionary in traffic:
				if entry.get("id", "") != "player":
					third_party.append(entry)
			if not is_equal_approx(
				_passing_lane(third_party, limit, -candidate, candidate), candidate
			):
				tactics.cancel_attempt()
	elif not plan.is_empty() and (limit < 2.2 or absf(turn) >= 0.25):
		# Geometry, rather than a player response, invalidated this experiment.
		tactics.cancel_attempt()

	# One committed defensive move, never reactive weaving into an alongside
	# car. This applies to all pursuers, not just the player or learned habits.
	var defence := _defensive_line(delta, traffic, limit, turn)
	if is_finite(defence) and state != "Обгоняет" and plan.is_empty():
		line_target = defence
		state = "Закрывает калитку"

	# Failure is measured from the real body, not a synthetic overspeed event.
	var risky := absf(turn) > 0.035 and speed > safe_speed[idx] * 1.07
	if risky:
		desired = minf(desired, safe_speed[idx] * 0.9)
	if _recovery > 0.0:
		_recovery = maxf(0.0, _recovery - delta)
		desired = minf(desired, safe_speed[idx] * 0.55)
		line_target = 0.0
		state = "Возвращается на трассу"
	line_command = clampf(line_target, -limit, limit)
	var lookahead := clampf(4.0 + speed * 0.65, 4.0, 24.0)
	var aim_s := minf(s + lookahead, float(samples["length"]))
	var aim_pose := _spawn_pose(aim_s, line_command, false)
	# Extend the final tangent: braking happens AFTER the actual finish crossing.
	if aim_s >= float(samples["length"]):
		aim_pose.origin += aim_pose.basis.z * lookahead
	driver.target_point = aim_pose.origin
	driver.desired_speed = maxf(0.0, desired)
	driver.throttle_scale = clampf(
		profile.accel / 10.0 * (1.0 + float(learned.get("throttle", 0.0)) * 0.25), 0.3, 1.0
	)
	var advance := maxf(0.0, s - _previous_s)
	if idx < buckets.size():
		var key := buckets[idx]
		var observation: Dictionary = telemetry.get(
			key, {"seconds": 0.0, "risk_seconds": 0.0, "distance": 0.0}
		)
		observation["seconds"] += delta
		# Rescues/teleports cannot earn distance or a finish.
		observation["distance"] += advance if advance <= 80.0 * delta else 0.0
		if risky or _recovery > 0.0:
			observation["risk_seconds"] += delta
		telemetry[key] = observation
	var near_finish := absf(lateral) <= widths[idx] + 1.0
	if (
		s >= float(ctx["finish_s"]) - 0.05
		and _previous_s < float(ctx["finish_s"]) - 0.05
		and near_finish
		and advance > 0.0
		and advance <= 80.0 * delta
	):
		finished = true
		finish_time = float(ctx["race_time"])
		state = "Финиш"
		driver.desired_speed = 0.0
		driver.has_finished = true
		driver.finish_point = driver.car.global_position
		driver.finish_forward = _spawn_pose(float(ctx["finish_s"]), 0.0, false).basis.z
	_previous_s = s
	if _label != null:
		var caption := "%s · %s" % [profile.display_name, state]
		if _label.text != caption:
			_label.text = caption


func _defensive_line(delta: float, traffic: Array, limit: float, turn: float) -> float:
	_defend_cooldown = maxf(0.0, _defend_cooldown - delta)
	_defend_hold = maxf(0.0, _defend_hold - delta)
	if _recovery > 0.0 or limit < 2.2 or absf(turn) >= 0.12:
		_defend_hold = 0.0
		return INF
	# No cutting across an overlapping nose, even if a held move was valid
	# earlier. Occupancy includes future lateral motion and third parties.
	for other: Dictionary in traffic:
		if other.get("id", "") != profile.id and absf(float(other["s"]) - s) < 11.0:
			_defend_hold = 0.0
			return INF
	if _defend_hold > 0.0:
		if is_equal_approx(_passing_lane(traffic, limit, -_defend_lane, _defend_lane), _defend_lane):
			return _defend_lane
		_defend_hold = 0.0
	if _defend_cooldown > 0.0 or profile.aggression < 0.55:
		return INF
	var closest := 33.0
	var pursuer: Dictionary = {}
	for other: Dictionary in traffic:
		if other.get("id", "") == profile.id or bool(other.get("finished", false)):
			continue
		var gap := s - float(other["s"])
		if gap >= 12.0 and gap < closest and float(other["speed"]) > speed + 0.5:
			closest = gap
			pursuer = other
	if pursuer.is_empty():
		return INF
	var side := signf(float(pursuer["lateral"]))
	if side == 0.0:
		side = _preferred_side
	var candidate := side * limit
	if not is_equal_approx(_passing_lane(traffic, limit, -candidate, candidate), candidate):
		return INF
	_defend_lane = candidate
	_defend_hold = 1.4
	_defend_cooldown = 4.0
	return candidate


func _passing_lane(
	traffic: Array, limit: float, leader_lateral: float, preferred: float = INF
) -> float:
	var first := _preferred_side * limit if is_inf(preferred) else preferred
	for candidate: float in [first, -first]:
		if absf(candidate - leader_lateral) < 2.2:
			continue
		var free := true
		for other: Dictionary in traffic:
			if other.get("id", "") == profile.id:
				continue
			# Predict occupancy during the lane change, including fast cars
			# approaching from behind and a player drifting into this lane.
			for horizon: float in [0.0, 0.6, 1.2, 2.0]:
				var relative_s := (
					float(other["s"]) - s + (float(other.get("speed", 0.0)) - speed) * horizon
				)
				var predicted_lateral := clampf(
					float(other["lateral"]) + float(other.get("lateral_speed", 0.0)) * horizon,
					-limit,
					limit
				)
				if absf(relative_s) < 10.0 and absf(predicted_lateral - candidate) < 2.0:
					free = false

		if free:
			return candidate
	return INF


## Called for ALL cars before making a traffic snapshot. No position correction.
func observe_motion(delta: float) -> void:
	if driver == null or not is_instance_valid(driver.car) or not project_motion.is_valid():
		return
	var pos := road_owner.to_local(driver.car.global_position)
	var near: Dictionary = project_motion.call(pos, s)
	var old_lateral := lateral
	s = float(near["distance"])
	lateral = float(near["offset"])
	lateral_speed = clampf((lateral - old_lateral) / maxf(delta, 0.0001), -15.0, 15.0)
	var velocity: Vector3 = driver.car.linear_velocity
	speed = Vector2(velocity.x, velocity.z).length()


func _rescue_transform() -> Transform3D:
	# Never gain route progress; avoid dropping a rescued car onto traffic.
	for retreat: float in [0.0, 8.0, 16.0, 24.0]:
		var pose := _spawn_pose(maxf(0.0, s - retreat), 0.0)
		if not rescue_clear.is_valid() or bool(rescue_clear.call(pose.origin)):
			return pose
	return driver.car.global_transform


func _spawn_pose(along: float, offset: float, snap_to_surface: bool = true) -> Transform3D:
	var length := float(samples.get("length", 0.0))
	var a := RouteAnalysis.point_at_distance(samples, clampf(along, 0.0, length))
	var b := RouteAnalysis.point_at_distance(samples, clampf(along + 1.0, 0.0, length))
	if a.distance_squared_to(b) < 0.0001:
		b = a + (a - RouteAnalysis.point_at_distance(samples, maxf(0.0, along - 1.0)))
	var forward := (b - a).normalized()
	if forward.length_squared() < 0.1:
		forward = Vector3.BACK
	var side := Vector3(forward.z, 0.0, -forward.x).normalized()
	var pos := a + side * offset
	if snap_to_surface and surface_height.is_valid():
		pos.y = float(surface_height.call(pos.x, pos.z))
	var lift := (
		driver.car.get_spawn_height_offset() + 0.15
		if driver != null and is_instance_valid(driver.car)
		else 0.5
	)
	var local_pose := Transform3D(
		Basis.looking_at(forward, Vector3.UP, true), pos + Vector3.UP * lift
	)
	return road_owner.global_transform * local_pose
