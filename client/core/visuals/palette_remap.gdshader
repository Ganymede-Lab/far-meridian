shader_type canvas_item;
// 5-Stop PlanetAppearance Palette-Remap Shader (GL Compatibility / ES 3.0 safe).
// Drop any modular grayscale or monochrome-ramp 16x16 / 32x32 RPG tileset PNG onto a TileMapLayer
// with this shader and it automatically recolors 1:1 with the planet's orbital PixelPlanets palette!

uniform vec4 col_0 : source_color = vec4(0.87, 0.72, 0.49, 1.0); // highlight
uniform vec4 col_1 : source_color = vec4(0.69, 0.53, 0.31, 1.0); // lit midtone
uniform vec4 col_2 : source_color = vec4(0.47, 0.34, 0.20, 1.0); // mid cliff
uniform vec4 col_3 : source_color = vec4(0.25, 0.18, 0.11, 1.0); // deep shade
uniform vec4 col_4 : source_color = vec4(0.10, 0.07, 0.04, 1.0); // ink outline / umbra
uniform float remap_strength : hint_range(0.0, 1.0) = 1.0;

void fragment() {
	vec4 tex = texture(TEXTURE, UV);
	if (tex.a < 0.01) {
		discard;
	}
	float lum = dot(tex.rgb, vec3(0.299, 0.587, 0.114));
	vec3 mapped = col_4.rgb;
	if (lum > 0.78) mapped = col_0.rgb;
	else if (lum > 0.56) mapped = col_1.rgb;
	else if (lum > 0.36) mapped = col_2.rgb;
	else if (lum > 0.18) mapped = col_3.rgb;
	COLOR = vec4(mix(tex.rgb, mapped, remap_strength), tex.a) * COLOR;
}
