shader_type sky;

#include "res://shaders/noise_common.gdshaderinc"
#include "res://shaders/ps1_common.gdshaderinc"

// PS1-небо: направление взгляда привязано к грубой угловой сетке — градиент,
// солнце и облака рисуются «кирпичами», как на консолях 90-х; финальный цвет
// постеризуется ступенями с дизером. Направление солнца = LIGHT0 (как у
// night_sky.gdshader): тени и небо всегда согласованы.
// sunset_amount: 0 — вечный день, 1 — закат настраивается высотой солнца.
// Цена: чистая математика, 0 текстур; небо занимает мало пикселей.

uniform vec4 day_top_color : source_color = vec4(0.18, 0.42, 0.85, 1.0);
uniform vec4 day_horizon_color : source_color = vec4(0.62, 0.78, 0.95, 1.0);
uniform vec4 sunset_horizon_color : source_color = vec4(1.0, 0.45, 0.18, 1.0);
uniform vec4 sunset_glow_color : source_color = vec4(1.0, 0.62, 0.25, 1.0);
uniform float sunset_amount : hint_range(0.0, 1.0) = 1.0;
uniform float sun_size : hint_range(0.9, 30.0) = 14.0;
uniform float sun_glow : hint_range(0.0, 3.0) = 1.1;
uniform float cloud_amount : hint_range(0.0, 1.0) = 0.55;
uniform float cloud_scale : hint_range(0.2, 6.0) = 1.2;
uniform float cloud_speed : hint_range(0.0, 0.2) = 0.012;
uniform float horizon_softness : hint_range(0.01, 0.6) = 0.22;
// Земля под горизонтом: в игре сюда кладут цвет грунта трассы.
uniform vec4 ground_color : source_color = vec4(0.16, 0.17, 0.15, 1.0);
// PS1: угловая сетка неба (меньше — крупнее «кирпичи») и ступени тона.
uniform float sky_resolution : hint_range(8.0, 128.0) = 48.0;
uniform float color_levels : hint_range(2.0, 32.0) = 8.0;
uniform float dither_strength : hint_range(0.0, 1.0) = 1.0;

void sky() {
	// Привязка направления к сетке: весь небосвод из крупных угловых ячеек.
	vec3 dir = floor(normalize(EYEDIR) * sky_resolution + 0.5) / sky_resolution;
	vec2 dither_px = floor(dir.xy * 256.0);

	vec3 sun_dir = normalize(vec3(0.3, 0.8, 0.4));
	vec3 sun_light = vec3(1.0, 0.95, 0.85);
	if (LIGHT0_ENABLED) {
		sun_dir = normalize(LIGHT0_DIRECTION);
		sun_light = LIGHT0_COLOR;
	}
	float elevation = dir.y;
	float sun_height = clamp(sun_dir.y, -1.0, 1.0);

	// Закат включается, когда солнце склоняется к горизонту.
	float sunset_f = sunset_amount * (1.0 - smoothstep(0.02, 0.42, sun_height));
	float day_f = smoothstep(-0.12, 0.12, sun_height);

	float gradient = smoothstep(0.0, 0.7, max(elevation, 0.0));
	vec3 horizon = mix(day_horizon_color.rgb, sunset_horizon_color.rgb, sunset_f);
	vec3 sky_color = mix(horizon, day_top_color.rgb, gradient * (1.0 - sunset_f * 0.45));
	// Сумерки гасят свет; ниже горизонта — приглушённая земля.
	sky_color = mix(horizon * 0.35, sky_color, day_f);
	if (elevation < 0.0) {
		sky_color = mix(ground_color.rgb, sky_color, smoothstep(-horizon_softness, 0.0, elevation));
	}

	// Солнце: диск и ореол по привязанному направлению — края «пиксельные».
	float sun_dot = max(dot(sun_dir, dir), 0.0);
	float glow = pow(sun_dot, sun_size * 2.0) * sun_glow * 0.22;
	float disc = smoothstep(0.9997, 0.99985, sun_dot);
	sky_color += sun_light * (glow + disc * 2.2) * day_f;
	sky_color += sunset_glow_color.rgb * pow(sun_dot, 6.0) * sunset_f * 0.35;

	// Облака: шум по привязанному направлению — крупные «пиксельные» куски.
	if (cloud_amount > 0.001 && elevation > 0.02) {
		vec2 cuv = dir.xz / max(elevation, horizon_softness + 0.02);
		cuv = cuv * cloud_scale + vec2(TIME * cloud_speed * 3.0, TIME * cloud_speed);
		float n = value_noise_fbm(cuv);
		float cover = smoothstep(1.0 - cloud_amount, 1.0 - cloud_amount + 0.28, n);
		cover *= smoothstep(0.02, 0.2, elevation);
		vec3 cloud_lit = mix(vec3(1.02, 0.98, 0.95), sunset_glow_color.rgb * 1.1, sunset_f * 0.8);
		vec3 cloud_shade = mix(day_horizon_color.rgb * 0.85, sunset_horizon_color.rgb * 0.6, sunset_f);
		vec3 cloud_col = mix(cloud_shade, cloud_lit, smoothstep(0.2, 0.9, n));
		sky_color = mix(sky_color, cloud_col, cover * 0.92);
	}

	// Ступени тона с дизером — фирменная «пестрота» неба PS1.
	COLOR = ps1_posterize(sky_color, color_levels, dither_strength, dither_px);
}
