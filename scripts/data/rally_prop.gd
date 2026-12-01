## Один вид обстановки: КАКУЮ сцену ставить и КАК её ставить.
##
## Раньше лес, кусты и камни собирались прямо в коде rally_stage.gd — открыть
## и поправить такой ассет в редакторе было нельзя. Теперь каждый вид — это
## обычная сцена из scenes/props/ плюс правила расстановки здесь. Хотите новый
## пропс: соберите сцену, добавьте RallyProp в библиотеку
## (data/stage/default_prop_library.tres) — и он поедет в процедурный лес.
##
## Сцена пропса должна стоять «на земле»: начало координат — точка касания
## грунта, всё остальное поднято над нулём внутри сцены. Тогда множитель
## размера из `size` масштабирует пропс целиком, а не утапливает его в землю.
@tool
class_name RallyProp
extends Resource

@export_group("Ассет")
## Короткий id латиницей (как имя файла сцены). По нему вид ищется в коде и
## в поле `undergrowth_prop_id` конфига обстановки.
@export var id: String = ""
## Понятное название для инспектора (по-русски).
@export var display_name: String = ""
## Сцена ассета: открывается и правится в редакторе как обычный объект.
## Перед расстановкой сцена один раз «запекается» в MultiMesh, поэтому её
## меши и материалы — ровно то, что видно в заезде.
@export var scene: PackedScene = null
## Доля в обычной «урне». 0 — только заполнение или спутник
## (ground_cover либо undergrowth_prop_id в RallySceneryConfig).
@export_range(0.0, 10.0, 0.01) var weight: float = 1.0

@export_group("Размер и поворот")
## Диапазон множителя размера (x — минимум, y — максимум).
@export var size: Vector2 = Vector2(0.8, 1.4)
## Дополнительный разброс ширины по осям X и Z.
@export var width_jitter: Vector2 = Vector2(0.9, 1.1)
## Дополнительный разброс высоты по оси Y.
@export var height_jitter: Vector2 = Vector2(0.9, 1.1)
## Дополнительный подъём над землёй, м (умножается на размер).
@export var y_offset: float = 0.0
## Случайный поворот вокруг вертикали (у заборов и щитов имеет смысл выключить).
@export var random_yaw: bool = true

enum Category { FOREST, VEGETATION, ROCKS, FIELD, FENCE, RALLY }

@export_group("Где растёт")
## Категория определяет совместимые участки, а не только имя группы.
@export var category: Category = Category.FOREST
## Отступ от кромки дороги. -1 — общий минимум обстановки.
@export_range(-1.0, 100.0, 0.5) var min_offset: float = -1.0
## Радиус свободного места при единичном масштабе (без пересечений с соседями).
@export_range(0.2, 6.0, 0.1) var placement_radius: float = 1.8
## Локальная ось X ассета направлена вдоль дороги (забор, щит, барьер).
@export var align_to_road: bool = false
## Фасад (+Z ассета) смотрит на дорогу: дома поворачиваются к улице
## в зависимости от того, на какой стороне они стоят.
@export var face_road: bool = false
## Предельный отступ от кромки дорожного коридора, м. 0 — как у остальных (cfg.max_offset).
## Маленькое значение сажает «реквизит» (мешки, покрышки, щиты) ближе к дороге.
@export_range(0.0, 400.0, 1.0) var max_offset: float = 0.0

@export_group("Тень и мелочь")
## Мелкий объект: не отбрасывает тень и пропадает раньше крупного.
@export var small: bool = false
## Шанс посадить рядом спутника (трава, папоротник — id в конфиге обстановки).
@export_range(0.0, 1.0, 0.01) var undergrowth_chance: float = 0.0

