class_name GameCatalog
extends RefCounted
## Mutable JSON-backed data loader for biomes, ores, ships, upgrades,
## outpost buildings, progression defaults, star classes, and live galaxy events.
## All data lives in res://data/*.json (buildings.json & galaxy_events.json are shared 1:1 with server/).

static var BIOMES: Dictionary = {}
static var ORES: Dictionary = {}
static var BUILDINGS: Dictionary = {}
static var BUILDING_ORDER: Array[String] = []
static var BASE_ORE_CAP: int = 80
static var BASE_FUEL_CAP: int = 200
static var SHIPS: Dictionary = {}
static var SHIP_ORDER: Array[String] = []
static var RAMSCOOP_TIERS: Dictionary = {}
static var MINING_HEAD_TIERS: Dictionary = {}
static var FABRICATOR_RECIPES: Dictionary = {}
static var PROGRESSION: Dictionary = {}
static var GALAXY_EVENTS: Dictionary = {}
static var STARS: Dictionary = {}
static var NAMES: Dictionary = {}
static var FLIGHT_TUNING: Dictionary = {}
static var STATION_MODULES: Dictionary = {}
static var STATION_MODULE_ORDER: Array[String] = []
static var STATION_CELL_PX: float = 36.0
static var LOGISTICS_SHIPS: Dictionary = {}
static var LOGISTICS_ORDER: Array[String] = []
static var LOGISTICS_MAX_PER_SYSTEM: int = 6
static var ECONOMY: Dictionary = {}
static var COMMODITIES: Dictionary = {}
static var BLUEPRINTS: Dictionary = {}
static var BLUEPRINT_ORDER: Array[String] = []
static var STATION_INTERIORS: Dictionary = {}
static var ROOM_THEMES: Dictionary = {}
static var INTERIOR_COMPONENTS: Dictionary = {}
static var INTERIOR_COMPONENT_ORDER: Array[String] = []
static var STATION_RESEARCH: Dictionary = {}
static var STATION_RESEARCH_ORDER: Array[String] = []
static var FAUNA_DATA: Dictionary = {}
static var FAUNA_SPECIES: Dictionary = {}
static var FAUNA_BIOME_ROSTERS: Dictionary = {}
static var ONFOOT_SUIT: Dictionary = {}
static var ONFOOT_WEAPONS: Dictionary = {}
static var BIO_SCANNER: Dictionary = {}
static var TURRET_CONFIG: Dictionary = {}
static var SECURITY_CFG: Dictionary = {}
static var SECURITY_ZONES: Dictionary = {}
static var STANDING_TIERS: Array[Dictionary] = []
static var INCIDENT_RULES: Dictionary = {}
static var SHIP_WEAPONS_CFG: Dictionary = {}
static var SHIP_WEAPONS: Dictionary = {}
static var SHIP_WEAPON_ORDER: Array[String] = []
static var FACTIONS_CFG: Dictionary = {}
static var FACTIONS: Dictionary = {}
static var CAPSHIP_SLOTS: Array[Dictionary] = []
static var CAPSHIP_MODULES: Dictionary = {}
static var CAPSHIP_MODULE_ORDER: Array[String] = []
static var ITEMS: Dictionary = {}
static var ITEM_ORDER: Array[String] = []
static var GROUND_RECIPES: Dictionary = {}
static var GROUND_RECIPE_ORDER: Array[String] = []
static var CHARTER_TIERS: Array[Dictionary] = []
static var DROP_RATES: Dictionary = {}
static var NPC_FACTIONS_CFG: Dictionary = {}
static var NPC_FACTIONS: Dictionary = {}
static var CATALOG_DIGEST: String = ""

const GAMEPLAY_CATALOG_FILES: Array[String] = [
	"biomes.json",
	"buildings.json",
	"economy.json",
	"factions.json",
	"fauna.json",
	"flight_tuning.json",
	"galaxy_events.json",
	"items.json",
	"logistics.json",
	"npc_factions.json",
	"ores.json",
	"progression.json",
	"security.json",
	"ship_weapons.json",
	"ships.json",
	"stars.json",
	"station_interiors.json",
	"station_modules.json",
	"upgrades.json",
]


