shader_type spatial;
render_mode specular_schlick_ggx;

#include "res://shaders/ps1_vertex.gdshaderinc"
#include "res://shaders/ground_cover.gdshaderinc"

// Цвет вершин: R — расстояние от дороги, G — скала, B — вариация.
// Туман применяется окружением ко всем объектам, а не только к земле.
uniform sampler2D ground_texture : source_color, repeat_enable, filter_nearest_mipmap;
uniform sampler2D rock_texture : source_color, repeat_enable, filter_nearest_mipmap;
uniform sampler2D ground_texture_smooth : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D rock_texture_smooth : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform bool ps1_textures = true;
uniform vec3 ground_color : source_color = vec3(0.10, 0.17, 0.07);
uniform vec3 ground_color_2 : source_color = vec3(0.21, 0.26, 0.11);
uniform vec3 road_edge_color : source_color = vec3(0.31, 0.25, 0.17);
uniform vec3 rock_color : source_color = vec3(0.29, 0.31, 0.32);
uniform float surface_roughness : hint_range(0.0, 1.0) = 0.97;
uniform float grain_scale : hint_range(0.1, 6.0) = 2.4;
uniform float flat_shading : hint_range(0.0, 1.0) = 1.0;
uniform float vertex_snap : hint_range(0.0, 1.0) = 0.0;
uniform float resolution_y : hint_range(180.0, 720.0) = 270.0;
// Погода: сырая земля темнее, снег ложится на пологие места.
uniform float wetness : hint_range(0.0, 1.0) = 0.0;
uniform float snow_cover : hint_range(0.0, 1.0) = 0.0;
// Настройки вида земли (RallyStageSettings / материал в инспекторе).
uniform float broad_scale : hint_range(0.001, 1.0) = 0.05;
uniform float ground_uv_scale : hint_range(0.01, 2.0) = 0.25;
uniform float rock_uv_scale : hint_range(0.01, 2.0) = 0.22;
uniform float shade_min : hint_range(0.0, 2.0) = 0.80;
uniform float shade_max : hint_range(0.0, 2.0) = 1.14;
uniform float ground_detail_base : hint_range(0.0, 2.0) = 0.65;
uniform float ground_detail_gain : hint_range(0.0, 3.0) = 1.5;
uniform float rock_detail_base : hint_range(0.0, 2.0) = 0.65;
uniform float rock_detail_gain : hint_range(0.0, 3.0) = 1.3;
uniform float shoulder_blend : hint_range(0.0, 1.0) = 0.3;
uniform float rock_slope_inner : hint_range(0.0, 1.0) = 0.55;
uniform float rock_slope_outer : hint_range(0.0, 1.0) = 0.85;
uniform float wet_darken : hint_range(0.0, 1.0) = 0.78;
uniform float snow_slope_inner : hint_range(0.0, 1.0) = 0.15;
uniform float snow_slope_outer : hint_range(0.0, 1.0) = 0.65;
uniform vec3 snow_color : source_color = vec3(0.88, 0.91, 0.96);
uniform float snow_roughness : hint_range(0.0, 1.0) = 0.62;
uniform float snow_specular : hint_range(0.0, 1.0) = 0.10;
uniform float wet_specular : hint_range(0.0, 1.0) = 0.42;
uniform float dry_specular : hint_range(0.0, 1.0) = 0.16;
// Карта пространственных биомов: RGB — цвет-множитель альбедо,
// A — сила окраски. Пишется сценой из пятен RallySceneryConfig;
// default_white — безопасный нейтральный вариант (albedo * white = albedo).
uniform sampler2D biome_map : filter_linear_mipmap_anisotropic, source_color, hint_default_white;
uniform float biome_map_extent : hint_range(64.0, 32768.0) = 6400.0;

varying vec3 world_pos;
varying vec3 world_normal;
varying vec4 vertex_info;

