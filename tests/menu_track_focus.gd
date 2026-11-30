# godot --headless --path . --fixed-fps 120 --script res://tests/menu_track_focus.gd
# Сегмент выбора трассы в гараже: список трасс, предпросмотр и запись выбора.
# Гараж открывается прямо с титульника (промежуточного меню больше нет):
# слева панель трассы со списком и всеми условиями, фокус начинается
# с выбранной трассы, выбор пишется в RallyGame и переводит к машине.
extends SceneTree

const Config = preload("res://data/rally_game_config.tres")
const TitleScene = preload("res://scenes/title_screen.tscn")
const GameStateScript = preload("res://scripts/game_state.gd")

var failures: Array[String] = []


func check(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)
		printerr("FAIL: " + message)


func _frames(count: int) -> void:
	for i in range(count):
		await process_frame


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var previous := root.get_node_or_null("RallyGame")
	if previous != null:
		root.remove_child(previous)
		previous.queue_free()
	var game := GameStateScript.new()
	game.name = "RallyGame"
	game.config = Config.duplicate(true)
	game.conditions_path = "user://menu_track_focus.cfg"
	game.records_path = "user://menu_track_focus_records.cfg"
	DirAccess.remove_absolute(ProjectSettings.globalize_path(game.conditions_path))
	root.add_child(game)
	game.select_track(0)

	var title = TitleScene.instantiate()
	root.add_child(title)
	await _frames(2)
	title._open_tracks()
	await create_timer(0.5).timeout

	var garage = title.garage
	var panel = garage._track_panel
	check(garage != null and garage.visible, "титульник открывает гараж сразу, без промежуточного экрана")
	check(garage._track_phase, "гараж открывается с выбора трассы")
	check(garage.get("_track_board") == null, "интерактивная 3D-доска удалена из гаража")
	check(panel != null and panel.visible, "панель выбора трассы видна на фазе трассы")
	check(not garage._start.visible, "кнопка старта скрыта, пока не выбрана машина")
	check(panel.track_buttons.size() == game.config.track_count(), "в списке столько строк, сколько трасс в конфиге")
	check(panel.selected_track == 0, "список начинается с трассы, выбранной в RallyGame")
	check(panel.track_buttons[0].focus_mode == Control.FOCUS_ALL, "строки списка доступны с клавиатуры и геймпада")
	check(panel.get_node("PanelScroll/Column/StagePreview").visible, "карточка трассы с картой видна в сегменте выбора")
	check(garage._canvas_preview != null and garage._canvas_viewport != null, "карта рендерится на 3D-полотне витрины")
	check(garage._turntable.visible, "машина не прячется на фазе трассы")
	check(not garage._reset.visible and not garage._save.visible, "кнопки пресетов скрыты на фазе трассы")

	# Наведение/фокус на другой строке: предпросмотр без записи выбора.
	panel._on_track_button_hover(2)
	check(panel.selected_track == 2, "наведение переключает предпросмотр списка")
	check(int(game.track_index) == 0, "наведение не пишет выбор в RallyGame")
	await _frames(2)
	check(garage._canvas_cache.size() > 0 and int(garage._canvas_cache[0]) == 2, "карта на полотне следует за предпросмотром")

	# Фокус списка стоит на выбранной (просматриваемой) трассе.
	garage._enter_track_phase()
	await _frames(1)
	check(panel.track_buttons[panel.selected_track].has_focus(), "фокус клавиатуры стоит на строке выбранной трассы")

	# Клик или Enter: выбор записывается и гараж переезжает к машине.
	panel._on_track_button_pressed(2)
	check(int(game.track_index) == 2, "выбор трассы записан в RallyGame")
	check(not garage._track_phase, "после выбора камера у машины")
	check(not panel.visible, "настройки трассы скрыты на экране машины")
	check(garage._start.visible, "у машины доступен старт заезда")

	# Обратно к трассе: список снова виден и в фокусе.
	garage._enter_track_phase()
	await _frames(1)
	check(panel.visible and garage._track_phase, "кнопка «К трассе» возвращает к выбору")
	check(panel.track_buttons[2].has_focus(), "фокус возвращается на выбранную трассу")
	check(panel.get_node("PanelScroll/Column/ConditionsBox").visible, "условия заезда в сегменте выбора трассы")

	# НАЗАД на фазе трассы закрывает гараж и возвращает титульник.
	garage._request_back()
	await create_timer(0.5).timeout
	check(not garage.visible, "назад возвращает на титульный экран")
	check(title.get_node("Menu").visible, "кнопки титульника снова видны")
	check(game.get_race_vehicle_id() != "", "выбор машины сохраняется в RallyGame")

	print("menu_track_focus: %d failures" % failures.size())
	quit(1 if not failures.is_empty() else 0)
