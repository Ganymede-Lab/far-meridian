class_name SkiffRenderer
extends RefCounted
## Layered Procreate Renderer for Kevin's `Zephyr Chase` Walkable Repulsor Skiff.
## Draws the 5 aligned 50x30 layers (grayscale base + swappable Sand Frontier livery)
## with grounded hover shadow, pulsing twin rear thruster plumes, and bow helm glow.

const BASE_DIR := "res://assets/sprites/vehicles/zephyr_chase/"
const DRAW_SIZE := Vector2(64.0, 38.0) # Crisp walkable deck scale (~1.28x native 50x30 px, properly smaller than landed Explorer!)
const DECK_MIN_X := -15.0
const DECK_MAX_X := 17.0
const DECK_HALF_Y := 8.5
const HELM_LOCAL_POS := Vector2(16.0, 0.0)

static var _cache: Dictionary = {}
static var _loaded: bool = false


static func _load_tex(fname: String) -> Texture2D:
	var path := BASE_DIR + fname
	if ResourceLoader.exists(path):
		var res := load(path)
		if res is Texture2D:
			return res
	var abs_p := ProjectSettings.globalize_path(path)
	if FileAccess.file_exists(abs_p):
		var img := Image.load_from_file(abs_p)
		if img != null and not img.is_empty():
			return ImageTexture.create_from_image(img)
	return null


static func ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	for key in [
		"engine_group",
		"interior_base",
		"frame_base",
		"livery_sand_frontier_interior",
		"livery_sand_frontier_frame",
	]:
		var tex := _load_tex(key + ".png")
		if tex != null:
			_cache[key] = tex


static func has_art() -> bool:
	ensure_loaded()
	return _cache.has("frame_base") and _cache.has("interior_base")


static func get_layer(key: String) -> Texture2D:
	ensure_loaded()
	return _cache.get(key, null)


static func draw_skiff(
	canvas: CanvasItem,
	world_pos: Vector2,
	angle: float,
	anim_t: float,
	speed_ratio: float = 0.0,
	boosting: bool = false,
	helm_active: bool = false,
	livery: String = "sand_frontier"
) -> void:
	ensure_loaded()
	var bob_y: float = sin(anim_t * 3.4) * 1.4
	var draw_pos := world_pos + Vector2(0.0, bob_y)
	var half := DRAW_SIZE * 0.5
	var rect := Rect2(-half, DRAW_SIZE)

	# 1. Soft grounded hover shadow + subtle repulsor cushion glow
	canvas.draw_set_transform(world_pos + Vector2(2.0, 9.0), angle, Vector2.ONE)
	canvas.draw_rect(Rect2(-half * 0.86, DRAW_SIZE * 0.86), Color(0.0, 0.0, 0.0, 0.30))
	var glow_a := 0.10 + clampf(speed_ratio, 0.0, 1.0) * 0.14 + (0.14 if boosting else 0.0)
	canvas.draw_rect(Rect2(-half * 0.92, DRAW_SIZE * 0.92), Color(0.28, 0.92, 1.0, glow_a), false, 2.2)
	canvas.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	# 2. Local transform for hull + twin rear thruster jets
	canvas.draw_set_transform(draw_pos, angle, Vector2.ONE)

	# Twin rear engine flames (x ~ -31, y ~ +/-5.5 in 64x38 scale)
	var thrust_amt := clampf(speed_ratio, 0.0, 1.0)
	if thrust_amt > 0.05 or boosting:
		var flicker := 0.85 + 0.15 * sin(anim_t * 42.0)
		var plen := (8.0 + thrust_amt * 15.0 + (11.0 if boosting else 0.0)) * flicker
		var pw := 3.4 if boosting else 2.6
		var outer_c := Color(0.28, 0.94, 1.0, 0.82) if boosting else Color(1.0, 0.62, 0.20, 0.78)
		var core_c := Color(0.92, 1.0, 1.0, 0.96) if boosting else Color(1.0, 0.96, 0.76, 0.94)
		for ny in [-5.8, 5.8]:
			canvas.draw_colored_polygon(PackedVector2Array([
				Vector2(-half.x + 1.5, ny - pw),
				Vector2(-half.x - plen, ny),
				Vector2(-half.x + 1.5, ny + pw),
			]), outer_c)
			canvas.draw_colored_polygon(PackedVector2Array([
				Vector2(-half.x + 1.5, ny - pw * 0.52),
				Vector2(-half.x - plen * 0.58, ny),
				Vector2(-half.x + 1.5, ny + pw * 0.52),
			]), core_c)

	# Draw stacked modular Procreate layers (base grayscale + Sand Frontier livery overlay)
	var order: Array[String] = ["engine_group", "interior_base"]
	if livery == "sand_frontier":
		order.append("livery_sand_frontier_interior")
	order.append("frame_base")
	if livery == "sand_frontier":
		order.append("livery_sand_frontier_frame")

	for lk in order:
		var tex: Texture2D = _cache.get(lk, null)
		if tex != null:
			canvas.draw_texture_rect(tex, rect, false)

	# Subtle glowing cyan bow helm beacon so players immediately spot the pilot console
	var helm_pulse := 0.55 + 0.45 * sin(anim_t * 5.0)
	canvas.draw_circle(HELM_LOCAL_POS + Vector2(3.0, 0.0), 3.0 if helm_active else 2.2, Color(0.32, 0.96, 1.0, 0.35 + helm_pulse * 0.35))
	canvas.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
