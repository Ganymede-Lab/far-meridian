class_name UniverseGenerator
extends RefCounted
## Deterministic seeded generator for sectors, stars, Keplerian planets/moons,
## top-down planetary surfaces, and seismic-cycle caves.

const G_CONST := 22.0


static func hash_coords(base_seed: int, a: int, b: int = 0, c: int = 0) -> int:
	var h: int = base_seed
	h = int((h * 1103515245 + 12345) ^ (a * 73856093))
	h = int((h * 1103515245 + 12345) ^ (b * 19349663))
	h = int((h * 1103515245 + 12345) ^ (c * 83492791))
	return absi(h) & 0x7fffffff


static func has_star(universe_seed: int, gx: int, gy: int) -> bool:
	if gx == 0 and gy == 0:
		return true
	var rng := RandomNumberGenerator.new()
	rng.seed = hash_coords(universe_seed, gx, gy, 101)
	return rng.randf() < 0.44


static func _is_vowel(ch: String) -> bool:
	return ch in ["a", "e", "i", "o", "u", "y", "A", "E", "I", "O", "U", "Y"]


static func _append_syllable(base: String, syl: String) -> String:
	if base == "" or syl == "":
		return base + syl
	var last_c := base.substr(base.length() - 1, 1)
	var first_c := syl.substr(0, 1)
	# Prevent triple-vowel mush ("aoa", "aae") or harsh consonant pileups ("drn", "phl")
	if _is_vowel(last_c) and _is_vowel(first_c):
		if base.length() >= 2 and _is_vowel(base.substr(base.length() - 2, 1)):
			return base + "r" + syl
		if last_c.to_lower() == first_c.to_lower():
			return base + syl.substr(1)
	elif not _is_vowel(last_c) and not _is_vowel(first_c) and last_c != "'" and first_c != "'":
		return base + "a" + syl
	return base + syl


## Generates a No Man's Sky-style alien syllable name using an isolated RNG (never touches world gen RNG).
static func generate_nms_name(rng: RandomNumberGenerator, kind: String = "planet") -> String:
	var ncfg := GameCatalog.NAMES
	var onsets: Array = ncfg.get("onsets", ["Va", "Ke", "Zy", "Or"])
	var mids: Array = ncfg.get("mids", ["la", "ri", "no", "ve"])
	var codas: Array = ncfg.get("codas", ["on", "is", "ax", "us"])

	var word := String(onsets[rng.randi() % onsets.size()])
	var mid_count := 1 if rng.randf() < 0.58 else (2 if rng.randf() < 0.28 else 0)
	if kind == "moon" and mid_count > 1:
		mid_count = 1
	for _m in range(mid_count):
		word = _append_syllable(word, String(mids[rng.randi() % mids.size()]))
	word = _append_syllable(word, String(codas[rng.randi() % codas.size()]))

	# Capitalize first letter cleanly
	if word.length() > 1:
		word = word.substr(0, 1).to_upper() + word.substr(1)

	if kind == "system":
		var roll := rng.randf()
		if roll < 0.36:
			var stags: Array = ncfg.get("system_tags", ["Prime", "IX"])
			var tag := String(stags[rng.randi() % stags.size()])
			return "%s-%s" % [word, tag] if (tag.length() <= 3 and rng.randf() < 0.55) else "%s %s" % [word, tag]
		elif roll < 0.56:
			var w2 := _append_syllable(String(onsets[rng.randi() % onsets.size()]), String(codas[rng.randi() % codas.size()]))
			return "%s %s" % [word, w2]
		return word
	elif kind == "moon":
		if rng.randf() < 0.45:
			var msuf: Array = ncfg.get("moon_suffixes", ["Minor", "II"])
			var mtag := String(msuf[rng.randi() % msuf.size()])
			return "%s-%s" % [word, mtag] if mtag.length() <= 3 else "%s %s" % [word, mtag]
		return word
	else:
		var proll := rng.randf()
		if proll < 0.42:
			var psuf: Array = ncfg.get("planet_suffixes", ["Prime", "IV", "7"])
			var ptag := String(psuf[rng.randi() % psuf.size()])
			return "%s-%s" % [word, ptag] if (ptag.length() <= 3 and rng.randf() < 0.65) else "%s %s" % [word, ptag]
		elif proll < 0.58:
			var p2 := _append_syllable(String(onsets[rng.randi() % onsets.size()]), String(codas[rng.randi() % codas.size()]))
			return "%s %s" % [word, p2]
		return word


