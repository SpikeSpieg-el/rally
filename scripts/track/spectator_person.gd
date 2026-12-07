## Один болельщик у дороги. Сцена `spectator_person.tscn` — пульт внешности,
## удара и крови: откройте её в Godot и правьте спрайт, хитбокс и поля ниже.
@tool
class_name RallySpectatorPerson
extends Node3D

const BloodFx = preload("res://scripts/effects/rally_blood_fx.gd")
const PuddleShader = preload("res://shaders/blood_puddle.gdshader")
const DebrisScript = preload("res://scripts/track/breakable_debris.gd")

const BODY_DIR := "res://textures/sprites/spectator_body/"
## Стоящая фигура целиком (280×720 px). Центр спрайта — центр текстуры.
const FIGURE_TEXTURE := BODY_DIR + "spectator_figure.png"
const FIGURE_SIZE := Vector2(280.0, 720.0)
## Куртки оттенком: мягкая вариация яркости красной куртки (фигура одноцветная).
const JACKET_SHADE_MIN := 0.8
const JACKET_SHADE_MAX := 1.05
## Детали тела: at — левый верхний угол в системе фигуры (px), size — px,
## mass — кг, spin — доп. вращение при вылете, рад/с (голова и флаг крутятся сильнее).
## Положения сняты с листа spectator_new.png подбором по совпадению пикселей;
## шарф и флаг — по силуэту (их точное совпадение с фигурой не найдено).
const BODY_PARTS: Array[Dictionary] = [
	{"name": "head", "texture": BODY_DIR + "spectator_part_head.png", "at": Vector2(69.0, 0.0), "size": Vector2(141.0, 175.0), "mass": 5.0, "spin": 7.0},
	{"name": "scarf", "texture": BODY_DIR + "spectator_part_scarf.png", "at": Vector2(69.0, 170.0), "size": Vector2(142.0, 142.0), "mass": 0.4, "spin": 14.0},
	{"name": "torso", "texture": BODY_DIR + "spectator_part_torso.png", "at": Vector2(34.0, 196.0), "size": Vector2(200.0, 292.0), "mass": 22.0, "spin": 2.5},
	{"name": "arm_l", "texture": BODY_DIR + "spectator_part_arm_l.png", "at": Vector2(0.0, 185.0), "size": Vector2(82.0, 280.0), "mass": 3.5, "spin": 9.0},
	{"name": "arm_r", "texture": BODY_DIR + "spectator_part_arm_r.png", "at": Vector2(196.0, 185.0), "size": Vector2(83.0, 280.0), "mass": 3.5, "spin": 9.0},
	{"name": "leg_l", "texture": BODY_DIR + "spectator_part_leg_l.png", "at": Vector2(46.0, 444.0), "size": Vector2(83.0, 281.0), "mass": 6.0, "spin": 4.0},
	{"name": "leg_r", "texture": BODY_DIR + "spectator_part_leg_r.png", "at": Vector2(150.0, 440.0), "size": Vector2(83.0, 281.0), "mass": 6.0, "spin": 4.0},
	{"name": "flag", "texture": BODY_DIR + "spectator_part_flag.png", "at": Vector2(210.0, 380.0), "size": Vector2(107.0, 142.0), "mass": 0.6, "spin": 16.0},
]

## Кэш текстур деталей тела и лужи: первый наезд на зрителя не должен грузить
## 8 PNG и компилировать шейдер лужи в кадре удара — это и давало фриз.
## Текстуры прогреваются в _ready/setup (загрузка этапа), а не в crush().
static var _part_textures: Dictionary = {}
static var _puddle_mesh: QuadMesh = null
static var _puddle_material: ShaderMaterial = null
static var _puddle_shared_color := Color(0.38, 0.02, 0.04, 0.82)
## Общий найденный по дереву сцены автомобиль и кадр последнего поиска:
## find_child по всему дереву на каждого зрителя каждый тик — лишняя работа.
static var _tree_car: Node3D = null
static var _tree_lookup_frame := -1
## Кэш общего менеджера обломков: поиск по группе на каждый сбитый зритель.
static var _debris_manager_cache: Node = null

