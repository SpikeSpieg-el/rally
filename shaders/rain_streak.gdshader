shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, specular_disabled;

// Дождь-струя: квад частицы билбордится не «в лоб» камере, а вдоль
// относительного направления капли (rain_dir) — на скорости машины штрихи
// сносятся назад и вытягиваются (stretch), а не висят вертикальным полотном.
// Направление и вытяжку каждый кадр считает rally_stage._update_rain_streak():
// rain_dir = нормаль(падение + ветер − скорость машины).
// unshaded — как и раньше: дождь не читает свет (PS1-плоский цвет), ночью
// его гасит цвет погоды, а не сцена.
uniform vec4 rain_color : source_color = vec4(0.70, 0.79, 0.90, 0.38);
uniform vec3 rain_dir = vec3(0.0, -1.0, 0.0);
uniform float stretch : hint_range(1.0, 3.5) = 1.0;

void vertex() {
	// Центр квада — позиция частицы из MODEL_MATRIX.
	vec3 center = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	vec3 to_cam = INV_VIEW_MATRIX[3].xyz - center;
	float cam_len = length(to_cam);
	to_cam = cam_len > 0.001 ? to_cam / cam_len : vec3(0.0, 0.0, 1.0);
	// Ось струи, спроецированная на экранную плоскость: капля не смотрит
	// в камеру, иначе наклон на скорости был бы не виден (глубина съедается).
	vec3 axis = rain_dir - to_cam * dot(rain_dir, to_cam);
	float axis_len = length(axis);
	axis = axis_len > 0.001 ? axis / axis_len : vec3(0.0, 1.0, 0.0);
	vec3 side = cross(to_cam, axis);
	float side_len = length(side);
	side = side_len > 0.001 ? side / side_len : vec3(1.0, 0.0, 0.0);
	// Масштаб частицы (scale_min/max) лежит в длинах столбцов MODEL_MATRIX.
	// Пересобираем MODELVIEW вручную — как gravel_spray, но с чужой осью.
	float sx = length(MODEL_MATRIX[0].xyz);
	float sy = length(MODEL_MATRIX[1].xyz);
	float sz = length(MODEL_MATRIX[2].xyz);
	MODELVIEW_MATRIX = mat4(
		vec4((VIEW_MATRIX * vec4(side, 0.0)).xyz * sx, 0.0),
		vec4((VIEW_MATRIX * vec4(axis, 0.0)).xyz * sy * stretch, 0.0),
		vec4((VIEW_MATRIX * vec4(to_cam, 0.0)).xyz * sz, 0.0),
		vec4((VIEW_MATRIX * vec4(center, 1.0)).xyz, 1.0)
	);
}

void fragment() {
	ALBEDO = rain_color.rgb;
	ALPHA = rain_color.a;
}
