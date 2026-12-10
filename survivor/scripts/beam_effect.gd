class_name BeamEffect
extends Node3D

## Луч цепной молнии: тонкий бокс с шейдером magic_beam,
## растягивается между двумя точками и гаснет за долю секунды.

@export var life_time: float = 0.18

var _time_left: float = 0.0

@onready var mesh: MeshInstance3D = $Mesh

func _ready() -> void:
	_time_left = life_time

func setup(from: Vector3, to: Vector3, color: Color) -> void:
	if from.distance_to(to) < 0.1:
		return
	global_position = (from + to) * 0.5
	look_at(to, Vector3.UP)
	mesh.scale = Vector3(1.0, 1.0, from.distance_to(to))
	var mat := mesh.material_override as ShaderMaterial
	if mat != null:
		var copy := mat.duplicate() as ShaderMaterial
		copy.set_shader_parameter("color_a", color)
		copy.set_shader_parameter("color_b", color.lightened(0.6))
		mesh.material_override = copy

func _process(delta: float) -> void:
	_time_left -= delta
	var mat := mesh.material_override as ShaderMaterial
	if mat != null:
		mat.set_shader_parameter("fade", clampf(_time_left / life_time, 0.0, 1.0))
	if _time_left <= 0.0:
		queue_free()
