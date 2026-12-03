// Общие функции для шейдеров. Подключение:
//   #include "res://shaders/include/common.gdshaderinc"

// Линейная глубина (в метрах от камеры) из depth-текстуры.
// Godot 4.3+ использует reversed-Z, NDC z уже в [0, 1] (Vulkan/D3D12).
float linear_depth(sampler2D depth_tex, vec2 screen_uv, mat4 inv_projection) {
	float d = texture(depth_tex, screen_uv).r;
	vec4 view = inv_projection * vec4(screen_uv * 2.0 - 1.0, d, 1.0);
	view.xyz /= view.w;
	return -view.z;
}

// Позиция во view-space для пикселя (полезно для fog / edge detection).
vec3 view_position(sampler2D depth_tex, vec2 screen_uv, mat4 inv_projection) {
	float d = texture(depth_tex, screen_uv).r;
	vec4 view = inv_projection * vec4(screen_uv * 2.0 - 1.0, d, 1.0);
	return view.xyz / view.w;
}

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float value_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(hash12(i), hash12(i + vec2(1.0, 0.0)), u.x),
		mix(hash12(i + vec2(0.0, 1.0)), hash12(i + vec2(1.0, 1.0)), u.x),
		u.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 5; i++) {
		v += a * value_noise(p);
		p *= 2.0;
		a *= 0.5;
	}
	return v;
}

float luminance(vec3 c) {
	return dot(c, vec3(0.2126, 0.7152, 0.0722));
}
