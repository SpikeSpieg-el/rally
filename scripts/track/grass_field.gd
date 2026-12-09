@tool
class_name GrassField
extends RefCounted

## Базовая травяная фактура земли; объём добавляют редкие низкополигональные
## пучки из библиотеки обстановки, собранные в пространственные MultiMesh.
##
## Этот контроллер только настраивает слой `forest_ground.gdshader`: он
## следует за сеткой рельефа, затихает у дороги и скал, получает цвет/снег/влагу
## от материала земли. Геометрию и инстансы он не создаёт и каждый кадр не
## обновляется.

const GROUND_SHADER_PATH := "res://shaders/forest_ground.gdshader"
const FALLBACK_TEXTURE: Texture2D = preload("res://textures/environment/grass_blade.png")

var _material: ShaderMaterial = null
var coverage: float = 0.0


## Настроить слой травы на уже используемом материале земли.
## Возвращает false только если материал не поддерживает шейдер земли проекта.
func setup(cfg: RallyStageSettings, ground_material: ShaderMaterial) -> bool:
	clear()
	if cfg == null or ground_material == null or ground_material.shader == null:
		return false
	if ground_material.shader.resource_path != GROUND_SHADER_PATH:
		return false

	_material = ground_material
	var texture: Texture2D = cfg.grass_field_texture
	if texture == null:
		texture = FALLBACK_TEXTURE
	_material.set_shader_parameter("grass_cover_texture", texture)
	_material.set_shader_parameter("grass_cover_tint", _vec3(cfg.grass_field_tint))
	_material.set_shader_parameter(
		"grass_cover_uv_scale", clampf(cfg.grass_field_texture_scale, 0.01, 1.0)
	)
	_material.set_shader_parameter(
		"grass_cover_patchiness", clampf(cfg.grass_field_patchiness, 0.0, 1.0)
	)
	coverage = clampf(cfg.grass_field_coverage, 0.0, 1.0) if cfg.grass_field_enabled else 0.0
	_material.set_shader_parameter("grass_cover_amount", coverage)
	return true


## Снять слой перед пересборкой сцены, чтобы параметр не пережил смену трассы.
func clear() -> void:
	if _material != null:
		_material.set_shader_parameter("grass_cover_amount", 0.0)
	_material = null
	coverage = 0.0


static func _vec3(color: Color) -> Vector3:
	return Vector3(color.r, color.g, color.b)
