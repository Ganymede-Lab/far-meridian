class_name SolarWorldRenderer
extends RefCounted

## Immediate-mode 2D world renderer extracted from SolarSystem._draw().
## Keeps SolarSystem focused on simulation, input, and state coordination.

const PlanetVisualLayerScript := preload("res://scenes/solar_system/planet_visual_layer.gd")
const CitadelRendererScript := preload("res://core/art/citadel_renderer.gd")
const ExplorerRendererScript := preload("res://core/art/explorer_renderer.gd")
@warning_ignore("shadowed_global_identifier")
const WorldFxHelper := preload("res://core/ui/world_fx_helper.gd")
const StationRenderer := preload("res://scenes/solar_system/station_renderer.gd")
const LogisticsRenderer := preload("res://scenes/solar_system/logistics_renderer.gd")
const OrbitalDescentScript := preload("res://scenes/solar_system/orbital_descent.gd")


static func draw_dotted_arc(canvas: Node2D, pts: PackedVector2Array, base_color: Color) -> void:
	if pts.size() < 2:
		return
	for i in range(0, pts.size() - 1, 2):
		var fade: float = 1.0 - (float(i) / float(pts.size())) * 0.82
		var col: Color = Color(base_color.r, base_color.g, base_color.b, base_color.a * fade)
		canvas.draw_line(pts[i], pts[i + 1], col, 2.0)


static func draw_capship_modules(canvas: Node2D) -> void:
	if UniverseState.capship_modules.is_empty():
		return
	for sl in GameCatalog.CAPSHIP_SLOTS:
		var sid: String = String(sl.get("id", ""))
		if not UniverseState.capship_modules.has(sid):
			continue
		var mk: String = String(UniverseState.capship_modules[sid])
		var sp: Dictionary = GameCatalog.CAPSHIP_MODULES.get(mk, {})
		if sp.is_empty():
			continue
		var ox: float = float(sl.get("ox", 0.0)) * 1.52
		var oy: float = float(sl.get("oy", 0.0)) * 1.48
		var col: Color = sp.get("color", Color(0.76, 0.48, 1.0))
		canvas.draw_line(Vector2(ox * 0.55, 0.0), Vector2(ox, oy), Color(0.55, 0.68, 0.82, 0.92), 3.4)
		var r: Rect2 = Rect2(Vector2(ox - 8.5, oy - 6.0), Vector2(17.0, 12.0))
		canvas.draw_rect(r, col.darkened(0.45))
		canvas.draw_rect(r, col, false, 2.0)
		canvas.draw_rect(Rect2(Vector2(ox - 3.5, oy - 2.5), Vector2(7.0, 5.0)), col.lightened(0.35))


static func draw_world(ss: Node2D) -> void:
	if ss.bodies.is_empty() or ss.ship_particle == null:
		return

	var font: Font = ThemeDB.fallback_font
	var cam_zoom: float = maxf(ss.camera.zoom.x, float(ss.min_zoom))
	var label_scale: float = clampf(1.0 / cam_zoom, 0.75, 9.5)
	var line_w: float = clampf(1.5 / cam_zoom, 1.4, 10.0)
	var draw_vp_half: Vector2 = (ss.get_viewport_rect().size / cam_zoom) * 0.55 + Vector2(180.0, 180.0)

	_draw_orbits_and_asteroids(ss, font, line_w, draw_vp_half)
	var draw_flare_phase: String = String(ss.solar_flare_state.get("phase", "calm"))
	var shadow_visible: bool = (draw_flare_phase == "warning" or draw_flare_phase == "active")
	_draw_flare_lagrange_and_wrecks(ss, font, label_scale, line_w, draw_flare_phase, shadow_visible)
	_draw_bodies(ss, font, label_scale, line_w)
	if bool(ss.descent_active) and int(ss.descent_body_index) > 0 and int(ss.descent_body_index) < ss.bodies.size():
		var dbi: int = int(ss.descent_body_index)
		var db: Dictionary = ss.bodies[dbi]
		var db_pos: Vector2 = UniverseGenerator.get_body_position(ss.bodies, dbi, float(ss._sim_time))
		var db_vel: Vector2 = UniverseGenerator.get_body_velocity(ss.bodies, dbi, float(ss._sim_time))
		var d_ship_pos: Vector2 = ss.ship_particle.position if ss.ship_particle != null else Vector2.ZERO
		var d_rel_vel: Vector2 = (ss.ship_particle.velocity - db_vel) if ss.ship_particle != null else Vector2.ZERO
		OrbitalDescentScript.draw_descent_overlay(
			ss,
			font,
			label_scale,
			line_w,
			db,
			db_pos,
			ss.descent_lz_markers,
			String(ss.descent_target_lz_id),
			ss.descent_pred,
			String(ss.descent_agc_phase),
			float(ss.descent_pdi_angle),
			float(ss.descent_orbit_r),
			d_ship_pos,
			d_rel_vel,
			float(ss.ship_angle),
			float(ss.descent_orbit_dir)
		)
	elif bool(ss.ascent_active) and int(ss.ascent_body_index) > 0 and int(ss.ascent_body_index) < ss.bodies.size():
		var abi: int = int(ss.ascent_body_index)
		var ab: Dictionary = ss.bodies[abi]
		var ab_pos: Vector2 = UniverseGenerator.get_body_position(ss.bodies, abi, float(ss._sim_time))
		var ab_vel: Vector2 = UniverseGenerator.get_body_velocity(ss.bodies, abi, float(ss._sim_time))
		OrbitalDescentScript.draw_ascent_overlay(
			ss,
			font,
			label_scale,
			line_w,
			ab,
			ab_pos,
			ab_vel,
			float(ss.ascent_origin_lon),
			String(ss.ascent_origin_label),
			float(ss.ascent_t),
			float(ss.ascent_orbit_dir)
		)
	_draw_carriers_and_stations(ss, font, label_scale, line_w)
	_draw_arcs_nav_and_beams(ss, font, label_scale, line_w)
	_draw_remote_peers_and_patrol(ss, font, label_scale, line_w)
	_draw_player_ship_and_cues(ss, font, label_scale, line_w, draw_flare_phase)


static func _draw_orbits_and_asteroids(ss: Node2D, font: Font, line_w: float, draw_vp_half: Vector2) -> void:
	var bodies: Array = ss.bodies
	var sim_t: float = float(ss._sim_time)

	# 2. Orbit tracks (culled to viewport + zoom-adaptive LOD + lean segment count on handhelds)
	var is_hh: bool = InputBindings.is_handheld()
	var orb_segs: int = 64 if is_hh else 128
	var orb_aa: bool = not is_hh
	var cam_pos_o: Vector2 = ss.camera.position
	var cam_z_o: float = ss.camera.zoom.x
	var vp_rad: float = draw_vp_half.length()
	var tgt_body_i: int = int(ss.nav_target_index) if String(ss.nav_target_type) == "body" else -1
	var near_body_i: int = int(ss.nearest_planet_index)
	for i in range(1, bodies.size()):
		var b: Dictionary = bodies[i]
		var p_idx: int = int(b["parent_index"])
		var is_moon: bool = p_idx > 0
		# Zoom-adaptive LOD: hide distant moon orbit clutter when zoomed far out unless focused!
		if is_moon and cam_z_o < 0.14 and i != tgt_body_i and p_idx != tgt_body_i and p_idx != near_body_i and i != int(ss.descent_body_index):
			continue
		var center: Vector2 = Vector2.ZERO
		if is_moon:
			center = UniverseGenerator.get_body_position(bodies, p_idx, sim_t)
		var orb_r: float = float(b["orbit_radius"])
		var d_cam: float = cam_pos_o.distance_to(center)
		if d_cam - orb_r > vp_rad or orb_r - d_cam > vp_rad:
			continue
		var moon_lod_a: float = clampf((cam_z_o - 0.12) * 8.0, 0.12, 1.0) if (is_moon and i != tgt_body_i and p_idx != tgt_body_i) else 1.0
		var planet_lod_a: float = clampf(0.18 + cam_z_o * 0.25, 0.18, 0.30) if not is_moon else 0.22 * moon_lod_a
		var is_hl_orb: bool = (i == tgt_body_i or i == int(ss.descent_body_index))
		var orbit_col: Color = Color(0.36, 0.72, 0.96, 0.44) if is_hl_orb else (Color(0.28, 0.42, 0.62, planet_lod_a) if not is_moon else Color(0.42, 0.56, 0.72, planet_lod_a))
		ss.draw_arc(center, orb_r, 0.0, TAU, orb_segs, orbit_col, line_w * (1.15 if is_hl_orb else 0.85), orb_aa)

	# 2.5 Continuous Verlet Orbit Lock Rings
	if int(ss.orbit_lock_body_index) >= 0 and int(ss.orbit_lock_body_index) < bodies.size() and float(ss.orbit_lock_radius) > 1.0:
		var ol_center: Vector2 = UniverseGenerator.get_body_position(bodies, int(ss.orbit_lock_body_index), sim_t)
		var ol_col: Color = Color(0.28, 1.0, 0.72, 0.72) if bool(ss.orbit_lock_settled) else Color(1.0, 0.84, 0.30, 0.72)
		ss.draw_arc(ol_center, float(ss.orbit_lock_radius), 0.0, TAU, 96, ol_col, line_w * 1.1, true)
	if ss.carrier_particle != null and int(ss.carrier_orbit_body_index) >= 0 and int(ss.carrier_orbit_body_index) < bodies.size() and float(ss.carrier_orbit_radius) > 1.0:
		var col_center: Vector2 = UniverseGenerator.get_body_position(bodies, int(ss.carrier_orbit_body_index), sim_t)
		ss.draw_arc(col_center, float(ss.carrier_orbit_radius), 0.0, TAU, 96, Color(0.50, 0.84, 1.0, 0.42), line_w * 0.9, true)

	# 3. Orbiting Asteroid Belt (viewport-culled!)
	var cam_pos: Vector2 = ss.camera.position
	var cam_z: float = ss.camera.zoom.x
	var asteroids: Array = ss.asteroids
	var mining_idx: int = int(ss.mining_target_index)
	for i in range(asteroids.size()):
		var ast: Dictionary = asteroids[i]
		if bool(ast["mined"]):
			continue
		var a_pos: Vector2 = UniverseGenerator.get_asteroid_position(ast, sim_t)
		if absf(a_pos.x - cam_pos.x) > draw_vp_half.x or absf(a_pos.y - cam_pos.y) > draw_vp_half.y:
			continue
		var odef: Dictionary = GameCatalog.ORES[String(ast["ore_type"])]
		var ocol: Color = odef["color"]
		var rot: float = sim_t * float(ast["spin"])
		ss.draw_set_transform(a_pos, rot, Vector2.ONE)
		ss.draw_colored_polygon(ast["verts"], Color(0.32, 0.30, 0.29))
		ss.draw_polyline(ast["verts"], ocol.darkened(0.1), 1.6, true)
		ss.draw_circle(Vector2(2.0, -2.0), float(ast["radius"]) * 0.28, ocol)
		ss.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

		if i == mining_idx:
			var dtier: int = int(ast.get("density_tier", 1))
			var can_crack: bool = UniverseState.get_effective_mining_tier() >= dtier
			ss.draw_arc(a_pos, float(ast["radius"]) + 8.0, 0.0, TAU, 24, Color(1.0, 0.85, 0.35, 0.9) if can_crack else Color(1.0, 0.30, 0.25, 0.95), 2.0)
			if font != null:
				var r_lbl: String = ["", "I", "II", "III"][clampi(dtier, 1, 3)]
				ss.draw_string(font, a_pos + Vector2(-14.0, -float(ast["radius"]) - 12.0), "CLASS %s" % r_lbl, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(1.0, 0.92, 0.55) if can_crack else Color(1.0, 0.38, 0.32))
		elif int(ast.get("density_tier", 1)) == 3 and cam_z > 0.25:
			ss.draw_arc(a_pos, float(ast["radius"]) + 3.0, 0.0, TAU, 18, Color(0.82, 0.44, 1.0, 0.45), 1.4)
		if float(ast["hp"]) < 1.0:
			var r_bar: float = float(ast["radius"]) + 6.0
			ss.draw_rect(Rect2(a_pos + Vector2(-14.0, -r_bar - 6.0), Vector2(28.0, 4.0)), Color(0.08, 0.08, 0.10))
			ss.draw_rect(Rect2(a_pos + Vector2(-14.0, -r_bar - 6.0), Vector2(28.0 * maxf(0.0, float(ast["hp"])), 4.0)), ocol)


