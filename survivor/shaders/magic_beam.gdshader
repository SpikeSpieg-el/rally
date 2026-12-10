shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never;

// Луч цепной молнии: бегущие полосы вдоль бокса, аддитивное свечение.
// fade ставит beam_effect.gd — луч гаснет за life_time.

uniform vec4 color_a : source_color = vec4(1.0, 0.9, 0.3, 1.0);
uniform vec4 color_b : source_color = vec4(1.0, 1.0, 0.85, 1.0);
uniform float speed : hint_range(0.0, 30.0) = 18.0;
uniform float fade : hint_range(0.0, 1.0) = 1.0;

void fragment() {
	// UV бокса: z вдоль длины луча.
	float stripes = sin((UV.x * 2.0 - TIME * speed) * 3.14159) * 0.5 + 0.5;
	float flicker = 0.7 + 0.3 * sin(TIME * 47.0);
	vec3 col = mix(color_a.rgb, color_b.rgb, stripes);
	ALBEDO = col;
	EMISSION = col * (2.0 + stripes * 2.5) * flicker;
	ALPHA = fade * (0.35 + stripes * 0.65);
}
