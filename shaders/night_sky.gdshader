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
uniform vec4 sky_top_color : source_color = vec4(0.025, 0.045, 0.105, 1.0);
uniform vec4 sky_horizon_color : source_color = vec4(0.13, 0.19, 0.29, 1.0);
uniform float star_intensity : hint_range(0.0, 2.0) = 0.8;

// Млечный путь: слабая полоса поперёк неба, чтобы зенит не был пустым.
uniform vec4 milky_way_color : source_color = vec4(0.52, 0.60, 0.86, 1.0);
uniform float milky_way_strength : hint_range(0.0, 1.0) = 0.35;
// Ночные облака на горизонтальной плоскости: те же правила, что у дневных
// (перспектива у горизонта), но цвет — тёмный, с подсветкой от луны.
uniform vec4 night_cloud_color : source_color = vec4(0.11, 0.13, 0.19, 1.0);
uniform float night_cloud_amount : hint_range(0.0, 1.0) = 0.22;
uniform float night_cloud_height : hint_range(200.0, 5000.0) = 1400.0;
uniform float night_cloud_scale : hint_range(200.0, 5000.0) = 1600.0;
uniform float night_cloud_speed : hint_range(0.0, 40.0) = 3.0;
uniform vec2 night_cloud_wind = vec2(0.8, 0.6);

float hash_2d(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float value_noise(vec2 p) {
	vec2 cell = floor(p);
	vec2 local = fract(p);
	vec2 blend = local * local * (3.0 - 2.0 * local);
	return mix(
		mix(hash_2d(cell), hash_2d(cell + vec2(1.0, 0.0)), blend.x),
		mix(hash_2d(cell + vec2(0.0, 1.0)), hash_2d(cell + vec2(1.0, 1.0)), blend.x),
		blend.y
	);
}

float value_noise_fbm(vec2 p) {
	return value_noise(p) * 0.62 + value_noise(p * 2.13 + 17.0) * 0.38;
}

void sky() {
	vec3 eye_dir = normalize(EYEDIR);
	// Направление на луну: без света в сцене normalize(0) дал бы NaN.
	vec3 moon_dir = LIGHT0_ENABLED ? normalize(LIGHT0_DIRECTION) : vec3(0.0, 1.0, 0.0);
	float elevation = max(eye_dir.y, 0.0);

	// Градиент с мягкой полосой свечения у земли: без неё небо читается
	// плоской заливкой, а стык с чёрным горизонтом виден линией.
	float gradient = pow(smoothstep(0.0, 0.62, elevation), 0.85);
	vec3 sky_color = mix(sky_horizon_color.rgb, sky_top_color.rgb, gradient);
	sky_color += sky_horizon_color.rgb * exp(-elevation / 0.11) * 0.16;
	if (eye_dir.y < 0.0) {
		sky_color = sky_horizon_color.rgb * 0.24;
	}

	// Млечный путь: полоса вокруг наклонной оси плюс шум по ней. Считается в
	// угловых координатах, поэтому не растягивается у горизонта.
	float band = 1.0 - smoothstep(0.02, 0.34, abs(dot(eye_dir, normalize(vec3(0.52, 0.30, 0.80)))));
	float band_uv = value_noise_fbm(eye_dir.xz * 5.0 + vec2(0.0, eye_dir.y * 3.0));
	float milky_way = band * smoothstep(0.32, 0.86, band_uv) * milky_way_strength;
	milky_way *= smoothstep(0.02, 0.26, elevation);
	sky_color = mix(sky_color, milky_way_color.rgb, milky_way * 0.35);

	// Редкие неподвижные звёзды разного размера и температуры. Не добавляем их
	// в радианс-кубмап, чтобы отдельные пиксели не давали шумные отражения.
	if (!AT_CUBEMAP_PASS && eye_dir.y > 0.0) {
		vec2 star_uv = SKY_COORDS * vec2(360.0, 180.0);
		vec2 cell = floor(star_uv);
		float seed = hash_2d(cell);
		vec2 offset = vec2(hash_2d(cell + 11.3), hash_2d(cell + 39.7));
		float distance_to_star = length(fract(star_uv) - offset);
		float size = mix(0.02, 0.055, hash_2d(cell + 5.1));
		float star = step(0.9935, seed) * (1.0 - smoothstep(size, size * 3.4, distance_to_star));
		star *= 0.55 + 0.9 * hash_2d(cell + 7.7);
		star *= smoothstep(0.04, 0.24, eye_dir.y) * star_intensity;
		vec3 star_tint = mix(vec3(1.0, 0.83, 0.68), vec3(0.74, 0.85, 1.0), hash_2d(cell + 3.1));
		sky_color += star_tint * star;
	}

	// Ночные облака: медленный дрейф по горизонтальной плоскости. Слой тусклый,
	// но именно он даёт небу глубину — на нём видно, что небо не пустое.
	float cloud_dim = 0.0;
	if (!AT_CUBEMAP_PASS && night_cloud_amount > 0.001 && eye_dir.y > 0.0) {
		vec2 plane = eye_dir.xz * (night_cloud_height / max(eye_dir.y, 0.06));
		vec2 q = (plane + night_cloud_wind * (TIME * night_cloud_speed)) / max(night_cloud_scale, 1.0);
		vec2 warp = vec2(
			value_noise(q * 0.63 + vec2(13.7, -6.1)),
			value_noise(q * 0.63 + vec2(-4.9, 19.3))
		) - 0.5;
		q += warp * 0.55;
		float density = value_noise_fbm(q) * 0.7 + value_noise(q * 3.4 + vec2(5.3, -2.7)) * 0.3;
		float mask = smoothstep(0.54, 0.78, density) * night_cloud_amount;
		mask *= smoothstep(0.01, 0.14, eye_dir.y);
		if (mask > 0.001) {
			// Луна серебрит кромку: облако не чёрное пятно, а подсвеченный бок.
			float moon_light = pow(max(dot(moon_dir, eye_dir), 0.0), 3.0);
			vec3 cloud = night_cloud_color.rgb * (0.72 + 0.85 * moon_light);
			sky_color = mix(sky_color, cloud, clamp(mask, 0.0, 1.0));
			cloud_dim = clamp(mask, 0.0, 1.0);
		}
	}

	if (LIGHT0_ENABLED && eye_dir.y > 0.0) {
		float moon_dot = dot(moon_dir, eye_dir);
		// Широкий ореол — мягкий свет вокруг луны; узкий — само свечение.
		float wide = pow(max(moon_dot, 0.0), 18.0) * 0.09;
		float halo = pow(max(moon_dot, 0.0), 350.0) * 0.12;
		float disc = smoothstep(0.99965, 0.99980, moon_dot);
		sky_color += LIGHT0_COLOR * (wide + halo + disc * 1.25) * (1.0 - cloud_dim * 0.85);
	}
	COLOR = sky_color;
}
