shader_type canvas_item;

#include "res://shaders/noise_common.gdshaderinc"
#include "res://shaders/ps1_common.gdshaderinc"

// Вспышка удара в духе PS1: виньетка нарезана ступенями (кольца яркости
// с дизером на стыках), трещины — жёсткие ступеньки по секторам, без
// градиентов. Весь кадр привязан к виртуальной сетке (~270 строк) —
// вспышка «пиксельная», как экран старой консоли.
// Цена: 0 выборок текстур; при flash = 0 кадр пропускается.
//
// Анимация: tween.set_shader_parameter("flash", ...) от 0 (тихо) до 1
// (удар), обычно 0.25 с.

uniform float flash : hint_range(0.0, 1.0) = 0.0;
uniform vec4 flash_color : source_color = vec4(1.0, 0.85, 0.5, 1.0);
uniform vec4 core_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);
// Откуда бежит яркое кольцо: 0.4 — только края, 0.0 — весь кадр.
uniform float vignette_start : hint_range(0.0, 1.0) = 0.45;
// Сколько трещин: 0 — чистая вспышка, 1 — сплошная паутина.
uniform float crack_amount : hint_range(0.0, 1.0) = 0.6;
uniform float intensity : hint_range(0.0, 3.0) = 1.4;
uniform float color_levels : hint_range(2.0, 16.0) = 5.0;
// Ступени яркости виньетки: 4 — четыре кольца, как у старых игр.
uniform float vignette_levels : hint_range(2.0, 8.0) = 4.0;
// Ступени альфы: край вспышки и трещины — пиксельная лестница.
uniform float alpha_levels : hint_range(1.0, 8.0) = 4.0;
// Сетка виртуальных пикселей — та же, что у speed_fx (270 строк).
uniform float resolution_y : hint_range(60.0, 720.0) = 270.0;

void fragment() {
	// В Godot нельзя делать return из fragment() — ветвимся целиком.
	if (flash <= 0.001) {
		COLOR = vec4(0.0);
	} else {
		vec2 grid = ps1_screen_grid(SCREEN_PIXEL_SIZE, resolution_y);
		vec2 uv = ps1_snap_uv(SCREEN_UV, grid);
		vec2 px = floor(uv * grid);

		vec2 from_center = uv - vec2(0.5);
		from_center.x *= grid.x / max(grid.y, 1.0);
		float radius = length(from_center);

		// Виньетка ступенями: яркость режется на кольца, стык — дизер.
		float f = flash * flash;
		float vig = smoothstep(vignette_start, 1.0, radius) * f;
		vig = floor(vig * vignette_levels + ps1_bayer4(px)) / vignette_levels;

		// Ядро вспышки по центру — быстрый всплеск.
		// 1.0 - smoothstep, а не обратный: edge0 > edge1 в GLSL не определён.
		float core = (1.0 - smoothstep(0.0, 0.5, radius)) * f * 1.4;

		// Трещины: секторы вокруг центра, ступеньки по краям — жёсткие
		// сколы, а не мягкие линии.
		float angle = atan(from_center.y, from_center.x);
		float sectors = 9.0;
		float jag = hash_1d(floor(angle / 6.2831853 * sectors + 100.0));
		float crack_line = abs(fract(angle / 6.2831853 * sectors) - 0.5);
		float crack = step(crack_line, 0.5 * 0.06 * (0.3 + jag));
		crack *= step(0.18, radius) * crack_amount * f;
		// Трещины тоже ступенями: пульс не сглаживает их.
		crack = floor(crack * alpha_levels + 0.5) / max(alpha_levels, 1.0);

		vec3 color = mix(flash_color.rgb, core_color.rgb, clamp(core, 0.0, 1.0));
		float alpha = clamp(vig * 0.7 + core * 0.9 + crack, 0.0, 1.0);
		// Ступени альфы: край вспышки — пиксельная лестница.
		alpha = floor(alpha * alpha_levels + 0.5) / max(alpha_levels, 1.0);

		// Дизер не ставим — его делает экранный ретро-фильтр (см. README).
		// В canvas_item вывод — только COLOR (ALBEDO/ALPHA здесь нет).
		vec3 out_color = ps1_posterize(color * intensity, color_levels, 0.0, px);
		COLOR = vec4(out_color, clamp(alpha * intensity * 0.7, 0.0, 1.0));
	}
}
