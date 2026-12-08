shader_type sky;

// Небо дня и заката. Купола здесь больше нет: облака живут на ПЛОСКОСТЯХ
// настоящей высоты (нижний слой, верхняя пелена и перистые), поэтому у
// горизонта они сгущаются и сплющиваются перспективой, а при езде слой
// «уезжает» вместе с миром, а не висит наклейкой на камере. Погода двигает
// форму (пелена ↔ кучевые), высоту, ветер, дымку — см. RallyWeatherConfig.
//
// Второй слой задачи — горизонт: широкая дымка того же цвета, что туман
// сцены, съедает резкую линию «земля–небо», из-за которой на небольших
// картах были видны обрубленные края рельефа.
#include "res://shaders/ps1_common.gdshaderinc"
#include "res://shaders/noise_common.gdshaderinc"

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
// Цвет дымки у горизонта. Этап ставит сюда цвет тумана своей погоды, чтобы
// край земли растворялся в том же тоне, что и дальний туман.
uniform vec4 haze_color : source_color =
		vec4(0.62, 0.70, 0.80, 1.0);

uniform float sunset_amount : hint_range(0.0, 1.0) = 1.0;
uniform float sun_size : hint_range(0.9, 30.0) = 14.0;
uniform float sun_glow : hint_range(0.0, 3.0) = 1.1;

// --- облака: количество, форма, высота, ветер -----------------------------
// cloud_amount — «сколько неба закрыто» (0 — ясно, 1 — сплошной навес).
uniform float cloud_amount : hint_range(0.0, 1.0) = 0.55;
// Размер облачной ячейки: больше — крупнее формы.
uniform float cloud_scale : hint_range(0.2, 4.0) = 1.0;
// Детализация кромки (0 — мягкие пятна, 1 — рваные края).
uniform float cloud_detail : hint_range(0.0, 1.0) = 0.68;
uniform float cloud_shadow_strength : hint_range(0.0, 1.0) = 0.62;
// 0 — слоистая пелена (пасмурно), 1 — кучевые «барашки» с плотными ядрами.
uniform float cloud_type : hint_range(0.0, 1.0) = 0.6;
// Жёсткость кромки: 0.2 — дымка, 3 — рваный край по пикселям.
uniform float cloud_sharpness : hint_range(0.2, 3.0) = 1.0;
// Размер одной облачной «ячейки» в метрах и высота нижнего слоя.
uniform float cloud_cell_size : hint_range(60.0, 1500.0) = 380.0;
uniform float cloud_base_height : hint_range(150.0, 4000.0) = 950.0;
// Азимут ветра (градусы) и скорость дрейфа, м/с.
uniform float cloud_wind_angle : hint_range(0.0, 360.0) = 55.0;
uniform float cloud_wind_speed : hint_range(0.0, 40.0) = 6.0;
// Верхняя тонкая пелена и перистые: у них своя высота и свой ветер.
uniform float cloud_high_amount : hint_range(0.0, 1.0) = 0.32;
uniform float cloud_high_height : hint_range(500.0, 7000.0) = 2600.0;
uniform float cloud_high_speed : hint_range(0.0, 80.0) = 13.0;
uniform float cirrus_amount : hint_range(0.0, 1.0) = 0.35;
// Качество: web/mobile ставят 0.4 — небо дешевеет на одну октаву.
uniform float cloud_quality : hint_range(0.0, 1.0) = 1.0;

// --- дымка горизонта ------------------------------------------------------
uniform float haze_amount : hint_range(0.0, 1.0) = 0.35;
uniform float haze_height : hint_range(0.01, 0.6) = 0.12;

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


// Устойчивый хеш без sin() — одинаково работает на отрицательных координатах
// и на всех видеодрайверах.
float sky_hash21(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}


// C2-гладкий 2D-шум (квинтик): исключает квадратную сетку и изломы при
// доменном искажении и вычислении самозатенения.
float sky_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);

	float a = sky_hash21(i);
	float b = sky_hash21(i + vec2(1.0, 0.0));
	float c = sky_hash21(i + vec2(0.0, 1.0));
	float d = sky_hash21(i + vec2(1.0, 1.0));

	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}


// FBM с поворотом каждой октавы — облака не выстраиваются в квадратную сетку.
float sky_fbm(vec2 p, float quality) {
	float sum = 0.0;
	float amp = 0.5;
	float norm = 0.0;
	int octaves = (quality > 0.55) ? 4 : 3;
	for (int i = 0; i < octaves; i++) {
		sum += amp * sky_noise(p);
		norm += amp;
		p = vec2(p.x * 0.80 - p.y * 0.60, p.x * 0.60 + p.y * 0.80) * 2.03
				+ vec2(19.1, 7.7);
		amp *= 0.5;
	}
	return sum / norm;
}


