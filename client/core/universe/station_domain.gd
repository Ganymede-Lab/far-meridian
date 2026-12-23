class_name StationDomain
extends RefCounted

## Pure domain calculations for Lagrange Space Stations, interior buffs, reinforcement timers,
## open snap-socket geometry, and virtual boardable Capital Ship interiors.

const DIR_VECS: Array[Vector2i] = [
	Vector2i(1, 0),
	Vector2i(0, 1),
	Vector2i(-1, 0),
	Vector2i(0, -1),
]


static func get_module_progress(mod: Dictionary, now_sec: float) -> float:
	var start_t: float = float(mod.get("build_started_sec", 0.0))
	var dur: float = maxf(0.1, float(mod.get("build_duration_sec", 15.0)))
	return clampf((now_sec - start_t) / dur, 0.0, 1.0)


static func get_station_stats(station: Dictionary, now_sec: float) -> Dictionary:
	var net_power: int = 0
	var vault_cap: int = 0
	var fuel_cap: int = 0
	var fuel_per_min: float = 0.0
	var security: int = 0
	var has_fabricator: bool = false
	var has_trade_hub: bool = false
	var has_jump_gate: bool = false
	var has_capital_berth: bool = false
	var dock_count: int = 0
	var completed_count: int = 0
	var building_count: int = 0
	var built_mod_ids: Dictionary = {}
	for m in station.get("modules", []):
		var prog: float = get_module_progress(m, now_sec)
		if prog < 1.0:
			building_count += 1
			continue
		completed_count += 1
		built_mod_ids[String(m.get("id", ""))] = true
		var mtype: String = String(m.get("type", "corridor"))
		var sp: Dictionary = GameCatalog.STATION_MODULES.get(mtype, {})
		if sp.is_empty():
			continue
		net_power += int(sp.get("power", 0))
		vault_cap += int(sp.get("vault_cap", 0))
		fuel_cap += int(sp.get("fuel_cap", 0))
		fuel_per_min += float(sp.get("fuel_per_min", 0.0))
		security += int(sp.get("security", 0))
		if bool(sp.get("is_fabricator", false)):
			has_fabricator = true
		if bool(sp.get("is_trade_hub", false)):
			has_trade_hub = true
		if bool(sp.get("is_jump_gate", false)):
			has_jump_gate = true
		if bool(sp.get("is_capital_berth", false)):
			has_capital_berth = true
		if bool(sp.get("is_dock", false)):
			dock_count += 1

	var fuel_synth_mult: float = 1.0
	var yield_bonus_pct: float = 0.0
	var production_bonus_pct: float = 0.0
	var trade_bonus_pct: float = 0.0
	var interior_power_delta: int = 0
	var comfort_score: int = 0
	var component_count: int = 0
	var comps: Dictionary = station.get("interior_components", {}) if station.get("interior_components", null) is Dictionary else {}
	for ck in comps.keys():
		var comp = comps[ck]
		if not (comp is Dictionary):
			continue
		var mid: String = String(comp.get("module_id", String(ck).split(":")[0]))
		if mid != "" and not built_mod_ids.has(mid):
			continue
		var ctype: String = String(comp.get("type", ""))
		var csp: Dictionary = GameCatalog.INTERIOR_COMPONENTS.get(ctype, {})
		if csp.is_empty():
			continue
		component_count += 1
		var pb: int = int(csp.get("power_bonus", 0))
		net_power += pb
		interior_power_delta += pb
		vault_cap += int(csp.get("vault_bonus", 0))
		fuel_synth_mult += float(csp.get("fuel_synth_pct", 0.0))
		security += int(csp.get("security_bonus", 0))
		yield_bonus_pct += float(csp.get("yield_pct", 0.0))
		production_bonus_pct += float(csp.get("production_pct", 0.0))
		trade_bonus_pct += float(csp.get("trade_pct", 0.0))
		comfort_score += int(csp.get("comfort_bonus", 0))

	var comfort_eff_pct: float = minf(0.40, float(comfort_score) * 0.02)
	fuel_synth_mult += comfort_eff_pct
	production_bonus_pct += comfort_eff_pct

	var res_map: Dictionary = station.get("research", {}) if station.get("research", null) is Dictionary else {}
	var r_def: int = int(res_map.get("defense_grid", 0))
	var r_scan: int = int(res_map.get("deep_scanner", 0))
	var r_off: int = int(res_map.get("offense_targeting", 0))
	var r_prod: int = int(res_map.get("production_overdrive", 0))
	var r_trade: int = int(res_map.get("commodity_brokerage", 0))
	security += r_def * int(GameCatalog.STATION_RESEARCH.get("defense_grid", {}).get("security_per_rank", 2))
	yield_bonus_pct += float(r_scan) * float(GameCatalog.STATION_RESEARCH.get("deep_scanner", {}).get("yield_pct_per_rank", 0.12))
	var mining_speed_pct: float = float(r_off) * float(GameCatalog.STATION_RESEARCH.get("offense_targeting", {}).get("mining_speed_pct_per_rank", 0.15))
	var offense_pct: float = float(r_off) * float(GameCatalog.STATION_RESEARCH.get("offense_targeting", {}).get("offense_pct_per_rank", 0.15))
	var hull_pct: float = float(r_def) * float(GameCatalog.STATION_RESEARCH.get("defense_grid", {}).get("hull_pct_per_rank", 0.10))
	fuel_synth_mult += float(r_prod) * float(GameCatalog.STATION_RESEARCH.get("production_overdrive", {}).get("fuel_synth_pct_per_rank", 0.25))
	production_bonus_pct += float(r_prod) * float(GameCatalog.STATION_RESEARCH.get("production_overdrive", {}).get("production_pct_per_rank", 0.20))
	trade_bonus_pct += float(r_trade) * float(GameCatalog.STATION_RESEARCH.get("commodity_brokerage", {}).get("trade_pct_per_rank", 0.10))
	fuel_per_min *= fuel_synth_mult

	var v: Dictionary = station.get("vault", {})
	var vault_used: int = int(v.get("iron", 0)) + int(v.get("titanium", 0)) + int(v.get("crystal", 0))
	var elapsed_min: float = maxf(0.0, (now_sec - float(station.get("last_fuel_tick_sec", now_sec))) / 60.0)
	var live_fuel: float = float(station.get("fuel", 0.0))
	if net_power >= 0 and fuel_per_min > 0.0 and fuel_cap > 0:
		live_fuel = minf(float(fuel_cap), live_fuel + elapsed_min * fuel_per_min)
	return {
		"net_power": net_power,
		"interior_power_delta": interior_power_delta,
		"vault_cap": vault_cap,
		"vault_used": vault_used,
		"fuel_cap": fuel_cap,
		"live_fuel": live_fuel,
		"fuel_per_min": fuel_per_min,
		"security": security,
		"has_fabricator": has_fabricator and net_power >= 0,
		"has_trade_hub": has_trade_hub and net_power >= 0,
		"has_jump_gate": has_jump_gate and net_power >= 0,
		"has_capital_berth": has_capital_berth,
		"dock_count": dock_count,
		"completed_count": completed_count,
		"building_count": building_count,
		"component_count": component_count,
		"comfort_score": comfort_score,
		"yield_bonus_pct": yield_bonus_pct,
		"production_bonus_pct": production_bonus_pct,
		"trade_bonus_pct": trade_bonus_pct,
		"mining_speed_pct": mining_speed_pct,
		"offense_pct": offense_pct,
		"hull_pct": hull_pct,
		"research_ranks": {
			"defense_grid": r_def,
			"deep_scanner": r_scan,
			"offense_targeting": r_off,
			"production_overdrive": r_prod,
			"commodity_brokerage": r_trade,
		},
	}


