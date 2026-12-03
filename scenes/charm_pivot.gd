## Брелок на зеркале заднего вида: фигурка на гибкой верёвке, которая болтается
## от ускорений и поворотов.
##
## Виды брелоков берутся из единого каталога charm_library — сцены с
## фигурками-детьми (в проекте это scenes/charms/charm_library.tscn). Каталог
## один на все машины: он инстансирован под robe в сцене каждой машины, виден
## в редакторе и автоматически подхватывает правки общей сцены. Перетащили
## новую фигурку в каталог — она сразу появилась в настройках внешности всех
## машин, сцены машин править не нужно. Порядок детей каталога задаёт порядок
## видов в настройках (и индексы сохранённых пресетов), имя узла — подпись.
## Фигурку можно повесить и прямо на машину (charm_variants) — локальные виды
## идут после каталожных; без каталога и списка работает штатный FigureHook
## сцены. Выбор вида — set_charm(): его вызывают настройки внешности гаража
## и машина заезда (см. scripts/car_visual_customization.gd).
class_name RallyCharmPivot
extends Node3D

## Штатный брелок (FigureHook) в списке видов подписывается так.
const STOCK_LABEL := "Штатный"

@export_group("Брелоки")
## Единый каталог брелоков: сцена, чьи дети-фигурки и есть виды (по проекту —
## scenes/charms/charm_library.tscn). Та же сцена инстансирована под robe в
## машине, поэтому ссылка служит «паспортом» каталога: по её пути _ready
## находит уже лежащий в сцене инстанс и не создаёт вторую копию. Если инстанса
## нет, каталог инстанцируется из ссылки (старые сцены, витрина). Дети каталога
## заданы в координатах верёвки (robe), как в сцене машины.
@export var charm_library: PackedScene = null
## Локальные фигурки этой сцены: идут после каталожных. Пустой список — норма,
## все виды из каталога. Если каталог не задан, список работает и есть сам по
## себе: узлы-фигурки (дети CharmPivot или robe), без них — штатный FigureHook.
@export var charm_variants: Array[Node3D] = []
## Вид по умолчанию: индекс в списке видов, -1 — не показывать брелок.
@export var selected_charm: int = 0

@export_group("Физика самой верёвки")
@export var rope_stiffness: float = 75.0     # Натяжение верёвки
@export var rope_damping: float = 5.5        # Затухание верёвки
@export var g_force_sensitivity: float = 0.8 # Сила реакции на разгон и повороты
@export var accel_smoothing: float = 8.0     # Сглаживание мелких кочек
@export var max_swing_angle: float = 65.0    # Максимальный угол отклонения

@export_group("Эффект гибкости (чтобы не была палкой)")
@export var rope_bendiness: float = 1.6      # Насколько сильно прогибается сама нитка дугой
@export var figure_lag: float = 0.45         # Насколько фигурка "запаздывает" и болтается на конце
@export var twist_amount: float = 0.8        # Закручивание фигурки вокруг нитки в поворотах

@export_group("Инверсия осей (если путает стороны)")
@export var invert_left_right: bool = false
@export var invert_front_back: bool = false

var prev_position: Vector3 = Vector3.ZERO
var prev_velocity: Vector3 = Vector3.ZERO
var smoothed_acceleration: Vector3 = Vector3.ZERO

var rope_vel: Vector3 = Vector3.ZERO
var rope_angle: Vector3 = Vector3.ZERO

var fig_vel: Vector3 = Vector3.ZERO
var fig_angle: Vector3 = Vector3.ZERO

var is_ready_first_frame: bool = true
var local_attach_pos: Vector3 = Vector3.ZERO
var rope_length: float = 0.08
## Фигурки видов брелока: висят на конце верёвки, двигаются все сразу,
## видна только выбранная (см. set_charm).
var _figures: Array[Node3D] = []
## Родные пропорции фигурок из редактора — хранятся для каждой фигурки.
var _figure_bases: Array[Basis] = []
## Длина верёвки до каждой фигурки: у видов она может быть разной.
var _figure_rope: Array[float] = []
## Выбранный вид: индекс в _figures, -1 — без брелока.
var _active_charm: int = 0
var _rope_cyl: CylinderMesh = null
var rope_segments: Array[MeshInstance3D] = []
const SEG_COUNT: int = 8
## Экземпляр каталога charm_library: инстанс общей сцены лежит под robe прямо
## в сцене машины (виден в редакторе, сам подхватывает правки каталога).
## _ready переносит его фигурки в CharmPivot и освобождает оболочку.
var _library_shell: Node3D = null

