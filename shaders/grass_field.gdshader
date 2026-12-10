shader_type spatial;
render_mode cull_disabled, diffuse_lambert, specular_disabled;

#include "res://shaders/ps1_vertex.gdshaderinc"
#include "res://shaders/ps1_common.gdshaderinc"

// Травяной ковёр на холмах за обстановкой трассы.
//
// Зачем отдельный шейдер, а не foliage_wind.gdshader: у пропсов травы карточки
// стоят маленькими кустиками вдоль дороги, а здесь — плотное поле на сотни
// метров. Ему нужны три вещи, которых у пропсов нет:
//   1) ветер бежит ВОЛНОЙ по миру: фаза берётся от мировой позиции, поэтому
//      соседние кустики качаются не хором и по полю идут полосы;
//   2) высота и цвет каждого кустика свои (INSTANCE_CUSTOM), иначе поле
//      читается обоями;
//   3) колея от машины: недавний путь машины приходит массивом точек, трава
//      вдоль него ложится на землю и медленно распрямляется.
//
// Ветер, влага и снег — те же величины, что у погоды трассы (RallyWeatherConfig),
// поэтому дождь, штиль и зима меняют поле без единого дополнительного вызова.
//
// Вес качания берётся из COLOR.r вершины, а не из UV: поле запекает в цвет
// вершины нормализованную высоту (0 у корня, 1 у верхушки), поэтому ЛЮБАЯ
// сцена-объект — карточки, цветы, камень — гнётся ровно так, как нужно, без
// каких-либо соглашений по развёртке.
//
// Два режима, один материал на вид:
//   * встроенный кустик (tint_gradient = 1, crop_texture = 1): текстура
//     режется по кадру uv_rect и красится палитрой «корень → верхушка»;
//   * сцена-объект (tint_gradient = 0, crop_texture = 0): альбедо из самой
//     сцены (albedo_modulate), альфа — её же (use_scissor повторяет альфа-
//     вырезание исходного материала).

// Точки недавнего пути машины: (x, z, сила приминания, радиус). Массив без
// значений по умолчанию — иначе Godot не скомпилирует шейдер (см.
// tools/check_project.py, check_shader_arrays).
//
// Размер — литералом: шейдерный компилятор не обязан понимать ни макрос, ни
// const в размере массива. Совпадение с GrassField.TRAIL_MAX сверяет
// check_project.py (SHADER_ARRAY_PAIRS), а не глаз.

varying float v_weight;
varying float v_hue;
varying float v_press;
varying float v_fade;

uniform sampler2D albedo_texture : source_color, repeat_enable, filter_nearest_mipmap, hint_default_white;
// Кадр текстуры: в файле пучок нарисован широким «блином» с большими полями.
// Берём только сам пучок (x0, y_верх, x1, y_низ), иначе карточка читается
// приплюснутым кустом. У объектов из сцен crop_texture = false — UV сцены
// используются как есть.
uniform vec4 uv_rect = vec4(0.02, 0.18, 0.98, 0.80);
uniform bool crop_texture = true;
uniform float alpha_cutoff : hint_range(0.0, 0.95) = 0.35;
// Вырезание по альфе: у сцен с прозрачным фоном — как у их материалов,
// у непрозрачных (камень, сухая ветка) — выключено.
uniform bool use_scissor = true;
// Множитель альбедо: у встроенного кустика — белый, у сцены — её цвет.
uniform vec3 albedo_modulate : source_color = vec3(1.0, 1.0, 1.0);
// 1 — палитра «корень → верхушка» поверх текстуры (встроенный кустик),
// 0 — альбедо сцены как есть (объекты заполнения).
uniform float tint_gradient : hint_range(0.0, 1.0) = 1.0;
// Цвет поля: у корня темнее, верхушки светлее и желтее. Палитра подобрана под
// землю трассы: трава должна читаться поверхностью, а не светлыми пятнами.
uniform vec3 base_color : source_color = vec3(0.11, 0.16, 0.08);
uniform vec3 tip_color : source_color = vec3(0.26, 0.34, 0.15);
// Сухие пятна: доля кустиков, ушедших в этот цвет.
uniform vec3 dry_color : source_color = vec3(0.30, 0.28, 0.16);
uniform float color_variation : hint_range(0.0, 1.0) = 0.25;
uniform float color_levels : hint_range(2.0, 32.0) = 8.0;