@export_group("Внешность")
## Куртки для случайного выбора. Пусто — стандартный набор PNG в textures/sprites.
@export var jacket_textures: Array[Texture2D] = []
@export var randomize_jacket: bool = true
## Размер пикселя фигуры: 720 px ≈ 1.8 м (как прежние 40 px × 0.045).
@export_range(0.001, 0.2, 0.0001) var pixel_size_idle: float = 0.0025
@export_range(8.0, 80.0, 1.0, "suffix:м") var cheer_range: float = 40.0
@export_range(0.0, 0.2, 0.005) var cheer_wave: float = 0.04
@export_range(0.0, 16.0, 0.1) var cheer_speed: float = 5.5

@export_group("Шаг на полотно")
## Если включено в сцене — человек всегда выходит навстречу. На трассе это
## ещё выставляет планировщик для «храбрых» точек.
@export var start_eager: bool = false
@export_range(0.0, 3.0, 0.05, "suffix:м") var step_in_meters: float = 0.85
@export_range(4.0, 80.0, 1.0, "suffix:м") var step_in_range: float = 32.0

@export_group("Удар")
@export_range(0.2, 3.0, 0.01, "suffix:м") var hit_half_width: float = 1.08
@export_range(0.5, 5.0, 0.01, "suffix:м") var hit_half_length: float = 2.30
@export_range(0.0, 30.0, 0.1, "suffix:м/с") var hit_min_speed: float = 4.0
@export var hit_height: Vector2 = Vector2(-0.2, 1.45)
@export_range(0.0, 2.0, 0.01, "suffix:м") var impact_height: float = 0.72

@export_group("Разлёт")
## Главное: при ударе тело разлетается на детали (голова, шарф, торс, руки, ноги,
## флаг) — каждая деталь физическое тело, как обломки пропсов. Выключено — прежний
## спрайт, сплющенный по земле.
@export var break_into_parts: bool = true

@export_group("После удара")
@export var blood_burst: PackedScene
## Сместить тело на полотно, м (к оси дороги). Иначе труп остаётся в траве.
@export_range(0.0, 6.0, 0.05, "suffix:м") var drag_onto_road: float = 2.6
## Протащить вдоль хода машины, м.
@export_range(0.0, 8.0, 0.05, "suffix:м") var drag_along_car: float = 1.8
## Размер лежащего спрайта (режим без разлёта): ~рост человека, 720 px × pixel_size_idle.
@export_range(0.001, 0.25, 0.0001) var flatten_pixel_size: float = 0.0025
@export var flatten_color: Color = Color(0.32, 0.04, 0.05, 0.92)
@export_range(0.0, 180.0, 1.0, "suffix:°") var flatten_yaw_range: float = 55.0
## След-потёк чуть длиннее тела, но не в разы.
@export_range(0.01, 0.3, 0.001) var smear_pixel_size: float = 0.065
@export var smear_color: Color = Color(0.28, 0.02, 0.03, 0.78)
## Размер кровавой лужи на полотне, м (длина × ширина).
@export var puddle_extent: Vector2 = Vector2(1.5, 0.95)
@export var puddle_color: Color = Color(0.38, 0.02, 0.04, 0.82)
@export_range(0.0, 0.2, 0.005, "suffix:м") var ground_lift: float = 0.06
@export_range(0.0, 2000.0, 10.0) var nudge_impulse: float = 420.0
@export_range(0.5, 1.0, 0.01) var speed_keep: float = 0.97

var _stage: Node = null
var _cached_car: Node3D = null
var _eager: bool = false
var _road_toward: Vector3 = Vector3.ZERO
var _home: Vector3 = Vector3.ZERO
var _crushed: bool = false
var _phase: float = 0.0
var _time: float = 0.0
var _rng := RandomNumberGenerator.new()
var _sprite: Sprite3D = null
var _hitbox: Area3D = null
var _idle_billboard: BaseMaterial3D.BillboardMode = BaseMaterial3D.BILLBOARD_ENABLED
var _idle_no_depth: bool = false
var _idle_render_priority: int = 0
var _idle_sprite_pos: Vector3 = Vector3.ZERO
var _idle_sprite_rot: Vector3 = Vector3.ZERO
var _idle_modulate: Color = Color.WHITE
var _idle_saved: bool = false
## Физические детали после удара (RigidBody3D из пула обломков).
var _body_pieces: Array = []


