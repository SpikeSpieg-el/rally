# Шейдеры: PS1-стиль для ралли

Десять шейдеров в духе консолей 90-х: угловатые силуэты, постеризованный
цвет, виртуальный пиксельный экран (~270 строк) и упорядочный дизер — ровно
то, как картинка выглядит в самой игре. Все эффекты сделаны по принципам
проекта: дешёвая математика вместо тяжёлых выборок, ранние выходы на нуле,
русские комментарии, uniform'ы с понятными именами.

**Демо-сцена:** откройте `scenes/effects/shader_showcase.tscn` и нажмите Play.
Все десять эффектов работают вживую; ЛКМ/ПРОБЕЛ — вспышка удара. Витрина
кладёт под общий ретро-фильтр `speed_fx` — то есть показывает эффекты так же,
как их видит игрок в заезде.

**Общие инклюды** (лежат рядом с шейдерами):

- `ps1_common.gdshaderinc` — дизер Bayer 4×4 (та же матрица, что у
  `speed_fx`), постеризация цвета, виртуальная пиксельная сетка экрана.
- `noise_common.gdshaderinc` — хеши и значение-шум без единой выборки.
- `ps1_vertex.gdshaderinc` — привязка вершин к пиксельной сетке (вершинный
  snap, как на PS1).

## Почему FPS не падает

- Ни одного SSAO, блюра, screen-space отражений и «простыней» сэмплов.
- Экранные шейдеры читают экран максимум 1 раз (`rain_drops`); остальные
  рисуют поверх картинки вообще без выборок (`mud_splat`, `speed_streaks`,
  `hit_flash` — 0 сэмплов).
- При `flash = 0`, `speed = 0`, `intensity = 0`, `coverage = 0` срабатывает
  ранний выход — кадр стоит копейки даже с включённым слоем.
- Мировые эффекты — вершинная математика и пара шумов; глубину не читает
  ни один шейдер пака (мягких частиц здесь намеренно нет — PS1 их не знал).
- Пламя живёт на одном материале для всего пула: `fade` — instance uniform,
  гасит каждое пламя независимо без лишних материалов.

## Экранные слои: порядок и подключение

В игре уже есть ретро-фильтр `speed_fx` на `HUD/SpeedShaderRect`
(`RallyScreenLook`) и капли `rain_drops` на `HUD/RainRect` — их создаёт
`rally_stage._setup_rain_lens()` при сборке HUD. Новые слои ставятся
рядом, ColorRect'ами с `mouse_filter = MOUSE_FILTER_IGNORE`. Порядок
важен: фильтр обязан быть **выше** того, что он пикселизует:

```
CanvasLayer (HUD)
 ├─ RainRect     rain_drops     — капли на линзе: преломляют мир (низ)
 ├─ MudRect      mud_splat      — грязь на лобовом, её смахивает wipe
 ├─ SpeedShaderRect speed_fx     — ретро-фильтр: 270 строк, RGB555, дизер
 ├─ StreaksRect  speed_streaks  — штрихи поверх фильтра (уже по сетке)
 └─ FlashRect    hit_flash      — вспышка удара поверх всего
```

```gdscript
# Создание слоя — один раз, дальше только uniform'ы:
var mat := ShaderMaterial.new()
mat.shader = load("res://shaders/hit_flash.gdshader")
var rect := ColorRect.new()
rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
rect.material = mat
hud.add_child(rect)

# Фидбек удара (например, из CarImpactFx.impact()):
mat.set_shader_parameter("flash", 1.0)
# ...и каждый кадр гасить:
mat.set_shader_parameter("flash", maxf(flash - delta * 2.2, 0.0))
```

Один общий принцип стиля: **дизер делает экранный фильтр**. Поэтому
мировые шейдеры постеризуют цвет со `dither_amount = 0` (грубая лесенка
без точек), а слои, лежащие под `speed_fx`, считают свой Bayer по той же
виртуальной сетке — два дизера не накладываются и не дают муар.

