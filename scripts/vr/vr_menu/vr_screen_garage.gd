## Экран гаража в шлеме: машина и её пресет. Выбор идёт через RallyGame
## (select_vehicle / select_setup), тем же путём, что и кнопки гаража на мониторе.
extends "res://scripts/vr/vr_menu/vr_menu_screen.gd"

@onready var _vehicle_label: Label = $Column/VehicleRow/VehicleLabel
@onready var _vehicle_prev: Button = $Column/VehicleRow/VehiclePrev
@onready var _vehicle_next: Button = $Column/VehicleRow/VehicleNext
@onready var _setup_label: Label = $Column/SetupRow/SetupLabel
@onready var _setup_prev: Button = $Column/SetupRow/SetupPrev
@onready var _setup_next: Button = $Column/SetupRow/SetupNext


func _ready() -> void:
	_vehicle_prev.pressed.connect(_step_vehicle.bind(-1))
	_vehicle_next.pressed.connect(_step_vehicle.bind(1))
	_setup_prev.pressed.connect(_step_setup.bind(-1))
	_setup_next.pressed.connect(_step_setup.bind(1))


func refresh() -> void:
	_vehicle_label.text = settings.value_format_vehicle % _vehicle_name()
	_setup_label.text = settings.value_format_setup % _setup_name()


func _initial_focus() -> Control:
	return _vehicle_next


func _vehicle_name() -> String:
	var config: Variant = game_value("config")
	var vehicle_id := str(game_value("vehicle_id"))
	if config == null:
		return _unknown_name()
	var vehicle: Variant = (config as Object).call("vehicle", vehicle_id)
	return display_name_of(vehicle)


func _setup_name() -> String:
	var index: int = int(game_value("setup_index"))
	return display_name_of(game_call("get_setup", [index]))


func _vehicle_ids() -> Array:
	var config: Variant = game_value("config")
	if config == null:
		return []
	return (config as Object).call("vehicle_ids")


func _step_vehicle(step: int) -> void:
	var ids := _vehicle_ids()
	if ids.is_empty():
		return
	var index := ids.find(str(game_value("vehicle_id")))
	game_call("select_vehicle", [ids[posmod(index + step, ids.size())]])
	refresh()


func _step_setup(step: int) -> void:
	var count: int = int(game_call("setup_count"))
	if count <= 0:
		return
	var index: int = int(game_value("setup_index"))
	game_call("select_setup", [posmod(index + step, count)])
	refresh()
