shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, specular_disabled;

#include "res://shaders/noise_common.gdshaderinc"

// Процедурное пламя выхлопа: язык огня из ползущего шума + горячее ядро.
// «Антилаг», выстрелы на переключении и отсечке — пламя живёт без текстур.
// UV: v = 1 у среза трубы, v = 0 на кончике (как у меша ExhaustFlameFx).
// shape: 0 — язык (два скрещённых прямоугольника), 1 — ядро-билборд.
// fade — инстансная (instance uniform): каждое пламя гаснет независимо,
// общий материал на весь пул — один draw call на все языки.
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
	// В Godot нельзя делать return из fragment() — ветвимся целиком.
	if (shape == 1) {
		// Ядро у среза трубы: мягкое светящееся пятно.
		vec2 p = UV * 2.0 - 1.0;
		float blob = exp(-dot(p, p) * 3.2);
		ALBEDO = core_color.rgb * heat * fade * blob * 1.25;
		ALPHA = clamp(blob * fade, 0.0, 1.0);
	} else {
		// Язык пламени: срез широкий, кончик узкий и рваный от турбулентности.
		float along = UV.y;
		float t = 1.0 - along;
		float n = value_noise(vec2(UV.x * noise_scale, along * 3.5 + TIME * 7.5));
		float n2 = value_noise(vec2(UV.x * noise_scale * 2.1 + 7.0, along * 5.0 + TIME * 11.0));

		float width = mix(0.06, 0.5, pow(max(along, 0.0), 0.7));
		float x = abs(UV.x - 0.5) + (n - 0.5) * 0.22 * t;
		float body = smoothstep(width, width * 0.25, x) * smoothstep(0.0, 0.25, along);

		// Температура: у основания белое ядро, к кончику — рыжее пламя.
		float temp = body * (0.35 + 0.65 * along) * (0.75 + 0.25 * n2);
		float flick = 1.0 - flicker * 0.35 * (0.5 + 0.5 * sin(TIME * 43.0 + UV.x * 9.0));

		vec3 color = mix(flame_color.rgb, core_color.rgb, smoothstep(0.45, 0.95, temp));
		ALBEDO = color * heat * flick * fade;
		ALPHA = clamp(body * (0.55 + 0.45 * along) * fade * flick, 0.0, 1.0);
	}
}
