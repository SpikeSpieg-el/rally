## Витрина шейдеров из res://shaders. Сцена-галерея: каждый эффект работает
## в деле — PS1-небо, ветер в фолиаже, раллийная краска, гравийная россыпь,
## пламя выхлопа, гранёные кольца ударов и пять экранных слоёв (дождь,
## грязь на лобовом, ретро-фильтр speed_fx, штрихи скорости, вспышка).
##
## Запуск: откройте scenes/effects/shader_showcase.tscn и нажмите F5 (Play).
## ЛКМ или ПРОБЕЛ — вспышка удара вручную; камера медленно облетает площадку.
##
## Экранные слои (снизу вверх, порядок = порядок узлов в CanvasLayer):
##   1. rain_drops — капли на линзе, преломляют картинку по пиксельной сетке;
##   2. mud_splat — грязь копится и смахивается стеклоочистителем (wipe);
##   3. speed_fx — общий ретро-фильтр игры: сетка 270 строк, RGB555,
##      Bayer-дизер — всё, что ниже, проходит через него (как в игре);
##   4. speed_streaks — штрихи скорости поверх фильтра;
##   5. hit_flash — вспышка удара сверху всего.
## Все параметры шейдеров — явные uniform'ы; менять их можно здесь же.
##
## @tool: мир строится в _ready, поэтому без него вьюпорт редактора показывает
## пустую сцену. С @tool витрина собирается и живёт прямо в редакторе.
@tool
class_name ShaderShowcase
extends Node3D

const SHADERS := "res://shaders/"

## Камера облетает эту точку.
const FOCUS := Vector3(0.0, 1.1, 0.0)
## Направление к солнцу: с ним согласованы небо и раллийная краска.
const SUN_DIR := Vector3(0.4, 0.75, 0.5)

var _time := 0.0
var _flash := 0.0
var _flash_timer := 4.0
var _camera: Camera3D = null
var _streaks_mat: ShaderMaterial = null
var _fx_mat: ShaderMaterial = null
var _rain_mat: ShaderMaterial = null
var _mud_mat: ShaderMaterial = null
var _flash_mat: ShaderMaterial = null
# Пламя гаснет через instance uniform fade — каждый узел своё значение.
var _flame_instances: Array[GeometryInstance3D] = []
var _rings: Array[Dictionary] = []


func _ready() -> void:
	_build_environment()
	_build_ground()
	_build_paint_demo()
	_build_foliage_demo()
	_build_flame_demo()
	_build_spray_demo()
	_build_ring_demo()
	_build_screen_overlay()


func _process(delta: float) -> void:
	_time += delta

	# Медленный облёт: витрину видно со всех сторон.
	if _camera != null:
		var angle := _time * 0.12
		_camera.position = Vector3(sin(angle) * 8.5, 3.4 + sin(_time * 0.3) * 0.4, cos(angle) * 8.5)
		_camera.look_at(FOCUS)

	# Экранное: скорость «дышит» — штрихи и ретро-фильтр гоняются вместе,
	# как в игре, где их двигает одна SpeedShaderRect по скорости машины.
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
		inst.set_instance_shader_parameter("fade", clampf(fade, 0.0, 1.0))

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
	# Небо из шейдера: угловая сетка sky_resolution, постеризация тона.
	# Дизер неба выключен — его делает общий экранный ретро-фильтр (speed_fx),
	# два дизера друг на друге дают муар.
	# В Godot 4 класса ShaderSky нет: шейдер неба вешается на обычный Sky
	# (так же делают rally_stage.gd и arcade_stage.gd).
	var sky := Sky.new()
	sky.sky_material = _shader_material(
		SHADERS + "sky_day_sunset.gdshader",
		{"sky_resolution": 48.0, "color_levels": 8.0, "dither_strength": 0.0}
	)
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	# Линейный тонмаппинг: постеризованные банда не перекрашиваются градиентом.
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	var world_env := WorldEnvironment.new()
	world_env.name = "SkyAndTone"
	world_env.environment = env
	add_child(world_env)

	# Солнце освещает землю и фолиаж (краска и пыль — unshaded, со своим
	# sun_direction).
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
	mat.albedo_color = Color(0.24, 0.21, 0.16)
	mat.roughness = 1.0
	var ground := MeshInstance3D.new()
	ground.name = "Ground"
	var plane := PlaneMesh.new()
	plane.size = Vector2(60.0, 60.0)
	ground.mesh = plane
	ground.material_override = mat
	add_child(ground)


