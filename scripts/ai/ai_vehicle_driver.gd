## Physical executor: only pedals/steering during racing; no rail movement,
## velocity overrides, extra forces or grip bonuses. Teleports are explicit R-style rescues.
extends Node

const CarModels = preload("res://scripts/car_models.gd")
const Config = preload("res://data/rally_game_config.tres")
const Marks = preload("res://scripts/tire_marks.gd")

var car: RallyCar
var road_owner: Node3D
var target_point := Vector3.ZERO
var desired_speed := 0.0
var throttle_scale := 1.0
var active := false
var has_finished := false
var finish_point := Vector3.ZERO
var finish_forward := Vector3.BACK
var rescue_clear: Callable
var rescue_transform: Callable
var stuck_time := 0.0
var rescues := 0
var _steer := 0.0
var _throttle := 0.0
var _brake := 1.0
var _held := true
var _saved_velocity := Vector3.ZERO
var _saved_spin := Vector3.ZERO
var _ready_frame := 0
var _reversing := false
var _reverse_time := 0.0
var _maintenance_clock := 0.0
var _safety_clock := 0.0
var _safety_position := Vector3(INF, INF, INF)
var _ground_ready := false
var _streamer: Node
var _fall_position := Vector3(INF, INF, INF)
var _cached_fall_limit := -100.0


func build(profile: AiRivalProfile, owner_stage: Node3D, track: Resource, visuals: bool) -> void:
	road_owner = owner_stage
	process_mode = Node.PROCESS_MODE_PAUSABLE
	process_physics_priority = -10
	var vehicle := CarModels.vehicle(profile.vehicle_id)
	var path := vehicle.race_scene if vehicle != null else "res://scenes/rally_car.tscn"
	var scene := load(CarModels.scene_path(path)) as PackedScene
	if scene == null:
		push_error("AI vehicle scene unavailable: " + path)
		return
	car = scene.instantiate() as RallyCar
	car.external_control = true
	car.input_provider = self
	car.vehicle_id = profile.vehicle_id
	car.freeze = true
	# A registered vehicle's own stock setup, never the player's selected motor.
	if vehicle != null:
		var setups := vehicle.setups(Config)
		if not setups.is_empty():
			car.setup_override = setups[0].duplicate(true) as RallyCarSetup
	if car.setup_override != null:
		car.setup_override.body_color = profile.color
	car.visible = visuals
	if road_owner.has_method("s_fx"):
		car.fx = road_owner.call("s_fx")
		car.apply_impact_settings(
			road_owner.get("impact_fx_override"), road_owner.get("damage_visual_override")
		)
	car.prepare_external_visuals()
	add_child(car)
	if track != null:
		car.apply_track_grip(
			float(track.get("grip_scale")),
			float(track.get("rolling_resistance_scale")),
			float(track.get("offroad_grip"))
		)
	_streamer = road_owner.get("world_streamer") if "world_streamer" in road_owner else null
	var marks := Marks.new()
	marks.fx = car.fx_config().duplicate() as RallyFxProfile
	marks.fx.chunk_count = 2
	marks.fx.chunk_size = 64
	marks.fx.flush_interval = 0.15
	add_child(marks)
	car.tire_marks = marks
	car.reset_provider = _rescue_pose
	car.fall_limit_provider = _fall_limit


func reset(pose: Transform3D) -> void:
	active = false
	has_finished = false
	_held = true
	_saved_velocity = Vector3.ZERO
	_saved_spin = Vector3.ZERO
	_ready_frame = 0
	stuck_time = 0.0
	rescues = 0
	_reversing = false
	_reverse_time = 0.0
	_maintenance_clock = 0.0
	_safety_clock = 0.0
	_safety_position = Vector3(INF, INF, INF)
	_fall_position = Vector3(INF, INF, INF)
	_throttle = 0.0
	_brake = 1.0
	_steer = 0.0
	if is_instance_valid(car):
		car.freeze = true
		car.spawn_transform = pose
		car.restart_at_spawn()


