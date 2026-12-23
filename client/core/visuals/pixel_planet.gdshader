shader_type canvas_item;
// PixelPlanets-inspired Real-Time Procedural Pixel-Art Planet Shader (GL Compatibility / ES 3.0 safe).
// Features: crisp pixel quantization, 4x4 Bayer dithering, 5-stop biome color ramps,
// 6 distinct procedural biome archetypes (rocky craters, ice glaciers, glowing night-side lava rivers,
// lush oceans/continents + drifting cloud cover, faceted crystal ridges, turbulent gas-giant storm bands),
// spherical UV projection, axial spin, and real-time star-tracking terminator shadows!

uniform float pixels : hint_range(24.0, 256.0) = 96.0;
uniform float seed = 1.42;
uniform float rot_angle = 0.25;
uniform float spin_speed = 0.08;
uniform float cloud_cover : hint_range(0.0, 1.0) = 0.0;
uniform float cloud_speed = 0.13;
uniform float detail_scale = 4.2;
uniform float dither_strength : hint_range(0.0, 1.0) = 1.0;
uniform int biome_mode = 0; // 0:rocky, 1:ice, 2:volcanic, 3:lush, 4:crystal, 5:gas_giant
uniform vec2 light_dir = vec2(-0.707, -0.707);

uniform vec4 col_0 : source_color = vec4(0.92, 0.56, 0.72, 1.0); // brightest / highlight
uniform vec4 col_1 : source_color = vec4(0.74, 0.36, 0.54, 1.0); // lit midtone
uniform vec4 col_2 : source_color = vec4(0.46, 0.20, 0.38, 1.0); // mid / land or band
uniform vec4 col_3 : source_color = vec4(0.22, 0.10, 0.24, 1.0); // deep / shadow
uniform vec4 col_4 : source_color = vec4(0.07, 0.04, 0.10, 1.0); // darkest umbra
uniform vec4 accent_col : source_color = vec4(1.0, 0.62, 0.24, 1.0); // lava / clouds / crystal glow

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21) + seed * 0.173);
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float noise2d(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	mat2 rot = mat2(vec2(0.80, -0.60), vec2(0.60, 0.80));
	for (int i = 0; i < 5; i++) {
		v += a * noise2d(p);
		p = rot * p * 2.03 + vec2(17.1, 31.7);
		a *= 0.5;
	}
	return v;
}

// 4x4 Bayer ordered dithering threshold in [0, 1) — classic PixelPlanets shading feel!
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

// Spherical distortion so textures wrap around a real 3D globe!
vec2 spherify(vec2 uv) {
	vec2 centered = uv * 2.0 - 1.0;
	float z = sqrt(max(0.0001, 1.0 - dot(centered, centered)));
	vec2 sphere = centered / (z + 1.0);
	return sphere * 0.5 + 0.5;
}

// Crisp cellular crater distance field for Rocky & Crystal worlds
vec2 crater_field(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	float min_d = 8.0;
	float rim = 0.0;
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			vec2 nb = vec2(float(x), float(y));
			vec2 rnd = vec2(hash21(i + nb + vec2(1.3, 4.7)), hash21(i + nb + vec2(9.1, 2.5)));
			vec2 diff = nb + 0.15 + 0.70 * rnd - f;
			float d = length(diff);
			float cr_rad = 0.18 + 0.24 * hash21(i + nb + vec2(5.2, 8.8));
			if (d < min_d) {
				min_d = d;
				float nd = d / cr_rad;
				rim = smoothstep(0.62, 0.92, nd) * (1.0 - smoothstep(0.92, 1.20, nd)) - (1.0 - smoothstep(0.0, 0.72, nd)) * 0.85;
			}
		}
	}
	return vec2(min_d, rim);
}

vec3 sample_ramp(float t, float dither) {
	float v = clamp(t + (dither - 0.5) * 0.22 * dither_strength, 0.0, 0.999);
	float idx = floor(v * 5.0);
	if (idx < 0.5) return col_4.rgb;
	if (idx < 1.5) return col_3.rgb;
	if (idx < 2.5) return col_2.rgb;
	if (idx < 3.5) return col_1.rgb;
	return col_0.rgb;
}

