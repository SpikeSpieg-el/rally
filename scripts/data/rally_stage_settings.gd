## Настройки сцены заезда: редактор, PS1-экран, осадки, окружение.
##
## ЭТО «ПУЛЬТ» ЭФФЕКТОВ, КРОМЕ СКОРОСТИ: у ощущения скорости один пульт —
## узел `VisualEffects/Speed` (`scenes/effects/speed_effect.tscn`), общий для
## всех заездов. Файл по умолчанию —
## res://data/stage/default_stage_settings.tres: откройте его в инспекторе
## Godot и меняйте значения — сцена заезда читает их при сборке мира.
## Сцена может переопределить ресурс: у корня RallyStage есть поле `settings`.
##
## Правило для агентов: НЕ добавляйте новые числа в код сцены. Число, цвет,
## размер, скорость или порог эффекта — это @export в этом файле (или в
## RallyTrackConfig / RallyWeatherConfig / RallyFxProfile), а код только
## читает значение.
@tool
class_name RallyStageSettings
extends Resource

@export_group("Сборка и редактор")
## Пересобирать трассу сразу при открытии сцены в редакторе.
@export var preview_in_editor: bool = true
## Задержка авто-пересборки после последней правки кривой/настроек, сек.
@export_range(0.05, 5.0, 0.05) var auto_rebuild_delay: float = 0.45
## Ставить ассеты из Props на землю при каждой сборке.
@export var snap_props_on_build: bool = true
## Показывать отладочные цифры в HUD (шаг сетки земли и т.п.).
@export var show_debug_info: bool = false
## Применять point-фильтрацию текстур (PS1) к объектам сцены при заезде.
@export var apply_ps1_materials: bool = true
## Автоматически сохранять верхний PNG-план при пересборке трассы в редакторе.
@export var auto_export_plan_png: bool = true
## Папка, куда сохраняются PNG-превью планов трасс.
@export var plan_preview_dir: String = "res://docs/previews"
## Базовая ширина выходного PNG-плана, px.
@export_range(480, 2400, 20, "suffix:px") var plan_preview_width: int = 1100

@export_group("PS1 / ретро-экран")
## Главный выключатель ретро-оформления (поверх `ps1_style` у трассы).
@export var ps1_enabled: bool = true
## Сила экранной PS1-стилизации (0 — без пикселизации и палитры).
@export_range(0.0, 1.0, 0.05) var retro_style_strength: float = 1.0
## Высота виртуального изображения мира; ширина следует соотношению сторон.
@export_range(180, 720, 1, "suffix:px") var retro_resolution_height: int = 270
## Лёгкая привязка вершин дороги и земли к экранной сетке (0 — без дрожания).
@export_range(0.0, 1.0, 0.05) var retro_vertex_snap: float = 0.15
## Бит на канал для экранной палитры поверх трассы. -1 — брать из трассы.
@export_range(-1, 8, 1) var retro_color_bits_override: int = -1

# Эффект скорости сюда НЕ относится: у него один пульт — узел
# `VisualEffects/Speed` (`scenes/effects/speed_effect.tscn`), общий для всех
# заездов. Поля ниже оставлены только чтобы старые .tres открывались без
# ошибок. `@export_storage` = значение читается из файла, но в инспекторе его
# нет: второго набора ползунков, который ни на что не влияет, больше нет.
# Разовый перенос старых чисел в узел — кнопка у корня этапа
# «Перенести старый ресурс в эффекты сцены».
@export_storage var speed_fx_enabled: bool = true
@export_storage var speed_effect_strength: float = 1.0
@export_storage var speed_fx_start_kmh: float = 55.0
@export_storage var speed_fx_full_kmh: float = 180.0
@export_storage var speed_blur_strength: float = 0.012
@export_storage var vignette_strength: float = 0.12
@export_storage var speed_blur_gain: float = 2.0
@export_storage var speed_cockpit_scale: float = 0.8
@export_storage var speed_edge_stretch: float = 0.02


