class_name CitadelRenderer
extends RefCounted
## Live 9-Layer Articulated Citadel Carrier Renderer!
## Renders Kevin's custom 64x64 Procreate Citadel layers in exact Z-order with:
##  - Live pulsing Core Reactor plasma glow behind the Core Shielding slats (scales with thrust/Supercruise!)
##  - Subtle dynamic Canard sweep on maneuvers / Supercruise
##  - Crisp glowing Service Lights, Forward Lightbar & pulsing Bridge Navigation Strobes

const LAYER_DIR := "res://assets/sprites/ships/citadel"
const CANVAS_SIZE := Vector2(64.0, 64.0)
# Exact bounding box of the 9-layer Citadel inside the 64x64 Procreate canvas: (4, 13) -> (55, 46) = 51x33
const HULL_CENTER_PX := Vector2(29.5, 29.5)
const HULL_SIZE_PX := Vector2(51.0, 33.0)

const LAYER_KEYS := [
	"hardpoints",
	"canards",
	"core_reactor",
	"core_shielding",
	"service_module",
	"forward_section",
	"service_lights",
	"forward_lightbar",
	"forward_lighting",
]

static var _textures: Dictionary = {}
static var _loaded: bool = false


static func ensure_loaded() -> bool:
	if _loaded:
		return _textures.size() >= LAYER_KEYS.size() and _textures.get("forward_section") != null
	_loaded = true
	_textures.clear()
	for k in LAYER_KEYS:
		var path := "%s/%s.png" % [LAYER_DIR, k]
		var tex: ImageTexture = null
		if ResourceLoader.exists(path):
			var res := ResourceLoader.load(path)
			if res is Texture2D:
				var im := (res as Texture2D).get_image()
				if im != null and not im.is_empty():
					if im.is_compressed():
						im.decompress()
					im.convert(Image.FORMAT_RGBA8)
					tex = ImageTexture.create_from_image(im)
		if tex == null and FileAccess.file_exists(path):
			var im2 := Image.new()
			if im2.load(path) == OK:
				im2.convert(Image.FORMAT_RGBA8)
				tex = ImageTexture.create_from_image(im2)
		_textures[k] = tex
	return _textures.get("forward_section") != null and _textures.get("core_reactor") != null


