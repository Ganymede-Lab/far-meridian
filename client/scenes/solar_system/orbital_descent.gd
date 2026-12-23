class_name OrbitalDescent
extends RefCounted
## Apollo 11 "BURN_BABY_BURN" Velocity Verlet Orbital Descent & PDI Guidance Module.
##
## Turns planetary landing into a tactile real-time Verlet orbital maneuver:
## - Plots ContinentMap Landing Zones & player FOB Pads directly onto the planet's rim
## - Predicts planet-relative Velocity Verlet trajectories (closed orbits & braking spirals)
## - Supports BOTH manual retrograde de-orbit burns (with Apollo PDI precision throttle)
##   AND armed AGC "BURN_BABY_BURN" Master Ignition autopilot (Coast -> PDI Burn -> Terminal Brake)
## - Forgiving prototype rules: off-pad impact lands at that exact wild continent longitude;
##   hot atmospheric entry triggers plasma FX + shield/heat scuff instead of unfair instakill.

const ATMO_HEIGHT_PX: float = 46.0
const TOUCHDOWN_MARGIN_PX: float = 9.0
const LZ_CAPTURE_RAD: float = 0.24 # ~13.7 deg angular capture window around any LZ rim pin
const HOT_ENTRY_RADIAL_SPD: float = 52.0
const SAFE_TERMINAL_SPD: float = 24.0


static func build_rim_lz_markers(zones: Array, cm) -> Array[Dictionary]:
	var markers: Array[Dictionary] = []
	var map_w: float = float(cm.map_w) if cm != null and int(cm.map_w) > 0 else 256.0
	var count := maxi(1, zones.size())
	for i in range(zones.size()):
		var lz: Dictionary = zones[i]
		var tile: Vector2i = lz.get("tile", Vector2i.ZERO)
		# Map continent X coordinate cleanly to orbital rim longitude [0, TAU)
		var lon: float = wrapf((float(tile.x) / map_w) * TAU, 0.0, TAU)
		# Keep distinct pins slightly separated if two LZs share a very close longitude
		for prev in markers:
			var prev_lon: float = float(prev["angle"])
			if absf(wrapf(lon - prev_lon, -PI, PI)) < 0.22:
				lon = wrapf(lon + (TAU / float(count + 2)) * 0.45, 0.0, TAU)
		markers.append({
			"id": String(lz.get("id", "lz_01")),
			"code": String(lz.get("code", "LZ-01")),
			"name": String(lz.get("name", "Landing Zone")),
			"kind": String(lz.get("kind", "natural")),
			"angle": lon,
			"lon_deg": int(roundf(rad_to_deg(lon))) % 360,
			"tile": tile,
			"color": lz.get("color", Color(0.32, 0.96, 1.0)),
		})
	return markers


static func get_target_orbit_radius(body: Dictionary) -> float:
	var r: float = float(body.get("radius", 120.0))
	return r + clampf(r * 0.80, 68.0, 148.0)


static func get_atmo_height(body: Dictionary) -> float:
	var r: float = float(body.get("radius", 120.0))
	return clampf(r * 0.34, 24.0, ATMO_HEIGHT_PX)


static func get_body_burn_scale(body: Dictionary) -> float:
	## Scales retrograde/trim thrust proportionally to local circular velocity (v_circ / 48)
	## so tiny moons & small rocky planets get the EXACT same smooth, zero-oscillation Apollo burn feel
	## as massive super-Earths instead of twitchy over-corrected afterburns!
	var v_circ: float = absf(compute_circular_velocity(body, get_target_orbit_radius(body), 1.0))
	return clampf(v_circ / 48.0, 0.26, 1.15)


static func compute_circular_velocity(body: Dictionary, orbit_r: float, orbit_dir: float) -> float:
	var mass: float = maxf(float(body.get("mass", 10000.0)), 1000.0)
	return sqrt((UniverseGenerator.G_CONST * mass) / maxf(orbit_r, 20.0)) * (1.0 if orbit_dir >= 0.0 else -1.0)


static func inject_clean_orbit(
	bodies: Array,
	body_idx: int,
	ship_p: VerletParticle,
	sim_time: float
) -> Dictionary:
	## Smoothly puts the ship into a real Velocity Verlet orbit around body_idx if it isn't
	## already in a sane orbital band, preserving current approach side & orbit direction!
	var b: Dictionary = bodies[body_idx]
	var b_pos: Vector2 = UniverseGenerator.get_body_position(bodies, body_idx, sim_time)
	var b_vel: Vector2 = UniverseGenerator.get_body_velocity(bodies, body_idx, sim_time)
	var b_rad: float = float(b.get("radius", 120.0))
	var rel_p: Vector2 = ship_p.position - b_pos
	var dist: float = rel_p.length()
	var r_dir: Vector2 = (rel_p / dist) if dist > 1.0 else Vector2.RIGHT
	var rel_v: Vector2 = ship_p.velocity - b_vel

	# Choose prograde orbit direction matching current angular momentum (default CCW = +1)
	var cross_z: float = rel_p.x * rel_v.y - rel_p.y * rel_v.x
	var orbit_dir: float = -1.0 if cross_z < -15.0 else 1.0
	var target_r: float = get_target_orbit_radius(b)
	var use_r: float = clampf(dist, b_rad + 78.0, target_r + 48.0)
	if dist < b_rad + 68.0 or dist > target_r + 85.0:
		use_r = target_r
		ship_p.position = b_pos + r_dir * use_r

	var t_dir: Vector2 = Vector2(-r_dir.y, r_dir.x) * orbit_dir
	var v_circ: float = absf(compute_circular_velocity(b, use_r, orbit_dir))
	# Preserve gentle eccentricity if already near-orbital, otherwise circularize cleanly
	var cur_tang: float = rel_v.dot(t_dir)
	var cur_rad: float = rel_v.dot(r_dir)
	var already_orbital: bool = (
		dist >= b_rad + 68.0
		and dist <= target_r + 85.0
		and cur_tang > v_circ * 0.65
		and cur_tang < v_circ * 1.32
		and absf(cur_rad) < v_circ * 0.40
	)
	if not already_orbital:
		ship_p.velocity = b_vel + t_dir * v_circ
	return {
		"orbit_dir": orbit_dir,
		"orbit_r": use_r,
		"v_circ": v_circ,
		"ship_angle": t_dir.angle(),
	}