@export_group("Осадки в мире")
## Выключатель мировых частиц (дождь/снег) без правки погодных пресетов.
@export var precipitation_enabled: bool = true
## Плотность мировых частиц осадков (множитель к пресету погоды).
@export_range(0.1, 2.0, 0.1) var precipitation_density: float = 1.0
## Сколько частиц при интенсивности 0 и 1 (дождь).
@export_range(1, 20000, 10) var rain_amount_min: int = 700
@export_range(1, 20000, 10) var rain_amount_max: int = 2400
## Сколько частиц при интенсивности 0 и 1 (снег).
@export_range(1, 20000, 10) var snow_amount_min: int = 500
@export_range(1, 20000, 10) var snow_amount_max: int = 1800
## Время жизни капли и снежинки, сек.
@export_range(0.2, 5.0, 0.05) var rain_lifetime: float = 1.15
@export_range(0.5, 12.0, 0.1) var snow_lifetime: float = 4.0
## Размер «штриха» дождя (x — толщина, y — длина), м.
@export var rain_streak_size: Vector2 = Vector2(0.02, 0.4)
## Размер снежинки, м.
@export var snow_flake_size: Vector2 = Vector2(0.07, 0.07)
## Цвет капель и снежинок (альфа — прозрачность).
@export var rain_color: Color = Color(0.70, 0.79, 0.90, 0.38)
@export var snow_color: Color = Color(0.94, 0.97, 1.00, 0.72)
## Гравитация и скорость падения.
@export var rain_gravity: Vector3 = Vector3(0.0, -12.0, 0.0)
@export_range(0.0, 80.0, 0.5) var rain_speed_min: float = 21.0
@export_range(0.0, 80.0, 0.5) var rain_speed_max: float = 29.0
@export var snow_gravity: Vector3 = Vector3(0.0, -1.6, 0.0)
@export_range(0.0, 20.0, 0.1) var snow_speed_min: float = 1.2
@export_range(0.0, 20.0, 0.1) var snow_speed_max: float = 3.0
@export_range(0.0, 90.0, 1.0) var rain_spread: float = 3.0
@export_range(0.0, 90.0, 1.0) var snow_spread: float = 25.0
@export_range(0.1, 4.0, 0.05) var rain_scale_min: float = 0.7
@export_range(0.1, 4.0, 0.05) var rain_scale_max: float = 1.25
@export_range(0.1, 4.0, 0.05) var snow_scale_min: float = 0.6
@export_range(0.1, 4.0, 0.05) var snow_scale_max: float = 1.6
## Куда «смотрит» ветер относительно камеры: скорость ветра пресета × этот сдвиг.
@export_range(0.0, 1.0, 0.001) var rain_wind_tilt: float = 0.008
@export_range(0.0, 1.0, 0.001) var snow_wind_tilt: float = 0.025
@export var rain_box_extents: Vector3 = Vector3(32.0, 9.0, 32.0)
@export var snow_box_extents: Vector3 = Vector3(28.0, 7.0, 28.0)
## Область, внутри которой живут осадки и за пределами которой их не рисуют.
@export var precipitation_aabb: AABB = AABB(Vector3(-90.0, -65.0, -90.0), Vector3(180.0, 115.0, 180.0))
## Область рождения новых частиц следует за машиной: шаг привязки, м.
@export_range(0.5, 40.0, 0.5) var anchor_grid: float = 8.0
## Высота области рождения над машиной, м.
@export_range(0.0, 60.0, 0.5) var anchor_height: float = 11.0
## Насколько область рождения сдвигается вперёд по скорости (0 — не сдвигать).
@export_range(0.0, 2.0, 0.01) var anchor_velocity_lead: float = 0.35
## Ограничение этого сдвига, м/с.
@export_range(0.0, 200.0, 1.0) var anchor_velocity_limit: float = 50.0

