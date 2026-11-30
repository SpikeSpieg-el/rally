## Пульт игрового меню в шлеме: положение панели, указатель контроллеров,
## привязка кнопок и стика, тексты экранов. Меню читает RallyGame и ничего
## своего не хранит — здесь только то, как меню выглядит и как им управляют.
##
## Числа и имена кнопок OpenXR вынесены сюда (docs/AGENTS_DATA_DRIVEN_RU.md):
## правка в инспекторе или в файле data/vr/default_vr_menu.tres видна в игре
## после перезапуска VR. Имена действий — стандартные действия Godot OpenXR
## (primary_click = A/X, secondary_click = B/Y, menu_button, trigger, primary).
@tool
class_name RallyVRMenuSettings
extends Resource

## Путь к ресурсу по умолчанию: его грузит панель, когда поле в сцене пусто.
const DEFAULT_PATH := "res://data/vr/default_vr_menu.tres"

@export_group("Панель в шлеме")
## Расстояние от глаз до панели меню, м. Панель едет вместе с головой.
@export_range(0.4, 3.0, 0.05, "suffix:m") var panel_distance_m: float = 1.1
## Смещение панели по вертикали от линии взгляда, м (минус — ниже).
@export_range(-1.0, 1.0, 0.01, "suffix:m") var panel_height_m: float = -0.05
## Ширина панели, м. Высота считается по пропорциям экрана меню.
@export_range(0.3, 3.0, 0.05, "suffix:m") var panel_width_m: float = 1.2
## Разрешение экрана меню, px: больше — чётче текст в шлеме, тяжелее кадр.
@export var panel_viewport_size: Vector2i = Vector2i(1280, 720)

@export_group("Указатель контроллера")
## Длина луча-указателя, м. Если луч ни во что не попал — рисуется на всю длину.
@export_range(0.5, 10.0, 0.1, "suffix:m") var pointer_length_m: float = 3.0
## Порог курка (0..1), с которого нажатие считается кликом по панели.
@export_range(0.0, 1.0, 0.05) var trigger_click_threshold: float = 0.6

@export_group("Стик и кнопки")
## Ось, по которой меню двигает фокус: левый или правый стик (primary).
@export var nav_stick_input: StringName = &"primary"
## Подтверждение фокуса (ui_accept): A на правом или X на левом контроллере.
@export var accept_input: StringName = &"primary_click"
## Назад (ui_cancel): B / Y.
@export var back_input: StringName = &"secondary_click"
## Открыть и закрыть меню в заезде: кнопка меню на любом контроллере.
@export var menu_input: StringName = &"menu_button"
## Курок — клик по панели лучом (аналоговая ось 0..1).
@export var trigger_input: StringName = &"trigger"
## Отклонение стика, с которого он считается нажатием направления, 0..1.
@export_range(0.0, 1.0, 0.01) var stick_threshold: float = 0.6
## Пауза перед повтором направления, с: первый шаг срабатывает сразу.
@export_range(0.05, 2.0, 0.01, "suffix:s") var stick_repeat_delay: float = 0.45
## Интервал повтора направления, с, пока стик удерживается.
@export_range(0.03, 1.0, 0.01, "suffix:s") var stick_repeat_interval: float = 0.18

@export_group("Тексты")
## Подсказка внизу главного экрана в лобби.
@export var hint_lobby: String = "Стик — выбор  •  луч контроллера — наведение  •  A / X — подтвердить  •  B / Y — назад"
## Подсказка главного экрана в заезде.
@export var hint_race: String = "Меню в шлеме  •  стик и луч  •  A / X — подтвердить  •  кнопка меню — продолжить"
## Строка машины на экране гаража: %s — название.
@export var value_format_vehicle: String = "Машина: %s"
## Строка пресета: %s — название конфигурации.
@export var value_format_setup: String = "Пресет: %s"
## Строка трассы: %s — название спецучастка.
@export var value_format_track: String = "Трасса: %s"
## Строка погоды: %s — название погоды.
@export var value_format_weather: String = "Погода: %s"
## Строка времени суток: %s — подпись из RallyMenuLayout.
@export var value_format_time: String = "Время: %s"
## Строка коробки передач: %s — подпись из RallyMenuLayout.
@export var value_format_transmission: String = "Коробка: %s"
## Сводка на экране старта: трасса, машина, пресет, погода, время, коробка (6 × %s).
@export var summary_format: String = "Трасса: %s\nМашина: %s\nПресет: %s\nПогода: %s\nВремя: %s  •  Коробка: %s"
## Что показывать вместо названия, если выбора нет.
@export var unknown_name: String = "—"

@export_group("Данные")
## Файл подписей и названий режимов (времени суток, коробки передач).
@export_file("*.tres") var menu_layout_path: String = "res://data/ui/default_menu_layout.tres"

var _layout_cache: Resource = null


## Подписи меню: RallyMenuLayout — общий с desktop-меню набор названий режимов.
## Загружается один раз; без файла меню покажет unknown_name.
func layout() -> Resource:
	if _layout_cache == null and not menu_layout_path.is_empty() and ResourceLoader.exists(menu_layout_path):
		_layout_cache = load(menu_layout_path) as Resource
	return _layout_cache