static func compute_catalog_digest() -> String:
	var hc := HashingContext.new()
	hc.start(HashingContext.HASH_SHA256)
	for fname in GAMEPLAY_CATALOG_FILES:
		var fpath := "res://data/%s" % fname
		var raw := ""
		if FileAccess.file_exists(fpath):
			var f := FileAccess.open(fpath, FileAccess.READ)
			if f != null:
				raw = f.get_as_text()
				f.close()
		# Strip optional UTF-8 BOM and normalize CRLF/CR -> LF for bit-exact Windows/Linux/ARM64 parity with server/data_loader.mjs!
		if raw.length() > 0 and raw.unicode_at(0) == 0xFEFF:
			raw = raw.substr(1)
		raw = raw.replace("\r\n", "\n").replace("\r", "\n")
		hc.update(("%s:%s\n" % [fname, raw]).to_utf8_buffer())
	return hc.finish().hex_encode()


static func drop_rate(key: String, fallback: float = 0.0) -> float:
	return float(DROP_RATES.get(key, fallback))


static func ft(key: String, fallback: float) -> float:
	return float(FLIGHT_TUNING.get(key, fallback))


static func _static_init() -> void:
	reload()


static func _load_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		push_error("GameCatalog missing data file: %s" % path)
		return {}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_error("GameCatalog failed to open: %s" % path)
		return {}
	var raw := f.get_as_text()
	f.close()
	var parsed = JSON.parse_string(raw)
	if parsed is Dictionary:
		return parsed
	push_error("GameCatalog invalid JSON root in: %s" % path)
	return {}


static func _parse_color(v, fallback: Color = Color.WHITE) -> Color:
	if v is Color:
		return v
	if v is String:
		return Color.from_string(v, fallback)
	if v is Array and v.size() >= 3:
		var a := float(v[3]) if v.size() >= 4 else 1.0
		return Color(float(v[0]), float(v[1]), float(v[2]), a)
	return fallback


static func _parse_vec2(v, fallback: Vector2 = Vector2(24.0, 24.0)) -> Vector2:
	if v is Vector2:
		return v
	if v is Array and v.size() >= 2:
		return Vector2(float(v[0]), float(v[1]))
	return fallback