static func get_module_clearance_cells(mod_type: String, cell_x: int, cell_y: int, rot: int) -> Array[Vector2i]:
	var sp: Dictionary = GameCatalog.STATION_MODULES.get(mod_type, {})
	var c_fwd: int = int(sp.get("clearance_fwd", 0))
	var c_side: int = int(sp.get("clearance_side", 0))
	if c_fwd <= 0 and c_side <= 0:
		return []
	var wdir: int = ((rot % 4) + 4) % 4
	var fwd: Vector2i = DIR_VECS[wdir]
	var perp: Vector2i = DIR_VECS[(wdir + 1) % 4]
	var origin := Vector2i(cell_x, cell_y)
	var out: Array[Vector2i] = []
	if c_fwd > 0:
		for f in range(1, c_fwd + 1):
			for s in range(-c_side, c_side + 1):
				out.append(origin + fwd * f + perp * s)
	elif c_side > 0:
		# Side slipway clearance (e.g. Capital Drydock mooring lane perpendicular to gantry axis)
		# Reserve the primary exterior side away from station center (0,0)
		var side_sign: int = 1
		var p_pos := origin + perp
		var n_pos := origin - perp
		if (n_pos.x * n_pos.x + n_pos.y * n_pos.y) > (p_pos.x * p_pos.x + p_pos.y * p_pos.y):
			side_sign = -1
		for s in range(1, c_side + 1):
			out.append(origin + perp * (side_sign * s))
	return out