void fragment() {
	// 1. Pixelate UV grid cleanly
	vec2 px_coord = floor(UV * pixels);
	vec2 uv = (px_coord + 0.5) / pixels;

	// Circle mask (radius 0.48 leaves tiny crisp margin for atmospheric limb)
	vec2 p = (uv - 0.5) * 2.08;
	float r2 = dot(p, p);
	if (r2 > 1.0) {
		discard;
	}

	float dither = bayer4(px_coord);
	float z = sqrt(max(0.0, 1.0 - r2));
	vec3 normal = normalize(vec3(p.x, p.y, z));

	// Real-time directional light tracking the Star in SolarSystem space!
	vec2 ld2 = normalize(light_dir + vec2(0.0001, 0.0));
	vec3 ldir = normalize(vec3(ld2.x, ld2.y, 0.52));
	float ndl = dot(normal, ldir);
	float shade = clamp(ndl * 0.82 + 0.34, 0.0, 1.0);
	float fresnel = pow(1.0 - z, 2.4);

	// Tilted & spinning spherical surface coordinate
	vec2 rot_p = rotate2d(p, rot_angle);
	vec2 sph_uv = spherify(rot_p * 0.5 + 0.5);
	float t_spin = TIME * spin_speed;
	vec2 surf_p = vec2(sph_uv.x * detail_scale + t_spin, sph_uv.y * detail_scale);

	vec3 base_rgb = col_2.rgb;
	float emissive_glow = 0.0;

	if (biome_mode == 0) {
		// ROCKY BARREN: fBm dusty plains + crisp craters with shaded bowls & bright rims
		float n = fbm(surf_p * 1.15);
		vec2 cr = crater_field(surf_p * 1.35 + vec2(seed * 2.1, seed * 0.7));
		float height = clamp(n * 0.65 + cr.y * 0.42 + 0.18, 0.0, 1.0);
		float lit_v = clamp(shade * 0.78 + height * 0.36 - 0.12, 0.0, 1.0);
		base_rgb = sample_ramp(lit_v, dither);
	} else if (biome_mode == 1) {
		// CRYO ICE: swirled glacier sheets + frozen cracks + icy limb glow
		float warp = fbm(surf_p * 0.9 + vec2(seed, -seed));
		float n = fbm(surf_p * 1.3 + vec2(warp * 1.4, -warp * 0.9));
		float cracks = smoothstep(0.05, 0.14, abs(fbm(surf_p * 2.1) - 0.5));
		float polar = smoothstep(0.45, 0.88, abs(rot_p.y));
		float height = clamp(n * 0.65 * cracks + polar * 0.42 + 0.15, 0.0, 1.0);
		float lit_v = clamp(shade * 0.76 + height * 0.36 + fresnel * 0.14 - 0.10, 0.0, 1.0);
		base_rgb = sample_ramp(lit_v, dither);
	} else if (biome_mode == 2) {
		// VOLCANIC BASALT: dark jagged basalt + glowing self-luminous dithered lava rivers!
		float warp = fbm(surf_p * 1.1);
		float ridge = abs(fbm(surf_p * 1.65 + vec2(warp * 1.5, -warp)) - 0.5);
		float lava_mask = 1.0 - smoothstep(0.035, 0.115, ridge);
		float rock_n = fbm(surf_p * 1.8);
		float lit_rock = clamp(shade * 0.72 + rock_n * 0.25 - 0.14, 0.0, 0.78);
		base_rgb = sample_ramp(lit_rock, dither);
		if (lava_mask + (dither - 0.5) * 0.28 * dither_strength > 0.36) {
			float pulse = 0.85 + 0.15 * sin(TIME * 2.4 + warp * 8.0);
			base_rgb = mix(accent_col.rgb, col_0.rgb, clamp(lava_mask * 1.2 * pulse, 0.0, 1.0));
			emissive_glow = 1.0;
		}
	} else if (biome_mode == 3) {
		// VERDANT LUSH: deep oceans + swirled continents + coastal shelves!
		float warp = fbm(surf_p * 0.85);
		float cont = fbm(surf_p * 1.15 + vec2(warp * 1.2, warp * 0.7));
		float polar = smoothstep(0.68, 0.92, abs(rot_p.y) + (cont - 0.5) * 0.2);
		float is_land = step(0.48 + (dither - 0.5) * 0.08 * dither_strength, cont);
		float lit_ocean = clamp(shade * 0.74 + cont * 0.18 - 0.08, 0.0, 0.80);
		float lit_land = clamp(shade * 0.82 + (cont - 0.45) * 0.75 + 0.10, 0.0, 1.0);
		vec3 ocean_rgb = mix(col_4.rgb, mix(col_3.rgb, accent_col.rgb, 0.42), lit_ocean);
		vec3 land_rgb = sample_ramp(lit_land, dither);
		base_rgb = mix(ocean_rgb, land_rgb, is_land);
		if (polar > 0.55) {
			base_rgb = mix(base_rgb, col_0.rgb, clamp(shade + 0.25, 0.2, 1.0));
		}
	} else if (biome_mode == 4) {
		// CRYSTAL SHARD: faceted crystal ridges + luminous amethyst veins!
		vec2 cr = crater_field(surf_p * 1.45);
		float facet = abs(fbm(surf_p * 2.0 + vec2(cr.x * 1.6, -cr.x)) - 0.5);
		float vein = 1.0 - smoothstep(0.03, 0.10, facet);
		float lit_v = clamp(shade * 0.75 + (1.0 - cr.x) * 0.38 + fresnel * 0.18 - 0.10, 0.0, 1.0);
		base_rgb = sample_ramp(lit_v, dither);
		if (vein + (dither - 0.5) * 0.25 * dither_strength > 0.45) {
			base_rgb = mix(accent_col.rgb, col_0.rgb, 0.45 + 0.35 * shade);
			emissive_glow = 0.75;
		}
	} else {
		// GAS GIANT (1 & 2 — Deep-Fold turbulent swirled bands + great vortex storm!)
		float turb_a = fbm(vec2(surf_p.x * 0.75, surf_p.y * 2.1));
		float turb_b = fbm(vec2(surf_p.x * 1.35 + turb_a * 2.2, surf_p.y * 3.8 + turb_a * 1.1));
		float bands = sin((sph_uv.y * (7.5 + fract(seed * 3.1) * 5.0) + turb_b * 1.9) * 3.14159);
		// Great anticyclonic storm oval
		vec2 storm_uv = vec2(fract(sph_uv.x + t_spin * 0.22 + fract(seed * 7.3)) - 0.5, sph_uv.y - (0.34 + fract(seed * 2.7) * 0.32));
		float storm_d = length(vec2(storm_uv.x * 1.8, storm_uv.y * 4.2));
		float storm = (1.0 - smoothstep(0.10, 0.32, storm_d)) * 0.48;
		float band_val = clamp(bands * 0.32 + turb_b * 0.48 + storm + 0.34, 0.0, 1.0);
		float lit_v = clamp(shade * 0.84 + (band_val - 0.45) * 0.55, 0.0, 1.0);
		base_rgb = sample_ramp(lit_v, dither);
	}

	// Optional drifting Bayer-dithered cloud layer (for Lush, Ice & select worlds!)
	if (cloud_cover > 0.02) {
		vec2 cloud_p = vec2(sph_uv.x * (detail_scale * 0.95) + TIME * cloud_speed + seed * 3.7, sph_uv.y * (detail_scale * 1.25));
		float cw = fbm(cloud_p * 0.9);
		float cn = fbm(cloud_p * 1.35 + vec2(cw * 1.3, -cw * 0.8));
		float c_thresh = 1.0 - cloud_cover * 0.62;
		if (cn + (dither - 0.5) * 0.16 * dither_strength > c_thresh) {
			float c_lit = clamp(shade * 0.92 + 0.14, 0.0, 1.0);
			vec3 cloud_bright = mix(col_0.rgb, vec3(0.96, 0.98, 1.0), 0.72);
			vec3 cloud_dark = mix(col_3.rgb, col_4.rgb, 0.65);
			float c_step = step(0.42 + (dither - 0.5) * 0.24 * dither_strength, c_lit);
			base_rgb = mix(cloud_dark, cloud_bright, c_step);
		}
	}

	// Crisp atmospheric Fresnel rim glow on the sunlit crescent!
	if (emissive_glow < 0.5 && fresnel > 0.48 && ndl > -0.15) {
		float rim_a = smoothstep(0.48, 0.92, fresnel) * clamp(ndl + 0.25, 0.0, 1.0) * 0.45;
		base_rgb = mix(base_rgb, col_0.rgb, rim_a);
	}

	// Hard dark night-side dropoff so terminator matches PixelPlanets crisp contrast
	if (emissive_glow < 0.25 && ndl < -0.22) {
		float umbra = smoothstep(-0.22, -0.58, ndl);
		base_rgb = mix(base_rgb, col_4.rgb * 0.55, umbra * 0.68);
	}

	COLOR = vec4(base_rgb, 1.0);
}
