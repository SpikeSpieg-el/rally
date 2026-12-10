class_name LevelUpMenu
extends CanvasLayer

## Меню прокачки: три карточки из пула SpellManager.
## Карточки строятся в рантайме из UpgradeData — выбор клавишами 1/2/3
## или кликом. Узел работает при паузе дерева (process_mode = ALWAYS).

signal choice_made(upgrade: UpgradeData)

@onready var cards_box: HBoxContainer = %CardsBox
@onready var root: Control = $Root

var _choices: Array[UpgradeData] = []

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	root.visible = false

func show_choices(pool: Array[UpgradeData]) -> void:
	_choices.assign(pool.slice(0, 3))
	for child in cards_box.get_children():
		child.queue_free()
	for i in _choices.size():
		cards_box.add_child(_make_card(_choices[i], i))
	root.visible = true

func hide_menu() -> void:
	root.visible = false

func _unhandled_input(event: InputEvent) -> void:
	if not root.visible:
		return
	if event is InputEventKey and (event as InputEventKey).pressed:
		var key := (event as InputEventKey).physical_keycode
		var index := -1
		if key == KEY_1:
			index = 0
		elif key == KEY_2:
			index = 1
		elif key == KEY_3:
			index = 2
		if index >= 0 and index < _choices.size():
			choice_made.emit(_choices[index])

func _make_card(upgrade: UpgradeData, index: int) -> Button:
	var button := Button.new()
	button.custom_minimum_size = Vector2(260, 220)
	button.text = ""
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.08, 0.09, 0.14, 0.95)
	style.border_color = upgrade.color
	style.set_border_width_all(3)
	style.set_corner_radius_all(10)
	style.content_margin_left = 16.0
	style.content_margin_right = 16.0
	style.content_margin_top = 16.0
	style.content_margin_bottom = 16.0
	button.add_theme_stylebox_override("normal", style)
	var hover := style.duplicate() as StyleBoxFlat
	hover.bg_color = Color(0.16, 0.18, 0.28, 0.98)
	button.add_theme_stylebox_override("hover", hover)
	var vbox := VBoxContainer.new()
	vbox.alignment = BoxContainer.ALIGNMENT_CENTER
	vbox.add_theme_constant_override("separation", 10)
	button.add_child(vbox)
	vbox.set_anchors_preset(Control.PRESET_FULL_RECT)
	var key_label := Label.new()
	key_label.text = "[%d]" % (index + 1)
	key_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	key_label.add_theme_color_override("font_color", Color(0.7, 0.75, 0.85))
	vbox.add_child(key_label)
	var name_label := Label.new()
	name_label.text = upgrade.upgrade_name
	name_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	name_label.add_theme_font_size_override("font_size", 20)
	name_label.add_theme_color_override("font_color", upgrade.color)
	vbox.add_child(name_label)
	var desc_label := Label.new()
	desc_label.text = upgrade.description
	desc_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	desc_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	desc_label.add_theme_font_size_override("font_size", 14)
	vbox.add_child(desc_label)
	button.pressed.connect(func() -> void: choice_made.emit(upgrade))
	return button
