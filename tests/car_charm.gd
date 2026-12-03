# godot --headless --path . --script res://tests/car_charm.gd
# Брелок на зеркале заднего вида:
#   * в настройках внешности выбирается вид брелока (или «без брелока»);
#   * виды берутся из общего каталога scenes/charms/charm_library.tscn
#     (CharmPivot → «Каталог брелоков»); локальные — CharmPivot → «Виды
#     брелоков» (charm_variants), без каталога и списка — штатный FigureHook;
#   * камера гаража «из салона» (у глаз водителя, маркер CamCockpit) смотрит
#     на брелок, пока мышь над его строкой в настройках;
#   * витрина копирует брелок из сцены машины, машина заезда получает вид
#     из пресета.
extends SceneTree

const Game = preload("res://scripts/game_state.gd")
const Garage = preload("res://scenes/garage_menu.tscn")
const Config = preload("res://data/rally_game_config.tres")
const Golf = preload("res://scenes/rally_car2.tscn")
const Schema = preload("res://scripts/car_customization.gd")
const Visuals = preload("res://scripts/car_visual_customization.gd")
const CarModels = preload("res://scripts/car_models.gd")

## Виды общего каталога брелоков: подписи настроек и число пунктов списка.
const CATALOG := ["Штатный", "Кубик", "Лапка", "Нитро", "Кольцо", "Ёлочка", "Тэру-тэру", "Кунай", "Акула"]

var failures: Array[String] = []


func check(ok: bool, message: String) -> void:
	if ok:
		print("PASS: " + message)
	else:
		failures.append(message)
		printerr("FAIL: " + message)


func _initialize() -> void:
	call_deferred("_run")


func _frames(count: int) -> void:
	for i in range(count):
		await process_frame


## После _ready оболочка каталога должна быть перенесена и освобождена:
## под robe не остаётся второй инстанс общей сцены.
func _library_leftover(pivot: Node) -> bool:
	var robe: Node = pivot.find_child("robe", true, false) if pivot != null else null
	if robe == null:
		return false
	for child in robe.get_children():
		if child.scene_file_path == "res://scenes/charms/charm_library.tscn":
			return true
	return false


func _charm_field() -> Dictionary:
	for field: Dictionary in Schema.FIELDS:
		if String(field.get("key", "")) == "charm":
			return field
	return {}


## Собрать CharmPivot как в сцене машины: robe с верёвкой, штатный FigureHook
## и (по списку) фигурки видов. Возвращает узел, добавленный в дерево.
func _make_pivot(variants: Array[Node3D]) -> RallyCharmPivot:
	var pivot := RallyCharmPivot.new()
	var robe := MeshInstance3D.new()
	robe.name = "robe"
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.004
	cyl.bottom_radius = 0.004
	cyl.height = 0.05
	robe.mesh = cyl
	pivot.add_child(robe)
	var hook := Node3D.new()
	hook.name = "FigureHook"
	robe.add_child(hook)
	hook.position = Vector3(0.0, -0.04, 0.0)
	for fig in variants:
		pivot.add_child(fig)
	if not variants.is_empty():
		pivot.charm_variants = variants
	root.add_child(pivot)
	return pivot


