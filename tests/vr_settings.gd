# godot --headless --path . --script res://tests/vr_settings.gd
## VR-пульт: ресурс настроек, сцена автозагрузки, rig-сцена и живое применение
## настроек к узлам. Проверяет, что числа переехали из vr_mode.gd в
## RallyVRDebugSettings (data/vr/default_vr_debug.tres) и ни одно из них не
## потерялось: дефолты ресурса равны прежнему поведению кода.
extends SceneTree

const SettingsScript = preload("res://scripts/data/vr_debug_settings.gd")
const RigScript = preload("res://scripts/vr/vr_driver_rig.gd")
const RigScene = preload("res://scenes/vr/vr_driver_rig.tscn")
const DefaultSettings = preload("res://data/vr/default_vr_debug.tres")
const MenuSettingsScript = preload("res://scripts/data/vr_menu_settings.gd")
const MenuPanelScene = preload("res://scenes/vr/menu/vr_menu_panel.tscn")
const BaseScreenScript = preload("res://scripts/vr/vr_menu/vr_menu_screen.gd")

var _failures: int = 0


## Сцену автозагрузки нельзя preload'ить: Godot грузит её как autoload, и
## статический preload той же сцены даёт «possible cyclic resource inclusion»
## (PackedScene с нулём узлов). Берём ресурс лениво, уже после старта
## автозагрузки: load вернёт тот же закэшированный PackedScene.
func _vr_mode_scene() -> PackedScene:
	var packed := load("res://scenes/vr/vr_mode.tscn") as PackedScene
	assert(packed != null, "scenes/vr/vr_mode.tscn должен загружаться")
	return packed


func _check(cond: bool, msg: String) -> void:
	if not cond:
		printerr("FAIL: %s" % msg)
		_failures += 1


func _initialize() -> void:
	# _initialize зовётся до первого кадра: корень дерева ещё не в дереве,
	# поэтому add_child не вызывает у инстансов _ready и ссылки VRMode пусты.
	# Прогоняем проверки на первом idle-кадре, когда дерево уже живёт.
	process_frame.connect(_run_tests, CONNECT_ONE_SHOT)


func _run_tests() -> void:
	_test_settings_resource()
	_test_settings_defaults()
	_test_autoload_scene_structure()
	_test_apply_settings_to_rig()
	_test_apply_settings_to_vrmode()
	_test_seat_and_lobby_math()
	_test_seat_calibration_settle()
	_test_overlay_texts()
	_test_body_follow()
	_test_menu_settings_resource()
	_test_menu_panel_scene()
	_test_menu_lobby_and_race()
	_test_menu_button_polled_while_closed()
	_test_menu_screens_read_game()
	_test_project_godot_autoload()
	_test_hardcode_left_vr_mode()
	if _failures == 0:
		print("PASS: VR-настройки через инспектор: ресурс, сцены vr_mode/driver_rig, живое применение")
	quit(0 if _failures == 0 else 1)


func _test_settings_resource() -> void:
	_check(DefaultSettings.get_script() == SettingsScript,
			"default_vr_debug.tres должен быть RallyVRDebugSettings")
	_check(RigScene.instantiate().get_script() == RigScript,
			"vr_driver_rig.tscn должен нести скрипт RallyVRDriverRig")
	# Файл по умолчанию обязан давать полный 6DoF в заезде: автокалибровка
	# включена, иначе LOCKED-режим компенсирует перемещения головы каждый
	# кадр и камера остаётся только на поворотах (к рулю не приблизиться).
	_check(DefaultSettings.auto_seat_calibration == true,
			"default_vr_debug.tres должен включать автокалибровку (6DoF), получено %s"
			% DefaultSettings.auto_seat_calibration)


