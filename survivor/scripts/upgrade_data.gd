class_name UpgradeData
extends Resource

## Одна карточка на экране прокачки.
## kind = STAT: прибавляет value к стате игрока (stat — имя поля в player.gd).
## kind = SPELL: выдаёт заклинание spell или повышает его уровень.

enum Kind { STAT, SPELL }

@export var upgrade_name: String = "Улучшение"
@export_multiline var description: String = ""
@export var kind: int = Kind.STAT

@export_group("Стата (kind = STAT)")
## max_hp, move_speed, damage_mult, cooldown_mult, xp_mult,
## magnet_radius, armor, regen, score_mult
@export var stat: String = "max_hp"
@export var value: float = 10.0
@export var max_stacks: int = 5

@export_group("Заклинание (kind = SPELL)")
@export var spell: SpellData

@export_group("Визуал карточки")
@export var color: Color = Color(0.6, 0.8, 1.0)
