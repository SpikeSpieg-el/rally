class_name GameManager
extends Node3D

## Режиссёр игры: таймер, счёт, пауза на прокачку, смерть, рестарт.
## Ссылки на игрока, HUD, меню прокачки и спавнер — в инспекторе.

enum State { RUNNING, LEVEL_UP, PAUSED, GAME_OVER }

@export_group("Ссылки")
@export var player_path: NodePath
@export var hud_path: NodePath
@export var level_up_menu_path: NodePath
@export var spawner_path: NodePath
@export var spell_manager_path: NodePath

var state: int = State.RUNNING
var elapsed: float = 0.0
var score: int = 0
var kills: int = 0

var player: Player
var hud: Hud
var level_up_menu: LevelUpMenu
var spawner: Spawner
var spell_manager: SpellManager

func _ready() -> void:
	player = get_node(player_path) as Player
	hud = get_node(hud_path) as Hud
	level_up_menu = get_node(level_up_menu_path) as LevelUpMenu
	spawner = get_node(spawner_path) as Spawner
	spell_manager = get_node(spell_manager_path) as SpellManager
	player.health_changed.connect(hud.set_hp)
	player.xp_changed.connect(hud.set_xp)
	player.damaged.connect(hud.flash_damage)
	player.leveled_up.connect(_on_leveled_up)
	player.died.connect(_on_player_died)
	spawner.enemy_killed.connect(_on_enemy_killed)
	spell_manager.spell_learned.connect(hud.on_spell_learned)
	spell_manager.combo_unlocked.connect(_on_combo_unlocked)
	level_up_menu.choice_made.connect(_on_upgrade_chosen)
	hud.restart_requested.connect(restart)
	hud.resume_requested.connect(_toggle_pause)
	hud.refresh_spells(spell_manager.owned)

func _process(delta: float) -> void:
	if Input.is_action_just_pressed("pause_game") and (state == State.RUNNING or state == State.PAUSED):
		_toggle_pause()
	if state != State.RUNNING:
		return
	elapsed += delta
	hud.set_timer(elapsed)
	hud.set_score(score, kills)

func _on_enemy_killed(enemy: Enemy) -> void:
	kills += 1
	score += int(round(enemy.data.score_value * player.score_mult))

func _on_leveled_up() -> void:
	if state == State.RUNNING:
		_open_level_up()

func _open_level_up() -> void:
	state = State.LEVEL_UP
	get_tree().paused = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	var pool := spell_manager.get_upgrade_pool()
	level_up_menu.show_choices(pool)

func _on_upgrade_chosen(upgrade: UpgradeData) -> void:
	spell_manager.apply_upgrade(upgrade)
	hud.refresh_spells(spell_manager.owned)
	if player.pending_levels > 0:
		player.pending_levels -= 1
		var pool := spell_manager.get_upgrade_pool()
		level_up_menu.show_choices(pool)
	else:
		_resume()

func _on_combo_unlocked(combo: ComboData) -> void:
	hud.show_combo_toast(combo)

func _on_player_died() -> void:
	state = State.GAME_OVER
	get_tree().paused = true
	hud.show_game_over(elapsed, score, kills, player.level)

func _toggle_pause() -> void:
	if state == State.RUNNING:
		state = State.PAUSED
		get_tree().paused = true
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		hud.show_pause(true)
	elif state == State.PAUSED:
		_resume()

func _resume() -> void:
	state = State.RUNNING
	get_tree().paused = false
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	hud.show_pause(false)
	level_up_menu.hide_menu()

func restart() -> void:
	get_tree().paused = false
	get_tree().reload_current_scene()