## Шейдеры по порядку

### 1. `sky_day_sunset.gdshader` — небо дня и заката

`shader_type sky`. Направление взгляда сначала привязывается к угловой
сетке `sky_resolution` (на PS1 небо было из крупных сегментов), потом цвет
постеризуется в `color_levels` ступеней. Солнце синхронизируется со светом
сцены (`LIGHT0_DIRECTION`).

Облака — не узор на сфере, а **три слоя на горизонтальных плоскостях**
(`cloud_plane_point()`): нижний слой, верхняя пелена и перистые. Луч взгляда
пересекает плоскость на реальной высоте, поэтому у горизонта облака
сгущаются и сплющиваются перспективой, а ветер (`cloud_wind_angle` ×
`cloud_wind_speed`) уводит их вместе с миром, а не с камерой. Второй сэмпл в
сторону солнца даёт самозатенение: верх облака светлый, низ плотный. Форма
переключается между слоистой пеленой и кучевыми (`cloud_type`), край —
`cloud_sharpness`.

Горизонт отдельная история: широкая дымка `haze_color` (этап ставит сюда
цвет тумана своей погоды) съедает резкую линию «небо/земля», а ниже
горизонта фон плавно уходит в тон тумана, а не в плоскую стену
`ground_color`. Именно это вместе с поляной за краем рельефа убирает
обрубленный горизонт на небольших картах.

Ключевые uniform'ы: `sky_resolution` (16–192, меньше — крупнее сегменты),
`color_levels`, `dither_strength` (в игре держите 0 — дизер у фильтра),
`sunset_amount`, `sun_size`, `cloud_amount`, `cloud_type`, `cloud_sharpness`,
`cloud_cell_size`, `cloud_base_height`, `cloud_wind_angle`,
`cloud_wind_speed`, `cloud_high_amount`, `cloud_high_height`,
`cloud_high_speed`, `cirrus_amount`, `haze_amount`, `haze_height`,
`cloud_quality` (0.4 — дешевле на одну октаву, для web/mobile).

### 2. `foliage_wind.gdshader` — ветер и «свет навылет»

Трава, листва, флаги. Вершинный snap к пиксельной сетке (`vertex_snap`,
`resolution_y`), жёсткая альфа-сциссия (`alpha_cutoff`) — край травы
настоящий, а не «мыльный». Подсветка насквозь (`translucency`) рвётся на
`backlight_levels` ступеней — фирменная PS1-подсветка листвы. Альбедо
постеризуется, дизер отдан фильтру.

Ключевые uniform'ы: `wind_strength`, `wind_speed`, `wind_direction`,
`gust_amount`, `alpha_cutoff`, `translucency`, `sun_direction`,
`vertex_snap`, `resolution_y`, `color_levels`.

### 3. `car_paint_rally.gdshader` — раллийная краска

Свет считается **на вершине** (Gouraud, как на консолях 90-х), готовый
цвет постеризуется — блики и тени ложатся жёсткими банда. Ступенчатый
френель-кант отделяет силуэт, флейки — пиксельные искры по мировым
ячейкам: едущая машина мерцает. `render_mode unshaded`: направление
солнца задаётся uniform'ом `sun_direction` (подставьте `SUN_DIR` этапа) —
материал не зависит от ламп сцены, зато банда всегда чистые.

Ключевые uniform'ы: `albedo_texture` (для ливререй — белую), `paint_tint`,
`sun_direction`, `sun_color`, `ambient_color`, `rim_color`,
`rim_strength`, `flake_strength`, `flake_scale`, `color_levels`.

### 4. `gravel_spray.gdshader` — гравийная россыпь и пыль

Пыль из-под колёс: клубы с рваным ступенчатым силуэтом (шум края считается
по «пикселям» UV) и постеризованным цветом. Глубину не читает вообще —
землю клуб режет честно, по-старому, и потому не «проваливается» в
геометрию. Сюда же подходит любой дым: `alpha_levels = 0` отдаёт гладкую
альфу, которую додизерит фильтр.

