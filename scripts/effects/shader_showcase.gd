## Витрина шейдеров из res://shaders. Сцена-галерея: каждый эффект работает
## в деле — небо, ветер, пламя, дым, кольца ударов, столбы света, эмаль
## и три экранных слоя (жара, штрихи, вспышка удара).
##
## Запуск: откройте scenes/effects/shader_showcase.tscn и нажмите F5 (Play).
## ЛКМ или ПРОБЕЛ — вспышка удара вручную; камера медленно облетает площадку.
##
## Скрипт собирает демонстрирующую геометрию кодом: так всё видно сразу и не
## нужно искать по инспектору, какой материал на каком меше. Для игры шейдеры
## вешаются на обычные материалы — см. shaders/README_RU.md.
##
## @tool: мир строится в _ready, поэтому без него вьюпорт редактора показывает
## пустую сцену. С @tool витрина собирается и живёт прямо в редакторе.
@tool
class_name ShaderShowcase
extends Node3D

const SHADERS := "res://shaders/"

## Камера облетает эту точку.
const FOCUS := Vector3(0.0, 1.1, 0.0)
## Направление к солнцу: с ним согласованы небо, ветер и подсветка дыма.
const SUN_DIR := Vector3(0.4, 0.75, 0.5)

var _time := 0.0
var _flash := 0.0
var _flash_timer := 4.0
var _camera: Camera3D = null
var _streaks_mat: ShaderMaterial = null
var _flash_mat: ShaderMaterial = null
var _heat_mat: ShaderMaterial = null
var _flame_mats: Array[ShaderMaterial] = []
var _flame_cores: Array[MeshInstance3D] = []
var _rings: Array[Dictionary] = []


func _ready() -> void:
	_build_environment()
	_build_ground()
	_build_paint_demo()
	_build_foliage_demo()
	_build_flame_demo()
	_build_smoke_demo()
	_build_shafts_demo()
	_build_ring_demo()
	_build_screen_overlay()


func _process(delta: float) -> void:
	_time += delta

	# Медленный облёт: витрину видно со всех сторон.
	if _camera != null:
		var angle := _time * 0.12
		_camera.position = Vector3(sin(angle) * 8.5, 3.4 + sin(_time * 0.3) * 0.4, cos(angle) * 8.5)
		_camera.look_at(FOCUS)

	# Экранное: скорость «дышит», жара мерцает, удар гаснет сам.
	if _streaks_mat != null:
		var speed := 0.5 + 0.5 * sin(_time * 0.35)
		_streaks_mat.set_shader_parameter("speed", smoothstep(0.15, 0.95, speed))
	if _heat_mat != null:
		_heat_mat.set_shader_parameter("strength", 0.35 + 0.25 * sin(_time * 0.23))
	_flash = maxf(_flash - delta * 2.2, 0.0)
	if _flash_mat != null:
		_flash_mat.set_shader_parameter("flash", _flash)
	_flash_timer -= delta
	if _flash_timer <= 0.0:
		_flash_timer = 6.0
		_trigger_flash(0.85)

	# Пламя: цикл «выстрел — затухание» через инстансный uniform fade.
	var fade := 1.0 - fmod(_time * 0.6, 1.0)
	for core in _flame_cores:
		core.set_instance_shader_parameter("fade", clampf(fade, 0.0, 1.0))

	# Кольца ударов бегут по очереди: progress гоняется туда-сюда.
	for ring in _rings:
		var progress: float = ring["progress"] + delta / 0.45
		if progress > 1.35:
			progress = -randf_range(0.0, 1.2)
		ring["progress"] = progress
		(ring["mat"] as ShaderMaterial).set_shader_parameter("progress", clampf(progress, 0.0, 1.0))


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		_trigger_flash(1.0)
	elif event is InputEventKey and event.pressed and event.keycode == KEY_SPACE:
		_trigger_flash(1.0)


func _trigger_flash(strength: float) -> void:
	_flash = maxf(_flash, strength)


# --- Сцена ---------------------------------------------------------------


func _build_environment() -> void:
	var sky := Sky.new()
	sky.sky_material = _shader_material(
		SHADERS + "sky_day_sunset.gdshader",
		{"cloud_amount": 0.6, "sunset_amount": 0.85}
	)
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.glow_enabled = true
	env.glow_strength = 0.7
	var world_env := WorldEnvironment.new()
	world_env.name = "SkyAndTone"
	world_env.environment = env
	add_child(world_env)

	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.shadow_enabled = true
	sun.light_energy = 1.15
	# look_at требует узел внутри дерева — сначала add_child, потом поворот.
	add_child(sun)
	sun.position = SUN_DIR * 20.0
	sun.look_at(Vector3.ZERO)

	_camera = Camera3D.new()
	_camera.name = "Camera"
	_camera.position = Vector3(0.0, 3.4, 8.5)
	_camera.fov = 62.0
	add_child(_camera)
	_camera.current = true


