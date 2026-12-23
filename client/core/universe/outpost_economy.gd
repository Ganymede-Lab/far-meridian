class_name OutpostEconomy
extends RefCounted

## Pure domain math for Outpost yields, Frontier Economy/Market Pricing, System Security,
## Sentient Alien Factions, and deterministic Live Galaxy Events (bit-exact with server/galaxy_events.mjs).

const PlanetAppearanceScript = preload("res://core/visuals/planet_appearance.gd")


static func imul32(a: int, b: int) -> int:
	var a_lo: int = a & 0xffff
	var a_hi: int = (a >> 16) & 0xffff
	var b_lo: int = b & 0xffff
	var b_hi: int = (b >> 16) & 0xffff
	return (a_lo * b_lo + (((a_lo * b_hi + a_hi * b_lo) & 0xffff) << 16)) & 0xffffffff


static func event_hash_int(seed_val: int, a: int = 0, b: int = 0, c: int = 0, d: int = 0) -> int:
	var h: int = ((seed_val & 0xffffffff) ^ 0x9e3779b9) & 0xffffffff
	for v in [a, b, c, d]:
		h = imul32(h ^ (int(v) & 0xffffffff), 0x85ebca6b)
		h = (h ^ (h >> 13)) & 0xffffffff
	h = imul32(h, 0xc2b2ae35)
	return (h ^ (h >> 16)) & 0xffffffff


static func get_standing_tier(st_v: int, b_v: int, p_criminal: bool) -> Dictionary:
	if b_v > 0 or p_criminal or st_v <= -60:
		for td in GameCatalog.STANDING_TIERS:
			if String(td.get("id", "")) == "outlaw":
				return td
		return {"id": "outlaw", "label": "OUTLAW", "color": Color(1.0, 0.30, 0.35), "trade_bonus_pct": -0.15}
	for td in GameCatalog.STANDING_TIERS:
		if st_v >= int(td.get("min", -100)) and st_v <= int(td.get("max", 100)):
			return td
	return {"id": "neutral", "label": "NEUTRAL", "color": Color(0.78, 0.85, 0.92), "trade_bonus_pct": 0.0}


static func compute_system_security(gx: int, gy: int, station_sec: int) -> Dictionary:
	var cfg: Dictionary = GameCatalog.SECURITY_CFG
	var radii: Dictionary = cfg.get("zone_radii", {})
	var core_max: float = float(radii.get("core_max_ly", 2.5))
	var low_max: float = float(radii.get("low_sec_max_ly", 5.5))
	var dist_ly: float = Vector2(float(gx), float(gy)).length()

	var base_rating: float = 0.0
	if dist_ly <= core_max:
		base_rating = 1.0 - (dist_ly / maxf(0.1, core_max)) * 0.2
	elif dist_ly <= low_max:
		base_rating = 0.7 - ((dist_ly - core_max) / maxf(0.1, low_max - core_max)) * 0.3
	else:
		base_rating = maxf(0.0, 0.3 - ((dist_ly - low_max) / 6.0) * 0.3)

	var per_pt: float = float(cfg.get("station_security_boost_per_point", 0.045))
	var max_boost: float = float(cfg.get("station_security_max_boost", 0.45))
	var station_boost: float = minf(max_boost, float(station_sec) * per_pt)
	var rating: float = snappedf(clampf(base_rating + station_boost, 0.0, 1.0), 0.01)

	var mon_thresh: int = int(cfg.get("player_monitored_threshold", 6))
	var zone_id: String = "frontier_lawless"
	var player_mon: bool = false
	if dist_ly <= core_max:
		zone_id = "core_monitored"
	elif dist_ly <= low_max or station_sec >= mon_thresh:
		zone_id = "low_sec"
		player_mon = (station_sec >= mon_thresh)

	var zdef: Dictionary = GameCatalog.SECURITY_ZONES.get(zone_id, {})
	var lbl: String = "PLAYER-MONITORED" if (player_mon and dist_ly > low_max) else String(zdef.get("label", "LAWLESS FRONTIER"))
	var col: Color = zdef.get("color", Color(0.95, 0.34, 0.40))
	return {
		"rating": rating,
		"base_rating": snappedf(base_rating, 0.01),
		"station_security": station_sec,
		"station_boost": snappedf(station_boost, 0.01),
		"zone_id": zone_id,
		"label": lbl,
		"short": String(zdef.get("short", "FRONTIER")),
		"color": col,
		"pvp_allowed": bool(zdef.get("pvp_allowed", true)),
		"patrol_enforced": bool(zdef.get("patrol_enforced", false)) or station_sec > 0,
		"monitored": zone_id != "frontier_lawless" or station_sec > 0,
		"player_monitored": player_mon,
		"dist_ly": dist_ly,
	}


