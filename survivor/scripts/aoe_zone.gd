class_name AoeZone
extends Area3D

## Зона на земле: лава, пар, болото, морозный туман. Тикает урон,
## накладывает замедление/заморозку, живёт zone_duration секунд.
## Визуал — шейдер magic_ground, цвет задаётся заклинанием.

var damage_per_sec: float = 0.0
var radius: float = 3.0
var slow_factor: float = 0.0
var slow_duration: float = 0.0
var freeze_duration: float = 0.0
var duration: float = 3.0
var color: Color = Color.WHITE

var _inside: Array[Enemy] = []
var _time_left: float = 0.0
var _tick: float = 0.0

@onready var mesh: MeshInstance3D = $Mesh
@onready var collision: CollisionShape3D = $CollisionShape3D

func _ready() -> void:
	add_to_group("zones")
	body_entered.connect(_on_body_entered)
	body_exited.connect(_on_body_exited)
	_time_left = duration
	# Масштаб под радиус: базовая форма радиуса 1.
	mesh.scale = Vector3(radius, 1.0, radius)
	collision.scale = Vector3(radius, 1.0, radius)
	var mat := mesh.material_override as ShaderMaterial
	if mat != null:
		var copy := mat.duplicate() as ShaderMaterial
		copy.set_shader_parameter("color_a", color)
		copy.set_shader_parameter("color_b", color.darkened(0.45))
		mesh.material_override = copy

func setup(dps: float, zone_radius: float, zone_slow: float, zone_slow_dur: float,
		zone_freeze: float, zone_duration: float, zone_color: Color) -> void:
	damage_per_sec = dps
	radius = maxf(zone_radius, 0.5)
	slow_factor = zone_slow
	slow_duration = zone_slow_dur
	freeze_duration = zone_freeze
	duration = zone_duration
	color = zone_color
	_time_left = duration
	_apply()

func _process(delta: float) -> void:
	_time_left -= delta
	# Затухание в конце жизни.
	var mat := mesh.material_override as ShaderMaterial
	if mat != null:
		mat.set_shader_parameter("fade", clampf(_time_left / 0.5, 0.0, 1.0))
	if _time_left <= 0.0:
		queue_free()
		return
	_tick += delta
	if _tick >= 0.25:
		_tick = 0.0
		for enemy in _inside:
			if not is_instance_valid(enemy) or not enemy.alive:
				continue
			if damage_per_sec > 0.0:
				enemy.take_hit(damage_per_sec * 0.25, global_position, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0)
			if slow_factor > 0.0:
				enemy.apply_slow(slow_factor, slow_duration + 0.3)
			if freeze_duration > 0.0:
				enemy.apply_freeze(freeze_duration * 0.25)

func _on_body_entered(body: Node3D) -> void:
	if body is Enemy and not (body as Enemy) in _inside:
		_inside.append(body as Enemy)

func _on_body_exited(body: Node3D) -> void:
	_inside.erase(body as Enemy)
