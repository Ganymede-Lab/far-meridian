shader_type canvas_item;

// Smooth Per-Pixel Radial Headlamp & Subterranean Vignette Shader (GL Compatibility / ES 3.0 safe).
// Replaces blocky per-tile lighting staircases with velvety radial illumination around the
// local astronaut, co-op miners, exit shaft, and active Ancient Ruin Caches!

uniform int light_count = 1;
uniform vec2 light_positions[8];
uniform float light_radii[8];
uniform float aspect = 1.7777;
uniform float ambient_darkness : hint_range(0.0, 0.95) = 0.74;
uniform vec4 shadow_tint : source_color = vec4(0.02, 0.02, 0.04, 1.0);

void fragment() {
	float lit = 0.0;
	for (int i = 0; i < 8; i++) {
		if (i < light_count) {
			vec2 d = UV - light_positions[i];
			d.x *= aspect;
			float dist = length(d);
			float r = max(0.04, light_radii[i]);
			// Soft smoothstep headlamp cone falloff with bright inner pool + gentle outer penumbra
			float contrib = 1.0 - smoothstep(r * 0.22, r, dist);
			lit = max(lit, contrib);
		}
	}
	float dark_alpha = clamp((1.0 - lit) * ambient_darkness, 0.0, 0.92);
	COLOR = vec4(shadow_tint.rgb, dark_alpha);
}
