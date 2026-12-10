class_name SpellManager
extends Node

## Кастует все изученные заклинания по таймерам и следит за комбо.
## Всё содержимое задаётся в инспекторе: базовые заклинания, комбо
## и статовые улучшения — массивы ресурсов на узле SpellManager.

signal spell_learned(spell: SpellData, level: int)
signal combo_unlocked(combo: ComboData)

@export_group("Контент (инспектор)")
@export var base_spells: Array[SpellData] = []
@export var combos: Array[ComboData] = []
@export var stat_upgrades: Array[UpgradeData] = []
@export var max_spells: int = 8
@export var default_spell: SpellData

@export_group("Ссылки")
@export var player_path: NodePath
@export var projectile_container_path: NodePath
@export var effect_container_path: NodePath

var owned: Dictionary = {} # SpellData -> уровень
var _timers: Dictionary = {} # SpellData -> время до каста
var _stat_stacks: Dictionary = {} # UpgradeData -> сколько взято
var _unlocked_combos: Array[ComboData] = []

var player: Player

func _ready() -> void:
	player = get_node(player_path) as Player
	if default_spell != null:
		add_spell(default_spell)

func _process(delta: float) -> void:
	if player == null or not player.alive:
		return
	for spell in owned.keys():
		var data := spell as SpellData
		_timers[spell] = float(_timers.get(spell, 0.0)) - delta
		if float(_timers[spell]) <= 0.0:
			_cast(data, int(owned[spell]))
			_timers[spell] = data.get_cooldown(int(owned[spell])) * player.cooldown_mult

func add_spell(spell: SpellData) -> bool:
	if spell == null or owned.has(spell):
		return false
	if owned.size() >= max_spells:
		return false
	owned[spell] = 1
	_timers[spell] = 0.3
	spell_learned.emit(spell, 1)
	return true

func upgrade_spell(spell: SpellData) -> bool:
	if spell == null or not owned.has(spell):
		return false
	var level := int(owned[spell])
	if level >= spell.max_level:
		return false
	owned[spell] = level + 1
	spell_learned.emit(spell, level + 1)
	_check_combos()
	return true

func get_level(spell: SpellData) -> int:
	return int(owned.get(spell, 0))

func _check_combos() -> void:
	# Какие школы прокачаны и до какого уровня.
	var element_levels := {}
	for spell in owned.keys():
		var data := spell as SpellData
		element_levels[data.element] = maxi(int(element_levels.get(data.element, 0)), int(owned[spell]))
	for combo in combos:
		if combo in _unlocked_combos:
			continue
		var la := int(element_levels.get(combo.element_a, 0))
		var lb := int(element_levels.get(combo.element_b, 0))
		if la >= combo.required_level and lb >= combo.required_level:
			_unlocked_combos.append(combo)
			if combo.spell != null:
				add_spell(combo.spell)
			combo_unlocked.emit(combo)

func get_upgrade_pool() -> Array[UpgradeData]:
	var pool: Array[UpgradeData] = []
	# Новые базовые заклинания.
	for spell in base_spells:
		if not owned.has(spell) and owned.size() < max_spells:
			pool.append(_make_spell_upgrade(spell, "Новое заклинание"))
	# Прокачка изученных.
	for spell in owned.keys():
		var data := spell as SpellData
		if int(owned[spell]) < data.max_level:
			pool.append(_make_spell_upgrade(data, "Улучшить"))
	# Статы.
	for upgrade in stat_upgrades:
		var stacks := int(_stat_stacks.get(upgrade, 0))
		if stacks < upgrade.max_stacks:
			pool.append(upgrade)
	pool.shuffle()
	return pool

func _make_spell_upgrade(spell: SpellData, prefix: String) -> UpgradeData:
	var upgrade := UpgradeData.new()
	upgrade.kind = UpgradeData.Kind.SPELL
	upgrade.spell = spell
	upgrade.upgrade_name = "%s: %s" % [prefix, spell.spell_name]
	upgrade.description = spell.description
	upgrade.color = spell.color
	return upgrade

func apply_upgrade(upgrade: UpgradeData) -> void:
	if upgrade.kind == UpgradeData.Kind.SPELL:
		if owned.has(upgrade.spell):
			upgrade_spell(upgrade.spell)
		else:
			add_spell(upgrade.spell)
	else:
		_stat_stacks[upgrade] = int(_stat_stacks.get(upgrade, 0)) + 1
		player.apply_upgrade(upgrade)

