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


// Точка на горизонтальной плоскости слоя, в которую упирается луч взгляда.
// Именно это и убирает «купол»: у горизонта точка уезжает далеко вперёд,
// ячейки сплющиваются, и облака читаются объёмом над головой, а не узором
// на сфере, приклеенной к камере.
vec2 cloud_plane_point(vec3 dir, float height_m, vec2 wind_dir, float speed) {
	vec2 ground = dir.xz * (height_m / max(dir.y, 0.035));
	return ground + wind_dir * (TIME * speed);
}


// Плотность слоя в точке плоскости (метры по земле). Две-три октавы
// дешёвого 2D-шума: форма, «кучевость» и мелкая рвань кромки.
float cloud_layer_density(vec2 p, float billow) {
	// Медленная «жизнь» формы: даже в почти полный штиль облако не застывает
	// картинкой — оно перетекает само в себя.
	vec2 evolve = vec2(TIME * 0.02, -TIME * 0.012);
	vec2 q = p / max(cloud_cell_size * max(cloud_scale, 0.2), 60.0) + evolve;
	// Доменное искажение: сетка шума перестаёт читаться «клеткой», а форма —
	// повторяться через ячейку. Именно оно убирает регулярный шов на стыке
	// тайлов и делает кромку живой, а не нарисованной по линейке.
	vec2 warp = vec2(
		value_noise(q * 0.62 + vec2(17.3, -4.1)),
		value_noise(q * 0.62 + vec2(-8.7, 21.4))
	) - 0.5;
	q += warp * (0.55 + 0.85 * billow);
	float base = value_noise_fbm(q);
	float mid = value_noise(q * 2.7 + vec2(11.3, 5.1));
	float density = base + (mid - 0.5) * mix(0.08, 0.22, billow) * cloud_detail;
	if (cloud_quality > 0.55) {
		float fine = value_noise(q * 7.3 + vec2(-3.7, 9.4));
		density += (fine - 0.5) * 0.12 * cloud_detail * billow;
	}
	// Кучевые: контраст тянется, появляются плотные ядра и просветы.
	density = mix(density, smoothstep(0.28, 0.72, density), billow * 0.55);
	return clamp(density, 0.0, 1.0);
}


// Рост облака вверх: та же масса, но точка плоскости на 22 % выше. Разница
// плотностей — это толщина: где облако растёт, у него есть светлый верх и
// плотный низ, а не плоское пятно. Одна лишняя выборка шума.
float cloud_layer_rise(vec2 p, float billow) {
	return cloud_layer_density(p * 1.22, billow);
}


