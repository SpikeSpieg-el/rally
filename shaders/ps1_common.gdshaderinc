// Общие приёмы PS1-стиля для пака витрины: упорядоченный дизер Bayer 4x4
// (та же матрица, что у speed_fx.gdshader), постеризация цвета и привязка
// к виртуальной пиксельной сетке экрана. Подключается строкой:
// #include "res://shaders/ps1_common.gdshaderinc"

// Упорядоченный дизер 4x4: стабилен во времени, не «кипит» от случайного шума.
float ps1_bayer2(vec2 p) {
	vec2 cell = mod(p, 2.0);
	if (cell.y < 1.0) {
		return cell.x < 1.0 ? 0.0 : 2.0;
	}
	return cell.x < 1.0 ? 3.0 : 1.0;
}

float ps1_bayer4(vec2 p) {
	p = floor(p);
	return (4.0 * ps1_bayer2(p) + ps1_bayer2(floor(p * 0.5)) + 0.5) / 16.0;
}

// Постеризация: levels ступеней на канал; dither_amount 0..1 прячет стыки
// ступеней дизером (0 — грубая лесенка, 1 — ровный тон из точек).
vec3 ps1_posterize(vec3 color, float levels, float dither_amount, vec2 frag_px) {
	levels = max(levels, 1.0);
	float threshold = mix(0.5, ps1_bayer4(frag_px), dither_amount);
	return floor(clamp(color, vec3(0.0), vec3(1.0)) * levels + threshold) / levels;
}

// Виртуальная пиксельная сетка экрана — та же формула, что у speed_fx.
vec2 ps1_screen_grid(vec2 screen_pixel_size, float resolution_y) {
	vec2 screen_size = 1.0 / max(screen_pixel_size, vec2(0.000001));
	float height = min(max(resolution_y, 1.0), screen_size.y);
	return vec2(max(1.0, floor(height * screen_size.x / max(screen_size.y, 1.0) + 0.5)), height);
}

// Центр пикселя сетки: всё, что рисуется «по клеткам», совпадает с фильтром.
vec2 ps1_snap_uv(vec2 uv, vec2 grid) {
	return (floor(clamp(uv, vec2(0.0), vec2(0.999999)) * grid) + 0.5) / grid;
}
