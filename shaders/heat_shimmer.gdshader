shader_type canvas_item;

#include "res://shaders/noise_common.gdshaderinc"

// Дрожание жары: нижняя часть кадра слегка «плывёт» — горячее полотно,
// разогретый выхлоп, летний асфальт. Добавляет воздух между камерой и миром,
// поэтому картинка мгновенно перестаёт быть «плоской».
// Ставится ПЕРВЫМ ColorRect'ом поверх мира (см. shaders/README_RU.md).
// Цена: 1 выборка экрана на пиксель (как и любой пасsthrough-фильтр),
// в полосе — та же одна выборка, просто сдвинутая. Дешевле любого блюра.
//
// Управление: set_shader_parameter("strength", 0.0..1.0) — летом выше,
// в дождь и ночью можно гасить в 0 (ранний выход, ноль трат).

uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_linear;
uniform float strength : hint_range(0.0, 1.0) = 0.5;
// Где центр полосы дрожания по вертикали экрана: 1 — низ (дорога), 0 — верх.
uniform float band_center : hint_range(0.0, 1.0) = 0.82;
uniform float band_height : hint_range(0.02, 1.0) = 0.5;
uniform float speed : hint_range(0.0, 4.0) = 1.2;
uniform float scale : hint_range(0.5, 12.0) = 3.5;
uniform float max_offset : hint_range(0.0005, 0.01) = 0.0035;

void fragment() {
	vec2 uv = SCREEN_UV;
	float band = smoothstep(band_height, 0.0, abs(uv.y - band_center));
	// В Godot нельзя делать return из fragment() — ветвимся целиком.
	if (strength <= 0.001 || band <= 0.001) {
		COLOR = texture(screen_texture, uv);
	} else {
		// Две волны шума с разной скоростью: рябь не повторяется и не «тактит».
		float t = TIME * speed;
		vec2 p = uv * vec2(scale * 8.0, scale * 3.0);
		float n1 = value_noise(vec2(p.x, p.y * 2.0 - t * 2.2));
		float n2 = value_noise(vec2(p.x * 1.7 + 13.0, p.y * 2.6 - t * 3.1));

		// Смещение почти вертикальное: горячий воздух дрожит вверх, а не боком.
		vec2 offset = vec2(n1 - 0.5, (n2 - 0.5) * 1.6) * max_offset * strength * band;
		COLOR = texture(screen_texture, uv + offset);
	}
}
