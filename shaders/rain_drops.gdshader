shader_type canvas_item;

#include "res://shaders/noise_common.gdshaderinc"
#include "res://shaders/ps1_common.gdshaderinc"

// Дождь на линзе/лобовом: капли растут, скатываются вниз со шлейфом и
// преломляют картинку. Преломление округляется до пикселей виртуальной
// сетки — смещение прыгает кирпичами, как на PS1, без единого плавного
// градиента. Ставится ПОД ретро-фильтр speed_fx (см. shaders/README_RU.md).
// Цена: 1 выборка экрана на пиксель; при intensity = 0 — ранний выход.
//
// Управление: rect.material.set_shader_parameter("intensity", 0.0..1.0) —
// 0 выключает (кадр пропускается), 1 — ливень.

uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_nearest;
uniform float intensity : hint_range(0.0, 1.0) = 0.0;
// Во сколько клеток по высоте рисуются капли: меньше — крупнее капли.
uniform float drop_scale : hint_range(4.0, 40.0) = 14.0;
uniform float fall_speed : hint_range(0.0, 4.0) = 1.0;
// 0 — капли падают строго вниз; 1 — на полном ходу поток сносит вбок
// и ускоряется. Пушит rally_stage._update_rain_lens() из узла Speed.
uniform float speed : hint_range(0.0, 1.0) = 0.0;
uniform float refraction : hint_range(0.0, 0.05) = 0.014;
uniform float color_levels : hint_range(0.0, 32.0) = 8.0;
uniform float resolution_y : hint_range(60.0, 720.0) = 270.0;

void fragment() {
	// В Godot нельзя делать return из fragment() — ветвимся целиком.
	if (intensity <= 0.001) {
		COLOR = texture(screen_texture, SCREEN_UV);
	} else {
		vec2 grid = ps1_screen_grid(SCREEN_PIXEL_SIZE, resolution_y);
		vec2 uv = ps1_snap_uv(SCREEN_UV, grid);
		float aspect = grid.x / max(grid.y, 1.0);

		// На скорости поток по линзе идёт диагонально: каплю сносит вбок,
		// фазы ускоряются — лобовое мокрое и «живое», а не наклеенное.
		// При speed = 0 направление совпадает с прежним (строго вниз).
		vec2 fall_dir = normalize(vec2(0.55 * speed, 1.0));
		vec2 side_dir = vec2(fall_dir.y, -fall_dir.x);

		// Клеточная сетка капель: в каждой клетке своя капля со своей фазой.
		vec2 cells = vec2(max(1.0, floor(drop_scale * aspect + 0.5)), drop_scale);
		vec2 cellf = uv * cells;
		vec2 id = floor(cellf);
		vec2 local = fract(cellf) - 0.5;
		float h = hash_2d(id);
		float h2 = hash_2d(id + 19.0);

		// Жизнь капли: расти, держаться, сорваться вниз. Фаза у каждой своя.
		float phase = fract(h * 7.0 + TIME * fall_speed * (1.0 + speed * 2.0) * (0.25 + 0.5 * h2));
		float grow = smoothstep(0.0, 0.18, phase) * (1.0 - smoothstep(0.75, 1.0, phase));
		float slide = smoothstep(0.55, 1.0, phase);
		// Позиция: сидит в случайной точке клетки, потом падает вдоль потока.
		vec2 drop_pos = vec2((h - 0.5) * 0.5, 0.3) - fall_dir * (slide * 1.1);
		vec2 to_drop = local - drop_pos;
		float along = dot(to_drop, fall_dir);
		float across = dot(to_drop, side_dir);
		float dist = length(to_drop);
		// r = 0 в мёртвой фазе: ведём через max — иначе smoothstep с
		// равными краями даёт NaN.
		float r = max((0.10 + 0.16 * h2) * grow, 0.001);
		float active = step(0.0015, grow);
		float drop = (1.0 - smoothstep(r * 0.55, r, dist)) * active * intensity;

		// Шлейф: узкая полоса за скатившейся каплей (по оси потока), гаснет к хвосту.
		float trail = slide * (1.0 - slide * 0.6) * intensity;
		trail *= 1.0 - smoothstep(r * 0.4, r * 0.9, abs(across));
		trail *= step(0.0, along) * (1.0 - smoothstep(0.05, 0.55, along));

		// Насколько пиксель «мокрый»: капля + шлейф, уже с учётом силы дождя.
		float wet = clamp(drop + trail * 0.5, 0.0, 1.0);

		// Преломление: капля — линза. Смещение округляем до пикселя сетки,
		// поэтому картинка под каплей прыгает кирпичами, а не плывёт.
		vec2 offset = vec2(0.0);
		if (drop > 0.001) {
			offset = normalize(to_drop + vec2(0.0001)) * refraction * drop * (1.0 - dist / max(r, 0.001));
		}
		offset = floor(offset * grid + 0.5) / grid;
		vec3 screen = texture(screen_texture, uv + offset).rgb;

		// Блик на капле и лёгкое затемнение мокрого — капля читается на фоне.
		float spec = drop * step(dist, r * 0.45) * 0.5;
		screen += vec3(spec);
		screen *= 1.0 - 0.2 * wet;

		if (color_levels >= 2.0) {
			screen = ps1_posterize(screen, color_levels, 1.0, floor(uv * grid));
		}
		COLOR = vec4(screen, 1.0);
	}
}
