## Витрина шейдеров из res://shaders.
## Вся сцена собрана в shader_showcase.tscn; скрипт лишь крутит анимацию
## в рантайме и подставляет процедурные меши/текстуры, если их нет.
##
## ЛКМ или ПРОБЕЛ — вспышка удара вручную; камера медленно облетает площадку.
@tool
class_name ShaderShowcase
extends Node3D

## Камера облетает эту точку.
const FOCUS := Vector3(0.0, 1.1, 0.0)

## Если включить, камера и шейдеры будут анимироваться прямо в редакторе.
@export var animate_in_editor := false

var _time := 0.0
var _flash := 0.0
var _flash_timer := 4.0

var _camera: Camera3D = null
var _streaks_mat: ShaderMaterial = null
var _fx_mat: ShaderMaterial = null
var _rain_mat: ShaderMaterial = null
var _mud_mat: ShaderMaterial = null
var _flash_mat: ShaderMaterial = null
var _flame_instances: Array[GeometryInstance3D] = []
var _rings: Array[Dictionary] = []


func _ready() -> void:
	_setup_procedural_assets()
	_cache_scene_refs()


func _process(delta: float) -> void:
	if Engine.is_editor_hint() and not animate_in_editor:
		return

	_time += delta

	# Медленный облёт: витрину видно со всех сторон.
	if _camera != null:
		var angle := _time * 0.12
		_camera.position = Vector3(
			sin(angle) * 8.5,
			3.4 + sin(_time * 0.3) * 0.4,
			cos(angle) * 8.5
		)
		_camera.look_at(FOCUS)

	# Скорость «дышит» — штрихи и ретро-фильтр работают в паре.
	if _streaks_mat != null:
		var speed := 0.5 + 0.5 * sin(_time * 0.35)
		var speed_f := smoothstep(0.15, 0.95, speed)
		_streaks_mat.set_shader_parameter("speed", speed_f)
		if _fx_mat != null:
			_fx_mat.set_shader_parameter("speed_intensity", speed_f)

	# Дождь: интенсивность дышит — то морось, то ливень.
	if _rain_mat != null:
		_rain_mat.set_shader_parameter("intensity", 0.5 + 0.35 * sin(_time * 0.5))

	# Грязь копится на стекле, потом стеклоочиститель смахивает: цикл 12 с.
	if _mud_mat != null:
		var cycle := fmod(_time, 12.0)
		if cycle < 9.0:
			_mud_mat.set_shader_parameter("coverage", cycle / 9.0)
			_mud_mat.set_shader_parameter("wipe", 0.0)
		elif cycle < 10.5:
			_mud_mat.set_shader_parameter("coverage", 1.0)
			_mud_mat.set_shader_parameter("wipe", (cycle - 9.0) / 1.5)
		else:
			_mud_mat.set_shader_parameter("coverage", 0.0)
			_mud_mat.set_shader_parameter("wipe", 0.0)

	# Вспышка удара гаснет сама; раз в 6 с — автотриггер.
	_flash = maxf(_flash - delta * 2.2, 0.0)
	if _flash_mat != null:
		_flash_mat.set_shader_parameter("flash", _flash)
	_flash_timer -= delta
	if _flash_timer <= 0.0:
		_flash_timer = 6.0
		_trigger_flash(0.85)

	# Пламя: цикл «выстрел — затухание» через инстансный uniform fade.
	var fade := 1.0 - fmod(_time * 0.6, 1.0)
	for inst in _flame_instances:
		if is_instance_valid(inst):
			inst.set_instance_shader_parameter("fade", clampf(fade, 0.0, 1.0))

	# Кольца ударов бегут по очереди: progress гоняется туда-сюда.
	for ring in _rings:
		var mat := ring["mat"] as ShaderMaterial
		if mat == null:
			continue
		var progress: float = ring["progress"] + delta / 0.45
		if progress > 1.35:
			progress = -randf_range(0.0, 1.2)
		ring["progress"] = progress
		mat.set_shader_parameter("progress", clampf(progress, 0.0, 1.0))


func _unhandled_input(event: InputEvent) -> void:
	if Engine.is_editor_hint():
		return
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		_trigger_flash(1.0)
	elif event is InputEventKey and event.pressed and event.keycode == KEY_SPACE:
		_trigger_flash(1.0)


func _trigger_flash(strength: float) -> void:
	_flash = maxf(_flash, strength)


func _cache_scene_refs() -> void:
	_camera = get_node_or_null("Camera") as Camera3D

	_rain_mat = _rect_material("ShaderOverlay/RainDrops")
	_mud_mat = _rect_material("ShaderOverlay/MudSplat")
	_fx_mat = _rect_material("ShaderOverlay/SpeedFx")
	_streaks_mat = _rect_material("ShaderOverlay/SpeedStreaks")
	_flash_mat = _rect_material("ShaderOverlay/HitFlash")

	_flame_instances.clear()
	for path in ["ExhaustFlame/Jets", "ExhaustFlame/Core"]:
		var inst := get_node_or_null(path) as GeometryInstance3D
		if inst != null:
			_flame_instances.append(inst)

	_rings.clear()
	var rings_root := get_node_or_null("ImpactRings")
	if rings_root != null:
		var idx := 0
		for child in rings_root.get_children():
			if child is MeshInstance3D and child.material_override is ShaderMaterial:
				_rings.append({"mat": child.material_override, "progress": -idx * 0.45})
				idx += 1


