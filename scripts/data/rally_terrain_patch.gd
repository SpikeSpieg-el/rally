## Локальная правка земли в мировых координатах, сохраняемая в .tres.
## Не зависит от километража: работает между любыми дорогами открытого мира.
@tool
class_name RallyTerrainPatch
extends Resource

@export var center: Vector3 = Vector3.ZERO
@export var radius: Vector2 = Vector2(40.0, 40.0)
@export var height_offset: float = 1.0
@export var flatten: bool = false
## Озеро: center.y — уровень воды, height_offset — отрицательная глубина.
@export var water: bool = false
@export_range(1.0, 80.0, 0.5) var bank_width: float = 18.0


func apply_height(x: float, z: float, height: float) -> float:
	var r := Vector2(maxf(1.0, radius.x), maxf(1.0, radius.y))
	var delta := Vector2(x - center.x, z - center.z) / r
	var d: float = delta.length()
	if water:
		var outer: float = 1.0 + bank_width / minf(r.x, r.y)
		var bed: float = center.y - maxf(0.5, absf(height_offset))
		return lerpf(minf(height, bed), height, smoothstep(0.75, outer, d))
	var weight: float = 1.0 - smoothstep(0.0, 1.0, d)
	return lerpf(height, center.y, weight) if flatten else height + height_offset * weight
