shader_type canvas_item;
// PixelPlanets-inspired Tilted 3D Perspective Planetary Ring Shader (Back & Front Pass!).
// Renders crisp Bayer-dithered concentric ring bands with Cassini gaps, swirling dust ripples,
// and real planetary umbra shadow cast onto the far side of the ring away from the Star!

uniform float pixels : hint_range(40.0, 256.0) = 140.0;
uniform float seed = 2.17;
uniform float ring_tilt = 0.34;       // Y squash (0.22..0.46 gives juicy 3/4 tilted perspective!)
uniform float ring_rot = -0.52;       // Diagonal ring orientation in radians
uniform float inner_radius = 0.56;    // Relative to half-quad (planet sphere sits at ~0.50)
uniform float outer_radius = 0.96;
uniform float is_front = 1.0;         // 1.0 = front arc passing IN FRONT of planet, 0.0 = back arc BEHIND planet
uniform vec2 light_dir = vec2(-0.707, -0.707);

uniform vec4 col_0 : source_color = vec4(0.92, 0.56, 0.72, 1.0);
uniform vec4 col_1 : source_color = vec4(0.74, 0.36, 0.54, 1.0);
uniform vec4 col_2 : source_color = vec4(0.46, 0.20, 0.38, 1.0);
uniform vec4 col_3 : source_color = vec4(0.22, 0.10, 0.24, 1.0);
uniform vec4 col_4 : source_color = vec4(0.07, 0.04, 0.10, 1.0);

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21) + seed * 0.31);
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float noise2d(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(hash21(i), hash21(i + vec2(1.0, 0.0)), u.x),
		mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), u.x),
		u.y
	);
}

float bayer4(vec2 px) {
	vec2 p = mod(floor(px), 4.0);
	float x = p.x;
	float y = p.y;
	float row0 = (x < 0.5) ? 0.0 : ((x < 1.5) ? 8.0 : ((x < 2.5) ? 2.0 : 10.0));
	float row1 = (x < 0.5) ? 12.0 : ((x < 1.5) ? 4.0 : ((x < 2.5) ? 14.0 : 6.0));
	float row2 = (x < 0.5) ? 3.0 : ((x < 1.5) ? 11.0 : ((x < 2.5) ? 1.0 : 9.0));
	float row3 = (x < 0.5) ? 15.0 : ((x < 1.5) ? 7.0 : ((x < 2.5) ? 13.0 : 5.0));
	float val = (y < 0.5) ? row0 : ((y < 1.5) ? row1 : ((y < 2.5) ? row2 : row3));
	return (val + 0.5) / 16.0;
}

vec2 rotate2d(vec2 v, float a) {
	float c = cos(a);
	float s = sin(a);
	return vec2(v.x * c - v.y * s, v.x * s + v.y * c);
}

void fragment() {
	vec2 px_coord = floor(UV * pixels);
	vec2 uv = (px_coord + 0.5) / pixels;
	vec2 p = (uv - 0.5) * 2.0;

	// Rotate into ring plane & unsquash perspective tilt
	vec2 rp = rotate2d(p, -ring_rot);

	// Split back arc (rp.y < 0) vs front arc (rp.y >= 0) so the planet cleanly occludes the back!
	if (is_front > 0.5 && rp.y < 0.0) {
		discard;
	}
	if (is_front <= 0.5 && rp.y >= 0.0) {
		discard;
	}

	vec2 disc = vec2(rp.x, rp.y / max(0.14, ring_tilt));
	float r = length(disc);
	if (r < inner_radius || r > outer_radius) {
		discard;
	}

	float u_ring = (r - inner_radius) / max(0.01, outer_radius - inner_radius);
	float ang = atan(disc.y, disc.x) + TIME * 0.06;

	// Concentric ring bands + Cassini gap + subtle organic dust ripples (matches PixelPlanets Gas Giant 2!)
	float ripple = noise2d(vec2(u_ring * 14.0 + seed * 2.0, ang * 2.2));
	float fine = sin(u_ring * 34.0 + ripple * 3.2 + seed * 5.0) * 0.5 + 0.5;
	float cassini = 1.0 - smoothstep(0.03, 0.09, abs(u_ring - (0.56 + fract(seed * 1.9) * 0.14)));
	float edge_fade = smoothstep(0.0, 0.14, u_ring) * (1.0 - smoothstep(0.84, 1.0, u_ring));
	float density = clamp((0.38 + fine * 0.52 + ripple * 0.25) * edge_fade - cassini * 0.72, 0.0, 1.0);

	float dither = bayer4(px_coord);
	if (density + (dither - 0.5) * 0.28 < 0.26) {
		discard;
	}

	// Real-time directional lighting + planet umbra shadow cast onto the far side of the ring!
	vec2 ld2 = normalize(light_dir + vec2(0.0001, 0.0));
	float sun_side = dot(normalize(p + vec2(0.0001, 0.0)), ld2);
	float lit = clamp(0.56 + sun_side * 0.42 + fine * 0.18, 0.0, 1.0);

	// Planet shadow cylinder projected opposite light_dir!
	float proj_along = dot(p, -ld2);
	float proj_perp = abs(dot(p, vec2(-ld2.y, ld2.x)));
	if (proj_along > 0.0 && proj_perp < 0.46) {
		float sh = smoothstep(0.46, 0.34, proj_perp) * smoothstep(0.0, 0.18, proj_along);
		lit *= (1.0 - sh * 0.85);
	}

	float v = clamp(lit + (dither - 0.5) * 0.24, 0.0, 0.999);
	float idx = floor(v * 5.0);
	vec3 rgb = col_2.rgb;
	if (idx < 0.5) rgb = col_4.rgb;
	else if (idx < 1.5) rgb = col_3.rgb;
	else if (idx < 2.5) rgb = col_2.rgb;
	else if (idx < 3.5) rgb = col_1.rgb;
	else rgb = col_0.rgb;

	COLOR = vec4(rgb, 0.95);
}