static func get_star_summary(universe_seed: int, gx: int, gy: int) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash_coords(universe_seed, gx, gy, 202)
	var star_types: Array = GameCatalog.STARS.get("star_types", [])
	var prefixes: Array = GameCatalog.STARS.get("prefixes", ["Origin"])
	var suffixes: Array = GameCatalog.STARS.get("suffixes", ["Prime"])
	var star_def: Dictionary = star_types[rng.randi() % star_types.size()]
	if gx == 0 and gy == 0:
		star_def = star_types[0]
	# Keep legacy RNG draws intact so map_offset & planet_count NEVER shift!
	var _legacy_prefix: String = String(prefixes[rng.randi() % prefixes.size()])
	var _legacy_suffix: String = String(suffixes[rng.randi() % suffixes.size()])
	var offset := Vector2(rng.randf_range(-0.32, 0.32), rng.randf_range(-0.32, 0.32))
	if gx == 0 and gy == 0:
		offset = Vector2.ZERO
	var planet_count := 5 if (gx == 0 and gy == 0) else rng.randi_range(3, 6)

	# Isolated NMS-style system name RNG (zero impact on existing seeds/orbits!)
	var name_rng := RandomNumberGenerator.new()
	name_rng.seed = hash_coords(universe_seed, gx, gy, 6061)
	var sys_name := generate_nms_name(name_rng, "system")

	return {
		"gx": gx,
		"gy": gy,
		"name": sys_name,
		"star_class": star_def["class"],
		"star_label": star_def["label"],
		"star_color": star_def["color"],
		"star_glow": star_def["glow"],
		"star_mass": star_def["mass"],
		"star_radius": star_def["radius"],
		"map_offset": offset,
		"planet_count": planet_count,
	}


