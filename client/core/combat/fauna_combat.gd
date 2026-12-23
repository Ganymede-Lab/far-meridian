class_name FaunaCombat
extends RefCounted
## Milestone 7.2 / 9.1 — Shared Wild Fauna AI, Articulated Toxic Hulk Mini-Bosses,
## On-Foot Weaponry (Pulse Blaster / Arc Scatter), Rechargeable Suit Shield, Bio-Scan Sonar,
## and Active Colony Defense shared cleanly across PlanetSurface & CaveInterior!

const ToxicHulkRigScript := preload("res://core/combat/toxic_hulk_rig.gd")

var suit_hp: float = 100.0
var suit_max_hp: float = 100.0
var suit_shield: float = 60.0
var suit_max_shield: float = 60.0
var shield_regen_timer: float = 0.0
var suit_hit_flash: float = 0.0

var active_weapon: String = "pulse_blaster" # "pulse_blaster" | "arc_scatter"
var weapon_cooldown: float = 0.0
var scan_cooldown: float = 0.0
var scan_ring_t: float = 0.0 # > 0 while expanding visual sonar ring is active
var scan_ring_origin: Vector2 = Vector2.ZERO
var scan_reveal_timer: float = 0.0
var scanned_species: Dictionary = {} # species_id -> true

var creatures: Array[Dictionary] = []
var projectiles: Array[Dictionary] = [] # {pos, vel, dmg, life, color, friendly, knockback, radius}
var turret_states: Dictionary = {} # Vector2i -> {angle: float, cd: float, flash: float}
var fauna_sprites: Dictionary = {} # arch -> Array[ImageTexture]
var _sync_broadcast_timer: float = 0.0


func reset_suit() -> void:
	var s: Dictionary = GameCatalog.ONFOOT_SUIT
	suit_max_hp = float(s.get("max_hp", 100.0))
	suit_max_shield = float(s.get("max_shield", 60.0))
	suit_hp = suit_max_hp
	suit_shield = suit_max_shield
	shield_regen_timer = 0.0
	suit_hit_flash = 0.0
	weapon_cooldown = 0.0
	scan_cooldown = 0.0
	scan_ring_t = 0.0
	scan_reveal_timer = 0.0
	projectiles.clear()
	turret_states.clear()


func toggle_weapon() -> String:
	active_weapon = "arc_scatter" if active_weapon == "pulse_blaster" else "pulse_blaster"
	return active_weapon


func get_weapon_def() -> Dictionary:
	return GameCatalog.ONFOOT_WEAPONS.get(active_weapon, {
		"name": "Pulse Blaster",
		"short": "BLASTER",
		"damage": 22.0,
		"cooldown": 0.24,
		"speed": 520.0,
		"pellets": 1,
		"spread_rad": 0.03,
		"range": 380.0,
		"knockback": 75.0,
		"color": Color(0.28, 0.94, 1.0),
	})


func spawn_overworld_fauna(surface_map: Dictionary, biome_key: String, tile_size: float, seed_val: int) -> void:
	creatures.clear()
	projectiles.clear()
	var roster: Array = GameCatalog.FAUNA_BIOME_ROSTERS.get(biome_key, ["sand_stalker", "canyon_goliath"])
	if roster.is_empty():
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val ^ 0x72A91B
	var safe_rect: Rect2i = surface_map.get("safe_rect", Rect2i(0, 0, 24, 18))
	var wt: Dictionary = surface_map.get("world_tiles", {})
	var min_x: int = int(surface_map.get("min_x", -14))
	var max_x: int = int(surface_map.get("max_x", 37))
	var min_y: int = int(surface_map.get("min_y", -12))
	var max_y: int = int(surface_map.get("max_y", 29))

	var used_tiles: Array[Vector2i] = []
	var idx := 0

	# 1. Spawn an elite guardian/heavy near the Ancient Overworld Monolith!
	var relic: Dictionary = surface_map.get("overworld_relic", {})
	if not relic.is_empty():
		var rt: Vector2i = relic["tile"]
		for off in [Vector2i(2, 1), Vector2i(-2, 1), Vector2i(0, 2)]:
			var cand: Vector2i = rt + off
			if int(wt.get(cand, 1)) == 6:
				_add_creature("ow_f_%d" % idx, String(roster[roster.size() - 1]), cand, tile_size, rng, true)
				used_tiles.append(cand)
				idx += 1
				break

	# 2. Spawn 2 patrolling packs near the Wild Overworld approaches outside North & East Gates (gives Defense Turrets real action!)
	for gate_spot in [Vector2i(11, -5), Vector2i(28, 9)]:
		for off in [Vector2i(0, 0), Vector2i(2, -1), Vector2i(-2, 1), Vector2i(1, 2)]:
			var cand: Vector2i = gate_spot + off
			if int(wt.get(cand, 1)) == 6 and not safe_rect.has_point(cand):
				_add_creature("ow_f_%d" % idx, String(roster[0]), cand, tile_size, rng, false)
				used_tiles.append(cand)
				idx += 1
				break

	# 3. Scatter 11 additional biome-specific creatures across the Wild Overworld
	var attempts := 0
	while creatures.size() < 14 and attempts < 140:
		attempts += 1
		var tx := rng.randi_range(min_x + 2, max_x - 2)
		var ty := rng.randi_range(min_y + 2, max_y - 2)
		var tc := Vector2i(tx, ty)
		if safe_rect.has_point(tc) or int(wt.get(tc, 1)) != 6:
			continue
		var too_close := false
		for u in used_tiles:
			if u.distance_to(tc) < 5.5:
				too_close = true
				break
		if too_close:
			continue
		var sp_id := String(roster[0] if rng.randf() < 0.62 else roster[roster.size() - 1])
		_add_creature("ow_f_%d" % idx, sp_id, tc, tile_size, rng, false)
		used_tiles.append(tc)
		idx += 1


func spawn_continent_fauna(cm, biome_key: String, tile_size: float, seed_val: int) -> void:
	creatures.clear()
	projectiles.clear()
	if cm == null:
		return
	sync_continent_fauna_around(cm, Vector2(11.5 * tile_size, 9.5 * tile_size), biome_key, tile_size, seed_val)


var _active_fauna_macros: Dictionary = {} # "mx,my" -> true


func reset_fauna_stream() -> void:
	_active_fauna_macros.clear()
	creatures.clear()
	projectiles.clear()