static func get_frontier_distance(gx: int, gy: int) -> float:
	return Vector2(float(gx), float(gy)).length()


static func get_frontier_richness_mult(gx: int, gy: int) -> float:
	var ly: float = get_frontier_distance(gx, gy)
	var per_ly: float = float(GameCatalog.ECONOMY.get("frontier_richness_per_ly", 0.15))
	var max_b: float = float(GameCatalog.ECONOMY.get("frontier_richness_max_bonus", 1.20))
	return 1.0 + minf(max_b, ly * per_ly)


static func get_frontier_risk_label(gx: int, gy: int) -> String:
	var ly: float = get_frontier_distance(gx, gy)
	if ly < 1.1:
		return "CORE SPACE"
	if ly < 2.6:
		return "INNER RIM"
	if ly < 5.0:
		return "FRONTIER"
	return "DEEP FRONTIER"


static func get_sector_market_prices(universe_seed: int, gx: int, gy: int, now_sec: float, trade_mult: float, npc_mults: Dictionary = {}) -> Dictionary:
	var win_sec: float = maxf(60.0, float(GameCatalog.ECONOMY.get("market_window_sec", 900.0)))
	var win_id: int = int(floor(now_sec / win_sec))
	var ly: float = get_frontier_distance(gx, gy)
	var frontier_bonus: float = 1.0 + minf(0.35, ly * 0.05)
	var prices: Dictionary = {}
	for ckey in GameCatalog.COMMODITIES.keys():
		var cks := String(ckey)
		var cd: Dictionary = GameCatalog.COMMODITIES[ckey]
		var rng := RandomNumberGenerator.new()
		rng.seed = hash("%d:%d:%d:%d:%s" % [universe_seed, gx, gy, win_id, cks])
		var wave: float = rng.randf_range(0.80, 1.24)
		var npc_m: float = clampf(float(npc_mults.get(cks, 1.0)), 0.5, 2.0) if npc_mults.has(cks) else 1.0
		var sell_p: int = maxi(1, int(roundf(float(cd.get("sell_base", 4)) * wave * frontier_bonus * trade_mult * npc_m)))
		# Enforce buy_p strictly above sell_p AFTER all frontier, trade-deck, and NPC faction multipliers (zero same-station or zero-fuel arbitrage!)
		var raw_buy: int = int(roundf(float(cd.get("buy_base", 7)) * wave * frontier_bonus * maxf(1.0, trade_mult * 0.85) * maxf(1.0, npc_m)))
		var buy_p: int = maxi(sell_p + 2, raw_buy)
		prices[cks] = {
			"sell": sell_p,
			"buy": buy_p,
			"wave": wave,
			"lot_size": int(cd.get("lot_size", 20)),
		}
	return prices


const POWER_GRID_RADIUS_TILES := 12.0