func _build_ground() -> void:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.23, 0.3, 0.2)
	mat.roughness = 0.95
	var ground := MeshInstance3D.new()
	ground.name = "Ground"
	var plane := PlaneMesh.new()
	plane.size = Vector2(60.0, 60.0)
	ground.mesh = plane
	ground.material_override = mat
	add_child(ground)


func _build_paint_demo() -> void:
	var holder := Node3D.new()
	holder.name = "PaintCandy"
	holder.position = Vector3(-5.0, 1.35, 0.0)
	add_child(holder)

	var body := MeshInstance3D.new()
	body.name = "CandySphere"
	var sphere := SphereMesh.new()
	sphere.radius = 1.1
	sphere.height = 2.2
	body.mesh = sphere
	body.material_override = _shader_material(
		SHADERS + "car_paint_candy.gdshader",
		{"paint_tint": Color(0.9, 0.14, 0.2), "flake_strength": 0.55, "rim_strength": 0.5}
	)
	holder.add_child(body)

	# Диск рядом: та же эмаль в холодном цвете — видно, как живёт френель.
	var disc := MeshInstance3D.new()
	disc.name = "CandyDisc"
	var torus := TorusMesh.new()
	torus.inner_radius = 0.42
	torus.outer_radius = 0.72
	disc.mesh = torus
	disc.position = Vector3(2.2, -0.35, 0.6)
	disc.rotation_degrees = Vector3(-24.0, 30.0, 0.0)
	disc.material_override = _shader_material(
		SHADERS + "car_paint_candy.gdshader",
		{"paint_tint": Color(0.16, 0.5, 0.95), "flip_strength": 0.45, "rim_strength": 0.6}
	)
	holder.add_child(disc)


func _build_foliage_demo() -> void:
	var holder := Node3D.new()
	holder.name = "FoliageWind"
	holder.position = Vector3(-2.2, 0.0, 0.0)
	add_child(holder)

	var blade_tex := _make_blade_texture()
	for i in range(7):
		var blade := MeshInstance3D.new()
		blade.name = "Blade_%d" % i
		blade.mesh = _make_unit_quad(0.55, 1.25)
		blade.position = Vector3(-1.1 + i * 0.36, 0.0, randf_range(-0.35, 0.35))
		blade.rotation_degrees = Vector3(0.0, randf_range(-40.0, 40.0), 0.0)
		blade.material_override = _shader_material(
			SHADERS + "foliage_wind.gdshader",
			{
				"albedo_texture": blade_tex,
				"alpha_cutoff": 0.4,
				"wind_strength": 0.16,
				"translucency": 0.85,
				"sun_direction": SUN_DIR,
			}
		)
		holder.add_child(blade)


func _build_flame_demo() -> void:
	var holder := Node3D.new()
	holder.name = "ExhaustFlame"
	holder.position = Vector3(0.4, 1.15, 0.0)
	add_child(holder)

	# «Труба» — простой бокс, чтобы пламени было от чего стрелять.
	var pipe := MeshInstance3D.new()
	pipe.name = "Pipe"
	var box := BoxMesh.new()
	box.size = Vector3(0.34, 0.34, 1.1)
	pipe.mesh = box
	var pipe_mat := StandardMaterial3D.new()
	pipe_mat.albedo_color = Color(0.16, 0.16, 0.18)
	pipe_mat.metallic = 0.8
	pipe_mat.roughness = 0.45
	pipe.material_override = pipe_mat
	pipe.position = Vector3(0.0, 0.0, 0.45)
	holder.add_child(pipe)

	# Язык пламени: два скрещённых квада с UV как у меша ExhaustFlameFx
	# (v = 1 у среза, v = 0 на кончике).
	var jet_mat := _shader_material(
		SHADERS + "exhaust_flame.gdshader",
		{"shape": 0, "heat": 1.6, "billboard": false}
	)
	_flame_mats.append(jet_mat)
	var jets := MeshInstance3D.new()
	jets.name = "Jets"
	jets.mesh = _make_jet_mesh()
	jets.material_override = jet_mat
	jets.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	holder.add_child(jets)

	# Ядро у среза: билборд со своим материалом (billboard + shape = 1).
	var core_mat := _shader_material(
		SHADERS + "exhaust_flame.gdshader",
		{"shape": 1, "heat": 1.8, "billboard": true}
	)
	var core := MeshInstance3D.new()
	core.name = "Core"
	core.mesh = _make_unit_quad(0.6, 0.6)
	core.position = Vector3(0.0, 0.0, -0.12)
	core.material_override = core_mat
	core.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	holder.add_child(core)
	_flame_cores.append(core)


