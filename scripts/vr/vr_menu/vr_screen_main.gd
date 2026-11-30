## Главный экран VR-меню. В лобби — переходы main → garage / track / start и
## выход из VR; в заезде — продолжить, рестарт и выход в главное меню.
## Оба набора кнопок живут в одной сцене, режим выбирает панель (race_mode).
extends "res://scripts/vr/vr_menu/vr_menu_screen.gd"

@onready var _lobby_box: Control = $Column/LobbyBox
@onready var _race_box: Control = $Column/RaceBox
@onready var _hint_label: Label = $Column/HintLabel
@onready var _garage_button: Button = $Column/LobbyBox/GarageButton
@onready var _track_button: Button = $Column/LobbyBox/TrackButton
@onready var _start_button: Button = $Column/LobbyBox/StartButton
@onready var _exit_button: Button = $Column/LobbyBox/ExitButton
@onready var _resume_button: Button = $Column/RaceBox/ResumeButton
@onready var _restart_button: Button = $Column/RaceBox/RestartButton
@onready var _menu_button: Button = $Column/RaceBox/MainMenuButton


func _ready() -> void:
	_garage_button.pressed.connect(go_to.bind(&"garage"))
	_track_button.pressed.connect(go_to.bind(&"track"))
	_start_button.pressed.connect(go_to.bind(&"start"))
	_exit_button.pressed.connect(request_action.bind(&"exit_vr"))
	_resume_button.pressed.connect(request_action.bind(&"resume"))
	_restart_button.pressed.connect(request_action.bind(&"restart"))
	_menu_button.pressed.connect(request_action.bind(&"main_menu"))


func refresh() -> void:
	_lobby_box.visible = not race_mode
	_race_box.visible = race_mode
	_hint_label.text = settings.hint_race if race_mode else settings.hint_lobby


func _initial_focus() -> Control:
	return _resume_button if race_mode else _garage_button
