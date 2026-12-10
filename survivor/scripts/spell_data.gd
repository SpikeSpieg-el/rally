class_name SpellData
extends Resource

## Описание одного заклинания. Всё поведение задаётся полями ниже —
## скрипты только читают ресурс, поэтому баланс правится в инспекторе,
## без правок кода. Прокачка — множители на уровень (см. get_* ниже).

enum CastMode { PROJECTILE, INSTANT_CHAIN, ZONE_AT_TARGET, NOVA }

@export var spell_name: String = "Заклинание"
@export var element: int = Elements.Kind.FIRE
@export_multiline var description: String = ""
@export var cast_mode: int = CastMode.PROJECTILE

@export_group("База")
@export var damage: float = 10.0
@export var cooldown: float = 1.0
## Дальность поиска цели (0 = по направлению взгляда).
@export var target_range: float = 40.0

@export_group("Снаряд")
@export var projectile_speed: float = 22.0
@export var projectile_count: int = 1
@export var spread_degrees: float = 0.0
@export var pierce: int = 0
@export var homing_strength: float = 0.0
@export var projectile_lifetime: float = 3.0

@export_group("Эффекты попадания")
## Радиус взрыва при попадании (0 = без взрыва).
@export var aoe_radius: float = 0.0
## Замедление 0..1 (0.5 = враг в два раза медленнее).
@export var slow_factor: float = 0.0
@export var slow_duration: float = 0.0
@export var knockback: float = 0.0
## Горение: урон в секунду и длительность.
@export var burn_dps: float = 0.0
@export var burn_duration: float = 0.0
## Заморозка/стан: враг не двигается.
@export var freeze_duration: float = 0.0

@export_group("Цепная молния (INSTANT_CHAIN)")
@export var chain_count: int = 0

@export_group("Зона на земле")
## Длительность зоны (0 = зона не создаётся).
@export var zone_duration: float = 0.0
## Урон в секунду внутри зоны.
@export var zone_dps: float = 0.0

@export_group("Визуал")
@export var color: Color = Color(1.0, 0.5, 0.2)
@export var projectile_scene: PackedScene
@export var zone_scene: PackedScene
@export var beam_scene: PackedScene

@export_group("Прокачка")
@export var max_level: int = 5
@export var level_damage_mult: float = 1.35
@export var level_count_bonus: int = 0
@export var level_cooldown_mult: float = 0.92
@export var level_aoe_bonus: float = 0.4
@export var level_chain_bonus: int = 0

func get_damage(level: int) -> float:
	return damage * pow(level_damage_mult, float(level - 1))

func get_cooldown(level: int) -> float:
	return cooldown * pow(level_cooldown_mult, float(level - 1))

func get_count(level: int) -> int:
	return projectile_count + level_count_bonus * (level - 1)

func get_aoe(level: int) -> float:
	return aoe_radius + level_aoe_bonus * float(level - 1)

func get_chains(level: int) -> int:
	return chain_count + level_chain_bonus * (level - 1)