@export_group("Окружение и постобработка")
## Дневное небо — шейдер `sky_day_sunset.gdshader`. Откройте материал в
## инспекторе: там все uniform'ы (палитра, закат, солнце, облачные слои,
## сетка, ступени тона). Облака живут на ПЛОСКОСТЯХ реальной высоты, поэтому
## у горизонта сгущаются и не выглядят наклейкой на куполе.
## При заезде код обновляет в ДУБЛИКАТЕ материала только погодные поля:
## day_top_color / day_horizon_color / ground_color из трассы с тонировкой
## погоды, cloud_amount / cloud_type / cloud_sharpness / cloud_base_height /
## cloud_wind_angle / cloud_wind_speed / cloud_high_amount / cirrus_amount и
## дымку горизонта (haze_color — цвет тумана сцены) из RallyWeatherConfig —
## ваши ручные значения в ресурсе не затираются. Пусто — общий материал
## проекта (data/stage/day_sky_material.tres), процедурное запасное небо
## ставится, только если недоступен и он.
@export var day_sky_material: ShaderMaterial = null
## Свечение (glow) в PS1-режиме и без него.
@export_range(0.0, 4.0, 0.01) var glow_intensity_ps1: float = 0.20
@export_range(0.0, 4.0, 0.01) var glow_intensity_normal: float = 0.45
@export_range(0.0, 1.0, 0.001) var glow_bloom_ps1: float = 0.005
@export_range(0.0, 1.0, 0.001) var glow_bloom_normal: float = 0.02
@export var ssao_enabled: bool = true
@export_range(0.1, 8.0, 0.1) var ssao_radius: float = 1.2
@export_range(0.0, 4.0, 0.05) var ssao_intensity: float = 1.0
@export_range(0.0, 200.0, 1.0) var volumetric_fog_length: float = 90.0
@export_range(0.0, 1.0, 0.01) var volumetric_fog_anisotropy: float = 0.35
@export var volumetric_fog_albedo: Color = Color(0.68, 0.73, 0.82)
## Насколько сильно дымка подмешивает цвет погоды (0 — не подмешивать).
@export_range(0.0, 1.0, 0.01) var volumetric_weather_tint: float = 0.4
## Насколько туман закрывает небо в густую погоду (границы авто-расчёта).
@export_range(0.0, 1.0, 0.01) var fog_sky_affect_min: float = 0.25
@export_range(0.0, 1.0, 0.01) var fog_sky_affect_max: float = 0.80
## Множитель «плотности» depth-тумана в PS1-режиме (1 — полностью).
@export_range(0.0, 1.0, 0.01) var fog_ps1_opacity: float = 1.0
## Кривая глубины тумана (1 — линейно).
@export_range(0.1, 4.0, 0.05) var fog_depth_curve: float = 1.0

@export_group("Край карты и границы")
## Продолжение земли за границей рельефа: «поляна», которая уходит вниз и
## растворяется в тумане. Именно она убирает обрубленный край карты на
## небольших трассах (пусто — земля снова кончается обрывом в небо).
@export var world_edge_enabled: bool = true
## Ширина поляны за краем рельефа, м. Меньше — дешевле, но дальше видно край.
@export_range(0.0, 600.0, 5.0) var world_edge_apron: float = 240.0
## Шаг сетки поляны, м. Крупнее — дешевле загрузка.
@export_range(4.0, 60.0, 1.0) var world_edge_apron_cell: float = 14.0
## Насколько поляна проседает к своему краю, м: дальний план уходит вниз.
@export_range(0.0, 120.0, 1.0) var world_edge_apron_drop: float = 18.0
## Дальние гряды на кромке поляны: силуэт холмов вместо пустого неба.
@export var world_edge_ridges: bool = true
## Высота гряд над кромкой поляны и насколько низко уходит их подошва, м.
@export_range(0.0, 200.0, 2.0) var world_edge_ridge_height: float = 46.0
@export_range(0.0, 200.0, 2.0) var world_edge_ridge_foot: float = 40.0
## Из скольких сегментов собрано кольцо гряд (больше — глаже силуэт).
@export_range(12, 192, 4) var world_edge_ridge_segments: int = 128
## Цвет гряд до подмешивания тумана погоды.
@export var world_edge_ridge_color: Color = Color(0.58, 0.66, 0.72, 1.0)
## Стены по краю карты: машина не уезжает в пустоту.
@export var world_bounds_walls: bool = true
## Отступ стен внутрь от края рельефа, м (стена стоит на земле, а не в воздухе).
@export_range(0.0, 120.0, 1.0) var world_bounds_inset: float = 8.0
## Толщина стены, м.
@export_range(1.0, 40.0, 0.5) var world_bounds_thickness: float = 6.0
## Высота стены над самой высокой точкой карты, м.
@export_range(10.0, 400.0, 5.0) var world_bounds_height: float = 120.0
## На сколько метров машина может «вылезти» за стену, прежде чем её вернут
## на трассу (страховка от телепорта, падения и щелей в углах).
@export_range(0.0, 200.0, 1.0) var world_bounds_leash: float = 24.0

## Видимый вал на месте стен: земляной откос со скальной кромкой.
##
## Невидимая стена «посреди поля» читается как баг — машина упирается в
## воздух. Вал стоит ровно на линии стен: кузов останавливается у его
## подошвы, и удар выглядит ударом о склон. Контур вала строится тем же
## прямоугольником, что и коллизия, поэтому разъехаться они не могут.
@export var world_bounds_barrier: bool = true
## Высота кромки вала над землёй, м. Низкий вал читается «бугром».
@export_range(0.0, 40.0, 0.5) var world_bounds_barrier_height: float = 7.0
## Ширина вала от подошвы до подошвы, м: половина — откос внутрь.
@export_range(4.0, 60.0, 1.0) var world_bounds_barrier_width: float = 26.0
## Шаг сегментов вала вдоль границы, м. Мелкий шаг — вал читается рельефом,
## а не гранёной стеной: у земли плоское затенение по производным, и на
## крупных треугольниках вал выглядел «картонкой».
@export_range(1.5, 40.0, 0.5) var world_bounds_barrier_cell: float = 3.0

