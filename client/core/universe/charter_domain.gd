class_name CharterDomain
extends RefCounted

## Pure domain logic for Milestone 10.1 / 10.1B:
## - Physicalized Item / Kit helpers (strictly respecting Ship Hold vs. Citadel Vault location)
## - Data-Driven Drop-Rate Rolls (with casual-friendly first-Quantum-Core pity guarantee)
## - Ground & Orbital Kit Fabrication
## - Frontier Charter 10-Tier Progression evaluation, retroactive credit & reward claims


static func needs_first_quantum_core_pity(us: Node) -> bool:
	if not bool(GameCatalog.DROP_RATES.get("first_qcore_pity", true)):
		return false
	return (
		get_accessible_item_count(us, "quantum_core", true) == 0
		and not bool(us.charter_progress.get("recover_qcore", false))
	)


static func roll_drop(us: Node, rate_key: String, bonus_chance: float = 0.0, allow_first_qcore_pity: bool = false) -> bool:
	if allow_first_qcore_pity and needs_first_quantum_core_pity(us):
		return true
	var p: float = clampf(GameCatalog.drop_rate(rate_key, 0.0) + bonus_chance, 0.0, 1.0)
	if p >= 1.0:
		return true
	if p <= 0.0:
		return false
	return randf() < p


static func get_item_qty(bag: Dictionary, item_id: String) -> int:
	return maxi(0, int(bag.get(item_id, 0)))


static func add_item(bag: Dictionary, item_id: String, qty: int) -> int:
	if item_id == "" or qty <= 0:
		return 0
	bag[item_id] = get_item_qty(bag, item_id) + qty
	return qty


static func consume_item(bag: Dictionary, item_id: String, qty: int) -> bool:
	if qty <= 0:
		return true
	var cur: int = get_item_qty(bag, item_id)
	if cur < qty:
		return false
	var nxt: int = cur - qty
	if nxt <= 0:
		bag.erase(item_id)
	else:
		bag[item_id] = nxt
	return true


static func get_accessible_item_count(us: Node, item_id: String, include_citadel: bool) -> int:
	var total: int = get_item_qty(us.ship_items, item_id)
	if include_citadel:
		total += get_item_qty(us.carrier_items, item_id)
	return total


static func spend_accessible_item(us: Node, item_id: String, qty: int, include_citadel: bool) -> bool:
	if qty <= 0:
		return true
	if get_accessible_item_count(us, item_id, include_citadel) < qty:
		return false
	var from_ship: int = mini(get_item_qty(us.ship_items, item_id), qty)
	if from_ship > 0:
		consume_item(us.ship_items, item_id, from_ship)
	var rem: int = qty - from_ship
	if rem > 0 and include_citadel:
		consume_item(us.carrier_items, item_id, rem)
	return true


static func transfer_item(src_bag: Dictionary, dst_bag: Dictionary, item_id: String, qty: int) -> int:
	var avail: int = get_item_qty(src_bag, item_id)
	var moved: int = mini(avail, maxi(0, qty))
	if moved <= 0:
		return 0
	consume_item(src_bag, item_id, moved)
	add_item(dst_bag, item_id, moved)
	return moved


static func _get_local_surface_silo_ore(us: Node) -> int:
	if String(us.saved_scene_mode) != "surface" or int(us.landed_body_index) <= 0:
		return 0
	var sys_d: Dictionary = us.get_system_delta(int(us.current_gx), int(us.current_gy))
	var ledgers: Dictionary = sys_d.get("outpost_ledgers", {})
	var bkey := str(int(us.landed_body_index))
	if ledgers.has(bkey) and ledgers[bkey] is Dictionary:
		return maxi(0, int(floor(float((ledgers[bkey] as Dictionary).get("stored_ore", 0.0)))))
	return 0


static func _spend_local_surface_silo_ore(us: Node, amount: int) -> int:
	if amount <= 0 or String(us.saved_scene_mode) != "surface" or int(us.landed_body_index) <= 0:
		return 0
	var sys_d: Dictionary = us.get_system_delta(int(us.current_gx), int(us.current_gy))
	var ledgers: Dictionary = sys_d.get("outpost_ledgers", {})
	var bkey := str(int(us.landed_body_index))
	if not (ledgers.has(bkey) and ledgers[bkey] is Dictionary):
		return 0
	var led: Dictionary = ledgers[bkey]
	var avail: int = maxi(0, int(floor(float(led.get("stored_ore", 0.0)))))
	var take: int = mini(avail, amount)
	if take > 0:
		led["stored_ore"] = maxf(0.0, float(led.get("stored_ore", 0.0)) - float(take))
	return take


