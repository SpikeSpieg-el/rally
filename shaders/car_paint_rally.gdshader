shader_type spatial;
render_mode unshaded;

#include "res://shaders/noise_common.gdshaderinc"
#include "res://shaders/ps1_common.gdshaderinc"

// Раллийная краска в духе PS1: свет считается на вершине (Gouraud, как на
// консолях 90-х), а готовый цвет постеризуется в несколько ступеней — блики
// и тени ложатся жёсткими банда вместо гладкого градиента. Френель-кант —
// ступенчатая полоса по кромке кузова, флейки — пиксельные искры по
// мировым ячейкам: машина «мерцает», пока едет.
// Освещение ручное (unshaded): направление солнца задаётся uniform'ом —
// подставьте SUN_DIR этапа, как в шоукейсе.

uniform sampler2D albedo_texture : source_color, hint_default_white, repeat_enable, filter_nearest_mipmap;
// Для готовых ливререй поставьте белый — текстура не затонируется.
uniform vec4 paint_tint : source_color = vec4(0.85, 0.14, 0.18, 1.0);
uniform vec3 sun_direction = vec3(0.4, 0.75, 0.5);
uniform vec3 sun_color : source_color = vec3(1.0, 0.95, 0.85);
uniform vec3 ambient_color : source_color = vec3(0.32, 0.36, 0.45);
uniform float rim_strength : hint_range(0.0, 2.0) = 0.5;
uniform vec4 rim_color : source_color = vec4(0.45, 0.75, 1.0, 1.0);
uniform float flake_strength : hint_range(0.0, 1.0) = 0.35;
uniform float flake_scale : hint_range(10.0, 400.0) = 90.0;
uniform vec4 flake_color : source_color = vec4(1.0, 0.95, 0.85, 1.0);
// Ступени тона: 4-6 дают «пластиковый» глянец старых игр.
uniform float color_levels : hint_range(2.0, 32.0) = 6.0;

varying vec3 world_pos;
varying vec3 v_light;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	// Gouraud: свет на вершине, по грани — интерполяция. Главный приём PS1.
	vec3 n_world = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	float ndl = max(dot(n_world, normalize(sun_direction)), 0.0);
	v_light = ambient_color + sun_color * ndl;
}

void fragment() {
	vec2 px = floor(FRAGCOORD.xy);
	vec3 albedo = texture(albedo_texture, UV).rgb * paint_tint.rgb;
	vec3 color = albedo * v_light;

	// Кант: ступенчатый френель отделяет силуэт от фона.
	// VERTEX здесь — view-space позиция фрагмента: -VERTEX = на камеру.
	vec3 n = normalize(NORMAL);
	vec3 v = normalize(-VERTEX);
	float fres = pow(1.0 - clamp(dot(n, v), 0.0, 1.0), 3.0);
	float rim = smoothstep(0.35, 0.65, fres);
	color += rim_color.rgb * rim * rim_strength * 0.6;

	// Флейки: пиксельные искры по мировым ячейкам — едущая машина мерцает.
	float rnd = hash_3d(floor(world_pos * flake_scale));
	float glint = step(0.93, rnd) * flake_strength;
	color += flake_color.rgb * glint;

	// Финальная постеризация: блики и тени становятся жёсткими банда.
	// Дизер не ставим — его делает экранный ретро-фильтр (speed_fx), иначе
	// два дизера друг на друге дают муар.
	ALBEDO = ps1_posterize(color, color_levels, 0.0, px);
}