// Ветер. Направление в мировых XZ, сила — в метрах наклона верхушки.
uniform vec2 wind_direction = vec2(1.0, 0.35);
uniform float wind_speed : hint_range(0.0, 6.0) = 1.6;
uniform float wind_strength : hint_range(0.0, 2.0) = 0.30;
uniform float gust_amount : hint_range(0.0, 1.0) = 0.55;
// Насколько крупные полосы ветра: меньше — шире волна по полю.
uniform float wave_scale : hint_range(0.01, 1.0) = 0.09;

// Колея от машины.
uniform vec4 car_trail[5];
uniform float car_trail_count = 0.0;
uniform float press_strength : hint_range(0.0, 2.0) = 1.0;
uniform float press_height : hint_range(0.0, 1.5) = 0.55;

// Погода: влага пригибает и темнит, снег присыпает верхушки.
uniform float wetness : hint_range(0.0, 1.0) = 0.0;
uniform float snow_cover : hint_range(0.0, 1.0) = 0.0;
uniform vec3 snow_color : source_color = vec3(0.84, 0.88, 0.93);
// Свет сквозь лист: верхушки светятся на просвет, не зависят от нормали.
// Немного: на ночных трассах яркая кайма превращает поле в светящиеся шапки.
uniform float translucency : hint_range(0.0, 1.0) = 0.12;
uniform vec3 sun_color : source_color = vec3(1.0, 0.93, 0.72);
// Поле не «толкает» нормаль к небу целиком — иначе трава одного цвета.
uniform float up_normal_bias : hint_range(0.0, 1.0) = 0.82;

// Дальний план: кустик вырезается альфой, а не гаснет прозрачностью.
uniform float far_fade_start : hint_range(0.0, 400.0) = 90.0;
uniform float far_fade_end : hint_range(0.0, 400.0) = 150.0;

// PS1: привязка вершин к пиксельной сетке экрана.
uniform float vertex_snap : hint_range(0.0, 1.0) = 0.0;
uniform float resolution_y : hint_range(60.0, 720.0) = 270.0;

// Расстояние от точки до отрезка ab в плоскости XZ, параметр t — 0..1.
float trail_distance(vec2 p, vec2 a, vec2 b, out float t) {
	vec2 ab = b - a;
	t = clamp(dot(p - a, ab) / max(dot(ab, ab), 0.000001), 0.0, 1.0);
	return length(p - (a + ab * t));
}