func sync_continent_fauna_around(cm, player_pos: Vector2, biome_key: String, tile_size: float, seed_val: int) -> void:
	if cm == null:
		return
	var roster: Array = GameCatalog.FAUNA_BIOME_ROSTERS.get(biome_key, ["sand_stalker", "canyon_goliath"])
	if roster.is_empty():
		return
	var p_tile: Vector2i = cm.wrap_tile(Vector2i(int(floor(player_pos.x / tile_size)), int(floor(player_pos.y / tile_size))))
	var cur_mc: Vector2i = cm.macro_coord_for_tile(p_tile)
	var keep_keys: Dictionary = {}
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			var wmc := Vector2i(posmod(cur_mc.x + dx, cm.macro_cols), posmod(cur_mc.y + dy, cm.macro_rows))
			keep_keys[cm.macro_key(wmc)] = wmc

	# 1. Despawn distant fauna outside the active 3x3 Macro-Sector neighborhood (keeps CPU flat at 60fps!)
	for i in range(creatures.size() - 1, -1, -1):
		var cr: Dictionary = creatures[i]
		var mk := String(cr.get("macro_key", ""))
		if mk != "" and not keep_keys.has(mk):
			creatures.remove_at(i)
	for old_mk in _active_fauna_macros.keys().duplicate():
		if not keep_keys.has(old_mk):
			_active_fauna_macros.erase(old_mk)

	# 2. Lazily stream fauna for newly entered Macro-Sectors!
	var heavy_id := String(roster[roster.size() - 1])
	var fast_id := String(roster[0])
	for mk in keep_keys.keys():
		if _active_fauna_macros.has(mk):
			continue
		_active_fauna_macros[mk] = true
		var wmc: Vector2i = keep_keys[mk]
		var sec: Dictionary = cm.get_macro_sector(wmc)
		var rng := RandomNumberGenerator.new()
		rng.seed = seed_val ^ (wmc.x * 73856093) ^ (wmc.y * 19349663)
		var danger := int(sec.get("danger", 1))
		var idx := 0

		# Colony gate patrols in Macro (0,0)
		if wmc == Vector2i(0, 0):
			for gate_spot in [Vector2i(28, 9), Vector2i(11, cm.map_h - 5)]:
				if cm.get_tile(gate_spot) == 6:
					_add_creature("m_%s_%d" % [mk, idx], fast_id, gate_spot, tile_size, rng, false)
					creatures[creatures.size() - 1]["macro_key"] = mk
					idx += 1

		# Guards at Regional Caves
		for cv in sec.get("caves", []):
			var ct: Vector2i = cv["tile"]
			if cm.safe_rect.has_point(ct):
				continue
			for off in [Vector2i(-3, 2), Vector2i(3, 2)]:
				var cand: Vector2i = cm.wrap_tile(ct + off)
				if cm.get_tile(cand) == 6:
					_add_creature("m_%s_%d" % [mk, idx], heavy_id if (off.x > 0 and danger >= 2) else fast_id, cand, tile_size, rng, false)
					creatures[creatures.size() - 1]["macro_key"] = mk
					idx += 1

		# Elite Guardians at Ancient Relics & Signal Relay Towers
		for poi in (sec.get("relics", []) + sec.get("signal_towers", [])):
			var pt: Vector2i = poi["tile"]
			var cand: Vector2i = cm.wrap_tile(pt + Vector2i(2, 1))
			if cm.get_tile(cand) == 6:
				_add_creature("m_%s_%d" % [mk, idx], heavy_id, cand, tile_size, rng, true)
				creatures[creatures.size() - 1]["macro_key"] = mk
				idx += 1

		# Apex Wreck Lair Boss Pack (Milestone 9.1: Articulated 26-Layer Toxic Hulk Mini-Boss + Escorts!)
		for wl in cm.apex_wreck_lairs:
			if Vector2i(wl["macro"]) == wmc:
				var lid := String(wl.get("id", ""))
				if bool(wl.get("salvaged", false)) or UniverseState.is_planet_boss_slain(UniverseState.current_gx, UniverseState.current_gy, UniverseState.landed_body_index, lid):
					continue
				var wt: Vector2i = wl["tile"]
				var boss_placed := false
				for boff in [Vector2i(3, 1), Vector2i(-3, 1), Vector2i(0, 3), Vector2i(2, -2)]:
					var bcand: Vector2i = cm.wrap_tile(wt + boff)
					if cm.get_tile(bcand) == 6:
						_add_creature("m_%s_hulk_%d" % [mk, idx], "toxic_hulk", bcand, tile_size, rng, true)
						creatures[creatures.size() - 1]["macro_key"] = mk
						creatures[creatures.size() - 1]["lair_id"] = lid
						idx += 1
						boss_placed = true
						break
				if not boss_placed:
					_add_creature("m_%s_hulk_%d" % [mk, idx], "toxic_hulk", wt, tile_size, rng, true)
					creatures[creatures.size() - 1]["macro_key"] = mk
					creatures[creatures.size() - 1]["lair_id"] = lid
					idx += 1
				for off in [Vector2i(-3, -1), Vector2i(0, 4)]:
					var cand: Vector2i = cm.wrap_tile(wt + off)
					if cm.get_tile(cand) == 6:
						_add_creature("m_%s_%d" % [mk, idx], fast_id, cand, tile_size, rng, false)
						creatures[creatures.size() - 1]["macro_key"] = mk
						idx += 1


func spawn_cave_fauna(cave_data: Dictionary, biome_key: String, tile_size: float, seed_val: int) -> void:
	creatures.clear()
	projectiles.clear()
	var roster: Array = GameCatalog.FAUNA_BIOME_ROSTERS.get(biome_key, ["sand_stalker", "canyon_goliath"])
	if roster.is_empty():
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val ^ 0x4C88E1
	var tiles: Array = cave_data.get("tiles", [])
	var w: int = int(cave_data.get("width", 44))
	var h: int = int(cave_data.get("height", 32))
	var exit_t: Vector2i = cave_data.get("exit_tile", Vector2i(6, 16))
	var used_tiles: Array[Vector2i] = []
	var idx := 0

	# Guard unclaimed Ancient Ruin Caches with tough subterranean creatures!
	for rc in cave_data.get("ruin_caches", []):
		var rt: Vector2i = rc["tile"]
		for off in [Vector2i(-2, 0), Vector2i(2, 0), Vector2i(0, 2), Vector2i(0, -2)]:
			var cand: Vector2i = rt + off
			if cand.x > 1 and cand.x < w - 2 and cand.y > 1 and cand.y < h - 2 and int(tiles[cand.y][cand.x]) == 0 and cand.distance_to(exit_t) > 7.5:
				_add_creature("cv_f_%d" % idx, String(roster[roster.size() - 1]), cand, tile_size, rng, true)
				used_tiles.append(cand)
				idx += 1
				break

	# Populate deeper chambers cleanly away from the Entry Exit Shaft
	var attempts := 0
	while creatures.size() < 9 and attempts < 140:
		attempts += 1
		var tx := rng.randi_range(2, w - 3)
		var ty := rng.randi_range(2, h - 3)
		var tc := Vector2i(tx, ty)
		if int(tiles[ty][tx]) != 0 or tc.distance_to(exit_t) < 7.5:
			continue
		var too_close := false
		for u in used_tiles:
			if u.distance_to(tc) < 5.0:
				too_close = true
				break
		if too_close:
			continue
		var sp_id := String(roster[0] if rng.randf() < 0.58 else roster[roster.size() - 1])
		_add_creature("cv_f_%d" % idx, sp_id, tc, tile_size, rng, false)
		used_tiles.append(tc)
		idx += 1


func _add_creature(fid: String, species_id: String, tile: Vector2i, tile_size: float, rng: RandomNumberGenerator, elite: bool) -> void:
	var sp: Dictionary = GameCatalog.FAUNA_SPECIES.get(species_id, {})
	if sp.is_empty():
		return
	var is_boss := bool(sp.get("is_boss", false))
	var hp_mult := 1.0 if is_boss else (1.25 if elite else 1.0)
	var max_hp := float(sp.get("hp", 50.0)) * hp_mult
	var home := Vector2((float(tile.x) + 0.5) * tile_size, (float(tile.y) + 0.5) * tile_size)
	creatures.append({
		"id": fid,
		"species_id": species_id,
		"name": String(sp.get("name", "Alien Stalker")),
		"archetype": String(sp.get("archetype", "skitter")),
		"is_boss": is_boss,
		"pos": home,
		"home": home,
		"vel": Vector2.ZERO,
		"hp": max_hp,
		"max_hp": max_hp,
		"speed": float(sp.get("speed", 95.0)),
		"charge_speed": float(sp.get("charge_speed", 185.0)),
		"damage": float(sp.get("damage", 15.0)),
		"proj_speed": float(sp.get("proj_speed", 270.0)),
		"aggro_range": float(sp.get("aggro_range", 240.0)),
		"leash_range": float(sp.get("leash_range", 420.0)),
		"attack_cd_max": float(sp.get("attack_cooldown", 1.1)),
		"attack_cd": rng.randf_range(0.2, 0.8),
		"wander_dir": Vector2.RIGHT.rotated(rng.randf_range(0.0, TAU)),
		"wander_timer": rng.randf_range(0.8, 2.6),
		"hit_flash": 0.0,
		"charge_timer": 0.0,
		"charge_dir": Vector2.ZERO,
		"anim_phase": rng.randf_range(0.0, TAU),
		"facing_x": 1.0,
		"plate_flare": 0.0,
		"tail_whip": 0.0,
		"stride_phase": rng.randf_range(0.0, TAU),
		"move_speed_ratio": 0.0,
		"boss_state": "patrol",
		"has_flared_aggro": false,
		"flare_timer": 0.0,
		"whip_timer": 0.0,
		"whip_fired": false,
		"recharge_cd": 0.0,
		"tint": sp.get("tint", Color.WHITE),
		"loot_credits": int(roundf(float(sp.get("loot_credits", 24)) * (1.0 if is_boss else (1.4 if elite else 1.0)))),
		"loot_ore": String(sp.get("loot_ore", "iron")),
		"loot_ore_amt": int(sp.get("loot_ore_amt", 1)) + (0 if is_boss else (1 if elite else 0)),
		"elite": elite,
		"alive": true,
	})