## С какого расстояния до границы HUD предупреждает «край карты», м.
@export_range(0.0, 300.0, 5.0) var world_bounds_warn_distance: float = 60.0
## Мягкий отскок от вала, м/с: машина не «прилипает» к стене на скорости.
@export_range(0.0, 12.0, 0.5) var world_bounds_nudge: float = 3.0
## Сколько секунд можно упираться в вал, прежде чем вернут на трассу.
@export_range(0.0, 10.0, 0.5) var world_bounds_return_delay: float = 3.0

@export_group("Лесополоса по краю карты")
## Плотные ряды деревьев вдоль вала.
##
## Вал останавливает машину, но за ним всё равно видна пустая «поляна»:
## дальние гряды на горизонте далеко, а между валом и небом — голый рельеф.
## Полоса из елей, сосен и берёз в несколько рядов делает край карты лесом,
## а не обрывом декораций.
@export var world_edge_forest: bool = true
## Из каких ассетов библиотеки собирается полоса (id из RallyPropLibrary).
@export var world_edge_forest_ids: PackedStringArray = PackedStringArray(
	["pine_tree", "fir_tree", "birch_tree"]
)
## Сколько рядов деревьев ставится от вала внутрь карты.
@export_range(1, 8, 1) var world_edge_forest_rows: int = 3
## Шаг деревьев вдоль границы, м. Мельче — плотнее стена леса.
@export_range(2.0, 40.0, 0.5) var world_edge_forest_spacing: float = 6.5
## Отступ первого ряда от линии вала внутрь карты, м.
@export_range(0.0, 80.0, 1.0) var world_edge_forest_inset: float = 5.0
## Глубина полосы: насколько ряды уходят от вала внутрь карты, м.
@export_range(4.0, 120.0, 2.0) var world_edge_forest_depth: float = 26.0
## Размер дерева (доля исходного ассета), диапазон.
@export var world_edge_forest_size: Vector2 = Vector2(0.9, 1.8)
## Разброс яркости деревьев полосы (0.55 — тёмное, 1.0 — исходное).
@export var world_edge_forest_shade: Vector2 = Vector2(0.55, 0.95)
## Потолок числа деревьев в полосе.
@export_range(200, 40000, 200) var world_edge_forest_max: int = 6000
## Дальность прорисовки полосы, м.
@export_range(100.0, 900.0, 20.0) var world_edge_forest_range: float = 420.0
## Пишут ли деревья полосы тень. Дальний лес тень не пишет — дешевле.
@export var world_edge_forest_shadows: bool = true

