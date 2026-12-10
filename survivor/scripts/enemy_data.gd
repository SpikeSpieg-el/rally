class_name EnemyData
extends Resource

## Описание врага: статы, награда и внешний вид (цвет тела и глаз).
## Сцена врага одна — разница между типами задаётся только ресурсом.

@export var enemy_name: String = "Врага"
@export var max_hp: float = 30.0
@export var speed: float = 3.0
@export var damage: float = 8.0
@export var xp_value: int = 1
@export var score_value: int = 10
@export var attack_cooldown: float = 0.8
@export var attack_range: float = 1.6
## Сопротивление отбрасыванию 0..1 (0.8 = почти не откидывается).
@export var knockback_resist: float = 0.0
## Масштаб тела (брут = 1.6, босс = 2.5).
@export var body_scale: float = 1.0

@export_group("Внешний вид")
@export var color: Color = Color(0.45, 0.75, 0.3)
@export var eye_color: Color = Color(1.0, 0.15, 0.15)

@export_group("Особые")
@export var is_elite: bool = false
@export var is_boss: bool = false
