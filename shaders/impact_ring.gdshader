shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, specular_disabled;

#include "res://shaders/ps1_common.gdshaderinc"

// Ударное кольцо в духе PS1: круг — это многоугольник, поэтому кольцо
// рисуется сегментами (segments), а «зубцы» (spikes) — чередование длин
// сторон: гранёная звезда вместо гладкого бублика. Цвет постеризуется,
// альфа ступенями — на экране читается как спрайт удара старых игр.
// Анимация — один uniform: progress от 0 (вспышка) до 1 (растворилось).
// Цена: 0 выборок текстур; из кода — твин set_shader_parameter("progress").
//
// Из кода: tween material.set_shader_parameter("progress", 1.0) за 0.35 с.

uniform float progress : hint_range(0.0, 1.0) = 0.0;
uniform float intensity : hint_range(0.0, 4.0) = 1.5;
uniform vec4 ring_color : source_color = vec4(1.0, 0.72, 0.32, 1.0);
uniform vec4 core_color : source_color = vec4(1.0, 0.95, 0.85, 1.0);
uniform float ring_width : hint_range(0.01, 0.5) = 0.12;
// Сколько сторон у полигона: 6 — шестиугольник, 12 — почти круг.
uniform float segments : hint_range(3.0, 24.0) = 8.0;
// Гребёнка по краю: 0 — ровный контур, 1 — «взрывная» звезда.
uniform float spikes : hint_range(0.0, 1.0) = 0.5;
// Сплющенность: <1 превращает кольцо в овал для ударов о землю.
uniform float aspect : hint_range(0.2, 1.0) = 1.0;
// Разворот к камере: кольца обычно ставят билбордами.
uniform bool billboard = true;
uniform float color_levels : hint_range(2.0, 16.0) = 5.0;
// Ступени альфы: 4 — «пиксельные» кольца яркости по краю кольца.
uniform float alpha_levels : hint_range(1.0, 8.0) = 4.0;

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
	vec2 px = floor(FRAGCOORD.xy);
	vec2 p = (UV - 0.5) * 2.0;
	p.x /= max(aspect, 0.001);
	float radius = length(p);
	float angle = atan(p.y, p.x);

	// Контур — вписанный многоугольник: радиус вершин держит grow,
	// между вершинами — хорда (косинус половинного угла сегмента).
	float seg = 6.2831853 / max(segments, 3.0);
	float half_seg = seg * 0.5;
	float local_a = mod(angle + half_seg, seg) - half_seg;
	// Зубцы: чередование радиуса по сторонам — гранёная звезда
	// (mod по номеру стороны даёт 0/1 через одну).
	float side = floor((angle + half_seg) / seg);
	float tooth = mod(side, 2.0);
	float grow = mix(0.12, 1.05, progress);
	float poly_r = grow * (1.0 + tooth * spikes * 0.16) * cos(half_seg) / max(cos(local_a), 0.05);

	// Кольцо расширяется вдоль контура полигона.
	// 1.0 - smoothstep, а не обратный: edge0 > edge1 в GLSL не определён.
	float ring = 1.0 - smoothstep(0.0, ring_width, abs(radius - poly_r));

	// Ядро вспыхивает в начале и гаснет к концу.
	float fade = (1.0 - progress) * (1.0 - progress);
	float core = (1.0 - smoothstep(0.0, mix(0.55, 0.1, progress), radius)) * fade;

	vec3 color = ring_color.rgb * ring + core_color.rgb * core;
	float alpha = clamp((ring * 0.9 + core * 1.2) * fade * intensity, 0.0, 1.0);
	// Ступени альфы: яркость кольца «лестницей», без градиентов.
	alpha = floor(alpha * alpha_levels + 0.5) / alpha_levels;

	// Дизер не ставим — его делает экранный ретро-фильтр (см. README).
	ALBEDO = ps1_posterize(color * intensity, color_levels, 0.0, px);
	ALPHA = clamp(alpha, 0.0, 1.0);
}
