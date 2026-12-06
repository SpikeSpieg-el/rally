## Профиль ИИ-гонщика. Это и есть «характер» соперника: темп, умение в
## поворотах, стабильность, агрессия, предпочтения по покрытию и то, как он
## учится. Профили — обычные Resource, их можно править в инспекторе и
## собирать собственные «команды» соперников для трассы.
##
## 10 заводских типов используют один мозг и переносят опыт между трассами
## по покрытию и классу поворота (см. ai_rival_memory.gd).
class_name AiRivalProfile
extends Resource

## Короткий id (для сохранения обучения по трассе).
@export var id: String = "rookie"
## Имя на табло.
@export var display_name: String = "Новичок"
## Цвет кузова соперника.
@export var color: Color = Color(0.2, 0.8, 0.3)
## Полная игровая сцена машины: кузов, колёса и та же физика, что у игрока.
@export var vehicle_id: String = "mitsubishi"

## Базовый темп относительно эталонной скорости трассы (0.7..1.15).
@export_range(0.7, 1.15, 0.01) var pace: float = 0.9
## Насколько близко к физическому пределу в поворотах (0.4..1.0).
## 1.0 — выжимает дугу по самому краю сцепления.
@export_range(0.4, 1.0, 0.01) var corner_skill: float = 0.8
## Разброс скорости (дрожание рук). Чем выше, тем «неровнее» едет соперник.
@export_range(0.0, 0.08, 0.005) var consistency: float = 0.02
## Точка торможения: -1 — рано, +1 — поздно (входит глубже, рискованнее).
@export_range(-1.0, 1.0, 0.05) var brake_bias: float = 0.0
## Агрессия: риск на прямых, попытки обгона, чуть выше порог ошибки.
@export_range(0.0, 1.0, 0.05) var aggression: float = 0.4
## Смещение линии в повороте (м): положительное — к апексу.
@export_range(-2.0, 2.0, 0.1) var line_bias: float = 0.3
## Скорость изменения оценки риска после наблюдений (0..0.25).
@export_range(0.0, 0.25, 0.01) var learning_rate: float = 0.08
## Темп падает с дистанцией (усталость шин/пилота), 0 = нет.
@export_range(0.0, 0.4, 0.02) var fade: float = 0.0
## Желаемая интенсивность разгона / плановое замедление (м/с²).
## Это настройки пилота, не дополнительные силы или усилители тормозов.
@export_range(3.0, 14.0, 0.5) var accel: float = 8.0
@export_range(6.0, 22.0, 0.5) var brake: float = 14.0
## Множители скорости по покрытиям (если ключа нет — 1.0).
## Ключи: gravel, mud, asphalt, snow, ice.
@export var surface_affinity: Dictionary = {}

## Attention to demonstrations: pace / braking / throttle / line / headway.
## Independent channels, not a single catch-up multiplier.
@export var imitation_weights: PackedFloat32Array = PackedFloat32Array([0.5, 0.5, 0.5, 0.5, 0.5])
@export_range(0.0, 1.0) var exploration: float = 0.2
@export_range(0.0, 1.0) var caution: float = 0.5


