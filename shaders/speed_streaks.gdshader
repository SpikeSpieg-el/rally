shader_type canvas_item;

#include "res://shaders/noise_common.gdshaderinc"
#include "res://shaders/ps1_common.gdshaderinc"

// Штрихи скорости в духе PS1: весь кадр привязан к виртуальной сетке
// (~270 строк), поэтому штрихи — это кирпичи, которые ступенчато набегают
// на края кадра, а не мягкие лучи. Ставится ПОД ретро-фильтр speed_fx
// (см. shaders/README_RU.md) — вместе они дают тот самый «старый» эффект
// разгона.
// Цена: 0 выборок текстур, только геометрия и арифметика по сетке;
// при speed <= 0 кадр пропускается.
//
// Публичные параметры: speed — 0..1 (0 выключено, 1 — полный разгон),
// rect.material.set_shader_parameter("speed", ...).

uniform float speed : hint_range(0.0, 1.0) = 0.0;
uniform vec4 streak_color : source_color = vec4(1.0, 0.95, 0.82, 1.0);
uniform vec4 edge_color : source_color = vec4(0.35, 0.6, 1.0, 1.0);
// Во сколько радиальных секторов нарезан кадр: больше — тоньше штрихи.
uniform float density : hint_range(4.0, 90.0) = 30.0;
// Длина: 0 — штрихи только у краёв, 1 — наезжают почти до центра.
uniform float length_scale : hint_range(0.0, 1.0) = 0.8;
// Радиус начала штрихов: меньше — ближе к центру.
uniform float edge_start : hint_range(0.0, 1.0) = 0.3;
uniform float intensity : hint_range(0.0, 3.0) = 1.0;
uniform float flicker : hint_range(0.0, 1.0) = 0.6;
uniform float color_levels : hint_range(2.0, 16.0) = 6.0;
uniform float alpha_levels : hint_range(1.0, 8.0) = 3.0;
// Сетка виртуальных пикселей — та же, что у speed_fx (270 строк).
uniform float resolution_y : hint_range(60.0, 720.0) = 270.0;

void fragment() {
	float speed_f = clamp(speed, 0.0, 1.0);

	// В Godot нельзя делать return из fragment() — ветвимся целиком.
	if (speed_f <= 0.001 || intensity <= 0.001) {
		COLOR = vec4(0.0);
	} else {
		vec2 grid = ps1_screen_grid(SCREEN_PIXEL_SIZE, resolution_y);
		// Привязка к сетке: и координаты, и радиус берутся кирпичами.
		vec2 uv = ps1_snap_uv(SCREEN_UV, grid);

		vec2 from_center = uv - vec2(0.5);
		from_center.x *= grid.x / max(grid.y, 1.0);
		float radius = length(from_center);
		float angle = atan(from_center.y, from_center.x);
		float angle01 = angle / 6.2831853 + 0.5;

		// Секторы на кирпичах сетки: индекс сектора тоже ступеньками.
		float sector = floor(angle01 * density);
		float cell_rand = hash_1d(sector);

		// Чем выше скорость — тем дальше штрихи доезжают до центра.
		float reach = mix(0.4, 1.15, length_scale) * mix(0.3, 1.0, speed_f);
		float start = edge_start - speed_f * 0.18;
		float radial = step(start + reach * cell_rand * 0.55, radius);

		// Полосы штрихов: в секторе одна полоса по кирпичам сетки.
		float within = fract(angle01 * density);
		float half_w = 0.10 + 0.16 * cell_rand;
		float bar = step(abs(within - 0.5), half_w * 0.5) * radial;

		// Пульсация: штрихи моргают ступенями, время — по сетке.
		float pulse = 0.55 + 0.45 * sin(TIME * 7.0 + cell_rand * 31.0);
		pulse = floor((pulse * 0.5 + 0.5) * alpha_levels) / max(alpha_levels, 1.0);

		// Цвет: тёплые штрихи, холодный кант у самого края.
		vec3 color = mix(streak_color.rgb, edge_color.rgb, smoothstep(0.6, 1.1, radius));
		float alpha = bar * pulse * intensity * smoothstep(0.2, 0.6, speed_f);
		// Ступени альфы: полупрозрачность — лестница, а не градиент.
		alpha = floor(clamp(alpha, 0.0, 1.0) * alpha_levels + 0.5) / alpha_levels;

		// Дизер не ставим — его делает экранный ретро-фильтр (см. README).
		// В canvas_item вывод — только COLOR (ALBEDO/ALPHA здесь нет).
		vec3 out_color = ps1_posterize(color * intensity, color_levels, 0.0, floor(uv * grid));
		COLOR = vec4(out_color, clamp(alpha, 0.0, 1.0));
	}
}
