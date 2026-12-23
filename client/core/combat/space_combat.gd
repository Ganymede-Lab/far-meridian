class_name SpaceCombat
extends RefCounted
## Milestone 8.2 — Orbital Ship Weaponry (Pulse Laser, Kinetic Railgun, Seeker Torpedoes,
## Point-Defense Turrets), Rechargeable Ship Energy Shields, Verlet Spring Tow-Cable,
## Physicalized Wrecks & Lootable Cargo Pods, and Momentum Collision Solver!

const StationRenderer := preload("res://scenes/solar_system/station_renderer.gd")

var active_weapon: String = "pulse_laser"
var weapon_cooldown: float = 0.0
var pd_cooldown: float = 0.0
var ship_shield: float = 70.0
var ship_max_shield: float = 70.0
var shield_regen_timer: float = 0.0
var shield_flash: float = 0.0
var weapon_safety_override: bool = false

# Verlet projectiles: {pos, vel, dmg, shield_mult, hull_mult, life, max_life, color, friendly, guided, interceptable, turn_rate, knockback, weapon, target_id, trail}
var projectiles: Array[Dictionary] = []
var pd_tracers: Array[Dictionary] = [] # {from, to, life}
var cargo_pods: Array[Dictionary] = [] # {id, pos, vel, iron, titanium, crystal, credits, label, life}
var combat_drones: Array[Dictionary] = [] # {id, name, pos, vel, anchor_body, orbit_r, orbit_ang, hp, max_hp, shield, max_shield, cd, hit_flash, aggro, alive, is_missile_drone}
var _enemy_sync_timer: float = 0.0
var _killed_enemy_ids: Dictionary = {} # enemy_id -> true (prevents stale WS sync resurrection & double boss rewards!)
var _was_combat_host: bool = true

# Verlet Spring Tow-Cable State
var tow_active: bool = false
var tow_target_kind: String = "" # "pod" | "asteroid"
var tow_target_id: String = ""
var tow_anchor_pos: Vector2 = Vector2.ZERO


func sync_for_ship(ship_class: String, reset_full: bool = true) -> void:
	var spec: Dictionary = GameCatalog.SHIPS.get(ship_class, GameCatalog.SHIPS.get("explorer", {}))
	var base_sh := float(spec.get("shield_cap", 70.0))
	if ship_class == "capship":
		base_sh += float(UniverseState.get_capship_module_bonuses().get("shield_bonus", 0.0))
	elif ship_class == "carrier":
		base_sh += float(UniverseState.get_carrier_module_bonuses().get("shield_bonus", 0.0))
	var bp_sh_mult := float(UniverseState.get_alien_blueprint_bonuses().get("shield_mult", 1.0))
	ship_max_shield = base_sh * bp_sh_mult
	if reset_full or ship_shield > ship_max_shield:
		ship_shield = ship_max_shield
	shield_regen_timer = 0.0
	shield_flash = 0.0


func reset_sector() -> void:
	projectiles.clear()
	pd_tracers.clear()
	cargo_pods.clear()
	combat_drones.clear()
	release_tow()
	weapon_cooldown = 0.0
	pd_cooldown = 0.0
	shield_flash = 0.0
	_enemy_sync_timer = 0.0
	_killed_enemy_ids.clear()
	_was_combat_host = true


func is_combat_host() -> bool:
	if not NetworkClient.ws_connected or NetworkClient.room_peers.is_empty():
		return true
	var my_seq: int = NetworkClient.self_host_seq
	var my_id := String(UniverseState.session_id)
	for pid in NetworkClient.room_peers.keys():
		var peer: Dictionary = NetworkClient.room_peers[pid]
		var pseq: int = int(peer.get("host_seq", 0))
		if my_seq > 0 and pseq > 0:
			if pseq < my_seq:
				return false
		elif String(pid) < my_id:
			return false
	return true


func get_combat_intensity() -> Dictionary:
	var any_aggro := false
	var boss_aggro := false
	for dr in combat_drones:
		if not bool(dr.get("alive", false)):
			continue
		if bool(dr.get("aggro", false)):
			any_aggro = true
			if bool(dr.get("is_boss", false)):
				boss_aggro = true
				break
	return {"intensity": 1.0 if boss_aggro else (0.72 if any_aggro else 0.0), "is_boss": boss_aggro}


func apply_remote_enemy_sync(data: Dictionary) -> void:
	if is_combat_host():
		return
	var raw_list = data.get("list", [])
	if not (raw_list is Array):
		return
	var by_id: Dictionary = {}
	for dr in combat_drones:
		by_id[String(dr["id"])] = dr
	for item in raw_list:
		if not (item is Dictionary):
			continue
		var eid := String(item.get("id", ""))
		if not by_id.has(eid) or _killed_enemy_ids.has(eid):
			continue
		var dr: Dictionary = by_id[eid]
		dr["sync_target_pos"] = Vector2(float(item.get("x", 0.0)), float(item.get("y", 0.0)))
		dr["vel"] = Vector2(float(item.get("vx", 0.0)), float(item.get("vy", 0.0)))
		dr["sync_target_ang"] = float(item.get("ang", float(dr.get("angle", 0.0))))
		dr["hp"] = clampf(float(item.get("hp", dr["hp"])), 0.0, float(dr["max_hp"]))
		dr["shield"] = clampf(float(item.get("sh", dr["shield"])), 0.0, float(dr["max_shield"]))
		dr["alive"] = int(item.get("a", 1)) == 1
		dr["aggro"] = int(item.get("ag", 0)) == 1


func apply_remote_enemy_hit(data: Dictionary, local_ship_pos: Vector2, on_fx: Callable, on_toast: Callable) -> void:
	var eid := String(data.get("id", ""))
	var raw_dmg := clampf(float(data.get("dmg", 0.0)), 0.0, 600.0)
	if eid == "" or raw_dmg <= 0.0 or _killed_enemy_ids.has(eid):
		return
	var sh_m := clampf(float(data.get("shield_mult", 1.0)), 0.1, 3.0)
	var hu_m := clampf(float(data.get("hull_mult", 1.0)), 0.1, 3.0)
	var kb := Vector2(float(data.get("kx", 0.0)), float(data.get("ky", 0.0)))
	for dr in combat_drones:
		if String(dr["id"]) != eid or not bool(dr["alive"]):
			continue
		dr["aggro"] = true
		dr["hit_flash"] = 0.16
		var rem := raw_dmg
		if float(dr["shield"]) > 0.0:
			var sd := rem * sh_m
			var abs_s := minf(float(dr["shield"]), sd)
			dr["shield"] = float(dr["shield"]) - abs_s
			rem = maxf(0.0, rem - abs_s / maxf(0.2, sh_m))
		if rem > 0.0:
			dr["hp"] = maxf(0.0, float(dr["hp"]) - rem * hu_m)
		dr["vel"] = (dr["vel"] as Vector2) + kb
		if on_fx.is_valid():
			on_fx.call(dr["pos"], Color(1.0, 0.82, 0.36), 5, 55.0, "-%d" % int(roundf(raw_dmg)))
		if float(dr["hp"]) <= 0.0:
			_handle_enemy_destroyed(dr, false, local_ship_pos, on_fx, on_toast)
		break