void vertex() {
	// COLOR.r у корня = 0, у верхушки = 1 (поле запекает туда
	// нормализованную высоту): корень стоит на месте, гнётся верхушка.
	float weight = clamp(COLOR.r, 0.0, 1.0);
	float phase = INSTANCE_CUSTOM.x;
	float kind = INSTANCE_CUSTOM.y;
	v_weight = weight;
	v_hue = INSTANCE_CUSTOM.w;

	vec3 world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	// Поворот экземпляра — только вокруг Y, поэтому мировое смещение можно
	// вернуть в локальные оси двумя скалярными произведениями. Обратная
	// матрица на каждую вершину поля не нужна (и заметно дороже).
	vec3 axis_x = normalize(MODEL_MATRIX[0].xyz);
	vec3 axis_z = normalize(MODEL_MATRIX[2].xyz);
	float inst_scale = max(length(MODEL_MATRIX[0].xyz), 0.0001);

	vec2 wind_dir = normalize(wind_direction + vec2(0.0001));
	// Волна ветра: фаза от мировой позиции, поэтому по полю идут полосы.
	float travel = dot(world.xz, wind_dir) * wave_scale - TIME * wind_speed;
	float wave = sin(travel) * 0.62 + sin(travel * 2.27 + 1.7 + phase * TAU) * 0.38;
	// Порывы: медленное «дыхание» поверх ровного ветра.
	float gust = 1.0 - gust_amount * 0.5 * (1.0 + sin(TIME * wind_speed * 0.21 + phase * 2.0));
	float bend = wind_strength * max(gust, 0.15) * (0.62 + 0.5 * wave) * weight * (0.72 + 0.56 * kind);
	vec2 offset = wind_dir * bend;

	// Колея: путь машины — ломаная из точек (x, z, сила, радиус). Приминаем
	// только то, что рядом, и разводим траву в стороны от колеи.
	float press = 0.0;
	vec2 press_dir = vec2(0.0, 0.0);
	if (car_trail_count >= 2.0) {
		// 4 отрезка между 5 точками (массив выше).
		for (int i = 0; i < 4; i++) {
			if (float(i + 1) >= car_trail_count) {
				break;
			}
			vec4 a = car_trail[i];
			vec4 b = car_trail[i + 1];
			float t;
			float d = trail_distance(world.xz, a.xy, b.xy, t);
			float radius = max(mix(a.w, b.w, t), 0.05);
			if (d >= radius) {
				continue;
			}
			float strength = mix(a.z, b.z, t);
			float hit = (1.0 - smoothstep(radius * 0.45, radius, d)) * strength;
			if (hit > press) {
				press = hit;
				press_dir = normalize(world.xz - (a.xy + (b.xy - a.xy) * t) + vec2(0.0001));
			}
		}
	}
	press = clamp(press, 0.0, 1.0) * press_strength;
	v_press = clamp(press, 0.0, 1.0);

	// Примятая трава ложится вниз и разъезжается в стороны; влага пригибает
	// всё поле, но слабее.
	float drop = press * press_height * weight * weight
		+ abs(wave) * bend * 0.22
		+ wetness * weight * weight * 0.10;
	offset += press_dir * press * press_height * 0.45;

	float local_dx = dot(axis_x.xz, offset) / inst_scale;
	float local_dz = dot(axis_z.xz, offset) / inst_scale;
	VERTEX.x += local_dx;
	VERTEX.z += local_dz;
	VERTEX.y -= drop / inst_scale;

	// Нормаль почти к небу: поле ловит свет как земля, а не как ширма.
	NORMAL = normalize(mix(NORMAL, vec3(0.0, 1.0, 0.0), up_normal_bias));

	// Дальний план: кустик вырезается альфой, а не гаснет полупрозрачным.
	float cam_dist = distance(INV_VIEW_MATRIX[3].xyz, world);
	v_fade = clamp((far_fade_end - cam_dist) / max(far_fade_end - far_fade_start, 0.01), 0.0, 1.0);

	// Привязка к пиксельной сетке — только для основной камеры.
	vec4 clip = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	bool main_camera = distance(INV_VIEW_MATRIX[3].xyz, MAIN_CAM_INV_VIEW_MATRIX[3].xyz) < 0.01;
	POSITION = ps1_snap_vertex(clip, VIEWPORT_SIZE, resolution_y, main_camera ? vertex_snap : 0.0);
}

void fragment() {
	vec2 raw_uv = UV;
	vec2 tex_uv = crop_texture
		? vec2(mix(uv_rect.x, uv_rect.z, raw_uv.x), mix(uv_rect.w, uv_rect.y, raw_uv.y))
		: raw_uv;
	vec4 tex = texture(albedo_texture, tex_uv);
	// Два режима цвета: палитра поверх текстуры (встроенный кустик) или
	// альбедо сцены как есть (объекты заполнения).
	vec3 gradient_albedo = mix(base_color, tip_color, smoothstep(0.08, 1.0, v_weight));
	gradient_albedo = mix(gradient_albedo, dry_color, v_hue * color_variation);
	gradient_albedo *= 0.72 + 0.52 * tex.rgb;
	vec3 object_albedo = tex.rgb * albedo_modulate;
	// У объектов сухость — лёгкое высушивание, а не перекраска.
	object_albedo *= 1.0 - v_hue * color_variation * 0.30;
	vec3 albedo = mix(object_albedo, gradient_albedo, tint_gradient);
	// Влага: трава темнее и «жирнее»; снег присыпает тем сильнее, чем выше.
	albedo *= mix(1.0, 0.76, wetness);
	albedo = mix(albedo, snow_color, clamp(snow_cover * (0.30 + 0.70 * v_weight), 0.0, 1.0));
	// Примятая трава чуть светлее: она лежит и лучше ловит свет.
	albedo *= 1.0 + 0.12 * v_press;

	ALBEDO = ps1_posterize(albedo, color_levels, 0.0, floor(FRAGCOORD.xy));
	if (use_scissor) {
		// Альфа — силуэт кустика из текстуры: она же и режется по порогу.
		ALPHA = tex.a;
		// Дальний кустик вырезается целиком: без прозрачности не нужна сортировка.
		ALPHA_SCISSOR_THRESHOLD = mix(0.999, alpha_cutoff, v_fade);
	} else {
		ALPHA = 1.0;
		if (v_fade <= 0.01) {
			discard;
		}
	}

	// Свет сквозь лист: светятся верхушки, а не весь кустик.
	float rim = smoothstep(0.5, 1.0, v_weight);
	EMISSION = albedo * sun_color * translucency * rim;
}