static func predict_planet_frame_arc(
	bodies: Array,
	body_idx: int,
	ship_p: VerletParticle,
	sim_time: float,
	lz_markers: Array,
	steps: int = 165,
	dt: float = 0.24
) -> Dictionary:
	## Runs a dedicated planet-frame Velocity Verlet trajectory simulation (using exact body gravity
	## without star tidal drift) so closed orbits, periapsis/apoapsis, and surface impact reticles
	## are rock-solid and respond instantaneously as you burn retrograde!
	var b: Dictionary = bodies[body_idx]
	var b_pos0: Vector2 = UniverseGenerator.get_body_position(bodies, body_idx, sim_time)
	var b_vel0: Vector2 = UniverseGenerator.get_body_velocity(bodies, body_idx, sim_time)
	var b_rad: float = float(b.get("radius", 120.0))
	var b_mass: float = maxf(float(b.get("mass", 10000.0)), 1000.0)
	var mu: float = UniverseGenerator.G_CONST * b_mass
	var hit_r: float = b_rad + TOUCHDOWN_MARGIN_PX

	var rel_p: Vector2 = ship_p.position - b_pos0
	var rel_v: Vector2 = ship_p.velocity - b_vel0
	var cur_r: float = maxf(rel_p.length(), 1.0)
	var cur_alt: float = maxf(0.0, cur_r - b_rad)
	var cur_r_dir: Vector2 = rel_p / cur_r
	var cur_radial_spd: float = -rel_v.dot(cur_r_dir) # positive = descending toward planet
	var cur_rel_spd: float = rel_v.length()

	var pts := PackedVector2Array()
	pts.append(b_pos0 + rel_p)

	var p := VerletParticle.new(rel_p.x, rel_p.y, rel_v.x, rel_v.y, ship_p.mass)
	var r0: float = maxf(p.position.length(), b_rad * 0.5)
	p.acceleration = -p.position.normalized() * (mu / (r0 * r0))

	var min_r: float = cur_r
	var max_r: float = cur_r
	var pe_pos: Vector2 = b_pos0 + rel_p
	var ap_pos: Vector2 = b_pos0 + rel_p
	var will_impact: bool = false
	var impact_angle: float = wrapf(rel_p.angle(), 0.0, TAU)
	var impact_world: Vector2 = b_pos0 + rel_p.normalized() * hit_r
	var impact_eta: float = 0.0
	var impact_radial_spd: float = 0.0
	var impact_total_spd: float = 0.0

	for i in range(1, steps + 1):
		p.update_position(dt)
		var dist: float = p.position.length()
		var n_dir: Vector2 = (p.position / dist) if dist > 0.01 else Vector2.RIGHT
		var soft_r: float = maxf(dist, b_rad * 0.65)
		var acc: Vector2 = -n_dir * (mu / (soft_r * soft_r))
		p.update_velocity(acc, dt)

		if dist <= hit_r:
			will_impact = true
			impact_angle = wrapf(n_dir.angle(), 0.0, TAU)
			impact_world = b_pos0 + n_dir * hit_r
			impact_eta = float(i) * dt
			impact_radial_spd = maxf(0.0, -p.velocity.dot(n_dir))
			impact_total_spd = p.velocity.length()
			min_r = hit_r
			pe_pos = impact_world
			pts.append(impact_world)
			break

		if dist < min_r:
			min_r = dist
			pe_pos = b_pos0 + p.position
		if dist > max_r:
			max_r = dist
			ap_pos = b_pos0 + p.position
		pts.append(b_pos0 + p.position)

		# Stop drawing once we've completed ~1.15 full orbits so the ellipse stays crisp!
		if i > 28 and p.position.distance_squared_to(rel_p) < 225.0 and p.velocity.dot(rel_v) > 0.0:
			break

	var locked_lz: Dictionary = {}
	if will_impact:
		locked_lz = find_lz_at_angle(lz_markers, impact_angle)

	var atmo_h: float = get_atmo_height(b)
	var hot_thresh: float = clampf(absf(compute_circular_velocity(b, get_target_orbit_radius(b), 1.0)) * 1.12, 32.0, HOT_ENTRY_RADIAL_SPD)
	return {
		"points": pts,
		"body_pos": b_pos0,
		"body_rad": b_rad,
		"current_alt": cur_alt,
		"rel_speed": cur_rel_spd,
		"radial_speed": cur_radial_spd,
		"periapsis_alt": min_r - b_rad,
		"apoapsis_alt": max_r - b_rad,
		"pe_pos": pe_pos,
		"ap_pos": ap_pos,
		"will_impact": will_impact,
		"impact_angle": impact_angle,
		"impact_lon_deg": int(roundf(rad_to_deg(impact_angle))) % 360,
		"impact_world": impact_world,
		"impact_eta": impact_eta,
		"impact_radial_spd": impact_radial_spd,
		"impact_total_spd": impact_total_spd,
		"entry_hot": (will_impact and impact_radial_spd >= hot_thresh) or (cur_alt < atmo_h and cur_radial_spd >= hot_thresh),
		"locked_lz": locked_lz,
	}