func _ready() -> void:
	if not Engine.is_editor_hint():
		add_to_group("rally_spectators")
		_prewarm_crush_assets()
	_sprite = get_node_or_null("Sprite") as Sprite3D
	_hitbox = get_node_or_null("Hitbox") as Area3D
	_capture_idle_sprite()
	if _hitbox != null and not _hitbox.body_entered.is_connected(_on_body_entered):
		_hitbox.body_entered.connect(_on_body_entered)
	if _home == Vector3.ZERO:
		_home = position
	_rng.seed = int(Time.get_ticks_usec()) ^ int(get_instance_id())
	_phase = _rng.randf() * TAU
	if start_eager:
		_eager = true
	if not Engine.is_editor_hint() and randomize_jacket:
		_randomize_jacket()
	set_physics_process(not Engine.is_editor_hint())


func _capture_idle_sprite() -> void:
	if _idle_saved or _sprite == null:
		return
	_idle_billboard = _sprite.billboard
	_idle_no_depth = _sprite.no_depth_test
	_idle_render_priority = _sprite.render_priority
	_idle_sprite_pos = _sprite.position
	_idle_sprite_rot = _sprite.rotation_degrees
	_idle_modulate = _sprite.modulate
	_idle_saved = true


## Прогрев ассетов удара один раз на процесс: текстуры деталей тела и лужу
## грузим при сборке этапа, а не в кадре наезда. Первый crush() без этого
## синхронно декодировал 8 PNG и создавал меш/материал лужи — фриз в VR.
static func _prewarm_crush_assets() -> void:
	for part in BODY_PARTS:
		_part_texture(String(part["texture"]))
	_puddle_mesh_and_material()


## Текстура детали тела из статического кэша (без load() в кадре удара).
static func _part_texture(path: String) -> Texture2D:
	if _part_textures.has(path):
		return _part_textures[path] as Texture2D
	var texture := load(path) as Texture2D
	_part_textures[path] = texture
	return texture


## Общий меш и материал лужи: один на всех зрителей, а не новый на каждый удар.
## Цвет по умолчанию — общий материал; если сцена задала свой, от него
## отделяется копия (шейдер при этом не компилируется заново).
static func _puddle_mesh_and_material(color: Color = Color(0.38, 0.02, 0.04, 0.82)) -> Array:
	if _puddle_mesh == null:
		_puddle_mesh = QuadMesh.new()
		_puddle_mesh.size = Vector2(1.5, 0.95)
		_puddle_material = ShaderMaterial.new()
		_puddle_material.shader = PuddleShader
		_puddle_material.set_shader_parameter("blood_color", color)
		_puddle_mesh.material = _puddle_material
		_puddle_shared_color = color
	if color.is_equal_approx(_puddle_shared_color):
		return [_puddle_mesh, _puddle_material]
	var own := _puddle_material.duplicate() as ShaderMaterial
	own.set_shader_parameter("blood_color", color)
	return [_puddle_mesh, own]


## Закэшировать машину этапа, чтобы _physics_process не дёргал stage.get("car")
## и не искал машину по дереву каждый тик каждого зрителя.
func _cache_stage_car() -> void:
	if _stage != null and is_instance_valid(_stage):
		var candidate: Variant = _stage.get("car")
		if candidate is Node3D:
			_cached_car = candidate as Node3D