func apply_remote_enemy_kill(data: Dictionary, local_ship_pos: Vector2, on_fx: Callable, on_toast: Callable) -> void:
	var eid := String(data.get("id", ""))
	if eid == "" or _killed_enemy_ids.has(eid):
		return
	for dr in combat_drones:
		if String(dr["id"]) == eid:
			if bool(dr["alive"]):
				dr["hp"] = 0.0
				_handle_enemy_destroyed(dr, false, local_ship_pos, on_fx, on_toast)
			break


func spawn_remote_enemy_shot(data: Dictionary, listener_pos: Vector2) -> void:
	var origin := Vector2(float(data.get("ox", 0.0)), float(data.get("oy", 0.0)))
	var vel := Vector2(float(data.get("vx", 0.0)), float(data.get("vy", 0.0)))
	var use_m := bool(data.get("guided", false))
	var tgt_pid := String(data.get("target_pid", ""))
	projectiles.append({
		"pos": origin,
		"vel": vel,
		"dmg": clampf(float(data.get("dmg", 22.0 if use_m else 11.0)), 1.0, 60.0),
		"shield_mult": 1.0,
		"hull_mult": 1.0,
		"life": 2.4 if use_m else 1.5,
		"max_life": 2.4 if use_m else 1.5,
		"color": Color(1.0, 0.42, 0.22) if use_m else Color(1.0, 0.34, 0.44),
		"friendly": false,
		"guided": use_m,
		"interceptable": use_m,
		"turn_rate": 2.6,
		"knockback": 35.0 if use_m else 10.0,
		"weapon": String(data.get("weapon", "seeker_missile" if use_m else "pulse_laser")),
		"target_id": tgt_pid if tgt_pid != "" else "player",
		"trail": PackedVector2Array([origin]),
	})
	var d := origin.distance_to(listener_pos)
	if d < 1400.0:
		var atten := lerpf(-10.0, -24.0, clampf(d / 1400.0, 0.0, 1.0))
		SynthAudio.play("missile_launch" if use_m else "blaster_shot", atten, 0.86)


func _handle_enemy_destroyed(dr: Dictionary, is_local_killer: bool, local_ship_pos: Vector2, on_fx: Callable, on_toast: Callable) -> void:
	var eid := String(dr.get("id", ""))
	if eid != "" and _killed_enemy_ids.has(eid):
		return
	if eid != "":
		_killed_enemy_ids[eid] = true
	dr["alive"] = false
	var is_boss := bool(dr.get("is_boss", false))
	var b_cr := int(dr["bounty_cr"])
	var near_kill := is_local_killer or (local_ship_pos != Vector2.INF and (dr["pos"] as Vector2).distance_to(local_ship_pos) < 2800.0)
	SynthAudio.play("fauna_defeat", -4.0 if is_boss else -5.0, 0.70 if is_boss else 0.85)
	if on_fx.is_valid():
		on_fx.call(dr["pos"], dr.get("faction_color", Color(1.0, 0.65, 0.24)), 28 if is_boss else 18, 165.0 if is_boss else 125.0, "FRIGATE DESTROYED!" if is_boss else "DESTROYED!")
	spawn_cargo_pod(dr["pos"], (dr["vel"] as Vector2) * 0.35, 18 if is_boss else 6, 12 if is_boss else 4, 6 if is_boss else 1, b_cr, "%s WRECK" % String(dr["name"]))
	if is_local_killer:
		NetworkClient.send_room_event("space_enemy_kill", {
			"id": String(dr["id"]),
			"x": (dr["pos"] as Vector2).x,
			"y": (dr["pos"] as Vector2).y,
			"is_boss": is_boss,
			"name": String(dr["name"]),
		})
	if not near_kill:
		return
	NetworkClient.commend_player_standing(12 if is_boss else 4)
	UniverseState.record_charter_step("defeat_space_enemy")
	var drop_summary := ""
	if is_boss:
		if eid != "":
			UniverseState.slain_sector_bosses[eid] = UniverseState.get_universal_time()
			UniverseState.mark_dirty()
		UniverseState.record_charter_step("defeat_alien_boss")
		var q_qty := int(GameCatalog.DROP_RATES.get("alien_boss_quantum_core_qty", 2))
		if q_qty > 0:
			UniverseState.add_ship_item("quantum_core", q_qty)
			drop_summary += " +%d ◈ Q-CORE" % q_qty
		if CharterDomain.roll_drop(UniverseState, "alien_boss_sovereign_core", 0.0, false):
			UniverseState.add_ship_item("sovereign_core", 1)
			drop_summary += " +1 ✦ S-CORE"
		if CharterDomain.roll_drop(UniverseState, "alien_boss_capship_bp", 0.0, false):
			var bf := UniverseState.grant_capship_blueprint_fragment()
			drop_summary += " • CAPSHIP BP %d/%d" % [int(bf["fragments"]), int(bf["needed"])]
		if String(dr.get("blueprint_id", "")) != "":
			UniverseState.unlock_alien_blueprint(String(dr["blueprint_id"]), String(dr.get("blueprint_name", "Alien Tech")))
	elif is_local_killer and CharterDomain.roll_drop(UniverseState, "alien_drone_quantum_core", 0.0, false):
		UniverseState.add_ship_item("quantum_core", 1)
		drop_summary += " +1 ◈ Q-CORE"
	if on_toast.is_valid():
		var verb := "★ DESTROYED" if is_local_killer else "★ CO-OP ASSIST:"
		on_toast.call("%s %s (+%d STANDING)%s — SCOOP OR TOW [T] ITS SALVAGE POD!" % [verb, String(dr["name"]), 12 if is_boss else 4, drop_summary])


func get_weapon_def(wkey: String = "") -> Dictionary:
	var k := active_weapon if wkey == "" else wkey
	return GameCatalog.SHIP_WEAPONS.get(k, {
		"name": "Twin Pulse Laser",
		"short": "LASER",
		"damage": 16.0,
		"shield_mult": 1.35,
		"hull_mult": 0.85,
		"speed": 760.0,
		"cooldown": 0.22,
		"range": 620.0,
		"heat": 3.5,
		"recoil": 4.0,
		"knockback": 18.0,
		"guided": false,
		"interceptable": false,
		"color": Color(0.27, 0.93, 1.0),
	})


func cycle_weapon(dir: int = 1) -> String:
	var order: Array = GameCatalog.SHIP_WEAPON_ORDER
	if order.is_empty():
		return active_weapon
	var idx := order.find(active_weapon)
	var nxt := 0 if idx < 0 else posmod(idx + dir, order.size())
	active_weapon = String(order[nxt])
	return active_weapon