static func find_lz_at_angle(lz_markers: Array, angle_rad: float, max_err: float = LZ_CAPTURE_RAD) -> Dictionary:
	var best: Dictionary = {}
	var best_err: float = max_err
	for m in lz_markers:
		var err: float = absf(wrapf(angle_rad - float(m["angle"]), -PI, PI))
		if err <= best_err:
			best_err = err
			best = m
	return best


static func find_marker_by_id(lz_markers: Array, lz_id: String) -> Dictionary:
	for m in lz_markers:
		if String(m.get("id", "")) == lz_id:
			return m
	return lz_markers[0] if not lz_markers.is_empty() else {}


static func step_agc_pdi(
	bodies: Array,
	body_idx: int,
	ship_p: VerletParticle,
	ship_angle: float,
	sim_time: float,
	total_grav: Vector2,
	target_lz: Dictionary,
	orbit_dir: float,
	agc_phase: String,
	pred: Dictionary,
	max_accel: float,
	turn_spd: float,
	dt: float
) -> Dictionary:
	## Apollo 11 "BURN_BABY_BURN" AGC Powered Descent Guidance:
	##   "coast"    -> Real Verlet circular coast until PDI Ignition Window (~105 deg upstream)
	##   "pdi_burn" -> Master Ignition! Retrograde Verlet burn until predicted impact locks target LZ
	##   "glide"    -> Real curved Verlet ballistic descent around the planet with fine impact-angle trim
	##   "terminal" -> Final braking flare directly overhead (<18 deg from target LZ) to smooth touchdown!
	var b: Dictionary = bodies[body_idx]
	var b_pos: Vector2 = UniverseGenerator.get_body_position(bodies, body_idx, sim_time)
	var b_vel: Vector2 = UniverseGenerator.get_body_velocity(bodies, body_idx, sim_time)
	var b_acc: Vector2 = OrbitalAutopilot.get_body_frame_accel(bodies, body_idx, sim_time)
	var b_rad: float = float(b.get("radius", 120.0))
	var b_mass: float = maxf(float(b.get("mass", 10000.0)), 1000.0)

	var rel_p: Vector2 = ship_p.position - b_pos
	var r: float = maxf(rel_p.length(), 1.0)
	var r_dir: Vector2 = rel_p / r
	var t_dir: Vector2 = Vector2(-r_dir.y, r_dir.x) * orbit_dir
	var rel_v: Vector2 = ship_p.velocity - b_vel
	var ship_lon: float = wrapf(r_dir.angle(), 0.0, TAU)
	var target_lon: float = float(target_lz.get("angle", 0.0))
	var cur_alt: float = maxf(0.0, r - b_rad)

	# Tidal compensation cancels star gravity differential so the planet-frame Verlet orbit stays pure!
	var g_body: Vector2 = -r_dir * ((UniverseGenerator.G_CONST * b_mass) / (r * r))
	var a_tidal: Vector2 = (total_grav - g_body) - b_acc

	# Forward angular distance along our orbit direction from ship to target LZ [0, TAU)
	var forward_ang: float = wrapf((target_lon - ship_lon) * orbit_dir, 0.0, TAU)
	var pdi_lead_rad: float = deg_to_rad(108.0) # Ideal Apollo retrograde braking arc (~108 deg upstream)
	var ang_to_pdi: float = wrapf(forward_ang - pdi_lead_rad, 0.0, TAU)
	var ang_vel: float = maxf(absf(rel_v.dot(t_dir)) / r, 0.08)
	var eta_to_pdi: float = ang_to_pdi / ang_vel

	var next_phase: String = agc_phase
	var desired_angle: float = (-rel_v).angle() if rel_v.length_squared() > 4.0 else t_dir.angle()
	var cmd_accel: Vector2 = -a_tidal
	var main_burn: bool = false
	var rcs_active: bool = false
	var throttle: float = 0.0
	var just_ignited: bool = false

	var ang_err_to_lz: float = absf(wrapf(ship_lon - target_lon, -PI, PI))
	var b_scale: float = get_body_burn_scale(b)
	var atmo_h: float = get_atmo_height(b)
	# Normalize AGC descent authority across all 4 landable hulls (Explorer 285, Miner 215, Hauler 150, Interceptor 345)
	# so heavy Atlas Haulers never run short of braking margin and nimble Interceptors never oscillate on moons!
	var hull_norm_accel: float = clampf(max_accel, 215.0, 295.0)
	var eff_accel: float = hull_norm_accel * b_scale
	var slew_lead: float = clampf(0.45 * (3.7 / maxf(turn_spd, 1.2)), 0.42, 0.92)

	if agc_phase == "coast":
		# Keep orbit circular & clean while coasting toward the PDI ignition mark
		var orb_r: float = get_target_orbit_radius(b)
		var ol: Dictionary = OrbitalAutopilot.compute_orbit_lock_vectors(bodies, ship_p, body_idx, orb_r, orbit_dir, sim_time, total_grav, eff_accel * 0.48)
		cmd_accel = ol["cmd_accel"]
		rcs_active = float(ol["raw_mag"]) > 6.0 * b_scale
		# Pre-slew retrograde earlier for heavier/slower-turning hulls like Atlas Hauler!
		if ang_to_pdi < slew_lead:
			desired_angle = (-rel_v).angle() if rel_v.length_squared() > 4.0 else (-t_dir).angle()
		else:
			desired_angle = float(ol["prograde_angle"])
		if ang_to_pdi < 0.16 or ang_to_pdi > TAU - 0.12:
			next_phase = "pdi_burn"
			just_ignited = true
	elif agc_phase == "pdi_burn":
		# MASTER IGNITION: BURN_BABY_BURN! Scale-proportional retrograde Verlet burn until impact locks target LZ!
		var will_hit: bool = bool(pred.get("will_impact", false))
		var imp_lon: float = float(pred.get("impact_angle", ship_lon))
		var overshooting_ang: float = wrapf((imp_lon - target_lon) * orbit_dir, -PI, PI)

		if ang_err_to_lz < 0.28 and cur_alt < atmo_h + 14.0:
			next_phase = "terminal"
		elif will_hit and absf(overshooting_ang) < 0.08:
			# Impact point locked cleanly on target LZ — cut engine & coast along curved Verlet arc!
			next_phase = "glide"
		else:
			var retro_dir: Vector2 = (-rel_v).normalized() if rel_v.length_squared() > 9.0 else (-t_dir)
			desired_angle = retro_dir.angle()
			var burn_scale: float = 0.24 if (not will_hit or overshooting_ang > 0.25) else clampf(absf(overshooting_ang) * 0.45, 0.06, 0.14)
			if will_hit and overshooting_ang < -0.09:
				retro_dir = -retro_dir
				desired_angle = retro_dir.angle()
				burn_scale = clampf(absf(overshooting_ang) * 0.40, 0.06, 0.12)
			cmd_accel = retro_dir * (eff_accel * burn_scale) - a_tidal
			main_burn = true
			throttle = burn_scale * b_scale
	elif agc_phase == "glide":
		# Ride the curved Velocity Verlet descent trajectory silently over the horizon!
		# Wide deadband (0.09 rad) + gentle scale-matched micro-RCS prevents twitchy afterburn on small worlds!
		var will_hit_g: bool = bool(pred.get("will_impact", false))
		var imp_lon_g: float = float(pred.get("impact_angle", ship_lon))
		var over_g: float = wrapf((imp_lon_g - target_lon) * orbit_dir, -PI, PI)
		var retro_g: Vector2 = (-rel_v).normalized() if rel_v.length_squared() > 9.0 else (-t_dir)
		desired_angle = retro_g.angle()

		if ang_err_to_lz < 0.28 and cur_alt < atmo_h + 14.0:
			next_phase = "terminal"
		elif not will_hit_g or over_g > 0.09:
			var trim_s: float = clampf(absf(over_g) * 0.32, 0.04, 0.14)
			cmd_accel = retro_g * (eff_accel * trim_s) - a_tidal
			rcs_active = true
			main_burn = false
			throttle = trim_s * b_scale
		elif over_g < -0.09:
			var lift_dir: Vector2 = (t_dir * 0.72 + r_dir * 0.69).normalized()
			var trim_u: float = clampf(absf(over_g) * 0.36, 0.05, 0.18)
			cmd_accel = lift_dir * (eff_accel * trim_u) - a_tidal
			desired_angle = lift_dir.angle()
			rcs_active = true
			main_burn = false
			throttle = trim_u * b_scale
	elif agc_phase == "terminal":
		# Final Powered Braking Flare directly overhead (<16 deg) onto target LZ surface pin!
		# Gravity-aware thrust floor ensures even heavy Atlas Haulers brake smoothly on dense Super-Earths!
		var target_pos: Vector2 = b_pos + Vector2.RIGHT.rotated(target_lon) * (b_rad + TOUCHDOWN_MARGIN_PX * 0.5)
		var to_lz: Vector2 = target_pos - ship_p.position
		var dist_lz: float = maxf(to_lz.length(), 1.0)
		var dir_lz: Vector2 = to_lz / dist_lz
		var max_t_spd: float = clampf(38.0 * b_scale, 16.0, 38.0)
		var want_spd: float = clampf(dist_lz * 0.58, 12.0, max_t_spd)
		var v_des: Vector2 = dir_lz * want_spd
		var v_err: Vector2 = v_des - rel_v
		var term_cap: float = maxf(eff_accel * 0.72, g_body.length() * 1.65 + 34.0 * b_scale)
		var steer_acc: Vector2 = (v_err * 2.1 - g_body * 0.85).limit_length(term_cap)
		cmd_accel = steer_acc - a_tidal
		desired_angle = (-rel_v).angle() if rel_v.length_squared() > 9.0 else r_dir.angle()
		var mag := steer_acc.length()
		main_burn = mag > 16.0 * b_scale
		rcs_active = not main_burn and mag > 4.0 * b_scale
		throttle = clampf(mag / maxf(hull_norm_accel, 1.0), 0.10, 0.72)

	var max_turn: float = turn_spd * 2.8 * dt
	var diff: float = wrapf(desired_angle - ship_angle, -PI, PI)
	var next_angle: float = ship_angle + clampf(diff, -max_turn, max_turn)

	return {
		"phase": next_phase,
		"accel": cmd_accel,
		"ship_angle": next_angle,
		"main_burn": main_burn,
		"rcs_active": rcs_active,
		"throttle": throttle,
		"eta_to_pdi": eta_to_pdi,
		"pdi_angle": wrapf(target_lon - pdi_lead_rad * orbit_dir, 0.0, TAU),
		"just_ignited": just_ignited,
	}