static func can_afford_ground_recipe(us: Node, recipe_key: String, allow_citadel: bool = false, station_vault: Dictionary = {}) -> bool:
	var rec: Dictionary = GameCatalog.GROUND_RECIPES.get(recipe_key, {})
	if rec.is_empty():
		return false
	if bool(us.sandbox_mode):
		return true
	var fe: int = int(us.inventory.get("iron", 0))
	var ti: int = int(us.inventory.get("titanium", 0))
	var cry: int = int(us.inventory.get("crystal", 0))
	if not allow_citadel:
		fe += _get_local_surface_silo_ore(us)
	if allow_citadel:
		fe += int(us.carrier_vault.get("iron", 0))
		ti += int(us.carrier_vault.get("titanium", 0))
		cry += int(us.carrier_vault.get("crystal", 0))
	if not station_vault.is_empty():
		fe += int(station_vault.get("iron", 0))
		ti += int(station_vault.get("titanium", 0))
		cry += int(station_vault.get("crystal", 0))
	if fe < int(rec.get("cost_iron", 0)) or ti < int(rec.get("cost_titanium", 0)) or cry < int(rec.get("cost_crystal", 0)):
		return false
	var req_items: Dictionary = rec.get("cost_items", {})
	for ik in req_items.keys():
		if get_accessible_item_count(us, String(ik), allow_citadel) < int(req_items[ik]):
			return false
	return true


static func craft_ground_recipe(us: Node, recipe_key: String, allow_citadel: bool = false, station_vault: Dictionary = {}) -> Dictionary:
	var rec: Dictionary = GameCatalog.GROUND_RECIPES.get(recipe_key, {})
	if rec.is_empty():
		return {"ok": false, "msg": "UNKNOWN RECIPE"}
	if not can_afford_ground_recipe(us, recipe_key, allow_citadel, station_vault):
		return {"ok": false, "msg": "INSUFFICIENT LOCAL ORE OR QUANTUM CORE!"}

	var stn_spent := {"iron": 0, "titanium": 0, "crystal": 0}
	var silo_iron_spent: int = 0
	if not bool(us.sandbox_mode):
		for ore_k in ["iron", "titanium", "crystal"]:
			var rem: int = int(rec.get("cost_" + ore_k, 0))
			if rem <= 0:
				continue
			var from_hold: int = mini(int(us.inventory.get(ore_k, 0)), rem)
			if from_hold > 0:
				us.inventory[ore_k] = int(us.inventory.get(ore_k, 0)) - from_hold
				rem -= from_hold
			if rem > 0 and ore_k == "iron" and not allow_citadel:
				var taken_silo := _spend_local_surface_silo_ore(us, rem)
				silo_iron_spent += taken_silo
				rem -= taken_silo
			if rem > 0 and allow_citadel:
				var from_car: int = mini(int(us.carrier_vault.get(ore_k, 0)), rem)
				if from_car > 0:
					us.carrier_vault[ore_k] = int(us.carrier_vault.get(ore_k, 0)) - from_car
					rem -= from_car
			if rem > 0 and not station_vault.is_empty():
				var from_st: int = mini(int(station_vault.get(ore_k, 0)), rem)
				if from_st > 0:
					stn_spent[ore_k] = from_st
					rem -= from_st
		var req_items: Dictionary = rec.get("cost_items", {})
		for ik in req_items.keys():
			spend_accessible_item(us, String(ik), int(req_items[ik]), allow_citadel)

	var out_item: String = String(rec.get("output_item", ""))
	var out_qty: int = maxi(1, int(rec.get("output_qty", 1)))
	add_item(us.ship_items, out_item, out_qty)
	if out_item == "station_core_kit":
		us.record_charter_step("craft_core_kit")
	elif out_item == "station_module_kit":
		us.record_charter_step("craft_frame_kits")
	us.mark_dirty()
	return {
		"ok": true,
		"item_id": out_item,
		"qty": out_qty,
		"station_spent": stn_spent,
		"silo_iron_spent": silo_iron_spent,
		"msg": "FABRICATED %dx %s!" % [out_qty, String(GameCatalog.ITEMS.get(out_item, {}).get("name", out_item)).to_upper()],
	}