func spawn_sector_drones(universe_seed: int, gx: int, gy: int, bodies: Array, sim_time: float) -> void:
	combat_drones.clear()
	if bodies.size() < 2:
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = UniverseGenerator.hash_coords(universe_seed, gx, gy, 82107)
	var dist_ly := Vector2(float(gx), float(gy)).length()
	var fac: Dictionary = UniverseState.get_sector_faction(gx, gy)
	var has_fac := bool(fac.get("present", false))
	var fac_col: Color = fac.get("color", Color(1.0, 0.45, 0.28)) if has_fac else Color(1.0, 0.48, 0.30)
	var count := 2 if dist_ly <= 2.5 else (4 if dist_ly <= 5.5 else 5)
	for i in range(count):
		var bi := clampi(1 + (i % (bodies.size() - 1)), 1, bodies.size() - 1)
		var b: Dictionary = bodies[bi]
		var orb_r := float(b.get("radius", 120.0)) * rng.randf_range(2.6, 3.9)
		var ang := rng.randf_range(0.0, TAU)
		var bpos := UniverseGenerator.get_body_position(bodies, bi, sim_time)
		var pos := bpos + Vector2(cos(ang), sin(ang)) * orb_r
		var heavy := (i % 3 == 2)
		var max_hp := (95.0 if heavy else 58.0) * (1.0 + minf(0.8, dist_ly * 0.08))
		var max_sh := (60.0 if heavy else 36.0) * (1.0 + minf(0.8, dist_ly * 0.08))
		var dname := String(fac.get("drone_name", "ALIEN RAIDER")) if has_fac else ("ROGUE INTERCEPTOR" if heavy else "OUTLAW DRONE")
		combat_drones.append({
			"id": "drone_%d_%d_%d" % [gx, gy, i],
			"name": dname,
			"pos": pos,
			"vel": Vector2.ZERO,
			"angle": ang + PI * 0.5,
			"sprite_key": ("%s_raider" % String(fac.get("id", ""))) if has_fac else ("rogue_interceptor" if heavy else "drone_raider"),
			"anchor_body": bi,
			"orbit_r": orb_r,
			"orbit_ang": ang,
			"hp": max_hp,
			"max_hp": max_hp,
			"shield": max_sh,
			"max_shield": max_sh,
			"cd": rng.randf_range(0.6, 1.4),
			"hit_flash": 0.0,
			"aggro": false,
			"alive": true,
			"is_missile_drone": heavy or (has_fac and String(fac.get("boss_weapon", "")) == "seeker_missile"),
			"is_boss": false,
			"faction_id": String(fac.get("id", "")) if has_fac else "",
			"faction_color": fac_col,
			"blueprint_id": "",
			"blueprint_name": "",
			"bounty_cr": int(roundf((95.0 if heavy else 50.0) * (1.0 + dist_ly * 0.14))),
		})
	# Milestone 8.3: Deep-Frontier Alien Faction Command Frigate / Stronghold Boss (45-min respawn cooldown!)
	var boss_id_chk := "boss_%d_%d_%s" % [gx, gy, String(fac.get("id", "alien"))]
	var boss_slain_at := float(UniverseState.slain_sector_bosses.get(boss_id_chk, 0.0))
	var boss_on_cd := boss_slain_at > 0.0 and (UniverseState.get_universal_time() - boss_slain_at) < 2700.0
	if has_fac and not boss_on_cd:
		var boss_bi := bodies.size() - 1
		var bb: Dictionary = bodies[boss_bi]
		var b_orb := float(bb.get("radius", 120.0)) * 3.4
		var b_ang := rng.randf_range(0.0, TAU)
		var b_pos := UniverseGenerator.get_body_position(bodies, boss_bi, sim_time) + Vector2(cos(b_ang), sin(b_ang)) * b_orb
		var d_lv := float(fac.get("danger_level", 1))
		var boss_hp := 240.0 + d_lv * 55.0
		var boss_sh := 170.0 + d_lv * 45.0
		combat_drones.append({
			"id": "boss_%d_%d_%s" % [gx, gy, String(fac.get("id", "alien"))],
			"name": "★ %s" % String(fac.get("boss_name", "ALIEN COMMAND FRIGATE")),
			"pos": b_pos,
			"vel": Vector2.ZERO,
			"angle": b_ang + PI * 0.5,
			"sprite_key": "%s_boss" % String(fac.get("id", "alien")),
			"anchor_body": boss_bi,
			"orbit_r": b_orb,
			"orbit_ang": b_ang,
			"hp": boss_hp,
			"max_hp": boss_hp,
			"shield": boss_sh,
			"max_shield": boss_sh,
			"cd": 1.1,
			"hit_flash": 0.0,
			"aggro": false,
			"alive": true,
			"is_missile_drone": String(fac.get("boss_weapon", "")) == "seeker_missile",
			"is_boss": true,
			"faction_id": String(fac.get("id", "")),
			"faction_color": fac_col,
			"blueprint_id": String(fac.get("blueprint_id", "")),
			"blueprint_name": String(fac.get("blueprint_name", "")),
			"bounty_cr": int(roundf(280.0 + d_lv * 95.0)),
		})

	# Living NPC Faction PvE Patrol Escorts (resource-rich salvage & faction sector presence!)
	var npc_fac: Dictionary = UniverseState.get_sector_npc_faction(gx, gy)
	if not npc_fac.is_empty():
		var nfid := String(npc_fac.get("faction_id", ""))
		var fdef: Dictionary = GameCatalog.NPC_FACTIONS.get(nfid, {})
		var p_cnt := clampi(int(fdef.get("patrol_count", 2)), 1, 4)
		var p_name := String(fdef.get("patrol_name", "NPC Patrol"))
		var p_col_raw = fdef.get("color", npc_fac.get("color", Color(0.22, 0.96, 0.72)))
		var p_col: Color = p_col_raw if p_col_raw is Color else Color.from_string(String(p_col_raw), Color(0.22, 0.96, 0.72))
		var is_hostile_npc := String(npc_fac.get("disposition", "neutral")) == "hostile"
		var anchor_bi := clampi(int(npc_fac.get("body_index", 1)), 1, bodies.size() - 1)
		var ab: Dictionary = bodies[anchor_bi]
		for pi in range(p_cnt):
			var p_orb := float(ab.get("radius", 120.0)) * (2.9 + float(pi) * 0.55)
			var p_ang := float(pi) * (TAU / float(p_cnt)) + 0.4
			var p_pos := UniverseGenerator.get_body_position(bodies, anchor_bi, sim_time) + Vector2(cos(p_ang), sin(p_ang)) * p_orb
			combat_drones.append({
				"id": "npc_patrol_%s_%d_%d_%d" % [nfid, gx, gy, pi],
				"name": "%s [%s]" % [p_name.to_upper(), String(npc_fac.get("short_name", "NPC"))],
				"pos": p_pos,
				"vel": Vector2.ZERO,
				"angle": p_ang + PI * 0.5,
				"sprite_key": "rogue_interceptor" if is_hostile_npc else "drone_raider",
				"anchor_body": anchor_bi,
				"orbit_r": p_orb,
				"orbit_ang": p_ang,
				"hp": 115.0 if is_hostile_npc else 82.0,
				"max_hp": 115.0 if is_hostile_npc else 82.0,
				"shield": 78.0 if is_hostile_npc else 54.0,
				"max_shield": 78.0 if is_hostile_npc else 54.0,
				"cd": 0.9,
				"hit_flash": 0.0,
				"aggro": is_hostile_npc,
				"alive": true,
				"is_missile_drone": is_hostile_npc,
				"is_boss": false,
				"faction_id": nfid,
				"faction_color": p_col,
				"blueprint_id": "",
				"blueprint_name": "",
				"bounty_cr": 140 if is_hostile_npc else 85,
			})


