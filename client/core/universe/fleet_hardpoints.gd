class_name FleetHardpoints
extends RefCounted

## Unified modular hardpoint domain service shared by Citadel Carrier & Sovereign Capital Ship.


static func empty_bonuses() -> Dictionary:
	return {
		"shield_bonus": 0.0,
		"shield_regen_bonus": 0.0,
		"weapon_mult": 1.0,
		"pd_range_bonus": 0.0,
		"pd_cd_mult": 1.0,
		"thrust_mult": 1.0,
		"turn_mult": 1.0,
		"fuel_bonus": 0.0,
		"fuel_cap_bonus": 0.0,
		"vault_bonus": 0,
		"hull_bonus": 0.0,
		"fuel_regen_per_sec": 0.0,
		"fuel_synth_per_sec": 0.0,
		"hull_regen_per_sec": 0.0,
		"count": 0,
	}


static func compute_module_bonuses(modules_dict: Dictionary) -> Dictionary:
	var shield_b: float = 0.0
	var shield_regen_b: float = 0.0
	var weapon_b: float = 1.0
	var pd_range_b: float = 0.0
	var pd_cd_m: float = 1.0
	var thrust_m: float = 1.0
	var fuel_b: float = 0.0
	var vault_b: int = 0
	var hull_b: float = 0.0
	var fuel_regen: float = 0.0
	var hull_regen: float = 0.0
	for sl_k in modules_dict.keys():
		var mk: String = String(modules_dict[sl_k])
		var sp: Dictionary = GameCatalog.CAPSHIP_MODULES.get(mk, {})
		if sp.is_empty():
			continue
		shield_b += float(sp.get("shield_bonus", 0.0))
		shield_regen_b += float(sp.get("shield_regen_bonus", 0.0))
		weapon_b += float(sp.get("weapon_mult_bonus", 0.0))
		pd_range_b += float(sp.get("pd_range_bonus", 0.0))
		if sp.has("pd_cd_mult"):
			pd_cd_m *= float(sp["pd_cd_mult"])
		thrust_m += float(sp.get("thrust_mult_bonus", 0.0))
		fuel_b += float(sp.get("fuel_bonus", 0.0))
		vault_b += int(sp.get("vault_bonus", 0))
		hull_b += float(sp.get("hull_bonus", 0.0))
		fuel_regen += float(sp.get("fuel_regen_per_sec", 0.0))
		hull_regen += float(sp.get("hull_regen_per_sec", 0.0))
	return {
		"shield_bonus": shield_b,
		"shield_regen_bonus": shield_regen_b,
		"weapon_mult": weapon_b,
		"pd_range_bonus": pd_range_b,
		"pd_cd_mult": clampf(pd_cd_m, 0.35, 1.0),
		"thrust_mult": thrust_m,
		"fuel_bonus": fuel_b,
		"vault_bonus": vault_b,
		"hull_bonus": hull_b,
		"fuel_regen_per_sec": fuel_regen,
		"hull_regen_per_sec": hull_regen,
		"count": modules_dict.size(),
	}


static func compute_vault_cap(base_cap: int, modules_dict: Dictionary) -> int:
	return base_cap + int(compute_module_bonuses(modules_dict).get("vault_bonus", 0))


static func compute_ship_caps(ship_key: String, default_fuel: float, default_hull: float, modules_dict: Dictionary) -> Dictionary:
	var spec: Dictionary = GameCatalog.SHIPS.get(ship_key, {})
	var b: Dictionary = compute_module_bonuses(modules_dict)
	return {
		"max_fuel": float(spec.get("fuel_cap", default_fuel)) + float(b["fuel_bonus"]),
		"max_hull": float(spec.get("hull_cap", default_hull)) + float(b["hull_bonus"]),
	}


static func install_module(us: Node, target_modules: Dictionary, slot_id: String, mod_key: String) -> Dictionary:
	var sp: Dictionary = GameCatalog.CAPSHIP_MODULES.get(mod_key, {})
	if sp.is_empty() or slot_id == "":
		return {"ok": false, "error": "Invalid capship module or slot"}
	var c_fe: int = int(sp.get("cost_iron", 30))
	var c_ti: int = int(sp.get("cost_titanium", 15))
	var c_cry: int = int(sp.get("cost_crystal", 5))
	if not bool(us.sandbox_mode):
		if int(us.get_combined_ore("iron")) < c_fe or int(us.get_combined_ore("titanium")) < c_ti or int(us.get_combined_ore("crystal")) < c_cry:
			return {"ok": false, "error": "NEED Fe:%d Ti:%d Cry:%d" % [c_fe, c_ti, c_cry]}
		us._spend_combined_ore("iron", c_fe)
		us._spend_combined_ore("titanium", c_ti)
		us._spend_combined_ore("crystal", c_cry)
	target_modules[slot_id] = mod_key
	return {"ok": true, "module": sp}


static func salvage_module(us: Node, target_modules: Dictionary, slot_id: String) -> Dictionary:
	if not target_modules.has(slot_id):
		return {"ok": false, "error": "Slot is empty"}
	var mk: String = String(target_modules[slot_id])
	var sp: Dictionary = GameCatalog.CAPSHIP_MODULES.get(mk, {})
	target_modules.erase(slot_id)
	var r_fe: int = int(floorf(float(sp.get("cost_iron", 0)) * 0.6))
	var r_ti: int = int(floorf(float(sp.get("cost_titanium", 0)) * 0.6))
	var r_cry: int = int(floorf(float(sp.get("cost_crystal", 0)) * 0.6))
	var dst_vault: Dictionary = us.inventory if String(us.active_ship_class) == "capship" else us.carrier_vault
	dst_vault["iron"] = int(dst_vault.get("iron", 0)) + r_fe
	dst_vault["titanium"] = int(dst_vault.get("titanium", 0)) + r_ti
	dst_vault["crystal"] = int(dst_vault.get("crystal", 0)) + r_cry
	return {"ok": true, "refund_fe": r_fe, "refund_ti": r_ti, "refund_cry": r_cry}