// Маска слоя: порог по количеству облаков и жёсткость кромки.
float cloud_layer_mask(float density, float coverage, float billow) {
	float threshold = mix(0.82, 0.14, coverage);
	float sharp = clamp((cloud_sharpness - 0.2) / 2.8, 0.0, 1.0);
	float edge = mix(0.30, 0.035, sharp) * mix(1.7, 0.8, billow);
	return smoothstep(threshold - edge, threshold + edge, density);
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

	// «Таяние»: у горизонта облако не обрывается кромкой — оно переходит в
	// цвет тумана, поэтому стык неба и края карты остаётся безшовным.
	float melt = clamp(
		max(haze_mix, 1.0 - smoothstep(0.0, 0.20, elevation)),
		0.0,
		1.0
	);
	// Плотность верхней пелены нужна и нижнему слою: там, где пелена уже
	// закрыла небо, кучевые не должны лезть поверх и спорить с ней.
	float high_layer_mask = 0.0;
	// А плотность кучевых нужна диску солнца: иначе он «прожигает» облако
	// насквозь и висит поверх него плоской наклейкой.
	float low_layer_mask = 0.0;

	// deg_to_rad() есть только в GDScript: в шейдере считаем сами.
	float wind_rad = cloud_wind_angle * 0.017453292519943295;
	vec2 wind_dir = vec2(cos(wind_rad), sin(wind_rad));
	float billow = clamp(cloud_type, 0.0, 1.0);
	float sunlit = smoothstep(-0.15, 0.25, sun_height);

	// Направление «к солнцу» по земле: по нему сэмплируем слой ещё раз и
	// получаем самозатенение — верх облака светлый, низ плотный и тёмный.
	vec2 toward_sun = normalize(sun_dir.xz + vec2(0.0001, 0.0001));
	vec2 sun_offset = toward_sun
			* max(cloud_cell_size * max(cloud_scale, 0.2), 60.0)
			* mix(0.35, 0.75, billow);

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
	cloud_lit *= mix(vec3(0.42), vec3(1.0), sunlit);

	// --- верхняя пелена: своя высота, свой ветер, мягкая кромка ------------
	if (cloud_high_amount > 0.001 && elevation > 0.0) {
		vec2 high_p = cloud_plane_point(
			dir,
			cloud_high_height,
			wind_dir,
			cloud_high_speed
		);
		float high_d = cloud_layer_density(high_p, billow * 0.55);
		float high_mask = cloud_layer_mask(
			high_d,
			clamp(cloud_high_amount * cloud_quality, 0.0, 1.0),
			0.25
		);
		high_mask *= smoothstep(0.004, 0.17, elevation) * 0.55;
		high_layer_mask = high_mask;
		if (high_mask > 0.001) {
			vec3 high_color = mix(
				cloud_lit * 0.86,
				cloud_dark * 1.35,
				0.35
			);
			high_color = mix(high_color, haze_tinted, melt);
			sky_color = mix(sky_color, high_color, high_mask);
		}
	}

	// --- перистые: тонкие штрихи, вытянутые по ветру -----------------------
	if (cirrus_amount > 0.001 && elevation > 0.05) {
		vec2 cirrus_ground = cloud_plane_point(
			dir,
			cloud_high_height * 1.75,
			wind_dir,
			cloud_high_speed * 1.3
		);
		vec2 perp = vec2(-wind_dir.y, wind_dir.x);
		vec2 stretched = vec2(
			dot(cirrus_ground, wind_dir) * 0.22,
			dot(cirrus_ground, perp) * 1.35
		) / max(cloud_cell_size * 2.4, 120.0);
		float cirrus = value_noise_fbm(stretched + vec2(31.7, -8.3));
		float cirrus_mask = smoothstep(0.55, 0.78, cirrus);
		cirrus_mask *= cirrus_amount * 0.4;
		cirrus_mask *= smoothstep(0.05, 0.32, elevation);
		if (cirrus_mask > 0.001) {
			vec3 cirrus_color = mix(cloud_lit * 0.92, haze_tinted, melt);
			sky_color = mix(sky_color, cirrus_color, cirrus_mask);
		}
	}

	// --- нижний слой: главные облака, форма из погоды ----------------------
	if (cloud_amount > 0.001 && elevation > 0.0) {
		float coverage = clamp(cloud_amount, 0.0, 1.0);
		vec2 low_p = cloud_plane_point(
			dir,
			cloud_base_height,
			wind_dir,
			cloud_wind_speed
		);

		float low_density = cloud_layer_density(low_p, billow);
		float mask = cloud_layer_mask(low_density, coverage, billow);
		// У горизонта слой не обрывается по высоте, а растворяется в дымке:
		// широкая полоса вместо резкой линии «вот тут облака кончились».
		mask *= smoothstep(0.002, mix(0.07, 0.18, coverage), elevation);

		if (mask > 0.001) {
			float shadow_density = cloud_layer_density(low_p + sun_offset, billow);
			float self_shadow = clamp(
				(shadow_density - low_density) * 2.4 + 0.5,
				0.0,
				1.0
			);
			// Толщина: 1 — плотный низ без роста вверх, 0 — рыхлая светлая
			// кромка. На слабых устройствах лишнюю выборку не делаем.
			float rise_density = low_density;
			if (cloud_quality > 0.55) {
				rise_density = cloud_layer_rise(low_p, billow);
			}
			float thickness = clamp(
				(low_density - rise_density) * 2.2 + 0.45,
				0.0,
				1.0
			);
			float core = smoothstep(0.15, 0.85, mask);
			// Свет: верх и кромка светлее, плотный низ темнее. Раньше вся
			// ставка была на самозатенение, и кучевые читались плоскими
			// пятнами — теперь у них есть видимый объём.
			float lighting = clamp(
				0.15
				+ (1.0 - thickness) * 0.55
				+ self_shadow * (1.0 - cloud_shadow_strength * 0.60) * 0.34
				+ core * 0.12
				+ sunlit * 0.10,
				0.0,
				1.0
			);
			vec3 cloud_color = mix(cloud_dark, cloud_lit, lighting);
			// Серебристая кромка: тонкий край против солнца светится.
			float lining = pow(clamp(1.0 - thickness, 0.0, 1.0), 2.0)
					* pow(sun_dot, 3.0) * sunlit * core;
			cloud_color += cloud_lit * lining * 0.20;
			// Дальние облака тоже съедает дымка — перспектива читается.
			cloud_color = mix(cloud_color, haze_tinted, melt * 0.85);
			// Слой не спорит с верхней пеленой: где она плотная, низ тише,
			// иначе на небе двоится вторая, более резкая пелена.
			mask *= 1.0 - high_layer_mask * 0.45;
			mask = clamp(mask, 0.0, 1.0);
			low_layer_mask = mask;
			sky_color = mix(sky_color, cloud_color, mask * 0.95);
		}
	}

	// Диск рисуется поверх облаков.
	float sun_disc = smoothstep(0.99972, 0.99988, sun_dot);
	sky_color += sun_light * sun_disc * 2.0 * sun_visibility * cloud_occlusion
			* (1.0 - low_layer_mask * 0.85);

	if (elevation < 0.0) {
		// Ниже горизонта цвет не «стена земли», а тот же горизонт, плавно
		// уходящий в тон тумана: стык неба и края карты не виден.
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

	COLOR = ps1_posterize(
		sky_color,
		color_levels,
		dither_strength,
		dither_px
	);
}