func fire_player_weapon(origin: Vector2, target_world: Vector2, on_fx: Callable) -> bool:
	if weapon_cooldown > 0.0:
		return false
	var wd := get_weapon_def()
	var dmg := float(wd.get("damage", 22.0))
	# Apply Station Research Tactical Offense buff if any!
	var res_off := float(UniverseState.get_fleet_station_buffs().get("offense_mult", 1.0))
	dmg *= res_off
	weapon_cooldown = float(wd.get("cooldown", 0.24))
	var base_dir := (target_world - origin).normalized()
	if base_dir.length_squared() < 0.01:
		base_dir = Vector2.RIGHT
	var pellets := maxi(1, int(wd.get("pellets", 1)))
	var spread := float(wd.get("spread_rad", 0.03))
	var spd := float(wd.get("speed", 520.0))
	var max_range := float(wd.get("range", 360.0))
	var life := max_range / maxf(80.0, spd)
	var col: Color = wd.get("color", Color(0.28, 0.94, 1.0))
	var kb := float(wd.get("knockback", 75.0))
	for i in range(pellets):
		var offset_ang := 0.0
		if pellets > 1:
			offset_ang = lerpf(-spread, spread, float(i) / float(pellets - 1))
		else:
			offset_ang = randf_range(-spread, spread)
		var d := base_dir.rotated(offset_ang)
		projectiles.append({
			"pos": origin + d * 14.0,
			"vel": d * spd,
			"dmg": dmg,
			"life": life,
			"color": col,
			"friendly": true,
			"knockback": kb,
			"radius": 4.2,
		})
	SynthAudio.play("scatter_shot" if active_weapon == "arc_scatter" else "blaster_shot", -8.0, randf_range(0.94, 1.08))
	if on_fx.is_valid():
		on_fx.call(origin + base_dir * 16.0, col, 4, "")
	NetworkClient.send_room_event("blaster_shot", {
		"ox": origin.x, "oy": origin.y, "dx": base_dir.x, "dy": base_dir.y, "weapon": active_weapon,
	})
	return true


func is_fauna_host(local_pos: Vector2 = Vector2.INF) -> bool:
	if not NetworkClient.ws_connected or NetworkClient.room_peers.is_empty():
		return true
	var my_seq: int = NetworkClient.self_host_seq
	var my_id := UniverseState.session_id
	var check_dist := local_pos.is_finite()
	for pid in NetworkClient.room_peers.keys():
		var peer: Dictionary = NetworkClient.room_peers[pid]
		if check_dist:
			var ppos: Vector2 = peer.get("render_pos", Vector2.ZERO)
			if ppos.length_squared() > 1.0 and ppos.distance_to(local_pos) > 3200.0:
				continue
		var pseq: int = int(peer.get("host_seq", 0))
		if my_seq > 0 and pseq > 0:
			if pseq < my_seq:
				return false
		elif String(pid) < my_id:
			return false
	return true


func spawn_remote_blaster_fx(data: Dictionary, listener_pos: Vector2 = Vector2.ZERO, on_fx: Callable = Callable()) -> void:
	var ox := float(data.get("ox", 0.0))
	var oy := float(data.get("oy", 0.0))
	var origin := Vector2(ox, oy)
	var base_dir := Vector2(float(data.get("dx", 1.0)), float(data.get("dy", 0.0))).normalized()
	if base_dir.length_squared() < 0.01:
		base_dir = Vector2.RIGHT
	var wkey := String(data.get("weapon", "pulse_blaster"))
	var wd: Dictionary = GameCatalog.ONFOOT_WEAPONS.get(wkey, GameCatalog.ONFOOT_WEAPONS.get("pulse_blaster", {}))
	var col: Color = wd.get("color", Color(0.28, 0.94, 1.0))
	var pellets := maxi(1, int(wd.get("pellets", 1)))
	var spread := float(wd.get("spread_rad", 0.03))
	var spd := float(wd.get("speed", 500.0))
	var life := float(wd.get("range", 360.0)) / maxf(80.0, spd)
	for i in range(pellets):
		var offset_ang := lerpf(-spread, spread, float(i) / float(pellets - 1)) if pellets > 1 else 0.0
		var d := base_dir.rotated(offset_ang)
		projectiles.append({
			"pos": origin + d * 14.0,
			"vel": d * spd,
			"dmg": 0.0, # visual synced bolt; peer sends fauna_hit for damage
			"life": life,
			"color": col,
			"friendly": true,
			"knockback": 0.0,
			"radius": 4.2,
		})
	if on_fx.is_valid():
		on_fx.call(origin + base_dir * 16.0, col, 4, "")
	var dist := origin.distance_to(listener_pos)
	if dist < 950.0:
		var atten_db := lerpf(-9.0, -24.0, clampf(dist / 950.0, 0.0, 1.0))
		SynthAudio.play("scatter_shot" if wkey == "arc_scatter" else "blaster_shot", atten_db, randf_range(0.92, 1.10))


func spawn_remote_fauna_shot(data: Dictionary, on_fx: Callable = Callable()) -> void:
	var origin := Vector2(float(data.get("ox", 0.0)), float(data.get("oy", 0.0)))
	var vel := Vector2(float(data.get("vx", 0.0)), float(data.get("vy", 0.0)))
	var col := Color.from_string(String(data.get("color", "#ff8844")), Color(1.0, 0.55, 0.25))
	projectiles.append({
		"pos": origin,
		"vel": vel,
		"dmg": float(data.get("dmg", 15.0)),
		"life": 1.35,
		"color": col,
		"friendly": false,
		"knockback": 0.0,
		"radius": 5.0,
	})
	if on_fx.is_valid():
		on_fx.call(origin, col, 4, "")


func spawn_remote_turret_fx(data: Dictionary, listener_pos: Vector2 = Vector2.ZERO, on_fx: Callable = Callable()) -> void:
	var origin := Vector2(float(data.get("ox", 0.0)), float(data.get("oy", 0.0)))
	var vel := Vector2(float(data.get("vx", 0.0)), float(data.get("vy", 0.0)))
	var tkey := Vector2i(int(data.get("tx", -999)), int(data.get("ty", -999)))
	var ang := float(data.get("ang", vel.angle()))
	if tkey != Vector2i(-999, -999):
		turret_states[tkey] = {"angle": ang, "cd": 0.3, "flash": 0.14}
	var t_col: Color = GameCatalog.TURRET_CONFIG.get("color", Color(1.0, 0.66, 0.22))
	projectiles.append({
		"pos": origin,
		"vel": vel,
		"dmg": 0.0,
		"life": 0.60,
		"color": t_col,
		"friendly": true,
		"knockback": 0.0,
		"radius": 4.2,
	})
	if on_fx.is_valid():
		on_fx.call(origin, t_col, 4, "")
	var dist := origin.distance_to(listener_pos)
	if dist < 950.0:
		SynthAudio.play("turret_shot", lerpf(-11.0, -25.0, clampf(dist / 950.0, 0.0, 1.0)), randf_range(0.92, 1.08))


func _spawn_hulk_broodlings(hulk_cr: Dictionary, count: int, can_walk_cb: Callable, on_fx: Callable) -> int:
	var hulk_id := String(hulk_cr.get("id", "hulk"))
	var seq: int = int(hulk_cr.get("brood_seq", 0))
	# Lifetime cap of 8 Broodlings per Toxic Hulk fight (prevents infinite AFK broodling farming!)
	if seq >= 8:
		return 0
	var alive_brood := 0
	for c in creatures:
		if bool(c.get("alive", false)) and bool(c.get("is_broodling", false)) and String(c.get("parent_hulk_id", "")) == hulk_id:
			alive_brood += 1
	var can_spawn := mini(mini(count, maxi(0, 4 - alive_brood)), maxi(0, 8 - seq))
	if can_spawn <= 0:
		return 0
	var hpos: Vector2 = hulk_cr["pos"]
	var spawned := 0
	for i in range(can_spawn):
		var ang := randf_range(0.0, TAU)
		var bpos := hpos + Vector2(cos(ang), sin(ang)) * randf_range(38.0, 62.0)
		if not can_walk_cb.call(bpos):
			bpos = hpos
		seq += 1
		creatures.append({
			"id": "%s_brood_%d" % [hulk_id, seq],
			"species_id": "toxic_broodling",
			"name": "Toxic Broodling",
			"archetype": "skitter",
			"is_broodling": true,
			"parent_hulk_id": hulk_id,
			"pos": bpos,
			"home": hpos,
			"vel": Vector2(cos(ang), sin(ang)) * 85.0,
			"hp": 42.0,
			"max_hp": 42.0,
			"speed": 152.0,
			"damage": 11.0,
			"aggro_range": 420.0,
			"leash_range": 780.0,
			"attack_cd": 0.65,
			"attack_cd_max": 0.95,
			"charge_timer": 0.0,
			"charge_dir": Vector2.RIGHT,
			"charge_speed": 210.0,
			"proj_speed": 260.0,
			"tint": Color(0.56, 1.0, 0.24),
			"alive": true,
			"elite": false,
			"is_boss": false,
			"hit_flash": 0.0,
			"anim_phase": randf_range(0.0, 4.0),
			"stride_phase": 0.0,
			"move_speed_ratio": 1.0,
			"wander_timer": 0.5,
			"wander_dir": Vector2.RIGHT,
			"loot_credits": 8,
			"loot_ore": "",
			"loot_ore_amt": 0,
		})
		if on_fx.is_valid():
			on_fx.call(bpos, Color(0.56, 1.0, 0.24), 8, "")
		spawned += 1
	hulk_cr["brood_seq"] = seq
	if spawned > 0 and on_fx.is_valid():
		on_fx.call(hpos + Vector2(0.0, -28.0), Color(0.68, 1.0, 0.26), 14, "☠ BROOD SWARM x%d!" % spawned)
	return spawned


