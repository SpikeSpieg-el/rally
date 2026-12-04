## Shared, lightweight route-space driving brain, NOT a RigidBody simulation.
## Anticipatory braking, passing/yielding and bounded recovery after overspeed.
## No contact with player (same safety model as the existing ghost system).
class_name AiRival
extends Node3D

const RouteAnalysis = preload("res://scripts/track/route_analysis.gd")
const GhostRig = preload("res://scripts/ghost/ghost_car_rig.gd")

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
var visuals_enabled: bool = true
var surface_height: Callable
var _decision_clock: float = 0.0
var _initiative: float = 0.0
var _preferred_side: float = 1.0
var _attention: float = 0.0

var _rig: RallyGhostCarRig
var _label: Label3D
var _rng := RandomNumberGenerator.new()
var _phase: float = 0.0
var _recovery: float = 0.0
var _risk_cooldown: float = 0.0
var _wheel_angle: float = 0.0
var _braking: bool = false
var _params: Dictionary = {}


func _ready() -> void:
	if not visuals_enabled:
		return
	_rig = GhostRig.new()
	add_child(_rig)
	_rig.build_for_vehicle(profile.vehicle_id, "res://scenes/rally_car.tscn", 0, profile.color)
	_params = {
		"render_mode": GhostRig.RenderMode.TRANSPARENT_LIVERY,
		"opacity": 0.85,
		"ghost_color": profile.color,
		"show_headlights": false,
		"trail_enabled": false,
		"show_brake_lights": true,
		"animate_wheels": true,
	}
	_rig.apply_look_params(_params)
	_label = Label3D.new()
	_label.font_size = 30
	_label.pixel_size = 0.008
	_label.position.y = 2.5
	_label.modulate = profile.color.lightened(0.25)
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.visibility_range_end = 100.0
	add_child(_label)


func reset(start_s: float, offset: float, race_seed: int) -> void:
	s = start_s
	speed = 0.0
	lateral = offset
	lateral_speed = 0.0
	finished = false
	recorded = false
	finish_time = 0.0
	_recovery = 0.0
	_risk_cooldown = 0.0
	_braking = false
	_wheel_angle = 0.0
	telemetry.clear()
	_rng.seed = race_seed ^ profile.id.hash()
	_phase = _rng.randf_range(0.0, TAU)
	_decision_clock = 0.0
	_initiative = 0.0
	_attention = 0.0
	_preferred_side = -1.0 if _rng.randf() < 0.5 else 1.0
	state = "На старте"
	if _rig != null:
		_rig.reset_trail()
	apply_pose(0.0)


