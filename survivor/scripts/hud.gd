class_name Hud
extends CanvasLayer

## Игровой интерфейс: здоровье, опыт, таймер, счёт, слоты заклинаний,
## тост комбо, виньетка урона, экраны паузы и смерти.
## Структура — в сцене hud.tscn, узлы находятся по уникальным именам.

signal restart_requested
signal resume_requested

@onready var hp_bar: ProgressBar = %HPBar
@onready var hp_label: Label = %HPLabel
@onready var xp_bar: ProgressBar = %XPBar
@onready var level_label: Label = %LevelLabel
@onready var timer_label: Label = %TimerLabel
@onready var score_label: Label = %ScoreLabel
@onready var spell_slots: HBoxContainer = %SpellSlots
@onready var combo_toast: Label = %ComboToast
@onready var vignette: ColorRect = %DamageVignette
@onready var game_over_panel: CenterContainer = %GameOverPanel
@onready var game_over_stats: Label = %GameOverStats
@onready var pause_panel: CenterContainer = %PausePanel

var _toast_time: float = 0.0

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_style_bar(hp_bar, Color(0.85, 0.25, 0.25))
	_style_bar(xp_bar, Color(0.3, 0.8, 1.0))
	%RestartButton.pressed.connect(func() -> void: restart_requested.emit())
	%ResumeButton.pressed.connect(func() -> void: resume_requested.emit())
	%RestartButton2.pressed.connect(func() -> void: restart_requested.emit())
	combo_toast.modulate.a = 0.0

func _style_bar(bar: ProgressBar, fill_color: Color) -> void:
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.05, 0.05, 0.08, 0.8)
	bg.set_corner_radius_all(4)
	var fill := StyleBoxFlat.new()
	fill.bg_color = fill_color
	fill.set_corner_radius_all(4)
	bar.add_theme_stylebox_override("background", bg)
	bar.add_theme_stylebox_override("fill", fill)

func _process(delta: float) -> void:
	if _toast_time > 0.0:
		_toast_time -= delta
		combo_toast.modulate.a = clampf(_toast_time / 0.5, 0.0, 1.0)

func set_hp(current: float, maximum: float) -> void:
	hp_bar.max_value = maximum
	hp_bar.value = current
	hp_label.text = "HP: %d / %d" % [int(ceil(current)), int(maximum)]

func set_xp(current: int, needed: int, level: int) -> void:
	xp_bar.max_value = needed
	xp_bar.value = current
	level_label.text = "Уровень %d" % level

func set_timer(seconds: float) -> void:
	var m := int(seconds) / 60
	var s := int(seconds) % 60
	timer_label.text = "%02d:%02d" % [m, s]

func set_score(score: int, kills: int) -> void:
	score_label.text = "Счёт: %d   Убийств: %d" % [score, kills]

func refresh_spells(owned: Dictionary) -> void:
	for child in spell_slots.get_children():
		child.queue_free()
	for spell in owned.keys():
		var data := spell as SpellData
		var panel := PanelContainer.new()
		var style := StyleBoxFlat.new()
		style.bg_color = Color(data.color.r, data.color.g, data.color.b, 0.25)
		style.border_color = data.color
		style.set_border_width_all(2)
		style.set_corner_radius_all(6)
		style.content_margin_left = 8.0
		style.content_margin_right = 8.0
		style.content_margin_top = 4.0
		style.content_margin_bottom = 4.0
		panel.add_theme_stylebox_override("panel", style)
		var label := Label.new()
		label.text = "%s  Lv.%d" % [data.spell_name, int(owned[spell])]
		label.add_theme_font_size_override("font_size", 14)
		panel.add_child(label)
		spell_slots.add_child(panel)

func on_spell_learned(_spell: SpellData, _level: int) -> void:
	refresh_spells(_get_spell_manager_owned())

func _get_spell_manager_owned() -> Dictionary:
	var manager := get_tree().get_first_node_in_group("spell_manager") as SpellManager
	if manager != null:
		return manager.owned
	return {}

func show_combo_toast(combo: ComboData) -> void:
	combo_toast.text = "НОВОЕ КОМБО: %s!\n%s" % [combo.combo_name, combo.description]
	combo_toast.modulate.a = 1.0
	_toast_time = 3.0

func flash_damage(_amount: float) -> void:
	var mat := vignette.material as ShaderMaterial
	if mat != null:
		var tween := create_tween()
		tween.tween_method(mat.set_shader_parameter.bind("flash"), 1.0, 0.0, 0.5)

func show_game_over(elapsed: float, score: int, kills: int, level: int) -> void:
	game_over_panel.visible = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	var m := int(elapsed) / 60
	var s := int(elapsed) % 60
	game_over_stats.text = "Выжил: %02d:%02d\nСчёт: %d\nУбийств: %d\nУровень: %d" % [m, s, score, kills, level]

func show_pause(visible: bool) -> void:
	pause_panel.visible = visible
