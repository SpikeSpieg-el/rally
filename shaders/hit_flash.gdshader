shader_type canvas_item;

#include "res://shaders/noise_common.gdshaderinc"

// Вспышка удара: горячая виньетка от краёв, белое ядро и острые трещины
// на сильных столкновениях. Это фидбек, который чувствуется кожей.
// Ставится ColorRect'ом поверх мира (см. shaders/README_RU.md).
// Цена: 0 выборок текстур; при flash = 0 кадр пропускается ранним выходом.
//
// Управление из кода: rect.material.set_shader_parameter("flash", 1.0),
// затем каждый кадр гасить flash = max(flash - delta * 3.5, 0.0).

uniform float flash : hint_range(0.0, 1.0) = 0.0;
uniform vec4 flash_color : source_color = vec4(1.0, 0.28, 0.16, 1.0);
uniform vec4 core_color : source_color = vec4(1.0, 0.92, 0.78, 1.0);
uniform float vignette_start : hint_range(0.0, 0.8) = 0.18;
uniform float crack_amount : hint_range(0.0, 1.0) = 0.65;
uniform float core_boost : hint_range(0.0, 1.0) = 0.55;

void fragment() {
	// В Godot нельзя делать return из fragment() — ветвимся целиком.
	if (flash <= 0.001) {
		COLOR = vec4(0.0);
	} else {
		vec2 from_center = SCREEN_UV - vec2(0.5);
		from_center.x *= SCREEN_PIXEL_SIZE.y / SCREEN_PIXEL_SIZE.x;
		float radius = length(from_center);

		// Квадратичная кривая: вспышка вспыхивает мгновенно и мягко отпускает.
		float f = flash * flash;

		// Виньетка: края кадра наливаются цветом удара.
		float vignette = smoothstep(vignette_start, 0.95, radius);

		// Ядро: короткая белая вспышка в центре — «в глазах потемнело».
		float core = smoothstep(0.55, 0.0, radius) * f * core_boost;

		// Треск стекла/металла: рваные линии от краёв к центру, только при сильном ударе.
		float cracks = 0.0;
		if (flash > 0.3 && crack_amount > 0.001) {
			float angle = atan(from_center.y, from_center.x);
			float sectors = 9.0;
			float s = (angle / 6.2831853 + 0.5) * sectors;
			float cell = floor(s);
			float rnd = hash_1d(cell);
			float jag = value_noise(vec2(fract(s) * 3.0 + rnd * 17.0, radius * 5.0));
			cracks = smoothstep(0.58, 0.88, jag);
			cracks *= smoothstep(0.12, 0.45, radius) * (1.0 - smoothstep(0.55, 0.95, radius));
			cracks *= crack_amount * smoothstep(0.3, 0.65, flash);
		}

		vec3 color = mix(flash_color.rgb, core_color.rgb, core);
		float alpha = clamp(vignette * f * 0.8 + core * 0.85 + cracks * f, 0.0, 1.0);
		COLOR = vec4(color, alpha);
	}
}
