class_name ToxicHulkRig
extends RefCounted
## Milestone 9.1 — 26-Layer Articulated Pixel-Art Mini-Boss Renderer for the Toxic Hulk!
## Loads all 26 aligned 96x64 Procreate layers (Toxic_Hulk-1..26.png) and animates:
##  1) 7 Dorsal Carapace Armor Plates (8..14) that bristle/stand up in a rolling wave on initial aggro!
##  2) 9-Segment Forward-Kinematics Scorpion Tail (26->18) with idle wave, aggro cock-back, acid whip & venom drip!
##  3) 6 Alternating Tripod Scurry Legs (1..3 far, 5..7 near) synced to ground speed!
##  4) Hinged Mandible Jaw (15..16) & Armored Head (17) snapping open during aggro roar!

const LAYER_DIR := "res://assets/sprites/enemies/toxic_hulk"
const CANVAS_W := 96.0
const CANVAS_H := 64.0
const BODY_ANCHOR := Vector2(48.0, 46.0)
const DRAW_SCALE := 1.25 # 120 x 80 world px — imposing mid-tier boss next to 28px astronaut!

static var _textures: Array[ImageTexture] = []
static var _loaded: bool = false

# Exact joint pivots measured directly from Kevin's 96x64 Procreate layer bounds
const FAR_LEGS := [
	{"layer": 1, "pivot": Vector2(66.0, 48.0), "phase": 0.0},
	{"layer": 2, "pivot": Vector2(51.0, 50.0), "phase": PI},
	{"layer": 3, "pivot": Vector2(34.0, 46.0), "phase": 0.0},
]
const NEAR_LEGS := [
	{"layer": 5, "pivot": Vector2(54.0, 44.0), "phase": PI},
	{"layer": 6, "pivot": Vector2(42.0, 41.0), "phase": 0.0},
	{"layer": 7, "pivot": Vector2(32.0, 42.0), "phase": PI},
]
# 7 overlapping dorsal armor plates (rear 8 -> front collar 14) for rolling stand-up aggro bristle!
const DORSAL_PLATES := [
	{"layer": 8,  "pivot": Vector2(28.0, 39.0), "max_rad": -0.74, "wave_i": 6},
	{"layer": 9,  "pivot": Vector2(36.0, 36.0), "max_rad": -0.68, "wave_i": 5},
	{"layer": 10, "pivot": Vector2(46.0, 38.0), "max_rad": -0.62, "wave_i": 4},
	{"layer": 11, "pivot": Vector2(50.0, 37.0), "max_rad": -0.58, "wave_i": 3},
	{"layer": 12, "pivot": Vector2(55.0, 35.0), "max_rad": -0.52, "wave_i": 2},
	{"layer": 13, "pivot": Vector2(61.0, 39.0), "max_rad": -0.46, "wave_i": 1},
	{"layer": 14, "pivot": Vector2(66.0, 40.0), "max_rad": -0.36, "wave_i": 0},
]
# 9-segment scorpion tail chain from Base (26) up to Glowing Venom Stinger (18)
# Exact overlap-seam pivots measured from Kevin's 96x64 Procreate layer bounds so links never gap!
const TAIL_CHAIN := [
	{"layer": 26, "pivot": Vector2(27.0, 39.0), "weight": 0.12},
	{"layer": 25, "pivot": Vector2(23.5, 34.0), "weight": 0.13},
	{"layer": 24, "pivot": Vector2(20.5, 29.0), "weight": 0.14},
	{"layer": 23, "pivot": Vector2(18.0, 24.0), "weight": 0.14},
	{"layer": 22, "pivot": Vector2(17.0, 18.5), "weight": 0.15},
	{"layer": 21, "pivot": Vector2(18.0, 12.0), "weight": 0.16},
	{"layer": 20, "pivot": Vector2(22.5, 7.5),  "weight": 0.17},
	{"layer": 19, "pivot": Vector2(27.5, 6.5),  "weight": 0.18},
	{"layer": 18, "pivot": Vector2(34.5, 8.0),  "weight": 0.22},
]


