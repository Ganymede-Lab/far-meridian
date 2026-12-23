extends Node
## Autoload singleton holding universal clock, player ship/inventory state,
## and local+server universe deltas across all 4 game scales.

const PlanetAppearanceScript := preload("res://core/visuals/planet_appearance.gd")
@warning_ignore("shadowed_global_identifier")
const FleetHardpoints := preload("res://core/universe/fleet_hardpoints.gd")
@warning_ignore("shadowed_global_identifier")
const StationDomain := preload("res://core/universe/station_domain.gd")
@warning_ignore("shadowed_global_identifier")
const OutpostEconomy := preload("res://core/universe/outpost_economy.gd")
@warning_ignore("shadowed_global_identifier")
const CharterDomain := preload("res://core/universe/charter_domain.gd")

signal system_delta_updated(gx: int, gy: int)
signal universe_summary_updated()
signal status_message(text: String)
signal sector_events_updated(gx: int, gy: int)
signal charter_updated()

var universe_seed: int = 4209173
var server_time_offset: float = 0.0
var seismic_cycle_seconds: float = 3600.0
var seismic_cycle_id: int = 0
var seismic_cycle_remaining_sec: int = 3600
var _dirty: bool = false
var _autosave_timer: float = 0.0

const PROFILE_SAVE_PATH := "user://pilot_profile.json"
const PROFILES_DIR := "user://profiles"
const LAST_PILOT_PATH := "user://last_pilot.json"

var player_id: String = ""
var session_id: String = ""
var player_name: String = "Pilot-01"
var profile_configured: bool = false
var has_existing_save: bool = false

# Active location
var current_gx: int = 0
var current_gy: int = 0
var landed_body_index: int = -1
var surface_spawn_from_cave: bool = false
var selected_landing_zone_id: String = "lz_01"
var liftoff_longitude_rad: float = 0.0
var liftoff_origin_label: String = ""
var active_cave_dungeon_id: int = 0
var active_cave_return_tile: Vector2i = Vector2i(-1, -1)
var active_cave_name: String = ""
var boarded_station_id: String = ""
var boarded_station_module_id: String = ""
var return_docked_station_id: String = ""
var return_docked_module_id: String = ""
var return_hangar_flyout: bool = false
var current_system_data: Dictionary = {}

# Ship & pilot persistent resources
var active_ship_class: String = "carrier" # "explorer", "miner", "hauler", "carrier"
var fuel: float = 480.0
var max_fuel: float = 480.0
var hull: float = 420.0
var max_hull: float = 420.0
var heat: float = 0.0
var warp_charge: float = 100.0
var credits: int = 120
var inventory: Dictionary = {
	"iron": 14,
	"titanium": 4,
	"crystal": 2,
}

# Carrier Mothership state (persists in real Verlet orbit when you undock or close the game!)
var carrier_deployed: bool = false
var carrier_gx: int = 0
var carrier_gy: int = 0
var carrier_pos: Vector2 = Vector2.ZERO
var carrier_vel: Vector2 = Vector2.ZERO
var carrier_angle: float = 0.0
var carrier_orbit_body_index: int = -1
var carrier_orbit_radius: float = 0.0
var carrier_orbit_dir: float = 1.0
var carrier_lagrange_id: String = ""
var carrier_berthed_station_id: String = ""
var carrier_berthed_module_id: String = ""
var carrier_initialized: bool = false
var carrier_fuel: float = 480.0
var carrier_max_fuel: float = 480.0
var carrier_hull: float = 420.0
var carrier_max_hull: float = 420.0
var carrier_vault: Dictionary = {
	"iron": 24,
	"titanium": 8,
	"crystal": 4,
}
const SKIFF_CARGO_CAP := 30
var skiff_cargo: Dictionary = {
	"iron": 0,
	"titanium": 0,
	"crystal": 0,
}
var skiff_deployed_surface: bool = false
var skiff_accessible_now: bool = false
var skiff_near_ship_pad: bool = false
var saved_skiff_planet_key: String = ""
var saved_skiff_deployed: bool = false
var saved_skiff_pos: Vector2 = Vector2.ZERO
var saved_skiff_angle: float = 0.0
var mined_asteroids: Dictionary = {} # asteroid_id -> true

# Per-ship persistent fuel & hull tanks (no magic infinite refuels on ship swap!)
var ship_fuels: Dictionary = {
	"explorer": 100.0,
	"miner": 135.0,
	"hauler": 230.0,
	"interceptor": 130.0,
}
var ship_hulls: Dictionary = {
	"explorer": 100.0,
	"miner": 135.0,
	"hauler": 190.0,
	"interceptor": 115.0,
}

# Milestone 3.2 Upgrades, Attachments & Progression/Sandbox mode
var sandbox_mode: bool = true
var unlocked_ships: Dictionary = {
	"explorer": true,
	"miner": true,
	"hauler": false,
	"interceptor": true,
	"carrier": true,
}
var mining_head_tier: int = 1 # 1..3 (unlocks Asteroid Class I / II / III)
var ramscoop_tier: int = 1 # 1..3 (Gas Giant -> Outer Star -> Inner Star Corona)
var hauler_has_ramscoop: bool = false
var cargo_upgrade_level: int = 0 # 0..3
var warp_upgrade_level: int = 0 # 0..3

# Cached deltas keyed by "gx,gy"
var system_deltas: Dictionary = {}
var universe_summary: Dictionary = {}
var online_players_list: Array = []

# Milestone 6.2: Nested Jump Points, Jump Gate Arrivals & Persisted Galaxy Bookmarks
var bookmarks: Array[Dictionary] = []
var pending_gate_arrival_station_id: String = ""

# Milestone 6.3: Credits Economy & Exotic Frontier Blueprints
var unlocked_blueprints: Array[String] = []
# Milestone 8.3 / 9.3: Standalone Boardable Sovereign Capital Ship + Hardpoints, Drydock Mooring & Hangar Management
var carrier_modules: Dictionary = {} # legacy M8.3 slot map
var capship_owned: bool = false
var capship_moored_station_id: String = "" # Space Station 3+ Drydock where Sovereign Capship is currently moored!
var capship_gx: int = 0
var capship_gy: int = 0
const CITADEL_SMALL_SHIP_CAP := 2
const CAPSHIP_SMALL_SHIP_CAP := 8

var ship_assignments: Dictionary = {
	"explorer": "carrier",
	"miner": "carrier",
	"hauler": "carrier",
	"interceptor": "carrier",
}
var ship_station_meta: Dictionary = {} # ship_key -> { station_id, station_name, gx, gy, module_id }
var capship_modules: Dictionary = {} # slot_id -> capship_module_key (true Sovereign Capital Ship hardpoints!)
var capship_interior_components: Dictionary = {} # "mod_id:slot_idx" -> persisted room component inside walkable 6-room Capship decks
var capship_research: Dictionary = {} # persisted Wing Research ranks inside walkable Capship decks
var capship_fuel: float = 1100.0
var capship_max_fuel: float = 1100.0
var capship_hull: float = 960.0
var capship_max_hull: float = 960.0
var alien_blueprints: Array[String] = []
# Milestone 9.1: Toxic Hulk Mid-Tier Boss Treasure — Capital Ship Blueprint Fragments (3/3 unlocks Capital Ship!)
var capship_blueprint_fragments: int = 0
# Milestone 9.2+: Fog-of-War Planetary Cartography & Signal Triangulation (compact sparse dictionaries!)
var explored_planet_sectors: Dictionary = {} # "gx,gy:body" -> Array[String] of "mx,my"
var planet_signal_pings: Dictionary = {} # "gx,gy:body" -> int (0..3 -> unlocks Apex Wreck Lair!)
# Phase 1 Cleanup: Persisted slain planet bosses (prevents infinite Toxic Hulk farming) & drilled surface tiles
var slain_planet_bosses: Dictionary = {} # "gx,gy:body:lair_id" -> true
var slain_sector_bosses: Dictionary = {} # "boss_gx_gy_fac" -> defeated_at_sec (45m respawn cooldown!)
var scanned_species: Dictionary = {} # species_id -> true (persisted so cave re-entry cannot farm first-scan credits!)
var drilled_surface_tiles: Dictionary = {} # "gx,gy:body" -> Array[String] of "tx,ty"
var drilled_cave_tiles: Dictionary = {} # "gx,gy:body:cycle:dungeon" -> Array[String] of "tx,ty"
var last_station_vault_spend: Dictionary = {} # transient ore spent from station vault on last build/install/research
var last_station_mod_paid_with_kit: bool = false
var last_liftoff_reserve_sec: float = 0.0
var session_tokens: Dictionary = {} # server_url -> opaque Bearer session_token (saved locally only, stripped before remote sync!)
var remote_capships_cache: Dictionary = {} # owner_slug -> Dictionary from /api/capship/:slug

# Milestone 10.1: Physicalized Rare Items, Station Construction Kits & Frontier Charter Objectives
var ship_items: Dictionary = {} # item_id -> int (physically inside your active ship hold / suit pack)
var carrier_items: Dictionary = {} # item_id -> int (physically stowed inside your Citadel Carrier vault)
var charter_progress: Dictionary = {} # step_id -> bool
var charter_claimed: Dictionary = {} # tier_id -> bool
var active_citadel_accessible: bool = false # live physical proximity flag updated by active scene
var active_docked_station_id: String = "" # live docked/boarded station ID updated by active scene

# Milestone 8.1: Monitored Space, Pilot Standing, Criminality & Bounties
var standing: int = 0 # -100..+100
var bounty_cr: int = 0
var criminal_until_sec: float = 0.0
var sec_offenses: int = 0
var galactic_bounties_cache: Array = []

# Milestone 4.2 Live Galaxy Events (server-driven with deterministic universal-clock fallback)
var bloom_schedule: Dictionary = {
	"window_sec": 1200,
	"mod": 5,
}
var sector_events_cache: Dictionary = {} # "gx,gy" -> Dictionary from server
var claimed_wrecks: Dictionary = {} # wreck_id -> player_name

# Track mined cave nodes per cycle so revisiting the same cave cycle keeps mined state
var mined_cave_nodes: Dictionary = {}

# Saved orbital state when landing so takeoff puts you cleanly back in orbit
var saved_orbit_body_index: int = -1

# Session & exact orbital position persistence across reloads and Galaxy Map views
var pending_session_spawn: bool = true
var pending_hyper_warp: bool = false
var saved_ship_valid: bool = false
var saved_ship_gx: int = 0
var saved_ship_gy: int = 0
var saved_ship_pos: Vector2 = Vector2.ZERO
var saved_ship_vel: Vector2 = Vector2.ZERO
var saved_ship_angle: float = 0.0
var saved_orbit_lock_body_index: int = -1
var saved_orbit_lock_radius: float = 0.0
var saved_orbit_lock_dir: float = 1.0
var saved_lagrange_lock_id: String = ""

# Persistent on-foot / station-interior location across saves & restarts
var saved_scene_mode: String = "solar" # "solar", "surface", "cave", "station_interior"
var saved_astronaut_valid: bool = false
var saved_astronaut_pos: Vector2 = Vector2.ZERO
var saved_cave_cycle_id: int = -1
var saved_station_id: String = ""
var saved_station_module_id: String = ""
var restore_surface_saved_pos: bool = false
var restore_cave_saved_pos: bool = false


func _ready() -> void:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	player_id = "pilot_%d" % rng.randi_range(10000, 99999)
	session_id = "sess_%d_%d" % [OS.get_process_id(), rng.randi_range(1000, 9999)]
	_apply_progression_defaults()
	var ev_cfg := GameCatalog.GALAXY_EVENTS
	bloom_schedule = {
		"window_sec": int(ev_cfg.get("bloom_window_sec", 1200)),
		"mod": int(ev_cfg.get("bloom_mod", 5)),
	}
	seismic_cycle_id = int(Time.get_unix_time_from_system() / seismic_cycle_seconds)
	if load_profile():
		has_existing_save = true
		load_system(current_gx, current_gy)
	else:
		load_system(0, 0)


func _process(delta: float) -> void:
	if not _dirty or not profile_configured:
		return
	_autosave_timer += delta
	var interval := float(GameCatalog.PROGRESSION.get("autosave_interval_sec", 25.0))
	if _autosave_timer >= interval:
		_autosave_timer = 0.0
		_dirty = false
		save_profile(true)


func mark_dirty() -> void:
	_dirty = true


func _apply_progression_defaults() -> void:
	var prog := GameCatalog.PROGRESSION
	var start_cls := String(prog.get("starting_ship_class", "carrier"))
	var spec: Dictionary = GameCatalog.SHIPS.get(start_cls, GameCatalog.SHIPS.get("carrier", {}))
	active_ship_class = start_cls
	max_fuel = float(spec.get("fuel_cap", 480.0))
	fuel = max_fuel
	max_hull = float(spec.get("hull_cap", 420.0))
	hull = max_hull
	carrier_deployed = (start_cls != "carrier")
	credits = int(prog.get("starting_credits", 120))
	inventory = (prog.get("starting_inventory", {"iron": 14, "titanium": 4, "crystal": 2}) as Dictionary).duplicate(true)
	carrier_vault = (prog.get("starting_carrier_vault", {"iron": 24, "titanium": 8, "crystal": 4}) as Dictionary).duplicate(true)
	skiff_cargo = {"iron": 0, "titanium": 0, "crystal": 0}
	skiff_deployed_surface = false
	skiff_accessible_now = false
	skiff_near_ship_pad = false
	saved_skiff_planet_key = ""
	saved_skiff_deployed = false
	saved_skiff_pos = Vector2.ZERO
	saved_skiff_angle = 0.0
	ship_fuels = (prog.get("starting_ship_fuels", {"explorer": 100.0, "miner": 135.0, "hauler": 230.0}) as Dictionary).duplicate(true)
	ship_hulls = (prog.get("starting_ship_hulls", {"explorer": 100.0, "miner": 135.0, "hauler": 190.0}) as Dictionary).duplicate(true)
	var car_spec: Dictionary = GameCatalog.SHIPS.get("carrier", {})
	carrier_max_fuel = float(car_spec.get("fuel_cap", 540.0))
	carrier_max_hull = float(car_spec.get("hull_cap", 420.0))
	carrier_fuel = float(prog.get("starting_carrier_fuel", carrier_max_fuel))
	carrier_hull = float(prog.get("starting_carrier_hull", carrier_max_hull))
	unlocked_ships = (prog.get("starting_unlocked_ships", {"explorer": true, "miner": true, "hauler": false, "carrier": true}) as Dictionary).duplicate(true)


func callsign_to_slug(callsign: String) -> String:
	var raw := callsign.strip_edges().to_lower()
	var out := ""
	for i in range(raw.length()):
		var ch := raw.substr(i, 1)
		var code := raw.unicode_at(i)
		var is_alnum := (code >= 97 and code <= 122) or (code >= 48 and code <= 57)
		if is_alnum or ch == "-" or ch == "_":
			out += ch
		else:
			out += "_"
	out = out.strip_edges().trim_prefix("_").trim_suffix("_")
	return out.left(32) if out != "" else "pilot_01"


func get_profile_path_for_callsign(callsign: String) -> String:
	return "%s/%s.json" % [PROFILES_DIR, callsign_to_slug(callsign)]


func has_profile_for_callsign(callsign: String) -> bool:
	return FileAccess.file_exists(get_profile_path_for_callsign(callsign))


func list_saved_profiles() -> Array[Dictionary]:
	_ensure_profiles_dir()
	var out: Array[Dictionary] = []
	var d := DirAccess.open(PROFILES_DIR)
	if d == null:
		return out
	d.list_dir_begin()
	var fname := d.get_next()
	while fname != "":
		if not d.current_is_dir() and fname.ends_with(".json"):
			var full := "%s/%s" % [PROFILES_DIR, fname]
			var f := FileAccess.open(full, FileAccess.READ)
			if f != null:
				var parsed = JSON.parse_string(f.get_as_text())
				f.close()
				if parsed is Dictionary:
					var cname := String(parsed.get("player_name", fname.trim_suffix(".json")))
					var vault: Dictionary = parsed.get("carrier_vault", {}) if parsed.get("carrier_vault") is Dictionary else {}
					var inv: Dictionary = parsed.get("inventory", {}) if parsed.get("inventory") is Dictionary else {}
					var total_ore := (
						int(vault.get("iron", 0)) + int(vault.get("titanium", 0)) + int(vault.get("crystal", 0))
						+ int(inv.get("iron", 0)) + int(inv.get("titanium", 0)) + int(inv.get("crystal", 0))
					)
					out.append({
						"callsign": cname,
						"slug": callsign_to_slug(cname),
						"ship_class": String(parsed.get("active_ship_class", "carrier")),
						"gx": int(parsed.get("current_gx", 0)),
						"gy": int(parsed.get("current_gy", 0)),
						"ore": total_ore,
						"credits": int(parsed.get("credits", 0)),
						"path": full,
					})
		fname = d.get_next()
	d.list_dir_end()
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return String(a["callsign"]).to_lower() < String(b["callsign"]).to_lower())
	return out


func _ensure_profiles_dir() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(PROFILES_DIR))


func _compact_system_deltas() -> Dictionary:
	var compact: Dictionary = {}
	for k in system_deltas.keys():
		var d = system_deltas[k]
		if not (d is Dictionary):
			continue
		var has_disc := d.get("discovered_by", null) != null
		var has_cname := d.get("custom_name", null) != null and String(d.get("custom_name", "")) != ""
		var bnames = d.get("body_names", {})
		var beacons = d.get("beacons", [])
		var outposts = d.get("outposts", [])
		var ledgers = d.get("outpost_ledgers", {})
		var carriers = d.get("carriers", [])
		var stations = d.get("stations", [])
		var log_routes = d.get("logistics_routes", [])
		var has_bnames := (bnames is Dictionary) and (bnames as Dictionary).size() > 0
		var has_b := (beacons is Array) and (beacons as Array).size() > 0
		var has_o := (outposts is Array) and (outposts as Array).size() > 0
		var has_l := (ledgers is Dictionary) and (ledgers as Dictionary).size() > 0
		var has_c := (carriers is Array) and (carriers as Array).size() > 0
		var has_st := (stations is Array) and (stations as Array).size() > 0
		var has_lr := (log_routes is Array) and (log_routes as Array).size() > 0
		if has_disc or has_cname or has_bnames or has_b or has_o or has_l or has_c or has_st or has_lr:
			compact[k] = d.duplicate(true)
	return compact


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_PREDELETE:
		if profile_configured:
			save_profile(false)