@export_group("Трава на холмах")
## Сплошной ковёр, а не полоса пропсов у дороги.
##
## Пропсы травы (`ground_cover_prop_ids`) растут только у полотна: дальше
## `max_offset` склоны остаются голыми «полями из полигонов». Ковёр
## закрывает всю карту, качается волной от ветра погоды и приминается под
## машиной (см. `scripts/track/grass_field.gd`).
@export var grass_field_enabled: bool = true
## Кустиков на квадратный метр: плотность абсолютная, поэтому поле одинаково
## густое и у дороги, и на холмах. Плотнее — красивее и дороже.
@export_range(0.01, 4.0, 0.01) var grass_field_density: float = 0.72
## Радиус полосы травы от дороги, м: за ним плотность падает до
## `grass_field_far_density`, но не в ноль — голых холмов не остаётся.
@export_range(40.0, 900.0, 5.0) var grass_field_band: float = 420.0
## Какая доля плотности остаётся на краю полосы.
@export_range(0.0, 1.0, 0.01) var grass_field_far_density: float = 0.38
## Во сколько раз дальние кустики крупнее ближних: на 120 м тот же силуэт
## не разобрать, а карточек в кадре меньше.
@export_range(1.0, 3.0, 0.05) var grass_field_clump_growth: float = 1.55
## Потолок числа кустиков в видимом круге: если не влезают, растёт шаг сетки.
@export_range(1000, 400000, 500) var grass_field_max_instances: int = 90000
## Сторона чанка MultiMesh, м. Чанк — единица достройки: мельче — ровнее
## кадр при переезде, но больше узлов.
@export_range(20.0, 96.0, 4.0) var grass_field_chunk_size: float = 36.0
## Потолок числа чанков в поле: страховка от «поле не успевает за машиной».
@export_range(8, 512, 8) var grass_field_max_chunks: int = 144
## Высота кустика, м (в сильном пятне трава по пояс, в слабом — по колено).
## Разброс увеличен, чтобы не было «копипасты халтурной»: соседние кустики
## отличаются по высоте на 40-50% и по гамме (см. patch_strength).
@export var grass_field_height: Vector2 = Vector2(0.38, 0.82)
## Ширина кустика, м: узкая карточка читается травой, широкая — кустом.
@export var grass_field_width: Vector2 = Vector2(0.30, 0.52)
## Насколько высота гуляет крупными пятнами (0 — ровный газон).
@export_range(0.0, 0.9, 0.05) var grass_field_patch_strength: float = 0.35
## Отступ травы от коридора дороги, м: полотно и обочина остаются чистыми.
@export_range(0.0, 20.0, 0.5) var grass_field_road_margin: float = 1.5
## Предельный уклон склона для травы, градусы: на скалах кустики не держатся.
@export_range(5.0, 85.0, 1.0) var grass_field_slope_limit: float = 34.0
## Цвет травы у корня. Палитра близка к земле трассы: поле должно читаться
## поверхностью, а не светлыми пятнами на тёмном склоне.
@export var grass_field_color: Color = Color(0.11, 0.16, 0.08, 1.0)
## Цвет верхушек: поле светлеет к кончикам, а не стоит одним пятном.
@export var grass_field_tip_color: Color = Color(0.26, 0.34, 0.15, 1.0)
## Цвет сухих пятен, которые разбавляют зелёный ковёр.
@export var grass_field_dry_color: Color = Color(0.30, 0.28, 0.16, 1.0)
## Насколько сильно сухие пятна отличаются от основного цвета (0 — нет).
@export_range(0.0, 1.0, 0.05) var grass_field_color_variation: float = 0.25
## Порог вырезания по альфе текстуры кустика.
@export_range(0.05, 0.95, 0.01) var grass_field_alpha_cutoff: float = 0.35
## Текстура кустика (силуэт травы с прозрачным фоном).
@export var grass_field_texture: Texture2D = preload("res://textures/environment/grass_1.png")
## Вторая текстура полянок (grass3) — 35% кустиков в поле из неё, чтобы
## использовались ОБА любимых ассета grass2/grass3 и не было однотонного ковра.
@export var grass_field_texture_alt: Texture2D = preload("res://textures/environment/grass_3.png")
## Кадр текстуры: (x0, y_верх, ширина, высота) в долях файла. В файле пучок
## нарисован широким «блином» с полями — берём сам пучок.
@export var grass_field_texture_rect: Rect2 = Rect2(0.02, 0.18, 0.96, 0.62)
## Свет сквозь лист: 0 — трава не светится, 0.3 — яркая кайма у верхушек.
@export_range(0.0, 0.6, 0.01) var grass_field_translucency: float = 0.12
## Множитель силы ветра из погоды: штиль и буря приходят сами.
@export_range(0.0, 3.0, 0.05) var grass_field_wind_strength: float = 1.0
## Насколько широкие полосы ветра по полю (меньше — шире волна).
@export_range(0.01, 1.0, 0.01) var grass_field_wave_scale: float = 0.09
## Дальность прорисовки травы, м; дальше кустики вырезаются альфой. Это же
## радиус круга, который едет за машиной.
@export_range(40.0, 400.0, 5.0) var grass_field_draw_distance: float = 165.0
## За сколько метров до предела кустик гаснет (0 — исчезает рывком).
@export_range(1.0, 200.0, 1.0) var grass_field_fade_distance: float = 55.0
## Полуширина приминаемой колеи, м.
@export_range(0.4, 8.0, 0.1) var grass_field_press_radius: float = 2.6
## Насколько глубоко колея прижимает траву (1 — почти до земли).
@export_range(0.0, 1.5, 0.05) var grass_field_press_depth: float = 0.62
## Скорость, с которой примятая трава распрямляется, доля в секунду.
@export_range(0.0, 1.0, 0.01) var grass_field_trail_recover: float = 0.09
## Привязка вершин травы к пиксельной сетке (PS1); 0 — без дрожания.
@export_range(0.0, 1.0, 0.05) var grass_field_vertex_snap: float = 0.18