func apply_remote_fauna_hit(data: Dictionary, on_fx: Callable = Callable(), on_fauna_killed: Callable = Callable()) -> void:
	var fid := String(data.get("id", ""))
	var dmg := float(data.get("dmg", 0.0))
	for cr in creatures:
		if bool(cr["alive"]) and String(cr["id"]) == fid:
			cr["hp"] = maxf(0.0, float(cr["hp"]) - dmg)
			cr["hit_flash"] = 0.16
			if on_fx.is_valid():
				on_fx.call(Vector2(cr["pos"]), Color(0.45, 0.92, 1.0), 5, "-%d" % int(roundf(dmg)))
			if float(cr["hp"]) <= 0.0:
				if is_fauna_host():
					_kill_creature(cr, on_fx, on_fauna_killed, true)
				else:
					cr["alive"] = false
			break


func apply_remote_fauna_kill(data: Dictionary, on_fx: Callable = Callable()) -> void:
	var fid := String(data.get("id", ""))
	for cr in creatures:
		if String(cr["id"]) == fid:
			if bool(cr["alive"]):
				cr["alive"] = false
				cr["hp"] = 0.0
				SynthAudio.play("fauna_defeat", -10.0)
				if on_fx.is_valid():
					on_fx.call(Vector2(cr["pos"]), cr["tint"], 12, "DEFEATED")
			break


func apply_remote_fauna_sync(data: Dictionary) -> void:
	if is_fauna_host():
		return
	var raw_list: Array = data.get("list", [])
	if raw_list.is_empty():
		return
	var by_id: Dictionary = {}
	for item in raw_list:
		if item is Dictionary:
			by_id[String(item.get("id", ""))] = item
	for cr in creatures:
		var fid := String(cr["id"])
		if not by_id.has(fid):
			continue
		var s: Dictionary = by_id[fid]
		var target_p := Vector2(float(s.get("x", cr["pos"].x)), float(s.get("y", cr["pos"].y)))
		cr["sync_target_pos"] = target_p
		cr["hp"] = float(s.get("hp", cr["hp"]))
		cr["alive"] = int(s.get("a", 1)) != 0
		if s.has("st"):
			cr["boss_state"] = String(s["st"])
		if s.has("pf"):
			cr["plate_flare"] = float(s["pf"])
		if s.has("tw"):
			cr["tail_whip"] = float(s["tw"])
		if s.has("fx"):
			cr["facing_x"] = float(s["fx"])
		if Vector2(cr["pos"]).distance_to(target_p) > 260.0:
			cr["pos"] = target_p


func trigger_bio_scan(origin: Vector2, on_fx: Callable) -> Dictionary:
	if scan_cooldown > 0.0:
		return {"ok": false}
	var cfg := GameCatalog.BIO_SCANNER
	scan_cooldown = float(cfg.get("cooldown", 5.0))
	scan_ring_t = 0.001
	scan_ring_origin = origin
	scan_reveal_timer = float(cfg.get("reveal_duration", 5.5))
	var rad := float(cfg.get("radius", 470.0))
	var first_bounty := int(cfg.get("first_scan_credits", 25))
	var detected := 0
	var new_species_names: Array[String] = []
	var bonus_cr := 0
	for cr in creatures:
		if not bool(cr["alive"]):
			continue
		if origin.distance_to(Vector2(cr["pos"])) <= rad:
			detected += 1
			var sp_id := String(cr["species_id"])
			if not UniverseState.scanned_species.has(sp_id) and not scanned_species.has(sp_id):
				UniverseState.scanned_species[sp_id] = true
				scanned_species[sp_id] = true
				bonus_cr += first_bounty
				new_species_names.append(String(cr["name"]))
	if bonus_cr > 0:
		UniverseState.credits += bonus_cr
		UniverseState.mark_dirty()
	SynthAudio.play("scanner_ping", -6.0)
	if on_fx.is_valid():
		var lbl := "+%d Cr BIO-SCAN!" % bonus_cr if bonus_cr > 0 else ("SCAN: %d FAUNA" % detected)
		on_fx.call(origin, Color(0.28, 0.96, 0.80), 12, lbl)
	return {
		"ok": true,
		"detected": detected,
		"bonus_credits": bonus_cr,
		"new_species": new_species_names,
	}