static func generate_system(universe_seed: int, gx: int, gy: int) -> Dictionary:
	var summary := get_star_summary(universe_seed, gx, gy)
	var rng := RandomNumberGenerator.new()
	rng.seed = hash_coords(universe_seed, gx, gy, 303)

	var star_mass: float = float(summary["star_mass"]) * 2.35
	var star_radius: float = float(summary["star_radius"]) * 1.65
	var bodies: Array[Dictionary] = []

	# Index 0 is always the central star
	bodies.append({
		"index": 0,
		"is_star": true,
		"parent_index": -1,
		"name": summary["name"] + " A",
		"biome": "star",
		"biome_label": summary["star_label"],
		"landable": false,
		"scoopable": true,
		"radius": star_radius,
		"mass": star_mass,
		"mass_lock_radius": star_radius * 2.15,
		"scoop_radius": star_radius * 1.95,
		"corona_inner_radius": star_radius * 1.42,
		"orbit_radius": 0.0,
		"orbit_phase": 0.0,
		"angular_speed": 0.0,
		"primary_color": summary["star_color"],
		"secondary_color": summary["star_glow"],
		"accent_color": Color(1.0, 0.98, 0.90),
		"has_rings": false,
		"gravity_g": 28.0,
	})

	var landable_biomes := ["rocky", "volcanic", "lush", "ice", "crystal"]
	var planet_count: int = summary["planet_count"]
	var current_orbit := star_radius * 4.4 + rng.randf_range(260.0, 440.0) * 2.5
	var roman := ["I", "II", "III", "IV", "V", "VI", "VII"]

	for i in range(planet_count):
		var orbit_r := current_orbit
		current_orbit += rng.randf_range(1050.0, 1550.0) * 2.65

		var biome_key: String
		if i == 0:
			biome_key = "volcanic" if rng.randf() < 0.6 else "rocky"
		elif i == 1 and gx == 0 and gy == 0:
			biome_key = "lush"
		elif i == planet_count - 2 and rng.randf() < 0.7:
			biome_key = "gas_giant"
		elif i == planet_count - 1:
			biome_key = "ice" if rng.randf() < 0.65 else "crystal"
		else:
			biome_key = landable_biomes[rng.randi() % landable_biomes.size()]

		var bdef: Dictionary = GameCatalog.BIOMES[biome_key]
		var is_gas := biome_key == "gas_giant"
		var base_p_radius := rng.randf_range(100.0, 132.0) if is_gas else rng.randf_range(50.0, 78.0)
		var base_p_mass := rng.randf_range(28000.0, 46000.0) if is_gas else rng.randf_range(6500.0, 14500.0)
		var p_radius := base_p_radius * (2.05 if is_gas else 2.15)
		var p_mass := base_p_mass * 2.35
		var omega := sqrt((G_CONST * star_mass) / pow(orbit_r, 3.0))
		var phase := rng.randf_range(0.0, TAU)
		var body_index := bodies.size()

		bodies.append({
			"index": body_index,
			"is_star": false,
			"parent_index": 0,
			"name": "%s %s" % [summary["name"], roman[i]],
			"biome": biome_key,
			"biome_label": bdef["label"],
			"landable": bdef["landable"],
			"scoopable": bdef["scoopable"],
			"radius": p_radius,
			"mass": p_mass,
			"mass_lock_radius": p_radius * 1.95,
			"scoop_radius": p_radius * 1.85 if is_gas else 0.0,
			"landing_radius": p_radius * 1.72 if bdef["landable"] else 0.0,
			"orbit_radius": orbit_r,
			"orbit_phase": phase,
			"angular_speed": omega,
			"primary_color": bdef["primary"],
			"secondary_color": bdef["secondary"],
			"accent_color": bdef["accent"],
			"has_rings": is_gas and rng.randf() < 0.75,
			"gravity_g": clampf(base_p_mass / (base_p_radius * base_p_radius) * 0.42, 0.35, 2.2),
		})

		# Give some larger planets a spacious orbiting moon (exact same unscaled threshold = zero seed drift!)
		if (is_gas or base_p_radius > 62.0) and rng.randf() < 0.58:
			var moon_r := rng.randf_range(18.0, 26.0) * 2.45
			var moon_orbit := p_radius * 2.95 + rng.randf_range(95.0, 165.0) * 2.1
			var moon_omega := sqrt((G_CONST * p_mass) / pow(moon_orbit, 3.0))
			var moon_biome := "ice" if biome_key == "gas_giant" else "rocky"
			var mdef: Dictionary = GameCatalog.BIOMES[moon_biome]
			bodies.append({
				"index": bodies.size(),
				"is_star": false,
				"parent_index": body_index,
				"name": "%s %sa" % [summary["name"], roman[i]],
				"biome": moon_biome,
				"biome_label": mdef["label"] + " Moon",
				"landable": true,
				"scoopable": false,
				"radius": moon_r,
				"mass": rng.randf_range(1600.0, 2900.0) * 2.35,
				"mass_lock_radius": moon_r * 2.15,
				"scoop_radius": 0.0,
				"landing_radius": moon_r * 2.25,
				"orbit_radius": moon_orbit,
				"orbit_phase": rng.randf_range(0.0, TAU),
				"angular_speed": moon_omega,
				"primary_color": mdef["primary"],
				"secondary_color": mdef["secondary"],
				"accent_color": mdef["accent"],
				"has_rings": false,
				"gravity_g": 0.35,
			})

	# Generate a wide deterministic orbiting Asteroid Belt with Class I / II / III density tiers!
	var belt_inner := star_radius * 5.8
	var belt_outer := maxf(belt_inner + 3600.0, current_orbit * 0.78)
	var asteroids: Array[Dictionary] = []
	var ast_count := rng.randi_range(36, 48)
	for a_i in range(ast_count):
		var a_orbit := rng.randf_range(belt_inner, belt_outer)
		var a_omega := sqrt((G_CONST * star_mass) / pow(a_orbit, 3.0))
		var a_phase := rng.randf_range(0.0, TAU)
		var roll := rng.randf()
		var density_tier := 1 if roll < 0.50 else (2 if roll < 0.82 else 3)
		var ore_type := "iron" if density_tier == 1 else ("titanium" if density_tier == 2 else "crystal")
		var a_radius := rng.randf_range(11.0, 15.0) if density_tier == 1 else (rng.randf_range(16.0, 21.0) if density_tier == 2 else rng.randf_range(22.0, 28.0))
		var base_yield := rng.randi_range(3, 6) if density_tier == 1 else (rng.randi_range(6, 10) if density_tier == 2 else rng.randi_range(10, 16))
		var verts := PackedVector2Array()
		var sides := rng.randi_range(7, 10)
		for s in range(sides):
			var ang := (float(s) / float(sides)) * TAU
			var vr := a_radius * rng.randf_range(0.76, 1.18)
			verts.append(Vector2(cos(ang), sin(ang)) * vr)
		asteroids.append({
			"id": "%d_%d_ast_%d" % [gx, gy, a_i],
			"orbit_radius": a_orbit,
			"orbit_phase": a_phase,
			"angular_speed": a_omega,
			"radius": a_radius,
			"density_tier": density_tier,
			"ore_type": ore_type,
			"yield_amount": base_yield,
			"hp": 1.0,
			"mined": false,
			"spin": rng.randf_range(-0.7, 0.7),
			"verts": verts,
		})

	# Assign unique NMS-style names to every planet & moon using an isolated sub-seed (zero impact on orbits/surfaces!)
	for bi in range(1, bodies.size()):
		var bd: Dictionary = bodies[bi]
		var b_rng := RandomNumberGenerator.new()
		b_rng.seed = hash_coords(universe_seed, gx * 41 + gy, bi, 6062)
		var b_kind := "moon" if int(bd["parent_index"]) > 0 else "planet"
		bd["name"] = generate_nms_name(b_rng, b_kind)
		bd["procedural_name"] = bd["name"]
	bodies[0]["procedural_name"] = bodies[0]["name"]

	var lagrange_points := compute_system_lagrange_points(bodies)

	return {
		"summary": summary,
		"gx": gx,
		"gy": gy,
		"name": summary["name"],
		"bodies": bodies,
		"asteroids": asteroids,
		"lagrange_points": lagrange_points,
		"outer_radius": current_orbit + 900.0,
	}