static func evaluate_local_power_grids(
	outposts: Array,
	body_index: int,
	sub_solar_mult: float = 1.0
) -> Dictionary:
	# Clusters planetary buildings into local 12-tile micro-grids around Solar Arrays.
	# Consumers outside 12 tiles of any Solar Array (or on an overloaded cluster) stay unpowered!
	var body_ops: Array[Dictionary] = []
	for o in outposts:
		if not (o is Dictionary) or int(o.get("body_index", -1)) != body_index:
			continue
		body_ops.append(o)

	var r2: float = POWER_GRID_RADIUS_TILES * POWER_GRID_RADIUS_TILES
	var solars: Array[Dictionary] = []
	for i in range(body_ops.size()):
		if String(body_ops[i].get("type", "")) == "solar_array":
			solars.append({"idx": i, "x": float(body_ops[i].get("tile_x", 0)), "y": float(body_ops[i].get("tile_y", 0))})

	# 1. Connected components of Solar Arrays within 12 tiles
	var solar_comp: Dictionary = {}
	var clusters: Array[Dictionary] = []
	for si in range(solars.size()):
		if solar_comp.has(si):
			continue
		var cid := clusters.size()
		var q: Array[int] = [si]
		solar_comp[si] = cid
		var members: Array[int] = []
		while not q.is_empty():
			var cur: int = q.pop_front()
			members.append(cur)
			var sx: float = float(solars[cur]["x"])
			var sy: float = float(solars[cur]["y"])
			for sj in range(solars.size()):
				if solar_comp.has(sj):
					continue
				var dx: float = float(solars[sj]["x"]) - sx
				var dy: float = float(solars[sj]["y"]) - sy
				if dx * dx + dy * dy <= r2:
					solar_comp[sj] = cid
					q.append(sj)
		var p_def: Dictionary = GameCatalog.BUILDINGS.get("solar_array", {})
		var per_s: int = maxi(1, int(roundf(float(p_def.get("power", 3)) * sub_solar_mult)))
		clusters.append({
			"id": cid,
			"solar_indices": members,
			"net_power": members.size() * per_s,
			"building_indices": [],
		})

	# 2. Assign each non-solar consumer to the nearest Solar Array within 12 tiles
	var bldg_cluster: Dictionary = {}
	var bldg_powered: Dictionary = {}
	var unpowered_count: int = 0
	for i in range(body_ops.size()):
		var o: Dictionary = body_ops[i]
		var bkey: String = String(o.get("type", "solar_array"))
		var bdef: Dictionary = GameCatalog.BUILDINGS.get(bkey, {})
		var tx: int = int(o.get("tile_x", 0))
		var ty: int = int(o.get("tile_y", 0))
		var tstr := "%d,%d" % [tx, ty]
		if bkey == "solar_array":
			bldg_powered[tstr] = true
			continue
		var p_val: int = int(bdef.get("power", 0))
		if p_val >= 0:
			bldg_powered[tstr] = true
			continue
		var best_cid := -1
		var best_d2 := r2 + 0.001
		for si in range(solars.size()):
			var dx: float = float(tx) - float(solars[si]["x"])
			var dy: float = float(ty) - float(solars[si]["y"])
			var d2: float = dx * dx + dy * dy
			if d2 <= r2 and d2 < best_d2:
				best_d2 = d2
				best_cid = int(solar_comp[si])
		bldg_cluster[i] = best_cid
		if best_cid >= 0:
			clusters[best_cid]["net_power"] = int(clusters[best_cid]["net_power"]) + p_val
			(clusters[best_cid]["building_indices"] as Array).append(i)

	for i in range(body_ops.size()):
		var o: Dictionary = body_ops[i]
		var bkey: String = String(o.get("type", "solar_array"))
		var bdef: Dictionary = GameCatalog.BUILDINGS.get(bkey, {})
		var p_val: int = int(bdef.get("power", 0))
		if p_val >= 0:
			continue
		var tx: int = int(o.get("tile_x", 0))
		var ty: int = int(o.get("tile_y", 0))
		var tstr := "%d,%d" % [tx, ty]
		var cid: int = int(bldg_cluster.get(i, -1))
		var ok: bool = cid >= 0 and int(clusters[cid]["net_power"]) >= 0
		bldg_powered[tstr] = ok
		if not ok:
			unpowered_count += 1

	return {
		"body_ops": body_ops,
		"bldg_powered": bldg_powered,
		"unpowered_count": unpowered_count,
		"clusters": clusters,
	}