static func _draw_flare_lagrange_and_wrecks(
	ss: Node2D, font: Font, label_scale: float, line_w: float, draw_flare_phase: String, shadow_visible: bool
) -> void:
	var bodies: Array = ss.bodies
	var sim_t: float = float(ss._sim_time)
	var cam_z: float = ss.camera.zoom.x

	# 3.5 Planetary Shadow Cones & Full-System Solar Flare Surge
	# (Close-up PixelJunk-style metaball prominence arches & coronal loops now render seamlessly in pixel_star.gdshader!)
	if shadow_visible:
		var star_b: Dictionary = bodies[0]
		var star_r0: float = float(star_b["radius"])
		var cam_pos_f: Vector2 = ss.camera.position
		var star_vis_pos: Vector2 = PlanetVisualLayerScript.compute_parallax_offset(star_b, Vector2.ZERO, cam_pos_f, cam_z)
		var draw_vp_rad_f: float = (ss.get_viewport_rect().size / maxf(cam_z, 0.03)).length() * 0.62 + star_r0 * 2.5
		var t_ms_f: float = float(Time.get_ticks_msec()) * 0.004
		var flare_span: float = maxf(float(UniverseState.current_system_data.get("outer_radius", 18000.0)) * 1.15, 18000.0)
		var c_sec_f: Color = star_b.get("secondary_color", Color(1.0, 0.48, 0.14))
		var c_core_f: Color = star_b.get("accent_color", Color(1.0, 0.96, 0.78))
		if draw_flare_phase == "warning":
			var wp: float = fmod(t_ms_f * 0.45, 1.0)
			ss.draw_arc(star_vis_pos, star_r0 + wp * flare_span * 0.65, 0.0, TAU, 96, Color(1.0, 0.58, 0.16, (1.0 - wp) * 0.46), line_w * 1.8, true)
		elif draw_flare_phase == "active":
			var ap: float = float(ss.solar_flare_state.get("active_progress", 0.0))
			for ring_i in range(3):
				var rp: float = fmod(ap * 3.0 + float(ring_i) * 0.33, 1.0)
				ss.draw_arc(star_vis_pos, star_r0 + rp * flare_span, 0.0, TAU, 96, Color(1.0, 0.46, 0.12, (1.0 - rp) * 0.58), line_w * 2.4, true)
			for ray_i in range(24):
				var r_ang: float = float(ray_i) * (TAU / 24.0) + sin(t_ms_f * 0.5 + float(ray_i)) * 0.03
				var r_dir: Vector2 = Vector2(cos(r_ang), sin(r_ang))
				ss.draw_line(star_vis_pos + r_dir * (star_r0 * 1.15), star_vis_pos + r_dir * flare_span, Color(1.0, 0.58, 0.18, 0.10), line_w * 1.1)
			# Sleek tapered Coronal Mass Ejection (CME) plasma darts streaking across the outer system
			var cme_count: int = 12 if InputBindings.is_handheld() else 20
			for ci in range(cme_count):
				var c_prog: float = fmod(ap * 2.6 + float(ci) * (1.0 / float(cme_count)) + t_ms_f * 0.09, 1.0)
				var c_ang: float = float(ci) * (TAU / float(cme_count)) + sin(float(ci) * 3.1 + t_ms_f * 0.25) * 0.12
				var c_dir: Vector2 = Vector2(cos(c_ang), sin(c_ang))
				var head_d: float = star_r0 * 1.45 + pow(c_prog, 1.12) * flare_span * 0.88
				var streak_len: float = clampf(star_r0 * (0.45 + c_prog * 1.65), 70.0, 920.0)
				var head_pos: Vector2 = star_vis_pos + c_dir * head_d
				var tail_pos: Vector2 = star_vis_pos + c_dir * maxf(star_r0 * 1.1, head_d - streak_len)
				if absf(head_pos.x - cam_pos_f.x) > draw_vp_rad_f + streak_len or absf(head_pos.y - cam_pos_f.y) > draw_vp_rad_f + streak_len:
					continue
				var fade_c: float = (1.0 - c_prog * 0.78) * clampf(c_prog * 7.0, 0.0, 1.0)
				ss.draw_line(tail_pos, head_pos, Color(c_sec_f.r, c_sec_f.g, c_sec_f.b, 0.34 * fade_c), line_w * 3.2, true)
				ss.draw_line(tail_pos.lerp(head_pos, 0.45), head_pos, Color(1.0, 0.72, 0.22, 0.68 * fade_c), line_w * 1.6, true)
				ss.draw_line(tail_pos.lerp(head_pos, 0.78), head_pos, Color(c_core_f.r, c_core_f.g, c_core_f.b, 0.90 * fade_c), line_w * 0.85, true)

		for i in range(1, bodies.size()):
			var sb: Dictionary = bodies[i]
			var s_pos: Vector2 = UniverseGenerator.get_body_position(bodies, i, sim_t)
			var d_s: float = s_pos.length()
			if d_s < 10.0:
				continue
			var s_r: float = float(sb["radius"])
			var axis: Vector2 = s_pos / d_s
			var perp: Vector2 = Vector2(-axis.y, axis.x)
			# Anchor shadow cone cleanly behind the planet's parallaxed night-side limb so it never slices across the bright face!
			var v_off: Vector2 = Vector2.ZERO if (bool(ss.descent_active) and int(ss.descent_body_index) == i) else PlanetVisualLayerScript.compute_parallax_offset(sb, s_pos, cam_pos_f, cam_z)
			var vis_origin: Vector2 = s_pos + v_off + axis * (s_r * 0.88)
			var sh_len: float = maxf(maxf(s_r * 16.0, 1600.0), float(sb.get("l2_offset", 0.0)) + 280.0)
			var near_w: float = s_r * 0.96
			var far_w: float = s_r * 1.05 + sh_len * 0.035
			var quad := PackedVector2Array([
				vis_origin + perp * near_w,
				vis_origin + axis * sh_len + perp * far_w,
				vis_origin + axis * sh_len - perp * far_w,
				vis_origin - perp * near_w,
			])
			var fill_a: float = 0.52 if draw_flare_phase == "active" else 0.34
			ss.draw_colored_polygon(quad, Color(0.03, 0.12, 0.28, fill_a))
			ss.draw_line(quad[0], quad[1], Color(0.32, 0.88, 1.0, 0.55 if draw_flare_phase == "active" else 0.35), line_w * 0.9)
			ss.draw_line(quad[3], quad[2], Color(0.32, 0.88, 1.0, 0.55 if draw_flare_phase == "active" else 0.35), line_w * 0.9)

	# 3.7 Physicalized Star-Planet Lagrange Points
	var lp_inv_z: float = clampf(1.0 / maxf(cam_z, float(ss.min_zoom)), 0.75, 16.0)
	var lp_font_sc: float = clampf(label_scale, 0.9, 7.5)
	for lp in ss.lagrange_points:
		if not ss._is_lagrange_visible(lp):
			continue
		var lp_id: String = String(lp["id"])
		var lp_code: String = String(lp["code"])
		var lp_pos: Vector2 = UniverseGenerator.get_lagrange_position(lp, sim_t)
		var p_idx: int = int(lp["body_index"])
		var is_locked_lp: bool = (lp_id == String(ss.lagrange_lock_id) or lp_id == String(ss.carrier_lagrange_id))
		var is_targeted_lp: bool = (String(ss.nav_target_type) == "lagrange" and String(ss.nav_target_id) == lp_id)
		var is_focus_planet: bool = (String(ss.nav_target_type) == "body" and int(ss.nav_target_index) == p_idx) or (int(ss.nearest_planet_index) == p_idx)
		var is_l2_flare: bool = (lp_code == "L2" and shadow_visible)
		var is_trojan: bool = (lp_code == "L4" or lp_code == "L5")

		var base_a: float = 0.85 if (is_locked_lp or is_targeted_lp or is_focus_planet or is_l2_flare) else 0.48
		var lp_col: Color = Color(0.28, 1.0, 0.72, 0.95) if is_locked_lp else (
			Color(0.36, 0.92, 1.0, 0.96) if is_l2_flare else (
				Color(1.0, 0.86, 0.34, 0.95) if is_targeted_lp else (
					Color(0.68, 0.78, 1.0, base_a) if is_trojan else Color(0.32, 0.88, 0.96, base_a)
				)
			)
		)
		if (lp_code == "L1" or lp_code == "L2") and p_idx >= 0 and p_idx < bodies.size():
			var p_pos: Vector2 = UniverseGenerator.get_body_position(bodies, p_idx, sim_t)
			ss.draw_line(p_pos, lp_pos, Color(lp_col.r, lp_col.g, lp_col.b, 0.24 if is_focus_planet else 0.12), maxf(1.2, line_w * 0.55))

		var r_lp: float = clampf(8.5 * lp_inv_z, 8.5, 130.0)
		var stroke_lp: float = clampf(1.6 * lp_inv_z * 0.45, 1.5, 6.0)
		var lp_diamond := PackedVector2Array([
			lp_pos + Vector2(0.0, -r_lp),
			lp_pos + Vector2(r_lp, 0.0),
			lp_pos + Vector2(0.0, r_lp),
			lp_pos + Vector2(-r_lp, 0.0),
			lp_pos + Vector2(0.0, -r_lp),
		])
		ss.draw_polyline(lp_diamond, lp_col, stroke_lp * (1.25 if (is_locked_lp or is_targeted_lp) else 1.0), true)
		ss.draw_line(lp_pos + Vector2(-r_lp * 0.55, 0.0), lp_pos + Vector2(r_lp * 0.55, 0.0), lp_col, stroke_lp * 0.75)
		ss.draw_line(lp_pos + Vector2(0.0, -r_lp * 0.55), lp_pos + Vector2(0.0, r_lp * 0.55), lp_col, stroke_lp * 0.75)
		if is_locked_lp:
			ss.draw_arc(lp_pos, r_lp * 1.75, 0.0, TAU, 24, Color(0.28, 1.0, 0.72, 0.72), stroke_lp, true)
		if font != null and (cam_z > 0.16 or is_focus_planet or is_locked_lp or is_targeted_lp or is_l2_flare):
			var tag: String = "%s [SHADOW]" % lp_code if is_l2_flare else (String(lp["label"]).to_upper() if (is_locked_lp or is_targeted_lp) else lp_code)
			TerminalUI.draw_scaled_text(ss, font, lp_pos + Vector2(r_lp + 5.0 * lp_font_sc, 4.0 * lp_font_sc), tag, 10, lp_font_sc, lp_col)

	# 3.8 Drifting Salvage Wrecks
	var wreck_pulse: float = 0.5 + 0.5 * sin(float(Time.get_ticks_msec()) * 0.007)
	var wrecks: Array = ss.salvage_wrecks
	for wi in range(wrecks.size()):
		var w: Dictionary = wrecks[wi]
		if bool(w.get("claimed", false)):
			continue
		var wpos: Vector2 = ss._get_wreck_position(w)
		var wrot: float = sim_t * 0.45 + float(wi) * 1.7
		var is_near_w: bool = (wi == int(ss.nearest_wreck_index))
		ss.draw_arc(wpos, 18.0 + wreck_pulse * 22.0, 0.0, TAU, 24, Color(1.0, 0.72, 0.20, 0.82 - wreck_pulse * 0.55), 2.0, true)
		if is_near_w:
			ss.draw_arc(wpos, 125.0, 0.0, TAU, 36, Color(0.35, 1.0, 0.65, 0.55), 1.8, true)
		ss.draw_set_transform(wpos, wrot, Vector2.ONE)
		var hull_pts := PackedVector2Array([
			Vector2(16.0, -4.0), Vector2(6.0, -11.0), Vector2(-14.0, -8.0),
			Vector2(-10.0, 2.0), Vector2(-16.0, 9.0), Vector2(8.0, 10.0),
		])
		ss.draw_colored_polygon(hull_pts, Color(0.42, 0.46, 0.52))
		ss.draw_polyline(hull_pts, Color(1.0, 0.78, 0.28, 0.92), 1.8, true)
		ss.draw_circle(Vector2(2.0, 0.0), 4.0, Color(1.0, 0.45, 0.16, 0.85 + wreck_pulse * 0.15))
		ss.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		if cam_z < 0.25:
			var tri_r: float = clampf(13.0 / maxf(cam_z, 0.04), 34.0, 220.0)
			ss.draw_polyline(PackedVector2Array([
				wpos + Vector2(0.0, -tri_r), wpos + Vector2(tri_r * 0.86, tri_r * 0.6),
				wpos + Vector2(-tri_r * 0.86, tri_r * 0.6), wpos + Vector2(0.0, -tri_r),
			]), Color(1.0, 0.76, 0.24, 0.92), line_w, true)
		if font != null:
			var wsc: float = clampf(label_scale, 0.9, 4.2)
			var wtag: String = "SOS: %s [F]" % String(w.get("name", "Wreck")).to_upper() if is_near_w else "SOS: %s" % String(w.get("name", "Wreck")).to_upper()
			TerminalUI.draw_scaled_text(ss, font, wpos + Vector2(-34.0 * wsc, -20.0 * wsc), wtag, 10, wsc, Color(1.0, 0.82, 0.32))