Для частиц: QuadMesh с этим материалом, billboard включён на шейдере;
`color_ramp` частиц гасит клуб по жизни.

Ключевые uniform'ы: `albedo_texture`, `billboard`, `alpha_gain`,
`edge_cells` (меньше — крупнее и рванее край), `erosion`, `color_levels`,
`alpha_levels`, `sun_tint`/`shade_tint`.

### 5. `exhaust_flame.gdshader` — пламя выхлопа

UV дробится на `flame_cells` «пикселей» — языки рвутся крупными кусками.
Температура рвётся на `fire_levels` ступеней (белое ядро → рыжее → тёмный
край), готовый цвет постеризуется: огонь читается и без текстур, и без
экранного фильтра. Контракт UV сохранён: `v = 1` у среза трубы, `v = 0`
на кончике — как у меша `ExhaustFlameFx`. `shape = 0` — язык
(два скрещённых прямоугольника), `shape = 1` + `billboard = true` — ядро.
`fade` — instance uniform: один материал на весь пул пламени.

Ключевые uniform'ы: `shape`, `fade` (instance), `heat`, `flicker`,
`noise_scale`, `flame_cells`, `fire_levels`, `color_levels`,
`alpha_levels`, `billboard`.

### 6. `impact_ring.gdshader` — гранёное кольцо удара

Круга на PS1 не было — только многоугольники. Кольцо рисуется контуром
вписанного N-угольника (`segments`), `spikes` чередует длины сторон:
гранёная звезда вместо гладкого бублика. Цвет постеризуется, альфа
ступенями. Анимация — один uniform `progress` от 0 (вспышка) до 1
(растворилось); из кода — твин `set_shader_parameter("progress", 1.0)`
за ~0.35 с. Дизер не ставим — его делает фильтр.

Ключевые uniform'ы: `progress`, `intensity`, `ring_color`, `core_color`,
`ring_width`, `segments`, `spikes`, `aspect` (сплющивание для ударов о
землю), `billboard`, `color_levels`, `alpha_levels`.

### 7. `rain_drops.gdshader` — дождь на линзе

Капли растут, скатываются вниз со шлейфом и преломляют картинку. Смещение
преломления округляется до пикселей виртуальной сетки — картинка под
каплей **прыгает кирпичами**, как на PS1, без единого плавного градиента.
Единственный слой пака с выборкой экрана (1 на пиксель); при
`intensity = 0` — ранний выход. Чтобы кадр не стоил вообще, прячьте узел:
`rect.visible = intensity > 0.0`.

Ключевые uniform'ы: `intensity` (0–1), `drop_scale` (меньше — крупнее
капли), `fall_speed`, `speed` (0–1 — на ходу поток сносит вбок и
ускоряется), `refraction`, `color_levels`, `resolution_y`. В игре слой
создаёт `rally_stage._setup_rain_lens()` под `speed_fx`; `intensity`
из погоды, `speed` — из узла Speed, пушит `_update_rain_lens()`.

### 8. `mud_splat.gdshader` — грязь на лобовом

Брызги из-под колёс налипают пятнами: каждое пятно рождается, когда
`coverage` перебивает его порог — грязь копится постепенно. Край пятна
дизерный (Bayer по сетке), земля постеризована в 3–4 тона. `wipe` — ход
стеклоочистителя дугой от `wipe_origin`: всё, что попало под метель,
исчезает. Ноль выборок экрана: рисуется поверх картинки. При
`coverage = 0` и `wipe = 0` — ранний выход.

Ключевые uniform'ы: `coverage` (0–1), `wipe` (0–1), `wipe_origin`,
`splat_scale`, `mud_color`, `mud_light`, `color_levels`, `resolution_y`.

### 9. `speed_streaks.gdshader` — штрихи скорости

Весь кадр привязан к виртуальной сетке: штрихи — это кирпичи, набегающие
на края ступенчато, а не мягкие лучи. Полосы нарезаны по радиальным
секторам, яркость ступенями (`alpha_levels`), цвет постеризован. Стоит
**поверх** `speed_fx` (уже по той же сетке). При `speed = 0` — ранний
выход.