static func get_reserved_clearance_cells(station: Dictionary) -> Dictionary:
	var reserved: Dictionary = {} # Vector2i -> String label
	for m in station.get("modules", []):
		if not (m is Dictionary):
			continue
		var mtype: String = String(m.get("type", ""))
		var cells := get_module_clearance_cells(mtype, int(m.get("cell_x", 0)), int(m.get("cell_y", 0)), int(m.get("rot", 0)))
		if cells.is_empty():
			continue
		var lbl: String = String(GameCatalog.STATION_MODULES.get(mtype, {}).get("tag", mtype)).to_upper()
		for c in cells:
			reserved[c] = lbl
	return reserved


static func is_parent_allowed(parent_type: String, child_type: String) -> bool:
	if child_type == "":
		return true
	var sp: Dictionary = GameCatalog.STATION_MODULES.get(child_type, {})
	var allowed: Array = sp.get("allowed_parents", [])
	if allowed.is_empty():
		return true
	return allowed.has(parent_type)


static func get_open_sockets(station: Dictionary, now_sec: float, for_mod_type: String = "") -> Array[Dictionary]:
	var occupied: Dictionary = {}
	var modules: Array = station.get("modules", [])
	for m in modules:
		occupied[Vector2i(int(m.get("cell_x", 0)), int(m.get("cell_y", 0)))] = String(m.get("type", ""))

	var reserved: Dictionary = get_reserved_clearance_cells(station)
	var child_role: String = String(GameCatalog.STATION_MODULES.get(for_mod_type, {}).get("role", "")) if for_mod_type != "" else ""

	var seen_open: Dictionary = {}
	var out: Array[Dictionary] = []
	for m in modules:
		if get_module_progress(m, now_sec) < 1.0:
			continue
		var mtype: String = String(m.get("type", "corridor"))
		if for_mod_type != "" and not is_parent_allowed(mtype, for_mod_type):
			continue
		var sp: Dictionary = GameCatalog.STATION_MODULES.get(mtype, {})
		var m_rot: int = ((int(m.get("rot", 0)) % 4) + 4) % 4
		var cx: int = int(m.get("cell_x", 0))
		var cy: int = int(m.get("cell_y", 0))
		for sdir_raw in sp.get("sockets", []):
			var wdir: int = (m_rot + int(sdir_raw)) % 4
			var dst: Vector2i = Vector2i(cx, cy) + DIR_VECS[wdir]
			if absi(dst.x) > 12 or absi(dst.y) > 12:
				continue
			if occupied.has(dst) or reserved.has(dst) or seen_open.has(dst):
				continue
			if for_mod_type != "":
				# Check that ALL exterior clearance cells needed by the new module are completely clear of BOTH existing modules AND other bays' clearance pockets!
				var new_clr := get_module_clearance_cells(for_mod_type, dst.x, dst.y, wdir)
				var clr_blocked := false
				for cc in new_clr:
					if occupied.has(cc) or reserved.has(cc):
						clr_blocked = true
						break
				if clr_blocked:
					continue
				# Terminal docking bays & jump gates cannot be packed side-by-side touching another terminal bay!
				if child_role == "terminal_bay":
					var perp_v: Vector2i = DIR_VECS[(wdir + 1) % 4]
					var side_a_t: String = String(occupied.get(dst + perp_v, ""))
					var side_b_t: String = String(occupied.get(dst - perp_v, ""))
					if String(GameCatalog.STATION_MODULES.get(side_a_t, {}).get("role", "")) == "terminal_bay" or String(GameCatalog.STATION_MODULES.get(side_b_t, {}).get("role", "")) == "terminal_bay":
						continue
			seen_open[dst] = true
			out.append({
				"cell_x": dst.x,
				"cell_y": dst.y,
				"rot": wdir,
				"parent_id": String(m.get("id", "")),
				"parent_type": mtype,
			})
	return out


