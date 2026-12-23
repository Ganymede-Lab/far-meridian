extends Control
## Cinematic Side-Profile / Angled Isometric Warp Transit & Quantum Gate Loading Overlay.
## Outlives scene-swap loading cleanly with a configurable default commitment duration
## (preventing instant warp-griefing or instant combat fleeing in future PvP/co-op!).
## Fades in over the origin map, swaps SolarSystem invisibly at midpoint, flies the active
## ship through a streaking 3D-perspective slipstream tunnel, then flashes out seamlessly
## into the live Jump Gate Exit glide or Hyper-Warp deceleration reveal!

signal midpoint_load_ready()
signal transit_finished()

const FADE_IN_SEC := 0.34
const FLASH_OUT_SEC := 0.48

var active: bool = false
var _elapsed: float = 0.0
var _total_dur_sec: float = 4.2
var _midpoint_sec: float = 0.45
var _flash_start_sec: float = 3.72
var _midpoint_fired: bool = false
var _is_gate_jump: bool = false
var _ship_class: String = "explorer"
var _ship_tex: Texture2D = null
var _from_label: String = ""
var _to_label: String = ""
var _ly_dist: float = 1.0
var _streaks: Array[Dictionary] = []
var _dust_motes: Array[Dictionary] = []


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false
	_init_streaks()


func _sync_viewport_rect() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


func _init_streaks() -> void:
	_streaks.clear()
	_dust_motes.clear()
	var rng := RandomNumberGenerator.new()
	rng.seed = 4206913
	for _i in range(84):
		var depth := rng.randf_range(0.32, 1.0)
		_streaks.append({
			"x": rng.randf_range(0.0, 1.25),
			"y": rng.randf_range(0.03, 0.97),
			"len": rng.randf_range(65.0, 290.0) * depth,
			"spd": rng.randf_range(0.75, 2.35) * depth,
			"w": lerpf(1.0, 3.2, depth),
			"hue": rng.randf(),
			"alpha": rng.randf_range(0.26, 0.90) * depth,
		})
	for _j in range(36):
		_dust_motes.append({
			"x": rng.randf_range(0.0, 1.2),
			"y": rng.randf_range(0.18, 0.82),
			"spd": rng.randf_range(1.6, 3.4),
			"r": rng.randf_range(1.5, 3.8),
			"alpha": rng.randf_range(0.25, 0.72),
		})


func compute_transit_duration(is_gate_jump: bool, ly_dist: float) -> float:
	if is_gate_jump:
		return clampf(GameCatalog.ft("warp_gate_transit_sec", 3.8), 2.2, 8.0)
	var base_s := GameCatalog.ft("warp_transit_base_sec", 4.2)
	var per_ly := GameCatalog.ft("warp_transit_sec_per_ly", 0.35)
	var max_s := GameCatalog.ft("warp_transit_max_sec", 7.5)
	return clampf(base_s + maxf(0.0, ly_dist) * per_ly, 2.5, max_s)


func start_transit(ship_class: String, from_label: String, to_label: String, is_gate_jump: bool, ly_dist: float = 1.0) -> void:
	_ship_class = ship_class
	_ship_tex = PixelSprites.make_ship_texture_for_class(ship_class)
	_from_label = from_label
	_to_label = to_label
	_is_gate_jump = is_gate_jump
	_ly_dist = maxf(0.1, ly_dist)
	_elapsed = 0.0
	_midpoint_fired = false

	_total_dur_sec = compute_transit_duration(is_gate_jump, _ly_dist)
	_midpoint_sec = clampf(GameCatalog.ft("warp_midpoint_sec", 0.45), FADE_IN_SEC + 0.05, _total_dur_sec * 0.4)
	_flash_start_sec = maxf(_midpoint_sec + 0.6, _total_dur_sec - FLASH_OUT_SEC)

	if DisplayServer.get_name() == "headless":
		midpoint_load_ready.emit()
		transit_finished.emit()
		return

	_sync_viewport_rect()
	active = true
	visible = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	queue_redraw()