static func compute_outpost_yield(
	universe_seed: int,
	gx: int,
	gy: int,
	body_index: int,
	delta: Dictionary,
	body_biome: String,
	now_sec: float
) -> Dictionary:
	var net_power: int = 0
	var ore_per_min: float = 0.0
	var fuel_per_min: float = 0.0
	var ore_cap: int = GameCatalog.BASE_ORE_CAP
	var fuel_cap: int = GameCatalog.BASE_FUEL_CAP
	var module_count: int = 0
	var refineries: int = 0
	var defense: int = 0
	var has_warp_relay: bool = false

	var sub_solar_mult: float = 1.0
	var sub_ext_mult: float = 1.0
	var sub_ref_mult: float = 1.0
	if body_biome != "" and body_index > 0:
		var app: Dictionary = PlanetAppearanceScript.get_body_appearance(universe_seed, gx, gy, body_index, body_biome)
		sub_solar_mult = float(app.get("solar_mult", 1.0))
		sub_ext_mult = float(app.get("extractor_mult", 1.0))
		sub_ref_mult = float(app.get("refinery_mult", 1.0))

	var grid_eval: Dictionary = evaluate_local_power_grids(delta.get("outposts", []), body_index, sub_solar_mult)
	var bldg_powered: Dictionary = grid_eval["bldg_powered"]
	var unpowered_count: int = int(grid_eval["unpowered_count"])

	for o in grid_eval["body_ops"]:
		var bkey: String = String(o.get("type", "solar_array"))
		var bdef: Dictionary = GameCatalog.BUILDINGS.get(bkey, {})
		if bdef.is_empty():
			continue
		var p_val: int = int(bdef["power"])
		if bkey == "solar_array" and p_val > 0:
			p_val = maxi(1, int(roundf(float(p_val) * sub_solar_mult)))
		net_power += p_val
		var tstr := "%d,%d" % [int(o.get("tile_x", 0)), int(o.get("tile_y", 0))]
		var is_pwr: bool = bool(bldg_powered.get(tstr, true))
		ore_cap += int(bdef.get("ore_cap", 0))
		fuel_cap += int(bdef.get("fuel_cap", 0))
		module_count += 1
		if is_pwr:
			ore_per_min += float(bdef["ore_per_min"]) * sub_ext_mult
			fuel_per_min += float(bdef["fuel_per_min"]) * sub_ref_mult
			defense += int(bdef.get("defense", 0))
			if bkey == "fuel_refinery":
				refineries += 1
			elif bkey == "warp_relay":
				has_warp_relay = true

	var ledgers: Dictionary = delta.get("outpost_ledgers", {})
	var bkey_str: String = str(body_index)
	var ledger: Dictionary = ledgers.get(bkey_str, {
		"body_index": body_index,
		"last_collected_at_sec": now_sec,
		"stored_ore": 0.0,
		"stored_fuel": 0.0,
	})
	var pending_ore: float = float(ledger.get("stored_ore", 0.0))
	var pending_fuel: float = float(ledger.get("stored_fuel", 0.0))
	if module_count > 0 and (ore_per_min > 0.0 or fuel_per_min > 0.0):
		var elapsed_min: float = maxf(0.0, (now_sec - float(ledger.get("last_collected_at_sec", now_sec))) / 60.0)
		pending_ore = minf(float(ore_cap), pending_ore + elapsed_min * ore_per_min)
		pending_fuel = minf(float(fuel_cap), pending_fuel + elapsed_min * fuel_per_min)

	return {
		"module_count": module_count,
		"net_power": net_power,
		"ore_per_min": ore_per_min,
		"fuel_per_min": fuel_per_min,
		"ore_cap": ore_cap,
		"fuel_cap": fuel_cap,
		"refineries": refineries,
		"defense": defense,
		"has_warp_relay": has_warp_relay,
		"pending_ore": pending_ore,
		"pending_fuel": pending_fuel,
		"bldg_powered": bldg_powered,
		"unpowered_count": unpowered_count,
	}