## ctx includes a snapshot of traffic. All drivers observe the same frame.
func update(delta: float, ctx: Dictionary) -> void:
	if finished:
		apply_pose(0.0)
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
		1.0 + float(learned.get("headway", 0.0)) * 0.4 - _initiative * 0.15, 0.6, 1.5
	)
	var line_target := (
		signf(turn)
		* (profile.line_bias + float(learned.get("line", 0.0)) * limit * 0.5 + _attention * limit)
	)
	var willingness := clampf(profile.aggression + _initiative * 0.25, 0.0, 1.0)
	state = "Атакует" if profile.aggression > 0.65 else "Держит темп"

	# Traffic perception: choose a free lane, otherwise follow at a safe headway.
	var traffic: Array = ctx.get("traffic", [])
	for other: Dictionary in traffic:
		if other.get("id", "") == profile.id or bool(other.get("finished", false)):
			continue
		var ahead := float(other["s"]) - s
		if ahead <= 0.0 or ahead > 8.0 + speed * headway * (1.0 - profile.aggression * 0.4):
			continue
		if absf(float(other["lateral"]) - lateral) > 2.1:
			continue
		var lane := _passing_lane(traffic, limit, float(other["lateral"]))
		if absf(lane) <= limit and absf(turn) < 0.25 and willingness > 0.3:
			line_target = lane
			state = "Обгоняет"
			# Wait until clear laterally, rather than driving through the leader.
			if absf(lateral - float(other["lateral"])) < 2.0:
				desired = minf(
					desired, maxf(0.0, float(other["speed"]) + (ahead - 6.0 * headway) * 0.8)
				)
		else:
			desired = minf(
				desired, maxf(0.0, float(other["speed"]) + (ahead - 6.0 * headway) * 0.7)
			)
			state = "Ждёт проход"

	# Exceeding the route's lateral grip costs speed/time. This is the observed
	# failure signal used by learning; it can make future driving MORE cautious.
	_risk_cooldown = maxf(0.0, _risk_cooldown - delta)
	var risky := absf(turn) > 0.035 and speed > safe_speed[idx] * 1.07
	if risky and _risk_cooldown <= 0.0:
		_recovery = 0.6 + (speed / maxf(safe_speed[idx], 1.0) - 1.0) * 2.0
		_risk_cooldown = 3.0
	if _recovery > 0.0:
		_recovery = maxf(0.0, _recovery - delta)
		desired = minf(desired, safe_speed[idx] * 0.65)
		line_target -= signf(turn) * minf(limit, 0.8)
		state = "Исправляет ошибку"

	var old_lateral := lateral
	lateral = move_toward(
		lateral, clampf(line_target, -limit, limit), delta * (0.7 + profile.aggression)
	)
	# Also clamp immediately when road width narrows.
	lateral = clampf(lateral, -limit, limit)
	lateral_speed = (lateral - old_lateral) / delta
	_braking = desired < speed - 0.3
	var old_speed := speed
	speed = move_toward(
		speed,
		maxf(0.0, desired),
		(
			(
				profile.brake
				if _braking
				else (
					profile.accel
					* clampf(1.0 + float(learned.get("throttle", 0.0)) * 0.25, 0.75, 1.25)
				)
			)
			* delta
		)
	)
	var advance := (old_speed + speed) * 0.5 * delta
	var remaining := maxf(0.0, float(ctx["finish_s"]) - s)
	var fraction := minf(1.0, remaining / maxf(advance, 0.0001))
	s += minf(advance, remaining)
	if idx < buckets.size():
		var key := buckets[idx]
		var observation: Dictionary = telemetry.get(
			key, {"seconds": 0.0, "risk_seconds": 0.0, "distance": 0.0}
		)
		observation["seconds"] += delta * fraction
		observation["distance"] += minf(advance, remaining)
		if risky or _recovery > 0.0:
			observation["risk_seconds"] += delta * fraction
		telemetry[key] = observation
	if s >= float(ctx["finish_s"]):
		finished = true
		finish_time = float(ctx["race_time"]) - delta * (1.0 - fraction)
		speed = 0.0
		state = "Финиш"
	apply_pose(delta)


func _passing_lane(traffic: Array, limit: float, leader_lateral: float) -> float:
	for candidate: float in [_preferred_side * limit, -_preferred_side * limit]:
		if absf(candidate - leader_lateral) < 2.2:
			continue
		var free := true
		for other: Dictionary in traffic:
			if other.get("id", "") == profile.id or bool(other.get("finished", false)):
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


func apply_pose(delta: float) -> void:
	if not is_inside_tree() or samples.is_empty() or not visible:
		return
	var route_length := float(samples.get("length", 0.0))
	var a := RouteAnalysis.point_at_distance(samples, clampf(s, 0.0, route_length))
	var b := RouteAnalysis.point_at_distance(samples, clampf(s + 1.0, 0.0, route_length))
	if a.distance_squared_to(b) < 0.0001:
		b = a + (a - RouteAnalysis.point_at_distance(samples, maxf(0.0, s - 1.0)))
	var forward := (b - a).normalized()
	if forward.length_squared() < 0.1:
		forward = Vector3.BACK
	var side := Vector3(forward.z, 0.0, -forward.x).normalized()
	var pos := a + side * lateral
	if surface_height.is_valid():
		pos.y = float(surface_height.call(pos.x, pos.z))
	# Game vehicles face +Z, unlike Node3D.look_at's default -Z.
	position = pos + Vector3.UP * 0.48
	basis = Basis.looking_at(forward, Vector3.UP, true)
	if _rig != null:
		var idx := clampi(int(s / step), 0, turns.size() - 1)
		_wheel_angle = lerpf(
			_wheel_angle, clampf(turns[idx] * 2.0, -0.5, 0.5), minf(delta * 8.0, 1.0)
		)
		(
			_rig
			. update_pose_and_fx(
				delta,
				{
					"valid": true,
					"pos": Vector3.ZERO,
					"quat": Quaternion.IDENTITY,
					"speed_mps": speed,
					"steer": _wheel_angle,
					"brake": 1.0 if _braking else 0.0,
				},
				self,
				_params,
				false
			)
		)
	if _label != null:
		_label.text = "%s · %s" % [profile.display_name, state]