## Solves exact Star-Planet collinear L1 radius (between star and planet) via Newton-Raphson:
## M1 / r^2 - M2 / (R - r)^2 - (M1 / R^3) * r = 0
static func solve_lagrange_l1_radius(star_mass: float, planet_mass: float, orbit_r: float, star_r: float, planet_r: float) -> float:
	var min_r := star_r + 24.0
	var max_r := orbit_r - planet_r - 24.0
	if max_r <= min_r:
		return orbit_r * 0.5
	var hill := orbit_r * pow(maxf(planet_mass / maxf(3.0 * star_mass, 1.0), 1e-6), 1.0 / 3.0)
	var r := clampf(orbit_r - hill, min_r, max_r)
	var inv_r3 := star_mass / (orbit_r * orbit_r * orbit_r)
	for _it in range(10):
		var dr := maxf(orbit_r - r, 1.0)
		var g := (star_mass / (r * r)) - (planet_mass / (dr * dr)) - inv_r3 * r
		var dg := (-2.0 * star_mass / (r * r * r)) - (2.0 * planet_mass / (dr * dr * dr)) - inv_r3
		if absf(dg) < 1e-12:
			break
		var next_r := clampf(r - g / dg, min_r, max_r)
		if absf(next_r - r) < 1e-4:
			r = next_r
			break
		r = next_r
	return r


## Solves exact Star-Planet collinear L2 radius (beyond planet on night side) via Newton-Raphson:
## M1 / r^2 + M2 / (r - R)^2 - (M1 / R^3) * r = 0
static func solve_lagrange_l2_radius(star_mass: float, planet_mass: float, orbit_r: float, planet_r: float) -> float:
	var min_r := orbit_r + planet_r + 24.0
	var max_r := orbit_r * 2.2
	var hill := orbit_r * pow(maxf(planet_mass / maxf(3.0 * star_mass, 1.0), 1e-6), 1.0 / 3.0)
	var r := clampf(orbit_r + hill, min_r, max_r)
	var inv_r3 := star_mass / (orbit_r * orbit_r * orbit_r)
	for _it in range(10):
		var dr := maxf(r - orbit_r, 1.0)
		var g := (star_mass / (r * r)) + (planet_mass / (dr * dr)) - inv_r3 * r
		var dg := (-2.0 * star_mass / (r * r * r)) - (2.0 * planet_mass / (dr * dr * dr)) - inv_r3
		if absf(dg) < 1e-12:
			break
		var next_r := clampf(r - g / dg, min_r, max_r)
		if absf(next_r - r) < 1e-4:
			r = next_r
			break
		r = next_r
	return r


## Computes exact physicalized L1, L2, L4, L5 Lagrange points for every planet orbiting the central Star.
## Purely derived from body masses & orbits (zero RNG calls -> 100% seed-invariant).
static func compute_system_lagrange_points(bodies: Array[Dictionary]) -> Array[Dictionary]:
	var pts: Array[Dictionary] = []
	if bodies.size() < 2:
		return pts
	var star: Dictionary = bodies[0]
	var star_m := float(star["mass"])
	var star_r := float(star["radius"])

	for i in range(1, bodies.size()):
		var b: Dictionary = bodies[i]
		if bool(b["is_star"]) or int(b["parent_index"]) != 0:
			continue
		var orb_r := float(b["orbit_radius"])
		var p_m := float(b["mass"])
		var p_r := float(b["radius"])
		var phase := float(b["orbit_phase"])
		var omega := float(b["angular_speed"])
		var bname := String(b["name"])

		var r_l1 := solve_lagrange_l1_radius(star_m, p_m, orb_r, star_r, p_r)
		var r_l2 := solve_lagrange_l2_radius(star_m, p_m, orb_r, p_r)
		b["l2_offset"] = maxf(0.0, r_l2 - orb_r)

		var defs := [
			{"code": "L1", "r": r_l1, "ang": 0.0, "role": "Corona-Planet Gateway"},
			{"code": "L2", "r": r_l2, "ang": 0.0, "role": "Flare Shadow Haven"},
			{"code": "L4", "r": orb_r, "ang": PI / 3.0, "role": "Leading Trojan Point"},
			{"code": "L5", "r": orb_r, "ang": -PI / 3.0, "role": "Trailing Trojan Point"},
		]
		for d in defs:
			var code := String(d["code"])
			pts.append({
				"id": "lp_%d_%s" % [i, code],
				"code": code,
				"body_index": i,
				"body_name": bname,
				"label": "%s %s" % [bname, code],
				"role": String(d["role"]),
				"radius": float(d["r"]),
				"angle_offset": float(d["ang"]),
				"orbit_phase": phase,
				"angular_speed": omega,
			})
	return pts