func _build_paint_demo() -> void:
	# Раллийная краска: Gouraud-свет на вершине, постеризованные блики,
	# пиксельные флейки. sun_direction — то же, что у солнца этапа.
	var holder := Node3D.new()
	holder.name = "PaintRally"
	holder.position = Vector3(-5.0, 1.35, 0.0)
	add_child(holder)

	var body := MeshInstance3D.new()
	body.name = "PaintSphere"
	var sphere := SphereMesh.new()
	sphere.radius = 1.1
	sphere.height = 2.2
	body.mesh = sphere
	body.material_override = _shader_material(
		SHADERS + "car_paint_rally.gdshader",
		{
			"sun_direction": SUN_DIR,
			"paint_tint": Color(0.85, 0.14, 0.18, 1.0),
			"flake_strength": 0.6,
			"rim_strength": 0.7,
			"color_levels": 6.0,
		}
	)
	holder.add_child(body)

	# Тор рядом: та же краска в холодном цвете — видно, как живёт кант.
	var disc := MeshInstance3D.new()
	disc.name = "PaintTorus"
	var torus := TorusMesh.new()
	torus.inner_radius = 0.42
	torus.outer_radius = 0.72
	disc.mesh = torus
	disc.position = Vector3(2.2, -0.35, 0.6)
	disc.rotation_degrees = Vector3(-24.0, 30.0, 0.0)
	disc.material_override = _shader_material(
		SHADERS + "car_paint_rally.gdshader",
		{
			"sun_direction": SUN_DIR,
			"paint_tint": Color(0.14, 0.5, 0.22, 1.0),
			"flake_scale": 60.0,
			"flake_color": Color(0.9, 1.0, 0.7, 1.0),
			"rim_strength": 0.6,
		}
	)
	holder.add_child(disc)


func _build_foliage_demo() -> void:
	# Жёсткие травинки с дизерным краем, vertex snap на виртуальную сетку
	# и ступенчатая подсветка насквозь (translucency).
	var holder := Node3D.new()
	holder.name = "FoliageWind"
	holder.position = Vector3(-2.2, 0.0, 0.0)
	add_child(holder)

	var blade_tex := _make_blade_texture()
	# Один материал на все травинки: ветер — TIME и позиция, инстансных
	# uniform'ов не нужно.
	var blade_mat := _shader_material(
		SHADERS + "foliage_wind.gdshader",
		{
			"albedo_texture": blade_tex,
			"alpha_cutoff": 0.4,
			"wind_strength": 0.16,
			"wind_speed": 1.6,
			"translucency": 0.85,
			"sun_direction": SUN_DIR,
			"vertex_snap": 0.8,
			"resolution_y": 270.0,
			"color_levels": 6.0,
		}
	)
	for i in range(7):
		var blade := MeshInstance3D.new()
		blade.name = "Blade_%d" % i
		blade.mesh = _make_unit_quad(0.55, 1.25)
		blade.position = Vector3(-1.1 + i * 0.36, 0.0, randf_range(-0.35, 0.35))
		blade.rotation_degrees = Vector3(0.0, randf_range(-40.0, 40.0), 0.0)
		blade.material_override = blade_mat
		holder.add_child(blade)


func _build_flame_demo() -> void:
	# Пламя выхлопа: два скрещённых языка (UV как у меша ExhaustFlameFx,
	# v = 1 у среза трубы) плюс билборд-ядро. Пул общий, fade — instance
	# uniform: каждый узел гаснет независимо.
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
	pipe_mat.albedo_color = Color(0.16, 0.16, 0.18, 1.0)
	pipe_mat.metallic = 0.8
	pipe_mat.roughness = 0.45
	pipe.material_override = pipe_mat
	pipe.position = Vector3(0.0, 0.0, 0.45)
	holder.add_child(pipe)

	var jet_mat := _shader_material(
		SHADERS + "exhaust_flame.gdshader",
		{
			"shape": 0,
			"heat": 1.6,
			"billboard": false,
			"noise_scale": 5.5,
			"flame_cells": 16.0,
			"fire_levels": 5.0,
			"color_levels": 6.0,
			"alpha_levels": 3.0,
		}
	)
	var jets := MeshInstance3D.new()
	jets.name = "Jets"
	jets.mesh = _make_jet_mesh()
	jets.material_override = jet_mat
	jets.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	holder.add_child(jets)
	_flame_instances.append(jets)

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
	_flame_instances.append(core)