## stage — RallyStage (для поиска машины), eager — шаг на полотно навстречу,
## toward_road — горизонталь к оси трассы в мире.
func setup(stage: Node, eager: bool = false, toward_road: Vector3 = Vector3.ZERO) -> void:
	if not Engine.is_editor_hint():
		add_to_group("rally_spectators")
		_prewarm_crush_assets()
	_sprite = get_node_or_null("Sprite") as Sprite3D
	_hitbox = get_node_or_null("Hitbox") as Area3D
	_capture_idle_sprite()
	_stage = stage
	_cache_stage_car()
	_eager = eager or start_eager
	_road_toward = toward_road
	_road_toward.y = 0.0
	if _road_toward.length() > 0.001:
		_road_toward = _road_toward.normalized()
	_home = position
	_rng.seed = int(Time.get_ticks_usec()) ^ int(get_instance_id()) ^ 17
	if randomize_jacket:
		_randomize_jacket()
	set_physics_process(not Engine.is_editor_hint())


func is_crushed() -> bool:
	return _crushed


func reset_person() -> void:
	position = _home
	# После рестарта машина могла смениться — освежаем кэш, иначе зритель
	# продолжит следить за старой машиной.
	_cache_stage_car()
	if not _crushed:
		return
	_crushed = false
	var puddle := get_node_or_null("BloodPuddle")
	if puddle != null:
		puddle.queue_free()
	for body in _body_pieces:
		if is_instance_valid(body):
			body.queue_free()
	_body_pieces.clear()
	if _sprite != null:
		_sprite.visible = true
		_sprite.billboard = _idle_billboard
		_sprite.no_depth_test = _idle_no_depth
		_sprite.render_priority = _idle_render_priority
		_sprite.pixel_size = pixel_size_idle
		_sprite.position = _idle_sprite_pos
		_sprite.rotation_degrees = _idle_sprite_rot
		_sprite.modulate = _idle_modulate
	if _hitbox != null:
		if not _hitbox.body_entered.is_connected(_on_body_entered):
			_hitbox.body_entered.connect(_on_body_entered)
		_hitbox.set_deferred("monitoring", true)
		_hitbox.set_deferred("monitorable", true)
	set_physics_process(true)


func _randomize_jacket() -> void:
	if _sprite == null:
		_sprite = get_node_or_null("Sprite") as Sprite3D
	if _sprite == null:
		return
	var textures: Array[Texture2D] = []
	for texture in jacket_textures:
		if texture != null:
			textures.append(texture)
	if not textures.is_empty():
		# Свои спрайты курток (старый набор) — заменяем текстуру целиком.
		_sprite.texture = textures[_rng.randi_range(0, textures.size() - 1)]
		return
	if _sprite.texture == null:
		_sprite.texture = load(FIGURE_TEXTURE) as Texture2D
	set_jacket_tint(random_jacket_tint(_rng))


## Случайный оттенок куртки для фигуры spectator_figure.png.
static func random_jacket_tint(rng: RandomNumberGenerator) -> Color:
	var shade := rng.randf_range(JACKET_SHADE_MIN, JACKET_SHADE_MAX)
	var warm := rng.randf_range(-0.05, 0.05)
	return Color(clampf(shade + warm, 0.0, 1.0), clampf(shade, 0.0, 1.0), clampf(shade - warm, 0.0, 1.0), 1.0)


## Задать оттенок (сохраняется и после reset_person).
func set_jacket_tint(tint: Color) -> void:
	if _sprite == null:
		_sprite = get_node_or_null("Sprite") as Sprite3D
	_idle_modulate = tint
	if _sprite != null and not _crushed:
		_sprite.modulate = tint


func _physics_process(delta: float) -> void:
	if Engine.is_editor_hint() or _crushed or not visible:
		return
	_time += delta
	var car := _find_car()
	if car == null:
		return
	# Дальше радиусов чествования/шага/удара делать нечего: ранний выход
	# вместо to_local и Variant-чтений скорости на каждый тик каждого зрителя.
	# Порог — максимум из радиусов плюс запас на скорость машины за кадр.
	var watch_range: float = maxf(cheer_range, maxf(step_in_range, hit_half_length + 6.0))
	var to_car: Vector3 = car.global_position - global_position
	to_car.y = 0.0
	if to_car.length_squared() > watch_range * watch_range:
		return
	_cheer(car)
	if _eager:
		_step_toward_road(car)
	_try_hit(car)


