## Обстановка вдоль трассы: КАК часто и КАК плотно расставлять пропсы.
##
## Это НЕ замена ручным ассетам из Props/ManualProps — это генератор
## «фонового» леса вокруг полотна. Значения читаются при сборке мира, шаблон
## лежит в res://data/stage/default_scenery.tres, сцену можно переопределить
## полем `scenery` у корня RallyStage.
##
## ЧТО именно растёт — не здесь, а в библиотеке ассетов
## res://data/stage/default_prop_library.tres (RallyPropLibrary): там у каждого
## вида своя СЦЕНА (открывается и правится в редакторе), вес, размер и правила
## коллизии. Здесь — только раскладка: шаг, плотность, отступы и дальность.
@tool
class_name RallySceneryConfig
extends Resource

@export_group("Раскладка")
## Шаг сэмплирования вдоль трассы, м (меньше — плотнее, дороже).
@export_range(1.0, 40.0, 0.5) var sample_step: float = 7.0
## Отступ от начала и конца трассы, м.
@export_range(0.0, 200.0, 1.0) var start_margin: float = 6.0
@export_range(0.0, 200.0, 1.0) var end_margin: float = 6.0
## Сколько попыток на каждый шаг и каждый бок при плотности 1.0.
## Итог = попытки × плотность трассы × density_multiplier.
@export_range(1, 40, 1) var attempts_per_step: int = 3
## Доля удачных попыток (0–1): остальные отбрасываются, сохраняя «рваный» лес.
@export_range(0.0, 1.0, 0.01) var success_chance: float = 0.75
## Множитель плотности крупных объектов.
@export_range(0.1, 100.0, 0.5) var density_multiplier: float = 6.0
## Потолок попыток на один шаг (страховка от гигантских карт).
@export_range(1, 4000, 1) var max_attempts_per_step: int = 400
## Потолок объектов за одну сборку (0 — без потолка).
@export_range(0, 2000000, 1000) var max_instances: int = 400000
## Минимальный отступ от кромки полотна, м: свой для запечённых и обычных трасс.
@export_range(0.0, 60.0, 0.1) var min_offset_baked: float = 13.0
@export_range(0.0, 60.0, 0.1) var min_offset_plain: float = 4.5
## Максимальный отступ от кромки дорожного коридора, м (общий; у вида может быть свой меньше).
@export_range(1.0, 400.0, 1.0) var max_offset: float = 58.0
## Разброс вдоль дороги для одной попытки, м.
@export_range(0.0, 60.0, 0.1) var along_jitter: float = 3.2
## Разбрасывать попытки по всему шагу, а не только вокруг его середины:
## при большой плотности лес получается равномерным, без «сгустков» у шага.
@export var along_jitter_full_step: bool = true
## Запретная зона у чужого витка дороги сверх коридора, м.
@export_range(0.0, 60.0, 0.1) var road_clearance: float = 3.5
## Искусственный придорожный реквизит — редкий акцент, а не сплошной мусор.
@export_range(0.0, 1.0, 0.01) var roadside_prop_chance: float = 0.25
## Сажать лесные деревья во всех тематических зонах (не оставлять 75% дороги без леса).
@export var forest_in_all_zones: bool = false
## Минимальный множитель кластеризации на полянах (0 — голые прогалины, 0.55 — редкий бор).
@export_range(0.0, 2.0, 0.05) var cluster_floor: float = 0.0
## Множитель радиуса резервирования у деревьев: < 1.0 сближает стволы и кроны.
@export_range(0.1, 1.5, 0.05) var tree_spacing_scale: float = 1.0
## Доля посадок деревьев, смещённых к опушке (в пределах 16 м от коридора).
@export_range(0.0, 1.0, 0.05) var near_road_tree_bias: float = 0.0

@export_group("Биомы заполнения")
## Длина тематического участка вдоль дороги; обе стороны выбирают зоны независимо.
@export_range(40.0, 2000.0, 10.0) var biome_length: float = 240.0
## Первый профиль с нужной зоной; пустой список сохраняет старую равномерную раскладку.
@export var biomes: Array[RallySceneryBiome] = []

@export_group("Лес по площади открытого мира")
## Заполнять лесные пятна тайлами, а не только полосой вдоль дороги.
@export var world_forest: bool = false
@export_range(4.0, 20.0, 0.5) var world_forest_spacing: float = 7.5
## Ближнюю опушку рисует дорожный декоратор; дальше лес принадлежит земле.
@export_range(20.0, 160.0, 1.0) var world_forest_start: float = 70.0

@export_group("Пространственные биомы")
## Биом по точке МИРА (пятна), а не по полосе вдоль дороги: открытый мир —
## поля, леса и посёлки лежат в конкретных местах карты.
@export var spatial_biomes: bool = false
## Пятна (x, z, радиус) в мировых координатах. Внутри пятна работает
## биом с зоной biome_spot_zones[i], между пятнами — полосный zone_at.
@export var biome_spots: PackedVector3Array = []
## Зона каждого пятна (id зоны из профилей biomes).
@export var biome_spot_zones: PackedInt32Array = []