// Точка на горизонтальной плоскости слоя с учётом мировой позиции камеры:
// при езде облака остаются в мире, а у горизонта сгущаются перспективой.
vec2 cloud_plane_point(
		vec3 dir,
		vec2 world_xz,
		float height_m,
		vec2 wind_dir,
		float speed
) {
	vec2 ground = world_xz + dir.xz * (height_m / max(dir.y, 0.035));
	return ground + wind_dir * (TIME * speed);
}


// Плотность слоя в точке плоскости (метры по земле). detail_lod гасит мелкие
// октавы у самого горизонта, убирая пиксельное «кипение» на дальних облаках.
float cloud_layer_density(
		vec2 p,
		float billow,
		float detail_lod,
		float quality
) {
	vec2 evolve = vec2(TIME * 0.02, -TIME * 0.012);
	vec2 q = p / max(cloud_cell_size * max(cloud_scale, 0.2), 60.0) + evolve;
	// Плавное доменное искажение убирает регулярность без резких сдвигов.
	vec2 warp = vec2(
		sky_noise(q * 0.62 + vec2(17.3, -4.1)),
		sky_noise(q * 0.62 + vec2(-8.7, 21.4))
	) - 0.5;
	q += warp * (0.45 + 0.65 * billow);
	float base = sky_fbm(q, quality);
	float mid = sky_noise(q * 2.7 + vec2(11.3, 5.1));
	float density = base
			+ (mid - 0.5) * mix(0.08, 0.20, billow) * cloud_detail * detail_lod;
	if (detail_lod > 0.15 && quality > 0.55) {
		float fine = sky_noise(q * 7.3 + vec2(-3.7, 9.4));
		density += (fine - 0.5) * 0.10 * cloud_detail * billow * detail_lod;
	}
	// Кучевые: контраст тянется, появляются плотные ядра и просветы.
	density = mix(density, smoothstep(0.28, 0.72, density), billow * 0.55);
	return clamp(density, 0.0, 1.0);
}


// Маска слоя: порог по количеству облаков и жёсткость кромки, без скачков у
// 0.0 и с гарантированным сплошным навесом у 1.0.
float cloud_layer_mask(float density, float coverage, float billow) {
	float sharp = clamp((cloud_sharpness - 0.2) / 2.8, 0.0, 1.0);
	float edge = mix(0.28, 0.035, sharp) * mix(1.6, 0.8, billow);
	float threshold = mix(0.86 + edge * 0.45, 0.12 - edge * 0.45, coverage);
	float mask = smoothstep(threshold - edge, threshold + edge, density);
	mask *= smoothstep(0.0, 0.06, coverage);
	return mix(mask, 1.0, smoothstep(0.94, 1.0, coverage));
}