func release_tow() -> void:
	tow_active = false
	tow_target_kind = ""
	tow_target_id = ""
	tow_anchor_pos = Vector2.ZERO


func toggle_tow_cable(ship_particle: VerletParticle, asteroids: Array, sim_time: float, on_fx: Callable) -> Dictionary:
	if tow_active:
		release_tow()
		SynthAudio.play("ui_click", -7.0)
		return {"attached": false, "label": ""}
	var max_r := float(GameCatalog.SHIP_WEAPONS_CFG.get("tow_cable", {}).get("max_attach_range", 210.0))
	var best_d := max_r
	var best_kind := ""
	var best_id := ""
	var best_label := ""
	var best_pos := Vector2.ZERO

	for pod in cargo_pods:
		var ppos: Vector2 = pod["pos"]
		var d := ship_particle.position.distance_to(ppos)
		if d < best_d:
			best_d = d
			best_kind = "pod"
			best_id = String(pod["id"])
			best_label = String(pod.get("label", "CARGO POD"))
			best_pos = ppos

	if best_kind == "":
		for ast in asteroids:
			if bool(ast.get("mined", false)):
				continue
			var apos := UniverseGenerator.get_asteroid_position(ast, sim_time)
			var d := ship_particle.position.distance_to(apos)
			if d < best_d:
				best_d = d
				best_kind = "asteroid"
				best_id = String(ast["id"])
				best_label = "ASTEROID %s" % String(ast.get("ore_type", "ORE")).to_upper()
				best_pos = apos

	if best_kind == "":
		return {"attached": false, "label": ""}

	tow_active = true
	tow_target_kind = best_kind
	tow_target_id = best_id
	tow_anchor_pos = best_pos
	SynthAudio.play("dock_lock", -6.0, 1.18)
	if on_fx.is_valid():
		on_fx.call(best_pos, Color(0.35, 0.96, 0.78), 8, 65.0, "⛓ TOW LOCKED")
	return {"attached": true, "label": best_label}


func spawn_cargo_pod(pos: Vector2, vel: Vector2, fe: int, ti: int, cry: int, cr: int, label: String = "SALVAGE POD") -> Dictionary:
	var pod := {
		"id": "pod_%d_%d" % [Time.get_ticks_msec(), randi() % 9999],
		"pos": pos,
		"vel": vel,
		"iron": fe,
		"titanium": ti,
		"crystal": cry,
		"credits": cr,
		"label": label,
		"life": 180.0,
	}
	cargo_pods.append(pod)
	return pod


func fire_player_weapon(
	ship_particle: VerletParticle,
	ship_angle: float,
	ship_class: String,
	target_id: String,
	on_fx: Callable
) -> bool:
	if weapon_cooldown > 0.0 or ship_particle == null:
		return false
	var wd := get_weapon_def()
	var sspec: Dictionary = GameCatalog.SHIPS.get(ship_class, {})
	var cap_w := float(UniverseState.get_active_module_bonuses(ship_class).get("weapon_mult", 1.0))
	var bp_w := float(UniverseState.get_alien_blueprint_bonuses().get("weapon_mult", 1.0))
	var w_mult := float(sspec.get("weapon_mult", 1.0)) * float(UniverseState.get_fleet_station_buffs().get("offense_mult", 1.0)) * cap_w * bp_w
	weapon_cooldown = float(wd.get("cooldown", 0.25))
	var fwd := Vector2.RIGHT.rotated(ship_angle)
	var spd := float(wd.get("speed", 760.0))
	var rng := float(wd.get("range", 640.0))
	var dmg := float(wd.get("damage", 16.0)) * w_mult
	var col: Color = wd.get("color", Color(0.28, 0.94, 1.0))
	var recoil := float(wd.get("recoil", 4.0)) / maxf(0.8, float(sspec.get("mass", 1.0)))
	ship_particle.velocity -= fwd * recoil
	UniverseState.heat = minf(100.0, UniverseState.heat + float(wd.get("heat", 3.0)))

	var p_vel := ship_particle.velocity + fwd * spd
	var origin := ship_particle.position + fwd * 18.0
	projectiles.append({
		"pos": origin,
		"vel": p_vel,
		"dmg": dmg,
		"shield_mult": float(wd.get("shield_mult", 1.0)),
		"hull_mult": float(wd.get("hull_mult", 1.0)),
		"life": rng / maxf(120.0, spd),
		"max_life": rng / maxf(120.0, spd),
		"color": col,
		"friendly": true,
		"guided": bool(wd.get("guided", false)),
		"interceptable": bool(wd.get("interceptable", false)),
		"turn_rate": float(wd.get("turn_rate", 3.5)),
		"knockback": float(wd.get("knockback", 20.0)),
		"weapon": active_weapon,
		"target_id": target_id,
		"trail": PackedVector2Array([origin]),
	})
	var sfx := "railgun_shot" if active_weapon == "railgun" else ("missile_launch" if active_weapon == "seeker_missile" else "blaster_shot")
	SynthAudio.play(sfx, -7.5, randf_range(0.94, 1.08))
	if on_fx.is_valid():
		on_fx.call(origin, col, 4, 48.0, "")
	NetworkClient.send_room_event("ship_weapon_fire", {
		"ox": origin.x, "oy": origin.y, "vx": p_vel.x, "vy": p_vel.y,
		"weapon": active_weapon, "target_id": target_id,
	})
	return true


func spawn_remote_weapon_fire(data: Dictionary, listener_pos: Vector2, on_fx: Callable) -> void:
	var wkey := String(data.get("weapon", "pulse_laser"))
	var wd := get_weapon_def(wkey)
	var origin := Vector2(float(data.get("ox", 0.0)), float(data.get("oy", 0.0)))
	var vel := Vector2(float(data.get("vx", 0.0)), float(data.get("vy", 0.0)))
	var col: Color = wd.get("color", Color(0.28, 0.94, 1.0))
	var life := float(wd.get("range", 640.0)) / maxf(120.0, float(wd.get("speed", 640.0)))
	projectiles.append({
		"pos": origin,
		"vel": vel,
		"dmg": 0.0, # remote visual projectile; peer sends ship_damage on hit
		"shield_mult": 1.0,
		"hull_mult": 1.0,
		"life": life,
		"max_life": life,
		"color": col,
		"friendly": true,
		"guided": bool(wd.get("guided", false)),
		"interceptable": bool(wd.get("interceptable", false)),
		"turn_rate": float(wd.get("turn_rate", 3.5)),
		"knockback": 0.0,
		"weapon": wkey,
		"target_id": String(data.get("target_id", "")),
		"trail": PackedVector2Array([origin]),
	})
	if on_fx.is_valid():
		on_fx.call(origin, col, 3, 40.0, "")
	var d := origin.distance_to(listener_pos)
	if d < 1600.0:
		var atten := lerpf(-9.0, -24.0, clampf(d / 1600.0, 0.0, 1.0))
		var sfx := "railgun_shot" if wkey == "railgun" else ("missile_launch" if wkey == "seeker_missile" else "blaster_shot")
		SynthAudio.play(sfx, atten, randf_range(0.92, 1.08))