static func get_sector_faction(gx: int, gy: int) -> Dictionary:
	var min_ly: float = float(GameCatalog.FACTIONS_CFG.get("frontier_min_ly", 4.0))
	var dist_ly: float = Vector2(float(gx), float(gy)).length()
	if dist_ly < min_ly:
		return {"present": false}
	var fkey: String = "vexari"
	if gx >= 0 and gy <= 1:
		fkey = "vexari"
	elif gx < 0 and gy <= 0:
		fkey = "kethril"
	else:
		fkey = "aurelian"
	var fd: Dictionary = GameCatalog.FACTIONS.get(fkey, {})
	if fd.is_empty():
		return {"present": false}
	var out: Dictionary = fd.duplicate(true)
	out["present"] = true
	out["danger_level"] = clampi(1 + int(floorf((dist_ly - min_ly) * 0.45)), 1, 5)
	return out


static func get_bloom_info(universe_seed: int, gx: int, gy: int, now_sec: float, bloom_schedule: Dictionary) -> Dictionary:
	var ev_cfg: Dictionary = GameCatalog.GALAXY_EVENTS
	var win_sec: int = maxi(60, int(bloom_schedule.get("window_sec", int(ev_cfg.get("bloom_window_sec", 1200)))))
	var mod_val: int = maxi(2, int(bloom_schedule.get("mod", int(ev_cfg.get("bloom_mod", 5)))))
	var window_id: int = int(floor(now_sec / float(win_sec)))
	var ends_at: float = float((window_id + 1) * win_sec)
	var rem: int = maxi(0, int(ends_at - now_sec))
	var active: bool = false
	if gx == 0 and gy == 0 and (window_id % 2) == 0:
		active = true
	else:
		active = (event_hash_int(universe_seed, gx, gy, window_id, 4242) % mod_val) == 0
	var y_mult: int = int(ev_cfg.get("bloom_yield_mult", 2))
	var b_cry: int = int(ev_cfg.get("bloom_bonus_crystals", 4))
	return {
		"active": active,
		"window_id": window_id,
		"remaining_sec": rem,
		"ends_at_sec": ends_at,
		"yield_mult": y_mult if active else 1,
		"bonus_crystals": b_cry if active else 0,
	}


static func get_solar_flare_state(universe_seed: int, gx: int, gy: int, now_sec: float, cached_ev: Dictionary) -> Dictionary:
	var ev_cfg: Dictionary = GameCatalog.GALAXY_EVENTS
	var period: int = maxi(60, int(ev_cfg.get("flare_period_sec", 210)))
	var warn_sec: int = int(ev_cfg.get("flare_warning_sec", 20))
	var active_sec: int = int(ev_cfg.get("flare_active_sec", 18))
	var offset: int = event_hash_int(universe_seed, gx, gy, 9103, 0) % period
	if not cached_ev.is_empty():
		var sf: Dictionary = cached_ev.get("solar_flare", {})
		if not sf.is_empty():
			period = maxi(60, int(sf.get("period_sec", period)))
			warn_sec = int(sf.get("warning_sec", warn_sec))
			active_sec = int(sf.get("active_sec", active_sec))
			offset = int(sf.get("phase_offset_sec", offset))

	var cycle_pos: float = fposmod(now_sec + float(offset), float(period))
	var warn_start: float = float(period - warn_sec - active_sec)
	var active_start: float = float(period - active_sec)

	var phase: String = "calm"
	var phase_rem: float = warn_start - cycle_pos
	var next_in: float = active_start - cycle_pos
	var active_progress: float = 0.0
	if cycle_pos >= active_start:
		phase = "active"
		phase_rem = float(period) - cycle_pos
		next_in = 0.0
		active_progress = clampf((cycle_pos - active_start) / maxf(float(active_sec), 1.0), 0.0, 1.0)
	elif cycle_pos >= warn_start:
		phase = "warning"
		phase_rem = active_start - cycle_pos
		next_in = active_start - cycle_pos

	return {
		"phase": phase,
		"phase_remaining_sec": maxi(0, int(ceil(phase_rem))),
		"next_flare_in_sec": maxi(0, int(ceil(next_in))),
		"active_progress": active_progress,
		"warning_progress": clampf((cycle_pos - warn_start) / maxf(float(warn_sec), 1.0), 0.0, 1.0) if phase == "warning" else 0.0,
	}


