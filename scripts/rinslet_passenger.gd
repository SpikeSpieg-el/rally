## Rinslet Walker — штурман на соседнем сиденье.
##
## Узел ставится на `RallyCockpit/Seats/CoDriverBucketSeat`: glTF-модель
## (`girls/Rinslet Walker/rinslet_rigged.glb`) собрана в позу посадки, поэтому
## персонаж сидит в кресле сразу, без единого кадра анимации. Скелет —
## 20 костей (humanoid: Hips/Spine/Chest/Neck/Head, руки, ноги), веса и поза
## считаются `tools/rig/rinslet_rig.py`.
##
## Живость даётся двумя слоями, которые не конфликтуют:
## 1) импортированный клип `SeatedIdle` (дыхание/микрокачивание костей), если
##    Godot его принёс и AnimationPlayer найден;
## 2) реакции на вождение: крен кузова в повороте и «подбор» при торможении —
##    они вращают/сдвигают весь Rig-узел, а не кости, поэтому не спорят с
##    клипом и работают даже без него.
##
## Путь `Rig` фиксированный, чтобы тест `tests/rinslet_rig.gd` проверял позу
## без запуска игры.
class_name RallyRinsletPassenger
extends Node3D

const RIG_ROOT := "Rig"
const IDLE_CLIP := "SeatedIdle"

## Крен кузова в повороте (градусы на единицу руля).
@export var lean_degrees: float = 4.0
## «Подбор» при торможении: насколько корпус уходит назад, метры.
@export var brace_offset: float = 0.02
## Покачивание в такт дыханию, градусы (слой поверх клипа).
@export var breathe_degrees: float = 0.8
@export var breathe_speed: float = 0.9
@export var smoothing: float = 5.0

var skeleton: Skeleton3D = null
var rig: Node3D = null
var animation_player: AnimationPlayer = null

var _time: float = 0.0
var _lean: float = 0.0
var _brace: float = 0.0
var _rig_base_position: Vector3 = Vector3.ZERO
var _car: Node = null


func _ready() -> void:
	rig = find_child(RIG_ROOT, true, false) as Node3D
	if rig is Skeleton3D:
		# Если Godot «схлопнул» инстанс до скелета, крен/idle применяем к
		# самому узлу штурмана, иначе сломаем позу костей.
		rig = null
	if rig == null:
		rig = find_child("RinsletWalkerRig", true, false) as Node3D
		if rig is Skeleton3D:
			rig = null
	if rig == null:
		rig = self
	skeleton = _find_skeleton()
	if skeleton == null:
		push_warning("RallyRinsletPassenger: в %s нет Skeleton3D" % get_path())
	if rig != null:
		_rig_base_position = rig.position
	animation_player = _find_animation_player()
	if animation_player != null:
		var clip := _pick_idle_clip(animation_player)
		if clip != "":
			animation_player.play(clip)
			animation_player.seek(0.0, true)
	_car = _find_car()
	set_process(true)


## Godot называет Skeleton3D по имени скина, поэтому ищем по типу, а не по имени.
func _find_skeleton() -> Skeleton3D:
	var own := find_child("Skeleton3D", true, false) as Skeleton3D
	if own != null:
		return own
	for child in find_children("*", "Skeleton3D", true, false):
		return child as Skeleton3D
	return null


func _find_animation_player() -> AnimationPlayer:
	var player := find_child("AnimationPlayer", true, false) as AnimationPlayer
	if player != null:
		return player
	# Godot может назвать узел иначе — ищем по наличию клипа.
	for child in find_children("*", "AnimationPlayer", true, false):
		return child as AnimationPlayer
	return null


func _pick_idle_clip(player: AnimationPlayer) -> String:
	if player.has_animation(IDLE_CLIP):
		return IDLE_CLIP
	var names := player.get_animation_list()
	return names[0] if names.size() > 0 else ""


func _find_car() -> Node:
	var node: Node = get_parent()
	while node != null:
		if "camera_mode" in node and "current_rpm" in node:
			return node
		node = node.get_parent()
	return null


func _process(delta: float) -> void:
	_time += delta
	var target_lean := 0.0
	var target_brace := 0.0
	if is_instance_valid(_car):
		var steering := float(_car.get("true_steering_amount")) if "true_steering_amount" in _car else 0.0
		var brake := float(_car.get("brake_amount")) if "brake_amount" in _car else 0.0
		var accel := float(_car.get("throttle_amount")) if "throttle_amount" in _car else 0.0
		# В повороте напарницу валит в ту же сторону, что и кузов, но мягче.
		target_lean = steering * lean_degrees
		# Торможение — корпус назад, разгон — чуть вперёд.
		target_brace = (brake - accel * 0.4) * brace_offset
	var w: float = 1.0 - exp(-smoothing * delta)
	_lean = lerpf(_lean, target_lean, w)
	_brace = lerpf(_brace, target_brace, w)
	if rig == null:
		return
	# Слой вождения — на всём узле: не конфликтует с костным клипом.
	var breathe := deg_to_rad(breathe_degrees) * sin(_time * TAU * breathe_speed)
	rig.rotation.z = deg_to_rad(_lean) + breathe
	rig.position = _rig_base_position + Vector3(0.0, 0.0, -_brace)


## Голова в локальных координатах кресла — для тестов и отладки позы.
func head_pose_position() -> Vector3:
	if skeleton == null:
		return Vector3.ZERO
	return skeleton.get_bone_pose_position(skeleton.find_bone("Head"))


## Кости, которые обязана содержать модель (проверяется тестом).
static func required_bones() -> PackedStringArray:
	return PackedStringArray([
		"Root", "Hips", "Spine", "Chest", "Neck", "Head",
		"LeftShoulder", "LeftUpperArm", "LeftLowerArm", "LeftHand",
		"RightShoulder", "RightUpperArm", "RightLowerArm", "RightHand",
		"LeftUpperLeg", "LeftLowerLeg", "LeftFoot",
		"RightUpperLeg", "RightLowerLeg", "RightFoot",
	])
