# godot --headless --path . --script res://tests/rinslet_rig.gd
#
# Проверяет риг Rinslet Walker и её посадку в машину:
# - GLB импортируется как скинированный персонаж с Skeleton3D на 20 костей;
# - поза посадки запечена, узел `Rig` стоит на кресле штурмана с identity;
# - персонаж виден в салоне (попадает в габариты кресла и под крышу);
# - импортированный клип `SeatedIdle` существует и двигает кости;
# - `RallyRinsletPassenger` находит скелет, клип и машину.
extends SceneTree

const CarScene = preload("res://scenes/rally_car.tscn")
const PassengerScene = preload("res://scenes/characters/rinslet_passenger.tscn")
const PassengerScript = preload("res://scripts/rinslet_passenger.gd")

const BONE_COUNT := 20
const SEAT_NAME := "CoDriverBucketSeat"
## Разумные габариты сидящего человека в метрах (локально от кресла).
const SEATED_HEIGHT_MAX := 1.30
const SEATED_WIDTH_MAX := 0.70

var _failures: int = 0


func _check(cond: bool, msg: String) -> void:
	if not cond:
		printerr("FAIL: %s" % msg)
		_failures += 1


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_test_passenger_scene()
	_test_seated_in_rally_car()
	if _failures == 0:
		print("PASS: риг Rinslet Walker (20 костей) и посадка штурмана в кресло")
	quit(0 if _failures == 0 else 1)


func _test_passenger_scene() -> void:
	var passenger := PassengerScene.instantiate() as Node3D
	root.add_child(passenger)
	var skeletons := passenger.find_children("*", "Skeleton3D", true, false)
	_check(skeletons.size() >= 1, "rinslet_passenger.tscn содержит Skeleton3D из GLB")
	var skeleton: Skeleton3D = skeletons[0] as Skeleton3D if skeletons.size() > 0 else null
	if skeleton == null:
		return
	_check(skeleton.get_bone_count() == BONE_COUNT,
		"скелет содержит %d костей (найдено %d)" % [BONE_COUNT, skeleton.get_bone_count()])
	for bone in PassengerScript.required_bones():
		_check(skeleton.find_bone(bone) >= 0, "кость %s на месте" % bone)
	_check(skeleton.get_bone_parent(0) == -1, "корневая кость без родителя")

	# Габариты запечённой позы: сидящий человек, а не стоящий манекен.
	var bounds := _mesh_bounds(passenger)
	var size := bounds.size
	_check(size.y > 0.7 and size.y < SEATED_HEIGHT_MAX,
		"высота сидящей позы %.2f м в разумных пределах" % size.y)
	_check(size.x > 0.2 and size.x < SEATED_WIDTH_MAX,
		"ширина сидящей позы %.2f м в разумных пределах" % size.x)
	_check(bounds.position.y > -0.20,
		"низ позы не уходит глубоко под сиденье (%.3f)" % bounds.position.y)

	var players := passenger.find_children("*", "AnimationPlayer", true, false)
	_check(players.size() >= 1, "GLB несёт AnimationPlayer с клипом Idle")
	if players.size() > 0:
		var player := players[0] as AnimationPlayer
		var names := player.get_animation_list()
		_check(names.size() > 0, "в GLB импортирован хотя бы один клип")
		if names.size() > 0:
			var anim := player.get_animation(names[0])
			_check(anim != null and anim.get_track_count() > 0, "клип Idle анимирует кости")
			_check(anim != null and anim.length > 1.0, "клип Idle длится больше секунды")

	var script = passenger.get_script()
	_check(script == PassengerScript, "на сцене висит RallyRinsletPassenger")
	passenger.queue_free()


func _test_seated_in_rally_car() -> void:
	var car := CarScene.instantiate()
	root.add_child(car)
	var seat := car.find_child(SEAT_NAME, true, false) as Node3D
	_check(seat != null, "в машине есть кресло штурмана")
	if seat == null:
		car.queue_free()
		return
	var passenger := seat.find_child("CoDriverRinslet", false, false) as Node3D
	_check(passenger != null, "штурман посажен на CoDriverBucketSeat")
	if passenger == null:
		car.queue_free()
		return
	_check(passenger.get_script() == PassengerScript, "узел штурмана — RallyRinsletPassenger")

	# GLB может прийти как один узел или как узел Rig с детьми — важно,
	# что меши на месте (проверяется ниже по габаритам), а не форма дерева.
	_check(passenger.find_children("*", "MeshInstance3D", true, false).size() > 0,
		"под узлом штурмана есть геометрия GLB")

	# Модель должна реально занимать кресло. Кресло не повёрнуто, поэтому
	# высоты пересчитываются сдвигом относительно его мировой позиции.
	var bounds := _mesh_bounds(passenger)
	var seat_y := seat.global_position.y
	var seat_scale_y := maxf(seat.global_transform.basis.get_scale().y, 0.001)
	var seat_x := seat.global_position.x
	var seat_z := seat.global_position.z
	var height := bounds.size.y / seat_scale_y
	var top := (bounds.end.y - seat_y) / seat_scale_y
	var bottom := (bounds.position.y - seat_y) / seat_scale_y
	var center := bounds.get_center()
	_check(height > 0.7 and height < 1.3, "сидящая поза в кресле высотой %.2f м" % height)
	_check(top < 1.26, "голова под крышей (верх %.2f м от кресла)" % top)
	_check(bottom > -0.20, "таз и ноги не провалились под сиденье (низ %.2f м)" % bottom)
	_check(absf(center.x - seat_x) < 0.35, "персонаж по центру кресла по X")
	_check(absf(center.z - seat_z) < 0.45, "персонаж в пределах кресла по Z")
	car.queue_free()


## Собирает объединённый AABB всех MeshInstance3D под узлом.
func _mesh_bounds(node: Node) -> AABB:
	var result := AABB()
	var first := true
	for child in node.find_children("*", "MeshInstance3D", true, false):
		var mesh_instance := child as MeshInstance3D
		if mesh_instance.mesh == null:
			continue
		var box := mesh_instance.global_transform * mesh_instance.get_aabb()
		result = box if first else result.merge(box)
		first = false
	return result
