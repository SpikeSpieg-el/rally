shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

#include "res://shaders/noise_common.gdshaderinc"

// «Конфетная» эмаль: френель-лак, искристые флейки и цветной кант по кромке.
// Флейки привязаны к мировым координатам — искрят сами, пока машина едет.
// Подходит кузовам, дискам и любым «пафосным» поверхностям.
// Цена: 1 выборка альбедо + пара десятков операций; флейки — дешёвый хеш.

varying vec3 world_pos;

uniform sampler2D albedo_texture : source_color, repeat_enable, filter_linear_mipmap;
// Для готовых ливререй поставьте белый (1, 1, 1) — текстура не затонируется.
uniform vec4 paint_tint : source_color = vec4(0.85, 0.12, 0.18, 1.0);
uniform float metallic_base : hint_range(0.0, 1.0) = 0.35;
uniform float roughness_base : hint_range(0.0, 1.0) = 0.32;
uniform float clearcoat_fresnel : hint_range(0.0, 2.0) = 0.85;
// Сдвиг цвета на кромках: глубина без тяжёлых вычислений.
uniform float flip_strength : hint_range(0.0, 1.0) = 0.22;
uniform float flake_strength : hint_range(0.0, 1.0) = 0.35;
uniform float flake_scale : hint_range(10.0, 400.0) = 90.0;
uniform vec4 flake_color : source_color = vec4(1.0, 0.95, 0.85, 1.0);
uniform vec4 rim_color : source_color = vec4(0.45, 0.75, 1.0, 1.0);
uniform float rim_strength : hint_range(0.0, 2.0) = 0.35;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 albedo = texture(albedo_texture, UV).rgb * paint_tint.rgb;
	vec3 n = normalize(NORMAL);
	vec3 v = normalize(VIEW);
	float fres = pow(1.0 - clamp(dot(n, v), 0.0, 1.0), 3.0);

	// Флейки: ячейки в мире вспыхивают на скосах, как металлическая пыль.
	float rnd = hash_3d(floor(world_pos * flake_scale));
	float glint = smoothstep(0.92, 1.0, rnd) * smoothstep(0.1, 0.6, fres) * flake_strength;

	// Лак: кромки чуть смещают оттенок и блестят ярче середины.
	vec3 paint = mix(albedo, albedo.bgr, fres * flip_strength);
	ALBEDO = paint;
	METALLIC = metallic_base;
	ROUGHNESS = clamp(roughness_base * (1.0 - fres * 0.35), 0.04, 1.0);
	SPECULAR = clamp(0.5 + clearcoat_fresnel * 0.5, 0.0, 1.0);
	// Цветной кант отделяет силуэт от фона — дешёвая подсветка глубины.
	EMISSION = flake_color.rgb * glint + rim_color.rgb * fres * rim_strength * 0.6;
}
