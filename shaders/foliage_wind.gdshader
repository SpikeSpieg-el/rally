shader_type spatial;
// alpha_scissor — невалидный render_mode в Godot 4: вырезание по альфе
// включается самим заданием ALPHA_SCISSOR_THRESHOLD в fragment().
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

// Ветер для травы, листвы, флагов и баннеров: качаются ТОЛЬКО вершины,
// поэтому миллионы стеблей почти ничего не стоят. Подсветка «навылет»
// добавляет листве сочности и отделяет её от фона.
//
// Вес качания берётся из UV.y (0 — корень, 1 — верхушка). Если меш
// развернут иначе — включите use_vertex_weight и раскрасьте вершины:
// COLOR.r = 1 у верхушки, 0 у корня.
//
// alpha_cutoff = 0 — обычный непрозрачный материал (флаги, баннеры);
// alpha_cutoff = 0.3..0.5 — вырезание по альфе для травяных карточек.
// Цена: вершина — синусы, фрагмент — 1 выборка альбедо (+эмиссия).

uniform sampler2D albedo_texture : source_color, repeat_enable, filter_linear_mipmap;
uniform float alpha_cutoff : hint_range(0.0, 1.0) = 0.0;
uniform bool use_vertex_weight = false;
uniform vec2 wind_direction = vec2(1.0, 0.35);
uniform float wind_speed : hint_range(0.0, 6.0) = 1.4;
uniform float wind_strength : hint_range(0.0, 0.6) = 0.12;
uniform float gust_amount : hint_range(0.0, 1.0) = 0.55;
// Масштаб «пачки»: на каком расстоянии фаза ветра повторяется.
uniform float sway_scale : hint_range(0.05, 4.0) = 0.8;
uniform float translucency : hint_range(0.0, 2.0) = 0.6;
uniform vec3 sun_color : source_color = vec3(1.0, 0.9, 0.55);
uniform vec3 sun_direction = vec3(0.4, 0.75, 0.5);

void vertex() {
	float weight = use_vertex_weight ? COLOR.r : UV.y;
	// Фаза от мировой позиции: соседние кустики качаются не хором.
	// Смещение задаётся в локальных осях — для мирово-выровненных чанков
	// (трава, кусты, флаги на столбах) это совпадает с мировыми.
	vec3 world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float phase = TIME * wind_speed + world.x * 0.35 * sway_scale + world.z * 0.27 * sway_scale;
	float sway = sin(phase) + 0.55 * sin(phase * 2.13 + 1.7);
	// Порывы медленным «дыханием» наезжают на постоянный ветер.
	float gust = 1.0 - gust_amount * 0.5 * (1.0 + sin(TIME * wind_speed * 0.23 + world.x * 0.02));
	vec2 dir = normalize(wind_direction);
	float amp = wind_strength * weight * max(gust, 0.15);
	VERTEX.x += dir.x * sway * amp;
	VERTEX.z += dir.y * sway * amp;
	// Лёгкое приседание: верхушки не «улетают», а гнутся.
	VERTEX.y -= abs(sway) * amp * 0.25;
}

void fragment() {
	vec4 tex = texture(albedo_texture, UV);
	ALBEDO = tex.rgb;
	if (alpha_cutoff > 0.0) {
		ALPHA = tex.a * COLOR.a;
		ALPHA_SCISSOR_THRESHOLD = alpha_cutoff;
	} else {
		ALPHA = 1.0;
	}

	// Свет сквозь лист: когда солнце за растением, кромки наливаются цветом.
	vec3 sun_view = normalize((VIEW_MATRIX * vec4(sun_direction, 0.0)).xyz);
	float through = max(dot(-normalize(NORMAL), sun_view), 0.0);
	EMISSION = sun_color * through * translucency * tex.rgb;
}