func _test_settings_defaults() -> void:
	var s = SettingsScript.new()
	# Дефолты скрипта = прежнее поведение кода vr_mode.gd (до выноса в ресурс).
	# Проверяем именно .new(): файл default_vr_debug.tres можно настраивать
	# под себя, не ломая контракт дефолтов.
	_check(s.default_eye_height == 1.6,
			"default_eye_height должен быть 1.6, получено %s" % s.default_eye_height)
	_check(s.seat_offset == Vector3.ZERO, "seat_offset по умолчанию нулевой")
	_check(s.seat_yaw_offset_deg == 0.0, "seat_yaw_offset_deg по умолчанию 0")
	_check(s.auto_seat_calibration == true, "автокалибровка посадки включена по умолчанию")
	_check(s.seat_calibration_timeout == 3.0,
			"запасной таймаут калибровки — 3 с, получено %s" % s.seat_calibration_timeout)
	_check(s.seat_settle_time == 0.5, "окно устойчивости посадки — 0.5 с")
	_check(s.seat_settle_tolerance == 0.02, "допуск окна устойчивости — 2 см")
	_check(s.seat_min_pose_length == 0.05, "порог начала трекинга — прежние 0.05")
	_check(s.headset_near == 0.05,
			"headset_near должен быть 0.05, получено %s" % s.headset_near)
	_check(s.headset_far == 850.0,
			"headset_far должен быть 850.0, получено %s" % s.headset_far)
	_check(s.world_scale == 1.0, "world_scale по умолчанию 1.0")
	_check(s.lobby_side_offset == 4.5,
			"lobby_side_offset должен быть 4.5, получено %s" % s.lobby_side_offset)
	_check(s.lobby_back_offset == 8.0,
			"lobby_back_offset должен быть 8.0, получено %s" % s.lobby_back_offset)
	_check(s.lobby_yaw_offset_deg == 0.0, "lobby_yaw_offset_deg по умолчанию 0")
	_check(s.lobby_ground_ray_up == 8.0, "lobby_ground_ray_up должен быть 8.0")
	_check(s.lobby_ground_ray_down == 12.0, "lobby_ground_ray_down должен быть 12.0")
	_check(s.render_scale == 1.0, "render_scale по умолчанию 1.0 (как раньше)")
	_check(s.msaa == 0, "msaa по умолчанию выкл (как раньше)")
	_check(s.debanding == false, "debanding по умолчанию выкл (как раньше)")
	_check(s.foveation_level_override == -1,
			"foveation по умолчанию берётся из настроек проекта")
	_check(s.foveation_dynamic_override == -1,
			"foveation_dynamic по умолчанию берётся из настроек проекта")
	_check(s.disable_vsync == true, "V-Sync при VR отключается (как раньше)")
	_check(s.sync_physics_to_refresh == true, "физика подстраивается под частоту шлема (как раньше)")
	_check(s.overlay_enabled == true, "плашка по умолчанию включена")
	_check(s.overlay_font_size == 32, "кегль плашки должен быть 32")
	_check(s.overlay_pixel_size == 0.001, "pixel_size плашки должен быть 0.001")
	_check(s.overlay_offset == Vector3(0, -0.32, -0.8), "offset плашки должен быть (0, -0.32, -0.8)")
	_check(s.overlay_no_depth_test == true, "плашка рисуется поверх сцены (как раньше)")
	_check(s.debug_overlay == false, "панель отладки по умолчанию выключена")
	_check(s.debug_seat_marker == false, "маркер посадки по умолчанию выключен")
	_check(s.action_threshold == 0.15, "порог кнопок контроллеров должен быть 0.15")
	_check(s.steer_deadzone == 0.15, "мёртвая зона стика должна быть 0.15")


func _test_autoload_scene_structure() -> void:
	var vr = _vr_mode_scene().instantiate()
	root.add_child(vr)
	var vp = vr.get_node_or_null("XRViewport")
	_check(vp != null and vp is SubViewport,
			"в scenes/vr/vr_mode.tscn должен быть узел XRViewport (SubViewport)")
	_check(vp.render_target_update_mode == SubViewport.UPDATE_DISABLED,
			"XRViewport до включения VR не должен рендерить (UPDATE_DISABLED)")
	_check(vp.use_xr == false, "use_xr включается только из vr_mode.start()")
	var rig_node = vr.get_node_or_null("XRViewport/DriverXR")
	_check(rig_node != null and rig_node.get_script() == RigScript,
			"под XRViewport должен стоять инстанс vr_driver_rig.tscn (DriverXR)")
	_check(vr.rig != null and vr.head_mount != null and vr.headset != null and vr.overlay != null,
			"vr_mode._ready должен связать узлы rig'а по именам")
	_check(is_equal_approx(vr.headset.far, 850.0)
			and is_equal_approx(vr.headset.near, 0.05),
			"камера шлема в rig-сцене должна иметь прежние near/far")
	var left_node = vr.get_node_or_null("XRViewport/DriverXR/Left")
	var right_node = vr.get_node_or_null("XRViewport/DriverXR/Right")
	_check(left_node != null and right_node != null,
			"контроллеры должны быть детьми XROrigin3D (не HeadMount)")
	_check(left_node.tracker == &"left_hand" and right_node.tracker == &"right_hand",
			"трекеры контроллеров: left_hand / right_hand")
	var overlay_node = rig_node.get_node("HeadMount/Headset/Overlay")
	_check(overlay_node is Label3D, "плашка в шлеме — Label3D")
	_check(overlay_node.position == Vector3(0, -0.32, -0.8), "плашка стоит на прежнем месте")
	_check(overlay_node.visible == true, "плашка по умолчанию видна")
	_check(rig_node.get_node("HeadMount/Headset/DebugInfo").visible == false,
			"панель отладки по умолчанию скрыта")
	var seat_marker = rig_node.get_node_or_null("SeatDebug")
	_check(seat_marker != null and seat_marker is MeshInstance3D and seat_marker.visible == false,
			"маркер точки посадки существует и по умолчанию скрыт")
	vr.free()


