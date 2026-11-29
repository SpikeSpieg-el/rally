## Полный пульт VR/OpenXR: посадка водителя, камера шлема, зритель в лобби,
## рендер и качество картинки в шлеме, плашка-оверлей, пороги ввода и отладка.
##
## Раньше эти числа были константами и Vector3 внутри vr_mode.gd. Теперь это
## ресурс, res://data/vr/default_vr_debug.tres — правится в инспекторе Godot.
## Удобнее всего через сцену автозагрузки: откройте scenes/vr/vr_mode.tscn,
## выберите узел XRViewport/DriverXR и правьте поле **Debug Settings** —
## группы раскрываются в инспекторе, плашка и камера шлема в rig-сцене
## обновляются на глазах (@tool). Сам риг — сцена scenes/vr/vr_driver_rig.tscn:
## узлы Headset / Overlay / SeatDebug переименовываются и двигаются в редакторе,
## а их рабочие значения применяет этот ресурс.
@tool
class_name RallyVRDebugSettings
extends Resource

## Путь к ресурсу по умолчанию: его грузят null-safe геттеры, когда поле пустое.
const DEFAULT_PATH := "res://data/vr/default_vr_debug.tres"

@export_group("Посадка водителя")
## Стартовая высота глаз над полом (reference space «Local Floor») до первой
## калибровки посадки по факту трекинга.
@export_range(0.4, 2.5, 0.01) var default_eye_height: float = 1.6
## Постоянная поправка к посадке поверх точки кабины (маркер CamCockpit):
## вбок, вверх/вниз, вперёд/назад в метрах. Действует и до калибровки, и после.
@export var seat_offset: Vector3 = Vector3.ZERO
## Разворот посадки вокруг вертикали, градусы. 0 — смотреть по ходу машины.
@export_range(-180.0, 180.0, 0.5, "degrees") var seat_yaw_offset_deg: float = 0.0
## Автоматическая калибровка посадки по трекингу: глаза ставятся в маркер
## кабины (CamCockpit), как только поза шлема устоится. Выключите, чтобы
## посадка всегда стояла на фиксированной высоте глаз (поле выше) — пригодится,
## если рантайм отдаёт кривую позу.
@export var auto_seat_calibration: bool = true
## Сколько секунд поза шлема должна простоять на месте, прежде чем посадка
## зафиксируется. Рантаймы вроде Virtual Desktop отдают первую позу «разогревом»
## (маленькую, потом настоящую высоту): одноразовая фиксация по первой позе
## сажала камеру над кабиной — «крыша» вместо первого лица.
@export_range(0.1, 3.0, 0.05, "suffix:s") var seat_settle_time: float = 0.5
## Допуск окна устойчивости, м: если поза ушла от точки старта окна больше
## этого, отсчёт начинается заново.
@export_range(0.005, 0.2, 0.005, "suffix:m") var seat_settle_tolerance: float = 0.02
## Минимальная длина вектора позы, м, ниже которой трекинг считается ещё не
## начавшимся (поза нулевая до первого кадра трекинга).
@export_range(0.01, 1.0, 0.01, "suffix:m") var seat_min_pose_length: float = 0.05

@export_group("Камера шлема")
## Ближняя плоскость отсечения стерео-камеры, м.
@export_range(0.01, 1.0, 0.01) var headset_near: float = 0.05
## Дальняя плоскость отсечения стерео-камеры, м (должна покрывать всю трассу).
@export_range(50.0, 2000.0, 10.0) var headset_far: float = 850.0
## Мировой масштаб XRServer: 1.0 — мир в натуральную величину.
@export_range(0.1, 10.0, 0.01) var world_scale: float = 1.0

@export_group("Зритель в лобби")
## Смещение зрителя вбок от машины в менюах, м (вправо по ходу машины).
@export_range(0.0, 30.0, 0.1) var lobby_side_offset: float = 4.5
## Смещение зрителя назад от машины в менюах, м.
@export_range(0.0, 60.0, 0.1) var lobby_back_offset: float = 8.0
## Дополнительный разворот взгляда зрителя вокруг вертикали, градусы.
@export_range(-180.0, 180.0, 1.0, "degrees") var lobby_yaw_offset_deg: float = 0.0
## Луч по земле, ставящий зрителя на рельеф: вверх от точки, м.
@export_range(0.0, 50.0, 0.5) var lobby_ground_ray_up: float = 8.0
## Луч по земле: вниз под точку, м.
@export_range(0.0, 80.0, 0.5) var lobby_ground_ray_down: float = 12.0