static func can_salvage_module(station: Dictionary, module_id: String) -> Dictionary:
	var mods: Array = station.get("modules", [])
	var core_cell := Vector2i.ZERO
	var found_core := false
	var remaining: Dictionary = {}
	var target_found := false
	for m in mods:
		if not (m is Dictionary):
			continue
		var mid: String = String(m.get("id", ""))
		if mid == module_id:
			if String(m.get("type", "")) == "core_hub":
				return {"ok": false, "reason": "Cannot salvage Station Core Hub"}
			target_found = true
			continue
		var cell := Vector2i(int(m.get("cell_x", 0)), int(m.get("cell_y", 0)))
		remaining[cell] = true
		if String(m.get("type", "")) == "core_hub":
			core_cell = cell
			found_core = true
	if not target_found:
		return {"ok": false, "reason": "Module not found"}
	if not found_core or remaining.size() <= 1:
		return {"ok": true, "reason": ""}
	# BFS connectivity check from core_hub so salvaging a bridge corridor never strands floating debris!
	var visited: Dictionary = {core_cell: true}
	var queue: Array[Vector2i] = [core_cell]
	while not queue.is_empty():
		var cur: Vector2i = queue.pop_front()
		for dv in DIR_VECS:
			var nxt: Vector2i = cur + dv
			if remaining.has(nxt) and not visited.has(nxt):
				visited[nxt] = true
				queue.append(nxt)
	if visited.size() < remaining.size():
		return {"ok": false, "reason": "Load-bearing connector — salvage outer modules first"}
	return {"ok": true, "reason": ""}


static func get_reinforcement_remaining(station: Dictionary, now_sec: float) -> float:
	return maxf(0.0, float(station.get("reinforcement_until_sec", 0.0)) - now_sec)


static func apply_station_damage(station: Dictionary, dmg: float, now_sec: float) -> Dictionary:
	var r_cfg: Dictionary = GameCatalog.SHIP_WEAPONS_CFG.get("reinforcement", {})
	var base_sh: float = float(r_cfg.get("station_base_shield", 500.0))
	var max_sh: float = base_sh + float((station.get("modules", []) as Array).size()) * 45.0
	var cur_sh: float = float(station.get("shield_hp", max_sh))
	var reinf_until: float = float(station.get("reinforcement_until_sec", 0.0))
	if reinf_until > now_sec:
		return {
			"ok": true,
			"reinforced": true,
			"reinforcement_remaining_sec": int(reinf_until - now_sec),
			"shield_hp": cur_sh,
			"max_shield": max_sh,
		}
	cur_sh = maxf(0.0, cur_sh - dmg)
	var triggered: bool = false
	var ratio: float = float(r_cfg.get("trigger_ratio", 0.50))
	if cur_sh <= max_sh * ratio:
		var dur: float = float(r_cfg.get("duration_sec", 28800.0))
		reinf_until = now_sec + dur
		cur_sh = max_sh * ratio
		triggered = true
	station["shield_hp"] = cur_sh
	station["reinforcement_until_sec"] = reinf_until
	return {
		"ok": true,
		"reinforced": reinf_until > now_sec,
		"triggered_reinforcement": triggered,
		"reinforcement_remaining_sec": int(maxf(0.0, reinf_until - now_sec)),
		"shield_hp": cur_sh,
		"max_shield": max_sh,
	}


static func get_station_shield_info(station: Dictionary, now_sec: float) -> Dictionary:
	var r_cfg: Dictionary = GameCatalog.SHIP_WEAPONS_CFG.get("reinforcement", {})
	var base_sh: float = float(r_cfg.get("station_base_shield", 500.0))
	var max_sh: float = base_sh + float((station.get("modules", []) as Array).size()) * 45.0
	var cur_sh: float = clampf(float(station.get("shield_hp", max_sh)), 0.0, max_sh)
	var missing_hp: float = maxf(0.0, max_sh - cur_sh)
	var reinf_until: float = float(station.get("reinforcement_until_sec", 0.0))
	var need_ore: int = maxi(1, int(ceil(missing_hp / 50.0))) if missing_hp > 0.5 else 0
	return {
		"shield_hp": cur_sh,
		"max_shield": max_sh,
		"missing_hp": missing_hp,
		"damaged": missing_hp > 0.5,
		"repair_iron": need_ore,
		"repair_ti": need_ore,
		"reinforced": reinf_until > now_sec,
		"reinforcement_remaining_sec": int(maxf(0.0, reinf_until - now_sec)),
	}


static func apply_station_repair(station: Dictionary, now_sec: float) -> Dictionary:
	var info: Dictionary = get_station_shield_info(station, now_sec)
	station["shield_hp"] = float(info["max_shield"])
	station["reinforcement_until_sec"] = 0.0
	return {
		"ok": true,
		"repaired_hp": int(roundf(float(info["missing_hp"]))),
		"shield_hp": float(info["max_shield"]),
		"max_shield": float(info["max_shield"]),
		"reinforced": false,
	}