static func reload() -> void:
	# 1. Biomes
	var raw_biomes := _load_json("res://data/biomes.json")
	BIOMES = {}
	for k in raw_biomes.keys():
		var b: Dictionary = (raw_biomes[k] as Dictionary).duplicate(true)
		for ck in ["primary", "secondary", "accent", "ground_a", "ground_b", "wall"]:
			if b.has(ck):
				b[ck] = _parse_color(b[ck])
		BIOMES[String(k)] = b

	# 2. Ores
	var raw_ores := _load_json("res://data/ores.json")
	ORES = {}
	for k in raw_ores.keys():
		var o: Dictionary = (raw_ores[k] as Dictionary).duplicate(true)
		if o.has("color"):
			o["color"] = _parse_color(o["color"])
		ORES[String(k)] = o

	# 3. Buildings (shared with server/server.mjs)
	var raw_b := _load_json("res://data/buildings.json")
	BASE_ORE_CAP = int(raw_b.get("base_ore_cap", 80))
	BASE_FUEL_CAP = int(raw_b.get("base_fuel_cap", 200))
	BUILDING_ORDER = []
	for item in raw_b.get("order", []):
		BUILDING_ORDER.append(String(item))
	BUILDINGS = {}
	var bmap: Dictionary = raw_b.get("buildings", {})
	for k in bmap.keys():
		var bd: Dictionary = (bmap[k] as Dictionary).duplicate(true)
		if bd.has("color"):
			bd["color"] = _parse_color(bd["color"])
		BUILDINGS[String(k)] = bd

	# 4. Ships
	var raw_s := _load_json("res://data/ships.json")
	SHIP_ORDER = []
	for item in raw_s.get("order", []):
		SHIP_ORDER.append(String(item))
	SHIPS = {}
	var smap: Dictionary = raw_s.get("ships", {})
	for k in smap.keys():
		var sd: Dictionary = (smap[k] as Dictionary).duplicate(true)
		if sd.has("sprite_size"):
			sd["sprite_size"] = _parse_vec2(sd["sprite_size"])
		if sd.has("accent"):
			sd["accent"] = _parse_color(sd["accent"])
		SHIPS[String(k)] = sd

	# 5. Upgrades & Fabricator Recipes
	var raw_u := _load_json("res://data/upgrades.json")
	RAMSCOOP_TIERS = {}
	var rt: Dictionary = raw_u.get("ramscoop_tiers", {})
	for k in rt.keys():
		RAMSCOOP_TIERS[int(k)] = (rt[k] as Dictionary).duplicate(true)

	MINING_HEAD_TIERS = {}
	var mt: Dictionary = raw_u.get("mining_head_tiers", {})
	for k in mt.keys():
		MINING_HEAD_TIERS[int(k)] = (mt[k] as Dictionary).duplicate(true)

	FABRICATOR_RECIPES = (raw_u.get("fabricator_recipes", {}) as Dictionary).duplicate(true)

	# 6. Progression Defaults
	PROGRESSION = _load_json("res://data/progression.json")

	# 7. Live Galaxy Events (shared with server/galaxy_events.mjs)
	GALAXY_EVENTS = _load_json("res://data/galaxy_events.json")

	# 8. Star Names & Classes
	var raw_st := _load_json("res://data/stars.json")
	var parsed_star_types: Array[Dictionary] = []
	for st in raw_st.get("star_types", []):
		if st is Dictionary:
			var sd: Dictionary = (st as Dictionary).duplicate(true)
			sd["color"] = _parse_color(sd.get("color"))
			sd["glow"] = _parse_color(sd.get("glow"))
			parsed_star_types.append(sd)
	STARS = {
		"prefixes": raw_st.get("prefixes", []),
		"suffixes": raw_st.get("suffixes", []),
		"star_types": parsed_star_types,
	}

	# 9. No Man's Sky-style procedural name syllables
	NAMES = _load_json("res://data/names.json")

	# 10. Flight, Thermal, Flare, Dock & Autopilot Tuning
	FLIGHT_TUNING = _load_json("res://data/flight_tuning.json")

	# 11. Modular Lagrange Space Station Modules (shared with server/server.mjs)
	var raw_stn := _load_json("res://data/station_modules.json")
	STATION_CELL_PX = float(raw_stn.get("cell_size_px", 36.0))
	STATION_MODULE_ORDER = []
	for item in raw_stn.get("order", []):
		STATION_MODULE_ORDER.append(String(item))
	STATION_MODULES = {}
	var stn_map: Dictionary = raw_stn.get("modules", {})
	for k in stn_map.keys():
		var md: Dictionary = (stn_map[k] as Dictionary).duplicate(true)
		if md.has("color"):
			md["color"] = _parse_color(md["color"])
		STATION_MODULES[String(k)] = md

	# 12. Physicalized Automated Logistics Fleet (shared with server/server.mjs)
	var raw_log := _load_json("res://data/logistics.json")
	LOGISTICS_MAX_PER_SYSTEM = int(raw_log.get("max_routes_per_system", 6))
	LOGISTICS_ORDER = []
	for item in raw_log.get("order", []):
		LOGISTICS_ORDER.append(String(item))
	LOGISTICS_SHIPS = {}
	var lmap: Dictionary = raw_log.get("ships", {})
	for k in lmap.keys():
		var ld: Dictionary = (lmap[k] as Dictionary).duplicate(true)
		if ld.has("color"):
			ld["color"] = _parse_color(ld["color"])
		if ld.has("sprite_size"):
			ld["sprite_size"] = _parse_vec2(ld["sprite_size"], Vector2(18.0, 18.0))
		LOGISTICS_SHIPS[String(k)] = ld

	# 13. Credits Economy, Orbital Trade & Exotic Frontier Blueprints
	var raw_eco := _load_json("res://data/economy.json")
	ECONOMY = raw_eco.duplicate(true)
	COMMODITIES = {}
	var cmap: Dictionary = raw_eco.get("commodities", {})
	for k in cmap.keys():
		var cd: Dictionary = (cmap[k] as Dictionary).duplicate(true)
		if cd.has("color"):
			cd["color"] = _parse_color(cd["color"])
		COMMODITIES[String(k)] = cd
	BLUEPRINT_ORDER = []
	for item in raw_eco.get("blueprint_order", []):
		BLUEPRINT_ORDER.append(String(item))
	BLUEPRINTS = {}
	var bpmap: Dictionary = raw_eco.get("blueprints", {})
	for k in bpmap.keys():
		var bpd: Dictionary = (bpmap[k] as Dictionary).duplicate(true)
		if bpd.has("color"):
			bpd["color"] = _parse_color(bpd["color"])
		BLUEPRINTS[String(k)] = bpd

	# 13. Walkable Modular Station Interiors, Upgradeable Room Components & Research Buffs (M6.5)
	var raw_int := _load_json("res://data/station_interiors.json")
	STATION_INTERIORS = raw_int.duplicate(true)
	ROOM_THEMES = {}
	var rtmap: Dictionary = raw_int.get("room_themes", {})
	for k in rtmap.keys():
		var rd: Dictionary = (rtmap[k] as Dictionary).duplicate(true)
		for ck in ["floor_color", "trim_color", "accent_color"]:
			if rd.has(ck):
				rd[ck] = _parse_color(rd[ck])
		ROOM_THEMES[String(k)] = rd
	INTERIOR_COMPONENT_ORDER = []
	for item in raw_int.get("component_order", []):
		INTERIOR_COMPONENT_ORDER.append(String(item))
	INTERIOR_COMPONENTS = {}
	var icmap: Dictionary = raw_int.get("components", {})
	for k in icmap.keys():
		var icd: Dictionary = (icmap[k] as Dictionary).duplicate(true)
		if icd.has("color"):
			icd["color"] = _parse_color(icd["color"])
		INTERIOR_COMPONENTS[String(k)] = icd
	STATION_RESEARCH_ORDER = []
	for item in raw_int.get("research_order", []):
		STATION_RESEARCH_ORDER.append(String(item))
	STATION_RESEARCH = {}
	var srmap: Dictionary = raw_int.get("research", {})
	for k in srmap.keys():
		var srd: Dictionary = (srmap[k] as Dictionary).duplicate(true)
		if srd.has("color"):
			srd["color"] = _parse_color(srd["color"])
		STATION_RESEARCH[String(k)] = srd

	# 14. Milestone 7.2 — Wild Fauna, On-Foot Weaponry, Suit Shield & Colony Defense Turrets
	var raw_fauna := _load_json("res://data/fauna.json")
	FAUNA_DATA = raw_fauna.duplicate(true)
	ONFOOT_SUIT = (raw_fauna.get("suit", {}) as Dictionary).duplicate(true)
	BIO_SCANNER = (raw_fauna.get("scanner", {}) as Dictionary).duplicate(true)
	TURRET_CONFIG = (raw_fauna.get("turret", {}) as Dictionary).duplicate(true)
	if TURRET_CONFIG.has("color"):
		TURRET_CONFIG["color"] = _parse_color(TURRET_CONFIG["color"], Color(1.0, 0.66, 0.22))
	ONFOOT_WEAPONS = {}
	var wmap: Dictionary = raw_fauna.get("weapons", {})
	for k in wmap.keys():
		var wd: Dictionary = (wmap[k] as Dictionary).duplicate(true)
		if wd.has("color"):
			wd["color"] = _parse_color(wd["color"], Color(0.28, 0.94, 1.0))
		ONFOOT_WEAPONS[String(k)] = wd
	FAUNA_BIOME_ROSTERS = (raw_fauna.get("biome_rosters", {}) as Dictionary).duplicate(true)
	FAUNA_SPECIES = {}
	var spmap: Dictionary = raw_fauna.get("species", {})
	for k in spmap.keys():
		var spd: Dictionary = (spmap[k] as Dictionary).duplicate(true)
		if spd.has("tint"):
			spd["tint"] = _parse_color(spd["tint"], Color.WHITE)
		FAUNA_SPECIES[String(k)] = spd

	# 15. Milestone 8.1 — Monitored Space, Standing, Criminality & Security Stations (shared with server/server.mjs)
	var raw_sec := _load_json("res://data/security.json")
	SECURITY_CFG = raw_sec.duplicate(true)
	SECURITY_ZONES = {}
	var zmap: Dictionary = raw_sec.get("zones", {})
	for k in zmap.keys():
		var zd: Dictionary = (zmap[k] as Dictionary).duplicate(true)
		if zd.has("color"):
			zd["color"] = _parse_color(zd["color"], Color(0.55, 0.85, 1.0))
		SECURITY_ZONES[String(k)] = zd
	STANDING_TIERS = []
	for item in raw_sec.get("standing_tiers", []):
		if item is Dictionary:
			var td: Dictionary = (item as Dictionary).duplicate(true)
			if td.has("color"):
				td["color"] = _parse_color(td["color"], Color.WHITE)
			STANDING_TIERS.append(td)
	INCIDENT_RULES = (raw_sec.get("incident_rules", {}) as Dictionary).duplicate(true)

	# 16. Milestone 8.2 — Ship Weaponry, Point-Defense, Shields, Momentum Collisions & Tow-Cable
	var raw_sw := _load_json("res://data/ship_weapons.json")
	SHIP_WEAPONS_CFG = raw_sw.duplicate(true)
	SHIP_WEAPON_ORDER = []
	for item in raw_sw.get("weapon_order", []):
		SHIP_WEAPON_ORDER.append(String(item))
	SHIP_WEAPONS = {}
	var swmap: Dictionary = raw_sw.get("weapons", {})
	for k in swmap.keys():
		var wd: Dictionary = (swmap[k] as Dictionary).duplicate(true)
		if wd.has("color"):
			wd["color"] = _parse_color(wd["color"], Color(0.32, 0.94, 1.0))
		SHIP_WEAPONS[String(k)] = wd

	# 17. Milestone 8.3 — Hostile Sentient Alien Factions & Modular Capital Ship Hardpoints
	var raw_fac := _load_json("res://data/factions.json")
	FACTIONS_CFG = raw_fac.duplicate(true)
	FACTIONS = {}
	var fmap: Dictionary = raw_fac.get("factions", {})
	for k in fmap.keys():
		var fd: Dictionary = (fmap[k] as Dictionary).duplicate(true)
		if fd.has("color"):
			fd["color"] = _parse_color(fd["color"], Color(1.0, 0.36, 0.36))
		if fd.has("accent"):
			fd["accent"] = _parse_color(fd["accent"], Color(1.0, 0.80, 0.40))
		FACTIONS[String(k)] = fd
	CAPSHIP_SLOTS = []
	for sl in raw_fac.get("capship_slots", []):
		if sl is Dictionary:
			CAPSHIP_SLOTS.append((sl as Dictionary).duplicate(true))
	CAPSHIP_MODULES = {}
	var cmmap: Dictionary = raw_fac.get("capship_modules", {})
	for k in cmmap.keys():
		var cm: Dictionary = (cmmap[k] as Dictionary).duplicate(true)
		if cm.has("color"):
			cm["color"] = _parse_color(cm["color"], Color(0.35, 0.85, 1.0))
		CAPSHIP_MODULES[String(k)] = cm
	CAPSHIP_MODULE_ORDER = []
	for item in raw_fac.get("capship_module_order", []):
		CAPSHIP_MODULE_ORDER.append(String(item))

	# 18. Milestone 10.1 — Physicalized Items, Ground Fabricator Recipes & Frontier Charter Objectives
	var raw_items := _load_json("res://data/items.json")
	ITEM_ORDER = []
	for ik in raw_items.get("item_order", []):
		ITEM_ORDER.append(String(ik))
	ITEMS = {}
	var imap: Dictionary = raw_items.get("items", {})
	for k in imap.keys():
		var idf: Dictionary = (imap[k] as Dictionary).duplicate(true)
		if idf.has("color"):
			idf["color"] = _parse_color(idf["color"], Color(0.55, 0.85, 1.0))
		ITEMS[String(k)] = idf
	GROUND_RECIPE_ORDER = []
	for rk in raw_items.get("ground_recipe_order", []):
		GROUND_RECIPE_ORDER.append(String(rk))
	GROUND_RECIPES = {}
	var grmap: Dictionary = raw_items.get("ground_recipes", {})
	for k in grmap.keys():
		var gr: Dictionary = (grmap[k] as Dictionary).duplicate(true)
		if gr.has("color"):
			gr["color"] = _parse_color(gr["color"], Color(0.55, 0.85, 1.0))
		GROUND_RECIPES[String(k)] = gr
	CHARTER_TIERS = []
	for tier_raw in raw_items.get("charter_tiers", []):
		if tier_raw is Dictionary:
			CHARTER_TIERS.append((tier_raw as Dictionary).duplicate(true))
	DROP_RATES = (raw_items.get("drop_rates", {}) as Dictionary).duplicate(true)

	# 19. Living NPC Factions (10-15% lazy universal-clock growth, station cap & local economy)
	var raw_npc := _load_json("res://data/npc_factions.json")
	NPC_FACTIONS_CFG = raw_npc.duplicate(true)
	NPC_FACTIONS = {}
	var npc_map: Dictionary = raw_npc.get("factions", {})
	for k in npc_map.keys():
		var nf: Dictionary = (npc_map[k] as Dictionary).duplicate(true)
		if nf.has("color"):
			nf["color"] = _parse_color(nf["color"], Color(0.22, 0.96, 0.72))
		NPC_FACTIONS[String(k)] = nf

	CATALOG_DIGEST = compute_catalog_digest()
