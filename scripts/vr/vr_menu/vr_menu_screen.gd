## Базовый экран игрового меню в шлеме. Каждый экран — отдельная сцена
## (scenes/vr/menu/*.tscn) со своим скриптом, который наследует этот файл.
## Экран не хранит выбор сам: подписи читаются из RallyGame, а смена трассы,
## машины, условий и старт идут через его API — тот же путь, что у монитора.
##
## Здесь общий контракт: переход на другой экран, действие над заездом и
## «назад» по B / Y (ui_cancel).
extends Control

## Перейти на другой экран: main, garage, track, start.
signal navigate_requested(screen_id: StringName)
## Действие над заездом или выход: resume, restart, main_menu, start_race, exit_vr.
signal action_requested(action: StringName)

## Куда ведёт «назад» (B / Y). Пусто — продолжить заезд (закрыть меню в заезде).
@export var back_screen: StringName = &"main"
## Кнопка, которая получает фокус сразу после открытия экрана.
@export var first_focus: Control = null

## Настройки меню (тексты, форматы) — передаёт панель при создании экрана.
var settings: RallyVRMenuSettings = null
## Узел RallyGame — единственный источник состояния выбора.
var game: Node = null
## true, когда меню открыто поверх загруженного заезда, false — в лобби.
var race_mode := false


## Вызывается панелью до добавления экрана в дерево.
func setup(menu_settings: RallyVRMenuSettings, game_node: Node, in_race: bool) -> void:
	settings = menu_settings
	game = game_node
	race_mode = in_race


## Вызывается панелью после добавления экрана в дерево: подписи и фокус.
func on_enter() -> void:
	refresh()
	var target := _initial_focus()
	if target != null:
		target.grab_focus()


## Переопределяется: пересчитать подписи и доступность по состоянию RallyGame.
func refresh() -> void:
	pass


## Переопределяется: кнопка фокуса, если он зависит от режима.
func _initial_focus() -> Control:
	return first_focus


func go_to(screen_id: StringName) -> void:
	navigate_requested.emit(screen_id)


func request_action(action: StringName) -> void:
	action_requested.emit(action)


## Чтение поля RallyGame без жёсткой связи: null, если игры нет.
func game_value(key: String) -> Variant:
	if game == null:
		return null
	return game.get(key)


## Вызов метода RallyGame; null, если метода или игры нет.
func game_call(method: String, args: Array = []) -> Variant:
	if game == null or not game.has_method(method):
		return null
	return game.callv(method, args)


## Название из ресурса (трасса, погода, пресет, машина) или заглушка.
func display_name_of(resource: Variant) -> String:
	if not (resource is Resource):
		return _unknown_name()
	var text := str((resource as Resource).get("display_name"))
	return text if not text.is_empty() else _unknown_name()


func _unknown_name() -> String:
	return settings.unknown_name if settings != null else ""


func _unhandled_input(event: InputEvent) -> void:
	if not event.is_action_pressed(&"ui_cancel"):
		return
	get_viewport().set_input_as_handled()
	if back_screen.is_empty():
		request_action(&"resume")
	else:
		go_to(back_screen)