func _run() -> void:
	var old_game := root.get_node_or_null("RallyGame")
	if old_game != null:
		root.remove_child(old_game)
		old_game.queue_free()
	root.size = Vector2i(1920, 1080)

	# 1. Схема настроек: брелок — в группе внешности.
	var charm_field := _charm_field()
	check(not charm_field.is_empty(), "в настройках есть поле брелока")
	check(String(charm_field.get("group", "")) == "appearance", "брелок настроен во внешности")
	check(String(charm_field.get("kind", "")) == "choice", "вид брелока выбирается из списка")
	check(Schema.sanitize_value(charm_field, -5, 0) == -1, "sanitize: любое отрицательное — «без брелока»")
	check(Schema.sanitize_value(charm_field, 3, 0) == 3, "sanitize: индекс вида сохраняется")
	check(Schema.sanitize_value(charm_field, 99999, 0) == 4095, "sanitize: индекс ограничен")
	check(Schema.sanitize_value(charm_field, "нет", 0) == 0, "sanitize: мусор заменяется базовым значением")

	# 2. Пустой список видов — работает штатный FigureHook сцены.
	var no_variants: Array[Node3D] = []
	var legacy := _make_pivot(no_variants)
	check(legacy.charm_count() == 1, "без списка видов работает штатный FigureHook")
	check(legacy.charm_labels() == ["Штатный"], "штатный брелок подписан «Штатный»")
	var legacy_hook: Node3D = legacy.find_child("FigureHook", true, false)
	check(legacy.visible and legacy_hook != null and legacy_hook.visible, "штатный брелок виден по умолчанию")
	legacy.free()

	# 3. Список видов из инспектора: переключение, подписи, «без брелока».
	var bear := Node3D.new()
	bear.name = "Мишка"
	bear.position = Vector3(0.0, -0.08, 0.0)
	var star := Node3D.new()
	star.name = "Звезда"
	star.position = Vector3(0.0, -0.12, 0.0)
	var variants: Array[Node3D] = [bear, star]
	var pivot := _make_pivot(variants)
	var hook: Node3D = pivot.find_child("FigureHook", true, false)
	check(pivot.charm_count() == 2, "список видов читается из инспектора")
	check(pivot.charm_labels() == ["Мишка", "Звезда"], "подписи видов — имена узлов")
	check(hook != null and not hook.visible, "FigureHook вне списка видов не висит отдельным брелоком")
	check(bear.visible and not star.visible, "по умолчанию показан первый вид")
	pivot.set_charm(1)
	check(not bear.visible and star.visible, "set_charm переключает вид")
	check(pivot.focus_point().distance_to(star.global_position) < 0.001, "камера смотрит на выбранный вид")
	pivot.set_charm(7)
	check(not pivot.visible, "индекс за пределами списка — «без брелока»")
	pivot.set_charm(0)
	check(pivot.visible and bear.visible, "возврат к первому виду")
	pivot.set_charm(-1)
	check(not pivot.visible, "-1 — «без брелока»")
	await _frames(3)
	pivot.set_charm(0)
	check(pivot.focus_point().y < pivot.global_position.y, "фигурка висит ниже точки крепления")
	pivot.free()

	# 4. Витрина: make_model копирует брелок с видами и позицию камеры салона.
	var preview: Node3D = CarModels.make_model("mitsubishi")
	check(preview != null, "витрина Mitsubishi собирается")
	root.add_child(preview)
	await _frames(2)
	var preview_pivot: RallyCharmPivot = Visuals.charm_pivot(preview)
	check(preview_pivot != null, "витрина копирует брелок из сцены машины")
	check(preview_pivot != null and preview_pivot.charm_count() == CATALOG.size(), "на витрине все виды каталога брелоков")
	check(
		preview_pivot != null and preview_pivot.charm_labels() == CATALOG,
		"виды каталога подписаны для настроек"
	)
	check(preview.has_meta(CarModels.COCKPIT_META), "витрина помнит позицию глаз водителя (CamCockpit)")
	check(not _library_leftover(preview_pivot), "каталог на витрине не дублируется")

	# 4б. Единый каталог: все три машины ссылаются на одну сцену каталога,
	# а не держат собственные копии фигурок.
	for scene_path: String in [
		"res://scenes/rally_car.tscn",
		"res://scenes/rally_car2.tscn",
		"res://scenes/rally_car3.tscn",
	]:
		var car_scene := load(scene_path) as PackedScene
		var library_path := ""
		var has_instance := false
		if car_scene != null:
			var car_root: Node = car_scene.instantiate()
			var car_pivot: RallyCharmPivot = car_root.find_child("CharmPivot", true, false) as RallyCharmPivot
			if car_pivot != null and car_pivot.charm_library != null:
				library_path = String(car_pivot.charm_library.resource_path)
			var robe: Node = car_pivot.find_child("robe", true, false) if car_pivot != null else null
			if robe != null:
				for child in robe.get_children():
					if child.scene_file_path == library_path:
						has_instance = true
			car_root.free()
		check(
			library_path == "res://scenes/charms/charm_library.tscn" and has_instance,
			"%s подключён к общему каталогу брелоков инстансом" % scene_path.get_file()
		)
	var setup := RallyCarSetup.new()
	setup.charm = 2
	Visuals.apply_charm(preview, setup)
	check(
		preview_pivot != null and preview_pivot.visible and preview_pivot._active_charm == 2,
		"пресет выбирает вид брелока"
	)
	setup.charm = -1
	Visuals.apply_charm(preview, setup)
	check(preview_pivot != null and not preview_pivot.visible, "пресет может убрать брелок совсем")
	preview.free()

	# 5. Гараж: список видов, выбор в настройках внешности, сохранение пресета.
	var game = Game.new()
	game.name = "RallyGame"
	game.config = Config.duplicate(true)
	game.conditions_path = "user://car_charm_test.cfg"
	game.records_path = "user://car_charm_records.cfg"
	DirAccess.remove_absolute(ProjectSettings.globalize_path(game.conditions_path))
	root.add_child(game)
	var garage = Garage.instantiate()
	root.add_child(garage)
	garage.open(game.config, 0, game)
	garage.select_vehicle("mitsubishi")
	await _frames(20)
	check(garage._charm_labels() == CATALOG, "гараж показывает виды брелоков машины")
	var charm_choice := garage._controls["charm"] as OptionButton
	check(charm_choice != null and charm_choice.item_count == CATALOG.size() + 1, "в списке брелока есть «без брелока»")
	check(charm_choice != null and not charm_choice.disabled, "выбор брелока доступен")
	garage._create_copy()
	garage._on_choice_changed(2, "charm")
	check(garage.setup.charm == 2, "выбор вида сохраняется в пресет")
	var garage_pivot: RallyCharmPivot = Visuals.charm_pivot(garage._active_model())
	check(
		garage_pivot != null and garage_pivot.visible and garage_pivot._active_charm == 2,
		"выбранный вид сразу виден на витрине"
	)
	garage._on_choice_changed(CATALOG.size(), "charm")
	check(garage.setup.charm == -1, "последний пункт списка — «без брелока»")
	check(garage_pivot != null and not garage_pivot.visible, "«без брелока» прячет брелок на витрине")
	garage._on_choice_changed(1, "charm")
	check(garage.setup.charm == 1, "возврат к виду из списка")
	garage._name_input.text = "С брелоком"
	check(garage._save_drafts(), "пресет с брелоком сохраняется")
	check(garage.setup.charm == 1, "сохранённый пресет держит выбранный брелок")

	# 6. Камера «из салона»: у глаз водителя, смотрит на брелок. Панель
	# внешности доступна после выбора трассы (вторая фаза гаража).
	garage._enter_car_phase()
	garage.open_group("appearance")
	garage._on_charm_hover(true)
	var model: Node3D = garage._active_model()
	var eye: Vector3 = garage._cockpit_eye(model, garage_pivot.focus_point())
	for i in range(400):
		garage._update_camera_rig(0.05)
	var eye_gap: float = garage._preview_camera.position.distance_to(eye)
	check(eye_gap < 0.2, "камера перелетает к глазам водителя (%.2f м)" % eye_gap)
	var look_dir: Vector3 = -garage._preview_camera.global_transform.basis.z
	var to_charm: Vector3 = (garage_pivot.focus_point() - garage._preview_camera.position).normalized()
	check(look_dir.dot(to_charm) > 0.99, "камера из салона смотрит на брелок")
	garage._on_charm_hover(false)
	var home_dist: float = garage._cam_home_dist
	for i in range(400):
		garage._update_camera_rig(0.05)
	check(garage._cam_dist > home_dist * 0.5, "после брелока камера возвращается к машине")
	garage.close_group()

	# 7. Машина заезда: вид брелока применяется из пресета.
	var golf = Golf.instantiate()
	golf.mouse_look_enabled = false
	golf.freeze = true
	root.add_child(golf)
	await _frames(3)
	var race_pivot: RallyCharmPivot = Visuals.charm_pivot(golf)
	check(race_pivot != null and race_pivot.charm_count() == CATALOG.size(), "в машине заезда есть виды брелоков")
	check(not _library_leftover(race_pivot), "каталог в машине заезда не дублируется")
	var race_setup := RallyCarSetup.new()
	race_setup.charm = 3
	Visuals.apply_charm(golf, race_setup)
	check(race_pivot != null and race_pivot._active_charm == 3, "заезд получает вид брелока из пресета")
	race_setup.charm = -1
	Visuals.apply_charm(golf, race_setup)
	check(race_pivot != null and not race_pivot.visible, "заезд может ехать без брелока")
	golf.free()

	garage.free()
	game.free()
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://car_charm_test.cfg"))
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://car_charm_records.cfg"))
	print("Брелок: %d ошибок" % failures.size())
	quit(0 if failures.is_empty() else 1)