func _test_apply_settings_to_rig() -> void:
	var rig = RigScene.instantiate()
	root.add_child(rig)
	_check(rig.s_settings().resource_path == "res://data/vr/default_vr_debug.tres",
			"rig без переопределения берёт default_vr_debug.tres")
	var s = rig.s_settings().duplicate()
	s.headset_far = 900.0
	s.headset_near = 0.1
	s.overlay_enabled = false
	s.overlay_font_size = 44
	s.overlay_pixel_size = 0.002
	s.overlay_offset = Vector3(0.1, -0.4, -0.9)
	s.overlay_no_depth_test = false
	s.debug_overlay = true
	s.debug_seat_marker = true
	s.seat_offset = Vector3(0.1, -0.05, 0.2)
	rig.debug_settings = s
	rig.apply_settings()
	var headset = rig.get_node("HeadMount/Headset")
	_check(headset.far == 900.0, "headset_far применяется из ресурса, получено %s" % headset.far)
	_check(is_equal_approx(headset.near, 0.1), "headset_near применяется из ресурса")
	var overlay_node = rig.get_node("HeadMount/Headset/Overlay")
	_check(overlay_node.visible == false, "overlay_enabled=false прячет плашку")
	_check(overlay_node.font_size == 44, "кегль плашки применяется из ресурса")
	_check(is_equal_approx(overlay_node.pixel_size, 0.002),
			"pixel_size плашки применяется из ресурса")
	_check(overlay_node.position == Vector3(0.1, -0.4, -0.9), "offset плашки применяется из ресурса")
	_check(overlay_node.no_depth_test == false, "no_depth_test применяется из ресурса")
	_check(rig.get_node("HeadMount/Headset/DebugInfo").visible == true,
			"debug_overlay=true показывает панель отладки")
	_check(rig.get_node("SeatDebug").visible == true,
			"debug_seat_marker=true показывает маркер посадки")
	_check(rig.get_node("SeatDebug").position == Vector3(0.1, -0.05, 0.2),
			"маркер посадки стоит в точке глаз (seat_offset), получено %s"
					% rig.get_node("SeatDebug").position)
	rig.free()


func _test_apply_settings_to_vrmode() -> void:
	var vr = _vr_mode_scene().instantiate()
	root.add_child(vr)
	var s = vr.s_settings().duplicate()
	s.msaa = 2
	s.debanding = true
	s.world_scale = 1.25
	s.render_scale = 1.5
	vr.rig.debug_settings = s
	vr._apply_render_settings()
	var vp = vr.get_node("XRViewport")
	_check(vp.msaa_3d == Viewport.MSAA_4X, "MSAA стерео-viewport'а применяется из ресурса")
	_check(vp.use_debanding == true, "дебандинг применяется из ресурса")
	_check(vp.render_target_update_mode == SubViewport.UPDATE_ALWAYS,
			"при включённом VR viewport рендерит каждый кадр")
	_check(XRServer.world_scale == 1.25, "мировой масштаб применяется к XRServer")
	XRServer.world_scale = 1.0
	vr.free()


func _test_seat_and_lobby_math() -> void:
	var vr = _vr_mode_scene().instantiate()
	var s = vr.s_settings()
	# Стартовая поза глаз выводится из текущих настроек (файл можно настраивать).
	_check(vr._seat_initial_pose() == Vector3(0, s.default_eye_height, 0),
			"стартовая поза глаз = default_eye_height, получено %s"
					% vr._seat_initial_pose())
	var fwd: Vector3 = vr._flat_forward(Transform3D.IDENTITY)
	_check(fwd == Vector3(0, 0, -1), "машина по -Z: «вперёд» без наклона — FORWARD")
	var spot: Vector3 = vr._lobby_spot(Transform3D.IDENTITY, fwd, s)
	_check(spot == Vector3(s.lobby_side_offset, 0, s.lobby_back_offset),
			"зритель лобби: lobby_side_offset вбок и lobby_back_offset позади, получено %s" % spot)
	# Мёртвая зона руля и порог кнопок должны читаться из ресурса.
	_check(s.steer_deadzone > 0.0 and s.action_threshold > 0.0,
			"пороги ввода заданы в ресурсе")
	vr.free()


