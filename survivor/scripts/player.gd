class_name Player
extends CharacterBody3D

## Игрок от первого лица. Всё настраивается в инспекторе сцены player.tscn:
## скорость, здоровье, чувствительность мыши, статы прокачки.
## Заклинания кастует SpellManager, игрок только двигается и получает урон.

signal health_changed(current: float, maximum: float)
signal xp_changed(current: int, needed: int, level: int)
signal leveled_up
signal died
signal damaged(amount: float)

@export_group("Движение")
@export var move_speed: float = 6.0
@export var acceleration: float = 10.0
@export var gravity: float = 20.0
@export var jump_velocity: float = 7.0
@export var mouse_sensitivity: float = 0.0025

@export_group("База")
@export var max_hp: float = 100.0
@export var armor: float = 0.0
@export var regen: float = 0.0
@export var magnet_radius: float = 4.0
@export var damage_mult: float = 1.0
@export var cooldown_mult: float = 1.0
@export var xp_mult: float = 1.0
@export var score_mult: float = 1.0

var hp: float = 100.0
var xp: int = 0
var level: int = 1
var xp_needed: int = 5
var pending_levels: int = 0
var alive: bool = true
var controls_locked: bool = false

@onready var head: Node3D = $Head
@onready var camera: Camera3D = $Head/Camera3D
@onready var view_model: Node3D = $Head/Camera3D/ViewModel

var _bob_time: float = 0.0
var _regen_accum: float = 0.0

func _ready() -> void:
	add_to_group("player")
	hp = max_hp
	health_changed.emit(hp, max_hp)
	xp_changed.emit(xp, xp_needed, level)
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func _unhandled_input(event: InputEvent) -> void:
	if not alive or controls_locked:
		return
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var motion := event as InputEventMouseMotion
		rotate_y(-motion.relative.x * mouse_sensitivity)
		head.rotate_x(-motion.relative.y * mouse_sensitivity)
		head.rotation.x = clampf(head.rotation.x, deg_to_rad(-85.0), deg_to_rad(85.0))

func _physics_process(delta: float) -> void:
	if not alive:
		return
	# Гравитация.
	if not is_on_floor():
		velocity.y -= gravity * delta
	elif Input.is_action_just_pressed("jump"):
		velocity.y = jump_velocity
	# Движение по WASD относительно взгляда.
	var input_dir := Vector2.ZERO
	if not controls_locked:
		input_dir = Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var wish_dir := (transform.basis * Vector3(input_dir.x, 0.0, input_dir.y)).normalized()
	var target := wish_dir * move_speed
	velocity.x = move_toward(velocity.x, target.x, acceleration * move_speed * delta)
	velocity.z = move_toward(velocity.z, target.z, acceleration * move_speed * delta)
	move_and_slide()
	# Покачивание камеры при беге.
	if wish_dir.length() > 0.1 and is_on_floor():
		_bob_time += delta * 9.0
		camera.position.y = sin(_bob_time) * 0.05
		view_model.position.y = -0.3 + sin(_bob_time) * 0.02
	# Регенерация.
	if regen > 0.0 and hp < max_hp:
		_regen_accum += regen * delta
		if _regen_accum >= 1.0:
			_heal(_regen_accum)
			_regen_accum = 0.0

func take_damage(amount: float) -> void:
	if not alive:
		return
	var reduced := maxf(amount - armor, 1.0)
	hp -= reduced
	damaged.emit(reduced)
	health_changed.emit(hp, max_hp)
	if hp <= 0.0:
		hp = 0.0
		alive = false
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		died.emit()

func _heal(amount: float) -> void:
	hp = minf(hp + amount, max_hp)
	health_changed.emit(hp, max_hp)

func gain_xp(amount: int) -> void:
	if not alive:
		return
	xp += amount
	while xp >= xp_needed:
		xp -= xp_needed
		level += 1
		pending_levels += 1
		xp_needed = int(round(xp_needed * 1.35)) + 2
		leveled_up.emit()
	xp_changed.emit(xp, xp_needed, level)

func apply_upgrade(upgrade: UpgradeData) -> void:
	match upgrade.stat:
		"max_hp":
			max_hp += upgrade.value
			_heal(upgrade.value)
		"move_speed":
			move_speed *= 1.0 + upgrade.value
		"damage_mult":
			damage_mult *= 1.0 + upgrade.value
		"cooldown_mult":
			cooldown_mult *= 1.0 - upgrade.value
		"xp_mult":
			xp_mult *= 1.0 + upgrade.value
		"magnet_radius":
			magnet_radius *= 1.0 + upgrade.value
		"armor":
			armor += upgrade.value
		"regen":
			regen += upgrade.value
		"score_mult":
			score_mult *= 1.0 + upgrade.value
	health_changed.emit(hp, max_hp)
	xp_changed.emit(xp, xp_needed, level)

func get_aim_direction() -> Vector3:
	return -camera.global_transform.basis.z

func get_aim_origin() -> Vector3:
	return camera.global_position
