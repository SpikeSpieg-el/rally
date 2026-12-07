// Общие дешёвые шумы для шейдеров пака. Ни одной выборки текстуры:
// только арифметика, поэтому инклюд можно спокойно тащить в любой эффект.
// Подключается строкой: #include "res://shaders/noise_common.gdshaderinc"

float hash_2d(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float hash_1d(float p) {
	return fract(sin(p * 127.1) * 43758.5453);
}

float hash_3d(vec3 p) {
	p = fract(p * 0.3183099 + vec3(0.11, 0.17, 0.13));
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

// Гладкое значение-шум: 4 хеша на вызов. Для дыма, облаков и ряби хватает.
float value_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(hash_2d(i), hash_2d(i + vec2(1.0, 0.0)), u.x),
		mix(hash_2d(i + vec2(0.0, 1.0)), hash_2d(i + vec2(1.0, 1.0)), u.x),
		u.y
	);
}

// Две октавы: чуть богаче одной, всё равно дёшево (8 хешей).
float value_noise_fbm(vec2 p) {
	return value_noise(p) * 0.62 + value_noise(p * 2.13 + 17.0) * 0.38;
}