func _cast(spell: SpellData, level: int) -> void:
	match spell.cast_mode:
		SpellData.CastMode.PROJECTILE:
			_cast_projectile(spell, level)
		SpellData.CastMode.INSTANT_CHAIN:
			_cast_chain(spell, level)
		SpellData.CastMode.ZONE_AT_TARGET:
			_cast_zone(spell, level)
		SpellData.CastMode.NOVA:
			_cast_nova(spell, level)

func _nearest_enemy(from: Vector3, max_range: float, exclude: Array = []) -> Enemy:
	var best: Enemy = null
	var best_dist := max_range
	for node in get_tree().get_nodes_in_group("enemies"):
		var enemy := node as Enemy
		if enemy == null or not enemy.alive or enemy in exclude:
			continue
		var d := from.distance_to(enemy.global_position)
		if d < best_dist:
			best_dist = d
			best = enemy
	return best

func _cast_projectile(spell: SpellData, level: int) -> void:
	if spell.projectile_scene == null:
		return
	var origin := player.get_aim_origin()
	var target := _nearest_enemy(origin, spell.target_range)
	var base_dir: Vector3
	if target != null:
		base_dir = (target.global_position + Vector3.UP * 0.8 - origin).normalized()
	else:
		base_dir = player.get_aim_direction()
	var count := spell.get_count(level)
	for i in count:
		var dir := base_dir
		if count > 1 and spell.spread_degrees > 0.0:
			var t := float(i) / float(count - 1) - 0.5
			dir = base_dir.rotated(Vector3.UP, deg_to_rad(spell.spread_degrees) * t)
		var projectile := spell.projectile_scene.instantiate() as Projectile
		get_node(projectile_container_path).add_child(projectile)
		projectile.setup(spell, level, player.damage_mult, origin + dir * 0.8, dir, target)

func _cast_chain(spell: SpellData, level: int) -> void:
	var origin := player.get_aim_origin()
	var first := _nearest_enemy(origin, spell.target_range)
	if first == null:
		return
	var chains := spell.get_chains(level)
	var hit: Array = [first]
	var current: Node3D = first
	var from := origin
	_hit_enemy_with_spell(first, spell, level, from)
	for i in chains:
		var next := _nearest_enemy(current.global_position, 12.0, hit)
		if next == null:
			break
		hit.append(next)
		_hit_enemy_with_spell(next, spell, level, current.global_position)
		current = next

func _hit_enemy_with_spell(enemy: Enemy, spell: SpellData, level: int, from: Vector3) -> void:
	enemy.take_hit(spell.get_damage(level) * player.damage_mult, from, spell.knockback,
		spell.slow_factor, spell.slow_duration, spell.burn_dps, spell.burn_duration,
		spell.freeze_duration)
	if spell.beam_scene != null:
		var beam := spell.beam_scene.instantiate() as BeamEffect
		get_node(effect_container_path).add_child(beam)
		beam.setup(from, enemy.global_position + Vector3.UP * 0.8, spell.color)

func _cast_zone(spell: SpellData, level: int) -> void:
	if spell.zone_scene == null:
		return
	var target := _nearest_enemy(player.global_position, spell.target_range)
	var pos: Vector3
	if target != null:
		pos = target.global_position
	else:
		pos = player.global_position + player.get_aim_direction() * 8.0
	pos.y = 0.1
	var zone := spell.zone_scene.instantiate() as AoeZone
	get_node(effect_container_path).add_child(zone)
	zone.global_position = pos
	zone.setup(spell.zone_dps * player.damage_mult, spell.get_aoe(level), spell.slow_factor,
		spell.slow_duration, spell.freeze_duration, spell.zone_duration, spell.color)

func _cast_nova(spell: SpellData, level: int) -> void:
	var center := player.global_position
	var radius := spell.get_aoe(level)
	for node in get_tree().get_nodes_in_group("enemies"):
		var enemy := node as Enemy
		if enemy == null or not enemy.alive:
			continue
		if enemy.global_position.distance_to(center) <= radius:
			enemy.take_hit(spell.get_damage(level) * player.damage_mult, center, spell.knockback,
				spell.slow_factor, spell.slow_duration, spell.burn_dps, spell.burn_duration,
				spell.freeze_duration)
	# Кольцо-шоквейв: короткая зона для визуала.
	if spell.zone_scene != null:
		var zone := spell.zone_scene.instantiate() as AoeZone
		get_node(effect_container_path).add_child(zone)
		zone.global_position = Vector3(center.x, 0.1, center.z)
		zone.setup(0.0, radius, 0.0, 0.0, 0.0, 0.35, spell.color)
