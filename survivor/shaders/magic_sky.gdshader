shader_type sky;
render_mode use_debanding;

// Ночное магическое небо: градиент, звёзды, полярное сияние
// и большая луна с ореолом. Цвета — под пять школ магии.

uniform vec4 sky_top_color : source_color = vec4(0.01, 0.02, 0.07, 1.0);
uniform vec4 sky_horizon_color : source_color = vec4(0.10, 0.07, 0.20, 1.0);
uniform vec4 aurora_color : source_color = vec4(0.35, 0.85, 0.65, 1.0);
uniform float aurora_strength : hint_range(0.0, 1.0) = 0.55;
uniform float star_intensity : hint_range(0.0, 2.0) = 1.0;

float hash_2d(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float value_noise(vec2 p) {
	vec2 cell = floor(p);
	vec2 local = fract(p);
	vec2 blend = local * local * (3.0 - 2.0 * local);
	return mix(
		mix(hash_2d(cell), hash_2d(cell + vec2(1.0, 0.0)), blend.x),
		mix(hash_2d(cell + vec2(0.0, 1.0)), hash_2d(cell + vec2(1.0, 1.0)), blend.x),
		blend.y);
}

void sky() {
	vec3 eye_dir = normalize(EYEDIR);
	float elevation = max(eye_dir.y, 0.0);
	float gradient = pow(smoothstep(0.0, 0.5, elevation), 0.8);
	vec3 col = mix(sky_horizon_color.rgb, sky_top_color.rgb, gradient);
	col += sky_horizon_color.rgb * exp(-elevation / 0.08) * 0.10;

	// Звёзды на развёртке грани куба.
	if (eye_dir.y > 0.0) {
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
		vec2 star_uv = cube_uv * 90.0 + vec2(face_id * 37.0, face_id * 19.0);
		vec2 cell = floor(star_uv);
		float seed = hash_2d(cell);
		if (seed > 0.985) {
			vec2 offset = mix(vec2(0.2), vec2(0.8),
				vec2(hash_2d(cell + 11.3), hash_2d(cell + 39.7)));
			float dist = length(fract(star_uv) - offset);
			float core = 1.0 - smoothstep(0.03, 0.10, dist);
			float bright = (0.5 + 0.9 * hash_2d(cell + 7.7)) * core;
			vec3 tint = mix(vec3(1.0, 0.85, 0.7), vec3(0.75, 0.85, 1.0),
				hash_2d(cell + 3.1));
			col += tint * bright * star_intensity
				* smoothstep(0.04, 0.25, eye_dir.y);
		}
	}

	// Полярное сияние: медленные волны поперёк неба.
	if (aurora_strength > 0.001 && eye_dir.y > 0.02) {
		float az = atan(eye_dir.x, eye_dir.z);
		float band = sin(az * 2.0 + TIME * 0.05) * 0.5 + 0.5;
		float curtain = value_noise(vec2(az * 3.0 + TIME * 0.03, elevation * 6.0));
		float shape = smoothstep(0.35, 0.75, curtain)
			* smoothstep(0.02, 0.20, elevation)
			* (1.0 - smoothstep(0.45, 0.85, elevation));
		vec3 aurora = mix(aurora_color.rgb, vec3(0.5, 0.4, 1.0), band);
		col += aurora * shape * aurora_strength * 0.35;
	}

	// Луна с ореолом.
	vec3 moon_dir = normalize(vec3(0.35, 0.55, -0.75));
	float moon_dot = dot(moon_dir, eye_dir);
	float halo = pow(max(moon_dot, 0.0), 60.0) * 0.10;
	float disc = smoothstep(0.9993, 0.9997, moon_dot);
	col += vec3(0.9, 0.92, 1.0) * (halo + disc * 1.2);

	COLOR = col;
}