static func get_lagrange_position(lp: Dictionary, sim_time: float) -> Vector2:
	var ang: float = float(lp["orbit_phase"]) + float(lp["angular_speed"]) * sim_time + float(lp["angle_offset"])
	return Vector2(cos(ang), sin(ang)) * float(lp["radius"])


static func get_lagrange_velocity(lp: Dictionary, sim_time: float) -> Vector2:
	var ang: float = float(lp["orbit_phase"]) + float(lp["angular_speed"]) * sim_time + float(lp["angle_offset"])
	var spd: float = float(lp["radius"]) * float(lp["angular_speed"])
	return Vector2(-sin(ang), cos(ang)) * spd


static func get_lagrange_accel(lp: Dictionary, sim_time: float) -> Vector2:
	var pos := get_lagrange_position(lp, sim_time)
	var omega: float = float(lp["angular_speed"])
	return -pos * (omega * omega)


static func get_asteroid_position(ast: Dictionary, sim_time: float) -> Vector2:
	var angle: float = float(ast["orbit_phase"]) + float(ast["angular_speed"]) * sim_time
	return Vector2(cos(angle), sin(angle)) * float(ast["orbit_radius"])


static func get_asteroid_velocity(ast: Dictionary, sim_time: float) -> Vector2:
	var angle: float = float(ast["orbit_phase"]) + float(ast["angular_speed"]) * sim_time
	var spd: float = float(ast["orbit_radius"]) * float(ast["angular_speed"])
	return Vector2(-sin(angle), cos(angle)) * spd


static func get_body_position(bodies: Array[Dictionary], index: int, sim_time: float) -> Vector2:
	var body: Dictionary = bodies[index]
	if body["is_star"]:
		return Vector2.ZERO
	var angle: float = body["orbit_phase"] + body["angular_speed"] * sim_time
	var local_pos := Vector2(cos(angle), sin(angle)) * float(body["orbit_radius"])
	var parent_idx: int = body["parent_index"]
	if parent_idx > 0:
		return get_body_position(bodies, parent_idx, sim_time) + local_pos
	return local_pos


static func get_body_velocity(bodies: Array[Dictionary], index: int, sim_time: float) -> Vector2:
	var body: Dictionary = bodies[index]
	if body["is_star"]:
		return Vector2.ZERO
	var angle: float = body["orbit_phase"] + body["angular_speed"] * sim_time
	var speed: float = float(body["orbit_radius"]) * float(body["angular_speed"])
	var local_vel := Vector2(-sin(angle), cos(angle)) * speed
	var parent_idx: int = body["parent_index"]
	if parent_idx > 0:
		return get_body_velocity(bodies, parent_idx, sim_time) + local_vel
	return local_vel


static func compute_gravity_at(bodies: Array[Dictionary], pos: Vector2, sim_time: float) -> Vector2:
	var total_accel := Vector2.ZERO
	for i in range(bodies.size()):
		var b: Dictionary = bodies[i]
		var b_pos := get_body_position(bodies, i, sim_time)
		var delta := b_pos - pos
		var dist_sq := delta.length_squared()
		var soft_r: float = float(b["radius"]) * 0.85
		var safe_dist_sq := maxf(dist_sq, soft_r * soft_r)
		var dist := sqrt(safe_dist_sq)
		var accel_mag := (G_CONST * float(b["mass"])) / safe_dist_sq
		total_accel += (delta / dist) * accel_mag
	return total_accel


