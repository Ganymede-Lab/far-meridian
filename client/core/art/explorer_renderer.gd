class_name ExplorerRenderer
extends RefCounted
## Live 10-Layer Articulated Frontier Explorer Renderer!
## Renders Kevin's custom 40x40 Procreate Frontier Explorer layers in exact Z-order with:
##  - Modular Base Hull + swappable Paint Livery layers ("frontier_survey" default, "stock" industrial)
##  - Live pulsing aft Engine_Core plasma glow (scales dynamically with thrust & Supercruise!)
##  - Double-blink port/starboard wingtip navigation strobes matching the Citadel Carrier

const LAYER_DIR := "res://assets/sprites/ships/explorer"
const CANVAS_SIZE := Vector2(40.0, 40.0)
# Exact bounding box of the 10-layer Frontier Explorer inside the 40x40 Procreate canvas: (1, 6) -> (36, 30) = 36x25
const HULL_CENTER_PX := Vector2(19.0, 18.5)
const HULL_SIZE_PX := Vector2(36.0, 25.0)
const ENGINE_CORE_PX := Vector2(8.5, 18.5)

const LAYER_KEYS := [
	"underbody",
	"underbody_livery_survey",
	"wing_group",
	"wing_group_livery_survey",
	"engine_group",
	"engine_core",
	"fuselage",
	"fuselage_livery_survey",
	"fuselage_rim",
	"fuselage_rim_livery_survey",
]

static var _textures: Dictionary = {}
static var _loaded: bool = false


static func ensure_loaded() -> bool:
	if _loaded:
		return _textures.get("fuselage") != null and _textures.get("engine_core") != null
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
	return _textures.get("fuselage") != null and _textures.get("engine_core") != null


static func draw_explorer(
	canvas: CanvasItem,
	draw_size: Vector2,
	anim_t: float,
	thrust_level: float = 0.0,
	supercruise: bool = false,
	tint: Color = Color.WHITE,
	livery: String = "frontier_survey"
) -> bool:
	if not ensure_loaded():
		return false

	var sx := draw_size.x / HULL_SIZE_PX.x
	var sy := draw_size.y / HULL_SIZE_PX.y
	var scaled_canvas := Vector2(CANVAS_SIZE.x * sx, CANVAS_SIZE.y * sy)
	var top_left := Vector2(-HULL_CENTER_PX.x * sx, -HULL_CENTER_PX.y * sy)
	var use_survey := (livery == "frontier_survey")

	var draw_layer := func(k: String, mod: Color = Color.WHITE) -> void:
		var tex: ImageTexture = _textures.get(k, null)
		if tex == null:
			return
		canvas.draw_texture_rect(tex, Rect2(top_left, scaled_canvas), false, mod * tint)

	# 1. Underbody + optional Frontier Survey paint
	draw_layer.call("underbody", Color.WHITE)
	if use_survey:
		draw_layer.call("underbody_livery_survey", Color.WHITE)

	# 2. Swept Delta Wing Group + optional Frontier Survey paint
	draw_layer.call("wing_group", Color.WHITE)
	if use_survey:
		draw_layer.call("wing_group_livery_survey", Color.WHITE)

	# 3. Aft Engine Thruster Shroud
	draw_layer.call("engine_group", Color.WHITE)

	# 4. Live Pulsing Aft Plasma Engine Core (brightens & surges with thrust / Supercruise!)
	var core_hz := 10.5 if supercruise else (6.0 if thrust_level > 0.1 else 2.6)
	var core_wave := 0.5 + 0.5 * sin(anim_t * core_hz)
	var c_boost := (1.55 + core_wave * 0.45) if supercruise else (lerpf(0.95, 1.48, clampf(thrust_level, 0.0, 1.0)) + core_wave * 0.20)
	var core_pos := Vector2((ENGINE_CORE_PX.x - HULL_CENTER_PX.x) * sx, (ENGINE_CORE_PX.y - HULL_CENTER_PX.y) * sy)
	var glow_a := (0.34 + core_wave * 0.16) if supercruise else (0.12 + thrust_level * 0.18 + core_wave * 0.06)
	canvas.draw_circle(core_pos, 5.2 * sx, Color(0.24, 0.90, 1.0, glow_a))
	draw_layer.call("engine_core", Color(0.86 * c_boost, 1.05 * c_boost, 1.24 * c_boost, 1.0))

	# 5. Main Fuselage & Cockpit Canopy + optional Frontier Survey gold-amber stripe livery
	draw_layer.call("fuselage", Color.WHITE)
	if use_survey:
		draw_layer.call("fuselage_livery_survey", Color.WHITE)

	# 6. Outer Fuselage Rim + optional Frontier Survey gold nose trim
	draw_layer.call("fuselage_rim", Color.WHITE)
	if use_survey:
		draw_layer.call("fuselage_rim_livery_survey", Color.WHITE)

	# 7. Crisp double-blink aerospace wingtip navigation strobes (Port Red / Starboard Green)
	var strobe_cyc := fposmod(anim_t, 2.2)
	if strobe_cyc < 0.11 or (strobe_cyc > 0.22 and strobe_cyc < 0.33):
		var port_tip := Vector2((3.5 - HULL_CENTER_PX.x) * sx, (7.0 - HULL_CENTER_PX.y) * sy)
		var stbd_tip := Vector2((3.5 - HULL_CENTER_PX.x) * sx, (29.5 - HULL_CENTER_PX.y) * sy)
		canvas.draw_circle(port_tip, 1.8 * sx, Color(1.0, 0.28, 0.30, 0.92))
		canvas.draw_circle(stbd_tip, 1.8 * sx, Color(0.28, 1.0, 0.52, 0.92))

	return true