func _physics_process(delta: float) -> void:
	if not is_instance_valid(car):
		return
	_maintenance_clock -= delta
	if _maintenance_clock <= 0.0:
		# Weather and cosmetic distance do not need 120 updates per car/second.
		_maintenance_clock = 0.25
		_sync_weather()
		var camera := get_viewport().get_camera_3d()
		var near := (
			camera != null
			and camera.global_position.distance_squared_to(car.global_position) < 4900.0
		)
		car.set_external_detail(near and not car.freeze)
	_safety_clock -= delta
	# Revalidate on motion as well as time: never reuse readiness after a rescue
	# or a fast edge crossing. Six-metre tolerance is inside the 18 m guard.
	if _safety_clock <= 0.0 or car.global_position.distance_squared_to(_safety_position) > 36.0:
		_safety_clock = 0.1
		_safety_position = car.global_position
		_ground_ready = (
			_streamer == null
			or bool(_streamer.call("is_area_ready", road_owner.to_local(car.global_position), 18.0))
		)
	var restarting := bool(road_owner.get("_restarting")) if "_restarting" in road_owner else false
	var hold := not active or restarting or not _ground_ready
	if hold:
		if not _held:
			_saved_velocity = car.linear_velocity
			_saved_spin = car.angular_velocity
		_held = true
		_ready_frame = 0
		car.freeze = true
		car.set_external_detail(false)
		_throttle = 0.0
		_brake = 1.0
		return
	if _held:
		# Newly built colliders must reach the physics server before release.
		if _ready_frame == 0:
			_ready_frame = Engine.get_physics_frames() + 2
		if Engine.get_physics_frames() < _ready_frame:
			return
		car.freeze = false
		car.linear_velocity = _saved_velocity
		car.angular_velocity = _saved_spin
		_held = false
	var forward_speed := car.linear_velocity.dot(car.global_basis.z.normalized())
	var flat_speed := Vector2(car.linear_velocity.x, car.linear_velocity.z).length()
	if has_finished:
		# Clear the line under engine power before braking; never freeze a solid
		# finisher on the racing line. This also runs after manager completion.
		var beyond := (car.global_position - finish_point).dot(finish_forward)
		target_point = finish_point + finish_forward * maxf(28.0, beyond + 10.0)
	var local_target := (
		car.global_basis.orthonormalized().inverse() * (target_point - car.global_position)
	)
	var angle := atan2(local_target.x, local_target.z)
	var aim := clampf(angle * 1.6 - car.angular_velocity.y * 0.18, -1.0, 1.0)
	_steer = move_toward(_steer, aim, delta * 2.5)
	var wanted := desired_speed
	if has_finished:
		wanted = 6.0 if (car.global_position - finish_point).dot(finish_forward) < 18.0 else 0.0
	if absf(angle) > 0.65:
		wanted = minf(wanted, 6.0)
	var error := wanted - maxf(0.0, forward_speed)
	_throttle = clampf(error * 0.32, 0.0, throttle_scale)
	_brake = clampf(-error * 0.22, 0.0, 1.0)
	if wanted < 0.1:
		_throttle = 0.0
		_brake = 1.0
	stuck_time = (
		stuck_time + delta
		if desired_speed > 0.5 and flat_speed < 1.2
		else maxf(0.0, stuck_time - delta * 2.0)
	)
	if desired_speed < 0.1:
		_reversing = false
		stuck_time = 0.0
	# Back out under engine torque, then stop before selecting D again.
	if stuck_time > 3.0 and stuck_time < 6.0 and not _reversing:
		_reversing = true
		_reverse_time = 0.0
	if _reversing:
		_reverse_time += delta
		_throttle = 0.0
		_brake = 1.0
		if _reverse_time < 2.0:
			if flat_speed < 1.0:
				car._select_gear(-1)
			if car.current_gear == -1:
				_throttle = 0.45
				_brake = 0.0
				_steer = -aim
		elif flat_speed < 1.0:
			car._select_gear(1)
			_reversing = car.current_gear < 1
	if stuck_time > 12.0 and rescue_transform.is_valid():
		var pose: Transform3D = rescue_transform.call()
		if not rescue_clear.is_valid() or bool(rescue_clear.call(pose.origin)):
			car.reset_to_spawn()
			stuck_time = 0.0
			_reversing = false


func _rescue_pose() -> Transform3D:
	if rescue_transform.is_valid():
		rescues += 1
		return rescue_transform.call()
	return car.spawn_transform


func _fall_limit() -> float:
	# Ground height is expensive on procedural stages. Cache spatially, not by
	# wheel/frame. A teleport always invalidates it; the 25 m safety depth stays.
	if car.global_position.distance_squared_to(_fall_position) > 16.0:
		_fall_position = car.global_position
		if road_owner.has_method("height_at"):
			var p := road_owner.to_local(car.global_position)
			_cached_fall_limit = (
				road_owner
				. to_global(Vector3(p.x, float(road_owner.call("height_at", p.x, p.z)) - 25.0, p.z))
				. y
			)
	return _cached_fall_limit


func _sync_weather() -> void:
	if not road_owner.has_method("_precipitation_levels"):
		return
	var precipitation: Vector2 = road_owner.call("_precipitation_levels")
	car.set_precipitation(precipitation.x, precipitation.y)
	car.tire_marks.set("wetness", road_owner.call("_weather_wetness"))
	car.tire_marks.set("snow_cover", road_owner.call("_weather_snow_cover"))
	car.tire_marks.set("road_surface", road_owner.get("track").get("surface_name"))


func get_throttle_input() -> float:
	return _throttle


func get_brake_input() -> float:
	return _brake


func get_steering_input() -> float:
	return _steer


func get_handbrake_input() -> float:
	return 0.0


func get_clutch_input() -> float:
	return 0.0