void sky() {
	vec3 eye_dir = normalize(EYEDIR);

	float resolution = max(sky_resolution, 1.0);
	vec3 snapped_dir =
			normalize(floor(eye_dir * resolution + 0.5) / resolution);
	vec3 dir = normalize(mix(eye_dir, snapped_dir, pixelation));

	// Проекция по главной оси: равномерная сетка дизеринга во всех 360°,
	// без горизонтальных полос при взгляде вдоль X и без полюса в зените.
	vec3 ad = abs(dir);
	vec2 dither_uv = (ad.x > ad.y && ad.x > ad.z) ? dir.yz / max(ad.x, 0.0001)
			: (ad.y > ad.z ? dir.xz / max(ad.y, 0.0001)
					: dir.xy / max(ad.z, 0.0001));
	vec2 dither_px = floor(dither_uv * max(resolution, 64.0) * 2.0);

	// В проходе отражений экономим октавы и отключаем дизеринг.
	float eff_quality = AT_CUBEMAP_PASS ? min(cloud_quality, 0.4) : cloud_quality;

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

	// Сплошной навес прячет и солнце: в пасмурную погоду диск не «прожигает»
	// облака, а в ясную виден полностью.
	float cloud_occlusion = 1.0 - clamp(cloud_amount, 0.0, 1.0) * 0.7;
	sky_color += sun_light * halo * sun_visibility * cloud_occlusion;
	sky_color += sunset_glow_color.rgb
			* pow(sun_dot, 7.0) * sunset_f * 0.12 * cloud_occlusion;

	// --- дымка у горизонта -------------------------------------------------
	// Одна широкая полоса вместо резкой линии: небо у самой земли почти
	// сливается с дальним туманом, и край карты не читается «обрубком».
	float haze_band = exp(-max(elevation, 0.0) / max(haze_height, 0.001));
	float haze_mix = clamp(haze_amount * haze_band, 0.0, 1.0);
	vec3 haze_tinted = mix(
		haze_color.rgb,
		sunset_glow_color.rgb,
		sunset_f * 0.55
	);
	sky_color = mix(sky_color, haze_tinted, haze_mix * 0.85);

	float high_layer_mask = 0.0;
	float cirrus_layer_mask = 0.0;
	float low_layer_mask = 0.0;

	// deg_to_rad() есть только в GDScript: в шейдере считаем сами.
	float wind_rad = cloud_wind_angle * 0.017453292519943295;
	vec2 wind_dir = vec2(cos(wind_rad), sin(wind_rad));
	float billow = clamp(cloud_type, 0.0, 1.0);
	float sunlit = smoothstep(-0.15, 0.25, sun_height);
	float detail_lod = smoothstep(0.02, 0.24, elevation);
	float cell_m = max(cloud_cell_size * max(cloud_scale, 0.2), 60.0);

	// Направление «к солнцу» по земле: чем ниже солнце, тем длиннее сдвиг.
	vec2 toward_sun = normalize(sun_dir.xz + vec2(0.0001, 0.0001));
	vec2 sun_offset = toward_sun
			* cell_m
			* mix(0.10, 0.22, billow)
			* mix(1.35, 0.75, clamp(sun_height, 0.0, 1.0));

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
	float dusk_dim = mix(0.28, 1.0, daylight);
	cloud_dark *= mix(0.38, 1.0, daylight);
	cloud_lit *= mix(vec3(0.42), vec3(1.0), sunlit) * dusk_dim;

	// --- верхняя пелена: своя высота, свой ветер, мягкая кромка ------------
	if (cloud_high_amount > 0.001 && elevation > 0.0) {
		vec2 high_p = cloud_plane_point(
			dir,
			POSITION.xz,
			cloud_high_height,
			wind_dir,
			cloud_high_speed
		);
		float high_d = cloud_layer_density(
			high_p,
			billow * 0.55,
			detail_lod * 0.7,
			eff_quality
		);
		float high_mask = cloud_layer_mask(
			high_d,
			clamp(cloud_high_amount, 0.0, 1.0),
			0.25
		);
		float high_fade = smoothstep(0.004, 0.17, elevation);
		high_mask *= high_fade * 0.55;
		high_layer_mask = high_mask;
		if (high_mask > 0.001) {
			float high_glow = pow(sun_dot, 4.0) * sunlit * 0.22;
			vec3 high_color = mix(
				cloud_lit * 0.90,
				cloud_dark * 1.25,
				clamp(0.25 + high_d * 0.35 - high_glow, 0.0, 1.0)
			);
			high_color += sun_light * high_glow * sun_visibility * 0.18;
			float high_distant = clamp(
				max(haze_mix * 0.85, (1.0 - high_fade) * 0.55),
				0.0,
				1.0
			);
			high_color = mix(high_color, sky_color, high_distant * 0.85);
			sky_color = mix(sky_color, high_color, high_mask);
		}
	}

	// --- перистые: тонкие штрихи, вытянутые по ветру -----------------------
	if (cirrus_amount > 0.001 && elevation > 0.03) {
		vec2 cirrus_ground = cloud_plane_point(
			dir,
			POSITION.xz,
			cloud_high_height * 1.75,
			wind_dir,
			cloud_high_speed * 1.3
		);
		vec2 perp = vec2(-wind_dir.y, wind_dir.x);
		vec2 stretched = vec2(
			dot(cirrus_ground, wind_dir) * 0.22,
			dot(cirrus_ground, perp) * 1.35
		) / max(cloud_cell_size * 2.4, 120.0);
		float streak_warp = sky_noise(stretched * 0.65 + vec2(4.2, 13.7));
		stretched.y += (streak_warp - 0.5) * 0.65;
		float cirrus = sky_fbm(stretched + vec2(31.7, -8.3), eff_quality);
		float cirrus_mask = smoothstep(0.54, 0.78, cirrus);
		float cirrus_fade = smoothstep(0.03, 0.30, elevation);
		cirrus_mask *= cirrus_amount * 0.42 * cirrus_fade;
		cirrus_layer_mask = cirrus_mask;
		if (cirrus_mask > 0.001) {
			vec3 cirrus_color = mix(
				cloud_lit * 0.94,
				sun_light,
				pow(sun_dot, 5.0) * sunlit * 0.25
			);
			cirrus_color = mix(cirrus_color, sky_color, haze_mix * 0.75);
			sky_color = mix(sky_color, cirrus_color, cirrus_mask);
		}
	}

	// --- нижний слой: главные облака, форма из погоды ----------------------
	if (cloud_amount > 0.001 && elevation > 0.0) {
		float coverage = clamp(cloud_amount, 0.0, 1.0);
		vec2 low_p = cloud_plane_point(
			dir,
			POSITION.xz,
			cloud_base_height,
			wind_dir,
			cloud_wind_speed
		);

		float low_density = cloud_layer_density(
			low_p,
			billow,
			detail_lod,
			eff_quality
		);
		float mask = cloud_layer_mask(low_density, coverage, billow);
		// У горизонта слой не обрывается по высоте, а растворяется в дымке.
		float horizon_fade = smoothstep(
			0.002,
			mix(0.08, 0.18, coverage),
			elevation
		);
		mask *= horizon_fade;

		if (mask > 0.001) {
			float shadow_density = cloud_layer_density(
				low_p + sun_offset,
				billow,
				detail_lod,
				eff_quality
			);
			// Светлее сторона, откуда к солнцу плотность убывает (нет заслона).
			float self_shadow = clamp(
				(low_density - shadow_density) * 3.0 + 0.5,
				0.0,
				1.0
			);

			// Толщина ядра + ограниченный параллакс вдоль луча (без скачков у
			// зенита и горизонта).
			float core_depth = smoothstep(0.32, 0.84, low_density);
			float thickness = core_depth;
			if (eff_quality > 0.55) {
				vec2 view_horiz = dir.xz / max(length(dir.xz), 0.15);
				float parallax_m = min(
					cloud_base_height * 0.14 / max(dir.y, 0.12),
					cell_m * 0.32
				) * (1.0 - dir.y * 0.6);
				float rise_density = cloud_layer_density(
					low_p + view_horiz * parallax_m,
					billow,
					detail_lod,
					eff_quality
				);
				float rise_diff = clamp(
					(low_density - rise_density) * 2.4 + 0.35,
					0.0,
					1.0
				);
				thickness = mix(core_depth, rise_diff, 0.55);
			}

			float shadow_factor = mix(0.18, 1.0, cloud_shadow_strength);
			float lighting = clamp(
				0.32
				+ (1.0 - thickness * shadow_factor) * 0.46
				+ (self_shadow - 0.5) * shadow_factor * 0.48
				+ sunlit * 0.10,
				0.0,
				1.0
			);
			vec3 cloud_color = mix(cloud_dark, cloud_lit, lighting);

			// Серебристая кромка: прямое рассеяние сильнее на полупрозрачных
			// краях облака со стороны солнца.
			float edge_band = mask * (1.0 - mask * 0.65);
			float forward_scatter = pow(sun_dot, 8.0) * 0.65
					+ pow(sun_dot, 2.5) * 0.35;
			float lining = edge_band * forward_scatter * sunlit * sun_visibility;
			cloud_color += mix(cloud_lit, sun_light, 0.4) * lining * 0.38;

			// Дальние облака растворяются в том же тоне, что небо и дымка.
			float distant_fade = clamp(
				max(haze_mix * 0.90, (1.0 - horizon_fade) * 0.65),
				0.0,
				1.0
			);
			vec3 distant_target = mix(sky_color, haze_tinted, haze_mix);
			cloud_color = mix(cloud_color, distant_target, distant_fade * 0.85);

			// Слой не спорит с верхней пеленой: где она плотная, низ тише.
			mask *= 1.0 - high_layer_mask * 0.45;
			mask = clamp(mask, 0.0, 1.0);
			low_layer_mask = mask;
			sky_color = mix(sky_color, cloud_color, mask * 0.95);
		}
	}

	// Диск солнца рисуется поверх, но гасится облаками и дымкой у горизонта.
	float sun_disc = smoothstep(0.99972, 0.99988, sun_dot);
	float disc_attenuation = (1.0 - low_layer_mask * 0.92)
			* (1.0 - high_layer_mask * 0.65)
			* (1.0 - cirrus_layer_mask * 0.25)
			* (1.0 - haze_mix * 0.78);
	sky_color += sun_light * sun_disc * 2.0 * sun_visibility
			* cloud_occlusion * disc_attenuation;

	if (elevation < 0.0) {
		// Ниже горизонта цвет плавно уходит в тон тумана: стык неба и края
		// карты не виден.
		vec3 far_ground = mix(
			ground_color.rgb,
			haze_tinted,
			clamp(haze_amount + 0.15, 0.0, 1.0)
		);
		float sink = smoothstep(
			-max(horizon_softness, haze_height),
			0.0,
			elevation
		);
		sky_color = mix(far_ground, sky_color, sink);
	}

	float luma = dot(sky_color, vec3(0.2126, 0.7152, 0.0722));
	sky_color = mix(vec3(luma), sky_color, color_saturation);
	sky_color *= color_exposure;

	if (AT_CUBEMAP_PASS) {
		COLOR = sky_color;
	} else {
		COLOR = ps1_posterize(
			sky_color,
			color_levels,
			dither_strength,
			dither_px
		);
	}
}