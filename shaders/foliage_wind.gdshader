shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

#include "res://shaders/ps1_vertex.gdshaderinc"
#include "res://shaders/ps1_common.gdshaderinc"

// Ветер для травы, листвы, флагов в стиле PS1: качаются только вершины,
// геометрия привязана к пиксельной сетке (дрожание шейдинга), текстура —
// ближайший тексель, альфа режется по порогу, свет «навылет» идёт ступенями.
//
// Вес качания берётся из UV.y (0 — корень, 1 — верхушка). Если меш
// развернут иначе — включите use_vertex_weight и раскрасьте вершины:
// COLOR.r = 1 у верхушки, 0 у корня.
//
// alpha_cutoff = 0 — обычный непрозрачный материал (флаги, баннеры);
// alpha_cutoff = 0.3..0.5 — вырезание по альфе для травяных карточек.
// Цена: вершина — синусы и привязка, фрагмент — 1 выборка альбедо.

uniform sampler2D albedo_texture : source_color, repeat_enable, filter_nearest_mipmap;
uniform float alpha_cutoff : hint_range(0.0, 1.0) = 0.0;
uniform bool use_vertex_weight = false;
uniform vec2 wind_direction = vec2(1.0, 0.35);
uniform float wind_speed : hint_range(0.0, 6.0) = 1.4;
uniform float wind_strength : hint_range(0.0, 0.6) = 0.12;
uniform float gust_amount : hint_range(0.0, 1.0) = 0.55;
// Масштаб «пачки»: на каком расстоянии фаза ветра повторяется.
uniform float sway_scale : hint_range(0.05, 4.0) = 0.8;
uniform float translucency : hint_range(0.0, 2.0) = 0.6;
uniform vec3 sun_color : source_color = vec3(1.0, 0.9, 0.55);
uniform vec3 sun_direction = vec3(0.4, 0.75, 0.5);
// PS1: привязка вершин к сетке, ступени подсветки «навылет» и тона.
uniform float vertex_snap : hint_range(0.0, 1.0) = 0.6;
uniform float resolution_y : hint_range(60.0, 720.0) = 270.0;
uniform float backlight_levels : hint_range(2.0, 8.0) = 3.0;
uniform float color_levels : hint_range(2.0, 32.0) = 6.0;

void vertex() {
	float weight = use_vertex_weight ? COLOR.r : UV.y;
	// Фаза от мировой позиции: соседние кустики качаются не хором.
	vec3 world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float phase = TIME * wind_speed + world.x * 0.35 * sway_scale + world.z * 0.27 * sway_scale;
	float sway = sin(phase) + 0.55 * sin(phase * 2.13 + 1.7);
	// Порывы медленным «дыханием» наезжают на постоянный ветер.
	float gust = 1.0 - gust_amount * 0.5 * (1.0 + sin(TIME * wind_speed * 0.23 + world.x * 0.02));
	vec2 dir = normalize(wind_direction);
	float amp = wind_strength * weight * max(gust, 0.15);
	VERTEX.x += dir.x * sway * amp;
	VERTEX.z += dir.y * sway * amp;
	// Лёгкое приседание: верхушки не «улетают», а гнутся.
	VERTEX.y -= abs(sway) * amp * 0.25;

	// Привязка к пиксельной сетке — геометрия дрожит, как на PS1.
	vec4 clip = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	bool main_camera = distance(INV_VIEW_MATRIX[3].xyz, MAIN_CAM_INV_VIEW_MATRIX[3].xyz) < 0.01;
	POSITION = ps1_snap_vertex(clip, VIEWPORT_SIZE, resolution_y, main_camera ? vertex_snap : 0.0);
}

void fragment() {
	vec4 tex = texture(albedo_texture, UV);
	// Дизер не ставим — его делает экранный ретро-фильтр (speed_fx).
	vec3 albedo = ps1_posterize(tex.rgb, color_levels, 0.0, floor(FRAGCOORD.xy));
	ALBEDO = albedo;
	if (alpha_cutoff > 0.0) {
		ALPHA = tex.a * COLOR.a;
		ALPHA_SCISSOR_THRESHOLD = alpha_cutoff;
	} else {
		ALPHA = 1.0;
	}

	// Свет сквозь лист — ступенями: контур горит кусками, а не градиентом.
	vec3 sun_view = normalize((VIEW_MATRIX * vec4(sun_direction, 0.0)).xyz);
	float through = max(dot(-normalize(NORMAL), sun_view), 0.0);
	float lit = clamp(floor(through * backlight_levels) / max(backlight_levels - 1.0, 1.0), 0.0, 1.0);
	EMISSION = sun_color * lit * translucency * albedo;
}
