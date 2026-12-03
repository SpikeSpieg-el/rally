## Общие «кирпичики» окна настроек.
##
## Раньше каждая вкладка собирала строки по-своему: разные ширины подписей,
## шрифты, зашитые цвета, CheckBox рядом с CheckButton, у кого-то КАПС, у
## кого-то нет. Теперь все вкладки (графика, звук, камера, геймпад) строят
## строки только через эти функции, поэтому выглядят одинаково:
##
##   РАЗДЕЛ ───────────────────────────────────────────────
##   Подпись                    [ контрол на всю ширину   ]  значение
##
## Размеры берутся из RallyUiTheme с учётом `ui_scale` (телефон/браузер).
extends RefCounted

const UiThemeType = preload("res://scripts/data/rally_ui_theme.gd")

## Ширина колонки подписей в «базовых» px (умножается на ui_scale).
const LABEL_WIDTH := 330
## Ширина колонки значения у ползунков.
const VALUE_WIDTH := 72


static func theme_cfg(override: UiThemeType = null) -> UiThemeType:
	if override != null:
		return override
	if ResourceLoader.exists("res://data/ui/default_ui_theme.tres"):
		var loaded := ResourceLoader.load("res://data/ui/default_ui_theme.tres") as UiThemeType
		if loaded != null:
			return loaded
	return UiThemeType.new()


static func _px(t: UiThemeType, base: int) -> int:
	return maxi(1, roundi(float(base) * t.ui_scale))


## Высота строки: одна на всё окно, чтобы ползунки и списки не «прыгали».
static func row_height(t: UiThemeType) -> int:
	return t.binding_button_height


## Заголовок раздела: акцентная подпись и тонкая линия под ней.
static func section(parent: Control, text: String, t: UiThemeType) -> Label:
	var box := VBoxContainer.new()
	box.name = "Section" + text.to_pascal_case().replace(" ", "")
	box.add_theme_constant_override("separation", 4)
	parent.add_child(box)
	# Отступ сверху отделяет раздел от предыдущего (у первого — небольшой).
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0.0, _px(t, 6 if parent.get_child_count() <= 1 else 14))
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(spacer)
	var label := Label.new()
	label.text = text.to_upper()
	label.add_theme_color_override("font_color", t.accent)
	label.add_theme_font_size_override("font_size", t.font_group)
	box.add_child(label)
	var line := ColorRect.new()
	line.color = Color(t.border, 0.55)
	line.custom_minimum_size = Vector2(0.0, 1.0)
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(line)
	return label


## Пустая строка «подпись + место под контрол».
static func row(parent: Control, caption: String, t: UiThemeType, hint: String = "") -> HBoxContainer:
	var line := HBoxContainer.new()
	line.custom_minimum_size = Vector2(0.0, row_height(t))
	line.add_theme_constant_override("separation", t.row_separation + 4)
	line.tooltip_text = hint
	parent.add_child(line)
	var label := Label.new()
	label.name = "Caption"
	label.text = caption
	label.tooltip_text = hint
	label.mouse_filter = Control.MOUSE_FILTER_PASS if not hint.is_empty() else Control.MOUSE_FILTER_IGNORE
	label.custom_minimum_size = Vector2(_px(t, LABEL_WIDTH), 0.0)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_color_override("font_color", t.text_primary)
	label.add_theme_font_size_override("font_size", t.font_overlay_label)
	line.add_child(label)
	return line


static func option(parent: Control, caption: String, labels: Array, t: UiThemeType, hint: String = "") -> OptionButton:
	var line := row(parent, caption, t, hint)
	var picker := OptionButton.new()
	picker.name = "Option"
	picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	picker.focus_mode = Control.FOCUS_ALL
	picker.tooltip_text = hint
	picker.fit_to_longest_item = false
	picker.add_theme_font_size_override("font_size", t.font_button_small)
	for text in labels:
		picker.add_item(String(text))
	line.add_child(picker)
	# Колонка значения пустая, но держит ширину: списки и ползунки одной длины.
	line.add_child(_value_spacer(t))
	return picker


## Ползунок со значением справа. Возвращает [HSlider, Label].
static func slider(parent: Control, caption: String, minimum: float, maximum: float, step: float, t: UiThemeType, hint: String = "") -> Array:
	var line := row(parent, caption, t, hint)
	var bar := HSlider.new()
	bar.name = "Slider"
	bar.min_value = minimum
	bar.max_value = maximum
	bar.step = step
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.focus_mode = Control.FOCUS_ALL
	bar.tooltip_text = hint
	line.add_child(bar)
	var value := Label.new()
	value.name = "Value"
	value.custom_minimum_size = Vector2(_px(t, VALUE_WIDTH), 0.0)
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	value.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	value.add_theme_color_override("font_color", t.text_value)
	value.add_theme_font_size_override("font_size", t.font_overlay_label)
	line.add_child(value)
	return [bar, value]


## Переключатель «вкл/выкл». Подпись слева, тумблер в колонке контролов.
static func toggle(parent: Control, caption: String, t: UiThemeType, hint: String = "") -> CheckButton:
	var line := row(parent, caption, t, hint)
	var check := CheckButton.new()
	check.name = "Toggle"
	check.focus_mode = Control.FOCUS_ALL
	check.tooltip_text = hint
	check.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	check.alignment = HORIZONTAL_ALIGNMENT_LEFT
	line.add_child(check)
	return check


## Кнопка действия в колонке контролов (например, «Тест вибрации»).
static func action(parent: Control, caption: String, button_text: String, t: UiThemeType, hint: String = "") -> Button:
	var line := row(parent, caption, t, hint)
	var button := Button.new()
	button.name = "Action"
	button.text = button_text
	button.focus_mode = Control.FOCUS_ALL
	button.tooltip_text = hint
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.add_theme_font_size_override("font_size", t.font_button_small)
	line.add_child(button)
	line.add_child(_value_spacer(t))
	return button


## Пояснение мелким приглушённым шрифтом.
static func note(parent: Control, text: String, t: UiThemeType) -> Label:
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_color_override("font_color", t.text_muted)
	label.add_theme_font_size_override("font_size", t.font_overlay_note)
	parent.add_child(label)
	return label


static func _value_spacer(t: UiThemeType) -> Control:
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(_px(t, VALUE_WIDTH), 0.0)
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return spacer


## Значение ползунка в процентах (0..1 → «75 %»).
static func percent(value: float) -> String:
	return "%d%%" % roundi(value * 100.0)
