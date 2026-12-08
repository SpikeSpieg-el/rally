// Низкий поверхностный покров — часть материала земли, не отдельные
// billboard-растения. Одна текстурная выборка вместо огромного количества
// прозрачных карточек и обновления чанков каждый кадр.
uniform sampler2D grass_cover_texture : source_color, repeat_enable, filter_nearest_mipmap, hint_default_white;
uniform vec3 grass_cover_tint : source_color = vec3(0.94, 0.98, 0.86);
uniform float grass_cover_amount : hint_range(0.0, 1.0) = 0.0;
uniform float grass_cover_uv_scale : hint_range(0.01, 1.0) = 0.12;
uniform float grass_cover_patchiness : hint_range(0.0, 1.0) = 0.72;


// Маска остаётся привязанной к ландшафту: меньше у полотна и плеча,
// минимальна на каменных откосах, а крупные пятна берутся из уже
// рассчитанного шума материала земли.
float grass_cover_mask(float road_influence, float rock_amount, float slope, float patch_noise) {
	float road_fade = smoothstep(0.16, 0.84, road_influence);
	float slope_fade = 1.0 - smoothstep(0.42, 0.78, slope);
	float patch = smoothstep(0.18, 0.82, patch_noise);
	float patch_density = mix(0.82, 0.34 + patch * 0.66, grass_cover_patchiness);
	return grass_cover_amount * road_fade * (1.0 - clamp(rock_amount, 0.0, 1.0))
		* slope_fade * patch_density;
}
