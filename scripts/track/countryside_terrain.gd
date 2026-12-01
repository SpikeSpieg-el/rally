## Непрерывный мировой профиль; совпадает с terrain() инструмента авторинга.
## В отличие от высоты ближайшей дороги не скачет на границах веток сети.
extends RefCounted

static func height_at(x: float, z: float) -> float:
	var h: float = _bump(x, z, 120.0, -60.0, 900.0, 520.0, -38.0, 6.5)
	h += _bump(x, z, -1500.0, -1000.0, 1100.0, 800.0, 20.0, -6.0)
	h += _bump(x, z, 1500.0, 1200.0, 900.0, 700.0, -15.0, 7.5)
	h += _bump(x, z, -1900.0, 300.0, 800.0, 700.0, 0.0, 3.5)
	h += 1.6 * sin(x / 210.0 + z / 340.0) + 1.1 * cos(x / 130.0 - z / 170.0)
	h += 0.6 * sin((x - z) / 90.0)
	var d: float = Vector2(x, z).length()
	if d > 1900.0:
		h += 0.0016 * pow(d - 1900.0, 1.12)
	return h


static func _bump(x: float, z: float, cx: float, cz: float, rx: float, rz: float, angle: float, amp: float) -> float:
	var rot: float = deg_to_rad(angle)
	var u: float = (cos(rot) * (x - cx) + sin(rot) * (z - cz)) / rx
	var v: float = (-sin(rot) * (x - cx) + cos(rot) * (z - cz)) / rz
	return amp * exp(-(u * u + v * v))