static func compute_manual_pdi_cue(
	b_pos: Vector2,
	b_vel: Vector2,
	ship_pos: Vector2,
	ship_vel: Vector2,
	ship_angle: float,
	target_lz: Dictionary,
	orbit_dir: float
) -> Dictionary:
	## Computes live manual Apollo PDI guidance cues (exact prograde/retrograde vectors,
	## alignment check, and PDI Burn Window ETA ~108 deg upstream of the selected LZ).
	var rel_p: Vector2 = ship_pos - b_pos
	var r: float = maxf(rel_p.length(), 1.0)
	var r_dir: Vector2 = rel_p / r
	var t_dir: Vector2 = Vector2(-r_dir.y, r_dir.x) * (1.0 if orbit_dir >= 0.0 else -1.0)
	var rel_v: Vector2 = ship_vel - b_vel
	var pro_angle: float = rel_v.angle() if rel_v.length_squared() > 4.0 else t_dir.angle()
	var retro_angle: float = wrapf(pro_angle + PI, -PI, PI)
	var retro_aligned: bool = absf(wrapf(ship_angle - retro_angle, -PI, PI)) <= 0.24

	var ship_lon: float = wrapf(r_dir.angle(), 0.0, TAU)
	var target_lon: float = float(target_lz.get("angle", 0.0))
	var pdi_lead_rad: float = deg_to_rad(108.0)
	var pdi_angle: float = wrapf(target_lon - pdi_lead_rad * (1.0 if orbit_dir >= 0.0 else -1.0), 0.0, TAU)
	var forward_ang: float = wrapf((target_lon - ship_lon) * (1.0 if orbit_dir >= 0.0 else -1.0), 0.0, TAU)
	var ang_to_pdi: float = wrapf(forward_ang - pdi_lead_rad, 0.0, TAU)
	var ang_vel: float = maxf(absf(rel_v.dot(t_dir)) / r, 0.08)
	var eta_sec: float = ang_to_pdi / ang_vel
	var in_window: bool = (ang_to_pdi < 0.22 or ang_to_pdi > TAU - 0.14)
	return {
		"pdi_angle": pdi_angle,
		"eta_sec": 0.0 if in_window else eta_sec,
		"in_window": in_window,
		"pro_angle": pro_angle,
		"retro_angle": retro_angle,
		"retro_aligned": retro_aligned,
	}


