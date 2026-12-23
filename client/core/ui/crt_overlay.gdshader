shader_type canvas_item;

uniform float scanline_alpha : hint_range(0.0, 0.35) = 0.095;
uniform float vignette_strength : hint_range(0.0, 0.6) = 0.24;
uniform float phosphor_tint : hint_range(0.0, 0.15) = 0.025;

void fragment() {
	// Crisp horizontal scanlines (every 2px) with zero text blur
	float scan = sin(FRAGCOORD.y * 3.14159265) * 0.5 + 0.5;
	float line_dark = mix(0.0, scanline_alpha, step(0.5, scan));

	// Subtle phosphor glass edge vignette
	vec2 centered = UV - vec2(0.5);
	float dist = length(centered * vec2(1.15, 1.0));
	float vig = smoothstep(0.44, 0.88, dist) * vignette_strength;

	float total_alpha = clamp(line_dark + vig, 0.0, 0.48);
	vec3 glass_col = vec3(0.02, 0.08 + phosphor_tint, 0.12 + phosphor_tint * 1.4);
	COLOR = vec4(glass_col, total_alpha);
}