func _test_seat_calibration_settle() -> void:
	var vr = _vr_mode_scene().instantiate()
	root.add_child(vr)
	var s = vr.s_settings().duplicate()
	s.seat_settle_time = 0.3
	s.seat_settle_tolerance = 0.02
	s.seat_calibration_timeout = 0.0
	s.seat_offset = Vector3.ZERO
	# Этот тест проверяет автокалибровку — включаем её явно, не зависим от файла.
	s.auto_seat_calibration = true
	vr.rig.debug_settings = s
	# Точка кабины в мире и базис рига: глаза считаются как rig + поза шлема —
	# именно так Godot 4.7 собирает XR-кадр (world_origin * поза).
	var marker := Vector3(1.0, 0.6, -2.0)
	var basis: Basis = vr.rig.global_transform.basis
	vr._seat_reset()
	# Разогрев рантайма (Virtual Desktop): поза растёт от нуля. Прежняя
	# одноразовая калибровка фиксировала посадку по первой маленькой позе,
	# и глаза оказывались над кабиной («камера на крыше»).
	vr.headset.position = Vector3(0.02, 0.04, 0)
	vr._update_seat(0.1, s, marker)
	_check(vr._seat_state == vr.SeatState.SETTLING
			and vr.rig.global_position == marker
					+ basis * (s.seat_offset - vr._seat_initial_pose()),
			"поза меньше seat_min_pose_length не калибрует посадку: риг на стартовой высоте глаз")
	vr.headset.position = Vector3(0, 1.55, 0)
	vr._update_seat(0.1, s, marker)
	_check(vr._seat_state == vr.SeatState.SETTLING,
			"первая же поза не должна фиксировать посадку сразу")
	# Пока идёт калибровка, глаза уже ровно в маркере кабины: посадка не
	# зависит от оценки default_eye_height (она может врать на полметра).
	_check(vr.rig.global_position + basis * vr.headset.position == marker + basis * s.seat_offset,
			"во время калибровки глаза стоят в маркере, получено %s"
				% (vr.rig.global_position + basis * vr.headset.position))
	_check(vr._seat_status(s) == s.debug_seat_settling,
			"пока окно копится, панель отладки показывает «калибрует»")
	vr._update_seat(0.1, s, marker)
	vr._update_seat(0.1, s, marker)
	vr._update_seat(0.2, s, marker)
	_check(vr._seat_state == vr.SeatState.SEATED,
			"после окна устойчивости посадка фиксируется по устойчивой позе")
	_check(vr.rig.global_position == marker + basis * (s.seat_offset - Vector3(0, 1.55, 0)),
			"rig = маркер - поза + seat_offset, получено %s" % vr.rig.global_position)
	_check(vr.rig.global_position + basis * vr.headset.position == marker + basis * s.seat_offset,
			"глаза (rig + поза) стоят ровно в маркере кабины + seat_offset")
	_check(vr._seat_status(s) == s.debug_seat_done, "после калибровки статус «готова»")
	# Полный 6DoF после фиксации: наклон головы к рулю (вперёд), вбок и вверх
	# двигает глаза на то же расстояние — камера не на шарнире.
	var eyes_at_lock: Vector3 = vr.rig.global_position + basis * vr.headset.position
	var lean := Vector3(0.12, -0.08, -0.35)
	vr.headset.position = Vector3(0, 1.55, 0) + lean
	vr._update_seat(0.016, s, marker)
	var eyes_after_lean: Vector3 = vr.rig.global_position + basis * vr.headset.position
	_check((eyes_after_lean - eyes_at_lock).is_equal_approx(basis * lean),
			"SEATED: наклон головы к рулю двигает глаза на %s, получено %s"
			% [basis * lean, eyes_after_lean - eyes_at_lock])
	vr.headset.position = Vector3(0, 1.55, 0)
	vr._update_seat(0.016, s, marker)
	# Правка seat_offset в инспекторе применяется сразу, без перекалибровки.
	s.seat_offset = Vector3(0.1, -0.05, 0.2)
	vr._update_seat(0.016, s, marker)
	_check(vr.rig.global_position == marker + basis * (s.seat_offset - Vector3(0, 1.55, 0)),
			"seat_offset применяется каждый кадр, получено %s" % vr.rig.global_position)
	s.seat_offset = Vector3.ZERO
	# Ездящая поза перезапускает окно и не даёт зафиксировать посадку в движении.
	vr._seat_reset()
	vr.headset.position = Vector3(0, 1.55, 0)
	vr._update_seat(0.1, s, marker)
	for offset in [0.2, 0.5, 1.0]:
		vr.headset.position = Vector3(0, 1.55 + offset, 0)
		vr._update_seat(0.1, s, marker)
	_check(vr._seat_state == vr.SeatState.SETTLING, "скачущая поза не фиксирует посадку")
	# Запасной таймаут: сколько бы поза ни прыгала, по истечении лимита глаза
	# садятся в маркер кабины — «крыша» в начале заезда исключается.
	s.seat_calibration_timeout = 0.5
	var last_pose: Vector3 = vr.headset.position
	vr._update_seat(0.1, s, marker)
	vr._update_seat(0.1, s, marker)
	vr._update_seat(0.2, s, marker)
	_check(vr._seat_state == vr.SeatState.SEATED
			and vr.rig.global_position == marker + basis * (s.seat_offset - last_pose),
			"по таймауту посадка фиксируется по текущей позе, rig %s"
					% vr.rig.global_position)
	# Ручной режим: жёсткая фиксация — глаза каждый кадр ровно в маркере плюс
	# seat_offset, какой бы ни была поза рантайма.
	s.auto_seat_calibration = false
	vr._update_seat(0.1, s, marker)
	_check(vr._seat_state == vr.SeatState.LOCKED,
			"автокалибровка выключена — жёсткая фиксация глаз в маркере")
	for pose in [Vector3(0, 1.55, 0), Vector3(0.3, 0.7, -0.1)]:
		vr.headset.position = pose
		vr._update_seat(0.016, s, marker)
		_check(vr.rig.global_position + basis * pose == marker + basis * s.seat_offset,
				"жёсткая посадка: глаза в маркере + seat_offset, поза %s" % pose)
	s.seat_offset = Vector3(0.2, 0.0, 0.0)
	vr._update_seat(0.016, s, marker)
	_check(vr.rig.global_position + basis * vr.headset.position
					== marker + basis * s.seat_offset,
			"в жёстком режиме seat_offset тоже применяется каждый кадр")
	# Риг повёрнут по ходу машины: поправка pose/seat_offset считается в его
	# базисе, поэтому глаза всё равно попадают в маркер + seat_offset.
	var yaw := Basis(Vector3.UP, deg_to_rad(37.0))
	vr.rig.global_transform.basis = yaw
	vr.headset.position = Vector3(0.1, 1.62, -0.2)
	vr._update_seat(0.016, s, marker)
	_check((vr.rig.global_position + yaw * vr.headset.position).is_equal_approx(
					marker + yaw * s.seat_offset),
			"при повёрнутом ригe глаза стоят в маркере + seat_offset, получено %s"
					% (vr.rig.global_position + yaw * vr.headset.position))
	# Возврат автокалибровки — снова ждём устойчивую позу.
	s.auto_seat_calibration = true
	vr._update_seat(0.1, s, marker)
	_check(vr._seat_state == vr.SeatState.SETTLING,
			"включение автокалибровки перезапускает калибровку на лету")
	vr.free()