func _build_spray_demo() -> void:
	# Гравийная россыпь из-под колеса: CPUParticles + квад с шейдером.
	# Шейдер сам рвёт край шумом по UV и постеризует цвет — текстура нужна
	# только как мягкая «пылинка», alpha ramp гасит клуб по жизни.
	var puff_mat := _shader_material(
		SHADERS + "gravel_spray.gdshader",
		{
			"albedo_texture": _make_puff_texture(),
			"billboard": true,
			"alpha_gain": 1.1,
			"edge_cells": 16.0,
			"color_levels": 5.0,
		}
	)
	var quad := QuadMesh.new()
	quad.size = Vector2(1.1, 1.1)
	quad.material = puff_mat

	var particles := CPUParticles3D.new()
	particles.name = "GravelSpray"
	# Бьёт из точки контакла колеса с гравием: назад и вверх, потом падает.
	particles.position = Vector3(2.6, 0.18, 0.0)
	particles.amount = 48
	particles.lifetime = 1.4
	particles.preprocess = 1.5
	particles.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	particles.emission_sphere_radius = 0.25
	particles.direction = Vector3(-0.7, 0.6, 0.0)
	particles.spread = 30.0
	particles.gravity = Vector3(0.0, -1.4, 0.0)
	particles.initial_velocity_min = 1.2
	particles.initial_velocity_max = 2.8
	particles.scale_amount_min = 0.5
	particles.scale_amount_max = 1.4
	particles.mesh = quad
	var ramp := Gradient.new()
	ramp.offsets = PackedFloat32Array([0.0, 0.55, 1.0])
	ramp.colors = PackedColorArray(
		[Color(1.0, 1.0, 1.0, 0.85), Color(1.0, 1.0, 1.0, 0.45), Color(1.0, 1.0, 1.0, 0.0)]
	)
	particles.color_ramp = ramp
	add_child(particles)


func _build_ring_demo() -> void:
	# Три гранёных кольца (многоугольник, а не круг) бегут по очереди:
	# у каждого свой материал — progress живёт в uniform'е материала.
	var spots := [Vector3(-1.0, 0.35, 2.2), Vector3(2.6, 0.35, 1.8), Vector3(0.5, 0.35, -2.4)]
	for i in range(spots.size()):
		var ring := MeshInstance3D.new()
		ring.name = "ImpactRing_%d" % i
		ring.mesh = _make_unit_quad(2.2, 2.2)
		ring.position = spots[i]
		var mat := _shader_material(
			SHADERS + "impact_ring.gdshader",
			{
				"intensity": 1.7,
				"spikes": 0.55,
				"segments": 8.0,
				"billboard": true,
				"color_levels": 5.0,
				"alpha_levels": 4.0,
			}
		)
		ring.material_override = mat
		ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(ring)
		_rings.append({"mat": mat, "progress": -i * 0.45})


func _build_screen_overlay() -> void:
	var layer := CanvasLayer.new()
	layer.name = "ShaderOverlay"
	add_child(layer)

	# Порядок слоёв: дождь → грязь → ретро-фильтр (speed_fx, как в игре) →
	# штрихи → вспышка. Первый узел в дереве рисуется первым (снизу).
	_rain_mat = _shader_material(
		SHADERS + "rain_drops.gdshader",
		{
			"resolution_y": 270.0,
			"drop_scale": 14.0,
			"refraction": 0.016,
			"fall_speed": 1.2,
			"color_levels": 8.0,
		}
	)
	layer.add_child(_make_overlay_rect(_rain_mat))

	_mud_mat = _shader_material(
		SHADERS + "mud_splat.gdshader",
		{"resolution_y": 270.0, "splat_scale": 10.0, "color_levels": 4.0}
	)
	layer.add_child(_make_overlay_rect(_mud_mat))

	# Тот же speed_fx, что висит на SpeedShaderRect в игре: показывает,
	# как нижние слои выглядят под общим ретро-фильтром.
	_fx_mat = _shader_material(
		SHADERS + "speed_fx.gdshader",
		{
			"retro_strength": 1.0,
			"resolution_y": 270.0,
			"color_levels": 31.0,
			"dither_strength": 1.0,
			"camera_mode": 0,
			"blur_gain": 1.5,
			"speed_stretch": 0.06,
		}
	)
	layer.add_child(_make_overlay_rect(_fx_mat))

	_streaks_mat = _shader_material(
		SHADERS + "speed_streaks.gdshader",
		{
			"resolution_y": 270.0,
			"density": 30.0,
			"length_scale": 0.8,
			"color_levels": 6.0,
			"alpha_levels": 3.0,
		}
	)
	layer.add_child(_make_overlay_rect(_streaks_mat))

	_flash_mat = _shader_material(
		SHADERS + "hit_flash.gdshader",
		{
			"resolution_y": 270.0,
			"color_levels": 5.0,
			"vignette_levels": 4.0,
			"alpha_levels": 4.0,
		}
	)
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
## Края всё равно рвёт шейдер (gravel_spray) — текстура лишь даёт силуэт.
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