float hash_2d(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float value_noise(vec2 p) {
	vec2 cell = floor(p);
	vec2 local = fract(p);
	vec2 blend = local * local * (3.0 - 2.0 * local);
	float a = hash_2d(cell);
	float b = hash_2d(cell + vec2(1.0, 0.0));
	float c = hash_2d(cell + vec2(0.0, 1.0));
	float d = hash_2d(cell + vec2(1.0, 1.0));
	return mix(mix(a, b, blend.x), mix(c, d, blend.x), blend.y);
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
	vertex_info = COLOR;
	vec4 clip = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	// Проекции теней/отражений не квантуем — только изображение камеры.
	bool main_camera = distance(INV_VIEW_MATRIX[3].xyz, MAIN_CAM_INV_VIEW_MATRIX[3].xyz) < 0.01;
	POSITION = ps1_snap_vertex(clip, VIEWPORT_SIZE, resolution_y, main_camera ? vertex_snap : 0.0);
}

void fragment() {
	vec3 normal = normalize(world_normal);
	if (flat_shading > 0.5) {
		vec3 face = cross(dFdx(world_pos), dFdy(world_pos));
		if (dot(face, normal) < 0.0) {
			face = -face;
		}
		if (dot(face, face) > 0.00000001) {
			normal = normalize(face);
			// NORMAL в fragment находится в пространстве камеры. Раньше плоская
			// нормаль использовалась только для скал, но не для освещения.
			NORMAL = normalize(mat3(VIEW_MATRIX) * normal);
		}
	}
	float slope = clamp(1.0 - normal.y, 0.0, 1.0);
	float broad_noise = value_noise(world_pos.xz * broad_scale);
	float fine_noise = value_noise(world_pos.xz * grain_scale);

	vec3 ground = mix(ground_color, ground_color_2, broad_noise);
	ground *= mix(shade_min, shade_max, fine_noise);
	vec2 ground_uv = world_pos.xz * ground_uv_scale;
	vec3 ground_detail = ps1_textures ? texture(ground_texture, ground_uv).rgb : texture(ground_texture_smooth, ground_uv).rgb;
	ground *= ground_detail_base + ground_detail * ground_detail_gain;

	float shoulder = smoothstep(0.0, max(0.001, shoulder_blend), vertex_info.r);
	vec3 albedo = mix(road_edge_color, ground, shoulder);
	float rock_amt = smoothstep(rock_slope_inner, max(rock_slope_inner + 0.001, rock_slope_outer), slope) * vertex_info.g;
	vec2 rock_uv = world_pos.xz * rock_uv_scale;
	vec3 rock_detail = ps1_textures ? texture(rock_texture, rock_uv).rgb : texture(rock_texture_smooth, rock_uv).rgb;
	albedo = mix(albedo, rock_color * (rock_detail_base + rock_detail * rock_detail_gain) * mix(shade_min, shade_max, vertex_info.b), rock_amt);

	// Трава теперь — фактура самой земли, а не отдельные «шапки» на карточках.
	// У дороги слой плавно сходит на нет; на камнях и очень крутых склонах
	// остаётся базовая порода. Берём уже рассчитанные шумы, не добавляя
	// процедурных циклов или выборок высоты на CPU.
	float grass_mask = grass_cover_mask(vertex_info.r, rock_amt, slope, broad_noise);
	if (grass_mask > 0.001) {
		// Небольшой world-space сдвиг прячет регулярный повтор тайла.
		vec2 grass_uv = (world_pos.xz + vec2(broad_noise - 0.5, fine_noise - 0.5) * 1.4)
			* grass_cover_uv_scale;
		vec3 grass_detail = texture(grass_cover_texture, grass_uv).rgb;
		vec3 grass_surface = mix(ground, grass_detail, 0.72);
		grass_surface *= mix(vec3(1.0), grass_cover_tint, 0.22);
		albedo = mix(albedo, grass_surface, grass_mask);
	}

	// Пространственные биомы: пашня золотится, верещатник буреет,
	// дворы посёлков вытоптаны. Сила окраски — в альфе карты.
	vec4 biome_tint = texture(biome_map, world_pos.xz / biome_map_extent + vec2(0.5));
	albedo = mix(albedo, albedo * biome_tint.rgb, biome_tint.a);

	albedo *= mix(1.0, wet_darken, wetness);
	float snow_amount = snow_cover * (1.0 - smoothstep(snow_slope_inner, max(snow_slope_inner + 0.001, snow_slope_outer), slope));
	albedo = mix(albedo, snow_color * mix(0.92, 1.04, fine_noise), snow_amount);
	ALBEDO = albedo;
	ROUGHNESS = mix(surface_roughness, snow_roughness, snow_amount);
	SPECULAR = mix(mix(dry_specular, wet_specular, wetness), snow_specular, snow_amount);
}