func _process(delta: float) -> void:
	if not active:
		return
	_sync_viewport_rect()
	_elapsed += delta
	if not _midpoint_fired and _elapsed >= _midpoint_sec:
		_midpoint_fired = true
		midpoint_load_ready.emit()
	if _elapsed >= _total_dur_sec:
		active = false
		visible = false
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		transit_finished.emit()
		return
	queue_redraw()


func _draw() -> void:
	if not active:
		return
	var vp := get_viewport_rect().size
	if vp.x < 64.0 or vp.y < 64.0:
		return

	var fade_in := clampf(_elapsed / FADE_IN_SEC, 0.0, 1.0)
	var fade_out := 1.0 - clampf((_elapsed - _flash_start_sec) / maxf(0.08, _total_dur_sec - _flash_start_sec), 0.0, 1.0)
	var master_a := fade_in * fade_out
	var progress := clampf(_elapsed / maxf(0.25, _flash_start_sec), 0.0, 1.0)
	var center := vp * 0.5

	# 1. Deep cosmos slipstream backdrop + horizontal volumetric core band
	var bg_col := Color(0.022, 0.012, 0.064, master_a) if _is_gate_jump else Color(0.010, 0.020, 0.054, master_a)
	draw_rect(Rect2(Vector2.ZERO, vp), bg_col)

	var primary_col := Color(0.66, 0.38, 1.0) if _is_gate_jump else Color(0.26, 0.86, 1.0)
	var accent_col := Color(0.30, 0.96, 1.0) if _is_gate_jump else Color(1.0, 0.78, 0.32)

	# Soft volumetric tunnel glow ribbon behind the flight axis
	var core_h := vp.y * (0.28 + 0.08 * sin(_elapsed * 3.5))
	draw_rect(Rect2(Vector2(0.0, center.y - core_h * 0.5), Vector2(vp.x, core_h)), Color(primary_col.r, primary_col.g, primary_col.b, 0.085 * master_a))
	draw_rect(Rect2(Vector2(0.0, center.y - core_h * 0.22), Vector2(vp.x, core_h * 0.44)), Color(accent_col.r, accent_col.g, accent_col.b, 0.075 * master_a))

	# 2. Perspective Quantum Tunnel Rings rushing right-to-left (rich 3D tunnel sensation!)
	var ring_count := 12
	var tunnel_rate := 1.55 if _is_gate_jump else 1.05
	for ri in range(ring_count):
		var rp := fmod(_elapsed * tunnel_rate + float(ri) / float(ring_count), 1.0)
		var ease_r := rp * rp
		var rx := lerpf(vp.x * 0.88, -vp.x * 0.28, ease_r)
		var ry_rad := lerpf(vp.y * 0.11, vp.y * 0.84, ease_r)
		var rx_rad := ry_rad * 0.32
		var ra := sin(rp * PI) * (0.48 if _is_gate_jump else 0.28) * master_a
		var rcol := primary_col.lerp(accent_col, float(ri % 2) * 0.55)
		rcol.a = ra
		var pts := PackedVector2Array()
		for seg in range(33):
			var a := float(seg) * TAU / 32.0
			pts.append(Vector2(rx + cos(a) * rx_rad, center.y + sin(a) * ry_rad))
		draw_polyline(pts, rcol, lerpf(1.4, 3.8, ease_r), true)

	# Destination Aperture Vortex glowing ahead on the right as exit approaches!
	var exit_build := clampf((progress - 0.62) / 0.38, 0.0, 1.0)
	if exit_build > 0.01:
		var vortex_pos := Vector2(vp.x * lerpf(0.90, 0.72, exit_build), center.y)
		var vr := lerpf(24.0, vp.y * 0.34, exit_build * exit_build)
		draw_circle(vortex_pos, vr, Color(accent_col.r, accent_col.g, accent_col.b, 0.16 * exit_build * master_a))
		draw_arc(vortex_pos, vr * 0.85, 0.0, TAU, 36, Color(primary_col.r, primary_col.g, primary_col.b, 0.65 * exit_build * master_a), 3.0, true)
		draw_arc(vortex_pos, vr * 0.52, 0.0, TAU, 28, Color(0.92, 0.98, 1.0, 0.72 * exit_build * master_a), 2.2, true)

	# 3. High-velocity streaking starlight & quantum slipstream ribbons
	var speed_boost := 0.85 + sin(progress * PI) * 1.15 + exit_build * 0.9
	for st in _streaks:
		var sx_n := fposmod(float(st["x"]) - _elapsed * float(st["spd"]) * speed_boost, 1.30) - 0.15
		var sx := sx_n * vp.x
		var sy := float(st["y"]) * vp.y
		var slen := float(st["len"]) * (0.75 + speed_boost * 0.45)
		var scol := accent_col.lerp(primary_col, float(st["hue"]))
		scol.a = float(st["alpha"]) * master_a
		draw_line(Vector2(sx, sy), Vector2(sx + slen, sy), scol, float(st["w"]), true)

	# Fast foreground slipstream spark motes
	for dm in _dust_motes:
		var mx_n := fposmod(float(dm["x"]) - _elapsed * float(dm["spd"]) * speed_boost, 1.24) - 0.12
		var mx := mx_n * vp.x
		var my := float(dm["y"]) * vp.y
		draw_circle(Vector2(mx, my), float(dm["r"]), Color(0.88, 0.97, 1.0, float(dm["alpha"]) * master_a))

	# 4. Angled Isometric / Side-Profile Hero Ship streaking through the slipstream!
	# 3-stage cinematic motion: smooth entry from left -> steady banked cruise -> surge into exit aperture!
	var entry_u := clampf(_elapsed / 0.65, 0.0, 1.0)
	var entry_ease := 1.0 - pow(1.0 - entry_u, 3.0)
	var surge_x := lerpf(-vp.x * 0.34, -vp.x * 0.04, entry_ease) + lerpf(0.0, vp.x * 0.18, exit_build * exit_build)
	var bob_y := sin(_elapsed * 4.4) * 8.0 + sin(_elapsed * 11.7) * 1.6
	var micro_jitter := Vector2(sin(_elapsed * 43.0) * 1.1, cos(_elapsed * 37.0) * 1.1)
	var ship_center := center + Vector2(surge_x, bob_y - 10.0) + micro_jitter
	var bank_ang := -0.09 + sin(_elapsed * 2.6) * 0.038 + exit_build * 0.05

	var ship_spec: Dictionary = GameCatalog.SHIPS.get(_ship_class, GameCatalog.SHIPS["explorer"])
	var base_sz: Vector2 = ship_spec.get("sprite_size", Vector2(24.0, 24.0))
	var scale_mult := 3.6 if _ship_class == "carrier" else 5.5
	# Isometric 3/4 side-profile foreshortening (slightly compressed Y + banked pitch)
	var draw_sz := Vector2(base_sz.x * scale_mult, base_sz.y * scale_mult * 0.80)

	draw_set_transform(ship_center, bank_ang, Vector2.ONE)
	var rear_x := -draw_sz.x * 0.44
	var front_x := draw_sz.x * 0.48
	var plume_len := (155.0 + 115.0 * progress) * (0.85 + 0.15 * sin(_elapsed * 36.0))
	var plume_w := draw_sz.y * 0.30

	# Multi-core roaring slipstream plasma plume
	draw_colored_polygon(PackedVector2Array([
		Vector2(rear_x, -plume_w),
		Vector2(rear_x - plume_len, 0.0),
		Vector2(rear_x, plume_w),
	]), Color(primary_col.r, primary_col.g, primary_col.b, 0.62 * master_a))
	draw_colored_polygon(PackedVector2Array([
		Vector2(rear_x, -plume_w * 0.54),
		Vector2(rear_x - plume_len * 0.74, 0.0),
		Vector2(rear_x, plume_w * 0.54),
	]), Color(accent_col.r, accent_col.g, accent_col.b, 0.88 * master_a))
	draw_colored_polygon(PackedVector2Array([
		Vector2(rear_x, -plume_w * 0.24),
		Vector2(rear_x - plume_len * 0.44, 0.0),
		Vector2(rear_x, plume_w * 0.24),
	]), Color(0.96, 0.99, 1.0, 0.96 * master_a))

	# Isometric hull reflection aura & crisp 32-bit pixel-art ship hull
	draw_circle(Vector2.ZERO, maxf(draw_sz.x, draw_sz.y) * 0.58, Color(accent_col.r, accent_col.g, accent_col.b, 0.16 * master_a))
	if _ship_tex != null:
		draw_texture_rect(_ship_tex, Rect2(-draw_sz * 0.5, draw_sz), false, Color(1.0, 1.0, 1.0, master_a))

	# Glowing slipstream bow shockwave shield wrapping around the nose!
	var bow_r := maxf(draw_sz.x, draw_sz.y) * 0.64
	draw_arc(Vector2(front_x * 0.20, 0.0), bow_r, -1.18, 1.18, 28, Color(accent_col.r, accent_col.g, accent_col.b, 0.88 * master_a), 4.2, true)
	draw_arc(Vector2(front_x * 0.26, 0.0), bow_r * 1.14, -0.96, 0.96, 22, Color(primary_col.r, primary_col.g, primary_col.b, 0.56 * master_a), 2.4, true)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	# 5. Crisp Retro-Terminal Transit Telemetry Bar at Bottom Center
	var font := ThemeDB.fallback_font
	if font != null:
		var bar_w := minf(560.0, vp.x * 0.54)
		var bar_h := 7.0
		var bar_pos := Vector2(center.x - bar_w * 0.5, vp.y - 78.0)
		var eta := maxf(0.0, _total_dur_sec - _elapsed)
		var mode_tag := "◈ QUANTUM GATE TRANSIT" if _is_gate_jump else "⚡ HYPER-WARP TRANSIT"
		var route_txt := "%s   •   %s  →  %s   (%.1f LY)" % [mode_tag, _from_label.to_upper(), _to_label.to_upper(), _ly_dist]
		var phase_txt := "SPOOLING APERTURE..." if progress < 0.18 else ("SLIPSTREAM TRANSIT LOCKED  •  ETA %.1fs" % eta if progress < 0.82 else "DECELERATING  •  EXITING APERTURE (%.1fs)" % eta)

		# Subtle dark glass backing strip behind the telemetry bar
		var strip_rect := Rect2(bar_pos.x - 18.0, bar_pos.y - 32.0, bar_w + 36.0, 68.0)
		draw_rect(strip_rect, Color(0.03, 0.05, 0.10, 0.72 * master_a))
		draw_rect(strip_rect, Color(primary_col.r, primary_col.g, primary_col.b, 0.42 * master_a), false, 1.2)

		draw_string(font, Vector2(bar_pos.x, bar_pos.y - 12.0), route_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.90, 0.96, 1.0, 0.96 * master_a))
		draw_rect(Rect2(bar_pos, Vector2(bar_w, bar_h)), Color(0.08, 0.12, 0.22, 0.92 * master_a))
		draw_rect(Rect2(bar_pos, Vector2(bar_w * progress, bar_h)), Color(accent_col.r, accent_col.g, accent_col.b, 0.96 * master_a))
		draw_rect(Rect2(bar_pos, Vector2(bar_w, bar_h)), Color(primary_col.r, primary_col.g, primary_col.b, 0.70 * master_a), false, 1.2)
		draw_string(font, Vector2(bar_pos.x, bar_pos.y + 22.0), phase_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(accent_col.r, accent_col.g, accent_col.b, 0.92 * master_a))

	# 6. Bright Cyan-Violet Aperture Emergence Flash dissolving into live SolarSystem!
	if _elapsed >= _flash_start_sec - 0.16:
		var flash_u := clampf((_elapsed - (_flash_start_sec - 0.16)) / 0.32, 0.0, 1.0)
		var flash_bell := sin(flash_u * PI)
		draw_rect(Rect2(Vector2.ZERO, vp), Color(0.76, 0.95, 1.0, flash_bell * 0.78))
