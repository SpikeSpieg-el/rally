shader_type canvas_item;

#include "res://shaders/noise_common.gdshaderinc"
#include "res://shaders/ps1_common.gdshaderinc"

// Грязь на лобовом/линзе: брызги из-под колёс налипают пятнами, которые
// потом смахивает стеклоочиститель (wipe). Пятна — жёсткие, с дизерным
// краем и постеризованной землёй: читается как налитая грязь, а не как
// мягкая маска. Ставится ПОД ретро-фильтр speed_fx (см. shaders/README_RU.md).
// Цена: 0 выборок экрана (рисуется поверх картинки); при coverage = 0 и
// wipe = 0 — ранний выход, кадр пропускается.
//
// Управление: coverage 0..1 — сколько грязи на стекле (капает от пыли),
// wipe 0..1 — ход стеклоочистителя (0 — в начале, 1 — стекло чисто).

uniform float coverage : hint_range(0.0, 1.0) = 0.0;
uniform float wipe : hint_range(0.0, 1.0) = 0.0;
// Точка, из которой стеклоочиститель метёт дугой (обычно низ кадра).
uniform vec2 wipe_origin = vec2(0.5, -0.15);
// Во сколько клеток по высоте дробятся пятна: меньше — крупнее брызги.
uniform float splat_scale : hint_range(4.0, 40.0) = 10.0;
uniform vec4 mud_color : source_color = vec4(0.23, 0.16, 0.09, 1.0);
uniform vec4 mud_light : source_color = vec4(0.42, 0.32, 0.18, 1.0);
uniform float color_levels : hint_range(2.0, 16.0) = 4.0;
uniform float resolution_y : hint_range(60.0, 720.0) = 270.0;

void fragment() {
	// В Godot нельзя делать return из fragment() — ветвимся целиком.
	if (coverage <= 0.001 && wipe <= 0.001) {
		COLOR = vec4(0.0);
	} else {
		vec2 grid = ps1_screen_grid(SCREEN_PIXEL_SIZE, resolution_y);
		vec2 uv = ps1_snap_uv(SCREEN_UV, grid);
		float aspect = grid.x / max(grid.y, 1.0);

		// Пятно в клетке: центр и размер — из хеша, край рвёт шум.
		vec2 cells = vec2(max(1.0, floor(splat_scale * aspect + 0.5)), splat_scale);
		vec2 cellf = uv * cells;
		vec2 id = floor(cellf);
		vec2 local = fract(cellf) - 0.5;
		float h = hash_2d(id);
		float h2 = hash_2d(id + 41.0);

		// Каждое пятно появляется, когда coverage перебивает его порог —
		// грязь копится постепенно, а не вспыхивает разом.
		vec2 center = (vec2(h, hash_2d(id + 7.0)) - 0.5) * 0.55;
		// born = 0 → r = 0: ведём через max, чтобы smoothstep не получил
		// равные края (это NaN в GLSL).
		float born_f = step(h2, coverage);
		float r = max((0.12 + 0.30 * h) * born_f, 0.001);
		vec2 to_splat = local - center;
		float dist = length(to_splat);
		// Край пятна: шум по «пикселям» клетки — ступенчатый силуэт.
		float n = value_noise(floor(cellf * 3.0) / 3.0 + h * 13.0);
		float blob = (1.0 - smoothstep(r * 0.45, r, dist + (n - 0.5) * 0.34)) * born_f;

		// Стеклоочиститель: дуга от wipe_origin захватывает кадр слева
		// направо — всё, что попало под метель, исчезает. sweep идёт от
		// -π (ничего не смахнуто) до +π (стекло чисто).
		float cleaned = 0.0;
		if (wipe > 0.001) {
			vec2 rel = uv - wipe_origin;
			float ang = atan(rel.x, rel.y);
			float sweep = mix(-3.3, 3.3, wipe);
			cleaned = step(ang, sweep);
		}

		float mud = blob * (1.0 - cleaned);
		// Дизерный край: ступенька по Bayer — грязь «нашлёпана» точками.
		float bayer = ps1_bayer4(floor(uv * grid));
		mud = step(bayer * 0.85, mud);

		if (mud <= 0.001) {
			COLOR = vec4(0.0);
		} else {
			// Тон: середина пятна светлее, кромка темнее — ступенями.
			float shade = smoothstep(r * 0.2, r * 0.9, dist);
			vec3 color = mix(mud_light.rgb, mud_color.rgb, shade);
			color = ps1_posterize(color, color_levels, 1.0, floor(uv * grid));
			COLOR = vec4(color, mud * 0.96);
		}
	}
}