func _ready() -> void:
	var parent_node: Node3D = get_parent_node_3d()
	var rope_node: MeshInstance3D = find_child("robe", true, false) as MeshInstance3D
	_instance_library(rope_node)
	var legacy_hook: Node3D = find_child("FigureHook", true, false) as Node3D
	_collect_figures(legacy_hook)

	# 1. Запоминаем точные мировые пропорции и поворот фигурок ДО любых изменений!
	var clean_parent: Basis = Basis.IDENTITY
	if parent_node:
		clean_parent = parent_node.global_transform.basis.orthonormalized()
	var initial: Array[Transform3D] = []
	_figure_bases.clear()
	_figure_rope.clear()
	for fig in _figures:
		var fig_initial: Transform3D = fig.global_transform
		initial.append(fig_initial)
		_figure_bases.append(clean_parent.inverse() * fig_initial.basis)

	var mat: Material = null
	var radius: float = 0.004

	# 2. Вычисляем длину и толщину верёвки
	var top_world: Vector3 = global_position
	if rope_node and rope_node.mesh:
		var rope_aabb: AABB = rope_node.mesh.get_aabb()
		top_world = rope_node.to_global(Vector3(0.0, rope_aabb.position.y + rope_aabb.size.y, 0.0))
		var side_world: Vector3 = rope_node.to_global(Vector3(rope_aabb.size.x * 0.5, 0.0, 0.0)) - rope_node.global_position
		radius = clampf(side_world.length(), 0.0015, 0.025)
		mat = rope_node.get_active_material(0)

		global_position = top_world
		rope_node.visible = false

	# 3. Переносим фигурки в CharmPivot и возвращаем им их идеальные пропорции
	for i in range(_figures.size()):
		var fig: Node3D = _figures[i]
		if fig.get_parent() != self:
			fig.get_parent().remove_child(fig)
			add_child(fig)
		fig.global_transform = initial[i]
		# Верёвка тянется от верха нитки до каждой фигурки: у видов длина своя.
		_figure_rope.append(maxf(top_world.distance_to(initial[i].origin), 0.02))

	# Оболочка каталога опустела — фигурки уже перенесены в CharmPivot.
	if _library_shell != null and is_instance_valid(_library_shell):
		_library_shell.free()
		_library_shell = null

	rope_length = maxf(rope_length, 0.02)
	if _active_charm >= 0 and _active_charm < _figure_rope.size():
		rope_length = _figure_rope[_active_charm]

	# 4. Создаём сегменты гибкой верёвки
	var cyl := CylinderMesh.new()
	cyl.top_radius = radius
	cyl.bottom_radius = radius
	cyl.height = (rope_length / float(SEG_COUNT)) * 1.15
	cyl.radial_segments = 8
	if mat:
		cyl.material = mat
	_rope_cyl = cyl

	for i in range(SEG_COUNT):
		var seg := MeshInstance3D.new()
		seg.mesh = cyl
		seg.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(seg)
		rope_segments.append(seg)

	if parent_node:
		local_attach_pos = parent_node.to_local(global_position)

	set_charm(selected_charm)


## Берёт экземпляр единого каталога брелоков. Инстанс общей сцены уже лежит
## под robe в каждой машине: он виден в редакторе и автоматически получает
## все правки каталога. Если инстанса нет (старые сцены, витрина без него),
## каталог инстанцируется из ссылки по-прежнему. Фигурки каталога заданы в
## координатах верёвки, поэтому при переносе в CharmPivot сохраняют положение.
func _instance_library(rope_node: Node3D) -> void:
	if charm_library == null:
		return
	var holder: Node = rope_node if rope_node != null else self
	var shell: Node = _find_library_instance(holder, charm_library.resource_path)
	if shell == null:
		shell = _find_library_instance(self, charm_library.resource_path)
	if shell == null:
		shell = charm_library.instantiate()
		if shell == null:
			return
		holder.add_child(shell)
	if not (shell is Node3D):
		if shell.get_parent() != null:
			shell.get_parent().remove_child(shell)
		shell.free()
		return
	_library_shell = shell as Node3D


## Инстанс каталога среди детей узла: у корня инстанцированной сцены
## scene_file_path равен пути её исходной .tscn.
func _find_library_instance(holder: Node, path: String) -> Node:
	if path.is_empty():
		return null
	for child in holder.get_children():
		if child.scene_file_path == path:
			return child
	return null


