## Риг водителя OpenXR как сцена: XROrigin3D с mount'ом головы, стерео-камерой,
## плашкой-оверлеем, панелью отладки и контроллерами. Раньше vr_mode.gd собирал
## все эти узлы через .new() и прятал их числа в коде — теперь дерево лежит в
## scenes/vr/vr_driver_rig.tscn (видно в редакторе, узлы переименовываются),
## а рабочие числа узлам применяет ресурс RallyVRDebugSettings — поле
## **Debug Settings** на этом узле (файл data/vr/default_vr_debug.tres).
##
## Скрипт @tool: значения применяются прямо в редакторе. Откройте
## scenes/vr/vr_mode.tscn, выберите узел XRViewport/DriverXR и правьте
## Debug Settings — камера, плашка и маркер посадки двигаются на глазах.
@tool
class_name RallyVRDriverRig
extends XROrigin3D

## Настройки всего VR-пульта. Пусто — data/vr/default_vr_debug.tres.
@export var debug_settings: RallyVRDebugSettings = null:
	set(value):
		debug_settings = value
		apply_settings()


## Null-safe геттер пульта: поле сцены главнее, пусто — файл по умолчанию.
func s_settings() -> RallyVRDebugSettings:
	if debug_settings != null:
		return debug_settings
	if ResourceLoader.exists(RallyVRDebugSettings.DEFAULT_PATH):
		var loaded := ResourceLoader.load(RallyVRDebugSettings.DEFAULT_PATH) as RallyVRDebugSettings
		if loaded != null:
			return loaded
	return RallyVRDebugSettings.new()


func _ready() -> void:
	apply_settings()


## Правка Debug Settings в инспекторе видна в сцене сразу, без запуска игры:
## плашка, камера шлема и маркер посадки двигаются на глазах. @tool-узлы
## обрабатываются редактором каждый кадр, поэтому сигналы ресурса не нужны.
func _process(_delta: float) -> void:
	if Engine.is_editor_hint():
		apply_settings()


## Применяем настройки к узлам rig'а. Вызывается из vr_mode.gd при старте VR
## и из редактора при правке ресурса.
func apply_settings() -> void:
	var s := s_settings()
	var headset_node := get_node_or_null("HeadMount/Headset") as XRCamera3D
	if headset_node != null:
		headset_node.near = s.headset_near
		headset_node.far = s.headset_far
	var overlay_node := get_node_or_null("HeadMount/Headset/Overlay") as Label3D
	if overlay_node != null:
		overlay_node.visible = s.overlay_enabled
		overlay_node.font_size = s.overlay_font_size
		overlay_node.pixel_size = s.overlay_pixel_size
		overlay_node.no_depth_test = s.overlay_no_depth_test
		overlay_node.position = s.overlay_offset
	var debug_node := get_node_or_null("HeadMount/Headset/DebugInfo") as Label3D
	if debug_node != null:
		debug_node.visible = s.debug_overlay
	var marker_node := get_node_or_null("SeatDebug") as MeshInstance3D
	if marker_node != null:
		marker_node.visible = s.debug_seat_marker
		# Маркер — точка глаз в координатах рига: seat_offset от точки кабины.
		# В заезде XROrigin3D ставится так, что глаза (rig + поза шлема) попадают
		# ровно в эту точку; правка offset видна и в редакторе, и из-под шлема.
		marker_node.position = s.seat_offset