static func _draw_bodies(ss: Node2D, font: Font, label_scale: float, line_w: float) -> void:
	var bodies: Array = ss.bodies
	var sim_t: float = float(ss._sim_time)
	var cam_pos: Vector2 = ss.camera.position
	var cam_z: float = ss.camera.zoom.x
	var can_land: bool = bool(UniverseState.get_ship_spec()["can_land"])
	var ship_pos: Vector2 = ss.ship_particle.position

	for i in range(bodies.size()):
		var b: Dictionary = bodies[i]
		var phys_pos: Vector2 = UniverseGenerator.get_body_position(bodies, i, sim_t)
		var pos: Vector2 = phys_pos + PlanetVisualLayerScript.compute_parallax_offset(b, phys_pos, cam_pos, cam_z)
		var r: float = float(b["radius"])

		if bool(b["is_star"]):
			var glow: Color = b["secondary_color"]
			ss.draw_circle(pos, r * 2.25, Color(glow.r, glow.g, glow.b, 0.07))
			ss.draw_circle(pos, r * 1.55, Color(glow.r, glow.g, glow.b, 0.14))
			ss.draw_circle(pos, r * 1.22, Color(glow.r, glow.g, glow.b, 0.22))
			ss.draw_arc(pos, float(b["scoop_radius"]), 0.0, TAU, 96, Color(1.0, 0.78, 0.28, 0.42 if bool(ss.in_corona_approach) else 0.26), line_w, true)
			var inner_c: float = float(b.get("corona_inner_radius", r * 1.50))
			ss.draw_arc(pos, inner_c, 0.0, TAU, 96, Color(1.0, 0.36, 0.18, 0.55 if bool(ss.in_corona_approach) else 0.18), line_w * 0.9, true)

		if bool(b["scoopable"]) and not bool(b["is_star"]):
			ss.draw_arc(pos, float(b["scoop_radius"]), 0.0, TAU, 48, Color(0.35, 0.92, 0.75, 0.30), 1.5, true)

		if ss.planet_visual_layer == null:
			if bool(b["has_rings"]):
				ss.draw_arc(pos, r * 1.65, 0.0, TAU, 48, Color(0.92, 0.84, 0.66, 0.35), 4.0, true)

		var ml_alpha: float = 0.42 if (bool(ss.charging_blink) or bool(ss.in_mass_lock)) else 0.10
		ss.draw_arc(pos, float(b["mass_lock_radius"]), 0.0, TAU, 48, Color(0.98, 0.38, 0.24, ml_alpha), 1.5, true)

		if bool(b["landable"]) and can_land and ship_pos.distance_to(phys_pos) < float(b["landing_radius"]) * 2.6:
			var land_col: Color = Color(0.32, 0.95, 0.56, 0.52) if (i == int(ss.nearest_landable_index) and float(ss.nearest_landable_rel_speed) <= float(ss.landing_max_rel_speed)) else Color(0.32, 0.82, 0.95, 0.28)
			ss.draw_arc(pos, float(b["landing_radius"]), 0.0, TAU, 40, land_col, 2.0, true)

		if ss.planet_visual_layer == null:
			ss.draw_circle(pos, r, b["primary_color"])

		if font != null:
			var is_moon_b: bool = int(b.get("parent_index", 0)) > 0
			var has_outpost_b: bool = (i > 0 and UniverseState.body_has_outpost(UniverseState.current_gx, UniverseState.current_gy, i))
			var is_focus_b: bool = ((String(ss.nav_target_type) == "body" and int(ss.nav_target_index) == i) or i == int(ss.nearest_landable_index) or i == int(ss.descent_body_index))
			var show_body_name: bool = (not is_moon_b) or cam_z >= 0.20 or is_focus_b or has_outpost_b
			if show_body_name:
				var name_a: float = 0.92 if is_focus_b else (clampf((cam_z - 0.14) * 5.0, 0.28, 0.78) if is_moon_b else 0.80)
				TerminalUI.draw_scaled_text(ss, font, pos + Vector2(-r, r + 16.0 * label_scale), String(b["name"]), 12, label_scale, Color(0.84, 0.90, 1.0, name_a))
			var show_sub: bool = (show_body_name and i > 0 and i < ss.body_sub_labels.size() and String(ss.body_sub_labels[i]) != "" and (is_focus_b or cam_z >= 0.65))
			var sub_off: float = 0.0
			if show_sub:
				TerminalUI.draw_scaled_text(ss, font, pos + Vector2(-r, r + 29.0 * label_scale), String(ss.body_sub_labels[i]), 9, label_scale, Color(0.62, 0.86, 0.96, 0.74))
				sub_off = 12.0 * label_scale
			if has_outpost_b:
				var oy: Dictionary = ss._outpost_yield_cache.get(i, {})
				if oy.is_empty():
					oy = UniverseState.compute_outpost_yield(UniverseState.current_gx, UniverseState.current_gy, i)
					ss._outpost_yield_cache[i] = oy
				var po: int = int(floor(float(oy["pending_ore"])))
				var pf: int = int(floor(float(oy["pending_fuel"])))
				var relay_b: String = " | RELAY" if bool(oy.get("has_warp_relay", false)) else ""
				var parts: Array[String] = []
				if po > 0:
					parts.append("+%d ORE" % po)
				if pf > 0:
					parts.append("+%d FUEL" % pf)
				var stock_str: String = (" " + " ".join(parts)) if not parts.is_empty() else ""
				var colony_tag: String = "[OUTPOST%s%s]" % [stock_str, relay_b]
				TerminalUI.draw_scaled_text(ss, font, pos + Vector2(-r, r + 30.0 * label_scale + sub_off), colony_tag, 10, label_scale, Color(0.98, 0.82, 0.28, 0.92))


