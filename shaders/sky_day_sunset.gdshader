shader_type sky;

#include "res://shaders/ps1_common.gdshaderinc"

uniform vec4 day_top_color : source_color =
		vec4(0.11, 0.24, 0.56, 1.0);
uniform vec4 day_horizon_color : source_color =
		vec4(0.42, 0.67, 0.84, 1.0);
uniform vec4 sunset_top_color : source_color =
		vec4(0.20, 0.18, 0.42, 1.0);
uniform vec4 sunset_horizon_color : source_color =
		vec4(1.0, 0.32, 0.16, 1.0);
uniform vec4 sunset_glow_color : source_color =
		vec4(1.0, 0.55, 0.25, 1.0);

uniform vec4 cloud_light_color : source_color =
		vec4(0.92, 0.96, 1.0, 1.0);
uniform vec4 cloud_shadow_color : source_color =
		vec4(0.18, 0.24, 0.36, 1.0);

uniform float sunset_amount : hint_range(0.0, 1.0) = 1.0;
uniform float sun_size : hint_range(0.9, 30.0) = 14.0;
uniform float sun_glow : hint_range(0.0, 3.0) = 1.1;

uniform float cloud_amount : hint_range(0.0, 1.0) = 0.55;
uniform float cloud_scale : hint_range(0.2, 6.0) = 1.2;
uniform float cloud_speed : hint_range(0.0, 0.2) = 0.012;
uniform float cloud_detail : hint_range(0.0, 1.0) = 0.68;
uniform float cloud_shadow_strength : hint_range(0.0, 1.0) = 0.68;

uniform float horizon_softness : hint_range(0.01, 0.6) = 0.22;
uniform float horizon_glow : hint_range(0.0, 2.0) = 0.55;
uniform vec4 ground_color : source_color =
		vec4(0.16, 0.17, 0.15, 1.0);

// Пикселизация теперь опциональная: 0 — гладкое небо, небольшое значение — PS1.
uniform float sky_resolution : hint_range(16.0, 192.0) = 96.0;
uniform float pixelation : hint_range(0.0, 1.0) = 0.0;
uniform float color_levels : hint_range(2.0, 32.0) = 16.0;
uniform float dither_strength : hint_range(0.0, 1.0) = 0.12;
uniform float color_saturation : hint_range(0.5, 1.8) = 1.05;
uniform float color_exposure : hint_range(0.5, 1.6) = 1.0;


// 3D value noise — непрерывный по всем направлениям, без UV-шва и полюса.
float cloud_hash3(vec3 p) {
	vec3 q = fract(p * vec3(0.1031, 0.1030, 0.0973));
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

float cloud_noise3(vec3 p) {
	vec3 cell = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);

	float n000 = cloud_hash3(cell + vec3(0.0, 0.0, 0.0));
	float n100 = cloud_hash3(cell + vec3(1.0, 0.0, 0.0));
	float n010 = cloud_hash3(cell + vec3(0.0, 1.0, 0.0));
	float n110 = cloud_hash3(cell + vec3(1.0, 1.0, 0.0));
	float n001 = cloud_hash3(cell + vec3(0.0, 0.0, 1.0));
	float n101 = cloud_hash3(cell + vec3(1.0, 0.0, 1.0));
	float n011 = cloud_hash3(cell + vec3(0.0, 1.0, 1.0));
	float n111 = cloud_hash3(cell + vec3(1.0, 1.0, 1.0));

	float z0 = mix(
		mix(n000, n100, f.x),
		mix(n010, n110, f.x),
		f.y
	);
	float z1 = mix(
		mix(n001, n101, f.x),
		mix(n011, n111, f.x),
		f.y
	);

	return mix(z0, z1, f.z);
}

float cloud_fbm3(vec3 p) {
	float sum = 0.0;
	float amplitude = 0.5;
	float amplitude_sum = 0.0;

	for (int i = 0; i < 4; i++) {
		sum += cloud_noise3(p) * amplitude;
		amplitude_sum += amplitude;
		p = p * 2.03 + vec3(17.1, 9.2, 13.7);
		amplitude *= 0.5;
	}

	return sum / amplitude_sum;
}


