// ОСНОВНОЙ ШЕЙДЕР ИГРЫ — полноэкранный пост-процесс.
// Висит на квадрате scenes/post_process.tscn, который сидит дочерним узлом камеры.
// Сохранил файл (Ctrl+S) — Godot перекомпилирует шейдер на лету, даже в запущенной игре.
//
// Что доступно:
//   screen_texture           — картинка сцены (только непрозрачный проход, без прозрачных объектов)
//   depth_texture            — глубина -> linear_depth() из common.gdshaderinc
//   normal_roughness_texture — нормали во view-space (только Forward+)
//   TIME, SCREEN_UV, VIEWPORT_SIZE, INV_PROJECTION_MATRIX, INV_VIEW_MATRIX
shader_type spatial;

render_mode unshaded, fog_disabled, cull_disabled, depth_test_disabled, depth_draw_never, shadows_disabled;

#include "res://shaders/include/common.gdshaderinc"

uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_linear;
uniform sampler2D depth_texture : hint_depth_texture, repeat_disable, filter_nearest;
uniform sampler2D normal_roughness_texture : hint_normal_roughness_texture, repeat_disable, filter_nearest;

// Насколько сильно эффект смешан с исходной картинкой (0 = выключен).
uniform float intensity : hint_range(0.0, 1.0) = 1.0;

// --- Постеризация (по lettier/3d-game-shaders-for-beginners) ---
uniform bool posterize_enabled = true;
// Количество уровней яркости: меньше = грубее «ступеньки».
uniform float posterize_levels : hint_range(2.0, 32.0, 1.0) = 8.0;
// Распределение ступенек: < 1 — больше уровней в тенях (тени не уходят в чёрный),
// > 1 — больше уровней в светлых тонах. Общая яркость не меняется.
uniform float posterize_gamma : hint_range(0.2, 3.0, 0.01) = 1.0;

// --- Пикселизация ---
// Размер блока в экранных пикселях (1 = выключено).
uniform int pixel_size : hint_range(1, 32) = 1;

// --- Отладка (F2 / F3 в песочнице) ---
uniform bool debug_show_depth = false;
uniform float debug_depth_range : hint_range(1.0, 200.0) = 30.0;
uniform bool debug_show_normals = false;

// Квантует яркость (max канала) до ближайшего уровня, сохраняя оттенок.
// gamma переводит цвет в другое пространство на время квантования и обратно,
// поэтому меняется только то, где лежат ступеньки, а не яркость картинки.
vec3 posterize(vec3 c, float levels, float gamma) {
	c = pow(max(c, vec3(0.0)), vec3(gamma));
	float grey = max(c.r, max(c.g, c.b));
	if (grey <= 0.0001) {
		return pow(c, vec3(1.0 / gamma));
	}
	float lower = floor(grey * levels) / levels;
	float upper = ceil(grey * levels) / levels;
	float level = abs(grey - lower) <= abs(upper - grey) ? lower : upper;
	c *= level / grey;
	return pow(c, vec3(1.0 / gamma));
}

// Пиксель экрана в центре блока pixel_size x pixel_size (весь блок берёт его цвет).
ivec2 pixel_block_center(vec2 uv, ivec2 size, int block) {
	ivec2 px = clamp(ivec2(floor(uv * vec2(size))), ivec2(0), size - 1);
	ivec2 center = (px / block) * block + block / 2;
	return clamp(center, ivec2(0), size - 1);
}

void vertex() {
	// Растягиваем квадрат 2x2 на весь экран, мимо матриц камеры.
	POSITION = vec4(VERTEX.xy, 1.0, 1.0);
}

void fragment() {
	vec2 uv = SCREEN_UV;
	vec3 scene = texture(screen_texture, uv).rgb;
	float depth = linear_depth(depth_texture, SCREEN_UV, INV_PROJECTION_MATRIX);
	vec3 normal = texture(normal_roughness_texture, SCREEN_UV).xyz * 2.0 - 1.0;

	// ================= ТВОЙ ЭФФЕКТ ЗДЕСЬ =================
	// Пример искажения UV (раскомментируй, чтобы проверить пайплайн):
	uv += (vec2(fbm(uv * 5.0 + TIME * 0.5), fbm(uv * 6.0 - TIME * 0.5)) - 0.5) * 0.006;
	scene = texture(screen_texture, uv).rgb;
	vec3 color = scene;
	if (pixel_size > 1) {
		ivec2 size = textureSize(screen_texture, 0);
		ivec2 center = pixel_block_center(uv, size, pixel_size);
		color = texelFetch(screen_texture, center, 0).rgb;
	}

	if (posterize_enabled) {
		color = posterize(color, posterize_levels, posterize_gamma);
	}
	// =====================================================

	color = mix(scene, color, intensity);

	if (debug_show_depth) {
		color = vec3(clamp(depth / debug_depth_range, 0.0, 1.0));
	} else if (debug_show_normals) {
		color = normal * 0.5 + 0.5;
	}

	ALBEDO = color;
}