func _test_overlay_texts() -> void:
	var s = DefaultSettings
	# Меню переехало в шлем: плашка больше не отсылает к монитору.
	_check(s.overlay_menu_text == "МЕНЮ В ШЛЕМЕ — стик и луч, A — выбрать",
			"текст плашки в менюах указывает на меню в шлеме")
	_check(s.overlay_pause_text == "ПАУЗА — меню в шлеме, кнопка меню — продолжить",
			"текст плашки на паузе указывает на меню в шлеме")
	_check(not s.overlay_menu_text.contains("ПК") and not s.overlay_pause_text.contains("ПК"),
			"плашка не должна требовать монитора ПК")
	_check(s.overlay_speed_text % [120, "4"] == "120 км/ч   4",
			"формат скорости: %d — км/ч, %s — передача")
	var debug_text: String = s.overlay_debug_text % [90, 72.0, 2000, 1000, s.debug_seat_done]
	_check(debug_text.contains("90") and debug_text.contains("72.0")
			and debug_text.contains("2000") and debug_text.contains("готова"),
			"шаблон панели отладки подставляет FPS, частоту, размер кадра и статус")


func _test_project_godot_autoload() -> void:
	# Читаем сам файл, а не ProjectSettings: тест проверяет контракт проекта,
	# а override.cfg/локальные настройки редактора его менять не должны.
	var cfg := ConfigFile.new()
	_check(cfg.load("res://project.godot") == OK, "project.godot должен читаться")
	_check(String(cfg.get_value("autoload", "VRMode", ""))
			== "*res://scenes/vr/vr_mode.tscn",
			"autoload VRMode должен указывать на сцену scenes/vr/vr_mode.tscn")
	_check(bool(cfg.get_value("xr", "openxr/enabled", false)),
			"OpenXR должен оставаться включённым при старте проекта")