func step(
	delta: float,
	astronaut_pos: Vector2,
	can_walk_cb: Callable,
	shield_domes: Array[Dictionary],
	turrets: Array[Dictionary],
	safe_zone_rect_px: Rect2,
	on_fx: Callable,
	on_player_hit: Callable,
	on_fauna_killed: Callable,
	on_player_downed: Callable
) -> void:
	weapon_cooldown = maxf(0.0, weapon_cooldown - delta)
	scan_cooldown = maxf(0.0, scan_cooldown - delta)
	scan_reveal_timer = maxf(0.0, scan_reveal_timer - delta)
	suit_hit_flash = maxf(0.0, suit_hit_flash - delta)
	if scan_ring_t > 0.0:
		scan_ring_t += delta * 1.45
		if scan_ring_t >= 1.0:
			scan_ring_t = 0.0

	# Check if astronaut is inside an active powered Shield Dome for 3x Suit Shield recharge!
	var in_dome := false
	for dm in shield_domes:
		if astronaut_pos.distance_to(Vector2(dm["pos"])) <= float(dm["radius"]):
			in_dome = true
			break

	# Suit Energy Shield recharge
	var s_cfg := GameCatalog.ONFOOT_SUIT
	var regen_rate := float(s_cfg.get("shield_regen_rate", 16.0)) * (float(s_cfg.get("dome_regen_mult", 3.0)) if in_dome else 1.0)
	if shield_regen_timer > 0.0:
		shield_regen_timer = maxf(0.0, shield_regen_timer - delta * (2.2 if in_dome else 1.0))
	elif suit_shield < suit_max_shield:
		suit_shield = minf(suit_max_shield, suit_shield + regen_rate * delta)

	# Automated Powered Colony Defense Turrets!
	var t_cfg := GameCatalog.TURRET_CONFIG
	var t_range := float(t_cfg.get("range", 325.0))
	var t_cd_max := float(t_cfg.get("cooldown", 0.62))
	var t_dmg := float(t_cfg.get("damage", 24.0))
	var t_spd := float(t_cfg.get("bolt_speed", 560.0))
	var t_col: Color = t_cfg.get("color", Color(1.0, 0.66, 0.22))
	for tur in turrets:
		var tkey: Vector2i = tur["tile"]
		var tpos: Vector2 = tur["pos"]
		if not turret_states.has(tkey):
			turret_states[tkey] = {"angle": -PI * 0.5, "cd": 0.0, "flash": 0.0}
		var ts: Dictionary = turret_states[tkey]
		ts["cd"] = maxf(0.0, float(ts["cd"]) - delta)
		ts["flash"] = maxf(0.0, float(ts["flash"]) - delta)
		var best_c: Dictionary = {}
		var best_d := t_range
		for cr in creatures:
			if not bool(cr["alive"]):
				continue
			var d := tpos.distance_to(Vector2(cr["pos"]))
			if d < best_d:
				best_d = d
				best_c = cr
		if not best_c.is_empty():
			var aim_dir := (Vector2(best_c["pos"]) - tpos).normalized()
			ts["angle"] = aim_dir.angle()
			if float(ts["cd"]) <= 0.0:
				ts["cd"] = t_cd_max
				ts["flash"] = 0.12
				projectiles.append({
					"pos": tpos + aim_dir * 16.0,
					"vel": aim_dir * t_spd,
					"dmg": t_dmg,
					"life": t_range / maxf(100.0, t_spd),
					"color": t_col,
					"friendly": true,
					"knockback": 90.0,
					"radius": 4.2,
				})
				SynthAudio.play("turret_shot", -11.0, randf_range(0.92, 1.08))
				if on_fx.is_valid():
					on_fx.call(tpos + aim_dir * 16.0, t_col, 4, "")
				if not NetworkClient.room_peers.is_empty():
					NetworkClient.send_room_event("turret_shot", {
						"ox": tpos.x + aim_dir.x * 16.0,
						"oy": tpos.y + aim_dir.y * 16.0,
						"vx": aim_dir.x * t_spd,
						"vy": aim_dir.y * t_spd,
						"tx": tkey.x,
						"ty": tkey.y,
						"ang": aim_dir.angle(),
					})

	# Step Wild Fauna AI (Regional Room-Host simulates authoritative AI for nearby co-op explorers; distant solo explorers host their own macro-sector!)
	var am_host := is_fauna_host(astronaut_pos)
	var all_players: Array[Vector2] = [astronaut_pos]
	for pid in NetworkClient.room_peers.keys():
		var rp: Vector2 = NetworkClient.room_peers[pid].get("render_pos", Vector2.ZERO)
		if rp.length_squared() > 1.0:
			all_players.append(rp)

	for cr in creatures:
		if not bool(cr["alive"]):
			continue
		cr["hit_flash"] = maxf(0.0, float(cr["hit_flash"]) - delta)
		cr["attack_cd"] = maxf(0.0, float(cr["attack_cd"]) - delta)
		var pos: Vector2 = cr["pos"]
		var arch := String(cr["archetype"])

		if not am_host:
			# Non-host co-op client: smoothly glide toward Host's authoritative synced position!
			if cr.has("sync_target_pos"):
				var stp: Vector2 = cr["sync_target_pos"]
				var prev_p := pos
				pos = pos.lerp(stp, 1.0 - exp(-12.0 * delta))
				cr["pos"] = pos
				if pos.distance_to(prev_p) > 0.25:
					cr["anim_phase"] = float(cr["anim_phase"]) + delta * 8.5
					cr["stride_phase"] = float(cr.get("stride_phase", 0.0)) + delta * 9.5
					cr["move_speed_ratio"] = 1.0
				else:
					cr["move_speed_ratio"] = lerpf(float(cr.get("move_speed_ratio", 0.0)), 0.0, clampf(delta * 8.0, 0.0, 1.0))
			# Still check local melee contact damage if creature is right on top of local astronaut
			var contact_r := 36.0 if bool(cr.get("is_boss", false)) else 25.0
			if pos.distance_to(astronaut_pos) < contact_r and float(cr["attack_cd"]) <= 0.0 and arch != "spitter":
				cr["attack_cd"] = float(cr["attack_cd_max"])
				_damage_player(float(cr["damage"]), (astronaut_pos - pos).normalized(), on_fx, on_player_hit, on_player_downed, astronaut_pos)
			continue

		var home: Vector2 = cr["home"]
		var vel: Vector2 = cr["vel"]
		# Pick closest explorer in the room so fauna react naturally to BOTH solo & co-op pilots!
		var target_player := astronaut_pos
		var d_player := pos.distance_to(astronaut_pos)
		for plp in all_players:
			var dp := pos.distance_to(plp)
			if dp < d_player:
				d_player = dp
				target_player = plp
		var d_home := pos.distance_to(home)
		var aggro_r := float(cr["aggro_range"])
		var leash_r := float(cr["leash_range"])
		var player_in_safe := safe_zone_rect_px.has_point(target_player)

		var move_vec := Vector2.ZERO
		if arch == "toxic_hulk":
			# Milestone 9.1: Toxic Hulk Articulated Mid-Tier Boss State Machine!
			# 1) Initial Aggro -> Dorsal Carapace Plates stand up in rolling wave ("flare") + Roar!
			# 2) Armored High-Speed Lunge ("charging") -> Stalk -> Acid Tail-Whip 3-Glob Spread ("spitting") -> Re-Flare!
			var in_aggro := d_player <= aggro_r and d_home <= leash_r and (not player_in_safe or d_player < 165.0)
			var bstate := String(cr.get("boss_state", "patrol"))
			if in_aggro or bstate == "flare" or bstate == "charging" or bstate == "spitting":
				var to_p := (target_player - pos).normalized()
				if to_p.length_squared() < 0.01:
					to_p = Vector2.RIGHT
				if bstate != "charging" and absf(to_p.x) > 0.06:
					cr["facing_x"] = 1.0 if to_p.x >= 0.0 else -1.0

				if not bool(cr.get("has_flared_aggro", false)):
					cr["has_flared_aggro"] = true
					cr["boss_state"] = "flare"
					cr["flare_timer"] = 0.90
					cr["charge_dir"] = to_p
					cr["recharge_cd"] = 7.2
					bstate = "flare"
					SynthAudio.play("hulk_roar", -3.0)
					if on_fx.is_valid():
						on_fx.call(pos, Color(0.56, 1.0, 0.22), 18, "☠ TOXIC HULK!")

				if bstate == "flare":
					cr["flare_timer"] = maxf(0.0, float(cr.get("flare_timer", 0.0)) - delta)
					cr["plate_flare"] = lerpf(float(cr.get("plate_flare", 0.0)), 1.0, clampf(delta * 7.5, 0.0, 1.0))
					cr["tail_whip"] = lerpf(float(cr.get("tail_whip", 0.0)), -0.58, clampf(delta * 6.0, 0.0, 1.0))
					if float(cr["flare_timer"]) > 0.22:
						cr["charge_dir"] = to_p
					move_vec = Vector2.ZERO
					if float(cr["flare_timer"]) <= 0.0:
						cr["boss_state"] = "charging"
						cr["charge_timer"] = 0.92
						cr["plate_flare"] = 1.0
						var cdir: Vector2 = cr["charge_dir"]
						if absf(cdir.x) > 0.06:
							cr["facing_x"] = 1.0 if cdir.x >= 0.0 else -1.0
						if on_fx.is_valid():
							on_fx.call(pos, Color(0.68, 1.0, 0.26), 12, "⚡ CHARGE!")
						# If below 55% HP during a roar/flare cycle, summon reinforcing Toxic Broodlings!
						if float(cr["hp"]) / maxf(1.0, float(cr["max_hp"])) <= 0.55:
							_spawn_hulk_broodlings(cr, 2, can_walk_cb, on_fx)
				elif bstate == "charging":
					cr["charge_timer"] = maxf(0.0, float(cr.get("charge_timer", 0.0)) - delta)
					cr["plate_flare"] = lerpf(float(cr.get("plate_flare", 1.0)), 0.85, clampf(delta * 5.0, 0.0, 1.0))
					cr["tail_whip"] = lerpf(float(cr.get("tail_whip", 0.0)), -0.25, clampf(delta * 6.0, 0.0, 1.0))
					move_vec = Vector2(cr["charge_dir"]) * float(cr["charge_speed"])
					if float(cr["charge_timer"]) <= 0.0:
						cr["boss_state"] = "stalk"
						cr["attack_cd"] = 0.85
				elif bstate == "spitting":
					cr["whip_timer"] = maxf(0.0, float(cr.get("whip_timer", 0.0)) - delta)
					cr["plate_flare"] = lerpf(float(cr.get("plate_flare", 0.0)), 0.38, clampf(delta * 5.0, 0.0, 1.0))
					move_vec = to_p * (float(cr["speed"]) * 0.28)
					if float(cr["whip_timer"]) > 0.30:
						cr["tail_whip"] = lerpf(float(cr.get("tail_whip", 0.0)), -1.0, clampf(delta * 12.0, 0.0, 1.0))
					else:
						cr["tail_whip"] = lerpf(float(cr.get("tail_whip", 0.0)), 1.0, clampf(delta * 18.0, 0.0, 1.0))
						if not bool(cr.get("whip_fired", false)):
							cr["whip_fired"] = true
							SynthAudio.play("acid_whip", -5.0, randf_range(0.92, 1.08))
							var acid_col := Color(0.56, 1.0, 0.22)
							var sorigin := pos + Vector2(float(cr["facing_x"]) * 14.0, -18.0)
							for ang_off in [-0.22, 0.0, 0.22]:
								var adir := to_p.rotated(ang_off)
								var svel := adir * float(cr["proj_speed"])
								projectiles.append({
									"pos": sorigin,
									"vel": svel,
									"dmg": float(cr["damage"]) * 0.82,
									"life": 1.45,
									"color": acid_col,
									"friendly": false,
									"knockback": 0.0,
									"radius": 6.2,
								})
								if not NetworkClient.room_peers.is_empty():
									NetworkClient.send_room_event("fauna_shot", {
										"ox": sorigin.x, "oy": sorigin.y, "vx": svel.x, "vy": svel.y,
										"dmg": float(cr["damage"]) * 0.82, "color": "#" + acid_col.to_html(false),
									})
							if on_fx.is_valid():
								on_fx.call(sorigin, acid_col, 10, "ACID WHIP!")
					if float(cr["whip_timer"]) <= 0.0:
						cr["boss_state"] = "stalk"
				else:
					# Stalking & pacing between Charge & Acid Whip cycles
					cr["boss_state"] = "stalk"
					cr["recharge_cd"] = maxf(0.0, float(cr.get("recharge_cd", 0.0)) - delta)
					cr["plate_flare"] = lerpf(float(cr.get("plate_flare", 0.0)), 0.16, clampf(delta * 4.0, 0.0, 1.0))
					cr["tail_whip"] = lerpf(float(cr.get("tail_whip", 0.0)), 0.0, clampf(delta * 6.0, 0.0, 1.0))
					if d_player > 72.0:
						move_vec = to_p * float(cr["speed"])
					else:
						move_vec = to_p * (float(cr["speed"]) * 0.45)
					if float(cr["recharge_cd"]) <= 0.0 and d_player > 110.0 and d_player < aggro_r:
						cr["boss_state"] = "flare"
						cr["flare_timer"] = 0.72
						cr["charge_dir"] = to_p
						cr["recharge_cd"] = 7.5
						SynthAudio.play("hulk_roar", -3.5, randf_range(0.94, 1.06))
						if on_fx.is_valid():
							on_fx.call(pos, Color(0.56, 1.0, 0.22), 14, "☠ BRISTLING!")
					elif float(cr["attack_cd"]) <= 0.0 and d_player < aggro_r * 0.95:
						cr["boss_state"] = "spitting"
						cr["whip_timer"] = 0.62
						cr["whip_fired"] = false
						cr["attack_cd"] = float(cr["attack_cd_max"]) + 0.55

				# Toxic Hulk HP-threshold Broodling Spawn waves (72% and 38% HP!)
				var hp_pct_h := float(cr["hp"]) / maxf(1.0, float(cr["max_hp"]))
				if hp_pct_h <= 0.72 and not bool(cr.get("brood_wave_1", false)):
					cr["brood_wave_1"] = true
					_spawn_hulk_broodlings(cr, 2, can_walk_cb, on_fx)
				elif hp_pct_h <= 0.38 and not bool(cr.get("brood_wave_2", false)):
					cr["brood_wave_2"] = true
					_spawn_hulk_broodlings(cr, 3, can_walk_cb, on_fx)

				# Heavy Toxic Hulk contact bite / charge impact check against local astronaut
				if pos.distance_to(astronaut_pos) < 38.0 and float(cr["attack_cd"]) <= 0.0:
					cr["attack_cd"] = 0.90
					var ram_mult := 1.20 if bstate == "charging" else 1.0
					_damage_player(float(cr["damage"]) * ram_mult, (astronaut_pos - pos).normalized(), on_fx, on_player_hit, on_player_downed, astronaut_pos)
			else:
				# Patrol around Downed Corvette Lair; fold dorsal plates smoothly down
				cr["boss_state"] = "patrol"
				cr["plate_flare"] = lerpf(float(cr.get("plate_flare", 0.0)), 0.0, clampf(delta * 3.5, 0.0, 1.0))
				cr["tail_whip"] = lerpf(float(cr.get("tail_whip", 0.0)), 0.0, clampf(delta * 5.0, 0.0, 1.0))
				if d_player > leash_r * 1.15:
					cr["has_flared_aggro"] = false
				cr["wander_timer"] = float(cr["wander_timer"]) - delta
				if d_home > 140.0:
					cr["wander_dir"] = (home - pos).normalized()
					cr["wander_timer"] = 1.4
				elif float(cr["wander_timer"]) <= 0.0:
					cr["wander_dir"] = Vector2.RIGHT.rotated(randf_range(0.0, TAU))
					cr["wander_timer"] = randf_range(1.4, 3.0)
				move_vec = Vector2(cr["wander_dir"]) * (float(cr["speed"]) * 0.36)
				if absf(move_vec.x) > 4.0:
					cr["facing_x"] = 1.0 if move_vec.x >= 0.0 else -1.0
		elif d_player <= aggro_r and d_home <= leash_r and (not player_in_safe or d_player < 135.0):
			var to_p := (target_player - pos).normalized()
			if arch == "spitter" or arch == "guardian":
				# Maintain mid-range firing spacing with a crisp 0.36s mouth-glow windup telegraph!
				if d_player > 165.0:
					move_vec = to_p * float(cr["speed"])
				elif d_player < 105.0:
					move_vec = -to_p * (float(cr["speed"]) * 0.72)
				var sp_wu := float(cr.get("spit_windup", 0.0))
				if sp_wu > 0.0:
					cr["spit_windup"] = maxf(0.0, sp_wu - delta)
					move_vec *= 0.25
					if float(cr["spit_windup"]) <= 0.0:
						cr["attack_cd"] = float(cr["attack_cd_max"])
						var pcol: Color = (cr["tint"] as Color).lightened(0.25)
						var sorigin := pos + to_p * 14.0
						var svel := to_p * float(cr["proj_speed"])
						projectiles.append({
							"pos": sorigin,
							"vel": svel,
							"dmg": float(cr["damage"]),
							"life": 1.35,
							"color": pcol,
							"friendly": false,
							"knockback": 0.0,
							"radius": 5.0,
						})
						if not NetworkClient.room_peers.is_empty():
							NetworkClient.send_room_event("fauna_shot", {
								"ox": sorigin.x, "oy": sorigin.y, "vx": svel.x, "vy": svel.y,
								"dmg": float(cr["damage"]), "color": "#" + pcol.to_html(false),
							})
						if on_fx.is_valid():
							on_fx.call(sorigin, pcol, 4, "")
				elif float(cr["attack_cd"]) <= 0.0 and d_player < aggro_r * 1.05:
					cr["spit_windup"] = 0.36
			elif arch == "charger":
				var ch_wu := float(cr.get("telegraph_timer", 0.0))
				if ch_wu > 0.0:
					cr["telegraph_timer"] = maxf(0.0, ch_wu - delta)
					move_vec = Vector2.ZERO
					if float(cr["telegraph_timer"]) <= 0.0:
						cr["charge_timer"] = 0.55
						cr["attack_cd"] = float(cr["attack_cd_max"]) + 0.55
						if on_fx.is_valid():
							on_fx.call(pos, Color(1.0, 0.42, 0.24), 6, "⚡")
				elif float(cr["charge_timer"]) > 0.0:
					cr["charge_timer"] = maxf(0.0, float(cr["charge_timer"]) - delta)
					move_vec = Vector2(cr["charge_dir"]) * float(cr["charge_speed"])
				elif float(cr["attack_cd"]) <= 0.0 and d_player < 205.0:
					cr["telegraph_timer"] = 0.46
					cr["charge_dir"] = to_p
					move_vec = Vector2.ZERO
				else:
					move_vec = to_p * float(cr["speed"])
			else:
				# Agile skitter pursues & darts in
				move_vec = to_p * float(cr["speed"])

			# Melee contact bite / ram check against local astronaut
			if pos.distance_to(astronaut_pos) < 26.0 and float(cr["attack_cd"]) <= 0.0 and arch != "spitter":
				cr["attack_cd"] = float(cr["attack_cd_max"])
				_damage_player(float(cr["damage"]), (astronaut_pos - pos).normalized(), on_fx, on_player_hit, on_player_downed, astronaut_pos)
		else:
			# Peaceful territory patrol / return toward home
			cr["wander_timer"] = float(cr["wander_timer"]) - delta
			if d_home > 120.0:
				cr["wander_dir"] = (home - pos).normalized()
				cr["wander_timer"] = 1.2
			elif float(cr["wander_timer"]) <= 0.0:
				cr["wander_dir"] = Vector2.RIGHT.rotated(randf_range(0.0, TAU))
				cr["wander_timer"] = randf_range(1.1, 2.8)
			move_vec = Vector2(cr["wander_dir"]) * (float(cr["speed"]) * 0.40)

		# Apply knockback decay + movement with wall collision
		vel = vel.lerp(Vector2.ZERO, clampf(delta * 8.0, 0.0, 1.0))
		var step_v := (move_vec + vel) * delta
		var cand_x := pos + Vector2(step_v.x, 0.0)
		if can_walk_cb.call(cand_x):
			pos = cand_x
		var cand_y := pos + Vector2(0.0, step_v.y)
		if can_walk_cb.call(cand_y):
			pos = cand_y

		# Active Powered Shield Dome Repulsion Barrier (0.5s cooldown per creature so domes repel instead of 720-DPS boss melting!)
		cr["dome_hit_cd"] = maxf(0.0, float(cr.get("dome_hit_cd", 0.0)) - delta)
		for dm in shield_domes:
			var dc: Vector2 = dm["pos"]
			var dr: float = float(dm["radius"])
			var dist_d := pos.distance_to(dc)
			if dist_d < dr + 10.0:
				var push := (pos - dc).normalized()
				if push.length_squared() < 0.01:
					push = Vector2.UP
				var repelled := dc + push * (dr + 18.0)
				if can_walk_cb.call(repelled):
					pos = repelled
				vel = push * 165.0
				if float(cr.get("dome_hit_cd", 0.0)) <= 0.0:
					cr["dome_hit_cd"] = 0.50
					var dome_dmg := 6.0 if bool(cr.get("is_boss", false)) else 12.0
					cr["hp"] = maxf(0.0, float(cr["hp"]) - dome_dmg)
					cr["hit_flash"] = 0.20
					if on_fx.is_valid():
						on_fx.call(pos, Color(0.32, 0.92, 1.0), 8, "⛨ REPEL!")
					if float(cr["hp"]) <= 0.0:
						_kill_creature(cr, on_fx, on_fauna_killed)

		cr["pos"] = pos
		cr["vel"] = vel
		var spd_len := move_vec.length()
		var spd_ratio := spd_len / maxf(1.0, float(cr["speed"]))
		cr["move_speed_ratio"] = spd_ratio
		if spd_len > 4.0:
			cr["anim_phase"] = float(cr["anim_phase"]) + delta * 8.5
			cr["stride_phase"] = float(cr.get("stride_phase", 0.0)) + delta * (7.5 + spd_ratio * 5.5)

	# Room-Host broadcasts authoritative fauna state every 0.15s (~6.5 Hz) when co-op peers are present!
	if am_host and not NetworkClient.room_peers.is_empty():
		_sync_broadcast_timer += delta
		if _sync_broadcast_timer >= 0.15:
			_sync_broadcast_timer = 0.0
			var sync_list: Array = []
			for cr in creatures:
				var entry := {
					"id": String(cr["id"]),
					"x": roundf(float(cr["pos"].x)),
					"y": roundf(float(cr["pos"].y)),
					"hp": roundf(float(cr["hp"])),
					"a": 1 if bool(cr["alive"]) else 0,
				}
				if bool(cr.get("is_boss", false)):
					entry["st"] = String(cr.get("boss_state", "patrol"))
					entry["pf"] = snappedf(float(cr.get("plate_flare", 0.0)), 0.05)
					entry["tw"] = snappedf(float(cr.get("tail_whip", 0.0)), 0.05)
					entry["fx"] = float(cr.get("facing_x", 1.0))
				sync_list.append(entry)
			NetworkClient.send_room_event("fauna_sync", {"list": sync_list})

	# Step Projectiles (wall hits, friendly hits on fauna, hostile hits on astronaut!)
	var next_projs: Array[Dictionary] = []
	for pr in projectiles:
		var life := float(pr["life"]) - delta
		if life <= 0.0:
			continue
		var ppos: Vector2 = pr["pos"]
		var pvel: Vector2 = pr["vel"]
		var npos := ppos + pvel * delta
		if not can_walk_cb.call(npos):
			if on_fx.is_valid():
				on_fx.call(ppos, pr["color"], 3, "")
			continue

		var hit := false
		if bool(pr["friendly"]):
			var dmg := float(pr["dmg"])
			if dmg > 0.0:
				for cr in creatures:
					if not bool(cr["alive"]):
						continue
					var hit_r := 36.0 if bool(cr.get("is_boss", false)) else 20.0
					if npos.distance_to(Vector2(cr["pos"])) <= hit_r:
						cr["hp"] = maxf(0.0, float(cr["hp"]) - dmg)
						cr["hit_flash"] = 0.16
						var kb_scale := 0.16 if bool(cr.get("is_boss", false)) else 1.0
						cr["vel"] = Vector2(cr["vel"]) + pvel.normalized() * float(pr["knockback"]) * kb_scale
						SynthAudio.play("fauna_hit", -9.0, randf_range(0.90, 1.15))
						if on_fx.is_valid():
							on_fx.call(npos, pr["color"], 6, "-%d" % int(roundf(dmg)))
						NetworkClient.send_room_event("fauna_hit", {"id": String(cr["id"]), "dmg": dmg})
						if float(cr["hp"]) <= 0.0:
							_kill_creature(cr, on_fx, on_fauna_killed)
						hit = true
						break
		else:
			# Hostile spitter/guardian bolt blocked by active Shield Domes OR hits astronaut!
			var blocked_by_dome := false
			for dm in shield_domes:
				if npos.distance_to(Vector2(dm["pos"])) <= float(dm["radius"]):
					blocked_by_dome = true
					if on_fx.is_valid():
						on_fx.call(npos, Color(0.32, 0.92, 1.0), 6, "⛨ BLOCKED")
					break
			if blocked_by_dome:
				hit = true
			elif npos.distance_to(astronaut_pos) <= 18.0:
				_damage_player(float(pr["dmg"]), pvel.normalized(), on_fx, on_player_hit, on_player_downed, astronaut_pos)
				hit = true

		if not hit:
			pr["pos"] = npos
			pr["life"] = life
			next_projs.append(pr)
	projectiles = next_projs


