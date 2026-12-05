shader_type canvas_item;
// Моргание: верхнее и нижнее веко смыкаются к центру экрана.
// close = 0 — глаза открыты, 1 — закрыты.

uniform float close : hint_range(0.0, 1.0) = 0.0;
// Насколько край века выгнут дугой (в середине экрана веко ниже, чем по краям).
uniform float arc = 0.09;
// Мягкость края века и тень перед ним.
uniform float softness = 0.035;
uniform float shadow = 0.18;
uniform vec4 lid_color : source_color = vec4(0.015, 0.008, 0.008, 1.0);

void fragment() {
	vec2 uv = SCREEN_UV;
	float x = uv.x * 2.0 - 1.0;
	float curve = 1.0 - x * x;
	// Край века: при close = 1 веки сходятся (и чуть заходят друг за друга).
	float reach = close * (0.5 + arc * curve) + close * close * 0.04;
	float top_edge = reach;
	float bottom_edge = 1.0 - reach;
	// Расстояние до ближайшего века (отрицательное — внутри века).
	float d = min(uv.y - top_edge, bottom_edge - uv.y);
	float lid = 1.0 - smoothstep(-softness * 0.3, softness, d);
	// Тень от век на глаз + общее затемнение, пока глаз прикрыт.
	float shade = (1.0 - smoothstep(0.0, shadow, d)) * 0.55 * close;
	float dim = close * 0.35 * smoothstep(0.2, 1.1, length(uv - 0.5) * 1.6);
	float a = clamp(max(lid, shade + dim), 0.0, 1.0);
	COLOR = vec4(lid_color.rgb, a);
}