@export_group("Время суток")
## Режимы времени суток для выбора в меню (УТРО / ДЕНЬ / ВЕЧЕР / НОЧЬ).
## «КАК НА ТРАССЕ» оставляет родную палитру .tres самой трассы.
##
## УТРО: низкое тёплое рассветное солнце и прохладная дымка.
@export_range(0.0, 4.0, 0.05) var morning_sun_energy: float = 1.08
@export var morning_sun_color: Color = Color(1.0, 0.78, 0.54, 1.0)
@export_range(-85.0, -2.0, 1.0) var morning_sun_pitch: float = -13.0
@export_range(-180.0, 180.0, 1.0) var morning_sun_yaw: float = 96.0
@export_range(0.0, 3.0, 0.01) var morning_ambient_energy: float = 0.72
@export var morning_ambient_color: Color = Color(0.50, 0.56, 0.68, 1.0)
@export var morning_sky_top: Color = Color(0.24, 0.42, 0.68, 1.0)
@export var morning_sky_horizon: Color = Color(0.95, 0.76, 0.58, 1.0)
@export_range(0.05, 1.0, 0.01) var morning_sky_curve: float = 0.28
@export var morning_fog_color: Color = Color(0.76, 0.72, 0.70, 1.0)
@export_range(0.0, 400.0, 2.0) var morning_fog_near: float = 46.0
@export_range(20.0, 900.0, 5.0) var morning_fog_far: float = 230.0
@export_range(0.0, 0.05, 0.0002) var morning_fog_density: float = 0.0042
@export var morning_volumetric_fog: bool = true
@export_range(0.0, 0.05, 0.0002) var morning_volumetric_fog_density: float = 0.0045
@export_range(0.2, 3.0, 0.05) var morning_exposure: float = 1.05
## ДЕНЬ: высокое солнце, чистое небо и дальний горизонт.
@export_range(0.2, 4.0, 0.05) var day_sun_energy: float = 1.4
@export var day_sun_color: Color = Color(1.0, 0.95, 0.82, 1.0)
@export_range(-85.0, -2.0, 1.0) var day_sun_pitch: float = -48.0
@export_range(-180.0, 180.0, 1.0) var day_sun_yaw: float = 42.0
@export_range(0.0, 3.0, 0.01) var day_ambient_energy: float = 0.85
@export var day_ambient_color: Color = Color(0.6, 0.63, 0.7, 1.0)
@export var day_sky_top: Color = Color(0.2, 0.38, 0.6, 1.0)
@export var day_sky_horizon: Color = Color(0.75, 0.8, 0.85, 1.0)
@export var day_fog_color: Color = Color(0.72, 0.79, 0.88, 1.0)
@export_range(0.0, 400.0, 2.0) var day_fog_near: float = 75.0
@export_range(20.0, 900.0, 5.0) var day_fog_far: float = 320.0
@export_range(0.0, 0.05, 0.0002) var day_fog_density: float = 0.0028
@export var day_volumetric_fog: bool = false
@export_range(0.0, 0.05, 0.0002) var day_volumetric_fog_density: float = 0.0015
@export_range(0.2, 3.0, 0.05) var day_exposure: float = 1.0
## ВЕЧЕР: светлые синие сумерки (прежний «ночной» режим — всё видно без фар, но небо темнеет).
@export_range(0.0, 4.0, 0.05) var evening_sun_energy: float = 0.48
@export var evening_sun_color: Color = Color(0.64, 0.74, 1.0, 1.0)
@export_range(-85.0, -2.0, 1.0) var evening_sun_pitch: float = -34.0
@export_range(-180.0, 180.0, 1.0) var evening_sun_yaw: float = 38.0
@export_range(0.0, 3.0, 0.01) var evening_ambient_energy: float = 0.85
@export var evening_ambient_color: Color = Color(0.48, 0.56, 0.72, 1.0)
@export var evening_sky_top: Color = Color(0.035, 0.045, 0.075, 1.0)
@export var evening_sky_horizon: Color = Color(0.13, 0.16, 0.19, 1.0)
@export var evening_fog_color: Color = Color(0.16, 0.18, 0.2, 1.0)
@export_range(0.0, 400.0, 2.0) var evening_fog_near: float = 55.0
@export_range(20.0, 900.0, 5.0) var evening_fog_far: float = 260.0
@export_range(0.0, 0.05, 0.0002) var evening_fog_density: float = 0.0022
@export var evening_volumetric_fog: bool = true
@export_range(0.0, 0.05, 0.0002) var evening_volumetric_fog_density: float = 0.0025
@export_range(0.0, 2.0, 0.05) var evening_star_intensity: float = 0.45
@export_range(0.2, 3.0, 0.05) var evening_exposure: float = 1.15
## НОЧЬ: глубокая ночь с фарами и объёмной дымкой, как на трассе Англии.
@export_range(0.0, 4.0, 0.02) var night_sun_energy: float = 0.16
@export var night_sun_color: Color = Color(0.42, 0.50, 0.68, 1.0)
@export_range(-85.0, -2.0, 1.0) var night_sun_pitch: float = -58.0
@export_range(-180.0, 180.0, 1.0) var night_sun_yaw: float = 130.0
@export_range(0.0, 3.0, 0.01) var night_ambient_energy: float = 0.10
@export var night_ambient_color: Color = Color(0.10, 0.13, 0.18, 1.0)
@export var night_sky_top: Color = Color(0.006, 0.008, 0.014, 1.0)
@export var night_sky_horizon: Color = Color(0.02, 0.026, 0.032, 1.0)
@export var night_fog_color: Color = Color(0.035, 0.042, 0.05, 1.0)
@export_range(0.0, 400.0, 2.0) var night_fog_near: float = 24.0
@export_range(20.0, 900.0, 5.0) var night_fog_far: float = 130.0
@export_range(0.0, 0.05, 0.0002) var night_fog_density: float = 0.01
@export var night_volumetric_fog: bool = true
@export_range(0.0, 0.05, 0.0002) var night_volumetric_fog_density: float = 0.012
@export_range(0.0, 2.0, 0.05) var night_star_intensity: float = 0.18
@export_range(0.2, 3.0, 0.05) var night_exposure: float = 1.15
## Запасные поля масштабирования (для старых сцен/ресурсов).
@export_storage var night_sun_scale: float = 0.16
@export_storage var night_sun_tint: Color = Color(0.42, 0.50, 0.68, 1.0)
@export_storage var night_sun_tint_strength: float = 0.85
@export_storage var night_ambient_scale: float = 0.12

