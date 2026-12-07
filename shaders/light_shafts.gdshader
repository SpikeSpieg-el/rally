shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, specular_disabled;

#include "res://shaders/noise_common.gdshaderinc"

// Столбы света: солнце сквозь листву, фары в тумане, прожекторы гаража.
// Несколько плоских квадов с этим материалом создают «воздух» и глубину
// за копейки: вместо объёмного рендера — одна плоскость и шум.
// UV: v = 0 у источника света, v = 1 у дальнего конца луча.
// Цена: 1 шум на пиксель, 0 выборок текстур.

uniform vec4 shaft_color : source_color = vec4(1.0, 0.92, 0.62, 1.0);
uniform float intensity : hint_range(0.0, 3.0) = 1.0;
uniform float noise_scale : hint_range(0.2, 8.0) = 1.6;
uniform float scroll_speed : hint_range(0.0, 1.5) = 0.18;
uniform float edge_softness : hint_range(0.05, 1.0) = 0.45;
uniform float length_softness : hint_range(0.05, 1.0) = 0.6;
// 0 — не гасить при взгляде с ребра; иначе ширина зоны затухания.
uniform float view_fade : hint_range(0.0, 1.0) = 0.7;
uniform float pulse : hint_range(0.0, 1.0) = 0.15;

void fragment() {
	// Поперёк луча — мягкие края; вдоль — затухание к дальнему концу.
	float across = 1.0 - abs(UV.x * 2.0 - 1.0);
	float edge = smoothstep(0.0, edge_softness, across);
	float len_fade = smoothstep(0.0, 0.12, UV.y) * (1.0 - smoothstep(1.0 - length_softness, 1.0, UV.y));

	// Полосы-нити внутри луча: воздух «дышит», как в настоящем столбе.
	float n = value_noise(vec2(UV.x * noise_scale * 3.0, UV.y * noise_scale - TIME * scroll_speed));
	float streaks = 0.35 + 0.65 * n;

	// Луч тает, если смотреть на плоскость с ребра — щели между квадами
	// не читаются, кажется, что это объём.
	float vf = 1.0;
	if (view_fade > 0.001) {
		float facing = abs(dot(normalize(NORMAL), normalize(VIEW)));
		vf = smoothstep(0.0, view_fade, facing);
	}

	float breathe = 1.0 + pulse * 0.35 * sin(TIME * 1.7 + UV.x * 2.0);
	float alpha = edge * len_fade * streaks * vf * breathe * shaft_color.a;
	ALBEDO = shaft_color.rgb * intensity;
	ALPHA = clamp(alpha * intensity, 0.0, 1.0);
}