func _cheer(car: Node3D) -> void:
	if _sprite == null:
		return
	var offset: Vector3 = car.global_position - global_position
	offset.y = 0.0
	var closeness: float = clampf(1.0 - offset.length() / maxf(cheer_range, 0.1), 0.0, 1.0)
	var wave: float = sin(_time * (cheer_speed + closeness * 7.0) + _phase)
	_sprite.pixel_size = pixel_size_idle * (1.0 + wave * (cheer_wave + closeness * 0.05))


func _step_toward_road(car: Node3D) -> void:
	if _road_toward.length() < 0.01:
		return
	var offset: Vector3 = car.global_position - global_position
	offset.y = 0.0
	var reach: float = clampf(1.0 - offset.length() / maxf(step_in_range, 0.1), 0.0, 1.0)
	var parent_node: Node3D = get_parent() as Node3D
	var world_home: Vector3 = global_position
	if parent_node != null:
		world_home = parent_node.to_global(_home)
	global_position = world_home + _road_toward * reach * step_in_meters


func _try_hit(car: Node3D) -> void:
	var speed: float = _car_speed(car)
	if speed < hit_min_speed:
		return
	var local_hit: Vector3 = car.to_local(global_position + Vector3(0.0, 0.7, 0.0))
	if absf(local_hit.x) > hit_half_width:
		return
	if absf(local_hit.z) > hit_half_length:
		return
	if local_hit.y < hit_height.x or local_hit.y > hit_height.y:
		return
	crush(car)


func _on_body_entered(body: Node) -> void:
	if _crushed or not visible:
		return
	var car := _resolve_car_from_body(body)
	if car != null and _car_speed(car) >= hit_min_speed:
		crush(car)


func _resolve_car_from_body(body: Node) -> Node3D:
	var cur: Node = body
	while cur != null:
		if cur is Node3D and (_car_speed(cur) > 0.0 or cur.has_method("splatter_blood") or cur.has_node("BloodFx")):
			return cur as Node3D
		cur = cur.get_parent()
	return body as Node3D


func crush(car: Node3D) -> void:
	if _crushed:
		return
	_crushed = true
	set_physics_process(false)
	_disable_hitbox()

	var pre_throw_pos: Vector3 = global_position
	var velocity: Vector3 = _car_velocity(car)
	var hit_world: Vector3 = _impact_point_on_car(car, pre_throw_pos)
	var direct_front_hit: bool = BloodFx.is_direct_front_impact(car, hit_world, velocity)
	var burst_world: Vector3 = _burst_origin(car, hit_world, direct_front_hit)
	var splash_direction: Vector3 = _splash_direction(car, hit_world, direct_front_hit)

	_throw_onto_road(velocity)
	if break_into_parts:
		_burst_into_parts(car, velocity, hit_world)
	else:
		_flatten(velocity)

	var spray_host: Node = car if car != null and is_instance_valid(car) else self
	BloodFx.spray(spray_host, burst_world, velocity, blood_burst, splash_direction)
	_apply_car_blood(car, hit_world, velocity)
	_nudge_car.call_deferred(car, velocity, pre_throw_pos)


func _apply_car_blood(car: Node3D, hit_world: Vector3, velocity: Vector3) -> void:
	if car == null or not is_instance_valid(car):
		return
	if car.has_method("splatter_blood"):
		car.call("splatter_blood", hit_world, velocity)
		return
	var fx := car.get_node_or_null("BloodFx")
	if fx == null:
		fx = car.find_child("BloodFx", true, false)
	if fx != null and fx.has_method("add_splat"):
		fx.call("add_splat", car, hit_world, velocity)


func _disable_hitbox() -> void:
	if _hitbox == null:
		return
	if _hitbox.body_entered.is_connected(_on_body_entered):
		_hitbox.body_entered.disconnect(_on_body_entered)
	_hitbox.set_deferred("monitoring", false)
	_hitbox.set_deferred("monitorable", false)


