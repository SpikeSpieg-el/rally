shader_type canvas_item;
render_mode blend_add;

#include "res://shaders/noise_common.gdshaderinc"

// Скоростные штрихи, разлетающиеся от центра кадра. Работает на скорости и
// дрожит на мелких кочках — читается как рывок, даже когда физика тихая.
// Ставится отдельным ColorRect'ом ПОД HUD (см. shaders/README_RU.md).
// Цена: 0 выборок текстур, чистая математика — эффект буквально бесплатный.
//
// Управление из кода: rect.material.set_shader_parameter("speed", 0.0..1.0).

uniform float speed : hint_range(0.0, 1.0) = 0.0;
uniform vec4 streak_color : source_color = vec4(1.0, 0.95, 0.85, 1.0);
// Холодный оттенок у самого края: дешёвая «псевдо-хроматика» без 3 выборок.
uniform vec4 edge_color : source_color = vec4(0.55, 0.75, 1.0, 1.0);
uniform float density : hint_range(12.0, 90.0) = 34.0;
uniform float length_scale : hint_range(1.0, 12.0) = 6.0;
uniform float edge_start : hint_range(0.1, 0.9) = 0.32;
uniform float intensity : hint_range(0.0, 2.0) = 1.0;
uniform float flicker : hint_range(0.0, 1.0) = 0.35;

void fragment() {
	float speed_f = smoothstep(0.0, 1.0, speed);
	// В Godot нельзя делать return из fragment() — ветвимся целиком.
	if (speed_f <= 0.001 || intensity <= 0.001) {
		COLOR = vec4(0.0);
	} else {
		// Радиус поправлен по сторонам экрана, чтобы штрихи бежали по кругу,
		// а не по растянутому овалу на широких мониторах.
		vec2 from_center = SCREEN_UV - vec2(0.5);
		from_center.x *= SCREEN_PIXEL_SIZE.y / SCREEN_PIXEL_SIZE.x;
		float radius = length(from_center);

		// Ячейка на каждый штрих: свой угол, длина, скорость и яркость.
		float angle = atan(from_center.y, from_center.x);
		float cell_f = (angle / 6.2831853 + 0.5) * density;
		float cell = floor(cell_f);
		float within = fract(cell_f);
		float rnd = hash_1d(cell);
		float rnd2 = hash_1d(cell + 37.0);

		// Фаза бежит к краю кадра; скорость потока зависит от скорости машины.
		float phase = fract(
			radius * length_scale * (0.6 + 0.8 * rnd2)
			- TIME * (1.2 + 1.8 * rnd) * (0.35 + speed_f)
			+ rnd * 7.0
		);
		float streak = smoothstep(0.0, 0.35, phase) * smoothstep(1.0, 0.55, phase);

		// Толщина штриха вдоль угла и мягкая маска краёв (центр — дорога — чистый).
		float half_width = 0.12 + 0.3 * rnd2;
		float across = 1.0 - smoothstep(half_width * 0.5, half_width, abs(within - 0.5));
		float edge_mask = smoothstep(edge_start, edge_start + 0.22, radius);

		// Мерцание: штрихи не стоят сплошной стеной и не бьют по глазам.
		float flick = 1.0 - flicker * 0.5 * (0.5 + 0.5 * sin(TIME * (7.0 + 9.0 * rnd) + rnd * 20.0));

		float alpha = streak * across * edge_mask * speed_f * intensity * flick;
		vec3 color = mix(streak_color.rgb, edge_color.rgb, smoothstep(0.35, 0.95, radius));
		COLOR = vec4(color * alpha, alpha);
	}
}