## Корпус за машиной: доля крена, предел, переворот, выключатель, посадка с
## наклонённым ригом и сглаживание. Голова трекается OpenXR, поэтому глаза
## по-прежнему rig + поза = маркер + seat_offset при любом наклоне кузова.
func _test_body_follow() -> void:
	var vr = _vr_mode_scene().instantiate()
	root.add_child(vr)
	var s = vr.s_settings().duplicate()
	s.body_follow_enabled = true
	s.body_follow_roll = 0.5
	s.body_follow_pitch = 0.3
	s.body_follow_max_deg = 30.0
	s.body_follow_response = 3.0
	s.seat_yaw_offset_deg = 0.0
	vr.rig.debug_settings = s
	var course := Basis.IDENTITY
	var limit := deg_to_rad(30.0)
	# Крен 1 рад: доля 0.5 даёт 0.5 рад — ниже предела.
	var tilt: Basis = vr._body_tilt(Basis(Vector3(0, 0, 1), 1.0), course, s)
	var tilt_euler := tilt.get_euler(Basis.EULER_ORDER_YXZ)
	_check(is_equal_approx(tilt_euler.z, 0.5),
			"корпус получает долю крена 0.5 от 1 рад, получено %s" % tilt_euler.z)
	# Переворот (почти 3 рад): предел 30° держит горизонт, а не «догоняет» машину вверх ногами.
	tilt_euler = vr._body_tilt(Basis(Vector3(0, 0, 1), 3.0), course, s).get_euler(Basis.EULER_ORDER_YXZ)
	_check(is_equal_approx(tilt_euler.z, limit),
			"при перевороте крен корпуса ограничен пределом 30°, получено %s" % tilt_euler.z)
	tilt_euler = vr._body_tilt(Basis(Vector3(0, 0, 1), -3.0), course, s).get_euler(Basis.EULER_ORDER_YXZ)
	_check(is_equal_approx(tilt_euler.z, -limit),
			"предел симметричен: переворот в другую сторону тоже 30°, получено %s" % tilt_euler.z)
	# Тангаж: нос вниз на 0.4 рад при доле 0.3 даёт 0.12 рад.
	tilt_euler = vr._body_tilt(Basis(Vector3.RIGHT, 0.4), course, s).get_euler(Basis.EULER_ORDER_YXZ)
	_check(is_equal_approx(tilt_euler.x, 0.12),
			"тангаж корпуса — доля 0.3 от 0.4 рад, получено %s" % tilt_euler.x)

	var roll_car := Transform3D(Basis(Vector3(0, 0, 1), 1.0), Vector3(1.0, 0.6, -2.0))
	# Выключатель: риг смотрит только по курсу, как раньше.
	s.body_follow_enabled = false
	vr._body_ready = false
	vr._drive_rig(roll_car, 0.0)
	var flat := Basis.looking_at(vr._flat_forward(roll_car), Vector3.UP)
	_check(vr.rig.global_transform.basis.is_equal_approx(flat),
			"body_follow_enabled=false: риг по курсу, без крена")

	# Включено: риг наклонён на долю крена; глаза по-прежнему в маркере + seat_offset.
	s.body_follow_enabled = true
	s.seat_offset = Vector3.ZERO
	vr._body_ready = false
	vr._drive_rig(roll_car, 0.0)
	var rig_basis: Basis = vr.rig.global_transform.basis
	_check(is_equal_approx(rig_basis.get_euler(Basis.EULER_ORDER_YXZ).z, 0.5),
			"включённый корпус: риг наклонён на долю крена 0.5")
	vr._seat_state = vr.SeatState.SEATED
	vr._seat_locked_pose = Vector3(0, 1.55, 0)
	# Голова в зафиксированной позе: глаза ровно в маркере + seat_offset, даже с наклонным ригом.
	vr.headset.position = Vector3(0, 1.55, 0)
	vr._update_seat(0.016, s, roll_car.origin)
	var eyes: Vector3 = vr.rig.global_position + rig_basis * vr.headset.position
	_check(eyes.is_equal_approx(roll_car.origin + rig_basis * s.seat_offset),
			"наклонённый риг: глаза стоят в маркере + seat_offset, получено %s" % eyes)
	# 6DoF: голова ушла вбок и вперёд — глаза смещаются в системе рига, посадка не сбивается.
	vr.headset.position = Vector3(0.2, 1.55, -0.3)
	vr._update_seat(0.016, s, roll_car.origin)
	var moved: Vector3 = vr.rig.global_position + rig_basis * vr.headset.position
	_check(moved.is_equal_approx(roll_car.origin + rig_basis * (s.seat_offset + Vector3(0.2, 0, -0.3))),
			"голова двигается в риге: 6DoF сохранён при наклоне корпуса, получено %s" % moved)

	# Сглаживание: за короткий кадр корпус только догоняет машину, не прыгает.
	vr._body_ready = true
	vr._body_basis = Basis.IDENTITY
	vr._drive_rig(roll_car, 0.05)
	var eased: float = vr.rig.global_transform.basis.get_euler(Basis.EULER_ORDER_YXZ).z
	_check(eased > 0.0 and eased < 0.5,
			"корпус догоняет машину плавно: за 0.05 с крен %s, цель 0.5" % eased)
	vr.free()


