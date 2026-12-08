## Rinslet Walker — штурман на соседнем сиденье.
##
## Узел ставится на `RallyCockpit/Seats/CoDriverBucketSeat`: glTF-модель
## (`girls/Rinslet Walker/rinslet_rigged.glb`) собрана в позу посадки, поэтому
## персонаж сидит в кресле сразу, без единого кадра анимации. Скелет —
## 20 костей (humanoid: Hips/Spine/Chest/Neck/Head, руки, ноги), веса и поза
## считаются `tools/rig/rinslet_rig.py`.
##
## Модель загружается кодом, а не ext_resource в tscn: если импорт glb вдруг
## сломан, сцена не сыплет «referenced non-existent resource», а тихо
## подменяет rig_glb статичным фолбэком (rinslet_seated_mesh.bin — те же
## вершины в позе посадки, без скелета и клипа).
##
## Живость даётся двумя слоями, которые не конфликтуют:
## 1) импортированный клип `SeatedIdle` (дыхание/микрокачивание костей), если
##    Godot его принёс и AnimationPlayer найден;
## 2) реакции на вождение: крен кузова в повороте и «подбор» при торможении —
##    они вращают/сдвигают весь Rig-узел, а не кости, поэтому не спорят с
##    клипом и работают даже без него.
##
## Путь `Rig` фиксированный, чтобы тест `tests/rinslet_rig.gd` проверял позу
## без запуска игры. В редакторе скрипт показывает ту же модель в кресле.
@tool
class_name RallyRinsletPassenger
extends Node3D

const RIG_ROOT := "Rig"
const IDLE_CLIP := "SeatedIdle"
const RIG_GLB := "res://girls/Rinslet Walker/rinslet_rigged.glb"
const STATIC_JSON := "res://girls/Rinslet Walker/rinslet_seated_mesh.json"
const STATIC_BIN := "res://girls/Rinslet Walker/rinslet_seated_mesh.bin"
const TEXTURE_DIR := "res://girls/Rinslet Walker/textures/"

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
var _static_fallback: bool = false


func _ready() -> void:
	_ensure_rig()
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
	if skeleton == null and not _static_fallback:
		push_warning("RallyRinsletPassenger: в %s нет Skeleton3D" % get_path())
	if rig != null:
		_rig_base_position = rig.position
	animation_player = _find_animation_player()
	# В редакторе оставляем позу посадки неподвижной и просто показываем модель.
	# Idle и реакции на руль/тормоз нужны только в запущенном заезде.
	if animation_player != null and not Engine.is_editor_hint():
		var clip := _pick_idle_clip(animation_player)
		if clip != "":
			animation_player.play(clip)
			animation_player.seek(0.0, true)
	_car = _find_car()
	set_process(not Engine.is_editor_hint())


## Поднимает модель штурмана, если её ещё нет: сначала импортированный
## rig_glb (скелет + SeatedIdle), затем статичный фолбэк из bin/json.
func _ensure_rig() -> void:
	if find_child(RIG_ROOT, true, false) != null:
		return
	var scene := _load_rig_scene()
	if scene != null:
		var inst := scene.instantiate()
		inst.name = RIG_ROOT
		add_child(inst)
		return
	var fallback := _build_static_rig()
	if fallback != null:
		fallback.name = RIG_ROOT
		_static_fallback = true
		add_child(fallback)


## Загружает rig_glb только когда его импорт завершился: без готового .scn
## load() плодит ошибки в консоль, а мы тихо подменяем модель фолбэком.
func _load_rig_scene() -> PackedScene:
	var dest := _import_dest(RIG_GLB)
	if dest != "" and not FileAccess.file_exists(dest):
		return null
	return load(RIG_GLB) as PackedScene


## Путь к результату импорта (res://.godot/imported/...) из файла .import.
func _import_dest(source: String) -> String:
	var f := FileAccess.open(source + ".import", FileAccess.READ)
	if f == null:
		return ""
	for line in f.get_as_text().split("\n"):
		if line.begins_with("path=\""):
			return line.trim_prefix("path=\"").trim_suffix("\"")
	return ""


## Статичный фолбэк: ArrayMesh из rinslet_seated_mesh.bin — те же вершины,
## что в glb (поза посадки уже запечена), но без скелета и анимации.
func _build_static_rig() -> Node3D:
	if not FileAccess.file_exists(STATIC_JSON) or not FileAccess.file_exists(STATIC_BIN):
		return null
	var meta: Variant = JSON.parse_string(FileAccess.get_file_as_string(STATIC_JSON))
	if not (meta is Dictionary):
		return null
	var mesh := _mesh_from_meta(meta as Dictionary)
	if mesh == null:
		return null
	var root := Node3D.new()
	var body := MeshInstance3D.new()
	body.name = "RinsletWalkerBody"
	body.mesh = mesh
	root.add_child(body)
	return root


func _mesh_from_meta(meta: Dictionary) -> ArrayMesh:
	var blob := FileAccess.get_file_as_bytes(STATIC_BIN)
	var n := int(meta.get("vertex_count", 0))
	if n <= 0 or blob.size() < n * 24:
		return null
	var pos := _read_floats(blob, int(meta["positions"]["offset"]), n * 3)
	var nrm := _read_floats(blob, int(meta["normals"]["offset"]), n * 3)
	var uvs := _read_floats(blob, int(meta["uvs"]["offset"]), n * 2)
	if pos.size() != n * 3 or nrm.size() != n * 3 or uvs.size() != n * 2:
		return null
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uv_arr := PackedVector2Array()
	verts.resize(n)
	norms.resize(n)
	uv_arr.resize(n)
	for i in n:
		verts[i] = Vector3(pos[i * 3], pos[i * 3 + 1], pos[i * 3 + 2])
		norms[i] = Vector3(nrm[i * 3], nrm[i * 3 + 1], nrm[i * 3 + 2])
		uv_arr[i] = Vector2(uvs[i * 2], uvs[i * 2 + 1])
	var mesh := ArrayMesh.new()
	var surfaces: Array = meta.get("surfaces", [])
	for s: Dictionary in surfaces:
		var idx := _read_ints(blob, int(s["byte_offset"]), int(s["index_count"]))
		if idx.is_empty():
			continue
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_NORMAL] = norms
		arrays[Mesh.ARRAY_TEX_UV] = uv_arr
		arrays[Mesh.ARRAY_INDEX] = idx
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var mat := StandardMaterial3D.new()
		# В glb материалы doubleSided — повторяем для фолбэка.
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
		var tex_name := String(s.get("texture", ""))
		if tex_name != "":
			var tex := load(TEXTURE_DIR + tex_name) as Texture2D
			if tex != null:
				mat.albedo_texture = tex
		mesh.surface_set_material(mesh.get_surface_count() - 1, mat)
	return mesh if mesh.get_surface_count() > 0 else null


func _read_floats(blob: PackedByteArray, byte_offset: int, count: int) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	if byte_offset < 0 or byte_offset + count * 4 > blob.size():
		return out
	var peer := StreamPeerBuffer.new()
	peer.data_array = blob.slice(byte_offset, byte_offset + count * 4)
	out.resize(count)
	for i in count:
		out[i] = peer.get_float()
	return out


func _read_ints(blob: PackedByteArray, byte_offset: int, count: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	if byte_offset < 0 or byte_offset + count * 4 > blob.size():
		return out
	var peer := StreamPeerBuffer.new()
	peer.data_array = blob.slice(byte_offset, byte_offset + count * 4)
	out.resize(count)
	for i in count:
		out[i] = peer.get_32()
	return out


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