@export_group("Рендер в шлеме")
## Множитель разрешения стерео-рендера (OpenXR render_target_size_multiplier).
## 1.0 — рекомендованное шлемом; выше — резче и тяжелее, ниже — быстрее.
@export_range(0.5, 4.0, 0.05) var render_scale: float = 1.0
## MSAA стерео-viewport'а: 0 — выкл, 1 — 2x, 2 — 4x, 3 — 8x (как Viewport.MSAA_3D).
@export_range(0, 3, 1) var msaa: int = 0
## Дебандинг стерео-viewport'а: убирает полосы на небе и тумане, стоит тактов.
@export var debanding: bool = false
## Уровень фиксации OpenXR (foveation): -1 — брать из настроек проекта
## (Project Settings → XR → Foveation Level), 0..3 — переопределить после
## старта сессии (свойство OpenXRInterface доступно после initialize).
@export_range(-1, 3, 1) var foveation_level_override: int = -1
## Динамическая фиксация OpenXR: -1 — как в настройках проекта, 0 — выкл, 1 — вкл.
@export_range(-1, 1, 1) var foveation_dynamic_override: int = -1

@export_group("Качество и производительность")
## Отключать V-Sync монитора при старте VR: OpenXR сам ведёт кадры по частоте
## шлема, и V-Sync движка с этим конфликтует.
@export var disable_vsync: bool = true
## Подгонять частоту физики под частоту обновления шлема при старте сессии:
## без этого картинка в шлеме дёргается (интерполяция физики в VR не включена).
@export var sync_physics_to_refresh: bool = true

@export_group("Плашка в шлеме")
## Рисовать плашку-оверлей: скорость/передача в заезде, подсказки меню и паузы.
@export var overlay_enabled: bool = true
## Кегль плашки, px.
@export_range(8, 96, 1) var overlay_font_size: int = 32
## Размер одного «пикселя» плашки в метрах: 0.001 — миллиметр.
@export_range(0.0002, 0.01, 0.0001) var overlay_pixel_size: float = 0.001
## Смещение плашки относительно головы: обычно вниз (−Y) и вперёд (−Z), м.
@export var overlay_offset: Vector3 = Vector3(0.0, -0.32, -0.8)
## Рисовать плашку поверх сцены без проверки глубины.
@export var overlay_no_depth_test: bool = true
## Текст плашки в менюах.
@export var overlay_menu_text: String = "МЕНЮ — УПРАВЛЕНИЕ НА МОНИТОРЕ ПК"
## Текст плашки на паузе.
@export var overlay_pause_text: String = "ПАУЗА — меню на экране ПК"
## Формат строки заезда: %d — скорость км/ч, %s — передача.
@export var overlay_speed_text: String = "%d км/ч   %s"

@export_group("Отладка")
## Панель отладки в шлеме: FPS, частота шлема, размер кадра рендера и статус
## калибровки посадки — для подбора render_scale и проверки посадки.
@export var debug_overlay: bool = false
## Показывать маркер точки посадки (глаз) в кабине: красный шар на месте,
## где трекинг сел в CamCockpit — виден и с монитора, и из-под шлема.
@export var debug_seat_marker: bool = false
## Шаблон панели отладки: %d — FPS, %.1f — частота шлема, %dx%d — размер кадра,
## %s — статус посадки.
@export_multiline var overlay_debug_text: String = """FPS: %d
Частота шлема: %.1f Гц
Кадр рендера: %dx%d
Посадка: %s"""
## Статус посадки в панели отладки, когда калибровка прошла.
@export var debug_seat_done: String = "готова"
## Статус посадки, когда поза есть, но окно устойчивости ещё копится.
@export var debug_seat_settling: String = "калибрует"
## Статус посадки, пока трекинг ещё не отдал позу.
@export var debug_seat_wait: String = "ждёт трекинг"
## Порог срабатывания кнопок контроллеров (0..1): ниже — реагируют раньше.
@export_range(0.0, 1.0, 0.05) var action_threshold: float = 0.15
## Мёртвая зона стика руля: наклон меньше неё руль не крутит.
@export_range(0.0, 0.5, 0.01) var steer_deadzone: float = 0.15
