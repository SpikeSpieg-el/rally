shader_type canvas_item;

// Виньетка урона: красная вспышка по краям экрана.
// flash ставит hud.gd через tween (1.0 -> 0.0 за 0.5 с).

uniform float flash : hint_range(0.0, 1.0) = 0.0;
uniform vec4 flash_color : source_color = vec4(0.9, 0.1, 0.1, 1.0);

void fragment() {
	vec2 centered = UV - vec2(0.5);
	float radius = length(centered) * 2.0;
	float vig = smoothstep(0.55, 1.15, radius) * flash;
	COLOR = vec4(flash_color.rgb, vig * 0.85);
}
