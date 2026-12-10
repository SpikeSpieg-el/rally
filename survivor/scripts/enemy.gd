class_name Enemy
extends CharacterBody3D

## Враг: преследует игрока, расталкивает соседей (контроль толпы),
## получает урон, замедление, заморозку, горение и отбрасывание.
## Тип врага задаётся ресурсом EnemyData — сцена одна на всех.

signal died(enemy: Enemy)

@export var data: EnemyData
@export var gravity: float = 20.0
@export var separation_radius: float = 1.2
@export var separation_strength: float = 4.0

var hp: float = 30.0
var max_hp: float = 30.0
var alive: bool = true

var _slow_factor: float = 0.0
var _slow_time: float = 0.0
var _freeze_time: float = 0.0
var _burn_dps: float = 0.0
var _burn_time: float = 0.0
var _knockback: Vector3 = Vector3.ZERO
var _attack_timer: float = 0.0
var _separation: Vector3 = Vector3.ZERO
var _separation_timer: float = 0.0
var _flash_time: float = 0.0

@onready var body_mesh: MeshInstance3D = $Body
@onready var eye_l: MeshInstance3D = $EyeL
@onready var eye_r: MeshInstance3D = $EyeR
@onready var collision: CollisionShape3D = $CollisionShape3D

var _body_material: StandardMaterial3D

func _ready() -> void:
	add_to_group("enemies")
	if data == null:
		data = EnemyData.new()
	max_hp = data.max_hp
	hp = max_hp
	# Внешний вид из ресурса.
	_body_material = (body_mesh.material_override as StandardMaterial3D).duplicate() as StandardMaterial3D
	_body_material.albedo_color = data.color
	body_mesh.material_override = _body_material
	body_mesh.scale = Vector3.ONE * data.body_scale
	collision.scale = Vector3.ONE * data.body_scale
	for eye in [eye_l, eye_r]:
		var mat := (eye.material_override as StandardMaterial3D).duplicate() as StandardMaterial3D
		mat.albedo_color = data.eye_color
		mat.emission = data.eye_color
		eye.material_override = mat
	# Элита/босс светятся сильнее.
	if data.is_elite or data.is_boss:
		_body_material.emission_enabled = true
		_body_material.emission = data.color
		_body_material.emission_energy_multiplier = 0.6

func _physics_process(delta: float) -> void:
	if not alive:
		return
	# Таймеры статусов.
	_slow_time = maxf(_slow_time - delta, 0.0)
	if _slow_time <= 0.0:
		_slow_factor = 0.0
	_freeze_time = maxf(_freeze_time - delta, 0.0)
	_burn_time = maxf(_burn_time - delta, 0.0)
	if _burn_time > 0.0 and _burn_dps > 0.0:
		_damage(_burn_dps * delta, false)
		if not alive:
			return
	# Вспышка попадания.
	if _flash_time > 0.0:
		_flash_time -= delta
		_body_material.emission_energy_multiplier = 0.6 + _flash_time * 8.0
		if _flash_time <= 0.0:
			# Возвращаем обычное свечение (элита/босс светятся цветом тела).
			if data.is_elite or data.is_boss:
				_body_material.emission = data.color
				_body_material.emission_energy_multiplier = 0.6
			else:
				_body_material.emission_enabled = false
	# Гравитация.
	if not is_on_floor():
		velocity.y -= gravity * delta
	else:
		velocity.y = -1.0
	var player := get_tree().get_first_node_in_group("player") as Node3D
	if player == null:
		return
	var to_player: Vector3 = player.global_position - global_position
	to_player.y = 0.0
	var dist := to_player.length()
	var dir := to_player.normalized() if dist > 0.01 else Vector3.ZERO
	# Разворот к игроку.
	if dist > 0.1:
		look_at(Vector3(player.global_position.x, global_position.y, player.global_position.z), Vector3.UP)
	# Контроль толпы: раз в 0.15 с считаем отталкивание от соседей.
	_separation_timer -= delta
	if _separation_timer <= 0.0:
		_separation_timer = 0.15
		_separation = Vector3.ZERO
		for other in get_tree().get_nodes_in_group("enemies"):
			if other == self or not (other is Node3D):
				continue
			var away: Vector3 = global_position - (other as Node3D).global_position
			away.y = 0.0
			var d := away.length()
			if d > 0.01 and d < separation_radius:
				_separation += away.normalized() * (1.0 - d / separation_radius)
	var speed := data.speed * (1.0 - _slow_factor)
	if _freeze_time > 0.0:
		speed = 0.0
	var wish := (dir * speed + _separation * separation_strength * speed * 0.5)
	# Отбрасывание затухает.
	_knockback = _knockback.move_toward(Vector3.ZERO, 30.0 * delta)
	velocity.x = wish.x + _knockback.x
	velocity.z = wish.z + _knockback.z
	move_and_slide()
	# Атака игрока по дистанции.
	_attack_timer -= delta
	if dist <= data.attack_range and _attack_timer <= 0.0:
		_attack_timer = data.attack_cooldown
		var p := player as Player
		if p != null:
			p.take_damage(data.damage)

func _damage(amount: float, flash: bool) -> void:
	hp -= amount
	if flash:
		_flash_time = 0.12
		_body_material.emission_enabled = true
		_body_material.emission = Color.WHITE
		_body_material.emission_energy_multiplier = 2.0
	if hp <= 0.0 and alive:
		alive = false
		died.emit(self)
		queue_free()

func take_hit(amount: float, from_position: Vector3, knockback_force: float,
		slow_factor: float, slow_duration: float, burn_dps: float, burn_duration: float,
		freeze_duration: float) -> void:
	if not alive:
		return
	_damage(amount, true)
	if not alive:
		return
	if knockback_force > 0.0:
		var away: Vector3 = global_position - from_position
		away.y = 0.0
		if away.length() > 0.01:
			_knockback += away.normalized() * knockback_force * (1.0 - data.knockback_resist)
	if slow_factor > 0.0:
		_slow_factor = maxf(_slow_factor, slow_factor)
		_slow_time = maxf(_slow_time, slow_duration)
	if burn_dps > 0.0:
		_burn_dps = maxf(_burn_dps, burn_dps)
		_burn_time = maxf(_burn_time, burn_duration)
	if freeze_duration > 0.0:
		_freeze_time = maxf(_freeze_time, freeze_duration)

func apply_slow(factor: float, duration: float) -> void:
	_slow_factor = maxf(_slow_factor, factor)
	_slow_time = maxf(_slow_time, duration)

func apply_freeze(duration: float) -> void:
	_freeze_time = maxf(_freeze_time, duration)

func apply_burn(dps: float, duration: float) -> void:
	_burn_dps = maxf(_burn_dps, dps)
	_burn_time = maxf(_burn_time, duration)

func apply_knockback(from_position: Vector3, force: float) -> void:
	var away: Vector3 = global_position - from_position
	away.y = 0.0
	if away.length() > 0.01:
		_knockback += away.normalized() * force * (1.0 - data.knockback_resist)

func hp_ratio() -> float:
	return clampf(hp / maxf(max_hp, 1.0), 0.0, 1.0)