static func get_sector_wrecks(
	universe_seed: int,
	gx: int,
	gy: int,
	now_sec: float,
	cached_ev: Dictionary,
	claimed_wrecks: Dictionary
) -> Array[Dictionary]:
	if not cached_ev.is_empty():
		var cached_wrecks: Array = cached_ev.get("wrecks", [])
		if not cached_wrecks.is_empty() and float(cached_wrecks[0].get("expires_at_sec", 0.0)) > now_sec:
			var out_c: Array[Dictionary] = []
			for w in cached_wrecks:
				if w is Dictionary:
					var wd: Dictionary = (w as Dictionary).duplicate(true)
					var wid: String = String(wd.get("id", ""))
					if claimed_wrecks.has(wid):
						wd["claimed"] = true
						wd["claimed_by"] = String(claimed_wrecks[wid])
					out_c.append(wd)
			return out_c

	var ev_cfg: Dictionary = GameCatalog.GALAXY_EVENTS
	var win_sec: int = maxi(60, int(ev_cfg.get("wreck_window_sec", 1200)))
	var window_id: int = int(floor(now_sec / float(win_sec)))
	var expires_at: float = float((window_id + 1) * win_sec)
	var prefixes: Array = ev_cfg.get("wreck_prefixes", ["ISV", "CSV", "ARC"])
	var names: Array = ev_cfg.get("wreck_names", ["Vanguard", "Icarus", "Meridian"])
	var classes: Array = ev_cfg.get("wreck_classes", [])
	var wreck_count: int = int(ev_cfg.get("wrecks_per_sector", 2))
	if classes.is_empty():
		return []
	var out: Array[Dictionary] = []
	for slot in range(wreck_count):
		var h0: int = event_hash_int(universe_seed, gx, gy, window_id, 5500 + slot * 37)
		var h1: int = event_hash_int(universe_seed, gx, gy, window_id, 6600 + slot * 53)
		var h2: int = event_hash_int(universe_seed, gx, gy, window_id, 7700 + slot * 71)
		var cls: Dictionary = classes[h0 % classes.size()]
		var pref: String = prefixes[(h0 >> 4) % prefixes.size()]
		var nm: String = names[(h0 >> 9) % names.size()]
		var wid: String = "wrk_%d_%d_%d_%d" % [gx, gy, window_id, slot]
		var orb_r: float = 1280.0 + float(slot) * 1150.0 + float(h1 % 721)
		var orb_p: float = float(h2 % 100000) / 100000.0 * TAU
		var ang_spd: float = (1.0 if (slot % 2 == 0) else -1.0) * (0.008 + float((h1 >> 3) % 100000) / 100000.0 * 0.012)
		var iron_rng: Array = cls["iron"]
		var ti_rng: Array = cls["titanium"]
		var cry_rng: Array = cls["crystal"]
		var fuel_rng: Array = cls["fuel"]
		var cred_rng: Array = cls["credits"]
		var is_cl: bool = claimed_wrecks.has(wid)
		out.append({
			"id": wid,
			"name": "%s %s" % [pref, nm],
			"hull_class": cls["key"],
			"label": cls["label"],
			"orbit_radius": orb_r,
			"orbit_phase": orb_p,
			"angular_speed": ang_spd,
			"reward_iron": int(iron_rng[0]) + ((h1 >> 5) % (int(iron_rng[1]) - int(iron_rng[0]) + 1)),
			"reward_titanium": int(ti_rng[0]) + ((h1 >> 9) % (int(ti_rng[1]) - int(ti_rng[0]) + 1)),
			"reward_crystal": int(cry_rng[0]) + ((h2 >> 4) % (int(cry_rng[1]) - int(cry_rng[0]) + 1)),
			"reward_fuel": int(fuel_rng[0]) + ((h2 >> 8) % (int(fuel_rng[1]) - int(fuel_rng[0]) + 1)),
			"reward_credits": int(cred_rng[0]) + ((h2 >> 12) % (int(cred_rng[1]) - int(cred_rng[0]) + 1)),
			"expires_at_sec": expires_at,
			"claimed": is_cl,
			"claimed_by": String(claimed_wrecks.get(wid, "")) if is_cl else "",
		})
	return out