## Generates a deterministic top-down planetary surface map (24x18 tiles).
static func generate_surface(universe_seed: int, gx: int, gy: int, body_index: int) -> Dictionary:
	var width := 24
	var height := 18
	var rng := RandomNumberGenerator.new()
	rng.seed = hash_coords(universe_seed, gx * 31 + gy, body_index, 505)

	# Tile codes:
	# 0 = safe colony buildable ground, 1 = rocky ridge/impassable, 2 = landing pad,
	# 3 = cave entrance, 4 = open overworld gate, 5 = colony perimeter wall,
	# 6 = wild overworld ground, 7 = wild exterior drop-zone (M8 raiders)
	var tiles: Array = []
	for y in range(height):
		var row: Array[int] = []
		for x in range(width):
			var is_border := (x == 0 or y == 0 or x == width - 1 or y == height - 1)
			if is_border:
				row.append(5)
			else:
				row.append(1 if rng.randf() < 0.14 else 0)
		tiles.append(row)

	var pad_tile := Vector2i(11, 9)
	# Clear a generous 5x5 landing apron (preserving exact original coordinates for saved outposts!)
	for dy in range(-2, 3):
		for dx in range(-2, 3):
			tiles[pad_tile.y + dy][pad_tile.x + dx] = 0
	var pad_tiles: Array[Vector2i] = [
		Vector2i(11, 9),  # Pad A (Primary)
		Vector2i(13, 9),  # Pad B (Co-op)
		Vector2i(11, 11), # Pad C (Co-op)
		Vector2i(13, 11), # Pad D (Co-op)
	]
	for pt in pad_tiles:
		tiles[pt.y][pt.x] = 2

	var cave_tile := Vector2i(rng.randi_range(4, width - 5), rng.randi_range(3, height - 4))
	if cave_tile.distance_to(pad_tile) < 5.0:
		cave_tile = Vector2i(5, 4)
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			if cave_tile.y + dy > 0 and cave_tile.y + dy < height - 1 and cave_tile.x + dx > 0 and cave_tile.x + dx < width - 1:
				tiles[cave_tile.y + dy][cave_tile.x + dx] = 0
	tiles[cave_tile.y][cave_tile.x] = 3

	# Carve North & East Overworld Gates right through the fortified colony perimeter!
	var gate_tiles: Array[Vector2i] = [
		Vector2i(10, 0), Vector2i(11, 0), Vector2i(12, 0),
		Vector2i(width - 1, 8), Vector2i(width - 1, 9), Vector2i(width - 1, 10),
	]
	for gt in gate_tiles:
		tiles[gt.y][gt.x] = 4
		# Clear immediate inner threshold behind gates
		var inner := Vector2i(clampi(gt.x, 1, width - 2), clampi(gt.y, 1, height - 2))
		if tiles[inner.y][inner.x] == 1:
			tiles[inner.y][inner.x] = 0

	# Seamless Wild Overworld wrapping the Safe Colony Compound (isolated sub-seed -> 0 colony drift!)
	var min_x := -14
	var max_x := 37
	var min_y := -12
	var max_y := 29
	var ow_rng := RandomNumberGenerator.new()
	ow_rng.seed = hash_coords(universe_seed, gx * 43 + gy, body_index, 509)

	var world_tiles: Dictionary = {} # Vector2i -> int
	for y in range(min_y, max_y + 1):
		for x in range(min_x, max_x + 1):
			var c := Vector2i(x, y)
			if x >= 0 and x < width and y >= 0 and y < height:
				world_tiles[c] = int(tiles[y][x])
			elif x == min_x or x == max_x or y == min_y or y == max_y:
				world_tiles[c] = 1
			else:
				# Organic clustered overworld rock formations (clear wide paths outside gates)
				var near_north_gate := (absi(x - 11) <= 3 and y >= -4 and y < 0)
				var near_east_gate := (absi(y - 9) <= 3 and x >= width and x <= width + 4)
				if near_north_gate or near_east_gate:
					world_tiles[c] = 6
				else:
					# Sculpt organic multi-tile canyon mesas & sweeping rocky ridges (never noisy 1x1 cube spam!)
					var ridge_a := sin(float(x) * 0.24 + float(body_index) * 1.3) * cos(float(y) * 0.23 - float(gx) * 0.7)
					var ridge_b := cos(float(x + y) * 0.17 + float(gy) * 0.9) * 0.35
					var is_mesa := (ridge_a + ridge_b) > 0.56
					var is_boulder := (not is_mesa) and (ow_rng.randf() < 0.028)
					world_tiles[c] = 1 if (is_mesa or is_boulder) else 6

	# Wild Exterior Drop-Zone (reserved outside the fortified colony perimeter for M8 raiders!)
	var drop_zone_tile := Vector2i(31, -5)
	for dy in range(-2, 3):
		for dx in range(-2, 3):
			var dc := drop_zone_tile + Vector2i(dx, dy)
			if world_tiles.has(dc) and dc.x > min_x and dc.x < max_x and dc.y > min_y and dc.y < max_y:
				world_tiles[dc] = 6
	world_tiles[drop_zone_tile] = 7

	# Wild Overworld Mineral Outcrops (reward stepping outside the Overworld Gate!)
	var surface_nodes: Array[Dictionary] = []
	for _ni in range(20):
		for _try in range(18):
			var sx := ow_rng.randi_range(min_x + 2, max_x - 2)
			var sy := ow_rng.randi_range(min_y + 2, max_y - 2)
			if sx >= -1 and sx <= width and sy >= -1 and sy <= height:
				continue
			var sc := Vector2i(sx, sy)
			if int(world_tiles.get(sc, 1)) != 6 or sc.distance_to(drop_zone_tile) < 3.0:
				continue
			var dup := false
			for ex in surface_nodes:
				if Vector2i(ex["tile"]).distance_to(sc) < 3.2:
					dup = true
					break
			if dup:
				continue
			var roll := ow_rng.randf()
			var otype := "iron" if roll < 0.45 else ("titanium" if roll < 0.80 else "crystal")
			surface_nodes.append({
				"id": "ow_%d_%d" % [sx, sy],
				"tile": sc,
				"ore_type": otype,
				"hp": 1.0,
				"yield_amount": ow_rng.randi_range(3, 6),
				"mined": false,
			})
			break

	# Scannable Overworld Ancient Monolith Relic out in the far wilds!
	var relic_tile := Vector2i(-9, 22)
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			var rc := relic_tile + Vector2i(dx, dy)
			if world_tiles.has(rc):
				world_tiles[rc] = 6
	# Carve a guaranteed 2-tile-wide canyon mouth east toward open plains (zero RNG calls!) so Monoliths are never walled in.
	for cx in range(relic_tile.x + 2, 4):
		var c_main := Vector2i(cx, relic_tile.y)
		var c_side := Vector2i(cx, relic_tile.y + 1)
		if world_tiles.has(c_main) and int(world_tiles[c_main]) == 1:
			world_tiles[c_main] = 6
		if world_tiles.has(c_side) and int(world_tiles[c_side]) == 1:
			world_tiles[c_side] = 6
	var overworld_relic := {
		"id": "relic_%d_%d_%d" % [gx, gy, body_index],
		"tile": relic_tile,
		"credits": ow_rng.randi_range(160, 320),
		"crystal": ow_rng.randi_range(3, 6),
		"scanned": false,
	}

	return {
		"width": width,
		"height": height,
		"min_x": min_x,
		"max_x": max_x,
		"min_y": min_y,
		"max_y": max_y,
		"safe_rect": Rect2i(0, 0, width, height),
		"tiles": tiles,
		"world_tiles": world_tiles,
		"pad_tile": pad_tile,
		"pad_tiles": pad_tiles,
		"gate_tiles": gate_tiles,
		"cave_tile": cave_tile,
		"drop_zone_tile": drop_zone_tile,
		"surface_nodes": surface_nodes,
		"overworld_relic": overworld_relic,
	}


