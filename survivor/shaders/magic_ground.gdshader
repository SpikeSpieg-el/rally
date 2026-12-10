shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back;

// Зона на земле (лава, пар, болото, туман): анимированный шум,
// мягкий край и затухание fade в конце жизни (ставит aoe_zone.gd).

uniform vec4 color_a : source_color = vec4(1.0, 0.35, 0.1, 1.0);
uniform vec4 color_b : source_color = vec4(0.55, 0.18, 0.05, 1.0);
uniform float flow_speed : hint_range(0.0, 4.0) = 1.0;
uniform float noise_scale : hint_range(1.0, 12.0) = 4.0;
uniform float fade : hint_range(0.0, 1.0) = 1.0;

float hash_2d(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float value_noise(vec2 p) {
	vec2 cell = floor(p);
	vec2 local = fract(p);
	vec2 blend = local * local * (3.0 - 2.0 * local);
	return mix(
		mix(hash_2d(cell), hash_2d(cell + vec2(1.0, 0.0)), blend.x),
		mix(hash_2d(cell + vec2(0.0, 1.0)), hash_2d(cell + vec2(1.0, 1.0)), blend.x),
		blend.y);
}

void fragment() {
	// UV цилиндра: x — вокруг, y — высота (0 низ, 1 верх).
	vec2 p = vec2(UV.x * noise_scale, UV.y * noise_scale * 0.5);
	float t = TIME * flow_speed;
	float n = value_noise(p + vec2(t * 0.7, t * 0.4)) * 0.6
		+ value_noise(p * 2.3 - vec2(t * 0.5, 0.0)) * 0.4;
	// Мягкий край: к верху цилиндра зона растворяется.
	float edge = smoothstep(1.0, 0.55, UV.y);
	vec3 col = mix(color_b.rgb, color_a.rgb, n);
	ALBEDO = col;
	EMISSION = col * (0.6 + n * 1.4);
	ALPHA = edge * fade;
	ROUGHNESS = 0.9;
}