Ключевые uniform'ы: `speed` (0–1), `streak_color`, `edge_color`,
`density`, `length_scale`, `edge_start`, `intensity`, `flicker`,
`color_levels`, `alpha_levels`, `resolution_y`.

### 10. `hit_flash.gdshader` — вспышка удара

Виньетка нарезана ступенями (`vignette_levels` кольца яркости, стык —
дизер), трещины — жёсткие ступеньки по секторам, без градиентов. Весь
кадр по сетке — вспышка «пиксельная», как экран старой консоли. При
`flash = 0` — ранний выход.

Ключевые uniform'ы: `flash` (0–1), `flash_color`, `core_color`,
`vignette_start`, `crack_amount`, `intensity`, `color_levels`,
`vignette_levels`, `alpha_levels`, `resolution_y`.

## Где включить в существующих системах

- **Удары** (`scripts/effects/car_impact_fx.gd`, сигнал `impacted`) —
  `impact_ring` в точке контакта + `hit_flash` на экране.
- **Выхлоп** (`scripts/effects/exhaust_flame_fx.gd`) — `exhaust_flame`
  вместо материалов на fire.png: `shape = 0` для языков, `shape = 1`
  + `billboard = true` для ядра; `fade` вместо прозрачности инстанса.
- **Пыль** (`scripts/effects/rally_dust_fx.gd`) — `gravel_spray` на квадах
  частиц вместо спрайтов: рваный край и постеризация приходят из шейдера,
  `color_ramp` уже гасит альфу.
- **Лобовое и грязь** (`scripts/effects/windshield_wipers.gd`) —
  `mud_splat` на экране: `coverage` растёт от пыли этапа, стеклоочиститель
  гоняет `wipe` (0 → 1 за проход), после прохода `coverage` сбрасывается.
- **Осадки** (`scripts/effects/rally_precipitation_effect.gd`) —
  `rain_streak` на мировых каплях: струя наклоняется и вытягивается по
  относительной скорости машины (`rally_stage._update_rain_streak`);
  `rain_drops` на линзе: линза мокрая, когда идёт дождь, а на ходу
  поток сносит вбок (`_update_rain_lens` пушит `intensity` и `speed`).
- **Окружение этапа** — `sky_day_sunset` уже стоит дневным небом основной
  игры (`rally_stage._configure_world()`): материал `day_sky_material` в
  `RallyStageSettings` целиком правится в инспекторе, а погода накидывает
  в дубликат цвета трассы, землю и облачность (`RallyWeatherConfig.cloudiness`).
  Там же `foliage_wind` на траве/флагах и `gravel_spray` для пыли на раскатах.
- **Гараж и меню** — `car_paint_rally` на болидах в шоуруме
  (`sun_direction` — свет шоурума).
- **Скорость** — `speed_streaks` рядом с уже имеющимся `speed_fx`
  (один `speed_intensity` гонит оба).

## Проверка и отладка

- Шейдеры подключаются к любому `ShaderMaterial` (spatial/sky) или к
  материалу `ColorRect` (canvas_item) — инспектор показывает все uniform'ы
  с ползунками.
- Демо-сцена `scenes/effects/shader_showcase.gd` собирает всё программно —
  её код готовый рецепт подключения каждого эффекта.
- `python3 tools/check_project.py` сверяет uniform'ы витрины с шейдерами:
  опечатка в `_shader_material(...)` или `set_shader_parameter(...)` всплывает
  как ошибка (Godot молча игнорирует такие имена). Тот же чек гоняют
  `python3 -m unittest tests.test_check_project`.
- Если эффект «не видно»: проверьте порядок экранных слоёв (фильтр
  `speed_fx` должен быть **выше** дождя/грязи и **ниже** штрихов/вспышки)
  и то, что `blend_add` слои стоят после ретро-фильтра.