func _test_menu_settings_resource() -> void:
	var defaults = load("res://data/vr/default_vr_menu.tres")
	_check(defaults != null and defaults.get_script() == MenuSettingsScript,
			"default_vr_menu.tres должен быть RallyVRMenuSettings")
	var fresh = MenuSettingsScript.new()
	_check(fresh.pointer_length_m == 3.0, "длина луча по умолчанию 3 м")
	_check(fresh.stick_threshold == 0.6, "порог стика по умолчанию 0.6")
	_check(fresh.accept_input == &"primary_click" and fresh.back_input == &"secondary_click",
			"A/X подтверждает, B/Y — назад")
	_check(fresh.menu_input == &"menu_button", "кнопка меню открывает меню в заезде")
	_check(fresh.summary_format.count("%s") == 6, "сводка старта: 6 полей")
	_check(fresh.layout() != null and fresh.layout().get("time_labels").size() == 5,
			"подписи времени суток берутся из RallyMenuLayout (5 пунктов)")


func _test_menu_panel_scene() -> void:
	var panel = MenuPanelScene.instantiate()
	_check(panel.get_script() == load("res://scripts/vr/vr_menu/vr_menu_panel.gd"),
			"vr_menu_panel.tscn должен нести vr_menu_panel.gd")
	_check(panel.main_screen != null and panel.garage_screen != null
			and panel.track_screen != null and panel.start_screen != null,
			"в сцене панели подключены все четыре экрана: main, garage, track, start")
	_check(panel.get_node_or_null("Quad") is MeshInstance3D and panel.get_node_or_null("Screen") is SubViewport,
			"панель: квад для картинки и SubViewport экрана меню")
	panel.free()
	var rig_node = RigScene.instantiate()
	root.add_child(rig_node)
	var menu_node = rig_node.get_node_or_null("HeadMount/Headset/MenuPanel")
	_check(menu_node != null and menu_node.get_script() == load("res://scripts/vr/vr_menu/vr_menu_panel.gd"),
			"в риге под HeadMount/Headset стоит MenuPanel — меню едет с головой")
	for hand in ["Left", "Right"]:
		var pointer = rig_node.get_node_or_null(hand + "/Pointer")
		_check(pointer is MeshInstance3D and not pointer.visible,
				"у контроллера %s есть луч-указатель Pointer, по умолчанию скрыт" % hand)
	rig_node.free()