func _throw_onto_road(velocity: Vector3) -> void:
	var shift := Vector3.ZERO
	if _road_toward.length() > 0.01:
		shift += _road_toward * drag_onto_road
	var along: Vector3 = velocity
	along.y = 0.0
	if along.length() > 0.4:
		shift += along.normalized() * drag_along_car
	global_position += shift
	_snap_to_ground()


func _snap_to_ground() -> void:
	if _stage == null or not is_instance_valid(_stage):
		global_position.y += ground_lift
		return
	var x: float = global_position.x
	var z: float = global_position.z
	var y: float = global_position.y
	if _stage.has_method("surface_height_at"):
		y = float(_stage.call("surface_height_at", x, z))
	elif _stage.has_method("ground_height"):
		y = float(_stage.call("ground_height", x, z))
	global_position.y = y + ground_lift


## Реальная точка контакта с машиной (сохраняет точное смещение слева/по центру/справа
## для пятен на бампере, капоте и лобовом стекле).
func _impact_point_on_car(car: Node3D, world_pos: Vector3) -> Vector3:
	if car == null or not is_instance_valid(car):
		return world_pos + Vector3(0.0, impact_height, 0.0)
	var local_hit: Vector3 = car.to_local(world_pos + Vector3(0.0, clampf(impact_height, 0.45, 1.2), 0.0))
	local_hit.x = clampf(local_hit.x, -0.95, 0.95)
	local_hit.z = clampf(local_hit.z, -1.6, 2.1)
	return car.to_global(local_hit)


## Источник короткого кровавого всплеска — рядом с настоящей точкой удара,
## а не сбоку от машины.
func _burst_origin(car: Node3D, hit_world: Vector3, direct_front_hit: bool) -> Vector3:
	if car == null or not is_instance_valid(car):
		return hit_world + Vector3.UP * 0.08
	var local_hit: Vector3 = car.to_local(hit_world)
	var outward := Vector3(local_hit.x, 0.18, local_hit.z)
	if outward.length_squared() < 0.04:
		outward = Vector3.UP
	else:
		outward = outward.normalized()
	var local_origin: Vector3 = local_hit + outward * 0.38
	if direct_front_hit:
		# Ставим источник за передней плоскостью блокиратора частиц,
		# чтобы капли не исчезали внутри бампера в первый же кадр.
		local_origin.z = maxf(local_origin.z, 2.45)
	return car.to_global(local_origin)


func _splash_direction(car: Node3D, hit_world: Vector3, direct_front_hit: bool) -> Vector3:
	if car == null or not is_instance_valid(car):
		return Vector3.UP
	var local_direction: Vector3
	if direct_front_hit:
		# От бампера вверх и назад по капоту, в сторону лобового стекла.
		local_direction = Vector3(0.0, 0.9, -1.0)
	else:
		local_direction = car.to_local(hit_world)
		local_direction.y = maxf(local_direction.y, 0.35)
	if local_direction.length_squared() < 0.04:
		local_direction = Vector3.UP
	return (car.global_transform.basis * local_direction.normalized()).normalized()


func _flatten(velocity: Vector3 = Vector3.ZERO) -> void:
	if _sprite == null:
		return
	var base_yaw: float = 0.0
	var flat_vel := Vector2(velocity.x, velocity.z)
	if flat_vel.length_squared() > 0.25:
		base_yaw = rad_to_deg(atan2(velocity.x, velocity.z))

	# 1. Один спрайт самого человека
	_sprite.billboard = BaseMaterial3D.BILLBOARD_DISABLED
	_sprite.no_depth_test = false
	_sprite.render_priority = 2
	_sprite.pixel_size = flatten_pixel_size
	_sprite.position = Vector3(0.0, 0.03, 0.0)
	_sprite.rotation_degrees = Vector3(-90.0, base_yaw + _rng.randf_range(-flatten_yaw_range, flatten_yaw_range), 0.0)
	_sprite.modulate = flatten_color

	# Убираем старый дубликат спрайта человека, если он был
	var old_smear := get_node_or_null("BloodSmear")
	if old_smear != null:
		old_smear.queue_free()

	# 2. Кровавая лужа и след протаскивания (без текстуры второго человека)
	_add_puddle(base_yaw)