static func evaluate_retroactive_progress(us: Node) -> bool:
	var changed_box: Array[bool] = [false]
	var prog: Dictionary = us.charter_progress
	var mark_step := func(sid: String) -> void:
		if not bool(prog.get(sid, false)):
			prog[sid] = true
			changed_box[0] = true

	# Tier 1: Mined asteroid or landed on planet
	if not us.mined_asteroids.is_empty() or int(us.inventory.get("iron", 0)) > 20 or int(us.carrier_vault.get("iron", 0)) > 30:
		mark_step.call("mine_or_scoop")
	if int(us.landed_body_index) > 0 or not us.explored_planet_sectors.is_empty():
		mark_step.call("land_planet")

	# Scan system deltas ONLY for structures owned by this pilot (never credit NPC or other players' bases!)
	var my_name_lc: String = String(us.player_name).strip_edges().to_lower()
	var is_mine := func(entry: Dictionary) -> bool:
		if bool(entry.get("is_npc", false)):
			return false
		var owner_lc: String = String(entry.get("owner", "")).strip_edges().to_lower()
		if owner_lc != "":
			return owner_lc == my_name_lc
		return String(entry.get("id", "")).begins_with("local_")

	var has_solar: bool = false
	var has_ext: bool = false
	var has_gfab: bool = false
	var has_station: bool = false
	var has_stn_solar: bool = false
	var has_stn_fab: bool = false
	var has_courier: bool = false
	var has_interior_or_res: bool = false
	var has_survey_or_fob: bool = false
	var has_drydock_3: bool = false
	var has_jump_gate: bool = false
	var has_deep_frontier: bool = false

	for dk in us.system_deltas.keys():
		var d = us.system_deltas[dk]
		if not (d is Dictionary):
			continue
		var disc_raw = d.get("discovered_by", null)
		var disc_lc: String = String(disc_raw).strip_edges().to_lower() if disc_raw != null else ""
		if disc_lc != "" and disc_lc == my_name_lc and Vector2(float(d.get("gx", 0)), float(d.get("gy", 0))).length() >= 4.0:
			has_deep_frontier = true
		for o in d.get("outposts", []):
			if not (o is Dictionary) or not is_mine.call(o):
				continue
			var ot: String = String(o.get("type", ""))
			if ot == "solar_array":
				has_solar = true
			elif ot == "ore_extractor":
				has_ext = true
			elif ot == "ground_fabricator":
				has_gfab = true
			elif ot == "survey_beacon" or ot == "fob_pad":
				has_survey_or_fob = true
		for st in d.get("stations", []):
			if not (st is Dictionary) or not is_mine.call(st):
				continue
			has_station = true
			var dd_cnt: int = 0
			for m in st.get("modules", []):
				if not (m is Dictionary):
					continue
				var mt: String = String(m.get("type", ""))
				if mt == "solar_wing":
					has_stn_solar = true
				elif mt == "fabricator_bay":
					has_stn_fab = true
				elif mt == "capship_drydock":
					dd_cnt += 1
				elif mt == "jump_gate":
					has_jump_gate = true
			if dd_cnt >= 3:
				has_drydock_3 = true
			var ic = st.get("interior_components", {})
			if ic is Dictionary and not (ic as Dictionary).is_empty():
				has_interior_or_res = true
			var rsh = st.get("research", {})
			if rsh is Dictionary:
				for rk in (rsh as Dictionary).keys():
					if int(rsh[rk]) > 0:
						has_interior_or_res = true
		var lrs = d.get("logistics_routes", [])
		if lrs is Array:
			for lr in lrs:
				if lr is Dictionary and is_mine.call(lr):
					has_courier = true
					break

	if has_solar and has_ext:
		mark_step.call("build_power_ext")
		mark_step.call("land_planet")
	if has_gfab:
		mark_step.call("build_ground_fab")
		mark_step.call("land_planet")
	if get_accessible_item_count(us, "quantum_core", true) > 0 or has_station:
		mark_step.call("recover_qcore")
	if get_accessible_item_count(us, "station_core_kit", true) > 0 or has_station:
		mark_step.call("craft_core_kit")
	if get_accessible_item_count(us, "station_module_kit", true) > 0 or (has_station and (has_stn_solar or has_stn_fab)):
		mark_step.call("craft_frame_kits")
	if has_station:
		mark_step.call("found_station")
	if has_stn_solar and has_stn_fab:
		mark_step.call("build_orbital_fab")
	if has_courier:
		mark_step.call("assign_courier")
	if has_interior_or_res:
		mark_step.call("upgrade_interior")
	if Vector2(float(us.current_gx), float(us.current_gy)).length() >= 2.0:
		mark_step.call("reach_frontier")
	else:
		for dk in us.system_deltas.keys():
			var d = us.system_deltas[dk]
			if d is Dictionary and Vector2(float(d.get("gx", 0)), float(d.get("gy", 0))).length() >= 2.0:
				mark_step.call("reach_frontier")
				break

	# Tiers 6-10 retroactive evaluation!
	if has_survey_or_fob:
		mark_step.call("deploy_survey_or_fob")
	if not us.slain_planet_bosses.is_empty() or int(us.capship_blueprint_fragments) > 0:
		mark_step.call("slay_toxic_hulk")
	if get_accessible_item_count(us, "sovereign_core", true) > 0:
		mark_step.call("salvage_space_wreck")
	if not us.alien_blueprints.is_empty():
		mark_step.call("defeat_space_enemy")
		mark_step.call("defeat_alien_boss")
	if has_drydock_3:
		mark_step.call("build_capship_drydock")
	if bool(us.capship_owned):
		mark_step.call("own_capship")
	if us.capship_modules is Dictionary and (us.capship_modules as Dictionary).size() >= 3:
		mark_step.call("fit_capship_modules")
	if has_jump_gate or has_deep_frontier or Vector2(float(us.current_gx), float(us.current_gy)).length() >= 4.0:
		mark_step.call("build_jump_gate_deep")
	return changed_box[0]