## Собрать 10 заводских типов. Они общие — один и тот же список на всех
## трассах. Навыки переносятся, результаты хранятся отдельно по трассам.
static func default_roster() -> Array[AiRivalProfile]:
	var out: Array[AiRivalProfile] = []
	out.append(
		_mk(
			"metronom",
			"Метроном",
			Color(0.227, 0.482, 0.835),
			{
				pace = 0.97,
				corner_skill = 0.9,
				consistency = 0.006,
				aggression = 0.3,
				learning_rate = 0.09
			}
		)
	)
	out.append(
		_mk(
			"buran",
			"Буран",
			Color(0.498, 0.890, 1.0),
			{
				pace = 1.03,
				corner_skill = 0.95,
				consistency = 0.035,
				brake_bias = 0.6,
				aggression = 0.85,
				line_bias = 0.8,
				brake = 12.0,
				learning_rate = 0.1
			}
		)
	)
	out.append(
		_mk(
			"starik",
			"Старик",
			Color(0.604, 0.627, 0.651),
			{
				pace = 0.9,
				corner_skill = 0.68,
				consistency = 0.01,
				brake_bias = -0.8,
				aggression = 0.15,
				line_bias = -0.2,
				accel = 6.0,
				learning_rate = 0.06
			}
		)
	)
	out.append(
		_mk(
			"asfalt_king",
			"Асфальтовый король",
			Color(0.824, 0.231, 0.231),
			{
				pace = 1.02,
				corner_skill = 0.95,
				consistency = 0.02,
				aggression = 0.6,
				learning_rate = 0.1,
				surface_affinity = {asphalt = 1.12, gravel = 0.86, snow = 0.72, mud = 0.82}
			}
		)
	)
	out.append(
		_mk(
			"grjaz_devil",
			"Грязевой дьявол",
			Color(0.784, 0.455, 0.165),
			{
				pace = 1.0,
				corner_skill = 0.92,
				consistency = 0.025,
				aggression = 0.6,
				learning_rate = 0.1,
				surface_affinity = {gravel = 1.12, mud = 1.08, asphalt = 0.9, snow = 0.8}
			}
		)
	)
	out.append(
		_mk(
			"zim_volt",
			"Зимний волк",
			Color(0.749, 0.914, 1.0),
			{
				pace = 1.0,
				corner_skill = 0.93,
				consistency = 0.018,
				aggression = 0.55,
				learning_rate = 0.1,
				surface_affinity = {snow = 1.18, ice = 1.12, asphalt = 0.9}
			}
		)
	)
	out.append(
		_mk(
			"novichok",
			"Новичок",
			Color(0.298, 0.686, 0.314),
			{
				pace = 0.86,
				corner_skill = 0.66,
				consistency = 0.05,
				aggression = 0.35,
				learning_rate = 0.18
			}
		)
	)
	out.append(
		_mk(
			"kvalifier",
			"Квалифайер",
			Color(0.608, 0.349, 0.714),
			{
				pace = 1.06,
				corner_skill = 0.95,
				consistency = 0.045,
				aggression = 0.7,
				fade = 0.18,
				learning_rate = 0.11
			}
		)
	)
	out.append(
		_mk(
			"taktik",
			"Тактик",
			Color(0.102, 0.737, 0.612),
			{
				pace = 0.98,
				corner_skill = 0.9,
				consistency = 0.02,
				aggression = 0.65,
				brake_bias = -0.25,
				line_bias = 0.6,
				learning_rate = 0.13
			}
		)
	)
	out.append(
		_mk(
			"champion",
			"Чемпион",
			Color(0.945, 0.769, 0.059),
			{
				pace = 1.08,
				corner_skill = 1.0,
				consistency = 0.012,
				aggression = 0.7,
				brake_bias = 0.1,
				line_bias = 0.9,
				accel = 9.0,
				learning_rate = 0.12
			}
		)
	)
	# Each archetype selects different evidence from the SAME demonstration.
	var attention: Array[PackedFloat32Array] = [
		PackedFloat32Array([0.3, 0.8, 0.5, 0.4, 0.8]),
		PackedFloat32Array([0.8, 0.9, 0.7, 0.5, 0.2]),
		PackedFloat32Array([0.2, 0.9, 0.3, 0.3, 1.0]),
		PackedFloat32Array([0.6, 0.7, 0.5, 1.0, 0.4]),
		PackedFloat32Array([0.5, 0.4, 1.0, 0.7, 0.4]),
		PackedFloat32Array([0.3, 1.0, 0.8, 0.8, 0.7]),
		PackedFloat32Array([0.9, 0.8, 0.9, 0.9, 0.8]),
		PackedFloat32Array([1.0, 0.5, 1.0, 0.4, 0.2]),
		PackedFloat32Array([0.4, 0.7, 0.5, 0.8, 1.0]),
		PackedFloat32Array([0.7, 0.8, 0.8, 0.9, 0.7]),
	]
	for i in range(out.size()):
		out[i].imitation_weights = attention[i]
		out[i].exploration = clampf(out[i].consistency * 8.0, 0.05, 0.5)
		# Factory field is combative, but distinct: even the cautious driver
		# races for position, while the bully stays the most confrontational.
		out[i].aggression = 0.45 + out[i].aggression * 0.55
		out[i].caution = 1.0 - out[i].aggression * 0.8
	return out


static func _mk(p_id: String, p_name: String, p_color: Color, p: Dictionary) -> AiRivalProfile:
	var prof := AiRivalProfile.new()
	prof.id = p_id
	prof.display_name = p_name
	prof.color = p_color
	var vehicles := PackedStringArray(["mitsubishi", "subaru", "golf"])
	prof.vehicle_id = vehicles[posmod(hash(p_id), 3)]
	if p.has("pace"):
		prof.pace = float(p["pace"])
	if p.has("corner_skill"):
		prof.corner_skill = float(p["corner_skill"])
	if p.has("consistency"):
		prof.consistency = float(p["consistency"])
	if p.has("brake_bias"):
		prof.brake_bias = float(p["brake_bias"])
	if p.has("aggression"):
		prof.aggression = float(p["aggression"])
	if p.has("line_bias"):
		prof.line_bias = float(p["line_bias"])
	if p.has("learning_rate"):
		prof.learning_rate = float(p["learning_rate"])
	if p.has("fade"):
		prof.fade = float(p["fade"])
	if p.has("accel"):
		prof.accel = float(p["accel"])
	if p.has("brake"):
		prof.brake = float(p["brake"])
	if p.has("surface_affinity"):
		prof.surface_affinity = p["surface_affinity"]
	return prof