func _add_puddle(base_yaw: float = 0.0) -> void:
	var puddle := get_node_or_null("BloodPuddle") as MeshInstance3D
	if puddle == null:
		puddle = MeshInstance3D.new()
		puddle.name = "BloodPuddle"
		add_child(puddle)
	# Общий меш/материал на всех зрителей (прогреты в _prewarm_crush_assets):
	# новый QuadMesh+ShaderMaterial на каждый удар — лишний спайк в кадре.
	var shared: Array = _puddle_mesh_and_material(puddle_color)
	puddle.mesh = shared[0] as QuadMesh
	# Размер лужи — масштабом экземпляра, а не новым мешем.
	var base_extent := Vector2(1.5, 0.95)
	puddle.scale = Vector3(
		puddle_extent.x / maxf(base_extent.x, 0.001),
		puddle_extent.y / maxf(base_extent.y, 0.001), 1.0)
	puddle.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	puddle.position = Vector3(0.0, 0.015, 0.0)
	puddle.rotation_degrees = Vector3(-90.0, base_yaw + _rng.randf_range(-20.0, 20.0), 0.0)


## Разлёт на части тела. Фигура прячется, на её месте — отдельные физические
## детали (каждая — RigidBody3D в пуле обломков): машина передаёт им скорость,
## точка удара — центр разлёта, голова и флаг крутятся сильнее остального.
func _burst_into_parts(car: Node3D, velocity: Vector3, contact: Vector3) -> void:
	if _sprite == null:
		return
	var base_yaw: float = 0.0
	var flat_vel := Vector2(velocity.x, velocity.z)
	if flat_vel.length_squared() > 0.25:
		base_yaw = rad_to_deg(atan2(velocity.x, velocity.z))
	var figure_xf: Transform3D = _sprite.global_transform
	var root_scale: float = maxf(global_transform.basis.get_scale().x, 0.01)
	var part_px: float = pixel_size_idle * root_scale
	_sprite.visible = false
	_add_puddle(base_yaw)
	var manager := _debris_manager()
	if manager == null:
		return
	for part in BODY_PARTS:
		var size_px: Vector2 = part["size"]
		var center_px: Vector2 = (part["at"] as Vector2) + size_px * 0.5
		var local := Vector3(
			(center_px.x - FIGURE_SIZE.x * 0.5) * pixel_size_idle,
			(FIGURE_SIZE.y * 0.5 - center_px.y) * pixel_size_idle,
			0.0)
		var world := Transform3D(Basis.IDENTITY, figure_xf * local)
		var node := _make_part_node(part, part_px)
		var half := Vector3(size_px.x * part_px * 0.5, size_px.y * part_px * 0.5, 0.02)
		manager.call("spawn_node", node, world, AABB(-half, half * 2.0), float(part["mass"]), velocity, contact, car)
		# Бюджет тел на кадр мог исчерпаться — тогда деталь не создана вовсе
		# и её узел уже освобождён, к нему больше нельзя обращаться.
		if not is_instance_valid(node):
			continue
		var body := node.get_parent() as RigidBody3D
		if body != null:
			body.angular_velocity += _random_spin(float(part["spin"]))
			_body_pieces.append(body)


func _make_part_node(part: Dictionary, part_px: float) -> Node3D:
	var node := Node3D.new()
	node.name = "Part_%s" % part["name"]
	var sprite := Sprite3D.new()
	sprite.name = "Sprite"
	# Из кэша, прогретого при сборке этапа: load() в кадре удара декодировал
	# PNG синхронно и вешал кадр (фриз в VR на первом наезде).
	sprite.texture = _part_texture(String(part["texture"]))
	sprite.pixel_size = part_px
	sprite.billboard = BaseMaterial3D.BILLBOARD_DISABLED
	sprite.double_sided = true
	sprite.modulate = _idle_modulate
	node.add_child(sprite)
	return node


