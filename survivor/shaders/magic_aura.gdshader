shader_type spatial;
render_mode blend_add, cull_disabled, depth_draw_never, unshaded;

// Аура игрока: полупрозрачный пузырь с френелевской кромкой
// и медленно ползущими магическими полосами.

uniform vec4 color_a : source_color = vec4(0.45, 0.75, 1.0, 1.0);
uniform float speed : hint_range(0.0, 4.0) = 0.8;
uniform float strength : hint_range(0.0, 3.0) = 1.2;

void fragment() {
	float fresnel = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 2.5);
	float bands = sin((UV.y * 6.0 + TIME * speed) * 3.14159) * 0.5 + 0.5;
	float pulse = 0.75 + 0.25 * sin(TIME * 2.0);
	vec3 col = color_a.rgb * (fresnel * 1.6 + bands * 0.25) * pulse * strength;
	ALBEDO = col;
	EMISSION = col;
	ALPHA = clamp(fresnel * 0.9 + bands * 0.12, 0.0, 1.0);
}