func to_profile_dict() -> Dictionary:
	save_active_ship_vitals()
	return {
		"version": 1,
		"player_id": player_id,
		"player_name": player_name,
		"profile_configured": profile_configured,
		"current_gx": current_gx,
		"current_gy": current_gy,
		"active_ship_class": active_ship_class,
		"fuel": fuel,
		"hull": hull,
		"credits": credits,
		"standing": standing,
		"bounty_cr": bounty_cr,
		"criminal_until_sec": criminal_until_sec,
		"sec_offenses": sec_offenses,
		"inventory": inventory.duplicate(true),
		"carrier_vault": carrier_vault.duplicate(true),
		"skiff_cargo": skiff_cargo.duplicate(true),
		"ship_fuels": ship_fuels.duplicate(true),
		"ship_hulls": ship_hulls.duplicate(true),
		"carrier_deployed": carrier_deployed,
		"carrier_gx": carrier_gx,
		"carrier_gy": carrier_gy,
		"carrier_pos": [carrier_pos.x, carrier_pos.y],
		"carrier_vel": [carrier_vel.x, carrier_vel.y],
		"carrier_angle": carrier_angle,
		"carrier_orbit_body_index": carrier_orbit_body_index,
		"carrier_orbit_radius": carrier_orbit_radius,
		"carrier_orbit_dir": carrier_orbit_dir,
		"carrier_lagrange_id": carrier_lagrange_id,
		"carrier_berthed_station_id": carrier_berthed_station_id,
		"carrier_berthed_module_id": carrier_berthed_module_id,
		"carrier_initialized": carrier_initialized,
		"carrier_fuel": carrier_fuel,
		"carrier_hull": carrier_hull,
		"saved_ship_valid": saved_ship_valid,
		"saved_ship_gx": saved_ship_gx,
		"saved_ship_gy": saved_ship_gy,
		"saved_ship_pos": [saved_ship_pos.x, saved_ship_pos.y],
		"saved_ship_vel": [saved_ship_vel.x, saved_ship_vel.y],
		"saved_ship_angle": saved_ship_angle,
		"saved_orbit_lock_body_index": saved_orbit_lock_body_index,
		"saved_orbit_lock_radius": saved_orbit_lock_radius,
		"saved_orbit_lock_dir": saved_orbit_lock_dir,
		"saved_lagrange_lock_id": saved_lagrange_lock_id,
		"saved_scene_mode": saved_scene_mode,
		"landed_body_index": landed_body_index,
		"selected_landing_zone_id": selected_landing_zone_id,
		"saved_orbit_body_index": saved_orbit_body_index,
		"saved_astronaut_valid": saved_astronaut_valid,
		"saved_astronaut_pos": [saved_astronaut_pos.x, saved_astronaut_pos.y],
		"saved_cave_cycle_id": saved_cave_cycle_id,
		"active_cave_dungeon_id": active_cave_dungeon_id,
		"active_cave_return_tile": [active_cave_return_tile.x, active_cave_return_tile.y],
		"active_cave_name": active_cave_name,
		"saved_station_id": saved_station_id,
		"saved_station_module_id": saved_station_module_id,
		"sandbox_mode": sandbox_mode,
		"unlocked_ships": unlocked_ships.duplicate(true),
		"mining_head_tier": mining_head_tier,
		"ramscoop_tier": ramscoop_tier,
		"hauler_has_ramscoop": hauler_has_ramscoop,
		"cargo_upgrade_level": cargo_upgrade_level,
		"warp_upgrade_level": warp_upgrade_level,
		"bookmarks": bookmarks.duplicate(true),
		"carrier_modules": carrier_modules.duplicate(true),
		"capship_owned": capship_owned,
		"capship_moored_station_id": capship_moored_station_id,
		"capship_gx": capship_gx,
		"capship_gy": capship_gy,
		"ship_assignments": ship_assignments.duplicate(true),
		"ship_station_meta": ship_station_meta.duplicate(true),
		"capship_modules": capship_modules.duplicate(true),
		"capship_interior_components": capship_interior_components.duplicate(true),
		"capship_research": capship_research.duplicate(true),
		"capship_fuel": capship_fuel,
		"capship_hull": capship_hull,
		"alien_blueprints": alien_blueprints.duplicate(true),
		"capship_blueprint_fragments": capship_blueprint_fragments,
		"explored_planet_sectors": explored_planet_sectors.duplicate(true),
		"planet_signal_pings": planet_signal_pings.duplicate(true),
		"slain_planet_bosses": slain_planet_bosses.duplicate(true),
		"slain_sector_bosses": slain_sector_bosses.duplicate(true),
		"scanned_species": scanned_species.duplicate(true),
		"drilled_surface_tiles": drilled_surface_tiles.duplicate(true),
		"drilled_cave_tiles": drilled_cave_tiles.duplicate(true),
		"mined_asteroids": mined_asteroids.duplicate(true),
		"mined_cave_nodes": mined_cave_nodes.duplicate(true),
		"claimed_wrecks": claimed_wrecks.duplicate(true),
		"ship_items": ship_items.duplicate(true),
		"carrier_items": carrier_items.duplicate(true),
		"charter_progress": charter_progress.duplicate(true),
		"charter_claimed": charter_claimed.duplicate(true),
		"unlocked_blueprints": unlocked_blueprints.duplicate(),
		"session_tokens": session_tokens.duplicate(true),
		"system_deltas": _compact_system_deltas(),
	}


func apply_profile_dict(d: Dictionary) -> void:
	if d.is_empty():
		return
	player_id = String(d.get("player_id", player_id))
	player_name = String(d.get("player_name", player_name))
	profile_configured = bool(d.get("profile_configured", false))
	current_gx = int(d.get("current_gx", 0))
	current_gy = int(d.get("current_gy", 0))
	credits = int(d.get("credits", 120))
	standing = clampi(int(d.get("standing", 0)), -100, 100)
	bounty_cr = maxi(0, int(d.get("bounty_cr", 0)))
	criminal_until_sec = float(d.get("criminal_until_sec", 0.0))
	sec_offenses = maxi(0, int(d.get("sec_offenses", 0)))
	if d.get("inventory") is Dictionary:
		inventory = d["inventory"].duplicate(true)
	if d.get("carrier_vault") is Dictionary:
		carrier_vault = d["carrier_vault"].duplicate(true)
	if d.get("skiff_cargo") is Dictionary:
		skiff_cargo = {
			"iron": maxi(0, int(d["skiff_cargo"].get("iron", 0))),
			"titanium": maxi(0, int(d["skiff_cargo"].get("titanium", 0))),
			"crystal": maxi(0, int(d["skiff_cargo"].get("crystal", 0))),
		}
	else:
		skiff_cargo = {"iron": 0, "titanium": 0, "crystal": 0}
	if d.get("ship_fuels") is Dictionary:
		for k in d["ship_fuels"].keys():
			ship_fuels[k] = float(d["ship_fuels"][k])
	if d.get("ship_hulls") is Dictionary:
		for k in d["ship_hulls"].keys():
			ship_hulls[k] = float(d["ship_hulls"][k])

	carrier_deployed = bool(d.get("carrier_deployed", true))
	carrier_gx = int(d.get("carrier_gx", 0))
	carrier_gy = int(d.get("carrier_gy", 0))
	var cp = d.get("carrier_pos", [0.0, 0.0])
	if cp is Array and cp.size() >= 2:
		carrier_pos = Vector2(float(cp[0]), float(cp[1]))
	var cv = d.get("carrier_vel", [0.0, 0.0])
	if cv is Array and cv.size() >= 2:
		carrier_vel = Vector2(float(cv[0]), float(cv[1]))
	carrier_angle = float(d.get("carrier_angle", 0.0))
	carrier_orbit_body_index = int(d.get("carrier_orbit_body_index", -1))
	carrier_orbit_radius = float(d.get("carrier_orbit_radius", 0.0))
	carrier_orbit_dir = float(d.get("carrier_orbit_dir", 1.0))
	carrier_lagrange_id = String(d.get("carrier_lagrange_id", ""))
	carrier_berthed_station_id = String(d.get("carrier_berthed_station_id", ""))
	carrier_berthed_module_id = String(d.get("carrier_berthed_module_id", ""))
	carrier_initialized = bool(d.get("carrier_initialized", false))
	var car_spec: Dictionary = GameCatalog.SHIPS.get("carrier", {})
	carrier_max_fuel = float(car_spec.get("fuel_cap", 540.0))
	carrier_max_hull = float(car_spec.get("hull_cap", 420.0))
	carrier_fuel = clampf(float(d.get("carrier_fuel", carrier_max_fuel)), 0.0, carrier_max_fuel)
	carrier_hull = clampf(float(d.get("carrier_hull", carrier_max_hull)), 1.0, carrier_max_hull)

	saved_ship_valid = bool(d.get("saved_ship_valid", false))
	saved_ship_gx = int(d.get("saved_ship_gx", current_gx))
	saved_ship_gy = int(d.get("saved_ship_gy", current_gy))
	var sp = d.get("saved_ship_pos", [0.0, 0.0])
	if sp is Array and sp.size() >= 2:
		saved_ship_pos = Vector2(float(sp[0]), float(sp[1]))
	var sv = d.get("saved_ship_vel", [0.0, 0.0])
	if sv is Array and sv.size() >= 2:
		saved_ship_vel = Vector2(float(sv[0]), float(sv[1]))
	saved_ship_angle = float(d.get("saved_ship_angle", 0.0))
	saved_orbit_lock_body_index = int(d.get("saved_orbit_lock_body_index", -1))
	saved_orbit_lock_radius = float(d.get("saved_orbit_lock_radius", 0.0))
	saved_orbit_lock_dir = float(d.get("saved_orbit_lock_dir", 1.0))
	saved_lagrange_lock_id = String(d.get("saved_lagrange_lock_id", ""))

	saved_scene_mode = String(d.get("saved_scene_mode", "solar"))
	landed_body_index = int(d.get("landed_body_index", -1))
	selected_landing_zone_id = String(d.get("selected_landing_zone_id", "lz_01"))
	saved_orbit_body_index = int(d.get("saved_orbit_body_index", -1))
	saved_astronaut_valid = bool(d.get("saved_astronaut_valid", false))
	var ap = d.get("saved_astronaut_pos", [0.0, 0.0])
	if ap is Array and ap.size() >= 2:
		saved_astronaut_pos = Vector2(float(ap[0]), float(ap[1]))
	saved_cave_cycle_id = int(d.get("saved_cave_cycle_id", -1))
	active_cave_dungeon_id = int(d.get("active_cave_dungeon_id", 0))
	var crt = d.get("active_cave_return_tile", [-1, -1])
	if crt is Array and crt.size() >= 2:
		active_cave_return_tile = Vector2i(int(crt[0]), int(crt[1]))
	else:
		active_cave_return_tile = Vector2i(-1, -1)
	active_cave_name = String(d.get("active_cave_name", ""))
	saved_station_id = String(d.get("saved_station_id", ""))
	saved_station_module_id = String(d.get("saved_station_module_id", ""))

	sandbox_mode = bool(d.get("sandbox_mode", true))
	if d.get("unlocked_ships") is Dictionary:
		unlocked_ships = d["unlocked_ships"].duplicate(true)
	mining_head_tier = clampi(int(d.get("mining_head_tier", 1)), 1, 3)
	ramscoop_tier = clampi(int(d.get("ramscoop_tier", 1)), 1, 3)
	hauler_has_ramscoop = bool(d.get("hauler_has_ramscoop", false))
	cargo_upgrade_level = clampi(int(d.get("cargo_upgrade_level", 0)), 0, 3)
	warp_upgrade_level = clampi(int(d.get("warp_upgrade_level", 0)), 0, 3)
	if d.get("system_deltas") is Dictionary:
		system_deltas = d["system_deltas"].duplicate(true)
		for dk in system_deltas.keys():
			var sd = system_deltas[dk]
			if sd is Dictionary:
				if not sd.has("body_names"):
					sd["body_names"] = {}
				if not sd.has("beacons"):
					sd["beacons"] = []
				if not sd.has("outposts"):
					sd["outposts"] = []
				if not sd.has("outpost_ledgers"):
					sd["outpost_ledgers"] = {}
				if not sd.has("carriers"):
					sd["carriers"] = []
				if not sd.has("stations"):
					sd["stations"] = []
				if not sd.has("logistics_routes"):
					sd["logistics_routes"] = []
	bookmarks.clear()
	var raw_bm = d.get("bookmarks", [])
	if raw_bm is Array:
		for item in raw_bm:
			if item is Dictionary:
				bookmarks.append({
					"gx": int(item.get("gx", 0)),
					"gy": int(item.get("gy", 0)),
					"label": String(item.get("label", "Sector (%d, %d)" % [int(item.get("gx", 0)), int(item.get("gy", 0))])),
				})
	unlocked_blueprints.clear()
	var raw_bps = d.get("unlocked_blueprints", [])
	if raw_bps is Array:
		for bp in raw_bps:
			var bp_s := String(bp)
			if GameCatalog.BLUEPRINTS.has(bp_s) and not unlocked_blueprints.has(bp_s):
				unlocked_blueprints.append(bp_s)
	carrier_modules = {}
	var raw_cm = d.get("carrier_modules", {})
	if raw_cm is Dictionary:
		for sl_k in raw_cm.keys():
			var mk := String(raw_cm[sl_k])
			if GameCatalog.CAPSHIP_MODULES.has(mk):
				carrier_modules[String(sl_k)] = mk
	capship_owned = bool(d.get("capship_owned", false))
	capship_moored_station_id = String(d.get("capship_moored_station_id", ""))
	capship_gx = int(d.get("capship_gx", current_gx))
	capship_gy = int(d.get("capship_gy", current_gy))
	if d.get("ship_assignments") is Dictionary:
		var raw_sa: Dictionary = d["ship_assignments"]
		for sk in ["explorer", "miner", "hauler", "interceptor"]:
			var bay := String(raw_sa.get(sk, "carrier"))
			if bay == "capship" or bay == "carrier" or bay.begins_with("station:"):
				ship_assignments[sk] = bay
			else:
				ship_assignments[sk] = "carrier"
	ship_station_meta = {}
	if d.get("ship_station_meta") is Dictionary:
		var raw_sm: Dictionary = d["ship_station_meta"]
		for sk in ["explorer", "miner", "hauler", "interceptor"]:
			if raw_sm.has(sk) and raw_sm[sk] is Dictionary:
				ship_station_meta[sk] = (raw_sm[sk] as Dictionary).duplicate(true)
	capship_modules = {}
	var raw_csm = d.get("capship_modules", {})
	if raw_csm is Dictionary:
		for sl_k in raw_csm.keys():
			var mk := String(raw_csm[sl_k])
			if GameCatalog.CAPSHIP_MODULES.has(mk):
				capship_modules[String(sl_k)] = mk
	capship_interior_components = {}
	var raw_cic = d.get("capship_interior_components", {})
	if raw_cic is Dictionary:
		capship_interior_components = (raw_cic as Dictionary).duplicate(true)
	capship_research = {}
	if d.get("capship_research") is Dictionary:
		capship_research = (d["capship_research"] as Dictionary).duplicate(true)
	var cs_spec: Dictionary = GameCatalog.SHIPS.get("capship", {})
	capship_max_fuel = float(cs_spec.get("fuel_cap", 1100.0))
	capship_max_hull = float(cs_spec.get("hull_cap", 960.0))
	capship_fuel = clampf(float(d.get("capship_fuel", capship_max_fuel)), 0.0, capship_max_fuel)
	capship_hull = clampf(float(d.get("capship_hull", capship_max_hull)), 1.0, capship_max_hull)
	alien_blueprints.clear()
	var raw_abp = d.get("alien_blueprints", [])
	if raw_abp is Array:
		for abp in raw_abp:
			var abp_s := String(abp)
			if abp_s != "" and not alien_blueprints.has(abp_s):
				alien_blueprints.append(abp_s)
	capship_blueprint_fragments = maxi(0, int(d.get("capship_blueprint_fragments", 0)))
	explored_planet_sectors = {}
	if d.get("explored_planet_sectors") is Dictionary:
		explored_planet_sectors = (d["explored_planet_sectors"] as Dictionary).duplicate(true)
	planet_signal_pings = {}
	if d.get("planet_signal_pings") is Dictionary:
		planet_signal_pings = (d["planet_signal_pings"] as Dictionary).duplicate(true)
	slain_planet_bosses = {}
	if d.get("slain_planet_bosses") is Dictionary:
		slain_planet_bosses = (d["slain_planet_bosses"] as Dictionary).duplicate(true)
	slain_sector_bosses = {}
	if d.get("slain_sector_bosses") is Dictionary:
		slain_sector_bosses = (d["slain_sector_bosses"] as Dictionary).duplicate(true)
	scanned_species = {}
	if d.get("scanned_species") is Dictionary:
		scanned_species = (d["scanned_species"] as Dictionary).duplicate(true)
	drilled_surface_tiles = {}
	if d.get("drilled_surface_tiles") is Dictionary:
		drilled_surface_tiles = (d["drilled_surface_tiles"] as Dictionary).duplicate(true)
	drilled_cave_tiles = {}
	if d.get("drilled_cave_tiles") is Dictionary:
		drilled_cave_tiles = (d["drilled_cave_tiles"] as Dictionary).duplicate(true)
	mined_asteroids = {}
	if d.get("mined_asteroids") is Dictionary:
		mined_asteroids = (d["mined_asteroids"] as Dictionary).duplicate(true)
	mined_cave_nodes = {}
	if d.get("mined_cave_nodes") is Dictionary:
		mined_cave_nodes = (d["mined_cave_nodes"] as Dictionary).duplicate(true)
	claimed_wrecks = {}
	if d.get("claimed_wrecks") is Dictionary:
		claimed_wrecks = (d["claimed_wrecks"] as Dictionary).duplicate(true)
	ship_items = {}
	if d.get("ship_items") is Dictionary:
		for ik in (d["ship_items"] as Dictionary).keys():
			var q := maxi(0, int(d["ship_items"][ik]))
			if q > 0:
				ship_items[String(ik)] = q
	carrier_items = {}
	if d.get("carrier_items") is Dictionary:
		for ik in (d["carrier_items"] as Dictionary).keys():
			var q := maxi(0, int(d["carrier_items"][ik]))
			if q > 0:
				carrier_items[String(ik)] = q
	charter_progress = {}
	if d.get("charter_progress") is Dictionary:
		charter_progress = (d["charter_progress"] as Dictionary).duplicate(true)
	charter_claimed = {}
	if d.get("charter_claimed") is Dictionary:
		charter_claimed = (d["charter_claimed"] as Dictionary).duplicate(true)
	session_tokens = {}
	if d.get("session_tokens") is Dictionary:
		for sk_tok in (d["session_tokens"] as Dictionary).keys():
			var tv := String(d["session_tokens"][sk_tok]).strip_edges()
			if tv != "":
				session_tokens[String(sk_tok)] = tv
	CharterDomain.evaluate_retroactive_progress(self)
	_recompute_carrier_caps()
	_recompute_capship_caps()
	# Re-apply saved carrier/capship vitals AFTER recomputing module-boosted caps so bonuses are never clamped away!
	carrier_fuel = clampf(float(d.get("carrier_fuel", carrier_max_fuel)), 0.0, carrier_max_fuel)
	carrier_hull = clampf(float(d.get("carrier_hull", carrier_max_hull)), 1.0, carrier_max_hull)
	capship_fuel = clampf(float(d.get("capship_fuel", capship_max_fuel)), 0.0, capship_max_fuel)
	capship_hull = clampf(float(d.get("capship_hull", capship_max_hull)), 1.0, capship_max_hull)

	var saved_cls := String(d.get("active_ship_class", "explorer"))
	var spec: Dictionary = GameCatalog.SHIPS.get(saved_cls, GameCatalog.SHIPS["explorer"])
	active_ship_class = saved_cls if GameCatalog.SHIPS.has(saved_cls) else "explorer"
	if active_ship_class == "carrier":
		max_fuel = carrier_max_fuel
		max_hull = carrier_max_hull
	elif active_ship_class == "capship":
		max_fuel = capship_max_fuel
		max_hull = capship_max_hull
	else:
		max_fuel = float(spec["fuel_cap"])
		max_hull = float(spec["hull_cap"])
	fuel = clampf(float(d.get("fuel", max_fuel)), 0.0, max_fuel)
	hull = clampf(float(d.get("hull", max_hull)), 1.0, max_hull)