static func compute_fleet_station_buffs(system_deltas: Dictionary, now_sec: float, owner_filter: String = "") -> Dictionary:
	var best_yield: float = 0.0
	var best_mining_spd: float = 0.0
	var best_hull_pct: float = 0.0
	var best_prod: float = 0.0
	var best_trade: float = 0.0
	var best_offense: float = 0.0
	var has_scan_research: bool = false
	var owner_lc := owner_filter.strip_edges().to_lower()
	for k in system_deltas.keys():
		var d = system_deltas[k]
		if not (d is Dictionary):
			continue
		for st in d.get("stations", []):
			if not (st is Dictionary):
				continue
			if bool(st.get("is_npc", false)):
				continue
			if owner_lc != "":
				var st_owner := String(st.get("owner", "")).strip_edges().to_lower()
				if st_owner != owner_lc:
					continue
			var stats: Dictionary = get_station_stats(st, now_sec)
			if int(stats.get("net_power", 0)) < 0:
				continue
			best_yield = maxf(best_yield, float(stats.get("yield_bonus_pct", 0.0)))
			best_mining_spd = maxf(best_mining_spd, float(stats.get("mining_speed_pct", 0.0)))
			best_hull_pct = maxf(best_hull_pct, float(stats.get("hull_pct", 0.0)))
			best_prod = maxf(best_prod, float(stats.get("production_bonus_pct", 0.0)))
			best_trade = maxf(best_trade, float(stats.get("trade_bonus_pct", 0.0)))
			best_offense = maxf(best_offense, float(stats.get("offense_pct", 0.0)))
			var rks: Dictionary = stats.get("research_ranks", {})
			if int(rks.get("deep_scanner", 0)) > 0:
				has_scan_research = true
	return {
		"yield_mult": 1.0 + minf(best_yield, 0.75),
		"mining_speed_mult": 1.0 + minf(best_mining_spd, 0.65),
		"hull_bonus": roundf(minf(best_hull_pct, 0.45) * 100.0),
		"production_mult": 1.0 + minf(best_prod, 0.90),
		"trade_mult": 1.0 + minf(best_trade, 0.65),
		"offense_mult": 1.0 + minf(best_offense, 0.65),
		"deep_scanner_unlocked": has_scan_research,
	}


static func build_virtual_capship_station(
	cid: String,
	is_mine: bool,
	owner_slug: String,
	local_owner: String,
	local_vault: Dictionary,
	local_fuel: float,
	local_ic: Dictionary,
	local_res: Dictionary,
	remote_cache: Dictionary
) -> Dictionary:
	var owner_name: String = local_owner
	var owner_tag: String = local_owner.to_upper()
	var use_vault: Dictionary = local_vault
	var use_fuel: float = local_fuel
	var use_ic: Dictionary = local_ic
	var use_res: Dictionary = local_res
	if not is_mine:
		var remote: Dictionary = remote_cache.get(owner_slug, {})
		owner_name = String(remote.get("owner", owner_slug))
		owner_tag = owner_name.to_upper()
		use_vault = (remote.get("vault", {"iron": 0, "titanium": 0, "crystal": 0}) as Dictionary)
		use_fuel = float(remote.get("fuel", 1100.0))
		use_ic = (remote.get("interior_components", {}) as Dictionary)
		use_res = (remote.get("research", {}) as Dictionary)
	return {
		"id": cid,
		"is_capship": true,
		"is_owner": is_mine,
		"name": "%s'S SOVEREIGN CAPITAL SHIP" % owner_tag,
		"owner": owner_name,
		"lagrange_id": "",
		"vault": use_vault,
		"fuel": use_fuel,
		"modules": [
			{"id": "cs_bridge", "type": "core_hub", "cell_x": 0, "cell_y": 0, "build_started_sec": 0.0, "build_duration_sec": 1.0},
			{"id": "cs_reactor", "type": "fuel_depot", "cell_x": -1, "cell_y": 0, "build_started_sec": 0.0, "build_duration_sec": 1.0},
			{"id": "cs_hangar", "type": "docking_pier", "cell_x": -2, "cell_y": 0, "build_started_sec": 0.0, "build_duration_sec": 1.0},
			{"id": "cs_gunnery", "type": "security_spire", "cell_x": 0, "cell_y": -1, "build_started_sec": 0.0, "build_duration_sec": 1.0},
			{"id": "cs_crew", "type": "hab_module", "cell_x": 0, "cell_y": 1, "build_started_sec": 0.0, "build_duration_sec": 1.0},
			{"id": "cs_sensors", "type": "jump_gate", "cell_x": 1, "cell_y": 0, "build_started_sec": 0.0, "build_duration_sec": 1.0},
		],
		"interior_components": use_ic,
		"research": use_res,
	}