static func ensure_loaded() -> bool:
	if _loaded:
		return _textures.size() >= 27
	_loaded = true
	_textures.clear()
	_textures.append(null) # 1-indexed so _textures[1..26] matches Toxic_Hulk-1..26.png!
	for i in range(1, 27):
		var path := "%s/Toxic_Hulk-%d.png" % [LAYER_DIR, i]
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
		_textures.append(tex)
	return _textures.size() >= 27 and _textures[4] != null


static func _draw_part(canvas: CanvasItem, layer_idx: int, parent_xf: Transform2D, pivot_px: Vector2, rot_rad: float, mod: Color, extra_off: Vector2 = Vector2.ZERO) -> Transform2D:
	var tex: ImageTexture = _textures[layer_idx]
	var local_p := pivot_px - BODY_ANCHOR + extra_off
	var xf := parent_xf * Transform2D(0.0, local_p) * Transform2D(rot_rad, Vector2.ZERO)
	if tex != null:
		canvas.draw_set_transform_matrix(xf)
		canvas.draw_texture_rect(tex, Rect2(-pivot_px, Vector2(CANVAS_W, CANVAS_H)), false, mod)
	return xf


static func draw_hulk(
	canvas: CanvasItem,
	cr: Dictionary,
	anim_t: float,
	font: Font
) -> void:
	if not ensure_loaded():
		return
	var pos: Vector2 = cr["pos"]
	var facing: float = -1.0 if float(cr.get("facing_x", 1.0)) < 0.0 else 1.0
	var flare: float = clampf(float(cr.get("plate_flare", 0.0)), 0.0, 1.0)
	var whip: float = float(cr.get("tail_whip", 0.0)) # -1 = cocked back, +1 = struck forward
	var stride: float = float(cr.get("stride_phase", 0.0))
	var speed_ratio: float = clampf(float(cr.get("move_speed_ratio", 0.0)), 0.0, 1.6)
	var hit_fl: bool = float(cr.get("hit_flash", 0.0)) > 0.0
	var state_s: String = String(cr.get("boss_state", "patrol"))
	var mod := Color(2.1, 2.1, 2.1, 1.0) if hit_fl else Color.WHITE

	# Grounded boss shadow + toxic aura pulse during Aggro Plate-Flare!
	canvas.draw_circle(pos + Vector2(0.0, 16.0), 34.0, Color(0.0, 0.0, 0.0, 0.42))
	if flare > 0.05 or state_s == "charging":
		var ap := 0.5 + 0.5 * sin(anim_t * 16.0)
		canvas.draw_arc(pos + Vector2(0.0, 10.0), 38.0 + flare * 10.0, 0.0, TAU, 28, Color(0.55, 1.0, 0.22, (0.28 + ap * 0.25) * maxf(flare, 0.5)), 2.6, true)

	# Root body bob & aggressive charge lean
	var body_bob := sin(stride * 2.0) * 1.4 * minf(1.0, speed_ratio) - flare * 2.2
	var body_lean := (0.09 if state_s == "charging" else (-0.07 * flare))
	var root_xf := Transform2D(0.0, pos + Vector2(0.0, body_bob))
	root_xf = root_xf.scaled_local(Vector2(DRAW_SCALE * facing, DRAW_SCALE))
	var torso_xf := root_xf * Transform2D(body_lean, Vector2.ZERO)

	# 1. Far Background Legs (layers 1..3)
	for lg in FAR_LEGS:
		var ph := stride + float(lg["phase"])
		var swing := sin(ph) * 0.28 * speed_ratio
		var lift := maxf(0.0, -cos(ph)) * 2.2 * speed_ratio
		_draw_part(canvas, int(lg["layer"]), torso_xf, lg["pivot"], swing, mod, Vector2(0.0, -lift))

	# 2. Core Underbody Torso (layer 4)
	_draw_part(canvas, 4, torso_xf, BODY_ANCHOR, 0.0, mod)

	# Exposed glowing neon-green toxic spine glow visible ONLY as the dorsal plates stand up!
	if flare > 0.12:
		canvas.draw_set_transform_matrix(torso_xf)
		canvas.draw_line(
			Vector2(28.0, 37.0) - BODY_ANCHOR,
			Vector2(64.0, 36.0) - BODY_ANCHOR,
			Color(0.62, 1.0, 0.24, flare * 0.72),
			4.0,
			true
		)

	# 3. Near Foreground Legs (layers 5..7)
	for lg in NEAR_LEGS:
		var ph := stride + float(lg["phase"])
		var swing := sin(ph) * 0.30 * speed_ratio
		var lift := maxf(0.0, -cos(ph)) * 2.6 * speed_ratio
		_draw_part(canvas, int(lg["layer"]), torso_xf, lg["pivot"], swing, mod, Vector2(0.0, -lift))

	# 4. 7 Individual Dorsal Carapace Plates (layers 8..14) — Rolling Stand-Up Aggro Bristle!
	for pl in DORSAL_PLATES:
		var wi := float(pl["wave_i"]) / 6.0
		# Front plates bristle first, rolling backward in a fierce wave!
		var local_f := clampf((flare * 1.45) - wi * 0.42, 0.0, 1.0)
		var ease_f := 1.0 - pow(1.0 - local_f, 2.2)
		var shiver := sin(anim_t * 32.0 + wi * 5.0) * 0.04 * ease_f
		var p_rot := float(pl["max_rad"]) * ease_f + shiver
		var p_lift := Vector2(0.0, -2.4 * ease_f)
		_draw_part(canvas, int(pl["layer"]), torso_xf, pl["pivot"], p_rot, mod, p_lift)

	# 5. Articulated Head & Parent-Tracked Mandible Pincers (layers 15, 16, 17)
	# Both Left Mandible (15) & Right Pincer (16) are parented directly to the Head's exact transform
	# so neither pincer ever detaches or floats during roar, bristle, or charge!
	var head_piv := Vector2(66.0, 41.0)
	var head_rot := -0.14 * flare + (0.10 if state_s == "charging" else 0.0)
	var head_xf := torso_xf * Transform2D(0.0, head_piv - BODY_ANCHOR) * Transform2D(head_rot, Vector2.ZERO)
	var snap_chatter := maxf(0.0, sin(anim_t * 14.0)) * (0.14 if (state_s == "flare" or state_s == "charging") else 0.04)
	var jaw_open := (0.28 * flare) + snap_chatter

	# Layer 16 (Right/Far Pincer — anchored directly to front jaw socket (76.0, 47.0) on Head!)
	var r_pinc_piv := Vector2(76.0, 47.0)
	var r_pinc_xf := head_xf * Transform2D(0.0, r_pinc_piv - head_piv) * Transform2D(jaw_open * 0.52, Vector2.ZERO)
	if _textures[16] != null:
		canvas.draw_set_transform_matrix(r_pinc_xf)
		canvas.draw_texture_rect(_textures[16], Rect2(-r_pinc_piv, Vector2(CANVAS_W, CANVAS_H)), false, mod)

	# Layer 15 (Left/Near Mandible — anchored directly to lower jaw hinge (67.0, 45.0) on Head!)
	var l_mand_piv := Vector2(67.0, 45.0)
	var l_mand_xf := head_xf * Transform2D(0.0, l_mand_piv - head_piv) * Transform2D(jaw_open * 0.72, Vector2.ZERO)
	if _textures[15] != null:
		canvas.draw_set_transform_matrix(l_mand_xf)
		canvas.draw_texture_rect(_textures[15], Rect2(-l_mand_piv, Vector2(CANVAS_W, CANVAS_H)), false, mod)

	# Layer 17 (Armored Head & Glowing Green Eye — drawn over mandible roots for seamless overlap!)
	if _textures[17] != null:
		canvas.draw_set_transform_matrix(head_xf)
		canvas.draw_texture_rect(_textures[17], Rect2(-head_piv, Vector2(CANVAS_W, CANVAS_H)), false, mod)

	# 6. 9-Segment Forward-Kinematics Scorpion Tail (26 -> 18) + Animated Venom Drip!
	var cur_xf := torso_xf
	var prev_piv := BODY_ANCHOR
	var stinger_tip_world := pos
	for ti in range(TAIL_CHAIN.size()):
		var seg: Dictionary = TAIL_CHAIN[ti]
		var l_idx: int = int(seg["layer"])
		var piv: Vector2 = seg["pivot"]
		var w: float = float(seg["weight"])
		var idle_sway := sin(anim_t * 3.2 - float(ti) * 0.48) * 0.055
		# During Aggro Flare tail cocks back (-), during Whip Attack it snaps sharply forward (+)
		# Tightened per-link bend + overlap-seam pivots keep all 9 armor rings 100% socket-locked!
		var pose_ang := (-0.17 * flare + 0.25 * whip) * w * 1.95
		var seg_rot := idle_sway + pose_ang
		var rel := piv - prev_piv
		cur_xf = cur_xf * Transform2D(0.0, rel) * Transform2D(seg_rot, Vector2.ZERO)
		prev_piv = piv
		var tex: ImageTexture = _textures[l_idx]
		if tex != null:
			canvas.draw_set_transform_matrix(cur_xf)
			canvas.draw_texture_rect(tex, Rect2(-piv, Vector2(CANVAS_W, CANVAS_H)), false, mod)
		if l_idx == 18:
			# World-space venom stinger tip for animated dripping acid drop!
			stinger_tip_world = cur_xf * (Vector2(41.0, 20.0) - piv)

	# Reset transform before drawing world-space venom droplets & boss HUD bar
	canvas.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	# Animated dripping neon-green venom droplet falling from the articulated stinger tip!
	var drip_p := fmod(anim_t * 0.95 + float(int(cr.get("id", "0").hash()) % 7) * 0.13, 1.0)
	var drip_pos := stinger_tip_world + Vector2(0.0, drip_p * drip_p * 26.0)
	var drip_a := (1.0 - drip_p) * 0.92
	canvas.draw_circle(drip_pos, lerpf(2.6, 1.4, drip_p), Color(0.64, 1.0, 0.24, drip_a))
	canvas.draw_circle(stinger_tip_world, 3.2 + flare * 2.4, Color(0.62, 1.0, 0.22, 0.28 + flare * 0.35))

	# Boss Overhead Health Bar & State Callout
	var bw := 78.0
	var hp_f := clampf(float(cr["hp"]) / maxf(1.0, float(cr["max_hp"])), 0.0, 1.0)
	var bar_pos := pos + Vector2(-bw * 0.5, -56.0)
	canvas.draw_rect(Rect2(bar_pos - Vector2(1.0, 1.0), Vector2(bw + 2.0, 7.0)), Color(0.04, 0.06, 0.09, 0.92))
	canvas.draw_rect(Rect2(bar_pos, Vector2(bw * hp_f, 5.0)), Color(0.58, 1.0, 0.24))
	canvas.draw_rect(Rect2(bar_pos - Vector2(1.0, 1.0), Vector2(bw + 2.0, 7.0)), Color(0.75, 1.0, 0.38, 0.78), false, 1.2)
	if font != null:
		var tag := "☠ TOXIC HULK"
		if state_s == "flare":
			tag = "☠ TOXIC HULK  [BRISTLING!]"
		elif state_s == "charging":
			tag = "☠ TOXIC HULK  [CHARGING!]"
		elif state_s == "spitting":
			tag = "☠ TOXIC HULK  [ACID WHIP!]"
		canvas.draw_string(font, bar_pos + Vector2(-12.0, -5.0), tag, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0.74, 1.0, 0.34))