func _random_spin(amount: float) -> Vector3:
	var v := Vector3(_rng.randf_range(-1.0, 1.0), _rng.randf_range(-1.0, 1.0), _rng.randf_range(-1.0, 1.0))
	return v * amount * _rng.randf_range(0.6, 1.0)


## Общий менеджер обломков (группа rally_breakable_debris) — как у BreakableProps.
## Менеджер кэшируется: get_nodes_in_group на каждый сбитый зритель — обход
## группы в кадре удара.
func _debris_manager() -> Node:
	if not is_inside_tree():
		return null
	var cached := _debris_manager_cache
	if cached != null and is_instance_valid(cached) and not cached.is_queued_for_deletion() \
			and cached.is_inside_tree() and cached.get_tree() == get_tree():
		return cached
	for node in get_tree().get_nodes_in_group(DebrisScript.GROUP):
		if is_instance_valid(node) and not node.is_queued_for_deletion():
			_debris_manager_cache = node
			return node
	var manager := DebrisScript.new()
	manager.name = "BreakableDebris"
	var host: Node = self
	var root := get_tree().root
	while host.get_parent() != null and host.get_parent() != root:
		host = host.get_parent()
	host.add_child(manager)
	_debris_manager_cache = manager
	return manager


func _nudge_car(car: Node3D, velocity: Vector3, impact_pos: Vector3) -> void:
	if car == null or not is_instance_valid(car) or not car is RigidBody3D:
		return
	var body := car as RigidBody3D
	var push: Vector3 = body.global_position - impact_pos
	push.y = 0.0
	if push.length() < 0.01:
		push = -velocity
	push.y = 0.0
	if push.length() < 0.01:
		return
	body.apply_central_impulse(push.normalized() * nudge_impulse)
	body.linear_velocity = body.linear_velocity * speed_keep


func _find_car() -> Node3D:
	# Кэш первым: stage.get("car") на каждый тик каждого зрителя — Variant-чтение
	# в горячем пути. Кэш обновляется в setup() и при поиске по дереву ниже.
	if _cached_car != null and is_instance_valid(_cached_car):
		return _cached_car
	if _stage != null and is_instance_valid(_stage):
		var candidate: Variant = _stage.get("car")
		if candidate is Node3D:
			_cached_car = candidate as Node3D
			return _cached_car
	# У этапа машины пока нет (или это не RallyStage) — ищем единственную
	# машину по дереву сцены. Поиск общий на всех зрителей и не чаще раза
	# в кадр: find_child по всему дереву на каждого зрителя дорого стоил.
	if _tree_car != null and is_instance_valid(_tree_car):
		_cached_car = _tree_car
		return _cached_car
	var frame: int = Engine.get_physics_frames()
	if frame == _tree_lookup_frame:
		return null
	_tree_lookup_frame = frame
	var tree := get_tree()
	if tree != null and tree.current_scene != null:
		var found := tree.current_scene.find_child("*Car*", true, false) as Node3D
		if found != null:
			_tree_car = found
			_cached_car = found
			return _cached_car
	return null


func _car_speed(car: Node) -> float:
	if car == null:
		return 0.0
	# Быстрый путь для RigidBody3D: прямое чтение свойства вместо
	# динамического get() по строке — этот вызов идёт на каждый зритель
	# в каждом тике.
	if car is RigidBody3D:
		return (car as RigidBody3D).linear_velocity.length()
	var value: Variant = car.get("linear_velocity")
	if value is Vector3:
		return (value as Vector3).length()
	value = car.get("speed_mps")
	if value is float or value is int:
		return float(value)
	return 0.0


func _car_velocity(car: Node) -> Vector3:
	if car == null:
		return Vector3.ZERO
	if car is RigidBody3D:
		return (car as RigidBody3D).linear_velocity
	var value: Variant = car.get("linear_velocity")
	if value is Vector3:
		return value as Vector3
	if car is Node3D:
		var spd := _car_speed(car)
		if spd > 0.0:
			return (car as Node3D).global_transform.basis.z.normalized() * spd
	return Vector3.ZERO
