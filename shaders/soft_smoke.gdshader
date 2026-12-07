shader_type spatial;
render_mode unshaded, cull_disabled, blend_mix, depth_draw_never, specular_disabled;

#include "res://shaders/noise_common.gdshaderinc"

// Мягкий дым/пыль для частиц: рваные края из шума и «мягкие частицы» —
// дым не режется плоскостью земли, а растворяется в ней (1 выборка глубины).
// Подходит RallyDustFx, дыму дрифта, клубам из-под колёс и обломкам.
// Цена: 1 выборка альбедо + 1 выборка глубины (soft_fade = 0 убирает её).
//
// Для GPUParticles3D: материал на MeshInstance с QuadMesh, billboard включён
// на частицах. COLOR частицы (поля ramp) умножает альфу — плавное затухание.

uniform sampler2D albedo_texture : source_color, repeat_disable, filter_linear_mipmap;
uniform sampler2D depth_texture : hint_depth_texture, repeat_disable, filter_nearest;
// 0 — не читать глубину (low-power/Web); иначе ширина зоны растворения, м.
uniform float soft_fade : hint_range(0.0, 8.0) = 1.2;
uniform float noise_scale : hint_range(0.5, 8.0) = 2.6;
uniform float erosion : hint_range(0.0, 1.0) = 0.45;
uniform float alpha_gain : hint_range(0.0, 2.0) = 1.0;
// Разворот квада к камере: для частиц и одиночных облачков дыма.
uniform bool billboard = true;
// Фальшивое солнце: верх пылинки тёплый, низ — холодная тень. Дёшево и сочно.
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
	vec4 base = texture(albedo_texture, UV);

	// Рваный силуэт: радиус + ползущий шум съедают края облачка.
	float dist = length(UV - 0.5) * 2.0;
	float n = value_noise(UV * noise_scale + vec2(0.0, TIME * 0.25));
	float edge = 1.0 - smoothstep(0.35, 1.0, dist + (n - 0.5) * erosion);
	float alpha = base.a * edge * COLOR.a * alpha_gain;

	// Мягкие частицы: затухание в месте входа в геометрию.
	if (soft_fade > 0.001) {
		float depth = texture(depth_texture, SCREEN_UV).x;
		vec3 ndc = vec3(SCREEN_UV * 2.0 - 1.0, depth);
		vec4 view = INV_PROJECTION_MATRIX * vec4(ndc, 1.0);
		view.xyz /= view.w;
		float scene_depth = -view.z;
		float frag_depth = -VERTEX.z;
		alpha *= clamp((scene_depth - frag_depth) / soft_fade, 0.0, 1.0);
	}

	// Вертикальный градиент света: снизу прохладная тень, сверху тёплый нагрев.
	float lit = clamp(0.35 + 0.65 * UV.y, 0.0, 1.0);
	vec3 tint = mix(shade_tint, sun_tint, lit);
	ALBEDO = base.rgb * COLOR.rgb * mix(vec3(1.0), tint, tint_strength);
	ALPHA = clamp(alpha, 0.0, 1.0);
}