@export_group("Биомы и заполнение")
## Пусто — все биомы; иначе id из RallySceneryBiome (также для обычных пропсов).
@export var biome_ids: Array[String] = []
## Независимый слой заполнения, не участвует в урне крупных объектов.
@export var ground_cover: bool = false
## Вес внутри биома, независимо от weight (у заполнения weight обычно 0).
@export_range(0.0, 10.0, 0.05) var cover_weight: float = 1.0
## Допустимый уклон грунта для заполнения, градусы.
@export_range(0.0, 89.0, 1.0) var cover_max_slope: float = 42.0
## Допустимая мировая высота, м.
@export var cover_altitude: Vector2 = Vector2(-10000.0, 10000.0)

@export_group("Коллизия")
## В пределах скольки метров от кромки полотна ставить коллизию. 0 — без
## коллизии: сквозь кусты и траву машина проезжает. У пропсов, которые
## ставит оформление (палатки, машины, знаки), расстояние не важно — важна
## форма `collider_shape`.
@export_range(0.0, 200.0, 1.0) var collider_max_offset: float = 0.0
## Минимальный шаг между коллизиями одного вида вдоль трассы, м. 0 — у
## каждого экземпляра своя коллизия (так и должно быть: раньше шаг 45 м
## оставлял большинство деревьев призрачными).
@export_range(0.0, 500.0, 1.0) var collider_spacing: float = 0.0

## Форма коллизии.
##   CYLINDER — цилиндр collider_radius × collider_height (ствол дерева);
##   SCENE — фигуры CollisionShape3D, нарисованные в самой сцене пропса;
##   AUTO — фигуры из сцены, а если их нет — коробка по габаритам меша;
##   BOX_FIT / CYLINDER_FIT / SPHERE_FIT — по габаритам меша × collider_fit_scale;
##   NONE — без коллизии даже у поставленного оформлением пропса.
## Размеры везде умножаются на масштаб экземпляра.
enum ColliderShape { CYLINDER, SCENE, AUTO, BOX_FIT, CYLINDER_FIT, SPHERE_FIT, NONE }
@export var collider_shape: ColliderShape = ColliderShape.CYLINDER
@export_range(0.05, 5.0, 0.05) var collider_radius: float = 0.45
@export_range(0.5, 40.0, 0.1) var collider_height: float = 9.0
@export_range(-5.0, 5.0, 0.01) var collider_y_offset: float = 0.0
## Множитель габаритов для *_FIT: камни и кусты круглее своей коробки.
@export var collider_fit_scale: Vector3 = Vector3.ONE

@export_group("Разрушение")
## Пропс не прикован: от удара машины рассыпается на физические обломки.
## Настройка обломков, щепок и звука — RallyBreakableConfig у сцены этапа.
@export var breakable: bool = false
## Масса целого пропса, кг: чем тяжелее, тем сильнее тормозит машину.
@export_range(0.5, 2000.0, 0.5, "suffix:кг") var break_mass_kg: float = 40.0
## Рассыпаться на части (каждый MeshInstance3D сцены — свой обломок).
## Выключено — пропс улетает целиком.
@export var break_into_parts: bool = true
## Цвет щепок этого пропса. Прозрачный — цвет из настройки разрушения.
@export var splinter_color: Color = Color(0, 0, 0, 0)


## Нужен ли этому виду физический ствол.
func has_collider() -> bool:
	return collider_max_offset > 0.0 and collider_shape != ColliderShape.NONE


## Нужна ли коллизия пропсу, которого ставит оформление (не случайный лес).
func wants_placed_collider() -> bool:
	return collider_shape != ColliderShape.NONE and (collider_max_offset > 0.0 or collider_shape != ColliderShape.CYLINDER)


## Имя группы в дереве Generated/Scenery: `fir_tree` → `FirTree`.
func group_name() -> String:
	if id.is_empty():
		return "Props"
	var out := ""
	for part in id.split("_"):
		if part.is_empty():
			continue
		out += part.substr(0, 1).to_upper() + part.substr(1)
	return out if not out.is_empty() else "Props"


func supports_biome(biome_id: String) -> bool:
	return biome_ids.is_empty() or biome_ids.has(biome_id)