static func draw_descent_overlay(
	ss: Node2D,
	font: Font,
	label_scale: float,
	line_w: float,
	body: Dictionary,
	b_pos: Vector2,
	lz_markers: Array,
	target_lz_id: String,
	pred: Dictionary,
	agc_phase: String,
	pdi_angle: float,
	orbit_r: float,
	ship_pos: Vector2 = Vector2.ZERO,
	rel_vel: Vector2 = Vector2.ZERO,
	ship_angle: float = 0.0,
	orbit_dir: float = 1.0
) -> void:
	var b_rad: float = float(body.get("radius", 120.0))
	var atmo_r: float = b_rad + get_atmo_height(body)
	var is_hot: bool = bool(pred.get("entry_hot", false))
	var t_now: float = float(Time.get_ticks_msec()) * 0.005

	# 1. Atmospheric Entry Ring around the planet
	var atmo_col: Color = Color(1.0, 0.45, 0.16, 0.55 + 0.20 * sin(t_now * 2.2)) if is_hot else Color(0.32, 0.86, 1.0, 0.28)
	ss.draw_arc(b_pos, atmo_r, 0.0, TAU, 72, atmo_col, line_w * (1.5 if is_hot else 1.0), false)

	# 2. Target Circular Reference Orbit + PDI Ignition Mark (shown for BOTH AGC & Manual pilots!)
	var tgt_marker: Dictionary = find_marker_by_id(lz_markers, target_lz_id)
	var manual_cue: Dictionary = compute_manual_pdi_cue(b_pos, Vector2.ZERO, ship_pos, rel_vel, ship_angle, tgt_marker, orbit_dir) if (ship_pos.length_squared() > 0.01 or rel_vel.length_squared() > 0.01) else {}
	if orbit_r > b_rad + 20.0:
		ss.draw_arc(b_pos, orbit_r, 0.0, TAU, 72, Color(0.36, 0.72, 1.0, 0.16), line_w * 0.7, false)
		var show_pdi_ang: float = pdi_angle if (agc_phase == "coast" or agc_phase == "pdi_burn") else float(manual_cue.get("pdi_angle", pdi_angle))
		if agc_phase == "coast" or agc_phase == "pdi_burn":
			var pdi_pt: Vector2 = b_pos + Vector2.RIGHT.rotated(show_pdi_ang) * orbit_r
			var pulse_c: Color = Color(1.0, 0.62, 0.18, 0.92) if agc_phase == "pdi_burn" else Color(1.0, 0.84, 0.28, 0.82)
			ss.draw_arc(pdi_pt, 10.0 + 2.5 * sin(t_now * 2.0), 0.0, TAU, 18, pulse_c, 2.0, false)
			if font != null:
				TerminalUI.draw_scaled_text(ss, font, pdi_pt + Vector2(14.0, 4.0), "PDI IGNITION", 10, clampf(label_scale, 0.85, 1.8), pulse_c)
		elif agc_phase == "" and not bool(pred.get("will_impact", false)) and not tgt_marker.is_empty():
			var in_win: bool = bool(manual_cue.get("in_window", false))
			var pdi_pt_m: Vector2 = b_pos + Vector2.RIGHT.rotated(show_pdi_ang) * orbit_r
			var m_col: Color = Color(0.28, 1.0, 0.62, 0.96) if in_win else Color(1.0, 0.82, 0.30, 0.76)
			ss.draw_arc(pdi_pt_m, (11.5 if in_win else 8.5) + 2.2 * sin(t_now * 2.8), 0.0, TAU, 18, m_col, 2.2 if in_win else 1.6, false)
			if font != null:
				var m_lbl: String = "🔥 BURN RETRO NOW!" if in_win else "PDI WINDOW (T-%.0fs)" % float(manual_cue.get("eta_sec", 0.0))
				TerminalUI.draw_scaled_text(ss, font, pdi_pt_m + Vector2(14.0, 4.0), m_lbl, 10, clampf(label_scale, 0.85, 1.8), m_col)

	# 2b. Ship-Ring Prograde / Retrograde Attitude Chevrons (crystal-clear manual Apollo orientation!)
	if rel_vel.length_squared() > 9.0:
		var ring_r: float = 30.0
		var pro_a: float = float(manual_cue.get("pro_angle", rel_vel.angle()))
		var retro_a: float = float(manual_cue.get("retro_angle", wrapf(pro_a + PI, -PI, PI)))
		var aligned: bool = bool(manual_cue.get("retro_aligned", false))
		ss.draw_arc(ship_pos, ring_r, 0.0, TAU, 36, Color(0.42, 0.82, 1.0, 0.24), 1.2, false)
		# Prograde cyan chevron
		var p_dir: Vector2 = Vector2.RIGHT.rotated(pro_a)
		var p_perp: Vector2 = Vector2(-p_dir.y, p_dir.x)
		var p_tip: Vector2 = ship_pos + p_dir * (ring_r + 7.0)
		var p_base: Vector2 = ship_pos + p_dir * (ring_r - 2.0)
		ss.draw_polyline(PackedVector2Array([p_base + p_perp * 5.0, p_tip, p_base - p_perp * 5.0]), Color(0.36, 0.90, 1.0, 0.78), 1.8, true)
		# Retrograde amber/green lock chevron (lights bright green when ship nose aligns!)
		var r_dir: Vector2 = Vector2.RIGHT.rotated(retro_a)
		var r_perp: Vector2 = Vector2(-r_dir.y, r_dir.x)
		var r_col: Color = Color(0.28, 1.0, 0.62, 0.96) if aligned else Color(1.0, 0.76, 0.24, 0.92)
		var r_tip: Vector2 = ship_pos + r_dir * (ring_r + 9.0)
		var r_base: Vector2 = ship_pos + r_dir * (ring_r - 3.0)
		ss.draw_colored_polygon(PackedVector2Array([r_tip, r_base + r_perp * 6.0, r_base - r_perp * 6.0]), r_col)
		if font != null:
			var r_lbl: String = "✓ RETRO" if aligned else "RETRO"
			TerminalUI.draw_scaled_text(ss, font, ship_pos + r_dir * (ring_r + 16.0) + Vector2(-18.0, 4.0), r_lbl, 9, clampf(label_scale, 0.82, 1.45), r_col)

	# 3. Real-Time Planet-Frame Velocity Verlet Trajectory Arc
	var pts: PackedVector2Array = pred.get("points", PackedVector2Array())
	var locked_lz: Dictionary = pred.get("locked_lz", {})
	var will_hit: bool = bool(pred.get("will_impact", false))
	var arc_col: Color = Color(0.36, 0.90, 1.0, 0.78)
	if will_hit:
		if is_hot:
			arc_col = Color(1.0, 0.36, 0.22, 0.90)
		elif not locked_lz.is_empty():
			arc_col = Color(0.24, 1.0, 0.62, 0.92)
		else:
			arc_col = Color(1.0, 0.82, 0.28, 0.86)
	if pts.size() >= 2:
		for i in range(0, pts.size() - 1):
			var fade: float = 1.0 - (float(i) / float(pts.size())) * 0.72
			var seg_c: Color = Color(arc_col.r, arc_col.g, arc_col.b, arc_col.a * fade)
			ss.draw_line(pts[i], pts[i + 1], seg_c, 2.2 if will_hit else 1.8)

	# 4. Periapsis (PE) marker when orbiting cleanly without impact
	if not will_hit and float(pred.get("periapsis_alt", 999.0)) < 500.0:
		var pe_p: Vector2 = pred.get("pe_pos", b_pos)
		ss.draw_circle(pe_p, 4.2, Color(0.35, 0.96, 1.0, 0.92))
		if font != null:
			TerminalUI.draw_scaled_text(ss, font, pe_p + Vector2(8.0, 4.0), "PE %.0fm" % float(pred["periapsis_alt"]), 9, clampf(label_scale, 0.85, 1.6), Color(0.55, 0.94, 1.0))

	# 5. Planet-Rim Landing Zone Markers (clickable & lockable!)
	var sc: float = clampf(label_scale, 0.85, 1.75)
	for m in lz_markers:
		var mid: String = String(m["id"])
		var ang: float = float(m["angle"])
		var dir: Vector2 = Vector2.RIGHT.rotated(ang)
		var rim_pt: Vector2 = b_pos + dir * (b_rad + 4.0)
		var outer_pt: Vector2 = b_pos + dir * (b_rad + 22.0)
		var is_target: bool = (mid == target_lz_id)
		var is_locked: bool = (will_hit and String(locked_lz.get("id", "")) == mid)
		var mcol: Color = Color(0.24, 1.0, 0.62) if is_locked else (Color(1.0, 0.86, 0.30) if is_target else m.get("color", Color(0.45, 0.86, 1.0)))

		# Angular capture bracket along the rim for selected/locked target
		if is_target or is_locked:
			ss.draw_arc(b_pos, b_rad + 5.0, ang - LZ_CAPTURE_RAD, ang + LZ_CAPTURE_RAD, 16, Color(mcol.r, mcol.g, mcol.b, 0.82), 3.0, false)
		ss.draw_line(rim_pt, outer_pt, mcol, 2.4 if (is_target or is_locked) else 1.5)
		ss.draw_circle(rim_pt, 5.5 if (is_target or is_locked) else 3.8, mcol)
		if is_target or is_locked:
			ss.draw_arc(rim_pt, 9.5 + 2.0 * sin(t_now * 2.4), 0.0, TAU, 16, mcol, 1.8, false)
		if font != null:
			var lbl_pt: Vector2 = b_pos + dir * (b_rad + 32.0) + Vector2(-24.0 * sc, 4.0)
			var tag: String = String(m["code"])
			if is_locked:
				tag += " ✓LOCK"
			elif is_target:
				tag += " ★"
			TerminalUI.draw_scaled_text(ss, font, lbl_pt, tag, 10, sc, mcol)

	# 6. Live Verlet Impact Reticle on Planet Surface Rim
	if will_hit:
		var imp_p: Vector2 = pred.get("impact_world", b_pos)
		var r_col: Color = Color(1.0, 0.32, 0.20) if is_hot else (Color(0.24, 1.0, 0.64) if not locked_lz.is_empty() else Color(1.0, 0.84, 0.28))
		var pulse_r: float = 11.0 + 3.0 * sin(t_now * 3.0)
		ss.draw_arc(imp_p, pulse_r, 0.0, TAU, 20, r_col, 2.4, false)
		ss.draw_line(imp_p + Vector2(-16.0, 0.0), imp_p + Vector2(-6.0, 0.0), r_col, 2.0)
		ss.draw_line(imp_p + Vector2(6.0, 0.0), imp_p + Vector2(16.0, 0.0), r_col, 2.0)
		ss.draw_line(imp_p + Vector2(0.0, -16.0), imp_p + Vector2(0.0, -6.0), r_col, 2.0)
		ss.draw_line(imp_p + Vector2(0.0, 6.0), imp_p + Vector2(0.0, 16.0), r_col, 2.0)
		if font != null:
			var imp_lbl: String = "TOUCHDOWN: %s (%.1fs)" % [
				String(locked_lz.get("code", "WILD %d°" % int(pred.get("impact_lon_deg", 0)))),
				float(pred.get("impact_eta", 0.0)),
			]
			if is_hot:
				imp_lbl += " [HOT!]"
			TerminalUI.draw_scaled_text(ss, font, imp_p + Vector2(16.0, -10.0), imp_lbl, 10, sc, r_col)