func _write_json_atomic(target_path: String, text: String) -> bool:
	var tmp_path := target_path + ".tmp"
	var f := FileAccess.open(tmp_path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(text)
	f.flush()
	f.close()
	var abs_tmp := ProjectSettings.globalize_path(tmp_path)
	var abs_dst := ProjectSettings.globalize_path(target_path)
	var err := DirAccess.rename_absolute(abs_tmp, abs_dst)
	if err != OK:
		# Windows fallback if destination exists and rename_absolute refuses to clobber
		if FileAccess.file_exists(target_path):
			DirAccess.remove_absolute(abs_dst)
			err = DirAccess.rename_absolute(abs_tmp, abs_dst)
	if err != OK:
		var fb := FileAccess.open(target_path, FileAccess.WRITE)
		if fb == null:
			return false
		fb.store_string(text)
		fb.close()
	return true


func save_profile(sync_remote: bool = true) -> bool:
	# Never let headless automated verification scripts overwrite real player saves or last_pilot.json!
	if DisplayServer.get_name() == "headless":
		return true
	_ensure_profiles_dir()
	var data := to_profile_dict()
	var slot_path := get_profile_path_for_callsign(player_name)
	if not _write_json_atomic(slot_path, JSON.stringify(data, "\t")):
		return false

	# Remember last active callsign separately so two callsigns never overwrite each other
	_write_json_atomic(LAST_PILOT_PATH, JSON.stringify({
		"last_callsign": player_name,
		"last_slug": callsign_to_slug(player_name),
	}, "\t"))

	has_existing_save = true
	_dirty = false
	_autosave_timer = 0.0
	if sync_remote and NetworkClient != null and NetworkClient.is_online:
		NetworkClient.sync_player_profile(data)
		if capship_owned:
			NetworkClient.sync_capship_state()
	return true


func _load_profile_from_path(path: String) -> bool:
	if not FileAccess.file_exists(path):
		return false
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return false
	var raw := f.get_as_text()
	f.close()
	var parsed = JSON.parse_string(raw)
	if parsed is Dictionary:
		apply_profile_dict(parsed)
		return true
	return false


func load_profile() -> bool:
	# 1. Try last active per-callsign profile slot
	if FileAccess.file_exists(LAST_PILOT_PATH):
		var lf := FileAccess.open(LAST_PILOT_PATH, FileAccess.READ)
		if lf != null:
			var parsed = JSON.parse_string(lf.get_as_text())
			lf.close()
			if parsed is Dictionary:
				var last_cs := String(parsed.get("last_callsign", ""))
				if last_cs != "" and _load_profile_from_path(get_profile_path_for_callsign(last_cs)):
					return true

	# 2. Backward-compatible migration from legacy single user://pilot_profile.json
	if _load_profile_from_path(PROFILE_SAVE_PATH):
		save_profile(false)
		return true
	return false


func switch_or_create_profile(target_callsign: String) -> bool:
	var cleaned := target_callsign.strip_edges().left(24)
	if cleaned == "":
		return false
	var target_slug := callsign_to_slug(cleaned)
	var current_slug := callsign_to_slug(player_name)
	if target_slug == current_slug and has_existing_save:
		player_name = cleaned
		return true

	# Always flush the outgoing pilot's profile slot before switching so progress is never lost!
	if profile_configured and has_existing_save:
		save_profile(false)

	var slot_path := get_profile_path_for_callsign(cleaned)
	if FileAccess.file_exists(slot_path) and _load_profile_from_path(slot_path):
		player_name = cleaned
		session_id = "ses_%s_%04x" % [target_slug, randi() % 0x10000]
		has_existing_save = true
		pending_session_spawn = true
		pending_hyper_warp = false
		load_system(current_gx, current_gy)
		return true

	# Brand-new callsign: initialize a clean isolated pilot slot WITHOUT touching any other callsign's file!
	_reset_state_in_memory(cleaned)
	has_existing_save = false
	return false


func _reset_state_in_memory(new_callsign: String) -> void:
	var slug := callsign_to_slug(new_callsign)
	player_id = "pilot_%s" % slug
	session_id = "ses_%s_%04x" % [slug, randi() % 0x10000]
	if new_callsign.strip_edges() != "":
		player_name = new_callsign.strip_edges().left(24)
	profile_configured = true
	has_existing_save = false

	current_gx = 0
	current_gy = 0
	landed_body_index = -1
	saved_orbit_body_index = -1
	heat = 0.0
	warp_charge = 100.0
	standing = 0
	bounty_cr = 0
	criminal_until_sec = 0.0
	sec_offenses = 0
	carrier_modules.clear()
	capship_owned = false
	capship_moored_station_id = ""
	capship_gx = 0
	capship_gy = 0
	ship_assignments = {
		"explorer": "carrier",
		"miner": "carrier",
		"hauler": "carrier",
		"interceptor": "carrier",
	}
	ship_station_meta.clear()
	capship_modules.clear()
	capship_interior_components.clear()
	capship_research.clear()
	var cs_spec_rst: Dictionary = GameCatalog.SHIPS.get("capship", {})
	capship_max_fuel = float(cs_spec_rst.get("fuel_cap", 1100.0))
	capship_max_hull = float(cs_spec_rst.get("hull_cap", 960.0))
	capship_fuel = capship_max_fuel
	capship_hull = capship_max_hull
	alien_blueprints.clear()
	capship_blueprint_fragments = 0
	explored_planet_sectors.clear()
	planet_signal_pings.clear()
	slain_planet_bosses.clear()
	drilled_surface_tiles.clear()
	ship_items.clear()
	carrier_items.clear()
	charter_progress.clear()
	charter_claimed.clear()
	active_citadel_accessible = false
	active_docked_station_id = ""
	claimed_wrecks.clear()
	sector_events_cache.clear()
	boarded_station_id = ""
	boarded_station_module_id = ""
	return_docked_station_id = ""
	return_docked_module_id = ""
	_apply_progression_defaults()
	_recompute_carrier_caps()
	_recompute_capship_caps()
	carrier_deployed = (active_ship_class != "carrier")
	carrier_gx = 0
	carrier_gy = 0
	carrier_pos = Vector2.ZERO
	carrier_vel = Vector2.ZERO
	carrier_angle = 0.0
	carrier_orbit_body_index = -1
	carrier_orbit_radius = 0.0
	carrier_orbit_dir = 1.0
	carrier_lagrange_id = ""
	carrier_berthed_station_id = ""
	carrier_berthed_module_id = ""
	carrier_initialized = false
	saved_ship_valid = false
	saved_ship_gx = 0
	saved_ship_gy = 0
	saved_ship_pos = Vector2.ZERO
	saved_ship_vel = Vector2.ZERO
	saved_ship_angle = 0.0
	saved_orbit_lock_body_index = -1
	saved_orbit_lock_radius = 0.0
	saved_orbit_lock_dir = 1.0
	saved_lagrange_lock_id = ""
	saved_scene_mode = "solar"
	selected_landing_zone_id = "lz_01"
	saved_astronaut_valid = false
	saved_astronaut_pos = Vector2.ZERO
	saved_cave_cycle_id = -1
	active_cave_dungeon_id = 0
	active_cave_return_tile = Vector2i(-1, -1)
	active_cave_name = ""
	saved_station_id = ""
	saved_station_module_id = ""
	restore_surface_saved_pos = false
	restore_cave_saved_pos = false
	pending_session_spawn = true
	pending_hyper_warp = false
	mining_head_tier = 1
	ramscoop_tier = 1
	hauler_has_ramscoop = false
	cargo_upgrade_level = 0
	warp_upgrade_level = 0
	bookmarks.clear()
	pending_gate_arrival_station_id = ""
	unlocked_blueprints.clear()
	mined_asteroids.clear()
	mined_cave_nodes.clear()
	system_deltas.clear()
	load_system(0, 0)


func reset_profile(new_callsign: String = "") -> void:
	var target_name := new_callsign.strip_edges().left(24) if new_callsign.strip_edges() != "" else player_name
	var slot_path := get_profile_path_for_callsign(target_name)
	if FileAccess.file_exists(slot_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(slot_path))
	_reset_state_in_memory(target_name)
	save_profile(true)


func get_universal_time() -> float:
	return Time.get_unix_time_from_system() + server_time_offset


func get_seismic_remaining_sec() -> int:
	var now_sec := get_universal_time()
	var cycle_len := maxf(60.0, seismic_cycle_seconds)
	var cycle_id := int(floor(now_sec / cycle_len))
	seismic_cycle_id = cycle_id
	return maxi(0, int((cycle_id + 1) * cycle_len - now_sec))


func sector_key(gx: int, gy: int) -> String:
	return "%d,%d" % [gx, gy]


func load_system(gx: int, gy: int) -> Dictionary:
	current_gx = gx
	current_gy = gy
	landed_body_index = -1
	current_system_data = UniverseGenerator.generate_system(universe_seed, gx, gy)
	if not system_deltas.has(sector_key(gx, gy)):
		system_deltas[sector_key(gx, gy)] = {
			"gx": gx,
			"gy": gy,
			"discovered_by": null,
			"custom_name": null,
			"body_names": {},
			"beacons": [],
			"outposts": [],
			"outpost_ledgers": {},
			"carriers": [],
			"stations": [],
			"logistics_routes": [],
		}
	apply_custom_names_to_current_system()
	if Vector2(float(gx), float(gy)).length() >= 2.0:
		record_charter_step("reach_frontier")
	return current_system_data


func get_system_delta(gx: int, gy: int) -> Dictionary:
	var key := sector_key(gx, gy)
	if not system_deltas.has(key):
		system_deltas[key] = {
			"gx": gx,
			"gy": gy,
			"discovered_by": null,
			"custom_name": null,
			"body_names": {},
			"beacons": [],
			"outposts": [],
			"outpost_ledgers": {},
			"carriers": [],
			"stations": [],
			"logistics_routes": [],
			"security_logs": [],
		}
	if not system_deltas[key].has("outpost_ledgers"):
		system_deltas[key]["outpost_ledgers"] = {}
	if not system_deltas[key].has("body_names"):
		system_deltas[key]["body_names"] = {}
	if not system_deltas[key].has("stations"):
		system_deltas[key]["stations"] = []
	if not system_deltas[key].has("logistics_routes"):
		system_deltas[key]["logistics_routes"] = []
	if not system_deltas[key].has("security_logs"):
		system_deltas[key]["security_logs"] = []
	if not system_deltas[key].has("custom_name"):
		system_deltas[key]["custom_name"] = null
	return system_deltas[key]


# --- Milestone 8.1: Monitored Space Security Spectrum, Standing & Bounties ---
func is_pilot_criminal(now_sec: float = -1.0) -> bool:
	var t := now_sec if now_sec >= 0.0 else get_universal_time()
	return bounty_cr > 0 or standing <= -60 or criminal_until_sec > t


func get_criminal_remaining_sec(now_sec: float = -1.0) -> float:
	var t := now_sec if now_sec >= 0.0 else get_universal_time()
	return maxf(0.0, criminal_until_sec - t)


func get_standing_tier(p_standing: int = 9999, p_bounty: int = -1, p_criminal: bool = false) -> Dictionary:
	var st_v: int = standing if p_standing == 9999 else p_standing
	var b_v: int = bounty_cr if p_bounty < 0 else p_bounty
	return OutpostEconomy.get_standing_tier(st_v, b_v, p_criminal)


func compute_system_security(gx: int, gy: int, station_sec_override: int = -1) -> Dictionary:
	var station_sec: int = 0
	if station_sec_override >= 0:
		station_sec = station_sec_override
	else:
		var now_u: float = get_universal_time()
		var stns: Array = get_system_stations(gx, gy)
		if not stns.is_empty():
			for st in stns:
				var st_stats: Dictionary = get_station_stats(st, now_u)
				if int(st_stats.get("net_power", 0)) >= 0:
					station_sec += int(st_stats.get("security", 0))
		else:
			var sk: String = sector_key(gx, gy)
			if universe_summary.has(sk):
				station_sec = int(universe_summary[sk].get("station_security", 0))
	return OutpostEconomy.compute_system_security(gx, gy, station_sec)


func record_local_security_incident(gx: int, gy: int, incident_type: String, victim_name: String, station_name: String = "") -> Dictionary:
	var rule: Dictionary = GameCatalog.INCIDENT_RULES.get(incident_type, {})
	if rule.is_empty():
		return {"enforced": false}
	var sec := compute_system_security(gx, gy)
	if not bool(sec["monitored"]):
		return {"enforced": false, "security": sec}
	var scale := 1.0 if String(sec["zone_id"]) == "core_monitored" else 0.75
	var st_delta := int(roundf(float(rule.get("standing_delta", -12)) * scale))
	var b_add := int(roundf(float(rule.get("bounty_add", 200)) * scale))
	var crim_sec := float(roundf(float(rule.get("criminal_sec", 120)) * scale))
	var now_u := get_universal_time()
	standing = clampi(standing + st_delta, -100, 100)
	bounty_cr = maxi(0, bounty_cr + b_add)
	criminal_until_sec = maxf(criminal_until_sec, now_u + crim_sec)
	sec_offenses += 1
	var entry := {
		"id": "local_sec_%d" % Time.get_ticks_msec(),
		"time_sec": now_u,
		"type": incident_type,
		"label": String(rule.get("label", incident_type)),
		"aggressor_id": player_id,
		"aggressor_name": player_name,
		"victim_name": victim_name,
		"station_name": station_name,
		"bounty_added": b_add,
		"standing_delta": st_delta,
		"sec_rating": float(sec["rating"]),
	}
	var delta_sys := get_system_delta(gx, gy)
	var logs: Array = delta_sys.get("security_logs", [])
	logs.push_front(entry)
	if logs.size() > 30:
		logs.resize(30)
	delta_sys["security_logs"] = logs
	mark_dirty()
	system_delta_updated.emit(gx, gy)
	return {"enforced": true, "incident": entry, "security": sec}


func apply_local_clear_bounty() -> int:
	var paid := bounty_cr
	bounty_cr = 0
	criminal_until_sec = 0.0
	standing = maxi(standing, -10)
	mark_dirty()
	return paid


func apply_local_standing_gain(delta_st: int) -> int:
	standing = clampi(standing + delta_st, -100, 100)
	mark_dirty()
	return standing


func get_station_reinforcement_remaining(station: Dictionary, now_sec: float = -1.0) -> float:
	var t: float = now_sec if now_sec >= 0.0 else get_universal_time()
	return StationDomain.get_reinforcement_remaining(station, t)


func is_criminal_flagged() -> bool:
	return bounty_cr > 0 or criminal_until_sec > get_universal_time() or standing <= -60


func get_station_shield_info(station: Dictionary, now_sec: float = -1.0) -> Dictionary:
	var t: float = now_sec if now_sec >= 0.0 else get_universal_time()
	return StationDomain.get_station_shield_info(station, t)


func apply_local_station_damage(gx: int, gy: int, station_id: String, dmg: float) -> Dictionary:
	var st: Dictionary = get_station_by_id(gx, gy, station_id)
	if st.is_empty():
		return {"ok": false}
	var res: Dictionary = StationDomain.apply_station_damage(st, dmg, get_universal_time())
	if not bool(res.get("reinforced", false)) or bool(res.get("triggered_reinforcement", false)):
		mark_dirty()
		system_delta_updated.emit(gx, gy)
	return res


func apply_local_station_repair(gx: int, gy: int, station_id: String, use_vault: bool = true) -> Dictionary:
	if is_criminal_flagged():
		return {"ok": false, "error": "Criminal / Outlaw pilots cannot access Station Repair services", "criminal_blocked": true}
	var st: Dictionary = get_station_by_id(gx, gy, station_id)
	if st.is_empty():
		return {"ok": false, "error": "Station not found"}
	var info: Dictionary = get_station_shield_info(st)
	if not bool(info["damaged"]):
		return {"ok": true, "already_full": true, "repaired_hp": 0, "shield_hp": info["max_shield"], "max_shield": info["max_shield"]}
	var need_ore: int = 0 if sandbox_mode else int(info["repair_iron"])
	var is_owner: bool = (not bool(st.get("is_npc", false))) and String(st.get("owner", "")).strip_edges().to_lower() == player_name.strip_edges().to_lower()
	var sv: Dictionary = st.get("vault", {"iron": 0, "titanium": 0, "crystal": 0})
	var v_fe: int = int(sv.get("iron", 0)) if (use_vault and is_owner) else 0
	var v_ti: int = int(sv.get("titanium", 0)) if (use_vault and is_owner) else 0
	var h_fe: int = int(inventory.get("iron", 0))
	var h_ti: int = int(inventory.get("titanium", 0))
	if not sandbox_mode and (v_fe + h_fe < need_ore or v_ti + h_ti < need_ore):
		return {"ok": false, "error": "Need %d Fe + %d Ti to repair station shields" % [need_ore, need_ore]}
	var v_fe_used: int = mini(need_ore, v_fe) if not sandbox_mode else 0
	var v_ti_used: int = mini(need_ore, v_ti) if not sandbox_mode else 0
	var h_fe_used: int = maxi(0, need_ore - v_fe_used)
	var h_ti_used: int = maxi(0, need_ore - v_ti_used)
	if v_fe_used > 0 or v_ti_used > 0:
		sv["iron"] = maxi(0, int(sv.get("iron", 0)) - v_fe_used)
		sv["titanium"] = maxi(0, int(sv.get("titanium", 0)) - v_ti_used)
		st["vault"] = sv
	if h_fe_used > 0 or h_ti_used > 0:
		inventory["iron"] = maxi(0, h_fe - h_fe_used)
		inventory["titanium"] = maxi(0, h_ti - h_ti_used)
	var res: Dictionary = StationDomain.apply_station_repair(st, get_universal_time())
	res["vault_iron_spent"] = v_fe_used
	res["vault_ti_spent"] = v_ti_used
	res["hold_iron_spent"] = h_fe_used
	res["hold_ti_spent"] = h_ti_used
	mark_dirty()
	system_delta_updated.emit(gx, gy)
	return res


func get_system_display_name(gx: int, gy: int, fallback_name: String = "") -> String:
	var key := sector_key(gx, gy)
	if universe_summary.has(key):
		var sc = universe_summary[key].get("custom_name", null)
		if sc != null and String(sc).strip_edges() != "":
			return String(sc)
	if system_deltas.has(key):
		var dc = system_deltas[key].get("custom_name", null)
		if dc != null and String(dc).strip_edges() != "":
			return String(dc)
	if fallback_name != "":
		return fallback_name
	return String(UniverseGenerator.get_star_summary(universe_seed, gx, gy).get("name", "Sector"))


func apply_custom_names_to_current_system() -> void:
	if current_system_data.is_empty():
		return
	var delta := get_system_delta(current_gx, current_gy)
	var base_sys_name := String(current_system_data.get("summary", {}).get("name", current_system_data.get("name", "Sector")))
	var cname = delta.get("custom_name", null)
	current_system_data["name"] = String(cname) if (cname != null and String(cname).strip_edges() != "") else base_sys_name

	var bnames: Dictionary = delta.get("body_names", {})
	var bodies_arr: Array = current_system_data.get("bodies", [])
	for i in range(bodies_arr.size()):
		var b: Dictionary = bodies_arr[i]
		var bkey := str(i)
		if bnames.has(bkey) and String(bnames[bkey]).strip_edges() != "":
			b["name"] = String(bnames[bkey])
		elif i == 0:
			b["name"] = String(current_system_data["name"]) + " A"
		else:
			b["name"] = String(b.get("procedural_name", b.get("name", "Body")))

	for lp in current_system_data.get("lagrange_points", []):
		var bi := int(lp.get("body_index", -1))
		if bi >= 0 and bi < bodies_arr.size():
			var bnm := String(bodies_arr[bi]["name"])
			lp["body_name"] = bnm
			lp["label"] = "%s %s" % [bnm, String(lp["code"])]


func apply_local_rename(gx: int, gy: int, body_index: int, new_name: String) -> void:
	var delta := get_system_delta(gx, gy)
	var cleaned := new_name.strip_edges().left(28)
	if delta.get("discovered_by", null) == null:
		delta["discovered_by"] = player_name
	if body_index < 0:
		if cleaned != "":
			delta["custom_name"] = cleaned
		else:
			delta["custom_name"] = null
		var key := sector_key(gx, gy)
		if universe_summary.has(key):
			universe_summary[key]["custom_name"] = delta["custom_name"]
	else:
		var bnames: Dictionary = delta.get("body_names", {})
		if cleaned != "":
			bnames[str(body_index)] = cleaned
		else:
			bnames.erase(str(body_index))
		delta["body_names"] = bnames

	if gx == current_gx and gy == current_gy:
		apply_custom_names_to_current_system()
	mark_dirty()
	system_delta_updated.emit(gx, gy)
	universe_summary_updated.emit()


func apply_server_clock(payload: Dictionary) -> void:
	if payload.has("universe_seed"):
		var new_seed := int(payload["universe_seed"])
		if new_seed != universe_seed:
			universe_seed = new_seed
			current_system_data = UniverseGenerator.generate_system(universe_seed, current_gx, current_gy)
	if payload.has("server_time_sec"):
		server_time_offset = float(payload["server_time_sec"]) - Time.get_unix_time_from_system()
	if payload.has("seismic_cycle_seconds"):
		seismic_cycle_seconds = maxf(60.0, float(payload["seismic_cycle_seconds"]))
	if payload.has("seismic_cycle_id"):
		seismic_cycle_id = int(payload["seismic_cycle_id"])
	if payload.has("seismic_cycle_remaining_sec"):
		seismic_cycle_remaining_sec = int(payload["seismic_cycle_remaining_sec"])


func apply_system_delta(gx: int, gy: int, sys_dict: Dictionary, authoritative_names: bool = false) -> Dictionary:
	var key := sector_key(gx, gy)
	var prev: Dictionary = system_deltas.get(key, {})

	# Preserve any offline-built local outposts/beacons so a freshly-booted server never clobbers them!
	var srv_outposts: Array = (sys_dict.get("outposts", []) as Array).duplicate(true)
	var unsynced_outposts: Array = []
	var occupied_tiles: Dictionary = {}
	for so in srv_outposts:
		occupied_tiles["%d:%d:%d" % [int(so.get("body_index", 0)), int(so.get("tile_x", 0)), int(so.get("tile_y", 0))]] = true
	for lo in prev.get("outposts", []):
		if String(lo.get("id", "")).begins_with("local_"):
			var tk := "%d:%d:%d" % [int(lo.get("body_index", 0)), int(lo.get("tile_x", 0)), int(lo.get("tile_y", 0))]
			if not occupied_tiles.has(tk):
				srv_outposts.append(lo.duplicate(true))
				unsynced_outposts.append(lo.duplicate(true))
				occupied_tiles[tk] = true

	var srv_beacons: Array = (sys_dict.get("beacons", []) as Array).duplicate(true)
	var unsynced_beacons: Array = []
	for lb in prev.get("beacons", []):
		if String(lb.get("id", "")).begins_with("local_"):
			var dup_found := false
			var lx := float(lb.get("x", 0.0))
			var ly := float(lb.get("y", 0.0))
			var lname := String(lb.get("name", ""))
			for sb in srv_beacons:
				if String(sb.get("name", "")) == lname and Vector2(lx, ly).distance_to(Vector2(float(sb.get("x", 0.0)), float(sb.get("y", 0.0)))) < 45.0:
					dup_found = true
					break
			if not dup_found:
				srv_beacons.append(lb.duplicate(true))
				unsynced_beacons.append(lb.duplicate(true))

	var srv_ledgers: Dictionary = (sys_dict.get("outpost_ledgers", {}) as Dictionary).duplicate(true)
	var prev_ledgers: Dictionary = prev.get("outpost_ledgers", {})
	for lk in prev_ledgers.keys():
		if not srv_ledgers.has(lk) and unsynced_outposts.size() > 0:
			srv_ledgers[lk] = prev_ledgers[lk].duplicate(true)

	var merged_cname = sys_dict.get("custom_name", null)
	if not authoritative_names and merged_cname == null and prev.get("custom_name", null) != null:
		merged_cname = prev["custom_name"]
	var merged_bnames: Dictionary = (sys_dict.get("body_names", {}) as Dictionary).duplicate(true)
	if not authoritative_names and merged_bnames.is_empty() and prev.get("body_names", null) is Dictionary:
		merged_bnames = (prev.get("body_names", {}) as Dictionary).duplicate(true)

	var srv_stations: Array = (sys_dict.get("stations", []) as Array).duplicate(true)
	var seen_lps: Dictionary = {}
	for ss in srv_stations:
		seen_lps[String(ss.get("lagrange_id", ""))] = true
	for ps in prev.get("stations", []):
		if ps is Dictionary and String(ps.get("id", "")).begins_with("local_"):
			var lid := String(ps.get("lagrange_id", ""))
			if not seen_lps.has(lid):
				srv_stations.append(ps.duplicate(true))
				seen_lps[lid] = true

	var srv_routes: Array = (sys_dict.get("logistics_routes", []) as Array).duplicate(true)
	var seen_rids: Dictionary = {}
	for sr in srv_routes:
		seen_rids[String(sr.get("id", ""))] = true
	for pr in prev.get("logistics_routes", []):
		if pr is Dictionary and String(pr.get("id", "")).begins_with("local_"):
			var rid := String(pr.get("id", ""))
			if not seen_rids.has(rid):
				srv_routes.append(pr.duplicate(true))
				seen_rids[rid] = true

	var srv_sec_logs: Array = (sys_dict.get("security_logs", prev.get("security_logs", [])) as Array).duplicate(true)
	var srv_npc = sys_dict.get("npc_faction", prev.get("npc_faction", null))
	system_deltas[key] = {
		"gx": gx,
		"gy": gy,
		"discovered_by": sys_dict.get("discovered_by", prev.get("discovered_by", null)),
		"custom_name": merged_cname,
		"body_names": merged_bnames,
		"beacons": srv_beacons,
		"outposts": srv_outposts,
		"outpost_ledgers": srv_ledgers,
		"carriers": sys_dict.get("carriers", []),
		"stations": srv_stations,
		"logistics_routes": srv_routes,
		"security_logs": srv_sec_logs,
		"npc_faction": srv_npc.duplicate(true) if srv_npc is Dictionary else null,
	}
	if universe_summary.has(key):
		universe_summary[key]["custom_name"] = merged_cname
		universe_summary[key]["station_count"] = srv_stations.size()
		universe_summary[key]["logistics_count"] = srv_routes.size()
		if srv_npc is Dictionary:
			universe_summary[key]["npc_faction"] = srv_npc.duplicate(true)
		if sys_dict.get("discovered_by", null) != null:
			universe_summary[key]["discovered_by"] = sys_dict["discovered_by"]
	if gx == current_gx and gy == current_gy:
		apply_custom_names_to_current_system()
	evaluate_charter_retroactive()
	system_delta_updated.emit(gx, gy)
	if authoritative_names:
		universe_summary_updated.emit()
	return {
		"unsynced_outposts": unsynced_outposts,
		"unsynced_beacons": unsynced_beacons,
	}


func add_local_beacon(gx: int, gy: int, beacon: Dictionary) -> void:
	var delta := get_system_delta(gx, gy)
	var beacons: Array = delta["beacons"]
	beacons.append(beacon)
	system_delta_updated.emit(gx, gy)


# --- Milestone 6.1: Modular Lagrange Space Stations (Universal-Clock Scaffolding & Snap Sockets) ---
const STATION_DIR_VECS: Array[Vector2i] = [Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(0, -1)]


func get_system_stations(gx: int, gy: int) -> Array:
	var delta := get_system_delta(gx, gy)
	return delta.get("stations", [])


func get_station_by_id(gx: int, gy: int, station_id: String) -> Dictionary:
	if station_id.begins_with("capship_"):
		return get_virtual_capship_station_dict(station_id)
	for st in get_system_stations(gx, gy):
		if String(st.get("id", "")) == station_id:
			return st
	return {}


func get_station_module_progress(mod: Dictionary, now_sec: float = -1.0) -> float:
	var t_now: float = now_sec if now_sec >= 0.0 else get_universal_time()
	return StationDomain.get_module_progress(mod, t_now)


func get_station_stats(station: Dictionary, now_sec: float = -1.0) -> Dictionary:
	var t_now: float = now_sec if now_sec >= 0.0 else get_universal_time()
	return StationDomain.get_station_stats(station, t_now)


func get_station_open_sockets(station: Dictionary, now_sec: float = -1.0, for_mod_type: String = "") -> Array[Dictionary]:
	var t_now: float = now_sec if now_sec >= 0.0 else get_universal_time()
	return StationDomain.get_open_sockets(station, t_now, for_mod_type)


func get_station_reserved_clearance(station: Dictionary) -> Dictionary:
	return StationDomain.get_reserved_clearance_cells(station)


func can_salvage_station_module(station: Dictionary, module_id: String) -> Dictionary:
	return StationDomain.can_salvage_module(station, module_id)


func station_has_orbital_fabricator(station_id: String, gx: int = -99999, gy: int = -99999) -> bool:
	if station_id == "":
		return false
	var qx := current_gx if gx == -99999 else gx
	var qy := current_gy if gy == -99999 else gy
	var st := get_station_by_id(qx, qy, station_id)
	if st.is_empty():
		return false
	return bool(get_station_stats(st).get("has_fabricator", false))


func get_station_build_requirement_text(mod_type: String, station_id: String = "") -> String:
	if sandbox_mode:
		return "SANDBOX (FREE)"
	if mod_type == "core_hub":
		var have_c := get_accessible_item("station_core_kit")
		return "1x STATION CORE KIT (HAVE %d — CRAFT AT PLANET GROUND FAB)" % have_c
	var has_orb_fab := station_has_orbital_fabricator(station_id)
	var have_m := get_accessible_item("station_module_kit")
	if not has_orb_fab:
		return "1x STATION FRAME KIT (HAVE %d — BUILD ORBITAL FAB BAY TO BUILD FROM ORE)" % have_m
	if have_m > 0:
		return "1x STATION FRAME KIT (HAVE %d) OR STATION ORE" % have_m
	var sp: Dictionary = GameCatalog.STATION_MODULES.get(mod_type, {})
	return "Fe:%d Ti:%d Cry:%d" % [int(sp.get("cost_iron", 0)), int(sp.get("cost_titanium", 0)), int(sp.get("cost_crystal", 0))]


func can_afford_station_module(mod_type: String, station_id: String = "") -> bool:
	if not GameCatalog.STATION_MODULES.has(mod_type):
		return false
	if sandbox_mode:
		return true
	var ctx := get_inventory_context()
	var can_cit := bool(ctx["can_access_citadel"])
	if mod_type == "core_hub":
		return CharterDomain.get_accessible_item_count(self, "station_core_kit", can_cit) >= 1
	var has_orb_fab := (station_id == "") or station_has_orbital_fabricator(station_id)
	if CharterDomain.get_accessible_item_count(self, "station_module_kit", can_cit) >= 1:
		return true
	if not has_orb_fab:
		return false
	var sp: Dictionary = GameCatalog.STATION_MODULES[mod_type]
	var st_vault: Dictionary = {}
	if station_id != "":
		var st := get_station_by_id(current_gx, current_gy, station_id)
		if st.get("vault") is Dictionary:
			st_vault = st["vault"]
	var fe := int(inventory.get("iron", 0)) + (int(carrier_vault.get("iron", 0)) if can_cit else 0) + int(st_vault.get("iron", 0))
	var ti := int(inventory.get("titanium", 0)) + (int(carrier_vault.get("titanium", 0)) if can_cit else 0) + int(st_vault.get("titanium", 0))
	var cry := int(inventory.get("crystal", 0)) + (int(carrier_vault.get("crystal", 0)) if can_cit else 0) + int(st_vault.get("crystal", 0))
	return fe >= int(sp.get("cost_iron", 0)) and ti >= int(sp.get("cost_titanium", 0)) and cry >= int(sp.get("cost_crystal", 0))


func spend_for_station_module(mod_type: String, station_id: String = "") -> bool:
	last_station_vault_spend = {}
	last_station_mod_paid_with_kit = false
	if not can_afford_station_module(mod_type, station_id):
		return false
	if sandbox_mode:
		return true
	var ctx := get_inventory_context()
	var can_cit := bool(ctx["can_access_citadel"])
	if mod_type == "core_hub":
		if CharterDomain.spend_accessible_item(self, "station_core_kit", 1, can_cit):
			last_station_mod_paid_with_kit = true
			mark_dirty()
			return true
		return false
	if CharterDomain.get_accessible_item_count(self, "station_module_kit", can_cit) >= 1:
		CharterDomain.spend_accessible_item(self, "station_module_kit", 1, can_cit)
		last_station_mod_paid_with_kit = true
		mark_dirty()
		return true
	var sp: Dictionary = GameCatalog.STATION_MODULES[mod_type]
	var vfe := _spend_ore_with_station("iron", int(sp.get("cost_iron", 0)), station_id)
	var vti := _spend_ore_with_station("titanium", int(sp.get("cost_titanium", 0)), station_id)
	var vcry := _spend_ore_with_station("crystal", int(sp.get("cost_crystal", 0)), station_id)
	if vfe + vti + vcry > 0:
		last_station_vault_spend = {"iron": vfe, "titanium": vti, "crystal": vcry}
	mark_dirty()
	return true


func refund_station_module(mod_type: String, paid_with_kit: bool = false) -> Dictionary:
	var sp: Dictionary = GameCatalog.STATION_MODULES.get(mod_type, {})
	var ratio := float(GameCatalog.PROGRESSION.get("salvage_refund_ratio", 0.5))
	var ri := int(floor(float(sp.get("cost_iron", 0)) * ratio))
	var rt := int(floor(float(sp.get("cost_titanium", 0)) * ratio))
	var rc := int(floor(float(sp.get("cost_crystal", 0)) * ratio))
	# Prevent Frame Kit -> Jump Gate infinite ore loop: kit-built modules refund at most 50% of 1 Frame Kit's ore!
	if paid_with_kit:
		var kit_rec: Dictionary = GameCatalog.GROUND_RECIPES.get("craft_station_module_kits", {})
		var qty := maxi(1, int(kit_rec.get("output_qty", 2)))
		var kit_fe := int(floor((float(kit_rec.get("cost_iron", 16)) / float(qty)) * ratio))
		var kit_ti := int(floor((float(kit_rec.get("cost_titanium", 8)) / float(qty)) * ratio))
		var kit_cry := int(floor((float(kit_rec.get("cost_crystal", 2)) / float(qty)) * ratio))
		ri = mini(ri, kit_fe)
		rt = mini(rt, kit_ti)
		rc = mini(rc, kit_cry)
	carrier_vault["iron"] = int(carrier_vault.get("iron", 0)) + ri
	carrier_vault["titanium"] = int(carrier_vault.get("titanium", 0)) + rt
	carrier_vault["crystal"] = int(carrier_vault.get("crystal", 0)) + rc
	mark_dirty()
	return {"iron": ri, "titanium": rt, "crystal": rc}


func found_local_station(gx: int, gy: int, lagrange_id: String, stn_name: String) -> Dictionary:
	var delta := get_system_delta(gx, gy)
	var stations: Array = delta["stations"]
	for st in stations:
		if String(st.get("lagrange_id", "")) == lagrange_id:
			return {}
	var now_sec := get_universal_time()
	var core_sp: Dictionary = GameCatalog.STATION_MODULES.get("core_hub", {})
	var stn := {
		"id": "local_stn_%d" % Time.get_ticks_msec(),
		"name": stn_name if stn_name != "" else "%s's Station" % player_name,
		"owner": player_name,
		"lagrange_id": lagrange_id,
		"created_at_sec": now_sec,
		"last_fuel_tick_sec": now_sec,
		"vault": {"iron": 0, "titanium": 0, "crystal": 0},
		"fuel": 120.0,
		"modules": [
			{
				"id": "local_mod_core_%d" % Time.get_ticks_msec(),
				"type": "core_hub",
				"cell_x": 0,
				"cell_y": 0,
				"rot": 0,
				"owner": player_name,
				"build_started_sec": now_sec,
				"build_duration_sec": float(core_sp.get("build_duration_sec", 15.0)),
			}
		],
	}
	stations.append(stn)
	record_charter_step("found_station")
	mark_dirty()
	system_delta_updated.emit(gx, gy)
	universe_summary_updated.emit()
	return stn


func build_local_station_module(gx: int, gy: int, station_id: String, mod_type: String, cell_x: int, cell_y: int, rot: int, paid_with_kit: bool = false) -> Dictionary:
	var stn := get_station_by_id(gx, gy, station_id)
	if stn.is_empty():
		return {}
	var sp: Dictionary = GameCatalog.STATION_MODULES.get(mod_type, {})
	if sp.is_empty():
		return {}
	var mods: Array = stn.get("modules", [])
	for m in mods:
		if int(m.get("cell_x", 0)) == cell_x and int(m.get("cell_y", 0)) == cell_y:
			return {}
	var now_sec := get_universal_time()
	var mod := {
		"id": "local_mod_%d_%d" % [Time.get_ticks_msec(), mods.size()],
		"type": mod_type,
		"cell_x": cell_x,
		"cell_y": cell_y,
		"rot": ((rot % 4) + 4) % 4,
		"owner": player_name,
		"paid_with_kit": paid_with_kit,
		"build_started_sec": now_sec,
		"build_duration_sec": float(sp.get("build_duration_sec", 15.0)),
	}
	mods.append(mod)
	mark_dirty()
	system_delta_updated.emit(gx, gy)
	return mod


func remove_local_station_module(gx: int, gy: int, station_id: String, module_id: String) -> Dictionary:
	var stn := get_station_by_id(gx, gy, station_id)
	if stn.is_empty():
		return {}
	var mods: Array = stn.get("modules", [])
	for i in range(mods.size()):
		if String(mods[i].get("id", "")) == module_id:
			if String(mods[i].get("type", "")) == "core_hub":
				return {}
			var rem: Dictionary = mods[i]
			mods.remove_at(i)
			mark_dirty()
			system_delta_updated.emit(gx, gy)
			return rem
	return {}


func transfer_local_station(gx: int, gy: int, station_id: String, d_iron: int, d_ti: int, d_cry: int, d_fuel: float) -> Dictionary:
	var stn := get_station_by_id(gx, gy, station_id)
	if stn.is_empty():
		return {"iron": 0, "titanium": 0, "crystal": 0, "fuel": 0.0}
	var stats := get_station_stats(stn)
	stn["fuel"] = float(stats["live_fuel"])
	stn["last_fuel_tick_sec"] = get_universal_time()
	var v: Dictionary = stn.get("vault", {"iron": 0, "titanium": 0, "crystal": 0})
	var free_v := maxi(0, int(stats["vault_cap"]) - int(stats["vault_used"]))
	var res := {"iron": 0, "titanium": 0, "crystal": 0, "fuel": 0.0}
	for pair in [["iron", d_iron], ["titanium", d_ti], ["crystal", d_cry]]:
		var k: String = pair[0]
		var d: int = int(pair[1])
		var cur := int(v.get(k, 0))
		if d > 0:
			var add := mini(d, free_v)
			v[k] = cur + add
			free_v -= add
			res[k] = add
		elif d < 0:
			var take := mini(-d, cur)
			v[k] = cur - take
			res[k] = -take
	stn["vault"] = v
	var cur_f := float(stn.get("fuel", 0.0))
	if d_fuel > 0.0:
		var add_f := minf(d_fuel, maxf(0.0, float(stats["fuel_cap"]) - cur_f))
		stn["fuel"] = cur_f + add_f
		res["fuel"] = add_f
	elif d_fuel < 0.0:
		var take_f := minf(-d_fuel, cur_f)
		stn["fuel"] = cur_f - take_f
		res["fuel"] = -take_f
	mark_dirty()
	system_delta_updated.emit(gx, gy)
	return res


# --- Milestone 6.5: Walkable Modular Station Interiors, Room Components & Research Buffs ---
func can_afford_interior_component(comp_type: String, station_id: String = "") -> bool:
	if not GameCatalog.INTERIOR_COMPONENTS.has(comp_type):
		return false
	if sandbox_mode:
		return true
	var sp: Dictionary = GameCatalog.INTERIOR_COMPONENTS[comp_type]
	var stn := get_station_by_id(current_gx, current_gy, station_id) if station_id != "" else {}
	var sv: Dictionary = stn.get("vault", {})
	var avail_fe := get_combined_ore("iron") + int(sv.get("iron", 0))
	var avail_ti := get_combined_ore("titanium") + int(sv.get("titanium", 0))
	var avail_cry := get_combined_ore("crystal") + int(sv.get("crystal", 0))
	return (
		credits >= int(sp.get("cost_credits", 0))
		and avail_fe >= int(sp.get("cost_iron", 0))
		and avail_ti >= int(sp.get("cost_titanium", 0))
		and avail_cry >= int(sp.get("cost_crystal", 0))
	)


func _spend_ore_with_station(ore_key: String, amount: int, station_id: String) -> int:
	var rem := amount
	if rem <= 0:
		return 0
	var have_local := get_combined_ore(ore_key)
	var take_local := mini(rem, have_local)
	if take_local > 0:
		_spend_combined_ore(ore_key, take_local)
		rem -= take_local
	var spent_from_stn := 0
	if rem > 0 and station_id != "":
		var stn := get_station_by_id(current_gx, current_gy, station_id)
		if not stn.is_empty():
			var sv: Dictionary = stn.get("vault", {})
			var avail_sv := maxi(0, int(sv.get(ore_key, 0)))
			spent_from_stn = mini(rem, avail_sv)
			sv[ore_key] = maxi(0, avail_sv - spent_from_stn)
			stn["vault"] = sv
	return spent_from_stn


func spend_for_interior_component(comp_type: String, station_id: String = "") -> bool:
	last_station_vault_spend = {}
	if not can_afford_interior_component(comp_type, station_id):
		return false
	if sandbox_mode:
		return true
	var sp: Dictionary = GameCatalog.INTERIOR_COMPONENTS[comp_type]
	credits = maxi(0, credits - int(sp.get("cost_credits", 0)))
	var vfe := _spend_ore_with_station("iron", int(sp.get("cost_iron", 0)), station_id)
	var vti := _spend_ore_with_station("titanium", int(sp.get("cost_titanium", 0)), station_id)
	var vcry := _spend_ore_with_station("crystal", int(sp.get("cost_crystal", 0)), station_id)
	if vfe + vti + vcry > 0:
		last_station_vault_spend = {"iron": vfe, "titanium": vti, "crystal": vcry}
	mark_dirty()
	return true


func refund_interior_component(comp_type: String) -> Dictionary:
	var sp: Dictionary = GameCatalog.INTERIOR_COMPONENTS.get(comp_type, {})
	var ratio := 0.5
	var rcr := int(floor(float(sp.get("cost_credits", 0)) * ratio))
	var rfe := int(floor(float(sp.get("cost_iron", 0)) * ratio))
	var rti := int(floor(float(sp.get("cost_titanium", 0)) * ratio))
	var rcry := int(floor(float(sp.get("cost_crystal", 0)) * ratio))
	credits += rcr
	carrier_vault["iron"] = int(carrier_vault.get("iron", 0)) + rfe
	carrier_vault["titanium"] = int(carrier_vault.get("titanium", 0)) + rti
	carrier_vault["crystal"] = int(carrier_vault.get("crystal", 0)) + rcry
	mark_dirty()
	return {"credits": rcr, "iron": rfe, "titanium": rti, "crystal": rcry}


func install_local_station_component(gx: int, gy: int, station_id: String, module_id: String, slot_index: int, comp_type: String) -> Dictionary:
	var stn := get_station_by_id(gx, gy, station_id)
	if stn.is_empty() or not GameCatalog.INTERIOR_COMPONENTS.has(comp_type):
		return {}
	if not stn.has("interior_components") or not (stn["interior_components"] is Dictionary):
		stn["interior_components"] = {}
	var slot_key := "%s:%d" % [module_id, slot_index]
	var entry := {
		"type": comp_type,
		"module_id": module_id,
		"slot_index": slot_index,
		"installed_by": player_name,
		"installed_at_sec": get_universal_time(),
	}
	stn["interior_components"][slot_key] = entry
	mark_dirty()
	system_delta_updated.emit(gx, gy)
	return entry


func remove_local_station_component(gx: int, gy: int, station_id: String, module_id: String, slot_index: int) -> Dictionary:
	var stn := get_station_by_id(gx, gy, station_id)
	if stn.is_empty():
		return {}
	var comps: Dictionary = stn.get("interior_components", {}) if stn.get("interior_components", null) is Dictionary else {}
	var slot_key := "%s:%d" % [module_id, slot_index]
	if not comps.has(slot_key):
		return {}
	var rem: Dictionary = comps[slot_key]
	comps.erase(slot_key)
	stn["interior_components"] = comps
	mark_dirty()
	system_delta_updated.emit(gx, gy)
	return rem


func get_research_upgrade_cost(research_id: String, current_rank: int) -> Dictionary:
	var sp: Dictionary = GameCatalog.STATION_RESEARCH.get(research_id, {})
	if sp.is_empty():
		return {}
	var mult := pow(float(sp.get("rank_cost_mult", 1.65)), float(maxi(0, current_rank)))
	return {
		"credits": int(roundf(float(sp.get("base_credits", 450)) * mult)),
		"iron": int(roundf(float(sp.get("base_iron", 24)) * mult)),
		"titanium": int(roundf(float(sp.get("base_titanium", 14)) * mult)),
		"crystal": int(roundf(float(sp.get("base_crystal", 6)) * mult)),
	}


func can_afford_station_research(station: Dictionary, research_id: String) -> bool:
	var sp: Dictionary = GameCatalog.STATION_RESEARCH.get(research_id, {})
	if sp.is_empty():
		return false
	var rmap: Dictionary = station.get("research", {}) if station.get("research", null) is Dictionary else {}
	var cur_rank := int(rmap.get(research_id, 0))
	if cur_rank >= int(sp.get("max_rank", 3)):
		return false
	if sandbox_mode:
		return true
	var cost := get_research_upgrade_cost(research_id, cur_rank)
	var sv: Dictionary = station.get("vault", {})
	return (
		credits >= int(cost["credits"])
		and (get_combined_ore("iron") + int(sv.get("iron", 0))) >= int(cost["iron"])
		and (get_combined_ore("titanium") + int(sv.get("titanium", 0))) >= int(cost["titanium"])
		and (get_combined_ore("crystal") + int(sv.get("crystal", 0))) >= int(cost["crystal"])
	)


func spend_for_station_research(station: Dictionary, research_id: String) -> bool:
	last_station_vault_spend = {}
	if not can_afford_station_research(station, research_id):
		return false
	if sandbox_mode:
		return true
	var rmap: Dictionary = station.get("research", {}) if station.get("research", null) is Dictionary else {}
	var cur_rank := int(rmap.get(research_id, 0))
	var cost := get_research_upgrade_cost(research_id, cur_rank)
	var sid := String(station.get("id", ""))
	credits = maxi(0, credits - int(cost["credits"]))
	var vfe := _spend_ore_with_station("iron", int(cost["iron"]), sid)
	var vti := _spend_ore_with_station("titanium", int(cost["titanium"]), sid)
	var vcry := _spend_ore_with_station("crystal", int(cost["crystal"]), sid)
	if vfe + vti + vcry > 0:
		last_station_vault_spend = {"iron": vfe, "titanium": vti, "crystal": vcry}
	mark_dirty()
	return true


func upgrade_local_station_research(gx: int, gy: int, station_id: String, research_id: String) -> int:
	var stn := get_station_by_id(gx, gy, station_id)
	var sp: Dictionary = GameCatalog.STATION_RESEARCH.get(research_id, {})
	if stn.is_empty() or sp.is_empty():
		return 0
	if not stn.has("research") or not (stn["research"] is Dictionary):
		stn["research"] = {}
	var cur_rank := int(stn["research"].get(research_id, 0))
	var max_rank := int(sp.get("max_rank", 3))
	if cur_rank >= max_rank:
		return cur_rank
	var next_rank := cur_rank + 1
	stn["research"][research_id] = next_rank
	mark_dirty()
	system_delta_updated.emit(gx, gy)
	return next_rank


func get_fleet_station_buffs() -> Dictionary:
	return StationDomain.compute_fleet_station_buffs(system_deltas, get_universal_time(), player_name)


func get_station_trade_mult() -> float:
	return float(get_fleet_station_buffs().get("trade_mult", 1.0))


# --- Milestone 6.4: Physicalized Automated Logistics Fleet (Fragile Allegiance-Style) ---
func get_system_logistics_routes(gx: int, gy: int) -> Array:
	var delta := get_system_delta(gx, gy)
	return delta.get("logistics_routes", [])


func can_afford_logistics_ship(ship_type: String, pay_credits: bool = true) -> bool:
	if not GameCatalog.LOGISTICS_SHIPS.has(ship_type):
		return false
	if sandbox_mode:
		return true
	var sp: Dictionary = GameCatalog.LOGISTICS_SHIPS[ship_type]
	if pay_credits:
		return credits >= int(sp.get("cost_credits", 100))
	return (
		get_combined_ore("iron") >= int(sp.get("cost_iron", 0))
		and get_combined_ore("titanium") >= int(sp.get("cost_titanium", 0))
		and get_combined_ore("crystal") >= int(sp.get("cost_crystal", 0))
	)


func spend_for_logistics_ship(ship_type: String, pay_credits: bool = true) -> bool:
	if not can_afford_logistics_ship(ship_type, pay_credits):
		return false
	if sandbox_mode:
		return true
	var sp: Dictionary = GameCatalog.LOGISTICS_SHIPS[ship_type]
	if pay_credits:
		credits = maxi(0, credits - int(sp.get("cost_credits", 100)))
	else:
		_spend_combined_ore("iron", int(sp.get("cost_iron", 0)))
		_spend_combined_ore("titanium", int(sp.get("cost_titanium", 0)))
		_spend_combined_ore("crystal", int(sp.get("cost_crystal", 0)))
	mark_dirty()
	return true


func assign_local_logistics_route(gx: int, gy: int, ship_type: String, source_body_index: int, dest_type: String, dest_station_id: String = "") -> Dictionary:
	var delta := get_system_delta(gx, gy)
	var routes: Array = delta["logistics_routes"]
	if routes.size() >= GameCatalog.LOGISTICS_MAX_PER_SYSTEM:
		return {}
	var sp: Dictionary = GameCatalog.LOGISTICS_SHIPS.get(ship_type, {})
	if sp.is_empty():
		return {}
	var cyc := float(sp.get("cycle_sec", 42.0))
	var route := {
		"id": "local_log_%d_%d" % [Time.get_ticks_msec(), routes.size()],
		"owner": player_name,
		"ship_type": ship_type,
		"source_body_index": source_body_index,
		"dest_type": "carrier" if dest_type == "carrier" else "station",
		"dest_station_id": dest_station_id if dest_type == "station" else "",
		"cycle_sec": cyc,
		"phase_offset_sec": snappedf(fmod(float(routes.size()) * (cyc / 6.0), cyc), 0.01),
		"created_at_sec": get_universal_time(),
	}
	routes.append(route)
	mark_dirty()
	system_delta_updated.emit(gx, gy)
	return route


func remove_local_logistics_route(gx: int, gy: int, route_id: String) -> Dictionary:
	var delta := get_system_delta(gx, gy)
	var routes: Array = delta["logistics_routes"]
	for i in range(routes.size()):
		if String(routes[i].get("id", "")) == route_id:
			var rem: Dictionary = routes[i]
			routes.remove_at(i)
			mark_dirty()
			system_delta_updated.emit(gx, gy)
			return rem
	return {}


# --- Milestone 6.2: Nested Jump Points, Frontier Warp Network & Bookmarks ---
func _resolve_sector_name(gx: int, gy: int) -> String:
	var summary := UniverseGenerator.get_star_summary(universe_seed, gx, gy)
	return get_system_display_name(gx, gy, String(summary.get("name", "Sector (%d, %d)" % [gx, gy])))


func is_bookmarked(gx: int, gy: int) -> bool:
	for b in bookmarks:
		if int(b.get("gx", 0)) == gx and int(b.get("gy", 0)) == gy:
			return true
	return false


func toggle_bookmark(gx: int, gy: int, label: String = "") -> bool:
	for i in range(bookmarks.size()):
		if int(bookmarks[i].get("gx", 0)) == gx and int(bookmarks[i].get("gy", 0)) == gy:
			bookmarks.remove_at(i)
			mark_dirty()
			universe_summary_updated.emit()
			return false
	var clean_lbl := label.strip_edges()
	if clean_lbl == "":
		clean_lbl = _resolve_sector_name(gx, gy)
	bookmarks.append({"gx": gx, "gy": gy, "label": clean_lbl})
	mark_dirty()
	universe_summary_updated.emit()
	return true


func find_jump_gate_station(gx: int, gy: int, now_sec: float = -1.0) -> Dictionary:
	for st in get_system_stations(gx, gy):
		var stats := get_station_stats(st, now_sec)
		if bool(stats.get("has_jump_gate", false)):
			return st
	return {}


func system_has_jump_gate(gx: int, gy: int, now_sec: float = -1.0) -> bool:
	if not find_jump_gate_station(gx, gy, now_sec).is_empty():
		return true
	var key := sector_key(gx, gy)
	if universe_summary.has(key) and int(universe_summary[key].get("jump_gate_count", 0)) > 0:
		return true
	return false


func system_has_beacon(gx: int, gy: int) -> bool:
	var key := sector_key(gx, gy)
	if universe_summary.has(key) and int(universe_summary[key].get("beacon_count", 0)) > 0:
		return true
	if system_deltas.has(key):
		var bs = system_deltas[key].get("beacons", [])
		if bs is Array and (bs as Array).size() > 0:
			return true
	return false


func compute_hyper_warp_fuel_cost(from_gx: int, from_gy: int, to_gx: int, to_gy: int) -> float:
	if from_gx == to_gx and from_gy == to_gy:
		return 0.0
	if sandbox_mode or can_free_gate_jump(from_gx, from_gy, to_gx, to_gy):
		return 0.0
	var dist := Vector2(float(to_gx - from_gx), float(to_gy - from_gy)).length()
	return roundf(maxf(6.0, dist * 8.0))


func is_sector_discovered_or_visited(gx: int, gy: int) -> bool:
	var key := sector_key(gx, gy)
	if universe_summary.has(key) and universe_summary[key] is Dictionary:
		var udb = (universe_summary[key] as Dictionary).get("discovered_by", null)
		if udb != null and str(udb).strip_edges() != "":
			return true
	if system_deltas.has(key) and system_deltas[key] is Dictionary:
		var ddb = (system_deltas[key] as Dictionary).get("discovered_by", null)
		if ddb != null and str(ddb).strip_edges() != "":
			return true
	return false


func can_free_gate_jump(from_gx: int, from_gy: int, to_gx: int, to_gy: int) -> bool:
	if from_gx == to_gx and from_gy == to_gy:
		return false
	# Always allow returning home / leaping into ANY sector that has an active Jump Gate Station!
	if system_has_jump_gate(to_gx, to_gy):
		return true
	# From an active Jump Gate Station, leap freely out to any Beaconed or *already discovered* Bookmarked sector!
	# (Unvisited bookmarks stay map pins only — zero-fuel teleportation into uncharted Deep Frontier is blocked!)
	if system_has_jump_gate(from_gx, from_gy):
		if system_has_beacon(to_gx, to_gy):
			return true
		if is_bookmarked(to_gx, to_gy) and is_sector_discovered_or_visited(to_gx, to_gy):
			return true
	return false


func get_jump_network_nodes() -> Array[Dictionary]:
	var by_key: Dictionary = {}
	# 1. Jump Gate Stations & Beacons (from both universe_summary and local deltas — real stars only!)
	for k in universe_summary.keys():
		var s: Dictionary = universe_summary[k]
		var gx := int(s.get("gx", 0))
		var gy := int(s.get("gy", 0))
		if not UniverseGenerator.has_star(universe_seed, gx, gy):
			continue
		if int(s.get("jump_gate_count", 0)) > 0:
			by_key[k] = {"gx": gx, "gy": gy, "kind": "gate", "label": _resolve_sector_name(gx, gy)}
		elif int(s.get("beacon_count", 0)) > 0 and not by_key.has(k):
			by_key[k] = {"gx": gx, "gy": gy, "kind": "beacon", "label": _resolve_sector_name(gx, gy)}
	for k in system_deltas.keys():
		var d: Dictionary = system_deltas[k]
		var gx := int(d.get("gx", 0))
		var gy := int(d.get("gy", 0))
		if not UniverseGenerator.has_star(universe_seed, gx, gy):
			continue
		if not find_jump_gate_station(gx, gy).is_empty():
			by_key[k] = {"gx": gx, "gy": gy, "kind": "gate", "label": _resolve_sector_name(gx, gy)}
		elif system_has_beacon(gx, gy) and not by_key.has(k):
			by_key[k] = {"gx": gx, "gy": gy, "kind": "beacon", "label": _resolve_sector_name(gx, gy)}
	# 2. Pilot Bookmarks (upgrade beacon to bookmark tag if not a gate)
	for b in bookmarks:
		var gx := int(b.get("gx", 0))
		var gy := int(b.get("gy", 0))
		if not UniverseGenerator.has_star(universe_seed, gx, gy):
			continue
		var k := sector_key(gx, gy)
		if not by_key.has(k) or String(by_key[k]["kind"]) != "gate":
			by_key[k] = {"gx": gx, "gy": gy, "kind": "bookmark", "label": String(b.get("label", _resolve_sector_name(gx, gy)))}
	var out: Array[Dictionary] = []
	var order: Array[String] = ["gate", "bookmark", "beacon"]
	for kind_order in order:
		for k in by_key.keys():
			if String(by_key[k]["kind"]) == kind_order:
				out.append(by_key[k])
	return out


# --- Milestone 6.3: Credits Economy, Orbital Trade & Exotic Frontier Blueprints ---
func get_frontier_distance(gx: int, gy: int) -> float:
	return OutpostEconomy.get_frontier_distance(gx, gy)


func get_frontier_richness_mult(gx: int, gy: int) -> float:
	return OutpostEconomy.get_frontier_richness_mult(gx, gy)


func get_frontier_risk_label(gx: int, gy: int) -> String:
	return OutpostEconomy.get_frontier_risk_label(gx, gy)


func get_sector_npc_faction(gx: int, gy: int) -> Dictionary:
	var key := sector_key(gx, gy)
	if system_deltas.has(key):
		var nf = system_deltas[key].get("npc_faction", null)
		if nf is Dictionary and not (nf as Dictionary).is_empty():
			return nf as Dictionary
	if universe_summary.has(key):
		var unf = universe_summary[key].get("npc_faction", null)
		if unf is Dictionary and not (unf as Dictionary).is_empty():
			return unf as Dictionary
	# Offline / pre-fetch preview for anchored showcase sectors from npc_factions.json
	var anchored: Dictionary = GameCatalog.NPC_FACTIONS_CFG.get("anchored_sectors", {})
	if anchored.has(key):
		var anc: Dictionary = anchored[key]
		var fid := String(anc.get("faction_id", ""))
		var fdef: Dictionary = GameCatalog.NPC_FACTIONS.get(fid, {})
		if not fdef.is_empty():
			return {
				"faction_id": fid,
				"name": String(fdef.get("name", "NPC Faction")),
				"short_name": String(fdef.get("short_name", "NPC")),
				"color": fdef.get("color", Color(0.22, 0.96, 0.72)),
				"disposition": String(fdef.get("disposition", "neutral")),
				"specialty": String(fdef.get("specialty", "")),
				"stage": 3 if float(anc.get("initial_age_hours", 0.0)) >= 60.0 else 2,
				"trade_buy_mults": fdef.get("trade_buy_mults", {}),
			}
	return {}


func get_sector_market_prices(gx: int, gy: int, now_sec: float = -1.0) -> Dictionary:
	var t_now: float = now_sec if now_sec >= 0.0 else get_universal_time()
	var nf := get_sector_npc_faction(gx, gy)
	var npc_mults: Dictionary = nf.get("trade_buy_mults", {}) if (not nf.is_empty() and nf.get("trade_buy_mults") is Dictionary) else {}
	return OutpostEconomy.get_sector_market_prices(universe_seed, gx, gy, t_now, get_station_trade_mult(), npc_mults)


func has_blueprint(bp_id: String) -> bool:
	return unlocked_blueprints.has(bp_id)


func unlock_blueprint(bp_id: String) -> bool:
	if not GameCatalog.BLUEPRINTS.has(bp_id) or unlocked_blueprints.has(bp_id):
		return false
	unlocked_blueprints.append(bp_id)
	if bp_id == "bp_thermal_weave":
		var bonus := get_bp_hull_bonus()
		max_hull = float(get_ship_spec()["hull_cap"]) + bonus
		hull = minf(max_hull, hull + bonus)
		carrier_max_hull = float(GameCatalog.SHIPS["carrier"]["hull_cap"]) + bonus
		carrier_hull = minf(carrier_max_hull, carrier_hull + bonus)
	mark_dirty()
	return true


func buy_blueprint(bp_id: String) -> Dictionary:
	if not GameCatalog.BLUEPRINTS.has(bp_id):
		return {"ok": false, "msg": "UNKNOWN BLUEPRINT"}
	if has_blueprint(bp_id):
		return {"ok": false, "msg": "BLUEPRINT ALREADY INSTALLED"}
	var bp: Dictionary = GameCatalog.BLUEPRINTS[bp_id]
	var cost := int(bp.get("cost_credits", 300))
	if not sandbox_mode and credits < cost:
		return {"ok": false, "msg": "NEED %d Cr (HAVE %d Cr)" % [cost, credits]}
	if not sandbox_mode:
		credits -= cost
	unlock_blueprint(bp_id)
	return {"ok": true, "msg": "INSTALLED BLUEPRINT: %s (%s)!" % [String(bp["name"]).to_upper(), String(bp["tag"])]}


func try_discover_frontier_blueprint(gx: int, gy: int) -> String:
	var ly := get_frontier_distance(gx, gy)
	for bp_id in GameCatalog.BLUEPRINT_ORDER:
		if has_blueprint(bp_id):
			continue
		var bp: Dictionary = GameCatalog.BLUEPRINTS[bp_id]
		if ly >= float(bp.get("min_frontier_ly", 1.5)):
			unlock_blueprint(bp_id)
			return bp_id
	return ""


func get_bp_thrust_mult() -> float:
	return float(GameCatalog.BLUEPRINTS.get("bp_thruster_overclock", {}).get("thrust_mult", 1.18)) if has_blueprint("bp_thruster_overclock") else 1.0


func get_bp_turn_mult() -> float:
	return float(GameCatalog.BLUEPRINTS.get("bp_thruster_overclock", {}).get("turn_mult", 1.15)) if has_blueprint("bp_thruster_overclock") else 1.0


func get_bp_fuel_burn_mult() -> float:
	return float(GameCatalog.BLUEPRINTS.get("bp_fuel_efficiency", {}).get("fuel_burn_mult", 0.78)) if has_blueprint("bp_fuel_efficiency") else 1.0


func get_bp_mining_mult() -> float:
	var bp_m := float(GameCatalog.BLUEPRINTS.get("bp_mining_focus", {}).get("mining_mult", 1.35)) if has_blueprint("bp_mining_focus") else 1.0
	return bp_m * float(get_fleet_station_buffs().get("mining_speed_mult", 1.0))


func get_station_yield_mult() -> float:
	return float(get_fleet_station_buffs().get("yield_mult", 1.0))


func get_bp_heat_mult() -> float:
	return float(GameCatalog.BLUEPRINTS.get("bp_thermal_weave", {}).get("heat_mult", 0.65)) if has_blueprint("bp_thermal_weave") else 1.0


func get_bp_hull_bonus() -> float:
	var bp_h := float(GameCatalog.BLUEPRINTS.get("bp_thermal_weave", {}).get("hull_bonus", 40.0)) if has_blueprint("bp_thermal_weave") else 0.0
	return bp_h + float(get_fleet_station_buffs().get("hull_bonus", 0.0))


func get_bp_supercruise_speed_mult() -> float:
	return float(GameCatalog.BLUEPRINTS.get("bp_supercruise_coil", {}).get("supercruise_speed_mult", 1.30)) if has_blueprint("bp_supercruise_coil") else 1.0


func get_bp_supercruise_spool_mult() -> float:
	return float(GameCatalog.BLUEPRINTS.get("bp_supercruise_coil", {}).get("supercruise_spool_mult", 0.45)) if has_blueprint("bp_supercruise_coil") else 1.0


func has_deep_scanner_bp() -> bool:
	return has_blueprint("bp_deep_scanner") or bool(get_fleet_station_buffs().get("deep_scanner_unlocked", false))


func add_local_outpost(gx: int, gy: int, outpost: Dictionary) -> void:
	var delta := get_system_delta(gx, gy)
	var body_idx := int(outpost["body_index"])
	# Bank any offline production under the previous building rates before mutating
	bank_local_outpost_ledger(gx, gy, body_idx)

	var outposts: Array = delta["outposts"]
	var filtered: Array = []
	for o in outposts:
		if not (int(o.get("body_index", -1)) == body_idx and int(o.get("tile_x", -1)) == int(outpost["tile_x"]) and int(o.get("tile_y", -1)) == int(outpost["tile_y"])):
			filtered.append(o)
	filtered.append(outpost)
	delta["outposts"] = filtered
	system_delta_updated.emit(gx, gy)


func remove_local_outpost(gx: int, gy: int, body_index: int, tile_x: int, tile_y: int) -> Dictionary:
	var delta := get_system_delta(gx, gy)
	bank_local_outpost_ledger(gx, gy, body_index)
	var outposts: Array = delta["outposts"]
	var removed_obj: Dictionary = {}
	var filtered: Array = []
	for o in outposts:
		if int(o.get("body_index", -1)) == body_index and int(o.get("tile_x", -1)) == tile_x and int(o.get("tile_y", -1)) == tile_y:
			removed_obj = o
		else:
			filtered.append(o)
	delta["outposts"] = filtered
	if not removed_obj.is_empty():
		system_delta_updated.emit(gx, gy)
	return removed_obj


func refund_for_building(building_key: String) -> Dictionary:
	var bdef: Dictionary = GameCatalog.BUILDINGS.get(building_key, {})
	if bdef.is_empty():
		return {"iron": 0, "titanium": 0, "crystal": 0}
	var ratio := float(GameCatalog.PROGRESSION.get("salvage_refund_ratio", 0.5))
	var fe := add_ore("iron", int(floor(float(bdef["cost_iron"]) * ratio)))
	var ti := add_ore("titanium", int(floor(float(bdef["cost_titanium"]) * ratio)))
	var cry := add_ore("crystal", int(floor(float(bdef["cost_crystal"]) * ratio)))
	return {"iron": fe, "titanium": ti, "crystal": cry}


func compute_outpost_yield(gx: int, gy: int, body_index: int) -> Dictionary:
	var delta: Dictionary = get_system_delta(gx, gy)
	var body_biome: String = ""
	var b_list: Array = current_system_data.get("bodies", [])
	if gx == current_gx and gy == current_gy and body_index > 0 and body_index < b_list.size():
		body_biome = String(b_list[body_index].get("biome", "rocky"))
	return OutpostEconomy.compute_outpost_yield(universe_seed, gx, gy, body_index, delta, body_biome, get_universal_time())


func find_warp_relay_body(gx: int, gy: int) -> int:
	# Check live server universe summary first, then local system delta
	var key := sector_key(gx, gy)
	if universe_summary.has(key):
		var srv_bi := int(universe_summary[key].get("warp_relay_body", -1))
		if srv_bi > 0:
			return srv_bi
	var delta := get_system_delta(gx, gy)
	for o in delta.get("outposts", []):
		if String(o.get("type", "")) == "warp_relay":
			var bi := int(o.get("body_index", -1))
			if bi > 0 and bool(compute_outpost_yield(gx, gy, bi).get("has_warp_relay", false)):
				return bi
	return -1


func bank_local_outpost_ledger(gx: int, gy: int, body_index: int) -> Dictionary:
	var delta := get_system_delta(gx, gy)
	var stats := compute_outpost_yield(gx, gy, body_index)
	var now_sec := get_universal_time()
	var ledgers: Dictionary = delta.get("outpost_ledgers", {})
	var bkey_str := str(body_index)
	ledgers[bkey_str] = {
		"body_index": body_index,
		"last_collected_at_sec": now_sec,
		"stored_ore": float(stats["pending_ore"]),
		"stored_fuel": float(stats["pending_fuel"]),
	}
	delta["outpost_ledgers"] = ledgers
	return ledgers[bkey_str]


func collect_local_outpost(gx: int, gy: int, body_index: int, max_ore: int, max_fuel_amt: float) -> Dictionary:
	var ledger := bank_local_outpost_ledger(gx, gy, body_index)
	var avail_ore := int(floor(float(ledger["stored_ore"])))
	var taken_ore := mini(avail_ore, maxi(0, max_ore))
	var taken_fuel := minf(float(ledger["stored_fuel"]), maxf(0.0, max_fuel_amt))
	ledger["stored_ore"] = maxf(0.0, float(ledger["stored_ore"]) - float(taken_ore))
	ledger["stored_fuel"] = maxf(0.0, float(ledger["stored_fuel"]) - taken_fuel)
	ledger["last_collected_at_sec"] = get_universal_time()
	system_delta_updated.emit(gx, gy)
	return {"collected_ore": taken_ore, "collected_fuel": taken_fuel}


func body_has_outpost(gx: int, gy: int, body_index: int) -> bool:
	var delta := get_system_delta(gx, gy)
	for o in delta.get("outposts", []):
		if int(o.get("body_index", -1)) == body_index:
			return true
	return false


func get_body_outposts(gx: int, gy: int, body_index: int) -> Array:
	var out: Array = []
	var delta := get_system_delta(gx, gy)
	for o in delta.get("outposts", []):
		if int(o.get("body_index", -1)) == body_index:
			out.append(o)
	return out


func can_afford_building(building_key: String) -> bool:
	var bdef: Dictionary = GameCatalog.BUILDINGS[building_key]
	return (
		int(inventory.get("iron", 0)) >= int(bdef["cost_iron"])
		and int(inventory.get("titanium", 0)) >= int(bdef["cost_titanium"])
		and int(inventory.get("crystal", 0)) >= int(bdef["cost_crystal"])
	)


func spend_for_building(building_key: String) -> bool:
	if not can_afford_building(building_key):
		return false
	var bdef: Dictionary = GameCatalog.BUILDINGS[building_key]
	inventory["iron"] = int(inventory.get("iron", 0)) - int(bdef["cost_iron"])
	inventory["titanium"] = int(inventory.get("titanium", 0)) - int(bdef["cost_titanium"])
	inventory["crystal"] = int(inventory.get("crystal", 0)) - int(bdef["cost_crystal"])
	return true


func get_ship_spec(ship_key: String = "") -> Dictionary:
	var k := active_ship_class if ship_key == "" else ship_key
	return GameCatalog.SHIPS.get(k, GameCatalog.SHIPS["explorer"])


func get_cargo_used() -> int:
	return int(inventory.get("iron", 0)) + int(inventory.get("titanium", 0)) + int(inventory.get("crystal", 0))


func get_cargo_cap() -> int:
	var base_cap := int(get_ship_spec()["cargo_cap"])
	if active_ship_class == "carrier":
		return base_cap
	if active_ship_class == "capship":
		return get_capship_vault_cap()
	var bonus := float(GameCatalog.PROGRESSION.get("cargo_bonus_per_level", 0.35))
	return int(roundf(float(base_cap) * (1.0 + float(cargo_upgrade_level) * bonus)))


func get_effective_ramscoop_tier(ship_key: String = "") -> int:
	var k := active_ship_class if ship_key == "" else ship_key
	match k:
		"miner":
			return ramscoop_tier
		"hauler":
			return ramscoop_tier if hauler_has_ramscoop else 0
		_:
			return 0


func get_effective_mining_tier(ship_key: String = "") -> int:
	var k := active_ship_class if ship_key == "" else ship_key
	match k:
		"miner":
			return mining_head_tier
		"explorer", "hauler":
			return 1
		_:
			return 0


func get_effective_blink_range(ship_key: String = "") -> float:
	var spec := get_ship_spec(ship_key)
	var bonus := float(GameCatalog.PROGRESSION.get("warp_bonus_per_level", 0.25))
	return float(spec["blink_range"]) * (1.0 + float(warp_upgrade_level) * bonus)


func is_ship_unlocked(ship_key: String) -> bool:
	if ship_key == "capship":
		return capship_owned
	if sandbox_mode:
		return true
	return bool(unlocked_ships.get(ship_key, false))


func get_vault_used() -> int:
	return int(carrier_vault.get("iron", 0)) + int(carrier_vault.get("titanium", 0)) + int(carrier_vault.get("crystal", 0))


func save_active_ship_vitals() -> void:
	if active_ship_class == "carrier":
		carrier_fuel = clampf(fuel, 0.0, carrier_max_fuel)
		carrier_hull = clampf(hull, 0.0, carrier_max_hull)
	elif active_ship_class == "capship":
		capship_fuel = clampf(fuel, 0.0, capship_max_fuel)
		capship_hull = clampf(hull, 0.0, capship_max_hull)
	else:
		ship_fuels[active_ship_class] = clampf(fuel, 0.0, max_fuel)
		ship_hulls[active_ship_class] = clampf(hull, 0.0, max_hull)


func set_active_ship_class(new_class: String) -> void:
	if not GameCatalog.SHIPS.has(new_class):
		return
	save_active_ship_vitals()
	var spec: Dictionary = GameCatalog.SHIPS[new_class]
	active_ship_class = new_class
	_recompute_capship_caps()
	max_fuel = float(spec["fuel_cap"])
	max_hull = float(spec["hull_cap"])
	if new_class == "carrier":
		max_fuel = carrier_max_fuel
		max_hull = carrier_max_hull
		fuel = clampf(carrier_fuel, 0.0, max_fuel)
		hull = clampf(carrier_hull, 1.0, max_hull)
	elif new_class == "capship":
		max_fuel = capship_max_fuel
		max_hull = capship_max_hull
		fuel = clampf(capship_fuel, 0.0, max_fuel)
		hull = clampf(capship_hull, 1.0, max_hull)
	else:
		fuel = clampf(float(ship_fuels.get(new_class, max_fuel)), 0.0, max_fuel)
		hull = clampf(float(ship_hulls.get(new_class, max_hull)), 1.0, max_hull)


func pump_fuel_carrier_to_ship(amount: float = 999.0) -> float:
	if active_ship_class == "carrier":
		return 0.0
	var need := maxf(0.0, max_fuel - fuel)
	var transfer := minf(amount, minf(need, carrier_fuel))
	if transfer > 0.01:
		carrier_fuel = maxf(0.0, carrier_fuel - transfer)
		fuel = minf(max_fuel, fuel + transfer)
		ship_fuels[active_ship_class] = fuel
	return transfer


func pump_fuel_ship_to_carrier(amount: float = 999.0, keep_reserve: float = 15.0) -> float:
	if active_ship_class == "carrier":
		return 0.0
	var spare := maxf(0.0, fuel - keep_reserve)
	var room := maxf(0.0, carrier_max_fuel - carrier_fuel)
	var transfer := minf(amount, minf(spare, room))
	if transfer > 0.01:
		fuel = maxf(0.0, fuel - transfer)
		carrier_fuel = minf(carrier_max_fuel, carrier_fuel + transfer)
		ship_fuels[active_ship_class] = fuel
	return transfer


func get_combined_ore(ore_type: String) -> int:
	return int(inventory.get(ore_type, 0)) + int(carrier_vault.get(ore_type, 0))


func can_afford_recipe(recipe_key: String, station_vault: Dictionary = {}) -> bool:
	var r: Dictionary = GameCatalog.FABRICATOR_RECIPES.get(recipe_key, {})
	if r.is_empty():
		return false
	return (
		get_combined_ore("iron") + int(station_vault.get("iron", 0)) >= int(r["cost_iron"])
		and get_combined_ore("titanium") + int(station_vault.get("titanium", 0)) >= int(r["cost_titanium"])
		and get_combined_ore("crystal") + int(station_vault.get("crystal", 0)) >= int(r["cost_crystal"])
	)


func _spend_combined_ore(ore_type: String, cost: int) -> int:
	var from_vault := mini(int(carrier_vault.get(ore_type, 0)), cost)
	carrier_vault[ore_type] = int(carrier_vault.get(ore_type, 0)) - from_vault
	var rem := cost - from_vault
	if rem > 0:
		var from_inv := mini(int(inventory.get(ore_type, 0)), rem)
		inventory[ore_type] = int(inventory.get(ore_type, 0)) - from_inv
		rem -= from_inv
	return rem


func craft_fabricator_recipe(recipe_key: String, station_vault: Dictionary = {}) -> Dictionary:
	if not GameCatalog.FABRICATOR_RECIPES.has(recipe_key):
		return {"ok": false, "msg": "UNKNOWN RECIPE"}

	# Pre-condition checks
	match recipe_key:
		"mining_head_2":
			if mining_head_tier >= 2:
				return {"ok": false, "msg": "MINING HEAD ALREADY TIER %d" % mining_head_tier}
		"mining_head_3":
			if mining_head_tier < 2:
				return {"ok": false, "msg": "CRAFT MINING HEAD T2 FIRST"}
			if mining_head_tier >= 3:
				return {"ok": false, "msg": "MINING HEAD ALREADY MAX TIER"}
		"ramscoop_hauler":
			if hauler_has_ramscoop:
				return {"ok": false, "msg": "ATLAS HAULER ALREADY HAS RAMSCOOP MOUNTED"}
		"ramscoop_2":
			if ramscoop_tier >= 2:
				return {"ok": false, "msg": "RAMSCOOP ALREADY TIER %d" % ramscoop_tier}
		"ramscoop_3":
			if ramscoop_tier < 2:
				return {"ok": false, "msg": "CRAFT RAMSCOOP T2 FIRST"}
			if ramscoop_tier >= 3:
				return {"ok": false, "msg": "RAMSCOOP ALREADY MAX TIER"}
		"cargo_rack":
			var max_c := int(GameCatalog.PROGRESSION.get("cargo_max_level", 3))
			if cargo_upgrade_level >= max_c:
				return {"ok": false, "msg": "CARGO RACKS ALREADY MAX LV.%d" % max_c}
		"warp_capacitor":
			var max_w := int(GameCatalog.PROGRESSION.get("warp_max_level", 3))
			if warp_upgrade_level >= max_w:
				return {"ok": false, "msg": "WARP CAPACITOR ALREADY MAX LV.%d" % max_w}
		"unlock_hauler":
			if bool(unlocked_ships.get("hauler", false)):
				return {"ok": false, "msg": "ATLAS HAULER ALREADY FABRICATED"}
		"unlock_interceptor":
			if bool(unlocked_ships.get("interceptor", false)):
				return {"ok": false, "msg": "VIPER INTERCEPTOR ALREADY FABRICATED"}

	if not can_afford_recipe(recipe_key, station_vault):
		var src_lbl := "HOLD + CITADEL + STATION VAULT" if not station_vault.is_empty() else "HOLD + CARRIER VAULT"
		return {"ok": false, "msg": "INSUFFICIENT ORE IN %s" % src_lbl}

	var r: Dictionary = GameCatalog.FABRICATOR_RECIPES[recipe_key]
	var stn_fe := _spend_combined_ore("iron", int(r["cost_iron"]))
	var stn_ti := _spend_combined_ore("titanium", int(r["cost_titanium"]))
	var stn_cry := _spend_combined_ore("crystal", int(r["cost_crystal"]))
	var stn_spent := {"iron": stn_fe, "titanium": stn_ti, "crystal": stn_cry}

	var msg := "CRAFTED!"
	match recipe_key:
		"mining_head_2":
			mining_head_tier = 2
			msg = "INSTALLED MINING HEAD T2 — CLASS II TITANIUM ASTEROIDS UNLOCKED!"
		"mining_head_3":
			mining_head_tier = 3
			msg = "INSTALLED MINING HEAD T3 — CLASS III WARP-CRYSTAL MONOLITHS UNLOCKED!"
		"ramscoop_hauler":
			hauler_has_ramscoop = true
			msg = "MOUNTED RAMSCOOP ON ATLAS HAULER — FUEL TANKER MODE READY!"
		"ramscoop_2":
			ramscoop_tier = 2
			msg = "UPGRADED TO RAMSCOOP T2 — SAFE OUTER STAR CORONA SKIMMING UNLOCKED!"
		"ramscoop_3":
			ramscoop_tier = 3
			msg = "UPGRADED TO RAMSCOOP T3 — DEEP INNER STAR CORONA HARVESTING UNLOCKED!"
		"cargo_rack":
			cargo_upgrade_level += 1
			var cpct := int(roundf(float(GameCatalog.PROGRESSION.get("cargo_bonus_per_level", 0.35)) * 100.0))
			msg = "CARGO RACKS UPGRADED TO LV.%d (+%d%% HOLD)!" % [cargo_upgrade_level, cargo_upgrade_level * cpct]
		"warp_capacitor":
			warp_upgrade_level += 1
			var wpct := int(roundf(float(GameCatalog.PROGRESSION.get("warp_bonus_per_level", 0.25)) * 100.0))
			msg = "WARP CAPACITOR UPGRADED TO LV.%d (+%d%% BLINK RANGE)!" % [warp_upgrade_level, warp_upgrade_level * wpct]
		"hull_patch":
			var s_heal := float(GameCatalog.PROGRESSION.get("hull_patch_ship_heal", 60.0))
			var c_heal := float(GameCatalog.PROGRESSION.get("hull_patch_carrier_heal", 120.0))
			hull = minf(max_hull, hull + s_heal)
			carrier_hull = minf(carrier_max_hull, carrier_hull + c_heal)
			for sk in ship_hulls.keys():
				var cap := float(GameCatalog.SHIPS[sk]["hull_cap"])
				ship_hulls[sk] = minf(cap, float(ship_hulls[sk]) + s_heal)
			msg = "HULL PLATING PATCHED (+%.0f SHIP / +%.0f CARRIER HULL)!" % [s_heal, c_heal]
		"unlock_hauler":
			unlocked_ships["hauler"] = true
			msg = "ATLAS BULK HAULER FABRICATED IN CARRIER BAY!"
		"unlock_interceptor":
			unlocked_ships["interceptor"] = true
			msg = "VIPER INTERCEPTOR FABRICATED IN CARRIER BAY!"
	mark_dirty()
	return {"ok": true, "msg": msg, "station_spent": stn_spent}


func deposit_cargo_to_carrier() -> int:
	var moved := 0
	for k in ["iron", "titanium", "crystal"]:
		var amt := int(inventory.get(k, 0))
		if amt > 0:
			carrier_vault[k] = int(carrier_vault.get(k, 0)) + amt
			inventory[k] = 0
			moved += amt
	if moved > 0:
		mark_dirty()
	return moved


func board_citadel_for_session_start() -> Dictionary:
	# Always resume a fresh game session aboard your Citadel Carrier at its last saved location.
	# If you closed the game while undocked in a shuttle, safely preserve its fuel/hull and stow its cargo.
	var recalled_from := ""
	var stowed_ore := 0
	var switched_system := false
	if active_ship_class != "carrier":
		recalled_from = active_ship_class
		save_active_ship_vitals()
		stowed_ore = deposit_cargo_to_carrier()
		set_active_ship_class("carrier")
	carrier_deployed = false
	if carrier_initialized and (carrier_gx != current_gx or carrier_gy != current_gy):
		load_system(carrier_gx, carrier_gy)
		switched_system = true
	return {
		"recalled_from": recalled_from,
		"stowed_ore": stowed_ore,
		"switched_system": switched_system,
	}


func withdraw_starter_kit_from_carrier() -> void:
	# Keep a small building/supply reserve handy if vault has extra
	for k in ["iron", "titanium", "crystal"]:
		var want := 12 if k == "iron" else (4 if k == "titanium" else 2)
		var have := int(inventory.get(k, 0))
		var need := maxi(0, want - have)
		var avail := int(carrier_vault.get(k, 0))
		var free_space := maxi(0, get_cargo_cap() - get_cargo_used())
		var take := mini(need, mini(avail, free_space))
		if take > 0:
			carrier_vault[k] = avail - take
			inventory[k] = have + take


func get_skiff_cargo_cap() -> int:
	return SKIFF_CARGO_CAP


func get_skiff_cargo_used() -> int:
	return int(skiff_cargo.get("iron", 0)) + int(skiff_cargo.get("titanium", 0)) + int(skiff_cargo.get("crystal", 0))


func add_skiff_ore(ore_type: String, amount: int) -> int:
	var free_s := maxi(0, get_skiff_cargo_cap() - get_skiff_cargo_used())
	var added := mini(amount, free_s)
	if added > 0:
		skiff_cargo[ore_type] = int(skiff_cargo.get(ore_type, 0)) + added
		mark_dirty()
	return added


func unload_skiff_to_ship() -> int:
	var moved := 0
	for ore_k in ["crystal", "titanium", "iron"]:
		var have := int(skiff_cargo.get(ore_k, 0))
		if have <= 0:
			continue
		var free_c := maxi(0, get_cargo_cap() - get_cargo_used())
		var take := mini(have, free_c)
		if take > 0:
			skiff_cargo[ore_k] = have - take
			inventory[ore_k] = int(inventory.get(ore_k, 0)) + take
			moved += take
	if moved > 0:
		mark_dirty()
	return moved


func add_ore(ore_type: String, amount: int) -> int:
	if active_ship_class == "carrier":
		carrier_vault[ore_type] = int(carrier_vault.get(ore_type, 0)) + amount
		if amount > 0:
			mark_dirty()
		return amount
	var free_space := maxi(0, get_cargo_cap() - get_cargo_used())
	var added := mini(amount, free_space)
	if added > 0:
		inventory[ore_type] = int(inventory.get(ore_type, 0)) + added
		mark_dirty()
	return added


func notify(text: String) -> void:
	status_message.emit(text)


# --- Milestone 4.2 Live Galaxy Events (bit-exact deterministic hash matching server/galaxy_events.mjs) ---

static func _imul32(a: int, b: int) -> int:
	return OutpostEconomy.imul32(a, b)


static func event_hash_int(seed_val: int, a: int = 0, b: int = 0, c: int = 0, d: int = 0) -> int:
	return OutpostEconomy.event_hash_int(seed_val, a, b, c, d)


func apply_bloom_schedule(sched: Dictionary) -> void:
	if not sched.is_empty():
		bloom_schedule = sched.duplicate(true)


func apply_sector_events(gx: int, gy: int, ev: Dictionary) -> void:
	if ev.is_empty():
		return
	sector_events_cache[sector_key(gx, gy)] = ev.duplicate(true)
	for w in ev.get("wrecks", []):
		if w is Dictionary and bool(w.get("claimed", false)):
			claimed_wrecks[String(w.get("id", ""))] = String(w.get("claimed_by", "Pilot"))
	sector_events_updated.emit(gx, gy)


func mark_wreck_claimed(gx: int, gy: int, wreck_id: String, by_pilot: String) -> void:
	if wreck_id == "":
		return
	claimed_wrecks[wreck_id] = by_pilot
	var key := sector_key(gx, gy)
	if sector_events_cache.has(key):
		for w in sector_events_cache[key].get("wrecks", []):
			if w is Dictionary and String(w.get("id", "")) == wreck_id:
				w["claimed"] = true
				w["claimed_by"] = by_pilot
	sector_events_updated.emit(gx, gy)


func get_bloom_info(gx: int, gy: int) -> Dictionary:
	return OutpostEconomy.get_bloom_info(universe_seed, gx, gy, get_universal_time(), bloom_schedule)


func get_solar_flare_state(gx: int, gy: int, sim_time_sec: float = -1.0) -> Dictionary:
	var now_sec: float = sim_time_sec if sim_time_sec >= 0.0 else get_universal_time()
	var cached_ev: Dictionary = sector_events_cache.get(sector_key(gx, gy), {})
	return OutpostEconomy.get_solar_flare_state(universe_seed, gx, gy, now_sec, cached_ev)


func get_sector_wrecks(gx: int, gy: int) -> Array[Dictionary]:
	var cached_ev: Dictionary = sector_events_cache.get(sector_key(gx, gy), {})
	return OutpostEconomy.get_sector_wrecks(universe_seed, gx, gy, get_universal_time(), cached_ev, claimed_wrecks)


# ==============================================================================
# MILESTONE 8.3 — HOSTILE SENTIENT ALIEN FACTIONS & MODULAR CAPITAL SHIPS
# ==============================================================================

func get_sector_faction(gx: int, gy: int) -> Dictionary:
	return OutpostEconomy.get_sector_faction(gx, gy)


func get_alien_blueprint_bonuses() -> Dictionary:
	return {
		"thrust_mult": 1.10 if alien_blueprints.has("vexari_overdrive") else 1.0,
		"shield_mult": 1.15 if alien_blueprints.has("kethril_phase_shield") else 1.0,
		"weapon_mult": 1.12 if alien_blueprints.has("aurelian_siege_rail") else 1.0,
	}


func unlock_alien_blueprint(bp_id: String, bp_name: String) -> bool:
	if bp_id == "" or alien_blueprints.has(bp_id):
		return false
	alien_blueprints.append(bp_id)
	mark_dirty()
	notify("★ ALIEN TECH DECODED: %s!" % bp_name.to_upper())
	return true


func get_carrier_module_bonuses() -> Dictionary:
	return FleetHardpoints.compute_module_bonuses(carrier_modules)


func get_carrier_vault_cap() -> int:
	return FleetHardpoints.compute_vault_cap(1200, carrier_modules)


func _recompute_carrier_caps() -> void:
	var caps: Dictionary = FleetHardpoints.compute_ship_caps("carrier", 540.0, 420.0, carrier_modules)
	carrier_max_fuel = float(caps["max_fuel"])
	carrier_max_hull = float(caps["max_hull"])
	if active_ship_class == "carrier":
		max_fuel = carrier_max_fuel
		max_hull = carrier_max_hull


func install_carrier_module(slot_id: String, mod_key: String) -> Dictionary:
	var res: Dictionary = FleetHardpoints.install_module(self, carrier_modules, slot_id, mod_key)
	if not bool(res.get("ok", false)):
		return res
	var sp: Dictionary = res["module"]
	_recompute_carrier_caps()
	carrier_hull = minf(carrier_max_hull, carrier_hull + float(sp.get("hull_bonus", 0.0)))
	if active_ship_class == "carrier":
		hull = carrier_hull
	mark_dirty()
	return res


func salvage_carrier_module(slot_id: String) -> Dictionary:
	var res: Dictionary = FleetHardpoints.salvage_module(self, carrier_modules, slot_id)
	if not bool(res.get("ok", false)):
		return res
	_recompute_carrier_caps()
	carrier_fuel = minf(carrier_fuel, carrier_max_fuel)
	carrier_hull = minf(carrier_hull, carrier_max_hull)
	if active_ship_class == "carrier":
		fuel = minf(fuel, max_fuel)
		hull = minf(hull, max_hull)
	mark_dirty()
	return res


# ==============================================================================
# MILESTONE 9.2+ — FOG-OF-WAR PLANETARY CARTOGRAPHY & SIGNAL TRIANGULATION
# ==============================================================================

func _planet_cart_key(gx: int, gy: int, body_idx: int) -> String:
	return "%d,%d:%d" % [gx, gy, body_idx]


func get_charted_sectors_for_body(gx: int, gy: int, body_idx: int) -> Array:
	var pk := _planet_cart_key(gx, gy, body_idx)
	if not explored_planet_sectors.has(pk) or not (explored_planet_sectors[pk] is Array):
		explored_planet_sectors[pk] = ["0,0"]
	return explored_planet_sectors[pk]


func is_planet_sector_charted(gx: int, gy: int, body_idx: int, mkey: String) -> bool:
	return get_charted_sectors_for_body(gx, gy, body_idx).has(mkey)


func chart_planet_sector(gx: int, gy: int, body_idx: int, mkey: String, credit_reward: int = 45) -> bool:
	var arr := get_charted_sectors_for_body(gx, gy, body_idx)
	if arr.has(mkey):
		return false
	arr.append(mkey)
	if credit_reward > 0:
		credits += credit_reward
	mark_dirty()
	return true


func get_signal_pings_for_body(gx: int, gy: int, body_idx: int) -> int:
	return int(planet_signal_pings.get(_planet_cart_key(gx, gy, body_idx), 0))


func add_signal_ping_for_body(gx: int, gy: int, body_idx: int) -> int:
	var pk := _planet_cart_key(gx, gy, body_idx)
	var nv := int(planet_signal_pings.get(pk, 0)) + 1
	planet_signal_pings[pk] = nv
	mark_dirty()
	return nv


func is_apex_lair_triangulated(gx: int, gy: int, body_idx: int) -> bool:
	return get_signal_pings_for_body(gx, gy, body_idx) >= 3


func grant_capship_blueprint_fragment() -> Dictionary:
	capship_blueprint_fragments += 1
	mark_dirty()
	var needed := 3
	return {
		"fragments": capship_blueprint_fragments,
		"needed": needed,
		"completed": capship_blueprint_fragments >= needed,
		"just_completed": capship_blueprint_fragments == needed,
	}


# ==============================================================================
# MILESTONE 9.3 — STANDALONE BOARDABLE MULTIPLAYER CAPITAL SHIP
# ==============================================================================

func get_capship_station_id() -> String:
	return "capship_%s" % callsign_to_slug(player_name)


func commission_capital_ship(moored_station_id: String = "") -> Dictionary:
	if capship_owned:
		if moored_station_id != "" and capship_moored_station_id == "":
			capship_moored_station_id = moored_station_id
			capship_gx = current_gx
			capship_gy = current_gy
		return {"ok": true, "already_owned": true}
	if not sandbox_mode:
		if capship_blueprint_fragments < 3:
			return {"ok": false, "error": "NEED 3/3 CAPSHIP BLUEPRINT FRAGMENTS (HAVE %d/3 — HUNT TOXIC HULK LAIRS!)" % capship_blueprint_fragments}
		var need_fe := 120
		var need_ti := 75
		var need_cry := 35
		var need_cr := 1500
		if get_combined_ore("iron") < need_fe or get_combined_ore("titanium") < need_ti or get_combined_ore("crystal") < need_cry or credits < need_cr:
			return {"ok": false, "error": "NEED Fe:%d Ti:%d Cry:%d & %d Cr" % [need_fe, need_ti, need_cry, need_cr]}
		_spend_combined_ore("iron", need_fe)
		_spend_combined_ore("titanium", need_ti)
		_spend_combined_ore("crystal", need_cry)
		credits -= need_cr
	capship_owned = true
	unlocked_ships["capship"] = true
	capship_moored_station_id = moored_station_id
	capship_gx = current_gx
	capship_gy = current_gy
	_recompute_capship_caps()
	capship_fuel = capship_max_fuel
	capship_hull = capship_max_hull
	mark_dirty()
	return {"ok": true}


func get_ship_assignment(ship_key: String) -> String:
	return String(ship_assignments.get(ship_key, "carrier"))


func get_ship_size_class(ship_key: String) -> String:
	return String(GameCatalog.SHIPS.get(ship_key, {}).get("size_class", "small"))


func get_station_subdeck_capacity(station: Dictionary) -> int:
	if station.is_empty():
		return 0
	var now_sec := get_universal_time()
	var cap := 0
	for m in station.get("modules", []):
		if not (m is Dictionary):
			continue
		if get_station_module_progress(m, now_sec) < 1.0:
			continue
		var mtype := String(m.get("type", ""))
		var sp: Dictionary = GameCatalog.STATION_MODULES.get(mtype, {})
		cap += int(sp.get("subdeck_capacity", 0))
	return cap


func get_citadel_bay_count() -> int:
	var cnt := 0
	for sk in ["explorer", "miner", "hauler", "interceptor"]:
		if is_ship_unlocked(sk) and get_ship_assignment(sk) == "carrier":
			cnt += 1
	return cnt


func get_capship_bay_count() -> int:
	var cnt := 0
	for sk in ["explorer", "miner", "hauler", "interceptor"]:
		if is_ship_unlocked(sk) and get_ship_assignment(sk) == "capship":
			cnt += 1
	return cnt


func get_station_parked_ships(station_id: String) -> Array[String]:
	var out: Array[String] = []
	if station_id == "":
		return out
	var target := "station:" + station_id
	for sk in ["explorer", "miner", "hauler", "interceptor"]:
		if is_ship_unlocked(sk) and get_ship_assignment(sk) == target:
			out.append(sk)
	return out


func get_ship_station_meta(ship_key: String) -> Dictionary:
	var m = ship_station_meta.get(ship_key, null)
	return m if (m is Dictionary) else {}


func get_ship_location_label(ship_key: String) -> String:
	var asgn := get_ship_assignment(ship_key)
	if asgn == "carrier":
		return "CITADEL BAY"
	if asgn == "capship":
		return "SOVEREIGN BAY"
	if asgn.begins_with("station:"):
		var meta := get_ship_station_meta(ship_key)
		var st_name := String(meta.get("station_name", "SPACE STATION")).to_upper()
		var gx := int(meta.get("gx", current_gx))
		var gy := int(meta.get("gy", current_gy))
		return "%s (%d,%d)" % [st_name, gx, gy]
	return "CITADEL BAY"


func park_ship_at_station(ship_key: String, station_id: String, station_name: String, gx: int, gy: int, module_id: String = "") -> Dictionary:
	if station_id == "":
		return {"ok": false, "error": "Missing station id"}
	return transfer_ship_assignment(ship_key, "station:" + station_id, {
		"station_id": station_id,
		"station_name": station_name,
		"gx": gx,
		"gy": gy,
		"module_id": module_id,
	})


func transfer_ship_assignment(ship_key: String, target_bay: String, meta: Dictionary = {}) -> Dictionary:
	if ship_key == "carrier" or ship_key == "capship":
		return {"ok": false, "error": "Capital hulls cannot be stowed inside another ship's bay!"}
	if not GameCatalog.SHIPS.has(ship_key):
		return {"ok": false, "error": "Unknown ship class"}
	var is_station := target_bay.begins_with("station:") and target_bay.length() > 8
	if target_bay != "carrier" and target_bay != "capship" and not is_station:
		return {"ok": false, "error": "Invalid hangar bay"}
	if target_bay == "capship" and not capship_owned:
		return {"ok": false, "error": "Build a 3+ Station Drydock & commission your Sovereign Capital Ship first!"}
	var cur := get_ship_assignment(ship_key)
	if target_bay == "carrier" and cur != "carrier":
		if get_citadel_bay_count() >= CITADEL_SMALL_SHIP_CAP:
			return {"ok": false, "error": "CITADEL BAY FULL (%d/%d) — PARK A SHIP AT A SPACE STATION FIRST!" % [get_citadel_bay_count(), CITADEL_SMALL_SHIP_CAP]}
	elif target_bay == "capship" and cur != "capship":
		if get_capship_bay_count() >= CAPSHIP_SMALL_SHIP_CAP:
			return {"ok": false, "error": "SOVEREIGN BAY FULL (%d/%d)!" % [get_capship_bay_count(), CAPSHIP_SMALL_SHIP_CAP]}
	ship_assignments[ship_key] = target_bay
	if is_station:
		var st_id := target_bay.substr(8)
		ship_station_meta[ship_key] = {
			"station_id": st_id,
			"station_name": String(meta.get("station_name", "Space Station")),
			"gx": int(meta.get("gx", current_gx)),
			"gy": int(meta.get("gy", current_gy)),
			"module_id": String(meta.get("module_id", "")),
		}
	else:
		ship_station_meta.erase(ship_key)
	mark_dirty()
	return {"ok": true, "ship": ship_key, "bay": target_bay}


func get_capship_module_bonuses() -> Dictionary:
	return FleetHardpoints.compute_module_bonuses(capship_modules)


func get_capship_vault_cap() -> int:
	return FleetHardpoints.compute_vault_cap(3200, capship_modules)


func _recompute_capship_caps() -> void:
	var caps: Dictionary = FleetHardpoints.compute_ship_caps("capship", 1100.0, 960.0, capship_modules)
	capship_max_fuel = float(caps["max_fuel"])
	capship_max_hull = float(caps["max_hull"])
	if active_ship_class == "capship":
		max_fuel = capship_max_fuel
		max_hull = capship_max_hull


func install_capship_module(slot_id: String, mod_key: String) -> Dictionary:
	var res: Dictionary = FleetHardpoints.install_module(self, capship_modules, slot_id, mod_key)
	if not bool(res.get("ok", false)):
		return res
	var sp: Dictionary = res["module"]
	_recompute_capship_caps()
	capship_hull = minf(capship_max_hull, capship_hull + float(sp.get("hull_bonus", 0.0)))
	if active_ship_class == "capship":
		hull = capship_hull
	mark_dirty()
	return res


func salvage_capship_module(slot_id: String) -> Dictionary:
	var res: Dictionary = FleetHardpoints.salvage_module(self, capship_modules, slot_id)
	if not bool(res.get("ok", false)):
		return res
	_recompute_capship_caps()
	capship_fuel = minf(capship_fuel, capship_max_fuel)
	capship_hull = minf(capship_hull, capship_max_hull)
	if active_ship_class == "capship":
		fuel = minf(fuel, max_fuel)
		hull = minf(hull, max_hull)
	mark_dirty()
	return res


func get_active_module_bonuses(ship_cls: String = "") -> Dictionary:
	var cls: String = ship_cls if ship_cls != "" else active_ship_class
	if cls == "capship":
		return get_capship_module_bonuses()
	if cls == "carrier":
		return get_carrier_module_bonuses()
	return FleetHardpoints.empty_bonuses()


func is_planet_boss_slain(gx: int, gy: int, body_index: int, lair_id: String) -> bool:
	var k := "%d,%d:%d:%s" % [gx, gy, body_index, lair_id]
	return bool(slain_planet_bosses.get(k, false))


func mark_planet_boss_slain(gx: int, gy: int, body_index: int, lair_id: String) -> void:
	var k := "%d,%d:%d:%s" % [gx, gy, body_index, lair_id]
	slain_planet_bosses[k] = true
	mark_dirty()


func get_drilled_surface_tiles(gx: int, gy: int, body_index: int) -> Array:
	var k := "%d,%d:%d" % [gx, gy, body_index]
	var raw = drilled_surface_tiles.get(k, [])
	return raw if raw is Array else []


func record_drilled_surface_tile(gx: int, gy: int, body_index: int, tx: int, ty: int) -> void:
	var k := "%d,%d:%d" % [gx, gy, body_index]
	var arr: Array = []
	if drilled_surface_tiles.has(k) and drilled_surface_tiles[k] is Array:
		arr = drilled_surface_tiles[k]
	var tk := "%d,%d" % [tx, ty]
	if not arr.has(tk):
		arr.append(tk)
		if arr.size() > 2048:
			arr.pop_front()
		drilled_surface_tiles[k] = arr
		mark_dirty()


func apply_remote_capship_dict(slug: String, cs_dict: Dictionary) -> void:
	if slug == "" or cs_dict.is_empty():
		return
	remote_capships_cache[slug.to_lower()] = cs_dict.duplicate(true)
	system_delta_updated.emit(current_gx, current_gy)


func get_virtual_capship_station_dict(req_id: String = "") -> Dictionary:
	var cid: String = req_id if req_id != "" else get_capship_station_id()
	var is_mine: bool = (cid == get_capship_station_id())
	var owner_slug: String = cid.substr(8).to_lower() if cid.begins_with("capship_") else callsign_to_slug(player_name)
	return StationDomain.build_virtual_capship_station(
		cid, is_mine, owner_slug, player_name, carrier_vault, capship_fuel,
		capship_interior_components, capship_research, remote_capships_cache
	)


func install_capship_interior_component(module_id: String, slot_index: int, comp_key: String) -> Dictionary:
	var ckey := "%s:%d" % [module_id, slot_index]
	var entry := {
		"module_id": module_id,
		"slot_index": slot_index,
		"type": comp_key,
		"owner": player_name,
	}
	capship_interior_components[ckey] = entry
	mark_dirty()
	if NetworkClient != null and NetworkClient.is_online:
		NetworkClient.sync_capship_state()
	return entry


func remove_capship_interior_component(module_id: String, slot_index: int) -> bool:
	var ckey := "%s:%d" % [module_id, slot_index]
	if capship_interior_components.has(ckey):
		capship_interior_components.erase(ckey)
		mark_dirty()
		if NetworkClient != null and NetworkClient.is_online:
			NetworkClient.sync_capship_state()
		return true
	return false


func upgrade_capship_research(research_id: String) -> int:
	var nxt := int(capship_research.get(research_id, 0)) + 1
	capship_research[research_id] = nxt
	mark_dirty()
	if NetworkClient != null and NetworkClient.is_online:
		NetworkClient.sync_capship_state()
	return nxt


# ==============================================================================
# MILESTONE 10.1 — PHYSICALIZED CARGO MANIFEST, GROUND FAB & FRONTIER CHARTER
# ==============================================================================

func get_inventory_context() -> Dictionary:
	var mode: String = saved_scene_mode
	var can_cit: bool = false
	var can_stn: bool = false
	var stn_id: String = active_docked_station_id
	var loc_lbl: String = "IN ORBIT"
	var cit_lock: String = ""
	var stn_lock: String = ""
	if mode == "surface":
		loc_lbl = "PLANET SURFACE (LOCAL SUIT & LANDED SHIP HOLD)"
		can_cit = false
		can_stn = false
		stn_id = ""
		cit_lock = "CITADEL IS IN ORBIT — LAUNCH TO ACCESS"
		stn_lock = "ON PLANET SURFACE — DOCK AT STATION TO ACCESS"
	elif mode == "cave":
		loc_lbl = "SUBTERRANEAN CAVERN (LOCAL SUIT PACK)"
		can_cit = false
		can_stn = false
		stn_id = ""
		cit_lock = "DEEP UNDERGROUND — LAUNCH TO ORBIT TO ACCESS"
		stn_lock = "DEEP UNDERGROUND — DOCK AT STATION TO ACCESS"
	elif mode == "station_interior":
		stn_id = boarded_station_id if boarded_station_id != "" else active_docked_station_id
		loc_lbl = "ABOARD SPACE STATION DECKS"
		can_stn = (stn_id != "" and not stn_id.begins_with("capship_"))
		can_cit = (active_ship_class == "carrier") or (carrier_berthed_station_id != "" and carrier_berthed_station_id == stn_id)
		if not can_cit:
			cit_lock = "CITADEL NOT BERTHED AT THIS STATION"
	else:
		if active_docked_station_id != "":
			loc_lbl = "DOCKED AT SPACE STATION"
			can_stn = true
		else:
			loc_lbl = "ORBITAL SPACE (%s)" % String(get_ship_spec().get("name", "SHIP")).to_upper()
			stn_lock = "DOCK AT A SPACE STATION TO TRANSFER"
		can_cit = (active_ship_class == "carrier") or active_citadel_accessible
		if not can_cit:
			cit_lock = "FLY CLOSE TO YOUR CITADEL CARRIER TO ACCESS VAULT"
	return {
		"location_mode": mode,
		"location_label": loc_lbl,
		"can_access_ship": true,
		"can_access_citadel": can_cit,
		"can_access_station": can_stn,
		"docked_station_id": stn_id,
		"surface_body_index": landed_body_index if mode == "surface" else -1,
		"citadel_lock_reason": cit_lock,
		"station_lock_reason": stn_lock,
	}


func get_ship_item(item_id: String) -> int:
	return CharterDomain.get_item_qty(ship_items, item_id)


func get_carrier_item(item_id: String) -> int:
	return CharterDomain.get_item_qty(carrier_items, item_id)


func get_accessible_item(item_id: String) -> int:
	var ctx := get_inventory_context()
	return CharterDomain.get_accessible_item_count(self, item_id, bool(ctx["can_access_citadel"]))


func add_ship_item(item_id: String, qty: int = 1) -> int:
	var added := CharterDomain.add_item(ship_items, item_id, qty)
	if added > 0:
		if item_id == "quantum_core":
			record_charter_step("recover_qcore")
		mark_dirty()
		charter_updated.emit()
	return added


func transfer_item_ship_carrier(item_id: String, to_carrier: bool, qty: int = 99) -> int:
	var ctx := get_inventory_context()
	if not bool(ctx["can_access_citadel"]):
		return 0
	var moved := CharterDomain.transfer_item(ship_items, carrier_items, item_id, qty) if to_carrier else CharterDomain.transfer_item(carrier_items, ship_items, item_id, qty)
	if moved > 0:
		mark_dirty()
		charter_updated.emit()
	return moved


func transfer_ore_ship_carrier(ore_key: String, to_carrier: bool, max_qty: int = 9999) -> int:
	var ctx := get_inventory_context()
	if not bool(ctx["can_access_citadel"]):
		return 0
	if to_carrier:
		var avail := int(inventory.get(ore_key, 0))
		var space := maxi(0, get_carrier_vault_cap() - get_vault_used())
		var moved := mini(mini(avail, max_qty), space)
		if moved <= 0:
			return 0
		inventory[ore_key] = avail - moved
		carrier_vault[ore_key] = int(carrier_vault.get(ore_key, 0)) + moved
		mark_dirty()
		return moved
	var avail_v := int(carrier_vault.get(ore_key, 0))
	var hold_space := maxi(0, get_cargo_cap() - get_cargo_used())
	var moved_in := mini(mini(avail_v, max_qty), hold_space)
	if moved_in <= 0:
		return 0
	carrier_vault[ore_key] = avail_v - moved_in
	inventory[ore_key] = int(inventory.get(ore_key, 0)) + moved_in
	mark_dirty()
	return moved_in


func can_afford_ground_recipe(recipe_key: String, allow_citadel: bool = false, station_vault: Dictionary = {}) -> bool:
	return CharterDomain.can_afford_ground_recipe(self, recipe_key, allow_citadel, station_vault)


func craft_ground_recipe(recipe_key: String, allow_citadel: bool = false, station_vault: Dictionary = {}) -> Dictionary:
	var res := CharterDomain.craft_ground_recipe(self, recipe_key, allow_citadel, station_vault)
	if bool(res.get("ok", false)):
		charter_updated.emit()
	return res


func record_charter_step(step_id: String) -> bool:
	if step_id == "" or bool(charter_progress.get(step_id, false)):
		return false
	charter_progress[step_id] = true
	mark_dirty()
	# Check if a whole tier just became ready to claim!
	for t in GameCatalog.CHARTER_TIERS:
		var tid := String(t.get("id", ""))
		if bool(charter_claimed.get(tid, false)):
			continue
		for st in t.get("steps", []):
			if String(st.get("id", "")) == step_id:
				if CharterDomain.is_tier_complete(self, t):
					notify("★ %s COMPLETE — OPEN CHARTER [J] TO CLAIM REWARD!" % String(t.get("title", "TIER")))
				else:
					notify("✓ CHARTER STEP: %s" % String(st.get("label", step_id)))
				break
	charter_updated.emit()
	return true


func evaluate_charter_retroactive() -> void:
	if CharterDomain.evaluate_retroactive_progress(self):
		charter_updated.emit()


func get_active_charter_objective() -> Dictionary:
	return CharterDomain.get_active_objective_summary(self)


func claim_charter_tier(tier_id: String) -> Dictionary:
	var res := CharterDomain.claim_tier_reward(self, tier_id)
	if bool(res.get("ok", false)):
		save_profile(true)
		charter_updated.emit()
	return res