void sky() {
	vec3 eye_dir = normalize(EYEDIR);

	float resolution = max(sky_resolution, 1.0);
	vec3 snapped_dir =
			normalize(floor(eye_dir * resolution + 0.5) / resolution);
	vec3 dir = normalize(mix(eye_dir, snapped_dir, pixelation));
	vec2 dither_px = floor(dir.xy * 256.0);

	vec3 sun_dir = normalize(vec3(0.3, 0.8, 0.4));
	vec3 sun_light = vec3(1.0, 0.95, 0.85);

	if (LIGHT0_ENABLED) {
		sun_dir = normalize(LIGHT0_DIRECTION);
		sun_light = LIGHT0_COLOR;
	}

	float elevation = dir.y;
	float sun_height = clamp(sun_dir.y, -1.0, 1.0);

	float sunset_f = sunset_amount
			* (1.0 - smoothstep(0.02, 0.42, sun_height));
	float daylight = mix(
		1.0,
		smoothstep(-0.16, 0.18, sun_height),
		sunset_amount
	);

	float gradient = smoothstep(0.0, 0.78, max(elevation, 0.0));
	gradient = pow(gradient, 0.82);

	vec3 day_sky = mix(
		day_horizon_color.rgb,
		day_top_color.rgb,
		gradient
	);
	vec3 dusk_sky = mix(
		sunset_horizon_color.rgb,
		sunset_top_color.rgb,
		pow(gradient, 0.9)
	);
	vec3 horizon = mix(
		day_horizon_color.rgb,
		sunset_horizon_color.rgb,
		sunset_f
	);

	vec3 sky_color = mix(day_sky, dusk_sky, sunset_f);
	sky_color = mix(horizon * 0.30, sky_color, daylight);

	float horizon_band = exp(-abs(elevation - 0.045) * 7.0);
	sky_color = mix(
		sky_color,
		sunset_glow_color.rgb,
		horizon_band * sunset_f * horizon_glow * 0.22
	);

	// Мягкий свет за облаками.
	float sun_dot = max(dot(sun_dir, dir), 0.0);
	float sun_visibility = smoothstep(-0.12, 0.035, sun_height);
	float halo = pow(sun_dot, max(sun_size * 2.0, 2.0))
			* sun_glow * 0.20;

	sky_color += sun_light * halo * sun_visibility;
	sky_color += sunset_glow_color.rgb
			* pow(sun_dot, 7.0) * sunset_f * 0.12;

	if (cloud_amount > 0.001 && elevation > 0.0) {
		// Важно: никакого dir.xz / elevation.
		// Координаты шума строятся по полному 3D-направлению.
		float frequency = max(cloud_scale, 0.2) * 8.5;
		vec3 wind = vec3(
			TIME * cloud_speed * 2.2,
			TIME * cloud_speed * 0.12,
			-TIME * cloud_speed * 1.45
		);
		vec3 p = dir * frequency + wind;

		// Искажение крупных форм и отдельная мелкая структура краёв.
		vec3 warp_pos = p * 0.28;
		vec3 warp = vec3(
			cloud_noise3(warp_pos + vec3(17.0, 4.0, 9.0)),
			cloud_noise3(warp_pos + vec3(-5.7, 13.8, 2.4)),
			cloud_noise3(warp_pos + vec3(7.1, -9.3, 18.6))
		) - vec3(0.5);

		vec3 q = p + warp * 2.3;
		float broad = cloud_fbm3(q);
		float detail = cloud_fbm3(
			q * 2.05 + vec3(8.1, 2.4, -13.7)
		);

		float shape = clamp(
			broad + (detail - 0.5) * cloud_detail * 0.22,
			0.0,
			1.0
		);

		float threshold = mix(0.72, 0.40, cloud_amount);
		float edge_width = mix(0.11, 0.055, cloud_amount);

		float mask = smoothstep(
			threshold - edge_width,
			threshold + edge_width,
			shape
		);
		mask *= smoothstep(0.0, 0.04, cloud_amount);
		mask *= smoothstep(0.0, 0.14, elevation);

		// Выборка по направлению к солнцу даёт внутреннюю тень облаков.
		vec3 sun_tangent = sun_dir - dir * dot(sun_dir, dir);
		float tangent_length = length(sun_tangent);

		if (tangent_length > 0.001) {
			sun_tangent /= tangent_length;
		} else {
			sun_tangent = vec3(1.0, 0.0, 0.0);
		}

		float shadow_sample = cloud_fbm3(q + sun_tangent * 1.1);
		float self_shadow = smoothstep(
			threshold - 0.04,
			threshold + 0.22,
			shadow_sample
		);

		float core = smoothstep(
			threshold + 0.015,
			threshold + 0.28,
			shape
		);
		float sunlit = smoothstep(-0.15, 0.22, sun_height);

		float lighting = clamp(
			0.12
			+ core * 0.56
			+ (1.0 - self_shadow * cloud_shadow_strength) * 0.24
			+ sunlit * 0.08,
			0.0,
			1.0
		);

		vec3 cloud_dark = mix(
			cloud_shadow_color.rgb,
			sunset_horizon_color.rgb * 0.36,
			sunset_f * 0.78
		);
		vec3 cloud_lit = mix(
			cloud_light_color.rgb,
			sunset_glow_color.rgb,
			sunset_f * 0.72
		);
		cloud_lit *= mix(vec3(0.5), vec3(1.0), sunlit);

		vec3 cloud_color = mix(cloud_dark, cloud_lit, lighting);

		// Лёгкий подсвет края, сильнее заметный в закатном свете.
		float rim = smoothstep(
			threshold - edge_width,
			threshold + edge_width,
			shape
		) * (1.0 - smoothstep(
			threshold + edge_width * 0.4,
			threshold + edge_width * 2.5,
			shape
		));
		cloud_color = mix(
			cloud_color,
			cloud_lit,
			rim * (1.0 - self_shadow) * 0.28
		);

		sky_color = mix(sky_color, cloud_color, mask * 0.96);

		// Более тонкий, высоко расположенный слой добавляет глубину.
		vec3 high_p = dir * (frequency * 1.65)
				+ wind * 1.25
				+ vec3(21.7, 9.2, -14.6);
		float high_noise = cloud_fbm3(high_p);
		float wisps = smoothstep(0.61, 0.75, high_noise);
		wisps *= cloud_detail * cloud_amount * 0.28;
		wisps *= smoothstep(0.10, 0.48, elevation);

		vec3 wisp_color = mix(
			cloud_light_color.rgb * 0.82,
			sunset_glow_color.rgb * 0.90,
			sunset_f * 0.60
		);
		sky_color = mix(sky_color, wisp_color, wisps);
	}

	// Диск рисуется поверх облаков.
	float sun_disc = smoothstep(0.99972, 0.99988, sun_dot);
	sky_color += sun_light * sun_disc * 2.0 * sun_visibility;

	if (elevation < 0.0) {
		sky_color = mix(
			ground_color.rgb,
			sky_color,
			smoothstep(-horizon_softness, 0.0, elevation)
		);
	}

	float luma = dot(sky_color, vec3(0.2126, 0.7152, 0.0722));
	sky_color = mix(vec3(luma), sky_color, color_saturation);
	sky_color *= color_exposure;

	COLOR = ps1_posterize(
		sky_color,
		color_levels,
		dither_strength,
		dither_px
	);
}