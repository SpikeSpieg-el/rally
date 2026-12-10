class_name Spawner
extends Node

## Волны врагов: интервал и здоровье растут со временем,
## новые типы открываются по таймеру. Всё — поля в инспекторе.

signal enemy_killed(enemy: Enemy)

@export_group("Контент")
@export var enemy_scene: PackedScene
@export var enemy_types: Array[EnemyData] = []
@export var gem_scene: PackedScene

@export_group("Темп")
@export var start_interval: float = 2.2
@export var min_interval: float = 0.35
@export var interval_decay: float = 0.985
@export var start_hp_mult: float = 1.0
@export var hp_growth_per_minute: float = 0.35
@export var spawn_batch_growth: float = 0.06

@export_group("Позиции")
@export var spawn_radius_min: float = 22.0
@export var spawn_radius_max: float = 30.0
@export var arena_half_size: float = 46.0

@export_group("Ссылки")
@export var player_path: NodePath
@export var enemy_container_path: NodePath
@export var gem_container_path: NodePath

var elapsed: float = 0.0
var _timer: float = 0.0
var _batch: int = 1
var player: Player

func _ready() -> void:
	player = get_node(player_path) as Player

func _process(delta: float) -> void:
	if player == null or not player.alive:
		return
	elapsed += delta
	_timer -= delta
	if _timer <= 0.0:
		var interval := maxf(start_interval * pow(interval_decay, elapsed / 10.0), min_interval)
		_timer = interval
		_batch = 1 + int(elapsed * spawn_batch_growth)
		for i in _batch:
			_spawn_one()

func _pick_type() -> EnemyData:
	if enemy_types.is_empty():
		return null
	# Новые типы открываются со временем: вес растёт с elapsed.
	var total := 0.0
	var weights: Array[float] = []
	for data in enemy_types:
		var w := 1.0
		if data.is_boss:
			w = 0.0
		elif data.is_elite:
			w = 0.4 if elapsed > 90.0 else 0.0
		else:
			w = 1.0
		weights.append(w)
		total += w
	if total <= 0.0:
		return enemy_types[0]
	var roll := randf() * total
	for i in enemy_types.size():
		roll -= weights[i]
		if roll <= 0.0:
			return enemy_types[i]
	return enemy_types[0]

func _spawn_one(forced: EnemyData = null) -> void:
	var data := forced if forced != null else _pick_type()
	if data == null or enemy_scene == null:
		return
	var angle := randf() * TAU
	var radius := randf_range(spawn_radius_min, spawn_radius_max)
	var pos := player.global_position + Vector3(cos(angle), 0.0, sin(angle)) * radius
	pos.x = clampf(pos.x, -arena_half_size, arena_half_size)
	pos.z = clampf(pos.z, -arena_half_size, arena_half_size)
	pos.y = 0.5
	var enemy := enemy_scene.instantiate() as Enemy
	enemy.data = data
	get_node(enemy_container_path).add_child(enemy)
	enemy.global_position = pos
	# Здоровье растёт со временем.
	var hp_mult := start_hp_mult + elapsed / 60.0 * hp_growth_per_minute
	enemy.max_hp = data.max_hp * hp_mult
	enemy.hp = enemy.max_hp
	enemy.died.connect(_on_enemy_died)

func _on_enemy_died(enemy: Enemy) -> void:
	enemy_killed.emit(enemy)
	if gem_scene != null:
		var gem := gem_scene.instantiate() as XpGem
		get_node(gem_container_path).add_child(gem)
		gem.global_position = enemy.global_position + Vector3.UP * 0.5
		gem.xp_value = enemy.data.xp_value
