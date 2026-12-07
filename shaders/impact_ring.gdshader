shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, specular_disabled;

// Ударное кольцо с горячим ядром: столкновения, посадки прыжков, взрывы,
// «хиты» по объектам. Одно кольцо — один QuadMesh (можно billboard'ом).
// Анимация — один uniform: progress от 0 (вспышка) до 1 (растворилось).
// Цена: 0 выборок текстур, дюжина операций — можно не считать.
//
// Из кода: tween material.set_shader_parameter("progress", 1.0) за 0.35 с.

uniform float progress : hint_range(0.0, 1.0) = 0.0;
uniform float intensity : hint_range(0.0, 4.0) = 1.5;
uniform vec4 ring_color : source_color = vec4(1.0, 0.72, 0.32, 1.0);
uniform vec4 core_color : source_color = vec4(1.0, 0.95, 0.85, 1.0);
uniform float ring_width : hint_range(0.01, 0.5) = 0.12;
// Гребёнка по краю кольца: 0 — ровный круг, 1 — «взрывная» звезда.
uniform float spikes : hint_range(0.0, 1.0) = 0.5;
// Сплющенность: <1 превращает кольцо в овал для ударов о землю.
uniform float aspect : hint_range(0.2, 1.0) = 1.0;
// Разворот к камере: кольца обычно ставят билбордами.
uniform bool billboard = true;

void vertex() {
	if (billboard) {
		MODELVIEW_MATRIX = VIEW_MATRIX * mat4(
			vec4(length(MODEL_MATRIX[0].xyz), 0.0, 0.0, 0.0),
			vec4(0.0, length(MODEL_MATRIX[1].xyz), 0.0, 0.0),
			vec4(0.0, 0.0, length(MODEL_MATRIX[2].xyz), 0.0),
			vec4(MODEL_MATRIX[3].xyz, 1.0)
		);
	}
}

void fragment() {
	vec2 p = (UV - 0.5) * 2.0;
	p.x /= max(aspect, 0.001);
	float radius = length(p);
	float angle = atan(p.y, p.x);

	// Кольцо расширяется и слегка рвётся по краю.
	float tooth = 0.5 + 0.5 * sin(angle * 13.0 + progress * 3.0);
	float grow = mix(0.12, 1.05, progress) + tooth * spikes * 0.07;
	float ring = smoothstep(ring_width, 0.0, abs(radius - grow));
	ring *= 1.0 - spikes * 0.35 * (1.0 - tooth);

	// Ядро вспыхивает в начале и гаснет к концу.
	float fade = (1.0 - progress) * (1.0 - progress);
	float core = smoothstep(mix(0.55, 0.1, progress), 0.0, radius) * fade;

	vec3 color = ring_color.rgb * ring + core_color.rgb * core;
	float alpha = clamp((ring * 0.9 + core * 1.2) * fade * intensity, 0.0, 1.0);
	ALBEDO = color * intensity;
	ALPHA = alpha;
}