static func draw_citadel(
	canvas: CanvasItem,
	draw_size: Vector2,
	anim_t: float,
	thrust_level: float = 0.0,
	supercruise: bool = false,
	dock_active: bool = false,
	maneuver_amt: float = 0.0,
	tint: Color = Color.WHITE,
	lightbar_on: bool = false
) -> bool:
	if not ensure_loaded():
		return false

	# Map the 51x33 hull inside the 64x64 canvas cleanly onto draw_size (centered at local (0,0)!)
	var sx := draw_size.x / HULL_SIZE_PX.x
	var sy := draw_size.y / HULL_SIZE_PX.y
	var scaled_canvas := Vector2(CANVAS_SIZE.x * sx, CANVAS_SIZE.y * sy)
	var top_left := Vector2(-HULL_CENTER_PX.x * sx, -HULL_CENTER_PX.y * sy)

	# 0. Volumetric Forward Lightbar Floodlight Cone (ready for Dark Miasma stellar systems!)
	if lightbar_on:
		var emit_x := (39.5 - HULL_CENTER_PX.x) * sx + 4.0
		var shimmer := 0.92 + 0.08 * sin(anim_t * 7.5)
		var outer_len := 520.0
		var mid_len := 360.0
		var core_len := 210.0
		canvas.draw_colored_polygon(PackedVector2Array([
			Vector2(emit_x, -6.0),
			Vector2(emit_x + outer_len, -138.0),
			Vector2(emit_x + outer_len, 138.0),
			Vector2(emit_x, 6.0),
		]), Color(0.62, 0.92, 1.0, 0.075 * shimmer))
		canvas.draw_colored_polygon(PackedVector2Array([
			Vector2(emit_x, -4.5),
			Vector2(emit_x + mid_len, -76.0),
			Vector2(emit_x + mid_len, 76.0),
			Vector2(emit_x, 4.5),
		]), Color(0.76, 0.96, 1.0, 0.115 * shimmer))
		canvas.draw_colored_polygon(PackedVector2Array([
			Vector2(emit_x, -3.0),
			Vector2(emit_x + core_len, -32.0),
			Vector2(emit_x + core_len, 32.0),
			Vector2(emit_x, 3.0),
		]), Color(0.92, 0.99, 1.0, 0.16 * shimmer))

	var draw_layer := func(k: String, mod: Color = Color.WHITE, offset_px: Vector2 = Vector2.ZERO, extra_scale_y: float = 1.0) -> void:
		var tex: ImageTexture = _textures.get(k, null)
		if tex == null:
			return
		var r := Rect2(
			Vector2(top_left.x + offset_px.x * sx, top_left.y * extra_scale_y + offset_px.y * sy),
			Vector2(scaled_canvas.x, scaled_canvas.y * extra_scale_y)
		)
		canvas.draw_texture_rect(tex, r, false, mod * tint)

	# 1. Hardpoint mounting lugs (bottom layer)
	draw_layer.call("hardpoints", Color.WHITE)

	# 2. Twin Forward Canards — subtly flare outward during Supercruise or active RCS maneuvering!
	var canard_spread := 1.0 + (0.075 if supercruise else (0.035 * clampf(absf(maneuver_amt), 0.0, 1.0)))
	var canard_shift_x := -0.7 if supercruise else 0.0
	draw_layer.call("canards", Color.WHITE, Vector2(canard_shift_x, 0.0), canard_spread)

	# 3. Core Reactor (sits right behind the Core Shielding slats!) — live pulsing fusion plasma glow!
	var reactor_hz := 9.0 if supercruise else (5.5 if thrust_level > 0.1 else 2.4)
	var reactor_wave := 0.5 + 0.5 * sin(anim_t * reactor_hz)
	var r_boost := (1.55 + reactor_wave * 0.45) if supercruise else (lerpf(0.95, 1.48, clampf(thrust_level, 0.0, 1.0)) + reactor_wave * 0.22)
	var reactor_mod := Color(0.88 * r_boost, 1.05 * r_boost, 1.25 * r_boost, 1.0)
	# Subtle additive-feel reactor plasma glow behind the shielding viewport slots
	var glow_a := (0.28 + reactor_wave * 0.14) if supercruise else (0.10 + thrust_level * 0.14 + reactor_wave * 0.05)
	canvas.draw_circle(Vector2(-4.5 * sx, 0.0), 9.5 * sx, Color(0.28, 0.88, 1.0, glow_a))
	draw_layer.call("core_reactor", reactor_mod)

	# 4. Core Shielding armored ribs (masks & frames the glowing reactor core!)
	draw_layer.call("core_shielding", Color.WHITE)

	# 5. Aft Service / Engineering Module
	draw_layer.call("service_module", Color.WHITE)

	# 6. Forward Armored Command Section & Panoramic Bridge
	draw_layer.call("forward_section", Color.WHITE)

	# 7. Aft Service Status Lights (steady glow + gentle engineering heartbeat)
	var svc_pulse := 0.85 + 0.35 * (0.5 + 0.5 * sin(anim_t * 3.8))
	if dock_active:
		svc_pulse = 1.35
	draw_layer.call("service_lights", Color(svc_pulse, svc_pulse, svc_pulse, 1.0))

	# 8. Forward Bridge Lightbar (blazing bright when Lightbar Floodlight is toggled ON!)
	var bar_boost := 2.15 if lightbar_on else (1.45 if (supercruise or dock_active) else (1.05 + thrust_level * 0.28))
	draw_layer.call("forward_lightbar", Color(bar_boost, bar_boost * 1.05, bar_boost * 1.14, 1.0))
	if lightbar_on:
		var lx := (39.5 - HULL_CENTER_PX.x) * sx
		canvas.draw_circle(Vector2(lx, 0.0), 7.0, Color(0.75, 0.96, 1.0, 0.42))
		canvas.draw_line(Vector2(lx, -10.0), Vector2(lx, 10.0), Color(0.90, 0.99, 1.0, 0.65), 1.6)

	# 9. Forward Navigation / Running Strobe Lights (crisp double-blink aviation beacon pulse!)
	var strobe_phase := fmod(anim_t * 1.15, 1.0)
	var strobe_on := (strobe_phase < 0.12) or (strobe_phase > 0.20 and strobe_phase < 0.30) or dock_active
	var nav_b := 1.45 if strobe_on else 0.72
	draw_layer.call("forward_lighting", Color(nav_b, nav_b, nav_b, 1.0))

	return true