static func _draw_carriers_and_stations(ss: Node2D, font: Font, label_scale: float, line_w: float) -> void:
	var cam_z: float = ss.camera.zoom.x

	# 5. Parked Citadel Carrier
	if ss.carrier_particle != null:
		var c_pos: Vector2 = ss.carrier_particle.position
		var dock_r: float = float(GameCatalog.SHIPS["carrier"]["docking_radius"])
		var c_size: Vector2 = GameCatalog.SHIPS["carrier"]["sprite_size"]
		draw_dotted_arc(ss, ss.carrier_ghost_points, Color(1.0, 0.35, 0.25, 0.55) if bool(ss.carrier_ghost_collision) else Color(0.56, 0.78, 1.0, 0.38))
		var dock_col: Color = Color(0.35, 1.0, 0.75, 0.78) if (bool(ss.near_carrier_dock) and float(ss.carrier_rel_speed) <= float(ss.dock_max_rel_speed)) else Color(0.42, 0.78, 1.0, 0.42)
		ss.draw_arc(c_pos, dock_r, 0.0, TAU, 44, dock_col, 2.0, true)
		ss.draw_set_transform(c_pos, float(ss.carrier_angle), Vector2.ONE)
		var c_anim_t: float = float(Time.get_ticks_msec()) * 0.001
		if not CitadelRendererScript.draw_citadel(ss, c_size, c_anim_t, 0.15, false, bool(ss.near_carrier_dock) or String(ss.dock_anim_phase) != "", 0.0, Color.WHITE, false):
			ss.draw_texture_rect(ss.ship_textures["carrier"], Rect2(-c_size * 0.5, c_size), false)
		if bool(ss.near_carrier_dock) or String(ss.dock_anim_phase) != "":
			var fd_t: float = float(Time.get_ticks_msec()) * 0.006
			var launching: bool = (String(ss.dock_anim_phase) == "exiting")
			var ch_col: Color = Color(0.32, 1.0, 0.64) if launching else Color(0.32, 0.90, 1.0)
			var door_glow: float = 0.85 if (String(ss.dock_anim_phase) == "entering" or String(ss.dock_anim_phase) == "exiting") else 0.42
			ss.draw_line(Vector2(10.0, -7.0), Vector2(10.0, 7.0), Color(ch_col.r, ch_col.g, ch_col.b, door_glow), 3.0)
			for ci in range(3):
				var phase: float = fmod(fd_t + float(ci) * 0.33, 1.0)
				var cx: float = lerpf(16.0, 50.0, phase if launching else (1.0 - phase))
				var ca: float = sin(phase * PI) * 0.85
				var dir_s: float = 5.0 if launching else -5.0
				ss.draw_polyline(PackedVector2Array([
					Vector2(cx - dir_s, -6.5),
					Vector2(cx + dir_s, 0.0),
					Vector2(cx - dir_s, 6.5),
				]), Color(ch_col.r, ch_col.g, ch_col.b, ca), 1.8, true)
			var ap_pts := PackedVector2Array([
				Vector2(54.0, -5.0), Vector2(59.0, 0.0), Vector2(54.0, 5.0), Vector2(49.0, 0.0), Vector2(54.0, -5.0)
			])
			ss.draw_polyline(ap_pts, Color(ch_col.r, ch_col.g, ch_col.b, 0.72), 1.5, true)
		ss.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		if cam_z < 0.25:
			ss.draw_arc(c_pos, clampf(14.0 / maxf(cam_z, 0.04), 42.0, 260.0), 0.0, TAU, 24, Color(0.56, 0.86, 1.0, 0.85), line_w, true)
		if font != null:
			var c_sc: float = clampf(label_scale, 0.9, 4.2)
			TerminalUI.draw_scaled_text(ss, font, c_pos + Vector2(-44.0 * c_sc, -c_size.y * 0.65 - 12.0 * c_sc), "CITADEL CARRIER [%s]" % InputBindings.hint("F", "A"), 11, c_sc, Color(0.65, 0.90, 1.0))

	# Other pilots' live Carriers
	for oc in ss.other_carriers:
		var oc_owner_low: String = String(oc.get("owner", "")).strip_edges().to_lower()
		var live_carrier_online: bool = false
		for pid in NetworkClient.room_peers.keys():
			var peer: Dictionary = NetworkClient.room_peers[pid]
			if String(peer.get("player_name", "")).strip_edges().to_lower() == oc_owner_low and String(peer.get("ship_class", "")) == "carrier":
				live_carrier_online = true
				break
		if live_carrier_online:
			continue
		var ocp: VerletParticle = oc["particle"]
		var c_size: Vector2 = GameCatalog.SHIPS["carrier"]["sprite_size"]
		ss.draw_set_transform(ocp.position, float(oc["angle"]), Vector2.ONE)
		if not CitadelRendererScript.draw_citadel(ss, c_size, float(Time.get_ticks_msec()) * 0.001 + float(hash(oc_owner_low) % 10), 0.10, false, false, 0.0):
			ss.draw_texture_rect(ss.ship_textures["carrier"], Rect2(-c_size * 0.5, c_size), false)
		ss.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		if font != null:
			ss.draw_string(font, ocp.position + Vector2(-40.0, -34.0), String(oc["name"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(1.0, 0.85, 0.45))

	# 5.5 Modular Lagrange Space Stations
	var now_u: float = UniverseState.get_universal_time()
	var hover_w: Vector2 = ss.camera.position if (InputBindings.using_gamepad and bool(ss.station_panel_open) and bool(ss.station_build_mode)) else ss.get_global_mouse_position()
	for st in UniverseState.get_system_stations(UniverseState.current_gx, UniverseState.current_gy):
		var spv: Dictionary = ss._get_station_world_pos_vel(st)
		if not bool(spv["valid"]):
			continue
		var st_id: String = String(st.get("id", ""))
		var is_near_st: bool = (st_id == String(ss.nearest_station_id))
		var is_arch: bool = (bool(ss.station_panel_open) and String(ss.docked_station_id) == st_id and bool(ss.station_build_mode))
		var d_phase: String = String(ss.station_dock_phase) if String(ss.docked_station_id) == st_id else ""
		StationRenderer.draw_station(
			ss,
			st,
			spv["pos"],
			now_u,
			cam_z,
			label_scale,
			line_w,
			is_near_st,
			float(ss.nearest_station_rel_speed) <= float(ss.dock_max_rel_speed),
			d_phase,
			is_arch,
			String(ss.station_selected_module),
			hover_w,
			bool(ss.station_salvage_mode)
		)
		if UniverseState.capship_owned and UniverseState.active_ship_class != "capship" and UniverseState.capship_moored_station_id == st_id:
			var dry_node: Dictionary = StationRenderer.find_best_dock_node(st, spv["pos"], false, now_u, Vector2.INF, "", true)
			if not dry_node.is_empty():
				var cs_sz: Vector2 = GameCatalog.SHIPS["capship"]["sprite_size"]
				var cs_tex: ImageTexture = ss.ship_textures.get("capship", ss.ship_textures["carrier"])
				ss.draw_set_transform(dry_node["bay_pos"], float(dry_node["angle"]), Vector2.ONE)
				draw_capship_modules(ss)
				ss.draw_texture_rect(cs_tex, Rect2(-cs_sz * 0.5, cs_sz), false)
				ss.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
				if font != null and cam_z > 0.16:
					ss.draw_string(font, (dry_node["bay_pos"] as Vector2) + Vector2(-58.0, -cs_sz.y * 0.62), "❖ SOVEREIGN CAPSHIP [MOORED]", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0.84, 0.64, 1.0, 0.94))


static func _draw_arcs_nav_and_beams(ss: Node2D, font: Font, label_scale: float, _line_w: float) -> void:
	var ship_pos: Vector2 = ss.ship_particle.position
	var bodies: Array = ss.bodies
	var sim_t: float = float(ss._sim_time)

	# 6. Breadcrumb trail & Ghost Arcs
	var warp_trail: Array = ss.warp_trail
	if warp_trail.size() > 1:
		for i in range(1, warp_trail.size()):
			var a: float = float(i) / float(warp_trail.size()) * 0.35
			ss.draw_line(warp_trail[i - 1], warp_trail[i], Color(0.45, 0.78, 1.0, a), 1.5)

	if not bool(ss.descent_active) and not bool(ss.ascent_active):
		draw_dotted_arc(ss, ss.ghost_points, Color(1.0, 0.34, 0.28, 0.78) if bool(ss.ghost_collision) else Color(0.28, 0.92, 1.0, 0.68))
	if bool(ss.ghost_collision):
		ss.draw_circle(ss.ghost_collision_pos, 6.0, Color(1.0, 0.25, 0.20, 0.9))

	if bool(ss.charging_blink):
		var line_col: Color = Color(1.0, 0.28, 0.24, 0.85) if String(ss.blink_blocked_reason) != "" else Color(0.64, 0.44, 1.0, 0.90)
		ss.draw_arc(ship_pos, UniverseState.get_effective_blink_range(), 0.0, TAU, 64, Color(0.64, 0.44, 1.0, 0.22), 1.5, true)
		ss.draw_line(ship_pos, ss.blink_target_world, line_col, 2.0, true)
		ss.draw_arc(ss.blink_target_world, 16.0, 0.0, TAU, 24, line_col, 2.0, true)
		if String(ss.blink_blocked_reason) == "":
			draw_dotted_arc(ss, ss.blink_ghost_points, Color(1.0, 0.34, 0.28, 0.75) if bool(ss.blink_ghost_collision) else Color(0.76, 0.56, 1.0, 0.82))

	if float(ss.blink_flash_timer) > 0.0:
		var p: float = 1.0 - (float(ss.blink_flash_timer) / 0.38)
		ss.draw_line(ss.blink_from_pos, ss.blink_to_pos, Color(0.75, 0.55, 1.0, 1.0 - p), 4.0 * (1.0 - p))
		ss.draw_arc(ss.blink_to_pos, 18.0 + p * 75.0, 0.0, TAU, 32, Color(0.65, 0.92, 1.0, 1.0 - p), 2.5)

	# 6.5 Nav Target Reticle & Auto-Path Route Line
	if String(ss.nav_target_type) != "":
		var nav_st: Dictionary = ss._get_nav_target_state()
		if bool(nav_st.get("valid", false)):
			var center_p: Vector2 = nav_st["center"]
			var goal_p: Vector2 = nav_st["goal_pos"]
			var nav_col: Color = Color(0.28, 1.0, 0.72, 0.92) if bool(ss.autopilot_active) else Color(1.0, 0.84, 0.30, 0.88)
			var route_end: Vector2 = ss.autopilot_goal_pos if bool(ss.autopilot_active) else goal_p

			var seg_vec: Vector2 = route_end - ship_pos
			var seg_len: float = seg_vec.length()
			if seg_len > 16.0:
				var seg_dir: Vector2 = seg_vec / seg_len
				var dash_step: float = clampf(22.0 * label_scale, 14.0, 75.0)
				var d_cur: float = 24.0
				while d_cur < seg_len:
					var d_next: float = minf(d_cur + dash_step * 0.55, seg_len)
					ss.draw_line(ship_pos + seg_dir * d_cur, ship_pos + seg_dir * d_next, Color(nav_col.r, nav_col.g, nav_col.b, 0.58), 2.0)
					d_cur += dash_step

			var ret_r: float = clampf(22.0 * label_scale, 18.0, 62.0)
			if String(ss.nav_target_type) == "body" and int(ss.nav_target_index) >= 0 and int(ss.nav_target_index) < bodies.size():
				ret_r = maxf(ret_r, float(bodies[int(ss.nav_target_index)]["radius"]) + 14.0)
			var pulse_ang: float = Time.get_ticks_msec() * 0.0022
			var diamond := PackedVector2Array([
				center_p + Vector2(ret_r, 0.0).rotated(pulse_ang),
				center_p + Vector2(0.0, ret_r).rotated(pulse_ang),
				center_p + Vector2(-ret_r, 0.0).rotated(pulse_ang),
				center_p + Vector2(0.0, -ret_r).rotated(pulse_ang),
				center_p + Vector2(ret_r, 0.0).rotated(pulse_ang),
			])
			ss.draw_polyline(diamond, nav_col, 2.2, true)
			if font != null:
				var dist_m: float = ship_pos.distance_to(center_p)
				var tag: String = "%s (%.0fm)" % [String(ss.nav_target_label).to_upper(), dist_m]
				TerminalUI.draw_scaled_text(ss, font, center_p + Vector2(-42.0 * label_scale, -ret_r - 8.0 * label_scale), tag, 11, clampf(label_scale, 0.9, 2.2), nav_col)

	# 7. Active Asteroid Mining Beam
	if bool(ss.is_mining_asteroid) and int(ss.mining_target_index) >= 0:
		var target_pos: Vector2 = UniverseGenerator.get_asteroid_position(ss.asteroids[int(ss.mining_target_index)], sim_t)
		if int(ss.mining_blocked_tier) > 0:
			ss.draw_line(ship_pos, target_pos, Color(1.0, 0.28, 0.22, 0.85), 3.0)
			for _sp in range(3):
				var sp_dir: Vector2 = Vector2.RIGHT.rotated(randf_range(0.0, TAU))
				ss.draw_line(target_pos, target_pos + sp_dir * randf_range(10.0, 22.0), Color(1.0, 0.85, 0.55, 0.9), 1.8)
		else:
			var beam_col: Color = UniverseState.get_ship_spec()["accent"]
			var ast_ore_col: Color = GameCatalog.ORES[String(ss.asteroids[int(ss.mining_target_index)]["ore_type"])]["color"]
			ss.draw_line(ship_pos, target_pos, Color(beam_col.r, beam_col.g, beam_col.b, 0.85), 4.0)
			ss.draw_line(ship_pos, target_pos, Color(1.0, 0.98, 0.88, 0.95), 1.5)
			ss.draw_circle(target_pos, randf_range(5.0, 11.0), Color(1.0, 0.78, 0.28, 0.7))
			var mt_ms: float = float(Time.get_ticks_msec()) * 0.0032
			for sh_i in range(4):
				var prog: float = fmod(mt_ms + float(sh_i) * 0.25, 1.0)
				var shard_pt: Vector2 = target_pos.lerp(ship_pos, prog)
				ss.draw_circle(shard_pt, 3.4 * (1.0 - prog * 0.35), ast_ore_col)
				ss.draw_circle(shard_pt, 1.6, Color(1.0, 0.98, 0.92, 0.95))

	# 7.5 Plasma / Gas Ramscoop Streams & Diegetic Fuel/Heat Gauge
	var sc_bi: int = int(ss.in_scoop_zone_body)
	if sc_bi >= 0 and sc_bi < bodies.size():
		var sb: Dictionary = bodies[sc_bi]
		var sb_pos: Vector2 = UniverseGenerator.get_body_position(bodies, sc_bi, sim_t)
		var sb_r: float = float(sb["radius"])
		var is_star_scoop: bool = bool(sb["is_star"])
		var to_body: Vector2 = sb_pos - ship_pos
		var b_dir: Vector2 = to_body.normalized() if to_body.length() > 1.0 else Vector2.RIGHT
		var perp: Vector2 = Vector2(-b_dir.y, b_dir.x)
		var t_ms: float = float(Time.get_ticks_msec()) * 0.004

		if bool(ss.is_scooping):
			var stream_col: Color = Color(1.0, 0.72, 0.22) if is_star_scoop else Color(0.28, 0.96, 0.82)
			var core_col: Color = Color(1.0, 0.96, 0.78) if is_star_scoop else Color(0.75, 1.0, 0.96)
			var intake_pt: Vector2 = ship_pos + Vector2.RIGHT.rotated(float(ss.ship_angle)) * 14.0
			for f_i in range(5):
				var spread: float = (float(f_i) - 2.0) * 0.14
				var rim_dir: Vector2 = (-b_dir).rotated(spread)
				var start_pt: Vector2 = sb_pos + rim_dir * (sb_r * 1.04)
				var mid_pt: Vector2 = start_pt.lerp(intake_pt, 0.5) + perp * sin(t_ms * 1.8 + float(f_i) * 1.3) * 24.0
				ss.draw_line(start_pt, mid_pt, Color(stream_col.r, stream_col.g, stream_col.b, 0.36), 3.2)
				ss.draw_line(mid_pt, intake_pt, Color(stream_col.r, stream_col.g, stream_col.b, 0.72), 2.4)
				var prog: float = fmod(t_ms * 0.65 + float(f_i) * 0.21, 1.0)
				var bead: Vector2 = start_pt.lerp(mid_pt, prog * 2.0) if prog < 0.5 else mid_pt.lerp(intake_pt, (prog - 0.5) * 2.0)
				ss.draw_circle(bead, 3.2, core_col)
			var arc_pulse: float = 0.75 + 0.25 * sin(t_ms * 3.0)
			ss.draw_arc(ship_pos, 22.0, float(ss.ship_angle) - 1.15, float(ss.ship_angle) + 1.15, 20, Color(stream_col.r, stream_col.g, stream_col.b, 0.85 * arc_pulse), 3.2, true)
			ss.draw_circle(intake_pt, 5.5 * arc_pulse, Color(core_col.r, core_col.g, core_col.b, 0.75))

		var inv_z: float = clampf(1.0 / maxf(ss.camera.zoom.x, 0.45), 0.7, 2.2)
		var bar_w: float = 76.0 * inv_z
		var bar_h: float = 7.0 * inv_z
		var anchor: Vector2 = ship_pos + Vector2(-bar_w * 0.5, -44.0 * inv_z)
		var fuel_ratio: float = clampf(UniverseState.fuel / maxf(UniverseState.max_fuel, 1.0), 0.0, 1.0)
		var heat_ratio: float = clampf(UniverseState.heat / 100.0, 0.0, 1.0)
		ss.draw_rect(Rect2(anchor, Vector2(bar_w, bar_h)), Color(0.06, 0.08, 0.12, 0.85))
		var f_col: Color = Color(0.28, 0.96, 0.62) if bool(ss.is_scooping) else Color(0.95, 0.65, 0.22)
		ss.draw_rect(Rect2(anchor, Vector2(bar_w * fuel_ratio, bar_h)), f_col)
		ss.draw_rect(Rect2(anchor, Vector2(bar_w, bar_h)), Color(0.85, 0.95, 1.0, 0.6), false, 1.2)
		var h_anchor: Vector2 = anchor + Vector2(0.0, bar_h + 3.0 * inv_z)
		ss.draw_rect(Rect2(h_anchor, Vector2(bar_w, bar_h * 0.8)), Color(0.06, 0.08, 0.12, 0.85))
		var h_col: Color = Color(1.0, 0.22, 0.16) if heat_ratio > 0.72 else Color(1.0, 0.62, 0.18)
		ss.draw_rect(Rect2(h_anchor, Vector2(bar_w * heat_ratio, bar_h * 0.8)), h_col)
		if font != null:
			var top_txt: String = "+%.0f/s FUEL" % float(ss.scoop_rate_active) if (bool(ss.is_scooping) and fuel_ratio < 0.995) else ("TANK FULL!" if bool(ss.is_scooping) else "NO SCOOP!")
			TerminalUI.draw_scaled_text(ss, font, anchor + Vector2(0.0, -4.0 * inv_z), top_txt, 11, inv_z, f_col)
			if heat_ratio > 0.72:
				TerminalUI.draw_scaled_text(ss, font, h_anchor + Vector2(bar_w + 6.0 * inv_z, 6.0 * inv_z), "HOT!", 11, inv_z, Color(1.0, 0.26, 0.20))

	# 7.6 Orbital Refinery Fuel Link
	if float(ss.refuel_beam_timer) > 0.0 and int(ss.refuel_beam_body_index) > 0 and int(ss.refuel_beam_body_index) < bodies.size():
		var rb_pos: Vector2 = UniverseGenerator.get_body_position(bodies, int(ss.refuel_beam_body_index), sim_t)
		var rb_r: float = float(bodies[int(ss.refuel_beam_body_index)]["radius"])
		var rdir: Vector2 = (ship_pos - rb_pos).normalized()
		var rstart: Vector2 = rb_pos + rdir * rb_r
		var alpha_b: float = clampf(float(ss.refuel_beam_timer) / 0.6, 0.0, 1.0)
		ss.draw_line(rstart, ship_pos, Color(0.24, 0.96, 0.62, 0.45 * alpha_b), 7.0)
		ss.draw_line(rstart, ship_pos, Color(0.75, 1.0, 0.88, 0.92 * alpha_b), 2.2)
		var ft_ms: float = float(Time.get_ticks_msec()) * 0.0028
		for d_i in range(5):
			var prog: float = fmod(ft_ms + float(d_i) * 0.2, 1.0)
			var d_pt: Vector2 = rstart.lerp(ship_pos, prog)
			ss.draw_circle(d_pt, 4.4, Color(0.32, 1.0, 0.68, 0.95 * alpha_b))
			ss.draw_circle(d_pt, 2.0, Color(0.92, 1.0, 0.96, alpha_b))
	elif int(ss.nearest_refinery_body_index) > 0 and int(ss.nearest_refinery_body_index) < bodies.size() and float(ss.nearest_refinery_fuel) >= 1.0 and UniverseState.fuel < UniverseState.max_fuel * 0.96:
		var rb_pos: Vector2 = UniverseGenerator.get_body_position(bodies, int(ss.nearest_refinery_body_index), sim_t)
		var rb_r: float = float(bodies[int(ss.nearest_refinery_body_index)]["radius"])
		var rdir: Vector2 = (ship_pos - rb_pos).normalized()
		var rstart: Vector2 = rb_pos + rdir * (rb_r * 1.05)
		var pulse_r: float = 0.55 + 0.45 * sin(float(Time.get_ticks_msec()) * 0.005)
		ss.draw_arc(rb_pos, rb_r + 10.0, 0.0, TAU, 36, Color(0.32, 0.96, 0.64, 0.35 + pulse_r * 0.25), 2.0, true)
		draw_dotted_arc(ss, PackedVector2Array([rstart, rstart.lerp(ship_pos, 0.33), rstart.lerp(ship_pos, 0.66), ship_pos]), Color(0.32, 0.96, 0.64, 0.42 + pulse_r * 0.22))

	# 8. Orbiting Warp Beacons & Logistics Couriers
	for b_ent in ss.beacon_entities:
		var bp: VerletParticle = b_ent["particle"]
		var pulse: float = 0.5 + 0.5 * sin(Time.get_ticks_msec() * 0.008)
		ss.draw_circle(bp.position, 5.0, Color(0.32, 1.0, 0.72))
		ss.draw_arc(bp.position, 9.0 + pulse * 8.0, 0.0, TAU, 24, Color(0.32, 1.0, 0.72, 0.65 - pulse * 0.45), 1.5)
		if font != null:
			ss.draw_string(font, bp.position + Vector2(10.0, -8.0), String(b_ent["name"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.55, 1.0, 0.80))

	LogisticsRenderer.draw_logistics_couriers(ss, ss.live_logistics_states, ss.camera.zoom.x, label_scale, ss.courier_textures)


static func _draw_remote_peers_and_patrol(ss: Node2D, font: Font, label_scale: float, line_w: float) -> void:
	var cam_z: float = ss.camera.zoom.x
	for rf in ss.remote_blink_flashes:
		var rp: float = 1.0 - clampf(float(rf["timer"]) / 0.42, 0.0, 1.0)
		ss.draw_line(rf["from"], rf["to"], Color(0.45, 0.85, 1.0, 1.0 - rp), 3.6 * (1.0 - rp))
		ss.draw_arc(rf["to"], 16.0 + rp * 70.0, 0.0, TAU, 28, Color(0.95, 0.82, 0.36, 1.0 - rp), 2.2)

	for pid in NetworkClient.room_peers.keys():
		var peer: Dictionary = NetworkClient.room_peers[pid]
		var p_pos: Vector2 = peer.get("render_pos", Vector2.ZERO)
		var p_ang: float = float(peer.get("render_angle", 0.0))
		var p_cls: String = String(peer.get("ship_class", "explorer"))
		var p_spec: Dictionary = GameCatalog.SHIPS.get(p_cls, GameCatalog.SHIPS["explorer"])
		var p_size: Vector2 = p_spec["sprite_size"]
		var p_tex: ImageTexture = ss.ship_textures.get(p_cls, ss.ship_textures["explorer"])

		if bool(peer.get("mining", false)):
			var mt: Vector2 = Vector2(float(peer.get("mining_tx", p_pos.x)), float(peer.get("mining_ty", p_pos.y)))
			if bool(peer.get("mining_blocked", false)):
				ss.draw_line(p_pos, mt, Color(1.0, 0.32, 0.24, 0.82), 2.8)
			else:
				var p_beam: Color = p_spec.get("accent", Color(0.45, 0.92, 1.0))
				ss.draw_line(p_pos, mt, Color(p_beam.r, p_beam.g, p_beam.b, 0.82), 3.6)
				ss.draw_line(p_pos, mt, Color(1.0, 0.98, 0.90, 0.92), 1.4)
				ss.draw_circle(mt, randf_range(4.0, 9.0), Color(1.0, 0.80, 0.32, 0.65))

		if bool(peer.get("scooping", false)):
			ss.draw_arc(p_pos, 22.0, p_ang - 1.1, p_ang + 1.1, 18, Color(0.32, 0.96, 0.84, 0.78), 2.8, true)

		if bool(peer.get("supercruise", false)):
			var p_fwd: Vector2 = Vector2.RIGHT.rotated(p_ang)
			var p_perp: Vector2 = Vector2(-p_fwd.y, p_fwd.x)
			ss.draw_arc(p_pos + p_fwd * 6.0, maxf(p_size.x, p_size.y) * 0.92, p_ang - 1.15, p_ang + 1.15, 18, Color(0.58, 0.44, 1.0, 0.85), 2.8, true)
			ss.draw_line(p_pos - p_fwd * 10.0 + p_perp * 10.0, p_pos - p_fwd * 58.0 + p_perp * 12.0, Color(0.36, 0.92, 1.0, 0.55), 2.0, true)
			ss.draw_line(p_pos - p_fwd * 10.0 - p_perp * 10.0, p_pos - p_fwd * 58.0 - p_perp * 12.0, Color(0.36, 0.92, 1.0, 0.55), 2.0, true)

		# Co-op WS Apollo Reentry Plasma Shock-Cone & Off-World Ascent Plume!
		var p_dmode: String = String(peer.get("descent_mode", ""))
		if p_dmode == "reentry":
			var p_hot: bool = bool(peer.get("reentry_hot", false))
			var p_vel_v := Vector2(float(peer.get("vx", 0.0)), float(peer.get("vy", 0.0)))
			var shock_ang: float = p_vel_v.angle() if p_vel_v.length_squared() > 9.0 else p_ang
			var sr_p: float = maxf(p_size.x, p_size.y) * 0.88
			var sc_p: Color = Color(1.0, 0.34, 0.14, 0.92) if p_hot else Color(1.0, 0.72, 0.24, 0.80)
			ss.draw_arc(p_pos + Vector2.RIGHT.rotated(shock_ang) * 4.0, sr_p, shock_ang - 1.18, shock_ang + 1.18, 18, sc_p, 3.6 if p_hot else 2.4, false)
			ss.draw_arc(p_pos + Vector2.RIGHT.rotated(shock_ang) * 6.0, sr_p * 0.82, shock_ang - 0.82, shock_ang + 0.82, 14, Color(1.0, 0.95, 0.78, 0.82), 1.8, false)
		elif p_dmode == "ascent" or p_dmode == "pdi":
			var p_fwd_a: Vector2 = Vector2.RIGHT.rotated(p_ang)
			var p_perp_a: Vector2 = Vector2(-p_fwd_a.y, p_fwd_a.x)
			var pl_len: float = randf_range(26.0, 42.0) if p_dmode == "ascent" else randf_range(16.0, 26.0)
			var pl_col: Color = Color(1.0, 0.68, 0.20, 0.90) if p_dmode == "ascent" else Color(0.32, 0.94, 1.0, 0.84)
			var stern_a: Vector2 = p_pos - p_fwd_a * (p_size.x * 0.44)
			ss.draw_colored_polygon(PackedVector2Array([
				stern_a + p_perp_a * 5.5,
				stern_a - p_fwd_a * pl_len,
				stern_a - p_perp_a * 5.5,
			]), pl_col)
			ss.draw_colored_polygon(PackedVector2Array([
				stern_a + p_perp_a * 2.6,
				stern_a - p_fwd_a * (pl_len * 0.58),
				stern_a - p_perp_a * 2.6,
			]), Color(1.0, 0.97, 0.86, 0.95))

		ss.draw_set_transform(p_pos, p_ang, Vector2.ONE)
		var p_rear: float = -p_size.x * 0.44
		if bool(peer.get("thrusting", false)):
			var fl: float = randf_range(12.0, 21.0) * (1.4 if p_cls == "carrier" else 1.0)
			var fw: float = 6.5 if p_cls == "carrier" else 3.8
			ss.draw_colored_polygon(PackedVector2Array([
				Vector2(p_rear, -fw),
				Vector2(p_rear - fl, 0.0),
				Vector2(p_rear, fw),
			]), Color(0.38, 0.90, 1.0, 0.88))
		elif bool(peer.get("reversing", false)):
			var p_front: float = p_size.x * 0.42
			ss.draw_line(Vector2(p_front, -5.0), Vector2(p_front + 8.0, -7.0), Color(0.75, 0.94, 1.0, 0.75), 1.8)
			ss.draw_line(Vector2(p_front, 5.0), Vector2(p_front + 8.0, 7.0), Color(0.75, 0.94, 1.0, 0.75), 1.8)
		if p_cls == "carrier":
			var p_thr: float = 1.0 if bool(peer.get("thrusting", false)) else 0.12
			var p_sc: bool = bool(peer.get("supercruise", false))
			var p_lb: bool = bool(peer.get("lightbar", false))
			if not CitadelRendererScript.draw_citadel(ss, p_size, float(Time.get_ticks_msec()) * 0.001 + float(hash(String(pid)) % 10), p_thr, p_sc, false, 0.0, Color.WHITE, p_lb):
				ss.draw_texture_rect(p_tex, Rect2(-p_size * 0.5, p_size), false)
		elif p_cls == "explorer":
			var p_thr_e: float = 1.0 if bool(peer.get("thrusting", false)) else 0.12
			var p_sc_e: bool = bool(peer.get("supercruise", false))
			if not ExplorerRendererScript.draw_explorer(ss, p_size, float(Time.get_ticks_msec()) * 0.001 + float(hash(String(pid)) % 10), p_thr_e, p_sc_e, Color.WHITE):
				ss.draw_texture_rect(p_tex, Rect2(-p_size * 0.5, p_size), false)
		else:
			ss.draw_texture_rect(p_tex, Rect2(-p_size * 0.5, p_size), false)
		ss.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

		var ring_r: float = maxf(p_size.x, p_size.y) * 0.62
		var zoom_ring_r: float = clampf(12.0 / maxf(cam_z, 0.04), 30.0, 210.0)
		var p_bounty: int = int(peer.get("bounty_cr", 0))
		var p_standing: int = int(peer.get("standing", 0))
		var p_crim: bool = bool(peer.get("criminal", false)) or p_bounty > 0 or p_standing <= -60
		var p_ring_col: Color = Color(1.0, 0.28, 0.30, 0.90) if p_crim else (Color(0.32, 0.96, 0.68, 0.78) if p_standing >= 60 else Color(1.0, 0.84, 0.32, 0.65))
		ss.draw_arc(p_pos, ring_r, 0.0, TAU, 24, p_ring_col, 2.0 if p_crim else 1.5, true)
		if cam_z < 0.25:
			ss.draw_arc(p_pos, zoom_ring_r, 0.0, TAU, 16, p_ring_col, line_w, true)
		if font != null:
			var p_lbl: String = String(peer.get("player_name", "Pilot")).to_upper()
			if p_bounty > 0:
				p_lbl += " [WANTED %d Cr]" % p_bounty
			elif p_crim:
				p_lbl += " [OUTLAW]"
			elif p_standing >= 60:
				p_lbl += " [VANGUARD]"
			elif p_standing <= -20:
				p_lbl += " [SUSPECT]"
			var p_sc_lbl: float = clampf(label_scale, 0.9, 10.5)
			var y_off: float = (zoom_ring_r if cam_z < 0.25 else ring_r) + 6.0 * p_sc_lbl
			TerminalUI.draw_scaled_text(ss, font, p_pos + Vector2(-28.0 * p_sc_lbl, -y_off), p_lbl, 11, p_sc_lbl, p_ring_col.lightened(0.18))

	if bool(ss.patrol_lock_active) and ss.ship_particle != null:
		var p_pulse: float = 0.5 + 0.5 * sin(float(Time.get_ticks_msec()) * 0.018)
		ss.draw_line(ss.patrol_lock_origin, ss.ship_particle.position, Color(1.0, 0.22, 0.28, 0.55 + p_pulse * 0.40), 2.8, true)
		ss.draw_arc(ss.ship_particle.position, 28.0 + p_pulse * 8.0, 0.0, TAU, 24, Color(1.0, 0.28, 0.32, 0.88), 2.2, true)
		if font != null:
			ss.draw_string(font, ss.ship_particle.position + Vector2(-52.0, -34.0), "⛨ SECURITY PATROL LOCK!", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(1.0, 0.36, 0.38))


static func _draw_player_ship_and_cues(ss: Node2D, font: Font, label_scale: float, line_w: float, draw_flare_phase: String) -> void:
	var cue_t: float = float(Time.get_ticks_msec()) * 0.005
	var ship_pos: Vector2 = ss.ship_particle.position
	var active_spec: Dictionary = UniverseState.get_ship_spec()
	var s_size: Vector2 = active_spec["sprite_size"]
	var cam_z: float = ss.camera.zoom.x

	# Glowing tether to actionable Salvage Wreck / Carrier Dock / Station Dock / Landable Planet
	var tether_target: Vector2 = Vector2.ZERO
	var tether_active: bool = false
	var tether_ready: bool = true
	var tether_prefer_carrier: bool = ss._should_prefer_carrier_over_station()
	var tether_prefer_planet: bool = ss._should_prefer_planet_over_station()
	if int(ss.nearest_wreck_index) >= 0 and int(ss.nearest_wreck_index) < ss.salvage_wrecks.size():
		tether_target = ss._get_wreck_position(ss.salvage_wrecks[int(ss.nearest_wreck_index)])
		tether_active = true
		tether_ready = true
	elif tether_prefer_carrier:
		tether_target = ss.carrier_particle.position
		tether_active = true
		tether_ready = (float(ss.carrier_rel_speed) <= float(ss.dock_max_rel_speed))
	elif String(ss.nearest_station_id) != "" and String(ss.station_dock_phase) == "" and not tether_prefer_planet:
		var tst: Dictionary = UniverseState.get_station_by_id(UniverseState.current_gx, UniverseState.current_gy, String(ss.nearest_station_id))
		if not tst.is_empty():
			var tspv: Dictionary = ss._get_station_world_pos_vel(tst)
			if bool(tspv["valid"]):
				var is_c: bool = (UniverseState.active_ship_class == "carrier")
				var is_cs_t: bool = (UniverseState.active_ship_class == "capship")
				var tdnode: Dictionary = StationRenderer.find_best_dock_node(tst, tspv["pos"], is_c, UniverseState.get_universal_time(), ship_pos, "", is_cs_t)
				tether_target = tdnode.get("bay_pos", tspv["pos"])
				tether_active = true
				tether_ready = (float(ss.nearest_station_rel_speed) <= float(ss.dock_max_rel_speed)) and (not is_cs_t or not tdnode.is_empty())
	elif bool(ss.near_carrier_dock) and ss.carrier_particle != null and UniverseState.active_ship_class != "carrier" and UniverseState.active_ship_class != "capship" and not tether_prefer_planet:
		tether_target = ss.carrier_particle.position
		tether_active = true
		tether_ready = (float(ss.carrier_rel_speed) <= float(ss.dock_max_rel_speed))
	elif int(ss.nearest_landable_index) > 0 and bool(active_spec["can_land"]):
		tether_target = UniverseGenerator.get_body_position(ss.bodies, int(ss.nearest_landable_index), float(ss._sim_time))
		tether_active = true
		tether_ready = (float(ss.nearest_landable_rel_speed) <= float(ss.landing_max_rel_speed))

	if tether_active:
		var t_col: Color = Color(0.26, 0.96, 0.64, 0.72) if tether_ready else Color(1.0, 0.76, 0.22, 0.65)
		ss.draw_line(ship_pos, tether_target, Color(t_col.r, t_col.g, t_col.b, 0.32), 2.5)
		for b_i in range(3):
			var bp: float = fmod(cue_t * 0.45 + float(b_i) * 0.33, 1.0)
			ss.draw_circle(ship_pos.lerp(tether_target, bp), 3.0 if tether_ready else 2.2, t_col)

	if UniverseState.heat > 22.0:
		var h_frac: float = clampf((UniverseState.heat - 22.0) / 78.0, 0.0, 1.0)
		var h_pulse: float = 0.75 + 0.25 * sin(cue_t * (3.5 if h_frac > 0.65 else 1.8))
		var h_aura: Color = Color(1.0, 0.22, 0.14) if h_frac > 0.65 else Color(1.0, 0.62, 0.18)
		var hull_r: float = maxf(s_size.x, s_size.y) * 0.62
		ss.draw_circle(ship_pos, hull_r * (1.2 + h_frac * 0.55), Color(h_aura.r, h_aura.g, h_aura.b, 0.16 * h_frac * h_pulse))
		ss.draw_arc(ship_pos, hull_r * (1.05 + h_frac * 0.35), 0.0, TAU, 28, Color(h_aura.r, h_aura.g, h_aura.b, 0.85 * h_frac * h_pulse), 2.4, true)

	if draw_flare_phase == "active":
		var halo_r: float = maxf(s_size.x, s_size.y) * 0.85
		if bool(ss.in_planetary_shadow):
			ss.draw_arc(ship_pos, halo_r, 0.0, TAU, 28, Color(0.32, 0.92, 1.0, 0.75), 2.0, true)
		else:
			for _sp in range(2):
				var sa: float = randf_range(0.0, TAU)
				var sp_p: Vector2 = ship_pos + Vector2(cos(sa), sin(sa)) * halo_r
				ss.draw_line(sp_p, sp_p + Vector2(cos(sa), sin(sa)) * randf_range(8.0, 18.0), Color(1.0, 0.65, 0.20, 0.85), 1.8)

	WorldFxHelper.draw_bursts(ss, ss.fx_bursts, font, label_scale)
	var is_ext_dock: bool = bool(ss.station_dock_node.get("is_capital_berth", false)) or bool(ss.station_dock_node.get("is_capship_drydock", false))
	var hidden_in_station: bool = (String(ss.station_dock_phase) == "docked" and not is_ext_dock)
	if String(ss.dock_anim_phase) == "docked" or hidden_in_station:
		return

	var ship_draw_scale: float = 1.0
	if bool(ss.ascent_active):
		ship_draw_scale = float(ss.ascent_scale)
	elif bool(ss.gate_exit_active):
		if bool(ss.gate_exit_held):
			ship_draw_scale = 0.01
		else:
			ship_draw_scale = lerpf(0.14, 1.0, clampf(float(ss.gate_exit_t) / 0.55, 0.0, 1.0))
			var ring_u: float = clampf(float(ss.gate_exit_t) / 0.85, 0.0, 1.0)
			var ring_a: float = (1.0 - ring_u) * 0.92
			ss.draw_arc(ship_pos, lerpf(10.0, 74.0, ring_u), 0.0, TAU, 28, Color(0.58, 0.42, 1.0, ring_a), 3.2, true)
			ss.draw_arc(ship_pos, lerpf(6.0, 48.0, ring_u), 0.0, TAU, 24, Color(0.32, 0.96, 1.0, ring_a * 0.9), 2.0, true)
	elif String(ss.dock_anim_phase) == "entering" and float(ss.dock_anim_t) >= 0.48:
		ship_draw_scale = lerpf(1.0, 0.42, clampf((float(ss.dock_anim_t) - 0.48) / 0.52, 0.0, 1.0))
	elif String(ss.dock_anim_phase) == "exiting":
		ship_draw_scale = lerpf(0.42, 1.0, clampf(float(ss.dock_anim_t) / 0.65, 0.0, 1.0))
	elif String(ss.station_dock_phase) == "entering" and not is_ext_dock and float(ss.station_dock_t) >= 0.48:
		ship_draw_scale = lerpf(1.0, 0.42, clampf((float(ss.station_dock_t) - 0.48) / 0.52, 0.0, 1.0))
	elif String(ss.station_dock_phase) == "exiting" and not is_ext_dock:
		ship_draw_scale = lerpf(0.42, 1.0, clampf(float(ss.station_dock_t) / 0.65, 0.0, 1.0))

	if String(ss.dock_anim_phase) == "" and String(ss.station_dock_phase) == "" and ss.ship_particle.velocity.length() > 12.0:
		var v_dir: Vector2 = ss.ship_particle.velocity.normalized()
		var tip: float = maxf(s_size.x, s_size.y) * 0.65
		ss.draw_line(ship_pos + v_dir * tip, ship_pos + v_dir * (tip + 16.0), Color(0.38, 0.96, 0.62, 0.72), 2.0)

	if bool(ss.supercruise_active) and String(ss.dock_anim_phase) == "" and String(ss.station_dock_phase) == "":
		var sc_fwd: Vector2 = Vector2.RIGHT.rotated(float(ss.ship_angle))
		var sc_perp: Vector2 = Vector2(-sc_fwd.y, sc_fwd.x)
		var sc_r: float = maxf(s_size.x, s_size.y) * (0.95 + 0.12 * sin(cue_t * 4.5))
		var sc_a: float = clampf(float(ss.supercruise_spool_t), 0.25, 1.0)
		ss.draw_arc(ship_pos + sc_fwd * 6.0, sc_r, float(ss.ship_angle) - 1.25, float(ss.ship_angle) + 1.25, 22, Color(0.62, 0.42, 1.0, 0.85 * sc_a), 3.4, true)
		ss.draw_arc(ship_pos + sc_fwd * 9.0, sc_r * 0.82, float(ss.ship_angle) - 0.95, float(ss.ship_angle) + 0.95, 18, Color(0.34, 0.95, 1.0, 0.92 * sc_a), 2.0, true)
		for st_i in range(-2, 3):
			var lat: float = float(st_i) * (s_size.y * 0.36)
			var phase_s: float = fmod(cue_t * 3.8 + float(st_i + 3) * 0.27, 1.0)
			var tail_start: Vector2 = ship_pos + sc_perp * lat - sc_fwd * (12.0 + phase_s * 18.0)
			var tail_end: Vector2 = tail_start - sc_fwd * (42.0 + 36.0 * sc_a)
			var st_col: Color = Color(0.34, 0.94, 1.0, 0.52 * sc_a) if (st_i % 2 == 0) else Color(0.72, 0.48, 1.0, 0.46 * sc_a)
			ss.draw_line(tail_start, tail_end, st_col, 2.0, true)

	if bool(ss.descent_active) and float(ss.descent_pred.get("current_alt", 999.0)) < OrbitalDescentScript.ATMO_HEIGHT_PX:
		var dbi_p: int = int(ss.descent_body_index)
		if dbi_p > 0 and dbi_p < ss.bodies.size():
			var b_vel_p: Vector2 = UniverseGenerator.get_body_velocity(ss.bodies, dbi_p, float(ss._sim_time))
			var rv_p: Vector2 = ss.ship_particle.velocity - b_vel_p
			if rv_p.length_squared() > 16.0:
				var p_ang: float = rv_p.angle()
				var alt_f: float = 1.0 - clampf(float(ss.descent_pred.get("current_alt", 0.0)) / OrbitalDescentScript.ATMO_HEIGHT_PX, 0.0, 1.0)
				var is_hot_p: bool = bool(ss.descent_pred.get("entry_hot", false))
				var shock_c: Color = Color(1.0, 0.34, 0.12, 0.90 * alt_f) if is_hot_p else Color(1.0, 0.72, 0.24, 0.72 * alt_f)
				var shock_r: float = maxf(s_size.x, s_size.y) * (0.78 + 0.16 * alt_f)
				ss.draw_arc(ship_pos + Vector2.RIGHT.rotated(p_ang) * 4.0, shock_r, p_ang - 1.18, p_ang + 1.18, 18, shock_c, 3.6 if is_hot_p else 2.4, false)
				ss.draw_arc(ship_pos + Vector2.RIGHT.rotated(p_ang) * 6.0, shock_r * 0.85, p_ang - 0.85, p_ang + 0.85, 14, Color(1.0, 0.95, 0.78, 0.78 * alt_f), 1.8, false)

	ss.draw_set_transform(ship_pos, float(ss.ship_angle), Vector2(ship_draw_scale, ship_draw_scale))
	var rear_x: float = -s_size.x * 0.44
	if bool(ss.is_thrusting):
		var is_cap_thr: bool = (UniverseState.active_ship_class == "capship")
		var is_car_thr: bool = (UniverseState.active_ship_class == "carrier")
		var flame_len: float = randf_range(13.0, 24.0) * (1.85 if is_cap_thr else (1.45 if is_car_thr else 1.0))
		var flame_w: float = 11.5 if is_cap_thr else (7.0 if is_car_thr else 4.2)
		var flame_col: Color = Color(0.68, 0.48, 1.0, 0.94) if is_cap_thr else (Color(0.36, 0.82, 1.0, 0.92) if is_car_thr else Color(1.0, 0.62, 0.16, 0.92))
		ss.draw_colored_polygon(PackedVector2Array([Vector2(rear_x, -flame_w), Vector2(rear_x - flame_len, 0.0), Vector2(rear_x, flame_w)]), flame_col)
		ss.draw_colored_polygon(PackedVector2Array([Vector2(rear_x, -flame_w * 0.45), Vector2(rear_x - flame_len * 0.55, 0.0), Vector2(rear_x, flame_w * 0.45)]), Color(0.88, 0.98, 1.0, 0.95))
	elif bool(ss.is_reversing):
		var front_x: float = s_size.x * 0.42
		ss.draw_line(Vector2(front_x, -6.0), Vector2(front_x + 9.0, -8.0), Color(0.72, 0.92, 1.0, 0.8), 2.0)
		ss.draw_line(Vector2(front_x, 6.0), Vector2(front_x + 9.0, 8.0), Color(0.72, 0.92, 1.0, 0.8), 2.0)
	elif bool(ss.orbit_lock_rcs_active):
		ss.draw_circle(Vector2(rear_x - 3.0, -s_size.y * 0.30), 2.2, Color(0.42, 0.92, 1.0, 0.85))
		ss.draw_circle(Vector2(rear_x - 3.0, s_size.y * 0.30), 2.2, Color(0.42, 0.92, 1.0, 0.85))
	var strafe_v: float = float(ss.strafe_input)
	if absf(strafe_v) > 0.05 and UniverseState.fuel > 0.0:
		var side_y: float = (s_size.y * 0.46) * (-1.0 if strafe_v > 0.0 else 1.0)
		var jet_y: float = side_y + (-10.0 if strafe_v > 0.0 else 10.0)
		ss.draw_line(Vector2(4.0, side_y), Vector2(4.0, jet_y), Color(0.42, 0.94, 1.0, 0.88), 2.2)
		ss.draw_line(Vector2(-6.0, side_y), Vector2(-6.0, jet_y), Color(0.42, 0.94, 1.0, 0.88), 2.2)

	if UniverseState.active_ship_class == "carrier":
		var thr_lv: float = 1.0 if bool(ss.is_thrusting) else (0.45 if (bool(ss.is_reversing) or absf(strafe_v) > 0.05) else 0.12)
		var sc_on: bool = bool(ss.supercruise_active) and float(ss.supercruise_spool_t) >= 0.45
		var man_lv: float = absf(strafe_v) + (0.6 if bool(ss.orbit_lock_rcs_active) else 0.0)
		if not CitadelRendererScript.draw_citadel(ss, s_size, float(Time.get_ticks_msec()) * 0.001, thr_lv, sc_on, bool(ss.station_panel_open), man_lv, Color.WHITE, bool(ss.citadel_lightbar_on)):
			var fallback_tex: ImageTexture = ss.ship_textures.get("carrier", ss.ship_textures["explorer"])
			ss.draw_texture_rect(fallback_tex, Rect2(-s_size * 0.5, s_size), false)
	elif UniverseState.active_ship_class == "capship":
		draw_capship_modules(ss)
		var cs_tex: ImageTexture = ss.ship_textures.get("capship", ss.ship_textures["carrier"])
		ss.draw_texture_rect(cs_tex, Rect2(-s_size * 0.5, s_size), false)
	elif UniverseState.active_ship_class == "explorer":
		var thr_lv_e: float = 1.0 if bool(ss.is_thrusting) else (0.45 if (bool(ss.is_reversing) or absf(strafe_v) > 0.05) else 0.12)
		var sc_on_e: bool = bool(ss.supercruise_active) and float(ss.supercruise_spool_t) >= 0.45
		if not ExplorerRendererScript.draw_explorer(ss, s_size, float(Time.get_ticks_msec()) * 0.001, thr_lv_e, sc_on_e, Color.WHITE):
			var fb_exp: ImageTexture = ss.ship_textures["explorer"]
			ss.draw_texture_rect(fb_exp, Rect2(-s_size * 0.5, s_size), false)
	else:
		var active_tex: ImageTexture = ss.ship_textures.get(UniverseState.active_ship_class, ss.ship_textures["explorer"])
		ss.draw_texture_rect(active_tex, Rect2(-s_size * 0.5, s_size), false)
	ss.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	if cam_z < 0.25:
		ss.draw_arc(ship_pos, clampf(11.0 / maxf(cam_z, 0.04), 28.0, 200.0), 0.0, TAU, 24, Color(0.32, 0.96, 0.72, 0.92), line_w, true)

	ss.space_combat.draw_combat(ss, ship_pos, ThemeDB.fallback_font, label_scale)
	if bool(ss.station_panel_open) and bool(ss.station_build_mode) and InputBindings.using_gamepad:
		var cp: Vector2 = ss.camera.position
		var cr: float = clampf(16.0 / maxf(cam_z, 0.14), 10.0, 48.0)
		var ccol: Color = TerminalUI.ACCENT_RED if bool(ss.station_salvage_mode) else TerminalUI.ACCENT_CYAN
		ss.draw_arc(cp, cr, 0.0, TAU, 24, ccol, 2.0 / maxf(cam_z, 0.25), true)
		ss.draw_line(cp + Vector2(-cr * 1.4, 0.0), cp + Vector2(-cr * 0.5, 0.0), ccol, 1.8 / maxf(cam_z, 0.25))
		ss.draw_line(cp + Vector2(cr * 0.5, 0.0), cp + Vector2(cr * 1.4, 0.0), ccol, 1.8 / maxf(cam_z, 0.25))
		ss.draw_line(cp + Vector2(0.0, -cr * 1.4), cp + Vector2(0.0, -cr * 0.5), ccol, 1.8 / maxf(cam_z, 0.25))
		ss.draw_line(cp + Vector2(0.0, cr * 0.5), cp + Vector2(0.0, cr * 1.4), ccol, 1.8 / maxf(cam_z, 0.25))