func _test_menu_lobby_and_race() -> void:
	var vr = _vr_mode_scene().instantiate()
	root.add_child(vr)
	var menu = vr.menu
	_check(menu != null, "VRMode связывает меню в шлеме (vr.menu)")
	if menu == null:
		vr.free()
		return
	menu.set_race_mode(false)
	_check(menu.is_open(), "в лобби меню открыто: без него выбрать нечего")
	_check(menu._current != null and menu._current.scene_file_path == "res://scenes/vr/menu/vr_screen_main.tscn",
			"в лобби открыт главный экран меню")
	menu.set_race_mode(true)
	_check(not menu.is_open(), "в заезде меню закрыто: открывает его кнопка меню")
	menu.open()
	_check(menu.is_open() and paused, "меню в заезде ставит игру на паузу")
	menu.close()
	_check(not paused, "закрытие меню в заезде снимает паузу")
	# Луч из-под головы в центр панели: попадание в центр экрана (640, 360).
	menu.open()
	var right = vr.rig.get_node("Right")
	right.global_transform = Transform3D(Basis.IDENTITY, menu.global_position + Vector3(0, 0, 0.5))
	var hit: Dictionary = menu._ray_hit(right)
	_check(not hit.is_empty() and hit["pos"].is_equal_approx(Vector2(640, 360)),
			"луч в центр панели попадает в центр экрана, получено %s" % str(hit))
	_check(not hit.is_empty() and is_equal_approx(hit["distance"], 0.5),
			"расстояние до панели считается по лучу")
	right.global_transform = Transform3D(Basis.IDENTITY, menu.global_position + Vector3(0, 0, -0.5))
	_check(menu._ray_hit(right).is_empty(), "луч с обратной стороны панели не попадает")
	menu.close()
	_check(menu._stick_direction(Vector2(0.9, 0.1)) == &"ui_right"
			and menu._stick_direction(Vector2(0.0, -0.8)) == &"ui_down"
			and menu._stick_direction(Vector2(0.0, 0.8)) == &"ui_up"
			and menu._stick_direction(Vector2(-0.8, 0.0)) == &"ui_left"
			and menu._stick_direction(Vector2(0.1, 0.1)) == &"",
			"стик: направления — ui_*, слабое отклонение — ничего")
	vr.free()


## Экраны читают RallyGame и не держат своего состояния: подписи появляются,
## главный экран переключает режимы лобби и заезда.
## Кнопка меню открывает панель и из закрытого состояния: опрос кнопок стоит
## до раннего выхода по _open, иначе в заезде меню не откроется никогда.
func _test_menu_button_polled_while_closed() -> void:
	var source: String = FileAccess.get_file_as_string("res://scripts/vr/vr_menu/vr_menu_panel.gd")
	var body := source.split("func _process(delta: float)", true, 1)
	_check(body.size() == 2, "у панели меню есть _process")
	if body.size() != 2:
		return
	var process_body: String = body[1].split("\nfunc ", true, 1)[0]
	var poll := process_body.find("_update_buttons()")
	var closed_exit := process_body.find("if not _open")
	_check(poll >= 0 and closed_exit >= 0 and poll < closed_exit,
			"_update_buttons() вызывается до раннего выхода по закрытому меню")


func _test_menu_screens_read_game() -> void:
	var game = root.get_node_or_null("RallyGame")
	_check(game != null, "RallyGame — autoload, на котором держится меню")
	if game == null:
		return
	var menu_settings = load("res://data/vr/default_vr_menu.tres")
	var screens := {
		"res://scenes/vr/menu/vr_screen_main.tscn": "main",
		"res://scenes/vr/menu/vr_screen_garage.tscn": "garage",
		"res://scenes/vr/menu/vr_screen_track.tscn": "track",
		"res://scenes/vr/menu/vr_screen_start.tscn": "start",
	}
	for path in screens:
		var screen = (load(path) as PackedScene).instantiate()
		_check(screen.get_script() != null and screen.get_script().get_base_script() == BaseScreenScript,
				"экран %s наследует vr_menu_screen.gd" % screens[path])
		screen.setup(menu_settings, game, false)
		root.add_child(screen)
		screen.on_enter()
		match screens[path]:
			"main":
				_check(screen._lobby_box.visible and not screen._race_box.visible,
						"главный экран в лобби показывает кнопки лобби")
			"garage":
				_check(screen._vehicle_label.text.contains(":") and screen._setup_label.text.contains(":"),
						"гараж подписывает машину и пресет из RallyGame")
			"track":
				_check(screen._track_label.text.contains(":") and screen._time_label.text.contains(":")
						and screen._transmission_label.text.contains(":"),
						"трасса и условия подписаны из RallyGame и RallyMenuLayout")
			"start":
				_check(screen._summary_label.text.contains("Трасса:") and screen._summary_label.text.contains("Коробка:"),
						"старт показывает сводку выбора")
		root.remove_child(screen)
		screen.free()


func _test_hardcode_left_vr_mode() -> void:
	var file := FileAccess.open("res://scripts/vr_mode.gd", FileAccess.READ)
	var src := file.get_as_text()
	var snippets := [
		"DEFAULT_EYE_HEIGHT", "850.0", "1.6", "font_size = 32",
		"0.001", "-0.32", "4.5", "8.0", "0.15",
	]
	for snippet in snippets:
		_check(not src.contains(snippet),
				"в vr_mode.gd не должно остаться зашитого числа %s" % snippet)
