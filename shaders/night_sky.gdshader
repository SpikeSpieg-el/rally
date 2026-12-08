shader_type sky;
render_mode use_debanding;

// Ночное небо. Луна следует за направленным источником света, поэтому
// направление теней и положение светила всегда совпадают. Параметры
// задаются ресурсом трассы.
//
// Само небо — не две заливки «верх/низ»: у горизонта мягкая полоса свечения,
// через зенит идёт Млечный путь, звёзды разного размера и температуры, у луны
// широкий ореол, а по небу медленно ползут подсвеченные луной облака. Всё это
// тихое: ночь должна оставаться тёмной, её задача — не мешать дороге.
uniform vec4 sky_top_color : source_color = vec4(0.008, 0.016, 0.045, 1.0);
uniform vec4 sky_horizon_color : source_color = vec4(0.055, 0.085, 0.145, 1.0);
uniform float star_intensity : hint_range(0.0, 2.0) = 0.85;

// Млечный путь: слабая полоса поперёк неба, чтобы зенит не был пустым.
uniform vec4 milky_way_color : source_color = vec4(0.42, 0.52, 0.82, 1.0);
uniform float milky_way_strength : hint_range(0.0, 1.0) = 0.28;
// Ночные облака на горизонтальной плоскости: те же правила, что у дневных
// (перспектива у горизонта), но цвет — тёмный, с подсветкой от луны.
uniform vec4 night_cloud_color : source_color = vec4(0.035, 0.045, 0.075, 1.0);
uniform float night_cloud_amount : hint_range(0.0, 1.0) = 0.22;
uniform float night_cloud_height : hint_range(200.0, 5000.0) = 1400.0;
uniform float night_cloud_scale : hint_range(200.0, 5000.0) = 1600.0;
uniform float night_cloud_speed : hint_range(0.0, 40.0) = 3.0;
uniform vec2 night_cloud_wind = vec2(0.8, 0.6);


float hash_2d(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}


float value_noise(vec2 p) {
	vec2 cell = floor(p);
	vec2 local = fract(p);
	vec2 blend = local * local * local * (local * (local * 6.0 - 15.0) + 10.0);
	return mix(
		mix(hash_2d(cell), hash_2d(cell + vec2(1.0, 0.0)), blend.x),
		mix(
			hash_2d(cell + vec2(0.0, 1.0)),
			hash_2d(cell + vec2(1.0, 1.0)),
			blend.x
		),
		blend.y
	);
}


float value_noise_fbm(vec2 p) {
	float sum = 0.0;
	float amp = 0.5;
	float norm = 0.0;
	for (int i = 0; i < 3; i++) {
		sum += amp * value_noise(p);
		norm += amp;
		p = vec2(p.x * 0.80 - p.y * 0.60, p.x * 0.60 + p.y * 0.80) * 2.05
				+ vec2(17.3, 9.1);
		amp *= 0.5;
	}
	return sum / norm;
}


// Слой звёзд на развёртке грани куба: без сжатия у зенита и обрезки краёв.
vec3 star_layer(vec2 cube_uv, float face_id, float scale, float threshold) {
	vec2 star_uv = cube_uv * scale + vec2(face_id * 37.0, face_id * 19.0);
	vec2 cell = floor(star_uv);
	float seed = hash_2d(cell);
	if (seed < threshold) {
		return vec3(0.0);
	}
	vec2 offset = mix(
		vec2(0.18),
		vec2(0.82),
		vec2(hash_2d(cell + 11.3), hash_2d(cell + 39.7))
	);
	float dist = length(fract(star_uv) - offset);
	float size = mix(0.025, 0.065, hash_2d(cell + 5.1));
	float core = 1.0 - smoothstep(size, size * 3.0, dist);
	float brightness = (0.45 + 0.95 * hash_2d(cell + 7.7)) * core;
	vec3 tint = mix(
		vec3(1.0, 0.84, 0.68),
		vec3(0.74, 0.86, 1.0),
		hash_2d(cell + 3.1)
	);
	return tint * brightness;
}