## Фигурки брелока: узлы каталога charm_library (в порядке детей каталога),
## затем локальные charm_variants из инспектора. Если списка нет вовсе,
## работает штатный FigureHook сцены. Ссылки без валидного узла пропускаются.
func _collect_figures(legacy_hook: Node3D) -> void:
	_figures.clear()
	if _library_shell != null and is_instance_valid(_library_shell):
		for child in _library_shell.get_children():
			if child is Node3D and child != self:
				_figures.append(child as Node3D)
	for ref in charm_variants:
		if ref != null and is_instance_valid(ref) and ref != self and not _figures.has(ref):
			_figures.append(ref)
	if _figures.is_empty() and legacy_hook != null:
		_figures.append(legacy_hook)
	# Фигурка вне списка видов не должна висеть отдельным брелоком.
	if legacy_hook != null and not _figures.has(legacy_hook):
		legacy_hook.visible = false


## Число видов брелоков: индексы 0..charm_count()-1 принимает set_charm.
func charm_count() -> int:
	return _figures.size()


## Имена видов для настроек: имя узла фигурки; штатный FigureHook — «Штатный».
func charm_labels() -> Array[String]:
	var labels: Array[String] = []
	for fig in _figures:
		var text: String = String(fig.name) if is_instance_valid(fig) else STOCK_LABEL
		if text == "FigureHook":
			text = STOCK_LABEL
		labels.append(text)
	return labels


## Выбрать вид брелока: индекс в списке видов, -1 — без брелока (узел
## целиком прячется). Индекс за пределами списка тоже означает «без брелока».
func set_charm(index: int) -> void:
	var chosen: int = index
	if chosen < 0 or chosen >= _figures.size():
		chosen = -1
	_active_charm = chosen
	visible = chosen >= 0
	for i in range(_figures.size()):
		var fig: Node3D = _figures[i]
		if is_instance_valid(fig):
			fig.visible = i == chosen
	if chosen >= 0 and chosen < _figure_rope.size():
		_set_rope_length(_figure_rope[chosen])


## Длина верёвки под выбранный вид: сегменты нитки подстраиваются под неё.
func _set_rope_length(value: float) -> void:
	rope_length = maxf(value, 0.02)
	if _rope_cyl != null:
		_rope_cyl.height = (rope_length / float(SEG_COUNT)) * 1.15


## Мировая точка брелока: сюда смотрит камера «из салона» в гараже.
func focus_point() -> Vector3:
	var index: int = _active_charm if _active_charm >= 0 else 0
	if index < _figures.size():
		var fig: Node3D = _figures[index]
		if is_instance_valid(fig):
			return fig.global_position
	return global_position