func apply_player_damage(
	raw_dmg: float,
	shield_mult: float,
	hull_mult: float,
	push_vel: Vector2,
	ship_particle: VerletParticle,
	on_fx: Callable,
	on_ship_destroyed: Callable
) -> void:
	if raw_dmg <= 0.0 or ship_particle == null:
		return
	var s_cfg: Dictionary = GameCatalog.SHIP_WEAPONS_CFG.get("shields", {})
	shield_regen_timer = float(s_cfg.get("regen_delay_sec", 3.8))
	shield_flash = 0.25
	ship_particle.velocity += push_vel

	var rem := raw_dmg
	if ship_shield > 0.0:
		var s_dmg := rem * shield_mult
		var absorbed := minf(ship_shield, s_dmg)
		ship_shield -= absorbed
		rem = maxf(0.0, rem - (absorbed / maxf(0.2, shield_mult)))
		SynthAudio.play("shield_hit", -6.5)
		if on_fx.is_valid():
			on_fx.call(ship_particle.position, Color(0.32, 0.90, 1.0), 8, 70.0, "")
	if rem > 0.0:
		var h_dmg := rem * hull_mult
		UniverseState.hull = maxf(0.0, UniverseState.hull - h_dmg)
		SynthAudio.play("ui_error", -5.5, 0.72)
		if on_fx.is_valid():
			on_fx.call(ship_particle.position, Color(1.0, 0.36, 0.24), 10, 85.0, "-%d HULL" % int(roundf(h_dmg)))
		if UniverseState.hull <= 0.0 and on_ship_destroyed.is_valid():
			on_ship_destroyed.call()