## Зона биома в мировой точке: ближайшее пятно, накрывающее точку,
## побеждает полосный фон. Вне пятен возвращается fallback.
func biome_zone_at(x: float, z: float, fallback: int) -> int:
	var count: int = mini(biome_spots.size(), biome_spot_zones.size())
	var best_zone: int = fallback
	var best_weight: float = 0.0
	for i in range(count):
		var spot: Vector3 = biome_spots[i]
		var d: float = Vector2(x - spot.x, z - spot.y).length()
		if d >= spot.z:
			continue
		var weight: float = 1.0 - d / maxf(1.0, spot.z)
		if weight > best_weight:
			best_weight = weight
			best_zone = biome_spot_zones[i]
	return best_zone


## Есть ли у конфига подкраска земли биомами (для шейдера земли).
func has_ground_tints() -> bool:
	for biome in biomes:
		if biome != null and biome.ground_tint_strength > 0.0:
			return true
	return false

@export_group("Подлесок-спутник")
## Id низкого декоративного пропса рядом с «хозяином» (например, папоротника).
## Пусто — спутник не сажается. Сам вид при этом должен лежать в библиотеке.
@export var undergrowth_prop_id: String = ""
## Виды подлеска для случайной смены спутников вокруг крупных пропсов.
## Старое поле undergrowth_prop_id остаётся запасным вариантом, если список пуст.
@export var undergrowth_prop_ids: Array[String] = []
## Совместимость со старыми списками видов заполнения. Для новых небольших
## декоративных пропсов (грибы, цветы) используйте RallyProp.ground_cover.
@export var ground_cover_prop_ids: Array[String] = []
## Плотность небольших декоративных пропсов (грибы, цветы), не травы.
@export_range(0.0, 40.0, 0.1) var ground_cover_density: float = 4.0

@export_group("Объёмная трава")
## Сцены низкополигональных пучков; они объединяются в пространственные MultiMesh.
@export var grass_prop_ids: Array[String] = ["grass", "grass2", "grass3"]
## Плотность заметных объёмных пучков; на редких трассах не опускается до нуля.
@export_range(0.0, 40.0, 0.1) var grass_density: float = 4.0
## Дополнительная плотность поверх основной (0 — дополнительного прохода нет).
@export_range(0.0, 40.0, 0.1) var extra_grass_density: float = 0.0
## Необязательный список вариантов дополнительного прохода; пустой — все grass_prop_ids.
@export var extra_grass_prop_ids: Array[String] = []
## Биомы для дополнительного прохода; пустой список означает все биомы.
@export var extra_grass_biome_ids: Array[String] = ["forest"]

## Попыток заполнения на шаг трассы и сторону.
@export_range(0, 100, 1) var ground_cover_attempts_per_step: int = 12
## Доля успешных попыток заполнения.
@export_range(0.0, 1.0, 0.01) var ground_cover_success_chance: float = 0.85
## Диапазон размера спутника (множитель к его сцене).
@export var undergrowth_size: Vector2 = Vector2(0.60, 1.25)
## Дополнительный разброс ширины спутника.
@export_range(0.5, 3.0, 0.05) var undergrowth_width_factor: float = 1.3
## Радиус разброса спутника вокруг «хозяина», м.
@export_range(0.0, 10.0, 0.1) var undergrowth_spread: float = 1.4

@export_group("Прогресс загрузки")
## Сколько попыток расстановки успевать за один кадр, пока идёт полоса
## загрузки. Меньше — полоса двигается ровнее, но сборка дольше.
@export_range(500, 200000, 500) var progress_attempts_per_frame: int = 6000

@export_group("Материалы")
## Включать ли PS1 point-фильтрацию у текстур обстановки.
@export var ps1_filter: bool = true


## Сколько попыток делать на один шаг и бок при текущей плотности трассы.
func attempts_for(density: float) -> int:
	var scaled: float = float(attempts_per_step) * maxf(density, 0.0) * maxf(density_multiplier, 0.0)
	return clampi(ceili(scaled), 1, max_attempts_per_step)


## Доля удачных попыток: чтобы итоговое число объектов совпадало с
## attempts_for() × success_chance независимо от округления.
func attempt_chance_for(density: float, attempt_count: int) -> float:
	var scaled: float = float(attempts_per_step) * maxf(density, 0.0) * maxf(density_multiplier, 0.0) * success_chance
	return clampf(scaled / float(maxi(attempt_count, 1)), 0.0, 1.0)


func biome_for_zone(zone: int) -> RallySceneryBiome:
	for biome in biomes:
		if biome != null and biome.zone == zone:
			return biome
	return null