## Generates a Multi-Chamber Connected Seismic-Cycle Cave Dungeon (Milestone 7.1)
## with 4-5 themed caverns, sub-biome environmental hazards, mineable ore seams, & Ancient Ruin Caches!
static func generate_cave(universe_seed: int, gx: int, gy: int, body_index: int, seismic_cycle_id: int, biome_key: String, dungeon_id: int = 0) -> Dictionary:
	var width := 44
	var height := 32
	var rng := RandomNumberGenerator.new()
	rng.seed = hash_coords(universe_seed, gx * 97 + gy, body_index * 131 + seismic_cycle_id + dungeon_id * 7919, 909)

	# Tile codes: 0 = cavern floor, 1 = solid rock strata, 2 = exit ladder/shaft, 3 = chamber threshold
	var tiles: Array = []
	for y in range(height):
		var row: Array[int] = []
		for x in range(width):
			row.append(1)
		tiles.append(row)

	var exit_tile := Vector2i(7, floori(float(height) * 0.5))
	var chambers: Array[Dictionary] = [
		{"name": "ENTRY CAVERN", "center": exit_tile, "rx": 4, "ry": 4, "tier": 1},
		{"name": "STRATA GALLERY", "center": Vector2i(18, rng.randi_range(7, 13)), "rx": 5, "ry": 4, "tier": 1},
		{"name": "HAZARD FISSURE", "center": Vector2i(21, rng.randi_range(19, 25)), "rx": 5, "ry": 4, "tier": 2},
		{"name": "DEEP SEISMIC VAULT", "center": Vector2i(35, rng.randi_range(11, 21)), "rx": 5, "ry": 5, "tier": 3},
	]
	if rng.randf() < 0.72:
		chambers.append({"name": "CRYSTAL POCKET", "center": Vector2i(32, rng.randi_range(5, 8)), "rx": 4, "ry": 3, "tier": 2})

	# Carve organic oval chambers with jittered walls
	for ch in chambers:
		var cc: Vector2i = ch["center"]
		var rx: int = int(ch["rx"])
		var ry: int = int(ch["ry"])
		for dy in range(-ry - 1, ry + 2):
			for dx in range(-rx - 1, rx + 2):
				var nx := clampi(cc.x + dx, 2, width - 3)
				var ny := clampi(cc.y + dy, 2, height - 3)
				var norm := (float(dx * dx) / float(maxi(1, rx * rx))) + (float(dy * dy) / float(maxi(1, ry * ry)))
				if norm <= 0.92 + rng.randf_range(-0.18, 0.22):
					tiles[ny][nx] = 0

	# Carve winding 2-tile-wide tunnels linking chambers into a connected dungeon loop!
	var links: Array = [[0, 1], [0, 2], [1, 3], [2, 3], [1, 2]]
	if chambers.size() > 4:
		links.append([1, 4])
		links.append([4, 3])
	for lk in links:
		var a: Vector2i = chambers[int(lk[0])]["center"]
		var b: Vector2i = chambers[int(lk[1])]["center"]
		var cur := a
		var guard := 0
		while cur != b and guard < 160:
			guard += 1
			for oy in range(-1, 1):
				for ox in range(-1, 1):
					var tx := clampi(cur.x + ox, 2, width - 3)
					var ty := clampi(cur.y + oy, 2, height - 3)
					tiles[ty][tx] = 0
			var step_x := signi(b.x - cur.x)
			var step_y := signi(b.y - cur.y)
			if step_x != 0 and (step_y == 0 or rng.randf() < 0.58):
				cur.x += step_x
			elif step_y != 0:
				cur.y += step_y
			if rng.randf() < 0.14:
				cur.y = clampi(cur.y + (1 if rng.randf() < 0.5 else -1), 3, height - 4)

	tiles[exit_tile.y][exit_tile.x] = 2 # Ladder / cable back to surface

	var bdef: Dictionary = GameCatalog.BIOMES.get(biome_key, GameCatalog.BIOMES["rocky"])
	var rich_ore: String = bdef.get("rich_ore", "iron")
	var ore_nodes: Array[Dictionary] = []
	var hazards: Array[Dictionary] = []
	var ruin_caches: Array[Dictionary] = []

	# Place sub-biome environmental hazards in Chambers 1..3 (never blocking exit!)
	var haz_type := "magma_crack" if biome_key == "volcanic" else ("cryo_vent" if biome_key == "ice" else ("crystal_arc" if biome_key == "crystal" else "gas_vent"))
	for ci in range(1, chambers.size()):
		var ch: Dictionary = chambers[ci]
		var cc: Vector2i = ch["center"]
		var hcount := 3 if int(ch["tier"]) >= 2 else 1
		for _hi in range(hcount):
			var hx := clampi(cc.x + rng.randi_range(-3, 3), 3, width - 4)
			var hy := clampi(cc.y + rng.randi_range(-2, 2), 3, height - 4)
			var hc := Vector2i(hx, hy)
			if tiles[hy][hx] == 0 and hc.distance_to(exit_tile) > 4.5 and hc != cc:
				hazards.append({
					"tile": hc,
					"type": haz_type,
					"phase": rng.randf_range(0.0, TAU),
				})

	# Place Scannable Ancient Ruin Vault Cache in the Deep Seismic Vault (Chamber 3)!
	var vault_c: Vector2i = chambers[3]["center"]
	ruin_caches.append({
		"id": "ruin_%d_%d_%d_%d" % [gx, gy, body_index, seismic_cycle_id],
		"tile": vault_c,
		"name": "ANCIENT SEISMIC RELIQUARY",
		"credits": rng.randi_range(240, 480),
		"crystal": rng.randi_range(4, 9),
		"claimed": false,
	})
	if chambers.size() > 4:
		var pkt_c: Vector2i = chambers[4]["center"]
		ruin_caches.append({
			"id": "ruin_pkt_%d_%d_%d_%d" % [gx, gy, body_index, seismic_cycle_id],
			"tile": pkt_c,
			"name": "SUBTERRANEAN DATA CACHE",
			"credits": rng.randi_range(150, 290),
			"crystal": rng.randi_range(2, 5),
			"claimed": false,
		})

	# Populate rich ore veins scaling with depth/distance from Entry Cavern!
	for y in range(2, height - 2):
		for x in range(2, width - 2):
			var tc := Vector2i(x, y)
			if tiles[y][x] != 0 or tc.distance_to(exit_tile) <= 2.6:
				continue
			var on_ruin := false
			for rc in ruin_caches:
				if Vector2i(rc["tile"]) == tc:
					on_ruin = true
					break
			if on_ruin:
				continue
			var depth_u := clampf(float(x - 6) / float(width - 10), 0.0, 1.0)
			if rng.randf() < (0.075 + depth_u * 0.045):
				var roll := rng.randf()
				var ore_type := rich_ore if roll < (0.48 + depth_u * 0.20) else ("crystal" if roll < (0.72 + depth_u * 0.16) else ("titanium" if roll < 0.90 else "iron"))
				ore_nodes.append({
					"id": "%d_%d" % [x, y],
					"tile": tc,
					"ore_type": ore_type,
					"hp": 1.0 + depth_u * 0.35,
					"yield_amount": rng.randi_range(2, 4) + (2 if depth_u > 0.65 else 0),
					"mined": false,
				})

	return {
		"width": width,
		"height": height,
		"tiles": tiles,
		"exit_tile": exit_tile,
		"chambers": chambers,
		"hazards": hazards,
		"ruin_caches": ruin_caches,
		"ore_nodes": ore_nodes,
		"cycle_id": seismic_cycle_id,
	}