func _kill_creature(cr: Dictionary, on_fx: Callable, on_fauna_killed: Callable, from_remote: bool = false) -> void:
	cr["alive"] = false
	NetworkClient.send_room_event("fauna_kill", {"id": String(cr["id"]), "name": String(cr["name"])})
	var lcr := int(cr.get("loot_credits", 24))
	var lore := String(cr.get("loot_ore", "iron"))
	var lamt := int(cr.get("loot_ore_amt", 1))
	if not from_remote:
		UniverseState.credits += lcr
		var added := UniverseState.add_ore(lore, lamt)
		UniverseState.mark_dirty()
		SynthAudio.play("fauna_defeat", -6.0)
		var sym := String(GameCatalog.ORES.get(lore, {}).get("symbol", "Ore"))
		var txt := "+%d Cr +%d %s" % [lcr, added, sym] if added > 0 else "+%d Cr" % lcr
		if String(cr.get("archetype", "")) == "toxic_hulk":
			var lid := String(cr.get("lair_id", ""))
			if lid != "":
				UniverseState.mark_planet_boss_slain(UniverseState.current_gx, UniverseState.current_gy, UniverseState.landed_body_index, lid)
			var frag := UniverseState.grant_capship_blueprint_fragment()
			var f_cnt := int(frag["fragments"])
			var f_need := int(frag["needed"])
			var extra_drops := ""
			if CharterDomain.roll_drop(UniverseState, "toxic_hulk_quantum_core", 0.0, true):
				UniverseState.add_ship_item("quantum_core", 1)
				extra_drops += " +1 ◈ Q-CORE"
			if CharterDomain.roll_drop(UniverseState, "toxic_hulk_sovereign_core", 0.0, false):
				UniverseState.add_ship_item("sovereign_core", 1)
				extra_drops += " +1 ✦ S-CORE"
			UniverseState.record_charter_step("slay_toxic_hulk")
			var frag_tag := " • CAPSHIP BP COMPLETE!" if bool(frag["just_completed"]) else (" • CAPSHIP BP %d/%d!" % [mini(f_cnt, f_need), f_need])
			txt = "☠ TOXIC HULK SLAIN! " + txt + extra_drops + frag_tag
			SynthAudio.play("salvage_claim", -3.0)
			if on_fx.is_valid():
				on_fx.call(Vector2(cr["pos"]), Color(0.56, 1.0, 0.22), 28, txt)
		elif on_fx.is_valid():
			on_fx.call(Vector2(cr["pos"]), cr["tint"], 14, txt)
		if on_fauna_killed.is_valid():
			on_fauna_killed.call(cr, txt)
	else:
		SynthAudio.play("fauna_defeat", -9.0)
		if on_fx.is_valid():
			on_fx.call(Vector2(cr["pos"]), cr["tint"], 12, "DEFEATED")