static func is_tier_complete(us: Node, tier_dict: Dictionary) -> bool:
	var steps: Array = tier_dict.get("steps", [])
	if steps.is_empty():
		return false
	for st in steps:
		if not bool(us.charter_progress.get(String(st.get("id", "")), false)):
			return false
	return true


static func get_active_objective_summary(us: Node) -> Dictionary:
	for t in GameCatalog.CHARTER_TIERS:
		var tid: String = String(t.get("id", ""))
		var claimed: bool = bool(us.charter_claimed.get(tid, false))
		var complete: bool = is_tier_complete(us, t)
		if not claimed:
			var done_cnt: int = 0
			var next_step_label: String = ""
			var steps: Array = t.get("steps", [])
			for st in steps:
				var sid: String = String(st.get("id", ""))
				if bool(us.charter_progress.get(sid, false)):
					done_cnt += 1
				elif next_step_label == "":
					next_step_label = String(st.get("label", ""))
			return {
				"all_done": false,
				"tier_id": tid,
				"tier_num": int(t.get("tier", 1)),
				"title": String(t.get("title", "")),
				"done_count": done_cnt,
				"total_count": steps.size(),
				"ready_to_claim": complete,
				"next_step": "READY TO CLAIM REWARD!" if complete else next_step_label,
				"reward_text": String(t.get("reward_text", "")),
			}
	return {
		"all_done": true,
		"tier_id": "",
		"tier_num": GameCatalog.CHARTER_TIERS.size(),
		"title": "FRONTIER CHARTER COMPLETE!",
		"done_count": GameCatalog.CHARTER_TIERS.size(),
		"total_count": GameCatalog.CHARTER_TIERS.size(),
		"ready_to_claim": false,
		"next_step": "All %d Charter Tiers complete — you are a Far Meridian Commander!" % GameCatalog.CHARTER_TIERS.size(),
		"reward_text": "",
	}


static func claim_tier_reward(us: Node, tier_id: String) -> Dictionary:
	if bool(us.charter_claimed.get(tier_id, false)):
		return {"ok": false, "msg": "TIER REWARD ALREADY CLAIMED"}
	var target_tier: Dictionary = {}
	for t in GameCatalog.CHARTER_TIERS:
		if String(t.get("id", "")) == tier_id:
			target_tier = t
			break
	if target_tier.is_empty():
		return {"ok": false, "msg": "UNKNOWN CHARTER TIER"}
	if not is_tier_complete(us, target_tier):
		return {"ok": false, "msg": "COMPLETE ALL STEPS IN THIS TIER FIRST"}

	var rew: Dictionary = target_tier.get("reward", {})
	var cr: int = int(rew.get("credits", 0))
	if cr > 0:
		us.credits += cr
	for ore_k in ["iron", "titanium", "crystal"]:
		var amt: int = int(rew.get(ore_k, 0))
		if amt <= 0:
			continue
		if String(us.active_ship_class) == "carrier":
			us.carrier_vault[ore_k] = int(us.carrier_vault.get(ore_k, 0)) + amt
		else:
			# Route Charter reward ore into ship hold up to cap, and overflow cleanly into Citadel Vault so small landers never cargo-lock!
			var free_h: int = maxi(0, int(us.get_cargo_cap()) - int(us.get_cargo_used()))
			var to_hold: int = mini(amt, free_h)
			if to_hold > 0:
				us.inventory[ore_k] = int(us.inventory.get(ore_k, 0)) + to_hold
			var to_vault: int = amt - to_hold
			if to_vault > 0:
				us.carrier_vault[ore_k] = int(us.carrier_vault.get(ore_k, 0)) + to_vault
	var items_rew: Dictionary = rew.get("items", {})
	for ik in items_rew.keys():
		add_item(us.ship_items, String(ik), int(items_rew[ik]))

	us.charter_claimed[tier_id] = true
	us.mark_dirty()
	return {
		"ok": true,
		"msg": "★ CLAIMED %s (%s)!" % [String(target_tier.get("title", tier_id)), String(target_tier.get("reward_text", ""))],
	}