static func compute_ascent_frame(
	body: Dictionary,
	b_pos: Vector2,
	b_vel: Vector2,
	origin_lon: float,
	u_t: float,
	orbit_dir: float = 1.0
) -> Dictionary:
	## Cohesive 2-Stage Apollo Gravity-Turn Ascent trajectory from exact surface rim origin_lon
	## up to Low Circular Verlet Orbit (b_rad + 92..148px).
	## u_t in [0.0, 1.0]:
	##   0.00 -> 0.38: Vertical liftoff off the rim pad, gently pitching into gravity turn
	##   0.38 -> 1.00: Curved orbital insertion burn aligning cleanly onto circular Verlet velocity!
	var u: float = clampf(u_t, 0.0, 1.0)
	var b_rad: float = float(body.get("radius", 120.0))
	var start_r: float = b_rad + 6.0
	var target_r: float = get_target_orbit_radius(body)
	var turn_arc: float = 0.88 * (1.0 if orbit_dir >= 0.0 else -1.0) # ~50 deg curved gravity-turn arc

	# Radial climb eases out smoothly as ship pitches horizontal; angular sweep accelerates into orbit!
	var r_ease: float = 1.0 - pow(1.0 - u, 2.35)
	var ang_ease: float = pow(u, 1.85)
	var cur_r: float = lerpf(start_r, target_r, r_ease)
	var cur_ang: float = origin_lon + turn_arc * ang_ease
	var r_dir: Vector2 = Vector2.RIGHT.rotated(cur_ang)
	var t_dir: Vector2 = Vector2(-r_dir.y, r_dir.x) * (1.0 if orbit_dir >= 0.0 else -1.0)
	var pos: Vector2 = b_pos + r_dir * cur_r

	# Exact analytic tangent of the gravity-turn curve for natural rocket pitch!
	var dr_du: float = (target_r - start_r) * 2.35 * pow(maxf(0.001, 1.0 - u), 1.35)
	var da_du: float = absf(turn_arc) * 1.85 * pow(maxf(0.001, u), 0.85)
	var tangent: Vector2 = r_dir * dr_du + t_dir * (cur_r * da_du)
	var pitch_angle: float = tangent.angle() if tangent.length_squared() > 0.01 else r_dir.angle()
	if u > 0.86:
		# Smooth final pitch alignment directly onto exact circular prograde vector
		pitch_angle = lerp_angle(pitch_angle, t_dir.angle(), clampf((u - 0.86) / 0.14, 0.0, 1.0))

	# Exact circular orbital velocity at target_r upon insertion (u == 1.0)!
	var v_circ: float = absf(compute_circular_velocity(body, target_r, orbit_dir))
	var vel_vec: Vector2 = b_vel + t_dir * v_circ
	if u < 0.99:
		var spd_now: float = lerpf(24.0, v_circ, clampf(u * 1.12, 0.0, 1.0))
		vel_vec = b_vel + Vector2.RIGHT.rotated(pitch_angle) * spd_now

	var ship_scale: float = lerpf(0.68, 1.0, clampf(u * 1.35, 0.0, 1.0))
	return {
		"pos": pos,
		"vel": vel_vec,
		"angle": pitch_angle,
		"alt": maxf(0.0, cur_r - b_rad),
		"target_r": target_r,
		"scale": ship_scale,
		"in_atmo": (cur_r - b_rad) < ATMO_HEIGHT_PX,
		"stage_label": "STAGE 1: LIFTOFF & MAX-Q" if u < 0.42 else "STAGE 2: ORBITAL INSERTION BURN",
	}


