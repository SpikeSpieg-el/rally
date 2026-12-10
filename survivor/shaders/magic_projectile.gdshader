shader_type spatial;
render_mode unshaded, cull_disabled;

// Снаряд заклинания: пульсирующее ядро с френелевской кромкой.
// color_a — основной цвет школы, color_b — горячее ядро.
// speed — скорость бегущих волн, pulse — сила свечения кромки.

uniform vec4 color_a : source_color = vec4(1.0, 0.45, 0.15, 1.0);
uniform vec4 color_b : source_color = vec4(1.0, 0.85, 0.4, 1.0);
uniform float speed : hint_range(0.0, 12.0) = 4.0;
uniform float pulse : hint_range(0.0, 4.0) = 2.0;

void vertex() {
	// Лёгкая «дыхательная» деформация, чтобы шар не был идеальным.
	float breathe = sin(TIME * speed + VERTEX.y * 6.0) * 0.08;
	VERTEX *= 1.0 + breathe;
}

void fragment() {
	float fresnel = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 2.0);
	float wave = sin(TIME * speed + UV.y * 24.0) * 0.5 + 0.5;
	float bands = sin(TIME * speed * 1.7 + UV.x * 40.0) * 0.5 + 0.5;
	vec3 col = mix(color_a.rgb, color_b.rgb, wave * 0.7 + bands * 0.3);
	ALBEDO = col;
	EMISSION = col * (1.2 + fresnel * pulse + wave * 0.6);
}
