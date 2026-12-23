extends RefCounted
## Deterministic universal-clock physicalized Logistics Fleet simulator & renderer.
## Draws visible automated Fuel Tankers and Ore Couriers flying smooth reciprocal
## orbital transfer arcs between Planetary Outposts and Lagrange Stations / Citadel Carriers.
## Zero idle server CPU — bit-exact multi-client sync; pauses cleanly when leaving the sector.

static func _bezier_quad(a: Vector2, ctrl: Vector2, b: Vector2, t: float) -> Vector2:
	var it := 1.0 - t
	return a * (it * it) + ctrl * (2.0 * it * t) + b * (t * t)


static func _bezier_quad_tangent(a: Vector2, ctrl: Vector2, b: Vector2, t: float) -> Vector2:
	return 2.0 * (1.0 - t) * (ctrl - a) + 2.0 * t * (b - ctrl)


static func compute_courier_state(route: Dictionary, src_pos: Vector2, dst_pos: Vector2, sim_time: float) -> Dictionary:
	var cyc := maxf(12.0, float(route.get("cycle_sec", 42.0)))
	var off := float(route.get("phase_offset_sec", 0.0))
	var shifted := sim_time + off
	var cycle_idx := int(floor(shifted / cyc))
	var u := fposmod(shifted, cyc) / cyc # 0.0 -> 1.0
	var outbound := (u < 0.5)
	var leg_t := (u * 2.0) if outbound else ((u - 0.5) * 2.0)
	# Smooth ease-in-out near planet/station departures & docks
	var smooth_t := leg_t * leg_t * (3.0 - 2.0 * leg_t)

	var delta := dst_pos - src_pos
	var dist := delta.length()
	var dir := delta / maxf(dist, 1.0)
	var perp := Vector2(-dir.y, dir.x)
	var arc_h := clampf(dist * 0.22, 42.0, 260.0)
	var mid := (src_pos + dst_pos) * 0.5
	var ctrl := (mid + perp * arc_h) if outbound else (mid - perp * arc_h)
	var p0 := src_pos if outbound else dst_pos
	var p1 := dst_pos if outbound else src_pos

	var pos := _bezier_quad(p0, ctrl, p1, smooth_t)
	var tang := _bezier_quad_tangent(p0, ctrl, p1, clampf(smooth_t, 0.02, 0.98))
	var ang := tang.angle() if tang.length_squared() > 0.001 else dir.angle()
	return {
		"pos": pos,
		"angle": ang,
		"outbound": outbound,
		"leg_progress": leg_t,
		"phase_u": u,
		"cycle_index": cycle_idx,
		"p0": p0,
		"ctrl": ctrl,
		"p1": p1,
	}


static func draw_logistics_couriers(
	canvas: CanvasItem,
	route_states: Array[Dictionary],
	camera_zoom: float,
	label_scale: float,
	courier_textures: Dictionary
) -> void:
	if route_states.is_empty():
		return
	var font := ThemeDB.fallback_font
	var t_ms := float(Time.get_ticks_msec()) * 0.006
	for rs in route_states:
		var ship_type := String(rs.get("ship_type", "fuel_tanker"))
		var sp: Dictionary = GameCatalog.LOGISTICS_SHIPS.get(ship_type, {})
		var col: Color = sp.get("color", Color(0.22, 0.94, 0.62))
		var p0: Vector2 = rs["p0"]
		var ctrl: Vector2 = rs["ctrl"]
		var p1: Vector2 = rs["p1"]
		var pos: Vector2 = rs["pos"]
		var ang: float = float(rs["angle"])
		var outbound: bool = bool(rs["outbound"])

		# Subtle dotted orbital transfer lane
		var segs := 14
		var lane_col := Color(col.r, col.g, col.b, 0.24 if outbound else 0.12)
		for i in range(0, segs, 2):
			var a := _bezier_quad(p0, ctrl, p1, float(i) / float(segs))
			var b := _bezier_quad(p0, ctrl, p1, float(i + 1) / float(segs))
			canvas.draw_line(a, b, lane_col, maxf(1.0, 1.3 / maxf(camera_zoom, 0.2)), true)

		# Thruster plume + loaded cargo/fuel glow
		var fwd := Vector2.RIGHT.rotated(ang)
		var back := -fwd
		var flicker := 0.78 + 0.22 * sin(t_ms * 3.8 + float(rs.get("cycle_index", 0)))
		var plume_len := (13.0 if outbound else 9.0) * flicker
		canvas.draw_line(pos + back * 7.0, pos + back * (7.0 + plume_len), Color(col.r, col.g, col.b, 0.82), 2.4, true)
		canvas.draw_line(pos + back * 7.0, pos + back * (7.0 + plume_len * 0.55), Color(0.95, 0.98, 1.0, 0.92), 1.3, true)

		if outbound:
			canvas.draw_circle(pos, 11.5, Color(col.r, col.g, col.b, 0.14))

		# 32-bit pixel-art courier hull
		var skey := String(sp.get("sprite_key", "courier_fuel"))
		var tex: Texture2D = courier_textures.get(skey, null)
		var sz: Vector2 = sp.get("sprite_size", Vector2(18.0, 18.0))
		if tex != null:
			canvas.draw_set_transform(pos, ang, Vector2.ONE)
			canvas.draw_texture_rect(tex, Rect2(-sz * 0.5, sz), false)
			canvas.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		else:
			canvas.draw_circle(pos, 5.0, col)

		# Compact tactical tag when zoomed in or moderately zoomed
		if camera_zoom >= 0.18:
			var tag_prefix := "⛽" if ship_type == "fuel_tanker" else "⛏"
			var leg_txt := "→ %s" % String(rs.get("dest_name", "HUB")) if outbound else "↩ %s" % String(rs.get("src_name", "OUTPOST"))
			var owner_tag := ""
			if not bool(rs.get("is_mine", true)) and String(rs.get("owner", "")) != "":
				owner_tag = "[%s] " % String(rs.get("owner", "")).to_upper().left(10)
			var tag := "%s%s %s" % [owner_tag, tag_prefix, leg_txt]
			var tag_col := Color(col.r, col.g, col.b, 0.88) if bool(rs.get("is_mine", true)) else Color(0.86, 0.82, 0.58, 0.72)
			canvas.draw_set_transform(pos + Vector2(0.0, -15.0 / maxf(camera_zoom, 0.35)), 0.0, Vector2(label_scale * 0.86, label_scale * 0.86))
			canvas.draw_string(font, Vector2(-34.0, 0.0), tag, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, tag_col)
			canvas.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
