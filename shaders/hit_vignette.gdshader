shader_type canvas_item;
// Красная виньетка по краям экрана.
//   hit  — вспышка от удара (0..1, быстро гаснет): виньетка + лёгкий красный налёт на весь экран;
//   low  — мало HP (0..1): виньетка держится всё время и пульсирует в такт сердцу (beat).

uniform float hit : hint_range(0.0, 1.0) = 0.0;
uniform float low : hint_range(0.0, 1.0) = 0.0;
uniform float beat : hint_range(0.0, 1.0) = 0.0;
uniform vec3 tint : source_color = vec3(0.55, 0.0, 0.03);

void fragment() {
	vec2 uv = UV - 0.5;
	uv.x *= 1.35;
	float d = length(uv);
	float edge = smoothstep(0.32, 0.85, d);
	float a = edge * (hit * 0.95 + low * (0.3 + 0.3 * beat)) + hit * 0.16;
	COLOR = vec4(tint, clamp(a, 0.0, 0.95));
}
