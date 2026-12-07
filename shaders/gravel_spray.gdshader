shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, specular_disabled;

#include "res://shaders/noise_common.gdshaderinc"
#include "res://shaders/ps1_common.gdshaderinc"

// Гравийная россыпь и пыль из-под колёс: клубы с рваным ступенчатым
// силуэтом и постеризованным цветом. Никаких «мягких частиц» — дым режется
// геометрией, как на PS1, и потому не читает глубину вовсе (0 выборок:
// Web/mobile дышат свободнее, землю клуб режет честно, по-старому).
// Шум края считается по «пикселям» UV — силуэт кусками, а не градиентом.
//
// Для частиц: QuadMesh с этим материалом, billboard включён на шейдере.
// COLOR частицы (color_ramp поля) гасит клуб по жизни — классика пула.

uniform sampler2D albedo_texture : source_color, repeat_disable, filter_nearest_mipmap, hint_default_white;
uniform float color_levels : hint_range(2.0, 16.0) = 5.0;
// 0 — гладкая альфа (её додизерит экранный фильтр); 1..8 — свои ступени.
uniform float alpha_levels : hint_range(0.0, 8.0) = 0.0;
uniform float noise_scale : hint_range(0.5, 8.0) = 2.6;
uniform float erosion : hint_range(0.0, 1.0) = 0.45;
uniform float alpha_gain : hint_range(0.0, 2.0) = 1.0;
// Во сколько «пикселей» дробить шум края: меньше — крупнее и рванее.
uniform float edge_cells : hint_range(4.0, 64.0) = 20.0;
uniform bool billboard = true;
// Фальшивое солнце: верх пылинки тёплый, низ — холодная тень.
uniform vec3 sun_tint : source_color = vec3(1.0, 0.93, 0.78);
uniform vec3 shade_tint : source_color = vec3(0.55, 0.6, 0.72);
uniform float tint_strength : hint_range(0.0, 1.0) = 0.6;

void vertex() {
	if (billboard) {
		// Классический билборд: масштаб из модели, поворот — к камере.
		MODELVIEW_MATRIX = VIEW_MATRIX * mat4(
			vec4(length(MODEL_MATRIX[0].xyz), 0.0, 0.0, 0.0),
			vec4(0.0, length(MODEL_MATRIX[1].xyz), 0.0, 0.0),
			vec4(0.0, 0.0, length(MODEL_MATRIX[2].xyz), 0.0),
			vec4(MODEL_MATRIX[3].xyz, 1.0)
		);
	}
}

void fragment() {
	vec2 px = floor(FRAGCOORD.xy);
	vec4 base = texture(albedo_texture, UV);

	// Рваный силуэт: шум идёт по «пикселям» UV — край кусками.
	vec2 cell = floor(UV * edge_cells) / edge_cells;
	float dist = length(UV - 0.5) * 2.0;
	float n = value_noise(cell * noise_scale + vec2(0.0, TIME * 0.25));
	float edge = 1.0 - smoothstep(0.35, 1.0, dist + (n - 0.5) * erosion);
	float alpha = base.a * edge * COLOR.a * alpha_gain;

	// Ступени альфы (0 — гладко): полупрозрачность становится «пиксельной».
	if (alpha_levels >= 1.0) {
		alpha = floor(clamp(alpha, 0.0, 1.0) * alpha_levels + 0.5) / alpha_levels;
	}

	// Вертикальный градиент: снизу прохладная тень, сверху тёплый нагрев.
	float lit = clamp(0.35 + 0.65 * UV.y, 0.0, 1.0);
	vec3 tint = mix(shade_tint, sun_tint, lit);
	vec3 color = base.rgb * COLOR.rgb * mix(vec3(1.0), tint, tint_strength);

	// Дизер не ставим — его делает экранный ретро-фильтр (см. README).
	ALBEDO = ps1_posterize(color, color_levels, 0.0, px);
	ALPHA = clamp(alpha, 0.0, 1.0);
}