@export_group("Материалы полотна и земли")
## Шероховатость земли и масштаб зерна её текстуры.
@export_range(0.0, 1.0, 0.01) var ground_surface_roughness: float = 0.97
@export_range(0.1, 6.0, 0.1) var ground_grain_scale: float = 2.4
## Шероховатость полотна и сила мелкого рельефа гравия.
@export_range(0.0, 1.0, 0.01) var road_roughness: float = 0.92
@export_range(0.0, 1.0, 0.01) var road_loose_relief: float = 1.0
## Сила рельефа полотна на асфальте (обычно почти ноль).
@export_range(0.0, 1.0, 0.01) var road_loose_relief_asphalt: float = 0.08
## Контраст камешков и накатанных колей.
@export_range(0.0, 0.5, 0.01) var road_detail_strength: float = 0.16
@export_range(0.0, 0.4, 0.01) var road_track_strength: float = 0.12

@export_group("Пятна и лужи на полотне")
## Декали поверх полотна: лужи, грязь, рыхлый гравий, снежный накат, лёд и
## трещины. Каждый вид полотна получает свой набор (RallyRoadDecalProfile),
## текстуры собираются из шума — см. scripts/road_decals.gd.
@export var road_decals_enabled: bool = true
## Предел числа пятен на трассу. 200 — примерно пятно на 10–20 м; больше — дороже кадр.
@export_range(0, 2000, 8) var road_decals_max: int = 200
## Множитель к плотности пятен из профилей вида полотна.
@export_range(0.0, 4.0, 0.05) var road_decals_density_scale: float = 1.0
## Во сколько раз пятна крупнее/мельче задуманного профилем.
@export_range(0.2, 3.0, 0.05) var road_decals_size_scale: float = 1.0
## Общая непрозрачность пятен (1 — как в профиле).
@export_range(0.0, 1.0, 0.01) var road_decals_opacity: float = 0.85
## Размер текстуры пятна: 160 — чётко и дёшево, 256 — мыло на близких планах нет.
@export_range(32, 512, 16) var road_decals_texture_size: int = 160
## Дальность, с которой пятна начинают гаснуть, м (0 — не гасить никогда).
@export_range(0.0, 400.0, 5.0) var road_decals_fade_begin: float = 90.0
@export_range(0.0, 200.0, 5.0) var road_decals_fade_length: float = 40.0
## Отмечать скользкие полосы физики лужами и рыхлой грязью в тех же местах.
@export var road_decals_mark_grip_zones: bool = true
## Карты нормалей (рельеф пятна). Выключить, если нужен максимум FPS.
@export var road_decals_use_normal_maps: bool = true
## Карта ORM: глянец луж и льда. Выключить, если нужен максимум FPS.
@export var road_decals_use_orm: bool = true
## Наборы пятен по видам полотна (data/stage/road_decals/*.tres). Каждый вид
## правится в инспекторе: пятна, цвета, шум, размеры, веса. Пусто — файлы
## читаются автоматически; виды, которых нет, добираются заводскими.
@export var road_decal_profiles: Array[Resource] = []

