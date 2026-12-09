shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

#include "res://shaders/ps1_vertex.gdshaderinc"
#include "res://shaders/ps1_common.gdshaderinc"

// Травяной пучок для пропсов grass2/grass3 — оптимизирован для MultiMesh.
// Основа — foliage_wind, но с разбросом по высоте/габаритам, вариацией
// по мировому хешу и приминанием от машины. Одна выборка альбедо,
// альфа режется (без сортировки), ветер считается в вершине.

uniform sampler2D albedo_texture : source_color, repeat_enable, filter_nearest_mipmap;
uniform float alpha_cutoff : hint_range(0.0, 1.0) = 0.35;
// Палитра как у поля — чтобы вписывалась в окружение, а не неон
uniform vec3 base_color : source_color = vec3(0.13, 0.19, 0.09);
uniform vec3 tip_color : source_color = vec3(0.29, 0.38, 0.16);
uniform vec3 dry_color : source_color = vec3(0.31, 0.28, 0.14);
uniform float color_variation : hint_range(0.0, 1.0) = 0.32;
uniform vec2 wind_direction = vec2(1.0, 0.35);
uniform float wind_speed : hint_range(0.0, 6.0) = 1.6;
uniform float wind_strength : hint_range(0.0, 0.8) = 0.32;
uniform float gust_amount : hint_range(0.0, 1.0) = 0.55;
uniform float sway_scale : hint_range(0.05, 4.0) = 0.85;
uniform float translucency : hint_range(0.0, 2.0) = 0.45;
uniform vec3 sun_color : source_color = vec3(1.0, 0.9, 0.55);
uniform vec3 sun_direction = vec3(0.4, 0.75, 0.5);
// Машина
uniform vec3 car_position = vec3(0.0, -9999.0, 0.0);
uniform float car_radius : hint_range(0.0, 12.0) = 3.2;
uniform float car_strength : hint_range(0.0, 2.0) = 0.9;
// Вариация и PS1
uniform float vertex_snap : hint_range(0.0, 1.0) = 0.15;
uniform float resolution_y : hint_range(60.0, 720.0) = 270.0;
uniform float backlight_levels : hint_range(2.0, 8.0) = 3.0;
uniform float color_levels : hint_range(2.0, 32.0) = 8.0;

void vertex() {
	float weight = UV.y;
	// Корень у QuadMesh может быть слегка смещён, но UV.y=0 остаётся внизу.
	weight = clamp(weight, 0.0, 1.0);
	// вес на изгиб — квадратичный, чтобы корень почти не гнулся
	float bend_w = weight * weight;

	vec3 world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	// Хеш по мировым координатам — даёт разный фазовый сдвиг у соседей,
	// иначе поле качается «хором» и видно копипасту.
	float h = fract(sin(dot(world.xz, vec2(12.9898, 78.233))) * 43758.5453);
	// Также немного разного масштаба по высоте уже есть в INSTANCE scale,
	// но добавим лёгкую случайность амплитуды.
	float amp_jitter = 0.72 + 0.56 * h;

	float phase = TIME * wind_speed + world.x * 0.33 * sway_scale + world.z * 0.27 * sway_scale + h * 6.28318;
	float sway = sin(phase) * 0.62 + 0.55 * sin(phase * 2.17 + 1.7 + h * 2.0);
	float gust = 1.0 - gust_amount * 0.5 * (1.0 + sin(TIME * wind_speed * 0.21 + h * 6.28318));
	vec2 dir = normalize(wind_direction + vec2(0.0001));
	float amp = wind_strength * bend_w * max(gust, 0.18) * amp_jitter;

	vec2 off = dir * sway * amp;
	float drop = abs(sway) * amp * 0.22;

	// Приминание от машины — простая радиальная зона, трава разъезжается в стороны
	vec2 to_car = world.xz - car_position.xz;
	float dist = length(to_car);
	float press = 0.0;
	vec2 press_dir = vec2(0.0);
	if (dist < car_radius) {
		// smoothstep 0..radius -> 1..0
		float t = 1.0 - smoothstep(0.0, car_radius, dist);
		press = t * car_strength;
		press_dir = normalize(to_car + vec2(0.0001));
		off += press_dir * press * 0.52 * weight;
		drop += press * 0.65 * bend_w;
		// лёгкий дополнительный наклон от ветра машины
		amp *= (1.0 - press * 0.4);
	}

	VERTEX.x += off.x;
	VERTEX.z += off.y;
	VERTEX.y -= drop;

	vec4 clip = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	bool main_camera = distance(INV_VIEW_MATRIX[3].xyz, MAIN_CAM_INV_VIEW_MATRIX[3].xyz) < 0.01;
	POSITION = ps1_snap_vertex(clip, VIEWPORT_SIZE, resolution_y, main_camera ? vertex_snap : 0.0);
}

void fragment() {
	vec4 tex = texture(albedo_texture, UV);
	// Вместо прямого tex.rgb (ярко-неон) — палитра поля: тёмный корень → светлый верх
	// + примесь сухой травы и текстуры (чтобы оба вида grass2/3 читались, но вписывались)
	float h = fract(sin(dot(UV * 13.7, vec2(12.3, 78.2))) * 43758.5);
	float is_tip = smoothstep(0.12, 1.0, UV.y);
	vec3 pal = mix(base_color, tip_color, is_tip);
	pal = mix(pal, dry_color, h * color_variation * 0.55);
	// Текстура модулирует, а не ведёт цвет: убирает неон, оставляет форму пучка
	vec3 albedo = pal * (0.65 + 0.55 * tex.rgb);
	albedo = ps1_posterize(albedo, color_levels, 0.0, floor(FRAGCOORD.xy));
	// Шейд от MultiMesh (0.78..1.0) — яркость/тень от окружения
	albedo *= COLOR.rgb;

	ALBEDO = albedo;
	if (alpha_cutoff > 0.0) {
		ALPHA = tex.a * COLOR.a;
		ALPHA_SCISSOR_THRESHOLD = alpha_cutoff;
	} else {
		ALPHA = 1.0;
	}
	vec3 sun_view = normalize((VIEW_MATRIX * vec4(sun_direction, 0.0)).xyz);
	float through = max(dot(-normalize(NORMAL), sun_view), 0.0);
	float lit = clamp(floor(through * backlight_levels) / max(backlight_levels - 1.0, 1.0), 0.0, 1.0);
	EMISSION = sun_color * lit * translucency * albedo;
}
