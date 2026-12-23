class_name OrbitalAutopilot
extends RefCounted

## Pure orbital physics & guidance solvers for SolarSystem:
## Verlet Auto-Path obstacle avoidance & braking curve, Orbit Lock circularization,
## Lagrange Station-Keeping vectors, and single-pass N-body Verlet ghost arc simulation.


static func get_body_frame_accel(bodies: Array, body_idx: int, sim_t: float) -> Vector2:
	var b: Dictionary = bodies[body_idx]
	if bool(b["is_star"]):
		return Vector2.ZERO
	var ang: float = float(b["orbit_phase"]) + float(b["angular_speed"]) * sim_t
	var omega: float = float(b["angular_speed"])
	var r: float = float(b["orbit_radius"])
	var local_acc: Vector2 = Vector2(-cos(ang), -sin(ang)) * (r * omega * omega)
	var parent_idx: int = int(b["parent_index"])
	if parent_idx > 0:
		return get_body_frame_accel(bodies, parent_idx, sim_t) + local_acc
	return local_acc


static func compute_orbit_lock_vectors(
	bodies: Array,
	p: VerletParticle,
	body_idx: int,
	target_r: float,
	dir: float,
	sim_t: float,
	total_grav: Vector2,
	max_accel: float
) -> Dictionary:
	var b: Dictionary = bodies[body_idx]
	var b_pos: Vector2 = UniverseGenerator.get_body_position(bodies, body_idx, sim_t)
	var b_vel: Vector2 = UniverseGenerator.get_body_velocity(bodies, body_idx, sim_t)
	var b_acc: Vector2 = get_body_frame_accel(bodies, body_idx, sim_t)

	var rel_p: Vector2 = p.position - b_pos
	var r: float = maxf(rel_p.length(), 1.0)
	var r_dir: Vector2 = rel_p / r
	var t_dir: Vector2 = Vector2(-r_dir.y, r_dir.x) * dir

	var v_circ: float = sqrt((UniverseGenerator.G_CONST * float(b["mass"])) / maxf(target_r, 10.0))
	var v_rad: float = clampf((target_r - r) * 1.45, -80.0, 80.0)
	var v_rel_des: Vector2 = t_dir * v_circ + r_dir * v_rad
	var v_rel: Vector2 = p.velocity - b_vel
	var v_err: Vector2 = v_rel_des - v_rel

	var g_body: Vector2 = -r_dir * ((UniverseGenerator.G_CONST * float(b["mass"])) / (r * r))
	var a_tidal: Vector2 = (total_grav - g_body) - b_acc
	var raw_cmd: Vector2 = v_err * 2.45 - a_tidal
	var clamped_cmd: Vector2 = raw_cmd.limit_length(max_accel)
	var settled: bool = absf(r - target_r) < 18.0 and (v_rel - t_dir * v_circ).length() < 12.0

	return {
		"cmd_accel": clamped_cmd,
		"raw_mag": raw_cmd.length(),
		"prograde_angle": t_dir.angle(),
		"settled": settled,
		"radius_err": absf(r - target_r),
	}


static func compute_lagrange_lock_vectors(
	p: VerletParticle,
	lp: Dictionary,
	sim_t: float,
	total_grav: Vector2,
	max_accel: float
) -> Dictionary:
	var l_pos: Vector2 = UniverseGenerator.get_lagrange_position(lp, sim_t)
	var l_vel: Vector2 = UniverseGenerator.get_lagrange_velocity(lp, sim_t)
	var l_acc: Vector2 = UniverseGenerator.get_lagrange_accel(lp, sim_t)

	var a_residual: Vector2 = total_grav - l_acc
	var pos_err: Vector2 = l_pos - p.position
	var vel_des: Vector2 = l_vel + pos_err.limit_length(130.0) * 0.95
	var vel_err: Vector2 = vel_des - p.velocity
	var raw_cmd: Vector2 = vel_err * 2.25 - a_residual
	var clamped_cmd: Vector2 = raw_cmd.limit_length(max_accel)
	var settled: bool = pos_err.length() < 18.0 and (p.velocity - l_vel).length() < 11.0
	return {
		"cmd_accel": clamped_cmd,
		"prograde_angle": l_vel.angle(),
		"settled": settled,
		"residual_mag": a_residual.length(),
	}