float cloud_density(vec2 q, float detail_lod) {
	vec2 evolve = vec2(TIME * 0.015, -TIME * 0.01);
	vec2 p = q + evolve;
	vec2 warp = vec2(
		value_noise(p * 0.63 + vec2(13.7, -6.1)),
		value_noise(p * 0.63 + vec2(-4.9, 19.3))
	) - 0.5;
	p += warp * 0.50;
	float base = value_noise_fbm(p);
	float fine = value_noise(p * 3.4 + vec2(5.3, -2.7));
	return clamp(
		mix(base, fine, 0.24 * detail_lod),
		0.0,
		1.0
	);
}


void sky() {
	vec3 eye_dir = normalize(EYEDIR);
	// Направление на луну: без света в сцене normalize(0) дал бы NaN.
	vec3 moon_dir = LIGHT0_ENABLED
			? normalize(LIGHT0_DIRECTION)
			: vec3(0.0, 1.0, 0.0);
	float elevation = max(eye_dir.y, 0.0);

	// Градиент быстрее уходит в тёмный верх, чтобы горизонт не засвечивал всё небо.
	float gradient = pow(smoothstep(0.0, 0.45, elevation), 0.78);
	vec3 sky_color = mix(sky_horizon_color.rgb, sky_top_color.rgb, gradient);
	sky_color += sky_horizon_color.rgb * exp(-elevation / 0.075) * 0.06;
	if (eye_dir.y < 0.0) {
		float sink = smoothstep(-0.18, 0.0, eye_dir.y);
		sky_color = mix(sky_horizon_color.rgb * 0.16, sky_color, sink);
	}

	// Млечный путь в собственном ортогональном базисе с лёгкой пылевой прожилкой.
	vec3 mw_normal = normalize(vec3(0.52, 0.30, 0.80));
	vec3 mw_tangent = normalize(cross(vec3(0.0, 1.0, 0.0), mw_normal));
	vec3 mw_bitangent = cross(mw_normal, mw_tangent);
	float mw_across = dot(eye_dir, mw_normal);
	float mw_along = atan(dot(eye_dir, mw_tangent), dot(eye_dir, mw_bitangent));
	float band = 1.0 - smoothstep(0.01, 0.24, abs(mw_across));
	vec2 mw_uv = vec2(mw_along * 2.2, mw_across * 6.0);
	float mw_noise = value_noise_fbm(mw_uv);
	float dust_lane = 1.0 - (1.0 - smoothstep(0.0, 0.08, abs(mw_across)))
			* value_noise(mw_uv * 2.4 + 11.7) * 0.65;
	float milky_way = band * smoothstep(0.40, 0.88, mw_noise)
			* dust_lane * milky_way_strength;
	milky_way *= smoothstep(0.03, 0.28, elevation);
	sky_color = mix(sky_color, milky_way_color.rgb, milky_way * 0.11);

	// Ночные облака: тёмный слой, приглушающий звёзды и Млечный путь за собой.
	float cloud_mask = 0.0;
	vec3 cloud_color = night_cloud_color.rgb;
	if (!AT_CUBEMAP_PASS && night_cloud_amount > 0.001 && eye_dir.y > 0.0) {
		float scale_m = max(night_cloud_scale, 1.0);
		vec2 plane = POSITION.xz
				+ eye_dir.xz * (night_cloud_height / max(eye_dir.y, 0.06));
		vec2 q = (plane + night_cloud_wind * (TIME * night_cloud_speed))
				/ scale_m;
		float detail_lod = smoothstep(0.02, 0.22, elevation);
		float density = cloud_density(q, detail_lod);
		float horizon_fade = smoothstep(0.01, 0.16, eye_dir.y);
		float shape = smoothstep(
			mix(0.68, 0.34, night_cloud_amount),
			mix(0.88, 0.60, night_cloud_amount),
			density
		);
		float opacity = mix(0.28, 0.88, night_cloud_amount)
				* smoothstep(0.0, 0.08, night_cloud_amount);
		cloud_mask = clamp(shape * opacity * horizon_fade, 0.0, 1.0);

		if (cloud_mask > 0.001) {
			vec2 toward_moon = normalize(moon_dir.xz + vec2(0.0001, 0.0001));
			float shadow_d = cloud_density(
				q + toward_moon * 0.16,
				detail_lod
			);
			float moon_slope = clamp(
				(density - shadow_d) * 3.0 + 0.5,
				0.0,
				1.0
			);
			float moon_visible = smoothstep(-0.08, 0.12, moon_dir.y);
			float moon_scatter = pow(max(dot(moon_dir, eye_dir), 0.0), 5.0);
			float rim = moon_slope * 0.35 + moon_scatter * 0.65;
			cloud_color = night_cloud_color.rgb
					* (0.42 + 0.55 * rim * moon_visible);
			cloud_color += LIGHT0_COLOR * moon_scatter * moon_slope
					* moon_visible * 0.022;
			cloud_color = mix(
				cloud_color,
				sky_color,
				(1.0 - horizon_fade) * 0.75
			);
		}
	}

	// Редкие неподвижные звёзды разного размера и температуры. Не добавляем их
	// в радианс-кубмап, чтобы отдельные пиксели не давали шумные отражения.
	if (!AT_CUBEMAP_PASS && eye_dir.y > 0.0 && star_intensity > 0.001) {
		vec3 ad = abs(eye_dir);
		vec2 cube_uv;
		float face_id;
		if (ad.x >= ad.y && ad.x >= ad.z) {
			cube_uv = eye_dir.yz / ad.x;
			face_id = (eye_dir.x > 0.0) ? 1.0 : 2.0;
		} else if (ad.y >= ad.z) {
			cube_uv = eye_dir.xz / ad.y;
			face_id = (eye_dir.y > 0.0) ? 3.0 : 4.0;
		} else {
			cube_uv = eye_dir.xy / ad.z;
			face_id = (eye_dir.z > 0.0) ? 5.0 : 6.0;
		}

		vec3 stars = star_layer(cube_uv, face_id, 95.0, 0.992)
				+ star_layer(cube_uv, face_id + 6.0, 175.0, 0.990) * 0.45;
		float star_fade = smoothstep(0.04, 0.24, eye_dir.y) * star_intensity;
		float cloud_hide = 1.0 - clamp(cloud_mask * 2.4, 0.0, 0.96);
		float moon_glare = LIGHT0_ENABLED
				? (1.0 - smoothstep(0.96, 0.9985, dot(moon_dir, eye_dir)) * 0.85)
				: 1.0;
		sky_color += stars * star_fade * cloud_hide * moon_glare;
	}

	if (cloud_mask > 0.001) {
		sky_color = mix(sky_color, cloud_color, cloud_mask);
	}

	if (LIGHT0_ENABLED) {
		float moon_dot = dot(moon_dir, eye_dir);
		float moon_above = smoothstep(-0.05, 0.03, moon_dir.y)
				* smoothstep(-0.08, 0.03, eye_dir.y);
		// Компактный ореол: не заливает половину ночного неба дымкой.
		float wide = pow(max(moon_dot, 0.0), 42.0) * 0.022
				* (1.0 - cloud_mask * 0.50);
		float halo = pow(max(moon_dot, 0.0), 400.0) * 0.075
				* (1.0 - cloud_mask * 0.78);
		float disc = smoothstep(0.99965, 0.99980, moon_dot)
				* (1.0 - cloud_mask * 0.90);
		float lunar_detail = mix(
			0.86,
			1.0,
			value_noise(eye_dir.xy * 180.0 + eye_dir.z * 90.0)
		);
		sky_color += LIGHT0_COLOR
				* (wide + halo + disc * 1.05 * lunar_detail) * moon_above;
	}

	COLOR = sky_color;
}