func apply_hazard_damage(dmg: float, push_dir: Vector2, on_fx: Callable, on_player_hit: Callable, on_player_downed: Callable, astronaut_pos: Vector2) -> void:
	_damage_player(dmg, push_dir, on_fx, on_player_hit, on_player_downed, astronaut_pos)


func _damage_player(dmg: float, push_dir: Vector2, on_fx: Callable, on_player_hit: Callable, on_player_downed: Callable, astronaut_pos: Vector2) -> void:
	var s_cfg := GameCatalog.ONFOOT_SUIT
	shield_regen_timer = float(s_cfg.get("shield_regen_delay", 3.4))
	suit_hit_flash = 0.24
	var rem := dmg
	if suit_shield > 0.0:
		var absorbed := minf(suit_shield, rem)
		suit_shield -= absorbed
		rem -= absorbed
	if rem > 0.0:
		suit_hp = maxf(0.0, suit_hp - rem)
	SynthAudio.play("shield_hit" if rem <= 0.0 else "impact_thud", -7.0)
	if on_fx.is_valid():
		var col := Color(0.35, 0.88, 1.0) if rem <= 0.0 else Color(1.0, 0.34, 0.28)
		on_fx.call(astronaut_pos, col, 8, "-%d SHD" % int(roundf(dmg)) if rem <= 0.0 else "-%d HP!" % int(roundf(rem)))
	if on_player_hit.is_valid():
		on_player_hit.call(dmg, push_dir)
	if suit_hp <= 0.0:
		suit_hp = suit_max_hp
		suit_shield = suit_max_shield
		if on_player_downed.is_valid():
			on_player_downed.call()