static func draw_ascent_overlay(
	ss: Node2D,
	font: Font,
	label_scale: float,
	line_w: float,
	body: Dictionary,
	b_pos: Vector2,
	b_vel: Vector2,
	origin_lon: float,
	origin_label: String,
	u_t: float,
	orbit_dir: float
) -> void:
	var b_rad: float = float(body.get("radius", 120.0))
	var atmo_r: float = b_rad + get_atmo_height(body)
	var target_r: float = get_target_orbit_radius(body)
	var sc: float = clampf(label_scale, 0.85, 1.75)

	# 1. Atmospheric rim + target insertion orbit circle
	ss.draw_arc(b_pos, atmo_r, 0.0, TAU, 64, Color(0.32, 0.88, 1.0, 0.28), line_w * 0.95, false)
	ss.draw_arc(b_pos, target_r, 0.0, TAU, 64, Color(0.30, 0.96, 0.68, 0.22), line_w * 0.85, false)

	# 2. Glowing Gravity-Turn Ascent Arc from origin pad -> orbital insertion point
	var arc_pts := PackedVector2Array()
	for i in range(25):
		var fi: float = float(i) / 24.0
		var fr := compute_ascent_frame(body, b_pos, b_vel, origin_lon, fi, orbit_dir)
		arc_pts.append(fr["pos"])
	for i in range(arc_pts.size() - 1):
		var fi: float = float(i) / 24.0
		var passed: bool = fi <= u_t
		var col: Color = Color(1.0, 0.72, 0.24, 0.86) if passed else Color(0.32, 0.96, 0.72, 0.42)
		ss.draw_line(arc_pts[i], arc_pts[i + 1], col, 2.4 if passed else 1.6)

	# 3. Origin Liftoff Pad Beacon right on the planet's rim
	var pad_dir: Vector2 = Vector2.RIGHT.rotated(origin_lon)
	var pad_pt: Vector2 = b_pos + pad_dir * (b_rad + 4.0)
	ss.draw_circle(pad_pt, 5.2, Color(1.0, 0.78, 0.28, 0.95))
	ss.draw_arc(pad_pt, 10.0, 0.0, TAU, 16, Color(1.0, 0.78, 0.28, 0.75), 1.8, false)
	if font != null:
		var lbl := "▲ LIFTOFF: %s" % (origin_label if origin_label != "" else "PAD")
		TerminalUI.draw_scaled_text(ss, font, b_pos + pad_dir * (b_rad + 26.0) + Vector2(-36.0 * sc, 4.0), lbl, 10, sc, Color(1.0, 0.84, 0.36))

	# 4. Orbital Insertion Target Diamond
	var end_pt: Vector2 = arc_pts[arc_pts.size() - 1]
	ss.draw_arc(end_pt, 8.5, 0.0, TAU, 16, Color(0.28, 1.0, 0.68, 0.85), 1.8, false)
	if font != null:
		TerminalUI.draw_scaled_text(ss, font, end_pt + Vector2(12.0, 4.0), "⊕ ORBIT INSERTION", 10, sc, Color(0.32, 1.0, 0.72))
