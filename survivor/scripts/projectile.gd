class_name Projectile
extends Area3D

## Снаряд заклинания. Настраивается через SpellData в spell_manager:
## урон, скорость, пробитие, самонаведение, взрыв, горение, зоны.
## Цвет берётся из ресурса и красит шейдер magic_projectile.

var damage: float = 10.0
var speed: float = 22.0
var direction: Vector3 = Vector3.FORWARD
var pierce_left: int = 0
var homing_strength: float = 0.0
var target: Node3D = null
var aoe_radius: float = 0.0
var slow_factor: float = 0.0
var slow_duration: float = 0.0
var knockback: float = 0.0
var burn_dps: float = 0.0
var burn_duration: float = 0.0
var freeze_duration: float = 0.0
var zone_scene: PackedScene = null
var zone_duration: float = 0.0
var zone_dps: float = 0.0
var color: Color = Color.WHITE
var lifetime: float = 3.0

var _hit_ids: Array[int] = []
var _mat: ShaderMaterial

@onready var mesh: MeshInstance3D = $Mesh
@onready var light: OmniLight3D = $Light

func _ready() -> void:
	add_to_group("projectiles")
	body_entered.connect(_on_body_entered)
	# Уникальный материал, чтобы красить шейдер под заклинание.
	var mat := mesh.material_override as ShaderMaterial
	if mat != null:
		_mat = mat.duplicate() as ShaderMaterial
		mesh.material_override = _mat
	_apply_color()

func _apply_color() -> void:
	if _mat != null:
		_mat.set_shader_parameter("color_a", color)
		_mat.set_shader_parameter("color_b", color.lightened(0.5))
	light.light_color = color

func setup(spell: SpellData, level: int, damage_mult: float, from: Vector3,
		dir: Vector3, aim_target: Node3D) -> void:
	damage = spell.get_damage(level) * damage_mult
	speed = spell.projectile_speed
	direction = dir.normalized()
	pierce_left = spell.pierce
	homing_strength = spell.homing_strength
	target = aim_target
	aoe_radius = spell.get_aoe(level)
	slow_factor = spell.slow_factor
	slow_duration = spell.slow_duration
	knockback = spell.knockback
	burn_dps = spell.burn_dps
	burn_duration = spell.burn_duration
	freeze_duration = spell.freeze_duration
	zone_scene = spell.zone_scene
	zone_duration = spell.zone_duration
	zone_dps = spell.zone_dps * damage_mult
	color = spell.color
	lifetime = spell.projectile_lifetime
	global_position = from
	look_at(from + direction, Vector3.UP)

func _physics_process(delta: float) -> void:
	lifetime -= delta
	if lifetime <= 0.0:
		_explode()
		return
	# Самонаведение: подруливаем к цели.
	if homing_strength > 0.0 and is_instance_valid(target):
		var to_target: Vector3 = (target as Node3D).global_position + Vector3.UP * 0.8 - global_position
		if to_target.length() > 0.1:
			direction = direction.slerp(to_target.normalized(), clampf(homing_strength * delta, 0.0, 1.0))
			look_at(global_position + direction, Vector3.UP)
	global_position += direction * speed * delta
	# Вращение для красоты.
	mesh.rotate_y(delta * 6.0)

func _on_body_entered(body: Node3D) -> void:
	if body.is_in_group("enemies"):
		if body.get_instance_id() in _hit_ids:
			return
		_hit_ids.append(body.get_instance_id())
		_hit_enemy(body as Enemy)
		if pierce_left > 0:
			pierce_left -= 1
		else:
			_explode()
	elif body.is_in_group("world"):
		_explode()

func _hit_enemy(enemy: Enemy) -> void:
	if enemy == null or not enemy.alive:
		return
	enemy.take_hit(damage, global_position, knockback, slow_factor, slow_duration,
		burn_dps, burn_duration, freeze_duration)

func _explode() -> void:
	if aoe_radius > 0.0:
		for node in get_tree().get_nodes_in_group("enemies"):
			var enemy := node as Enemy
			if enemy == null or not enemy.alive:
				continue
			if enemy.global_position.distance_to(global_position) <= aoe_radius:
				_hit_enemy(enemy)
	# Зона на земле после попадания (лава, пар, болото...).
	if zone_scene != null and zone_duration > 0.0:
		var zone := zone_scene.instantiate() as AoeZone
		get_tree().current_scene.add_child(zone)
		zone.global_position = Vector3(global_position.x, 0.1, global_position.z)
		zone.setup(zone_dps, aoe_radius, slow_factor, slow_duration, freeze_duration,
			zone_duration, color)
	queue_free()
