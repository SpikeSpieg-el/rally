class_name XpGem
extends Area3D

## Гем опыта: падает с врага, притягивается к игроку в радиусе магнита
## и даёт опыт. Значение и радиус настраиваются в инспекторе сцены.

@export var xp_value: int = 1
@export var magnet_speed: float = 14.0
@export var collect_distance: float = 1.0
@export var lifetime: float = 60.0

var _time_left: float = 0.0
var _velocity: Vector3 = Vector3.ZERO
var _base_y: float = 0.6

@onready var mesh: MeshInstance3D = $Mesh

func _ready() -> void:
	add_to_group("gems")
	_time_left = lifetime
	_base_y = mesh.position.y

func _process(delta: float) -> void:
	_time_left -= delta
	if _time_left <= 0.0:
		queue_free()
		return
	# Вращение и покачивание.
	mesh.rotate_y(delta * 3.0)
	mesh.position.y = _base_y + sin(Time.get_ticks_msec() * 0.004) * 0.12
	var player := get_tree().get_first_node_in_group("player") as Player
	if player == null or not player.alive:
		return
	var to_player: Vector3 = player.global_position + Vector3.UP * 0.8 - global_position
	var dist := to_player.length()
	if dist <= player.magnet_radius:
		_velocity = _velocity.move_toward(to_player.normalized() * magnet_speed, 60.0 * delta)
		global_position += _velocity * delta
		if dist <= collect_distance:
			player.gain_xp(int(round(xp_value * player.xp_mult)))
			queue_free()
