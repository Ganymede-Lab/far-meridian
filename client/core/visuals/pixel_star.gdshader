shader_type canvas_item;
// PixelPlanets + PixelJunk Shooter Metaball Solar Prominence & Bayer-Dithered Flare Shader.

uniform float pixels : hint_range(48.0, 512.0) = 240.0;
uniform float seed = 3.14;
uniform float flare_intensity : hint_range(0.0, 1.0) = 0.0;
uniform vec4 col_core : source_color = vec4(1.0, 0.97, 0.82, 1.0);
uniform vec4 col_mid : source_color = vec4(1.0, 0.72, 0.24, 1.0);
uniform vec4 col_edge : source_color = vec4(0.92, 0.34, 0.12, 1.0);
uniform vec4 col_flare : source_color = vec4(1.0, 0.52, 0.16, 1.0);

float hash21(vec2 p) {
	p = fract(p * vec2(127.1, 311.7) + seed * 0.23);
	p += dot(p, p + 39.17);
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

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 4; i++) {
		v += a * noise2d(p);
		p = p * 2.04 + vec2(11.3, 27.9);
		a *= 0.5;
	}
	return v;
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

// Smooth capsule distance for magnetic prominence filaments
float sd_segment(vec2 p, vec2 a, vec2 b) {
	vec2 pa = p - a;
	vec2 ba = b - a;
	float h = clamp(dot(pa, ba) / max(dot(ba, ba), 0.0001), 0.0, 1.0);
	return length(pa - ba * h);
}

void fragment() {
	vec2 px_coord = floor(UV * pixels);
	vec2 uv = (px_coord + 0.5) / pixels;
	// Quad spans 4.40 * star_radius so r=1.0 is the exact star rim and prominences/flares reach r=2.15
	vec2 p = (uv - 0.5) * 4.40;
	float r = length(p);
	float dither = bayer4(px_coord);

	if (r > 1.0) {
		if (r > 2.18) {
			discard;
		}
		float ang = atan(p.y, p.x);
		float flare_n = fbm(vec2(ang * 3.8 + TIME * 0.25, r * 3.0 - TIME * 0.55));
		float surge = 1.0 + flare_intensity * 1.15;

		// 1. Base photosphere liquid surface-tension field (welds prominences smoothly into star rim)
		float rim_reach = 1.0 + (0.14 + 0.10 * flare_intensity) * flare_n;
		float field = pow(rim_reach / max(r, 0.96), 7.5);

		// 2. PixelJunk-style metaball scalar field for 5 asymmetric arching magnetic prominence loops
		for (int i = 0; i < 5; i++) {
			float fi = float(i);
			// Golden-angle asymmetric placement around rim (never looks like 4 symmetric ears!)
			float base_a = seed * 0.37 + fi * 2.39996 + sin(TIME * (0.11 + fi * 0.02) + fi * 1.9) * 0.14;
			float span = 0.24 + 0.08 * sin(fi * 2.7 + TIME * 0.22);
			float arch_h = (0.18 + 0.12 * sin(TIME * (0.42 + fi * 0.07) + fi * 3.1)) * surge;
			float skew = 0.06 * sin(TIME * 0.65 + fi * 2.3);

			float a0 = base_a - span * 0.5;
			float a1 = base_a + skew;
			float a2 = base_a + span * 0.5;
			vec2 foot_a = vec2(cos(a0), sin(a0)) * 0.98;
			vec2 apex = vec2(cos(a1), sin(a1)) * (1.02 + arch_h);
			vec2 foot_b = vec2(cos(a2), sin(a2)) * 0.98;

			// Two curved filament legs + molten apex bead fused via inverse-square metaball sum
			float d_seg1 = sd_segment(p, foot_a, apex);
			float d_seg2 = sd_segment(p, apex, foot_b);
			float thick = 0.036 + 0.018 * flare_intensity;
			field += (thick * thick) / (d_seg1 * d_seg1 + 0.0007);
			field += (thick * thick) / (d_seg2 * d_seg2 + 0.0007);
			// Flowing plasma pulse traveling along the magnetic arch
			float flow = fract(TIME * (0.28 + fi * 0.04) + fi * 0.31);
			vec2 flow_pt = mix(mix(foot_a, apex, flow), mix(apex, foot_b, flow), flow);
			float d_fl = length(p - flow_pt);
			float b_r = 0.048 + 0.024 * flare_intensity;
			field += (b_r * b_r) / (d_fl * d_fl + 0.0009);
		}

		// 3. Detached erupting CME plasma blobs whipping off the corona during warning/active flares!
		if (flare_intensity > 0.06) {
			for (int j = 0; j < 6; j++) {
				float fj = float(j);
				float prog = fract(TIME * (0.34 + fj * 0.05) + fj * 0.173);
				float ea = seed * 0.61 + fj * 1.0472 + sin(fj * 4.3 + TIME * 0.3) * 0.24;
				float er = 1.02 + pow(prog, 1.08) * (0.48 + 0.68 * flare_intensity);
				vec2 dir = vec2(cos(ea), sin(ea));
				vec2 perp = vec2(-dir.y, dir.x);
				float wob = sin(prog * 9.0 + fj * 2.1 + TIME * 2.0) * 0.045 * prog;
				vec2 bp = dir * er + perp * wob;
				// Tapered teardrop tail behind the ejecting blob
				vec2 tail_p = bp - dir * (0.10 + 0.08 * prog);
				float fade = (1.0 - prog) * smoothstep(0.0, 0.12, prog) * flare_intensity;
				float br = (0.042 + 0.035 * (1.0 - prog)) * (0.65 + 0.55 * flare_intensity);
				float d_b = length(p - bp);
				float d_t = sd_segment(p, tail_p, bp);
				field += fade * ((br * br) / (d_b * d_b + 0.0008) + 0.45 * (br * br * 0.55) / (d_t * d_t + 0.0009));
			}
		}

		// Slight turbulent plasma shimmer along the liquid threshold
		float turb = (flare_n - 0.5) * 0.32 + (dither - 0.5) * 0.24;
		float f_q = field + turb;
		if (f_q < 0.78) {
			discard;
		}
		vec3 fc = col_edge.rgb;
		if (f_q > 2.35) {
			fc = col_core.rgb;
		} else if (f_q > 1.50) {
			fc = col_mid.rgb;
		} else if (f_q > 1.06) {
			fc = col_flare.rgb;
		}
		COLOR = vec4(fc, 0.96);
	} else {
		float z = sqrt(max(0.0, 1.0 - r * r));
		vec2 sph = p / (z + 1.0);
		float n1 = fbm(sph * 5.2 + vec2(TIME * 0.14, -TIME * 0.08));
		float n2 = fbm(sph * 8.4 + vec2(-TIME * 0.10 + n1 * 1.4, TIME * 0.12));
		float heat = clamp(z * 0.58 + n2 * 0.62 - 0.10 + flare_intensity * 0.10, 0.0, 1.0);
		float q = clamp(heat + (dither - 0.5) * 0.22, 0.0, 0.999);
		vec3 rgb = col_edge.rgb;
		if (q > 0.72) rgb = col_core.rgb;
		else if (q > 0.44) rgb = col_mid.rgb;
		else if (q > 0.22) rgb = col_flare.rgb;
		COLOR = vec4(rgb, 1.0);
	}
}