@export_group("Свои параметры шейдеров (максимальная правка без кода)")
## Параметры, которые применяются поверх заводских значений земли.
## Добавьте RallyShaderParameter, впишите имя uniform — и всё.
@export var ground_shader_overrides: Array[RallyShaderParameter] = []
## То же для полотна дороги (gravel_road.gdshader).
@export var road_shader_overrides: Array[RallyShaderParameter] = []
## То же для экранного пост-эффекта (speed_fx.gdshader).
@export var screen_shader_overrides: Array[RallyShaderParameter] = []

@export_group("Свои материалы")
## Если задан, используется вместо сгенерированного материала земли
## (сцена тоже может задать свой через ground_material_override).
@export var ground_material: Material = null
## То же для полотна дороги.
@export var road_material: Material = null

@export_group("Материалы процедурной обстановки")
## Включить ли PS1 point-фильтрацию у текстур обстановки.
@export var scenery_ps1_filter: bool = true
## Дальность отсечения крупных и мелких объектов обстановки, м.
@export_range(0.0, 2000.0, 10.0) var scenery_range_large: float = 420.0
@export_range(0.0, 1000.0, 5.0) var scenery_range_small: float = 240.0
## Запас на затухание дальности (fade margin).
@export_range(0.0, 200.0, 1.0) var scenery_range_margin: float = 35.0
## Три уровня геометрии у деревьев/камней: переключение по экранному размеру.
## LOD не меняет исходные сцены пропсов и их коллизии.
@export var scenery_lod_enabled: bool = true
## Больше 1 — сохранять подробный меш дальше, меньше 1 — упрощать раньше.
@export_range(0.1, 4.0, 0.1) var scenery_lod_bias: float = 1.0
## Размер пространственной ячейки MultiMesh, м (меньше — точнее отсечение).
@export_range(16.0, 512.0, 8.0) var scenery_cell_size: float = 128.0
## Разброс яркости объектов в ячейке (0 — все одинаковые).
@export_range(0.0, 1.0, 0.01) var scenery_shade_spread: float = 0.22
@export_range(0.0, 1.0, 0.01) var scenery_shade_base: float = 0.78
## Дальше какого отступа от кромки полотна лес перестаёт писать тень, м.
## Теневой проход — самое дорогое место густой обстановки, а вдали за туманом
## тени всё равно не разобрать. 0 — тени у всей обстановки.
@export_range(0.0, 500.0, 5.0) var scenery_shadow_max_offset: float = 55.0

@export_group("Скорость сборки карты")
## Во сколько раз реже берутся строки полотна для его КОЛЛИЗИИ (видимая
## лента всегда строится по `road_step`). 2 — вдвое меньше треугольников
## в физике дороги: на 9-метровых волнах ошибка меньше сантиметра, а сборка
## карты заметно быстрее. 1 — полная точность.
@export_range(1, 8, 1) var road_collider_row_stride: int = 2
## Во сколько раз реже берутся ячейки рельефа для его КОЛЛИЗИИ (видимый
## рельеф всегда строится по `terrain_cell`). 2 — вчетверо меньше
## треугольников в физике земли. 1 — полная точность.
@export_range(1, 8, 1) var terrain_collider_stride: int = 2


## Применить пользовательские параметры шейдера к материалу.
func apply_shader_overrides(material: ShaderMaterial, parameters: Array[RallyShaderParameter]) -> void:
	RallyShaderParameter.apply_all(material, parameters)


## Действует ли ретро-оформление для этой трассы.
func is_retro(track: Resource) -> bool:
	if not ps1_enabled or track == null:
		return false
	return bool(track.get("ps1_style"))


## Сколько бит палитры подавать в экранный шейдер.
func color_bits_for(track: Resource) -> int:
	if retro_color_bits_override >= 0:
		return retro_color_bits_override
	if track == null:
		return 0
	return int(track.get("color_banding"))


## Есть ли дизер тумана у трассы.
func dither_for(track: Resource) -> bool:
	return track != null and bool(track.get("dither_fog"))