func draw_combat(canvas: CanvasItem, cull_rect: Rect2, font: Font, anim_t: float) -> void:
	# 1. Expanding Bio-Scan Sonar Ring
	if scan_ring_t > 0.0:
		var max_r := float(GameCatalog.BIO_SCANNER.get("radius", 470.0))
		var cur_r := scan_ring_t * max_r
		var a := (1.0 - scan_ring_t) * 0.85
		canvas.draw_arc(scan_ring_origin, cur_r, 0.0, TAU, 48, Color(0.28, 0.96, 0.82, a), 3.0, true)
		canvas.draw_arc(scan_ring_origin, maxf(4.0, cur_r - 12.0), 0.0, TAU, 40, Color(0.36, 0.92, 1.0, a * 0.45), 1.5, true)

	# 2. Wild Fauna Creatures (depth-sorted, 2-frame animated 3/4 pixel sprites!)
	var pulse := 0.5 + 0.5 * sin(anim_t * 6.0)
	for cr in creatures:
		if not bool(cr["alive"]):
			continue
		var pos: Vector2 = cr["pos"]
		if not cull_rect.has_point(pos):
			continue
		var arch := String(cr["archetype"])
		if arch == "toxic_hulk":
			if scan_reveal_timer > 0.0:
				canvas.draw_arc(pos, 52.0, 0.0, TAU, 28, Color(0.45, 1.0, 0.28, 0.60 + pulse * 0.25), 2.0, true)
			ToxicHulkRigScript.draw_hulk(canvas, cr, anim_t, font)
			continue
		var frames: Array = fauna_sprites.get(arch, [])
		var fidx := int(floor(float(cr["anim_phase"]))) % maxi(1, frames.size())
		var sz := Vector2(28.0, 28.0) if bool(cr.get("is_broodling", false)) else (Vector2(44.0, 44.0) if bool(cr.get("elite", false)) else Vector2(36.0, 36.0))
		var tint: Color = Color.WHITE if float(cr["hit_flash"]) > 0.0 else (cr["tint"] as Color)
		# Crisp Charger & Spitter Windup Telegraphs!
		var ch_wu_d := float(cr.get("telegraph_timer", 0.0))
		if ch_wu_d > 0.0:
			var cdir: Vector2 = Vector2(cr.get("charge_dir", Vector2.RIGHT)).normalized()
			var cperp := Vector2(-cdir.y, cdir.x)
			var lane_end := pos + cdir * 135.0
			canvas.draw_line(pos, lane_end, Color(1.0, 0.30, 0.22, 0.45 + pulse * 0.45), 4.0, true)
			canvas.draw_colored_polygon(PackedVector2Array([
				lane_end + cdir * 10.0,
				lane_end - cdir * 6.0 + cperp * 8.0,
				lane_end - cdir * 6.0 - cperp * 8.0,
			]), Color(1.0, 0.42, 0.24, 0.90))
		var sp_wu_d := float(cr.get("spit_windup", 0.0))
		if sp_wu_d > 0.0:
			var sp_prog := 1.0 - clampf(sp_wu_d / 0.36, 0.0, 1.0)
			var scol := (cr["tint"] as Color).lightened(0.35)
			canvas.draw_arc(pos, 14.0 + sp_prog * 14.0, 0.0, TAU, 18, Color(scol.r, scol.g, scol.b, 0.90), 2.2, true)
			canvas.draw_circle(pos, 5.0 + sp_prog * 5.0, Color(1.0, 0.96, 0.72, 0.65))
		if scan_reveal_timer > 0.0:
			canvas.draw_arc(pos, sz.x * 0.52, 0.0, TAU, 20, Color(0.28, 0.96, 0.80, 0.55 + pulse * 0.25), 1.6, true)
		if not frames.is_empty():
			var tex: Texture2D = frames[fidx]
			canvas.draw_texture_rect(tex, Rect2(pos - sz * 0.5, sz), false, tint)
		else:
			canvas.draw_circle(pos, 12.0, tint)
		# Show sleek HP bar when damaged, elite, or Bio-Scanned
		var hp := float(cr["hp"])
		var mhp := maxf(1.0, float(cr["max_hp"]))
		if hp < mhp or scan_reveal_timer > 0.0 or bool(cr.get("elite", false)):
			var bw := 32.0
			var bx := pos.x - bw * 0.5
			var by := pos.y - sz.y * 0.58
			canvas.draw_rect(Rect2(bx, by, bw, 4.0), Color(0.06, 0.08, 0.12, 0.88))
			canvas.draw_rect(Rect2(bx, by, bw * clampf(hp / mhp, 0.0, 1.0), 4.0), Color(1.0, 0.34, 0.28) if hp / mhp < 0.38 else Color(1.0, 0.72, 0.26))
			if font != null and (scan_reveal_timer > 0.0 or bool(cr.get("elite", false))):
				var lbl := ("★ " if bool(cr.get("elite", false)) else "") + String(cr["name"]).to_upper()
				canvas.draw_string(font, Vector2(pos.x - 36.0, by - 4.0), lbl, HORIZONTAL_ALIGNMENT_LEFT, -1, 8, Color(0.95, 0.86, 0.68, 0.90))

	# 3. Blaster, Scatter, Turret & Bio-Spitter Projectiles
	for pr in projectiles:
		var pos: Vector2 = pr["pos"]
		if not cull_rect.has_point(pos):
			continue
		var col: Color = pr["color"]
		var vel: Vector2 = pr["vel"]
		var tail := pos - vel.normalized() * 11.0
		canvas.draw_line(tail, pos, Color(col.r, col.g, col.b, 0.55), 3.6, true)
		canvas.draw_circle(pos, float(pr.get("radius", 4.0)), col.lightened(0.35))
		canvas.draw_circle(pos, float(pr.get("radius", 4.0)) * 2.1, Color(col.r, col.g, col.b, 0.22))


func count_alive() -> int:
	var n := 0
	for cr in creatures:
		if bool(cr["alive"]):
			n += 1
	return n