func _build_smoke_demo() -> void:
	var puff_mat := _shader_material(
		SHADERS + "soft_smoke.gdshader",
		{
			"albedo_texture": _make_puff_texture(),
			"soft_fade": 1.4,
			"erosion": 0.5,
			"sun_direction": SUN_DIR,
		}
	)
	var quad := QuadMesh.new()
	quad.size = Vector2(1.1, 1.1)
	quad.material = puff_mat

	var particles := CPUParticles3D.new()
	particles.name = "SoftSmoke"
	particles.position = Vector3(3.2, 0.25, 0.0)
	particles.amount = 22
	particles.lifetime = 1.8
	particles.preprocess = 1.8
	particles.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	particles.emission_sphere_radius = 0.3
	particles.direction = Vector3.UP
	particles.spread = 24.0
	particles.gravity = Vector3(0.0, 0.32, 0.0)
	particles.initial_velocity_min = 0.35
	particles.initial_velocity_max = 0.8
	particles.mesh = quad
	var ramp := Gradient.new()
	ramp.offsets = PackedFloat32Array([0.0, 0.55, 1.0])
	ramp.colors = PackedColorArray(
		[Color(1.0, 1.0, 1.0, 0.7), Color(1.0, 1.0, 1.0, 0.4), Color(1.0, 1.0, 1.0, 0.0)]
	)
	particles.color_ramp = ramp
	add_child(particles)


func _build_shafts_demo() -> void:
	var holder := Node3D.new()
	holder.name = "LightShafts"
	holder.position = Vector3(5.4, 0.0, -0.4)
	holder.rotation_degrees = Vector3(0.0, -18.0, -14.0)
	add_child(holder)

	for i in range(3):
		var shaft := MeshInstance3D.new()
		shaft.name = "Shaft_%d" % i
		# UV: v = 0 у источника (низ), v = 1 у дальнего конца (верх).
		shaft.mesh = _make_unit_quad(1.5 + i * 0.5, 6.5)
		shaft.position = Vector3(-1.2 + i * 1.2, 3.2, -0.3 * i)
		shaft.material_override = _shader_material(
			SHADERS + "light_shafts.gdshader",
			{"intensity": 0.85, "noise_scale": 1.4, "pulse": 0.3}
		)
		shaft.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		holder.add_child(shaft)


func _build_ring_demo() -> void:
	var spots := [Vector3(-1.0, 0.35, 2.2), Vector3(2.6, 0.35, 1.8), Vector3(0.5, 0.35, -2.4)]
	for i in range(spots.size()):
		var ring := MeshInstance3D.new()
		ring.name = "ImpactRing_%d" % i
		ring.mesh = _make_unit_quad(2.2, 2.2)
		ring.position = spots[i]
		var mat := _shader_material(
			SHADERS + "impact_ring.gdshader",
			{"intensity": 1.7, "spikes": 0.55, "billboard": true}
		)
		ring.material_override = mat
		ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(ring)
		_rings.append({"mat": mat, "progress": -i * 0.45})


func _build_screen_overlay() -> void:
	var layer := CanvasLayer.new()
	layer.name = "ShaderOverlay"
	add_child(layer)

	# Порядок слоёв: жара → ретро-фильтр (в игре) → штрихи → вспышка удара.
	_heat_mat = _shader_material(SHADERS + "heat_shimmer.gdshader", {"strength": 0.4})
	layer.add_child(_make_overlay_rect(_heat_mat))

	_streaks_mat = _shader_material(SHADERS + "speed_streaks.gdshader", {"speed": 0.0})
	layer.add_child(_make_overlay_rect(_streaks_mat))

	_flash_mat = _shader_material(SHADERS + "hit_flash.gdshader", {"flash": 0.0})
	layer.add_child(_make_overlay_rect(_flash_mat))


# --- Помощники -----------------------------------------------------------


func _shader_material(shader_path: String, params: Dictionary = {}) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load(shader_path) as Shader
	for key in params:
		mat.set_shader_parameter(key, params[key])
	return mat


func _make_overlay_rect(mat: ShaderMaterial) -> ColorRect:
	var rect := ColorRect.new()
	rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rect.material = mat
	return rect


## Квад в плоскости XY, центр в основании: UV (0,0) — низ-лево, v растёт вверх.
## Так вес ветра (UV.y) и «кончик пламени» (1 - UV.y) направлены предсказуемо.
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
## Строка 0 изображения — корень (v = 0 квада смотрит вниз).
func _make_blade_texture() -> Texture2D:
	var size := Vector2i(32, 64)
	var img := Image.create_empty(size.x, size.y, false, Image.FORMAT_RGBA8)
	for y in range(size.y):
		var t := float(y) / float(size.y - 1)  # 0 корень -> 1 кончик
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


## Мягкое пятно дыма: радиальная альфа с неровным краем (как у RallyDustFx).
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
