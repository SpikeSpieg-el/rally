shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, specular_disabled;

#include "res://shaders/noise_common.gdshaderinc"
#include "res://shaders/ps1_common.gdshaderinc"

// Пламя выхлопа в духе PS1: шум идёт по «пикселям» UV — языки рвутся
// крупными кусками, температура рвётся на ступени (белое ядро → рыжее →
// тёмный край), готовый цвет постеризуется. Огонь читается и без текстур,
// и без экранного фильтра — самодостаточно «старый».
// UV: v = 1 у среза трубы, v = 0 на кончике (как у меша ExhaustFlameFx).
// shape: 0 — язык (два скрещённых прямоугольника), 1 — ядро-билборд.
// fade — instance uniform: каждое пламя гаснет независимо, общий материал
// на весь пул — один draw call на все языки.
// Цена: 2 коротких шума на пиксель, 0 выборок текстур.

uniform int shape : hint_range(0, 1) = 0;
instance uniform float fade : hint_range(0.0, 1.0) = 1.0;
uniform vec4 flame_color : source_color = vec4(1.0, 0.42, 0.08, 1.0);
uniform vec4 core_color : source_color = vec4(1.0, 0.92, 0.62, 1.0);
uniform float heat : hint_range(0.0, 3.0) = 1.4;
uniform float flicker : hint_range(0.0, 1.0) = 0.5;
uniform float noise_scale : hint_range(1.0, 12.0) = 5.0;
// Включайте только для ядра-билборда (shape = 1); языки идут вдоль трубы.
uniform bool billboard = false;
// Во сколько «пикселей» дробить UV: меньше — крупнее и рванее язык.
uniform float flame_cells : hint_range(4.0, 48.0) = 18.0;
// Ступени температуры: сколько цветовых колец у огня.
uniform float fire_levels : hint_range(2.0, 8.0) = 5.0;
uniform float color_levels : hint_range(2.0, 16.0) = 6.0;
// 0 — гладкая альфа; 3 — «пиксельные» кольца яркости по краю.
uniform float alpha_levels : hint_range(0.0, 8.0) = 3.0;

void vertex() {
	if (billboard) {
		MODELVIEW_MATRIX = VIEW_MATRIX * mat4(
			vec4(length(MODEL_MATRIX[0].xyz), 0.0, 0.0, 0.0),
			vec4(0.0, length(MODEL_MATRIX[1].xyz), 0.0, 0.0),
			vec4(0.0, 0.0, length(MODEL_MATRIX[2].xyz), 0.0),
			vec4(MODEL_MATRIX[3].xyz, 1.0)
		);
	}
	// Лёгкое хождение кончика: языки не стоят колом.
	float wob = sin(TIME * 31.0 + VERTEX.z * 4.0) * 0.03 * flicker;
	VERTEX.x += wob * (1.0 - UV.y);
}

void fragment() {
	vec2 px = floor(FRAGCOORD.xy);
	// Дробление UV: весь шум ниже читается по крупным «пикселям».
	vec2 quv = floor(clamp(UV, vec2(0.0), vec2(0.9999)) * flame_cells + 0.5) / flame_cells;

	// В Godot нельзя делать return из fragment() — ветвимся целиком.
	if (shape == 1) {
		// Ядро у среза трубы: мягкое светящееся пятно, тоже из квадов.
		vec2 p = quv * 2.0 - 1.0;
		float blob = exp(-dot(p, p) * 3.2);
		vec3 col = core_color.rgb * heat * fade * blob * 1.25;
		float a = clamp(blob * fade, 0.0, 1.0);
		if (alpha_levels >= 1.0) {
			a = floor(a * alpha_levels + 0.5) / alpha_levels;
		}
		ALBEDO = ps1_posterize(col, color_levels, 0.0, px);
		ALPHA = a;
	} else {
		// Язык пламени: срез широкий, кончик узкий и рваный от турбулентности.
		float along = quv.y;
		float t = 1.0 - along;
		float n = value_noise(vec2(quv.x * noise_scale, along * 3.5 + TIME * 7.5));
		float n2 = value_noise(vec2(quv.x * noise_scale * 2.1 + 7.0, along * 5.0 + TIME * 11.0));

		float width = mix(0.06, 0.5, pow(max(along, 0.0), 0.7));
		float x = abs(quv.x - 0.5) + (n - 0.5) * 0.22 * t;
		// 1.0 - smoothstep, а не обратный: edge0 > edge1 в GLSL не определён.
		float body = (1.0 - smoothstep(width * 0.25, width, x)) * smoothstep(0.0, 0.25, along);

		// Температура рвётся на ступени — кольца цвета, как у спрайтов огня.
		float temp = body * (0.35 + 0.65 * along) * (0.75 + 0.25 * n2);
		temp = floor(clamp(temp, 0.0, 1.0) * fire_levels + 0.5) / fire_levels;
		float flick = 1.0 - flicker * 0.35 * (0.5 + 0.5 * sin(TIME * 43.0 + quv.x * 9.0));

		vec3 color = mix(flame_color.rgb, core_color.rgb, smoothstep(0.45, 0.95, temp));
		float a = clamp(body * (0.55 + 0.45 * along) * fade * flick, 0.0, 1.0);
		if (alpha_levels >= 1.0) {
			a = floor(a * alpha_levels + 0.5) / alpha_levels;
		}
		// Дизер не ставим — его делает экранный ретро-фильтр (см. README).
		ALBEDO = ps1_posterize(color * heat * flick * fade, color_levels, 0.0, px);
		ALPHA = a;
	}
}