func step(
	delta: float,
	ship_particle: VerletParticle,
	ship_class: String,
	bodies: Array,
	asteroids: Array,
	stations: Array,
	get_station_pos_cb: Callable,
	sim_time: float,
	docked_or_safe: bool,
	on_fx: Callable,
	on_toast: Callable,
	on_ship_destroyed: Callable,
	on_station_hit: Callable
) -> void:
	weapon_cooldown = maxf(0.0, weapon_cooldown - delta)
	pd_cooldown = maxf(0.0, pd_cooldown - delta)
	shield_flash = maxf(0.0, shield_flash - delta)

	# 1. Ship Energy Shield Recharge (+ Modular Citadel / Sovereign Capship Shield Wings!)
	var s_cfg: Dictionary = GameCatalog.SHIP_WEAPONS_CFG.get("shields", {})
	var cap_bon := UniverseState.get_active_module_bonuses(ship_class)
	var base_regen := float(s_cfg.get("carrier_regen_per_sec", 26.0)) * (1.35 if ship_class == "capship" else 1.0) if (ship_class == "carrier" or ship_class == "capship") else float(s_cfg.get("regen_per_sec", 12.0))
	var regen_rate := base_regen + float(cap_bon.get("shield_regen_bonus", 0.0))
	if shield_regen_timer > 0.0:
		shield_regen_timer = maxf(0.0, shield_regen_timer - delta)
	elif ship_shield < ship_max_shield:
		ship_shield = minf(ship_max_shield, ship_shield + regen_rate * delta)

	# Fade Point-Defense tracer lines
	for i in range(pd_tracers.size() - 1, -1, -1):
		pd_tracers[i]["life"] = float(pd_tracers[i]["life"]) - delta
		if float(pd_tracers[i]["life"]) <= 0.0:
			pd_tracers.remove_at(i)

	if ship_particle == null:
		return

	# 2. Ship-vs-Asteroid Momentum Collisions (with Low-Speed Safety Margin!)
	if not docked_or_safe:
		var c_cfg: Dictionary = GameCatalog.SHIP_WEAPONS_CFG.get("collision", {})
		var safe_spd := float(c_cfg.get("safe_rel_speed", 65.0))
		var dmg_scale := float(c_cfg.get("damage_per_excess_speed", 0.28))
		var elast := float(c_cfg.get("elasticity", 0.58))
		var ship_r := 40.0 if ship_class == "capship" else (26.0 if ship_class == "carrier" else 13.0)
		for ast in asteroids:
			if bool(ast.get("mined", false)):
				continue
			var apos := UniverseGenerator.get_asteroid_position(ast, sim_time)
			var ar := float(ast.get("radius", 12.0))
			var diff := ship_particle.position - apos
			var dist := diff.length()
			if dist < ship_r + ar and dist > 0.01:
				var nrm := diff / dist
				ship_particle.position = apos + nrm * (ship_r + ar + 1.5)
				var vn := ship_particle.velocity.dot(nrm)
				if vn < 0.0:
					var impact_spd := -vn
					ship_particle.velocity -= nrm * (1.0 + elast) * vn
					if impact_spd >= safe_spd:
						var col_dmg := (impact_spd - safe_spd) * dmg_scale
						apply_player_damage(col_dmg, 1.0, 1.0, Vector2.ZERO, ship_particle, on_fx, on_ship_destroyed)
						if on_toast.is_valid():
							on_toast.call("⚠ ASTEROID IMPACT (%.0f m/s) — WATCH COLLISION SPEED!" % impact_spd)

	# 3. Verlet Spring Tow-Cable Physics
	if tow_active:
		var t_cfg: Dictionary = GameCatalog.SHIP_WEAPONS_CFG.get("tow_cable", {})
		var rest_len := float(t_cfg.get("rest_length", 78.0))
		var break_len := float(t_cfg.get("max_break_length", 340.0))
		var k_spring := float(t_cfg.get("spring_k", 14.0))
		var damp := float(t_cfg.get("damping", 3.2))
		var found_tow := false
		if tow_target_kind == "pod":
			for pod in cargo_pods:
				if String(pod["id"]) == tow_target_id:
					found_tow = true
					var ppos: Vector2 = pod["pos"]
					var pvel: Vector2 = pod["vel"]
					var diff := ship_particle.position - ppos
					var dist := diff.length()
					if dist > break_len:
						release_tow()
						if on_toast.is_valid():
							on_toast.call("⛓ TOW-CABLE SNAPPED (OVERSTRETCHED)")
					elif dist > rest_len:
						var dir := diff / maxf(1.0, dist)
						var stretch := dist - rest_len
						var rel_v := (ship_particle.velocity - pvel).dot(dir)
						var pull := dir * (stretch * k_spring + rel_v * damp)
						pod["vel"] = pvel + pull * delta
						ship_particle.velocity -= pull * 0.08 * delta
					tow_anchor_pos = pod["pos"]
					break
		elif tow_target_kind == "asteroid":
			for ast in asteroids:
				if String(ast["id"]) == tow_target_id and not bool(ast.get("mined", false)):
					found_tow = true
					var apos := UniverseGenerator.get_asteroid_position(ast, sim_time)
					var diff := apos - ship_particle.position
					var dist := diff.length()
					if dist > break_len:
						release_tow()
					elif dist > rest_len:
						var dir := diff / maxf(1.0, dist)
						ship_particle.velocity += dir * ((dist - rest_len) * 2.2 * delta)
					tow_anchor_pos = apos
					break
		if not found_tow:
			release_tow()

	# 4. Step Floating Lootable Cargo Pods (Verlet drift + proximity scoop!)
	for i in range(cargo_pods.size() - 1, -1, -1):
		var pod: Dictionary = cargo_pods[i]
		pod["life"] = float(pod["life"]) - delta
		if float(pod["life"]) <= 0.0:
			if tow_active and tow_target_id == String(pod["id"]):
				release_tow()
			cargo_pods.remove_at(i)
			continue
		pod["pos"] = (pod["pos"] as Vector2) + (pod["vel"] as Vector2) * delta
		pod["vel"] = (pod["vel"] as Vector2) * pow(0.65, delta)
		if not docked_or_safe and ship_particle.position.distance_to(pod["pos"]) < 46.0:
			var g_fe := UniverseState.add_ore("iron", int(pod["iron"]))
			var g_ti := UniverseState.add_ore("titanium", int(pod["titanium"]))
			var g_cry := UniverseState.add_ore("crystal", int(pod["crystal"]))
			var g_cr := int(pod["credits"])
			UniverseState.credits += g_cr
			UniverseState.mark_dirty()
			SynthAudio.play("salvage_claim", -5.0)
			if on_fx.is_valid():
				on_fx.call(pod["pos"], Color(0.98, 0.84, 0.34), 12, 80.0, "+%d Cr" % g_cr)
			if on_toast.is_valid():
				on_toast.call("SCOOPED %s: +Fe:%d Ti:%d Cry:%d +%d Cr!" % [String(pod["label"]), g_fe, g_ti, g_cry, g_cr])
			if tow_active and tow_target_id == String(pod["id"]):
				release_tow()
			cargo_pods.remove_at(i)

	# 5. Step Rogue Combat Drones & Alien Command Bosses (Room-Host Authoritative Co-op Sync!)
	var am_host := is_combat_host()
	var became_host := am_host and not _was_combat_host
	_was_combat_host = am_host
	var sync_list: Array[Dictionary] = []
	for dr in combat_drones:
		if not bool(dr["alive"]):
			continue
		dr["hit_flash"] = maxf(0.0, float(dr["hit_flash"]) - delta)
		dr["cd"] = maxf(0.0, float(dr["cd"]) - delta)
		if not am_host:
			if dr.has("sync_target_pos"):
				dr["pos"] = (dr["pos"] as Vector2).lerp(Vector2(dr["sync_target_pos"]), clampf(delta * 10.0, 0.0, 1.0))
			if dr.has("sync_target_ang"):
				dr["angle"] = lerp_angle(float(dr.get("angle", 0.0)), float(dr["sync_target_ang"]), clampf(delta * 10.0, 0.0, 1.0))
			continue
		var bi := int(dr["anchor_body"])
		var bpos := UniverseGenerator.get_body_position(bodies, bi, sim_time) if bi < bodies.size() else Vector2.ZERO
		if became_host:
			dr["orbit_ang"] = ((dr["pos"] as Vector2) - bpos).angle()
		# Target nearest valid pilot (local ship OR live co-op peer in this sector!)
		var tgt_pos := ship_particle.position
		var tgt_pid := String(UniverseState.session_id)
		var d_ship := (dr["pos"] as Vector2).distance_to(ship_particle.position) if not docked_or_safe else 999999.0
		for pid in NetworkClient.room_peers.keys():
			var peer: Dictionary = NetworkClient.room_peers[pid]
			var ppos: Vector2 = peer.get("render_pos", Vector2(float(peer.get("x", 0.0)), float(peer.get("y", 0.0))))
			var dp := (dr["pos"] as Vector2).distance_to(ppos)
			if dp < d_ship:
				d_ship = dp
				tgt_pos = ppos
				tgt_pid = String(pid)
		if bool(dr["aggro"]) and d_ship < 1150.0:
			var to_ship := (tgt_pos - (dr["pos"] as Vector2)).normalized()
			dr["angle"] = lerp_angle(float(dr.get("angle", 0.0)), to_ship.angle(), clampf(delta * 6.5, 0.0, 1.0))
			var desired_v := to_ship * 145.0 if d_ship > 260.0 else Vector2(-to_ship.y, to_ship.x) * 120.0
			dr["vel"] = (dr["vel"] as Vector2).lerp(desired_v, clampf(delta * 2.5, 0.0, 1.0))
			dr["pos"] = (dr["pos"] as Vector2) + (dr["vel"] as Vector2) * delta
			if float(dr["cd"]) <= 0.0 and d_ship < 720.0:
				var use_m := bool(dr["is_missile_drone"])
				dr["cd"] = 2.6 if use_m else 1.25
				var p_spd := 340.0 if use_m else 540.0
				var shot_o := (dr["pos"] as Vector2) + to_ship * 14.0
				var shot_v := to_ship * p_spd
				var shot_dmg := 22.0 if use_m else 11.0
				projectiles.append({
					"pos": shot_o,
					"vel": shot_v,
					"dmg": shot_dmg,
					"shield_mult": 1.0,
					"hull_mult": 1.0,
					"life": 2.4 if use_m else 1.5,
					"max_life": 2.4 if use_m else 1.5,
					"color": Color(1.0, 0.42, 0.22) if use_m else Color(1.0, 0.34, 0.44),
					"friendly": false,
					"guided": use_m,
					"interceptable": use_m,
					"turn_rate": 2.6,
					"knockback": 35.0 if use_m else 10.0,
					"weapon": "seeker_missile" if use_m else "pulse_laser",
					"target_id": tgt_pid,
					"trail": PackedVector2Array([dr["pos"]]),
				})
				if NetworkClient.ws_connected and not NetworkClient.room_peers.is_empty():
					NetworkClient.send_room_event("space_enemy_shot", {
						"ox": shot_o.x, "oy": shot_o.y, "vx": shot_v.x, "vy": shot_v.y,
						"dmg": shot_dmg, "guided": use_m,
						"weapon": "seeker_missile" if use_m else "pulse_laser",
						"target_pid": tgt_pid,
					})
		else:
			dr["aggro"] = false
			dr["orbit_ang"] = float(dr["orbit_ang"]) + 0.14 * delta
			var goal := bpos + Vector2(cos(float(dr["orbit_ang"])), sin(float(dr["orbit_ang"]))) * float(dr["orbit_r"])
			dr["pos"] = (dr["pos"] as Vector2).lerp(goal, clampf(delta * 3.0, 0.0, 1.0))
			dr["angle"] = float(dr["orbit_ang"]) + PI * 0.5
		if NetworkClient.ws_connected and not NetworkClient.room_peers.is_empty():
			var p_e: Vector2 = dr["pos"]
			var v_e: Vector2 = dr["vel"]
			sync_list.append({
				"id": String(dr["id"]),
				"x": p_e.x, "y": p_e.y,
				"vx": v_e.x, "vy": v_e.y,
				"ang": float(dr.get("angle", 0.0)),
				"hp": float(dr["hp"]),
				"sh": float(dr["shield"]),
				"a": 1 if bool(dr["alive"]) else 0,
				"ag": 1 if bool(dr["aggro"]) else 0,
			})
	if am_host and NetworkClient.ws_connected and not NetworkClient.room_peers.is_empty():
		_enemy_sync_timer += delta
		if _enemy_sync_timer >= 0.20:
			_enemy_sync_timer = 0.0
			NetworkClient.send_room_event("space_enemy_sync", {"list": sync_list})

	# 6. Automatic Point-Defense Turret (intercepts incoming enemy missiles! Upgraded by Capship PD Array!)
	var sspec: Dictionary = GameCatalog.SHIPS.get(ship_class, {})
	var has_pd := bool(sspec.get("has_point_defense", false))
	var pd_cfg: Dictionary = GameCatalog.SHIP_WEAPONS_CFG.get("point_defense", {})
	var pd_range := float(pd_cfg.get("range", 240.0)) + float(cap_bon.get("pd_range_bonus", 0.0))
	var pd_cd_m := float(cap_bon.get("pd_cd_mult", 1.0))
	if has_pd and pd_cooldown <= 0.0 and not docked_or_safe:
		for pi in range(projectiles.size() - 1, -1, -1):
			var pr: Dictionary = projectiles[pi]
			if bool(pr["friendly"]) or not bool(pr["interceptable"]):
				continue
			if ship_particle.position.distance_to(pr["pos"]) <= pd_range:
				pd_cooldown = float(pd_cfg.get("cooldown", 0.45)) * pd_cd_m
				pd_tracers.append({"from": ship_particle.position, "to": pr["pos"], "life": 0.18})
				SynthAudio.play("turret_shot", -9.0, 1.35)
				if on_fx.is_valid():
					on_fx.call(pr["pos"], Color(0.38, 1.0, 0.68), 8, 65.0, "PD INTERCEPT!")
				projectiles.remove_at(pi)
				break

	# 7. Step Verlet Projectiles & Hit Detection
	for pi in range(projectiles.size() - 1, -1, -1):
		var pr: Dictionary = projectiles[pi]
		pr["life"] = float(pr["life"]) - delta
		if float(pr["life"]) <= 0.0:
			projectiles.remove_at(pi)
			continue
		var ppos: Vector2 = pr["pos"]
		var pvel: Vector2 = pr["vel"]
		if bool(pr["guided"]):
			var goal_p := Vector2.ZERO
			var has_goal := false
			if not bool(pr["friendly"]):
				var m_tid := String(pr.get("target_id", "player"))
				if m_tid == "player" or m_tid == String(UniverseState.session_id):
					if not docked_or_safe:
						goal_p = ship_particle.position
						has_goal = true
				elif NetworkClient.room_peers.has(m_tid):
					goal_p = NetworkClient.room_peers[m_tid].get("render_pos", Vector2.ZERO)
					has_goal = true
			else:
				var best_gd := 950.0
				for dr in combat_drones:
					if bool(dr["alive"]):
						var dd := ppos.distance_to(dr["pos"])
						if dd < best_gd:
							best_gd = dd
							goal_p = dr["pos"]
							has_goal = true
			if has_goal:
				var cur_spd := maxf(180.0, pvel.length())
				var desired_ang := (goal_p - ppos).angle()
				var new_ang := lerp_angle(pvel.angle(), desired_ang, clampf(float(pr["turn_rate"]) * delta, 0.0, 1.0))
				pvel = Vector2.RIGHT.rotated(new_ang) * cur_spd
				pr["vel"] = pvel
		ppos += pvel * delta
		pr["pos"] = ppos
		var trail_pts: PackedVector2Array = pr["trail"]
		trail_pts.append(ppos)
		if trail_pts.size() > 8:
			trail_pts.remove_at(0)
		pr["trail"] = trail_pts

		var hit := false
		if bool(pr["friendly"]) and float(pr["dmg"]) > 0.0:
			# Check hits on Rogue Combat Drones
			for dr in combat_drones:
				if not bool(dr["alive"]):
					continue
				if ppos.distance_to(dr["pos"]) < (38.0 if bool(dr.get("is_boss", false)) else 24.0):
					hit = true
					dr["aggro"] = true
					dr["hit_flash"] = 0.16
					var rem := float(pr["dmg"])
					if float(dr["shield"]) > 0.0:
						var sd := rem * float(pr["shield_mult"])
						var abs_s := minf(float(dr["shield"]), sd)
						dr["shield"] = float(dr["shield"]) - abs_s
						rem = maxf(0.0, rem - abs_s / maxf(0.2, float(pr["shield_mult"])))
					if rem > 0.0:
						dr["hp"] = maxf(0.0, float(dr["hp"]) - rem * float(pr["hull_mult"]))
					var kb_scale := 0.25 if bool(dr.get("is_boss", false)) else 1.0
					var kb_vec := pvel.normalized() * float(pr["knockback"]) * kb_scale
					dr["vel"] = (dr["vel"] as Vector2) + kb_vec
					SynthAudio.play("fauna_hit", -8.0, 1.15)
					if on_fx.is_valid():
						on_fx.call(ppos, pr["color"], 6, 65.0, "-%d" % int(roundf(float(pr["dmg"]))))
					if NetworkClient.ws_connected and not NetworkClient.room_peers.is_empty():
						NetworkClient.send_room_event("space_enemy_hit", {
							"id": String(dr["id"]),
							"dmg": float(pr["dmg"]),
							"shield_mult": float(pr["shield_mult"]),
							"hull_mult": float(pr["hull_mult"]),
							"kx": kb_vec.x, "ky": kb_vec.y,
						})
					if float(dr["hp"]) <= 0.0:
						_handle_enemy_destroyed(dr, true, ship_particle.position, on_fx, on_toast)
					break
			# Check hits on Space Stations (triggers 8-hour Reinforcement Window when shield <= 50%!)
			if not hit and get_station_pos_cb.is_valid():
				for st in stations:
					var spv: Dictionary = get_station_pos_cb.call(st)
					if not bool(spv.get("valid", false)):
						continue
					var st_r := StationRenderer.get_station_radius(st) * 0.72
					if ppos.distance_to(spv["pos"]) < st_r:
						hit = true
						if on_station_hit.is_valid():
							on_station_hit.call(st, float(pr["dmg"]), ppos)
						break
		elif not bool(pr["friendly"]) and not docked_or_safe:
			var ship_hit_r := 44.0 if ship_class == "capship" else (28.0 if ship_class == "carrier" else 16.0)
			if ppos.distance_to(ship_particle.position) < ship_hit_r:
				hit = true
				apply_player_damage(float(pr["dmg"]), float(pr["shield_mult"]), float(pr["hull_mult"]), pvel.normalized() * float(pr["knockback"]), ship_particle, on_fx, on_ship_destroyed)

		if hit:
			projectiles.remove_at(pi)