func _rect_material(node_path: String) -> ShaderMaterial:
	var rect := get_node_or_null(node_path) as CanvasItem
	if rect != null and rect.material is ShaderMaterial:
		return rect.material as ShaderMaterial
	return null


## Подставляет процедурные меши (с нужной ориентацией UV снизу-вверх) и
## процедурные маски травы/дыма, если они не заданы вручную в сцене.
func _setup_procedural_assets() -> void:
	var foliage_root := get_node_or_null("FoliageWind")
	if foliage_root != null:
		var blade_quad := _make_unit_quad(0.55, 1.25)
		var blade_tex: Texture2D = null
		for child in foliage_root.get_children():
			if child is MeshInstance3D:
				if child.mesh == null:
					child.mesh = blade_quad
				var mat := child.material_override as ShaderMaterial
				if mat != null and mat.get_shader_parameter("albedo_texture") == null:
					if blade_tex == null:
						blade_tex = _make_blade_texture()
					mat.set_shader_parameter("albedo_texture", blade_tex)

	var jets := get_node_or_null("ExhaustFlame/Jets") as MeshInstance3D
	if jets != null and jets.mesh == null:
		jets.mesh = _make_jet_mesh()

	var core := get_node_or_null("ExhaustFlame/Core") as MeshInstance3D
	if core != null and core.mesh == null:
		core.mesh = _make_unit_quad(0.6, 0.6)

	var spray := get_node_or_null("GravelSpray") as CPUParticles3D
	if spray != null and spray.mesh is QuadMesh:
		var spray_mat := (spray.mesh as QuadMesh).material as ShaderMaterial
		if spray_mat != null and spray_mat.get_shader_parameter("albedo_texture") == null:
			spray_mat.set_shader_parameter("albedo_texture", _make_puff_texture())

	var rings_root := get_node_or_null("ImpactRings")
	if rings_root != null:
		var ring_quad := _make_unit_quad(2.2, 2.2)
		for child in rings_root.get_children():
			if child is MeshInstance3D and child.mesh == null:
				child.mesh = ring_quad


## Квад в плоскости XY, центр в основании: UV (0,0) — низ-лево, v растёт вверх.
func _make_unit_quad(width: float, height: float) -> ArrayMesh:
	var verts := PackedVector3Array(
		[
			Vector3(-width * 0.5, 0.0, 0.0),
			Vector3(width * 0.5, 0.0, 0.0),
			Vector3(width * 0.5, height, 0.0),
			Vector3(-width * 0.5, height, 0.0),
		]
	)
	var uvs := PackedVector2Array(
		[Vector2(0.0, 0.0), Vector2(1.0, 0.0), Vector2(1.0, 1.0), Vector2(0.0, 1.0)]
	)
	var normals := PackedVector3Array([Vector3.BACK, Vector3.BACK, Vector3.BACK, Vector3.BACK])
	var indices := PackedInt32Array([0, 1, 2, 0, 2, 3])
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


## Два скрещённых прямоугольника вдоль -Z: v = 1 у среза трубы (z = 0),
## v = 0 на кончике (z = -1) — как ждёт exhaust_flame.gdshader.
func _make_jet_mesh() -> ArrayMesh:
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var normals := PackedVector3Array()
	var indices := PackedInt32Array()
	for plane in range(2):
		var side := Vector3.RIGHT if plane == 0 else Vector3.UP
		var normal := Vector3.UP if plane == 0 else Vector3.RIGHT
		var base := verts.size()
		verts.append_array(
			[
				-side * 0.5,
				side * 0.5,
				side * 0.5 + Vector3(0, 0, -1),
				-side * 0.5 + Vector3(0, 0, -1),
			]
		)
		uvs.append_array([Vector2(0, 1), Vector2(1, 1), Vector2(1, 0), Vector2(0, 0)])
		for i in range(4):
			normals.append(normal)
		indices.append_array([base, base + 1, base + 2, base, base + 2, base + 3])
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


## Травинка с альфой: изогнутый стебель, широкий низ, тонкий кончик.
func _make_blade_texture() -> Texture2D:
	var size := Vector2i(32, 64)
	var img := Image.create_empty(size.x, size.y, false, Image.FORMAT_RGBA8)
	for y in range(size.y):
		var t := float(y) / float(size.y - 1)
		var half_width := lerpf(0.34, 0.03, t)
		var bend := 0.22 * t * t
		for x in range(size.x):
			var u := float(x) / float(size.x - 1)
			var edge := absf(u - 0.5 - bend)
			var inside := 1.0 - smoothstep(half_width * 0.75, half_width, edge)
			var shade := lerpf(0.55, 1.05, t)
			img.set_pixel(
				x, y, Color(0.42 * shade, 0.78 * shade, 0.3 * shade, clampf(inside, 0.0, 1.0))
			)
	return ImageTexture.create_from_image(img)


## Мягкое пятно дыма: радиальная альфа с неровным краем.
func _make_puff_texture() -> Texture2D:
	var size := 64
	var img := Image.create_empty(size, size, false, Image.FORMAT_RGBA8)
	var noise := FastNoiseLite.new()
	noise.seed = 7
	noise.frequency = 0.09
	for y in range(size):
		for x in range(size):
			var uv := Vector2(x, y) / float(size - 1) * 2.0 - Vector2.ONE
			var dist := uv.length()
			var n := noise.get_noise_2d(float(x), float(y)) * 0.22
			var alpha := clampf(1.0 - smoothstep(0.32, 0.94, dist + n), 0.0, 1.0)
			img.set_pixel(x, y, Color(1.0, 1.0, 1.0, alpha))
	return ImageTexture.create_from_image(img)