static func compute_autopilot_steer(
	bodies: Array,
	sim_time: float,
	ship_pos: Vector2,
	ship_vel: Vector2,
	ship_angle: float,
	goal_pos: Vector2,
	goal_vel: Vector2,
	ignore_body: int,
	max_cruise: float,
	grav: Vector2,
	thrust_accel: float,
	turn_spd: float,
	dt: float
) -> Dictionary:
	var dist: float = (goal_pos - ship_pos).length()
	var lead_t: float = clampf(dist / maxf(max_cruise, 140.0), 0.0, 2.8)
	var steer_target: Vector2 = goal_pos + goal_vel * lead_t * 0.35

	for i in range(bodies.size()):
		if i == ignore_body:
			continue
		var b: Dictionary = bodies[i]
		var b_pos: Vector2 = UniverseGenerator.get_body_position(bodies, i, sim_time)
		var safe_r: float = float(b["radius"]) * (2.6 if bool(b["is_star"]) else 1.85) + 28.0
		var seg: Vector2 = steer_target - ship_pos
		var seg_len: float = seg.length()
		if seg_len > 1.0:
			var t_proj: float = clampf((b_pos - ship_pos).dot(seg) / (seg_len * seg_len), 0.0, 1.0)
			var closest: Vector2 = ship_pos + seg * t_proj
			var away: Vector2 = closest - b_pos
			if away.length() < safe_r:
				var perp: Vector2 = Vector2(-seg.y, seg.x).normalized()
				if perp.dot(away) < 0.0:
					perp = -perp
				steer_target = b_pos + perp * (safe_r + 55.0)
				break

	var to_steer: Vector2 = steer_target - ship_pos
	var steer_dist: float = to_steer.length()
	var dir_to: Vector2 = to_steer.normalized() if steer_dist > 0.5 else Vector2.RIGHT

	var brake_accel: float = maxf(thrust_accel * 0.52, 35.0)
	var desired_spd: float = minf(max_cruise, sqrt(2.0 * brake_accel * steer_dist))
	var desired_vel: Vector2 = goal_vel + dir_to * desired_spd
	var vel_err: Vector2 = desired_vel - ship_vel
	var cmd_accel: Vector2 = vel_err * 2.1 - grav

	var closing_spd: float = maxf(30.0, (ship_vel - goal_vel).dot(dir_to))
	var eta: float = dist / maxf(closing_spd, desired_spd * 0.55)

	var cmd_mag: float = cmd_accel.length()
	if cmd_mag < 10.0:
		return {
			"firing": false,
			"throttle": 0.0,
			"ship_angle": ship_angle,
			"goal_pos": steer_target,
			"eta": eta,
		}

	var desired_angle: float = cmd_accel.angle()
	var max_turn: float = turn_spd * 2.2 * dt
	var diff: float = wrapf(desired_angle - ship_angle, -PI, PI)
	var next_angle: float = ship_angle + clampf(diff, -max_turn, max_turn)
	var aligned: bool = absf(wrapf(desired_angle - next_angle, -PI, PI)) < 0.48
	var throttle: float = clampf(cmd_mag / maxf(thrust_accel, 1.0), 0.18, 1.0)
	return {
		"firing": aligned,
		"throttle": throttle,
		"ship_angle": next_angle,
		"goal_pos": steer_target,
		"eta": eta,
	}


static func simulate_verlet_arc(bodies: Array, sim_p: VerletParticle, sim_time: float, steps: int, dt: float) -> Dictionary:
	var pts := PackedVector2Array()
	pts.append(sim_p.position)
	var collided: bool = false
	var hit_pos: Vector2 = Vector2.ZERO
	var t: float = sim_time
	var body_cnt: int = bodies.size()
	var g_const: float = UniverseGenerator.G_CONST

	for _i in range(steps):
		t += dt
		sim_p.update_position(dt)
		var g: Vector2 = Vector2.ZERO
		for b_i in range(body_cnt):
			var b: Dictionary = bodies[b_i]
			var b_pos: Vector2 = UniverseGenerator.get_body_position(bodies, b_i, t)
			var delta_v: Vector2 = b_pos - sim_p.position
			var dist_sq: float = delta_v.length_squared()
			var r_hit: float = float(b["radius"]) + 6.0
			if dist_sq < r_hit * r_hit:
				collided = true
				hit_pos = sim_p.position
				break
			var min_r: float = float(b["radius"]) * 0.9
			var soft_sq: float = maxf(dist_sq, min_r * min_r)
			var dist: float = sqrt(soft_sq)
			g += (delta_v / dist) * ((g_const * float(b["mass"])) / soft_sq)
		sim_p.update_velocity(g, dt)
		pts.append(sim_p.position)
		if collided:
			break

	return {"points": pts, "collision": collided, "collision_pos": hit_pos}