func draw_combat(canvas: CanvasItem, ship_pos: Vector2, font: Font, label_scale: float) -> void:
	# 1. Verlet Spring Tow-Cable Beam
	if tow_active:
		canvas.draw_line(ship_pos, tow_anchor_pos, Color(0.32, 0.96, 0.82, 0.82), 2.4, true)
		canvas.draw_line(ship_pos, tow_anchor_pos, Color(0.88, 1.0, 0.96, 0.90), 1.0, true)
		canvas.draw_arc(tow_anchor_pos, 14.0, 0.0, TAU, 18, Color(0.32, 0.96, 0.82, 0.85), 1.8, true)

	# 2. Floating Lootable Cargo Pods
	var pulse := 0.5 + 0.5 * sin(float(Time.get_ticks_msec()) * 0.008)
	for pod in cargo_pods:
		var pp: Vector2 = pod["pos"]
		canvas.draw_circle(pp, 14.0 + pulse * 4.0, Color(0.98, 0.82, 0.28, 0.16))
		canvas.draw_rect(Rect2(pp - Vector2(6.0, 6.0), Vector2(12.0, 12.0)), Color(0.16, 0.22, 0.30))
		canvas.draw_rect(Rect2(pp - Vector2(6.0, 6.0), Vector2(12.0, 12.0)), Color(0.98, 0.84, 0.32, 0.92), false, 1.8)
		if font != null:
			var sc := clampf(label_scale, 0.85, 3.2)
			TerminalUI.draw_scaled_text(canvas, font, pp + Vector2(-26.0 * sc, -14.0 * sc), "▣ %s [%s]" % [String(pod["label"]), InputBindings.hint("T", "LT+D←")], 9, sc, Color(1.0, 0.88, 0.38))

	# 3. Rogue Combat Drones & Frontier Alien Faction Squadrons / Boss Frigates
	for dr in combat_drones:
		if not bool(dr["alive"]):
			continue
		var dp: Vector2 = dr["pos"]
		var is_boss := bool(dr.get("is_boss", false))
		var base_c: Color = dr.get("faction_color", Color(1.0, 0.46, 0.28))
		var hit_fl := float(dr["hit_flash"]) > 0.0
		var col := Color.WHITE if hit_fl else base_c
		var ang := float(dr.get("angle", 0.0))
		var sz := 2.15 if is_boss else 1.0
		var enemy_tex := PixelSprites.make_enemy_texture(String(dr.get("sprite_key", "drone_raider")))
		if enemy_tex != null:
			var tw := float(enemy_tex.get_width())
			var th := float(enemy_tex.get_height())
			var draw_w := (56.0 if is_boss else 28.0)
			var draw_h := draw_w * (th / maxf(1.0, tw))
			canvas.draw_set_transform(dp, ang, Vector2.ONE)
			# Subtle rear thruster glow behind the ship's engine bell
			var flame_l := (12.0 if bool(dr["aggro"]) else 6.0) * (1.5 if is_boss else 1.0)
			var rx := -draw_w * 0.46
			canvas.draw_colored_polygon(PackedVector2Array([
				Vector2(rx, -3.2 * (1.5 if is_boss else 1.0)),
				Vector2(rx - flame_l, 0.0),
				Vector2(rx, 3.2 * (1.5 if is_boss else 1.0)),
			]), Color(col.r, col.g, col.b, 0.80))
			# Tint faction variants subtly when sharing the base raider PNG; pure white for raw custom art
			var mod := Color(2.2, 2.2, 2.2, 1.0) if hit_fl else (
				Color.WHITE if String(dr.get("faction_id", "")) == "" else Color.WHITE.lerp(base_c, 0.28)
			)
			canvas.draw_texture_rect(enemy_tex, Rect2(Vector2(-draw_w * 0.5, -draw_h * 0.5), Vector2(draw_w, draw_h)), false, mod)
			canvas.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		else:
			var pts := PackedVector2Array([
				dp + Vector2(14.0 * sz, 0.0), dp + Vector2(-9.0 * sz, -10.0 * sz),
				dp + Vector2(-4.0 * sz, 0.0), dp + Vector2(-9.0 * sz, 10.0 * sz),
			])
			canvas.draw_colored_polygon(pts, col.darkened(0.35))
			canvas.draw_polyline(PackedVector2Array([pts[0], pts[1], pts[2], pts[3], pts[0]]), col, 2.6 if is_boss else 2.0, true)
			if is_boss:
				canvas.draw_circle(dp, 7.0, col.lightened(0.25))
		if float(dr["shield"]) > 1.0:
			canvas.draw_arc(dp, 18.0 * sz, 0.0, TAU, 24 if is_boss else 18, Color(col.r, col.g, col.b, 0.45), 2.0 if is_boss else 1.4, true)
		# Mini HP bar
		var bw := 52.0 if is_boss else 28.0
		var hp_f := clampf(float(dr["hp"]) / maxf(1.0, float(dr["max_hp"])), 0.0, 1.0)
		var bar_y := -36.0 if is_boss else -22.0
		canvas.draw_rect(Rect2(dp + Vector2(-bw * 0.5, bar_y), Vector2(bw, 4.0 if is_boss else 3.0)), Color(0.12, 0.14, 0.20, 0.85))
		canvas.draw_rect(Rect2(dp + Vector2(-bw * 0.5, bar_y), Vector2(bw * hp_f, 4.0 if is_boss else 3.0)), col)
		if font != null:
			var sc := clampf(label_scale, 0.85, 3.5)
			TerminalUI.draw_scaled_text(canvas, font, dp + Vector2(-34.0 * sc, (bar_y - 4.0) * sc), String(dr["name"]), 10 if is_boss else 9, sc, col.lightened(0.22))

	# 4. Point-Defense Intercept Tracers
	for pd_tr in pd_tracers:
		var a := clampf(float(pd_tr["life"]) / 0.18, 0.0, 1.0)
		canvas.draw_line(pd_tr["from"], pd_tr["to"], Color(0.38, 1.0, 0.68, a), 2.2, true)

	# 5. Verlet Projectiles & Guided Missile Trails
	for pr in projectiles:
		var ppos: Vector2 = pr["pos"]
		var col: Color = pr["color"]
		var trail_arr: PackedVector2Array = pr["trail"]
		if trail_arr.size() >= 2:
			canvas.draw_polyline(trail_arr, Color(col.r, col.g, col.b, 0.52), 2.4 if bool(pr["guided"]) else 1.8, true)
		canvas.draw_circle(ppos, 4.5 if bool(pr["guided"]) else 3.2, col)
		canvas.draw_circle(ppos, 1.8, Color.WHITE)

	# 6. Player Energy Shield Barrier Flash
	if shield_flash > 0.0 and ship_shield > 0.0:
		var sa := clampf(shield_flash / 0.25, 0.0, 1.0)
		canvas.draw_arc(ship_pos, 26.0, 0.0, TAU, 28, Color(0.35, 0.94, 1.0, sa * 0.85), 2.6, true)