func _physics_process(delta: float) -> void:
	if delta <= 0.0001:
		return

	var parent_node: Node3D = get_parent_node_3d()
	if not parent_node:
		return

	global_position = parent_node.to_global(local_attach_pos)

	if is_ready_first_frame:
		prev_position = global_position
		prev_velocity = Vector3.ZERO
		smoothed_acceleration = Vector3.ZERO
		is_ready_first_frame = false
		return

	# 1. Скорость и ускорение
	var current_velocity: Vector3 = (global_position - prev_position) / delta
	var raw_acceleration: Vector3 = (current_velocity - prev_velocity) / delta
	if not raw_acceleration.is_finite():
		raw_acceleration = Vector3.ZERO
	raw_acceleration = raw_acceleration.limit_length(35.0)

	prev_position = global_position
	prev_velocity = current_velocity

	if typeof(smoothed_acceleration) != TYPE_VECTOR3 or not smoothed_acceleration.is_finite():
		smoothed_acceleration = Vector3.ZERO

	var weight: float = clampf(delta * accel_smoothing, 0.0, 1.0)
	smoothed_acceleration += (raw_acceleration - smoothed_acceleration) * weight

	# 2. Чистые оси зеркала без искажений масштаба
	var clean_parent_basis: Basis = parent_node.global_transform.basis.orthonormalized()
	var local_gravity: Vector3 = clean_parent_basis.inverse() * (Vector3.DOWN * 9.8)
	var local_inertia: Vector3 = clean_parent_basis.inverse() * (-smoothed_acceleration * g_force_sensitivity)

	if invert_left_right:
		local_inertia.x = -local_inertia.x
	if invert_front_back:
		local_inertia.z = -local_inertia.z

	var local_dir: Vector3 = (local_gravity + local_inertia).normalized()

	var down_y: float = maxf(-local_dir.y, 0.2)
	var target_x: float = clampf(rad_to_deg(atan2(-local_dir.z, down_y)), -max_swing_angle, max_swing_angle)
	var target_z: float = clampf(rad_to_deg(atan2(local_dir.x, down_y)), -max_swing_angle, max_swing_angle)
	var target_angle := Vector3(target_x, 0.0, target_z)

	# 3. Физика верёвки
	var rope_spring: Vector3 = (target_angle - rope_angle) * rope_stiffness
	var rope_damp: Vector3 = -rope_vel * rope_damping
	rope_vel += (rope_spring + rope_damp) * delta
	rope_angle += rope_vel * delta
	rope_angle.x = clampf(rope_angle.x, -max_swing_angle, max_swing_angle)
	rope_angle.z = clampf(rope_angle.z, -max_swing_angle, max_swing_angle)

	# 4. Физика фигурки на кончике верёвки
	var fig_target := Vector3(
		target_angle.x - rope_vel.x * 0.12 * figure_lag,
		(target_angle.z * 0.6 + rope_vel.z * 0.15) * twist_amount,
		target_angle.z - rope_vel.z * 0.12 * figure_lag
	)
	var fig_spring: Vector3 = (fig_target - fig_angle) * (rope_stiffness * 0.65)
	var fig_damp: Vector3 = -fig_vel * (rope_damping * 0.75)
	fig_vel += (fig_spring + fig_damp) * delta
	fig_angle += fig_vel * delta

	global_transform.basis = clean_parent_basis

	# 5. Выстраиваем дугу верёвки (Кривая Безье)
	var mid_angle: Vector3 = rope_angle.lerp(fig_angle, 0.5) - Vector3(rope_vel.x, 0.0, rope_vel.z) * (0.04 * rope_bendiness)
	var mid_basis := Basis.from_euler(Vector3(deg_to_rad(mid_angle.x), 0.0, deg_to_rad(mid_angle.z)))
	var end_basis := Basis.from_euler(Vector3(deg_to_rad(rope_angle.x), deg_to_rad(fig_angle.y), deg_to_rad(rope_angle.z)))

	var p0 := Vector3.ZERO
	var p1: Vector3 = mid_basis * Vector3(0.0, -rope_length * 0.5, 0.0)
	var p2: Vector3 = (p1 * 0.4) + (end_basis * Vector3(0.0, -rope_length, 0.0) * 0.6)

	for i in range(SEG_COUNT):
		var t0: float = float(i) / float(SEG_COUNT)
		var t1: float = float(i + 1) / float(SEG_COUNT)
		var pos_a: Vector3 = p0.bezier_interpolate(p1, p1, p2, t0)
		var pos_b: Vector3 = p0.bezier_interpolate(p1, p1, p2, t1)

		var seg: MeshInstance3D = rope_segments[i]
		seg.position = (pos_a + pos_b) * 0.5
		var dir: Vector3 = (pos_a - pos_b).normalized()
		if dir.length_squared() > 0.001:
			var up_vec: Vector3 = dir
			var right_vec: Vector3 = up_vec.cross(Vector3.FORWARD)
			if right_vec.length_squared() < 0.001:
				right_vec = up_vec.cross(Vector3.RIGHT)
			right_vec = right_vec.normalized()
			var fwd_vec: Vector3 = right_vec.cross(up_vec).normalized()
			seg.transform.basis = Basis(right_vec, up_vec, fwd_vec)

	# 6. Поворачиваем фигурки, СОХРАНЯЯ их родные пропорции (_figure_bases)!
	var hook_tilt := Vector3(
		clampf(fig_angle.x * (1.0 + figure_lag * 0.3), -80.0, 80.0),
		fig_angle.y,
		clampf(fig_angle.z * (1.0 + figure_lag * 0.3), -80.0, 80.0)
	)
	var rot_basis := Basis.from_euler(Vector3(
		deg_to_rad(hook_tilt.x),
		deg_to_rad(hook_tilt.y),
		deg_to_rad(hook_tilt.z)
	))
	# Умножаем поворот на исходную матрицу пропорций каждой фигурки:
	for i in range(_figures.size()):
		var fig: Node3D = _figures[i]
		if not is_instance_valid(fig):
			continue
		fig.position = p2
		fig.transform.basis = rot_basis * _figure_bases[i]
