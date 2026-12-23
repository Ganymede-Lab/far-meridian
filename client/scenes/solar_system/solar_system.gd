extends Node2D
## Playable 2D Verlet Solar System Sandbox — Milestone 2:
## - 4 Ship Classes (Explorer Shuttle, Asteroid Miner, Bulk Hauler, Citadel Carrier)
## - Velocity Verlet ship, orbiting Citadel Carrier, and live Warp Beacons
## - Orbiting Asteroid Belt mining (F / Left-Click laser + magnetic ore tractor)
## - Carrier Mobile Base: park in Verlet orbit, open Hangar [H], undock Explorer/Miner/Hauler,
##   and fly back to Carrier docking ring [E] to refuel, unload into vault, or retake the helm!

const SolarStarfieldScript := preload("res://scenes/solar_system/solar_starfield.gd")
const EdgeRadarScript := preload("res://scenes/solar_system/edge_radar.gd")
const StationRenderer := preload("res://scenes/solar_system/station_renderer.gd")
const LogisticsRenderer := preload("res://scenes/solar_system/logistics_renderer.gd")
const PlanetVisualLayerScript := preload("res://scenes/solar_system/planet_visual_layer.gd")
const PlanetAppearanceScript := preload("res://core/visuals/planet_appearance.gd")
const SpaceCombatScript := preload("res://core/combat/space_combat.gd")
const ContinentMapScript := preload("res://core/universe/continent_map.gd")
const CitadelRendererScript := preload("res://core/art/citadel_renderer.gd")
@warning_ignore("shadowed_global_identifier")
const OrbitalAutopilot := preload("res://scenes/solar_system/orbital_autopilot.gd")
@warning_ignore("shadowed_global_identifier")
const SolarModals := preload("res://scenes/solar_system/solar_modals.gd")
@warning_ignore("shadowed_global_identifier")
const SolarWorldRenderer := preload("res://scenes/solar_system/solar_world_renderer.gd")
@warning_ignore("shadowed_global_identifier")
const WorldFxHelper := preload("res://core/ui/world_fx_helper.gd")
@warning_ignore("shadowed_global_identifier")
const OrbitalDescent := preload("res://scenes/solar_system/orbital_descent.gd")

signal open_galaxy_map()
signal land_on_body(body_index: int)
signal enter_station_interior(station_id: String, module_id: String)

var landing_max_rel_speed: float = 140.0
var dock_max_rel_speed: float = 165.0
var min_zoom: float = 0.055
var max_zoom: float = 2.40

var system_data: Dictionary = {}
var bodies: Array[Dictionary] = []
var asteroids: Array[Dictionary] = []
var lagrange_points: Array[Dictionary] = []
var lagrange_view_mode: int = 2 # 2 = All system points, 1 = Target/Nearby only, 0 = Off ([L] cycles)
var body_sub_labels: Array[String] = []
var planet_visual_layer: Node2D = null
var ship_textures: Dictionary = {} # ship_class -> ImageTexture

var ship_particle: VerletParticle
var ship_angle: float = 0.0
var is_thrusting: bool = false
var is_reversing: bool = false
var strafe_input: float = 0.0
var sas_retro_active: bool = false

# Parked Orbital Carrier (simulated with real VerletParticle while you fly a small ship!)
var carrier_particle: VerletParticle = null
var carrier_angle: float = 0.0
var carrier_orbit_body_index: int = -1
var carrier_orbit_radius: float = 0.0
var carrier_orbit_dir: float = 1.0
var carrier_lagrange_id: String = ""
var carrier_berthed_station_id: String = ""
var carrier_berthed_module_id: String = ""
var carrier_ghost_points: PackedVector2Array = PackedVector2Array()
var carrier_ghost_collision: bool = false
var near_carrier_dock: bool = false
var carrier_rel_speed: float = 999.0
var other_carriers: Array[Dictionary] = [] # Other pilots' parked carriers from live server
var remote_blink_flashes: Array[Dictionary] = [] # Co-op pilots' live blink-warp flashes

# Milestone 4.2 Live Galaxy Events (Solar Flares, Planetary Shadow Cones, Salvage Wrecks, Crystal Blooms)
var salvage_wrecks: Array[Dictionary] = []
var nearest_wreck_index: int = -1
var claiming_wreck_in_flight: bool = false
var sector_bloom_active: bool = false
var solar_flare_state: Dictionary = {"phase": "calm", "phase_remaining_sec": 0, "next_flare_in_sec": 120, "active_progress": 0.0, "warning_progress": 0.0}
var last_flare_phase: String = "calm"
var in_planetary_shadow: bool = false
var shadow_body_name: String = ""
var flare_exposure_intensity: float = 0.0
var flare_vignette_rect: ColorRect = null
var flare_vignette_mat: ShaderMaterial = null

# Continuous Verlet Orbit Lock & Lagrange Station-Keeping (Circularize + Micro-RCS)
var orbit_lock_body_index: int = -1
var orbit_lock_radius: float = 0.0
var orbit_lock_dir: float = 1.0 # +1 CCW, -1 CW
var orbit_lock_settled: bool = false
var orbit_lock_rcs_active: bool = false
var lagrange_lock_id: String = ""
var lagrange_lock_settled: bool = false

# Asteroid mining state
var mining_target_index: int = -1
var is_mining_asteroid: bool = false

# Time simulation (constant 1x live universal clock across solo & multiplayer)
var _sim_time: float = 0.0

# Blink Warp state
var charging_blink: bool = false
var blink_charge: float = 0.0
var blink_target_world: Vector2 = Vector2.ZERO
var blink_blocked_reason: String = ""
var blink_flash_timer: float = 0.0
var blink_from_pos: Vector2 = Vector2.ZERO
var blink_to_pos: Vector2 = Vector2.ZERO
var warp_trail: PackedVector2Array = PackedVector2Array()

# Predictive Verlet Ghost Arc
var ghost_points: PackedVector2Array = PackedVector2Array()
var ghost_collision: bool = false
var ghost_collision_pos: Vector2 = Vector2.ZERO
var blink_ghost_points: PackedVector2Array = PackedVector2Array()
var blink_ghost_collision: bool = false
var _ghost_arc_timer: float = 0.0

# Orbiting Warp Beacons (VerletParticle)
var beacon_entities: Array[Dictionary] = []
var starfield_node: Node2D = null
var edge_radar: Control = null

# Proximity / environment state
var nearest_landable_index: int = -1
var nearest_landable_rel_speed: float = 999.0
var nearest_planet_index: int = -1
var in_mass_lock: bool = false
var mass_lock_body_name: String = ""
var is_scooping: bool = false
var scoop_body_name: String = ""
var scoop_body_index: int = -1
var scoop_rate_active: float = 0.0
var scoop_status_msg: String = ""
var in_scoop_zone_body: int = -1
var mining_blocked_tier: int = 0
var toast_text: String = ""
var toast_timer: float = 0.0

# Carrier Hangar UI & Animated Flight-Deck Docking Node state
var hangar_open: bool = false
var docked_in_carrier: bool = false
var dock_anim_phase: String = "" # "", "entering", "docked", "exiting"
var dock_anim_t: float = 0.0
var dock_anim_local_start: Vector2 = Vector2.ZERO
var dock_anim_angle_start: float = 0.0
var dock_anim_pending_ore: int = 0
var dock_enter_dur: float = 0.80
var dock_exit_dur: float = 0.62

# Local Map Free-Pan Drag Camera
var camera_free_pan: bool = false
var lmb_down: bool = false
var lmb_dragging: bool = false
var mmb_dragging: bool = false
var drag_start_screen: Vector2 = Vector2.ZERO
var drag_last_screen: Vector2 = Vector2.ZERO

# Nav-Target & Verlet Auto-Path (Nav-Computer)
var nav_target_type: String = "" # "", "body", "carrier", "beacon", "point"
var nav_target_index: int = -1
var nav_target_id: String = ""
var nav_waypoint_pos: Vector2 = Vector2.ZERO
var nav_target_label: String = ""
var autopilot_active: bool = false
var autopilot_goal_pos: Vector2 = Vector2.ZERO
var autopilot_eta: float = 0.0

@onready var camera: Camera2D = $Camera2D
@onready var top_left_panel: PanelContainer = $HUD/TopLeftPanel
@onready var top_right_panel: PanelContainer = $HUD/TopRightPanel
@onready var bottom_banner: PanelContainer = $HUD/BottomBanner
@onready var action_dock_panel: PanelContainer = $HUD/ActionDockPanel
@onready var hud_top_left: Label = $HUD/TopLeftPanel/Margin/VBox/InfoLabel
@onready var hud_gauges_grid: GridContainer = $HUD/TopLeftPanel/Margin/VBox/GaugesGrid
@onready var hud_sub_label: Label = $HUD/TopLeftPanel/Margin/VBox/SubLabel
@onready var hud_top_right: Label = $HUD/TopRightPanel/Margin/StatusLabel
@onready var hud_bottom: Label = $HUD/BottomBanner/Margin/PromptLabel

@onready var btn_dock_primary: Button = $HUD/ActionDockPanel/DockRow/BtnPrimary
@onready var btn_dock_refuel: Button = $HUD/ActionDockPanel/DockRow/BtnRefuel
@onready var btn_dock_mine: Button = $HUD/ActionDockPanel/DockRow/BtnMine
@onready var btn_dock_autopath: Button = $HUD/ActionDockPanel/DockRow/BtnAutoPath
@onready var btn_dock_cruise: Button = $HUD/ActionDockPanel/DockRow/BtnCruise
@onready var btn_dock_orbit: Button = $HUD/ActionDockPanel/DockRow/BtnOrbit
@onready var btn_dock_hangar: Button = $HUD/ActionDockPanel/DockRow/BtnHangar
@onready var btn_dock_station: Button = $HUD/ActionDockPanel/DockRow/BtnStation
@onready var btn_dock_center: Button = $HUD/ActionDockPanel/DockRow/BtnCenter
@onready var btn_dock_beacon: Button = $HUD/ActionDockPanel/DockRow/BtnBeacon
@onready var btn_dock_lagrange: Button = $HUD/ActionDockPanel/DockRow/BtnLagrange
@onready var btn_dock_galaxy: Button = $HUD/ActionDockPanel/DockRow/BtnGalaxy

var gauge_fuel: Dictionary = {}
var gauge_hull: Dictionary = {}
var gauge_heat: Dictionary = {}
var gauge_warp: Dictionary = {}
var dock_mining_held: bool = false
var _last_primary_mode: String = ""
var _last_cruise_mode: int = -1
var _last_station_style_sig: String = ""
var _last_dev_seq: int = -1
var _hud_refresh_timer: float = 0.0
var _station_ui_timer: float = 0.0
var _hangar_ui_timer: float = 0.0
var _outpost_yield_cache: Dictionary = {}
var _outpost_cache_timer: float = 1.0
var nearest_refinery_body_index: int = -1
var nearest_refinery_fuel: float = 0.0
var refinery_collecting_in_flight: bool = false
var refuel_beam_timer: float = 0.0
var refuel_beam_body_index: int = -1
var shake_strength: float = 0.0
var fx_bursts: Array[Dictionary] = []

# Milestone 6.1 Modular Lagrange Space Station state (Founding, Hybrid Docking & Snap-Socket Architect)
var nearest_station_id: String = ""
var nearest_station_rel_speed: float = 9999.0
var near_foundable_lp_id: String = ""
var docked_station_id: String = ""
var station_panel_open: bool = false
var _station_transfer_in_flight: bool = false
var _trade_sell_in_flight: bool = false
var station_dock_phase: String = "" # "", "entering", "docked", "exiting"
var station_dock_t: float = 0.0
var station_dock_node: Dictionary = {}
var station_dock_local_bay: Vector2 = Vector2.ZERO
var station_dock_local_app: Vector2 = Vector2(64.0, 0.0)
var _station_dock_refresh_t: float = 0.0
var station_dock_start_offset: Vector2 = Vector2.ZERO
var station_dock_start_angle: float = 0.0
var station_selected_module: String = "corridor"
var station_build_mode: bool = false
var station_salvage_mode: bool = false
var station_module_buttons: Dictionary = {}
var station_cam_offset: Vector2 = Vector2.ZERO
var station_lmb_down: bool = false
var station_lmb_dragged: bool = false
var station_pan_dragging: bool = false
var station_drag_start: Vector2 = Vector2.ZERO
var station_drag_last: Vector2 = Vector2.ZERO
var btn_stn_build_salvage: Button = null
var btn_stn_build_center: Button = null
var btn_stn_build_done: Button = null

# Milestone 8.1 — Monitored Space, Standing, Criminality & Station Security Console
var sector_security: Dictionary = {}
var ram_grief_cooldown: float = 0.0
var patrol_fire_cooldown: float = 0.0
var patrol_lock_active: bool = false
var patrol_lock_origin: Vector2 = Vector2.ZERO
var security_panel_open: bool = false
var security_panel: PanelContainer = null
var security_summary_label: Label = null
var security_logs_box: VBoxContainer = null
var security_bounties_box: VBoxContainer = null
var btn_sec_pay_bounty: Button = null
var btn_sec_donate: Button = null
var btn_stn_security: Button = null
var btn_stn_capship: Button = null
var btn_stn_repair: Button = null

# Milestone 8.2 — Ship Weaponry, Energy Shields, Verlet Tow-Cable & Wrecks
var space_combat: SpaceCombatScript = SpaceCombatScript.new()
var weapon_fire_held: bool = false
var btn_dock_weapon: Button = null
var btn_dock_fire: Button = null
var btn_dock_tow: Button = null

# Milestone 8.3 / 9.3 — Hostile Alien Factions, Citadel Lightbar & Standalone Boardable Sovereign Capital Ship
var sector_faction: Dictionary = {}
var citadel_lightbar_on: bool = false
var btn_dock_lightbar: Button = null
var btn_dock_board_capship: Button = null
var capship_panel_open: bool = false
var capship_panel: PanelContainer = null
var capship_summary_label: Label = null
var capship_slots_box: VBoxContainer = null
var capship_mod_buttons: Dictionary = {}
var capship_selected_mod: String = "shield_wing"
var btn_open_capship: Button = null
var btn_build_interceptor: Button = null
var btn_fab_core_kit: Button = null
var btn_fab_frame_kits: Button = null
var btn_capship_helm: Button = null
var btn_capship_board_decks: Button = null

# Milestone 9.2 — Orbital Landing-Zone Picker (Clickable Planet Disk Pins + Wild FOB Pads)
var landing_picker_open: bool = false
var landing_picker_body_index: int = -1
var landing_picker_zones: Array[Dictionary] = []

# Apollo 11 "BURN_BABY_BURN" Real-Time Verlet Orbital Descent Mode
var descent_active: bool = false
var descent_body_index: int = -1
var descent_orbit_dir: float = 1.0
var descent_orbit_r: float = 240.0
var descent_lz_markers: Array[Dictionary] = []
var descent_target_lz_id: String = "lz_01"
var descent_agc_phase: String = "" # "", "coast", "pdi_burn", "terminal"
var descent_pdi_eta: float = 0.0
var descent_pdi_angle: float = 0.0
var descent_pred: Dictionary = {}
var descent_dsky_panel: PanelContainer = null
var descent_dsky_telem: Label = null
var descent_dsky_sub: Label = null
var descent_dsky_lz_row: HFlowContainer = null
var btn_descent_pdi: Button = null
var btn_descent_circ: Button = null
var btn_descent_abort: Button = null
var modal_dimmer: ColorRect = null
var _last_modal_vp_size: Vector2 = Vector2.ZERO
var _descent_pred_timer: float = 0.0
var _descent_reentry_fx_timer: float = 0.0
var _descent_alarm_timer: float = 0.0

# Cohesive Origin-Continuous Off-World Ascent Burn (Control-Locked until Orbital Insertion!)
var ascent_active: bool = false
var ascent_body_index: int = -1
var ascent_t: float = 0.0
var ascent_dur: float = 2.65
var ascent_origin_lon: float = 0.0
var ascent_origin_label: String = ""
var ascent_orbit_dir: float = 1.0
var ascent_scale: float = 1.0
var _ascent_fx_timer: float = 0.0
var landing_picker_selected_id: String = "lz_01"
var landing_picker_cm = null # ContinentMap preview for selected planet
var landing_picker_panel: PanelContainer = null
var landing_picker_title: Label = null
var landing_picker_disk: Control = null
var landing_picker_list: VBoxContainer = null
var btn_landing_descend: Button = null

var ship_selector_open: bool = false
var ship_selector_cards: Dictionary = {} # cls_key -> Dictionary of card widget refs

# Milestone 6.4: Live Supercruise & Physicalized Automated Logistics Fleet
var supercruise_active: bool = false
var supercruise_spool_t: float = 0.0
var courier_textures: Dictionary = {}
var live_logistics_states: Array[Dictionary] = []
var logistics_last_phase: Dictionary = {} # route_id -> { "cycle": int, "outbound": bool }
var logistics_panel_open: bool = false
var logistics_dest_type: String = "station" # "station" or "carrier"
var logistics_dest_station_id: String = ""
var logistics_pay_credits: bool = true
var logistics_source_body_indices: Array[int] = []
var _logistics_ui_timer: float = 0.0
var trade_panel_open: bool = false

# Cinematic Jump Gate Exit Glide & Smooth HUD Fade-In
var warp_arrival_held: bool = false
var gate_exit_active: bool = false
var gate_exit_held: bool = false
var gate_exit_station_id: String = ""
var gate_exit_t: float = 0.0
var hud_fade_alpha: float = 1.0
var hud_fade_target: float = 1.0

@onready var hangar_panel: PanelContainer = $HUD/HangarPanel
@onready var hangar_info: Label = $HUD/HangarPanel/Margin/VBox/HangarInfo
@onready var btn_open_ship_bay: Button = $HUD/HangarPanel/Margin/VBox/Columns/FleetCol/BtnOpenShipBay
@onready var btn_take_carrier: Button = $HUD/HangarPanel/Margin/VBox/Columns/FleetCol/BtnCarrier
@onready var btn_open_logistics: Button = $HUD/HangarPanel/Margin/VBox/Columns/FleetCol/BtnOpenLogistics
@onready var ship_selector_panel: PanelContainer = $HUD/ShipSelectorPanel
@onready var ship_selector_title: Label = $HUD/ShipSelectorPanel/Margin/VBox/HeaderRow/TitleLabel
@onready var btn_close_selector: Button = $HUD/ShipSelectorPanel/Margin/VBox/HeaderRow/BtnCloseSelector
@onready var ship_cards_grid: GridContainer = $HUD/ShipSelectorPanel/Margin/VBox/Scroll/ShipCardsGrid
@onready var ship_selector_footer: Label = $HUD/ShipSelectorPanel/Margin/VBox/FooterHint
@onready var btn_pump_to_ship: Button = $HUD/HangarPanel/Margin/VBox/Columns/FleetCol/FuelRow/BtnPumpToShip
@onready var btn_pump_to_carrier: Button = $HUD/HangarPanel/Margin/VBox/Columns/FleetCol/FuelRow/BtnPumpToCarrier
@onready var btn_toggle_mode: Button = $HUD/HangarPanel/Margin/VBox/Columns/FleetCol/BtnToggleMode
@onready var btn_close_hangar: Button = $HUD/HangarPanel/Margin/VBox/Columns/FleetCol/BtnClose
@onready var btn_mining_upgrade: Button = $HUD/HangarPanel/Margin/VBox/Columns/FabCol/BtnMiningUpgrade
@onready var btn_scoop_upgrade: Button = $HUD/HangarPanel/Margin/VBox/Columns/FabCol/BtnScoopUpgrade
@onready var btn_hauler_scoop: Button = $HUD/HangarPanel/Margin/VBox/Columns/FabCol/BtnHaulerScoop
@onready var btn_cargo_upgrade: Button = $HUD/HangarPanel/Margin/VBox/Columns/FabCol/BtnCargoUpgrade
@onready var btn_warp_upgrade: Button = $HUD/HangarPanel/Margin/VBox/Columns/FabCol/BtnWarpUpgrade
@onready var btn_hull_patch: Button = $HUD/HangarPanel/Margin/VBox/Columns/FabCol/BtnHullPatch
@onready var btn_build_hauler: Button = $HUD/HangarPanel/Margin/VBox/Columns/FabCol/BtnBuildHauler

@onready var station_panel: PanelContainer = $HUD/StationPanel
@onready var station_info_label: Label = $HUD/StationPanel/Margin/VBox/StationInfo
@onready var station_ops_row: HFlowContainer = $HUD/StationPanel/Margin/VBox/OpsRow
@onready var btn_stn_deposit: Button = $HUD/StationPanel/Margin/VBox/OpsRow/BtnStnDeposit
@onready var btn_stn_withdraw: Button = $HUD/StationPanel/Margin/VBox/OpsRow/BtnStnWithdraw
@onready var btn_stn_fuel_to_ship: Button = $HUD/StationPanel/Margin/VBox/OpsRow/BtnStnFuelToShip
@onready var btn_stn_fuel_to_stn: Button = $HUD/StationPanel/Margin/VBox/OpsRow/BtnStnFuelToStn
@onready var btn_stn_hangar: Button = $HUD/StationPanel/Margin/VBox/OpsRow/BtnStnHangar
@onready var btn_stn_fab: Button = $HUD/StationPanel/Margin/VBox/OpsRow/BtnStnFab
@onready var btn_stn_trade: Button = $HUD/StationPanel/Margin/VBox/OpsRow/BtnStnTrade
@onready var btn_stn_jump_gate: Button = $HUD/StationPanel/Margin/VBox/OpsRow/BtnStnJumpGate
@onready var btn_stn_board: Button = $HUD/StationPanel/Margin/VBox/OpsRow/BtnStnBoard
@onready var btn_stn_logistics: Button = $HUD/StationPanel/Margin/VBox/OpsRow/BtnStnLogistics
@onready var btn_stn_build_mode: Button = $HUD/StationPanel/Margin/VBox/OpsRow/BtnStnBuildMode
@onready var btn_stn_center: Button = $HUD/StationPanel/Margin/VBox/OpsRow/BtnStnCenter
@onready var btn_stn_salvage: Button = $HUD/StationPanel/Margin/VBox/OpsRow/BtnStnSalvage
@onready var btn_stn_undock: Button = $HUD/StationPanel/Margin/VBox/OpsRow/BtnStnUndock
@onready var station_modules_row: VBoxContainer = $HUD/StationPanel/Margin/VBox/ModulesRow

@onready var logistics_panel: PanelContainer = $HUD/LogisticsPanel
@onready var logistics_title: Label = $HUD/LogisticsPanel/Margin/VBox/HeaderRow/TitleLabel
@onready var btn_log_pay_mode: Button = $HUD/LogisticsPanel/Margin/VBox/HeaderRow/BtnLogPayMode
@onready var btn_close_log: Button = $HUD/LogisticsPanel/Margin/VBox/HeaderRow/BtnCloseLog
@onready var logistics_summary: Label = $HUD/LogisticsPanel/Margin/VBox/LogSummary
@onready var log_source_select: OptionButton = $HUD/LogisticsPanel/Margin/VBox/AssignRow/SourceSelect
@onready var btn_hire_fuel: Button = $HUD/LogisticsPanel/Margin/VBox/AssignRow/BtnHireFuel
@onready var btn_hire_ore: Button = $HUD/LogisticsPanel/Margin/VBox/AssignRow/BtnHireOre
@onready var log_routes_list: VBoxContainer = $HUD/LogisticsPanel/Margin/VBox/RoutesScroll/RoutesList

@onready var trade_panel: PanelContainer = $HUD/TradePanel
@onready var trade_title: Label = $HUD/TradePanel/Margin/VBox/HeaderRow/TitleLabel
@onready var btn_close_trade: Button = $HUD/TradePanel/Margin/VBox/HeaderRow/BtnCloseTrade
@onready var trade_summary: Label = $HUD/TradePanel/Margin/VBox/TradeSummary
@onready var trade_market_rows: VBoxContainer = $HUD/TradePanel/Margin/VBox/Columns/MarketCol/MarketScroll/MarketRows
@onready var trade_bp_list: VBoxContainer = $HUD/TradePanel/Margin/VBox/Columns/BpCol/BpScroll/BpList

var target_zoom: float = 0.58
var precision_zoom_enabled: bool = true
var precision_zone_active: bool = false
var precision_zone_label: String = ""
var manual_zoom_override: bool = false
var in_corona_approach: bool = false
var star_altitude: float = 9999.0


func _ready() -> void:
	var _t_ready0 := Time.get_ticks_msec()
	InputBindings.ensure_registered()
	landing_max_rel_speed = GameCatalog.ft("landing_max_rel_speed", 140.0)
	dock_max_rel_speed = GameCatalog.ft("dock_max_rel_speed", 165.0)
	min_zoom = GameCatalog.ft("min_zoom", 0.055)
	max_zoom = GameCatalog.ft("max_zoom", 2.40)
	target_zoom = GameCatalog.ft("default_zoom", 0.58)
	dock_enter_dur = GameCatalog.ft("dock_enter_sec", 0.80)
	dock_exit_dur = GameCatalog.ft("dock_exit_sec", 0.62)
	starfield_node = SolarStarfieldScript.new()
	starfield_node.z_index = -20
	add_child(starfield_node)
	planet_visual_layer = PlanetVisualLayerScript.new()
	planet_visual_layer.z_index = -10
	add_child(planet_visual_layer)
	edge_radar = EdgeRadarScript.new()
	$HUD.add_child(edge_radar)
	$HUD.move_child(edge_radar, 0)
	for k in GameCatalog.SHIP_ORDER:
		ship_textures[k] = PixelSprites.make_ship_texture_for_class(k)
	for lk in GameCatalog.LOGISTICS_ORDER:
		var skey := String(GameCatalog.LOGISTICS_SHIPS[lk].get("sprite_key", "courier_fuel"))
		courier_textures[skey] = PixelSprites.make_courier_texture(skey)

	# Hybrid Retro-Terminal HUD styling + compact glanceable gauges
	TerminalUI.style_panel(top_left_panel, TerminalUI.BORDER_CYAN)
	TerminalUI.style_panel(top_right_panel, TerminalUI.BORDER_MUTED)
	TerminalUI.style_panel(bottom_banner, TerminalUI.ACCENT_AMBER, TerminalUI.BG_ELEVATED)
	TerminalUI.style_panel(action_dock_panel, TerminalUI.BORDER_CYAN)
	TerminalUI.style_panel(hangar_panel, TerminalUI.BORDER_CYAN, TerminalUI.BG_ELEVATED)
	TerminalUI.style_panel(ship_selector_panel, TerminalUI.ACCENT_CYAN, TerminalUI.BG_ELEVATED)
	TerminalUI.style_panel(station_panel, TerminalUI.BORDER_CYAN, TerminalUI.BG_ELEVATED)
	ship_selector_title.add_theme_font_size_override("font_size", 14)
	ship_selector_title.add_theme_color_override("font_color", TerminalUI.ACCENT_CYAN)
	ship_selector_footer.add_theme_font_size_override("font_size", 11)
	ship_selector_footer.add_theme_color_override("font_color", Color(0.68, 0.80, 0.94))
	TerminalUI.style_pill_button(btn_open_ship_bay, TerminalUI.ACCENT_GREEN, true)
	TerminalUI.style_pill_button(btn_close_selector, TerminalUI.BORDER_MUTED)
	station_info_label.add_theme_font_size_override("font_size", 11)

	hud_top_left.add_theme_font_size_override("font_size", 12)
	hud_sub_label.add_theme_font_size_override("font_size", 11)
	hud_sub_label.add_theme_color_override("font_color", Color(0.72, 0.84, 0.96))
	hud_top_right.add_theme_font_size_override("font_size", 12)
	hud_bottom.add_theme_font_size_override("font_size", 12)

	gauge_fuel = TerminalUI.make_gauge_widget("FUEL", TerminalUI.ACCENT_CYAN)
	gauge_hull = TerminalUI.make_gauge_widget("HULL", TerminalUI.ACCENT_GREEN)
	gauge_heat = TerminalUI.make_gauge_widget("HEAT", TerminalUI.ACCENT_AMBER)
	gauge_warp = TerminalUI.make_gauge_widget("WARP", TerminalUI.ACCENT_VIOLET)
	hud_gauges_grid.add_child(gauge_fuel["root"])
	hud_gauges_grid.add_child(gauge_hull["root"])
	hud_gauges_grid.add_child(gauge_heat["root"])
	hud_gauges_grid.add_child(gauge_warp["root"])

	# Bottom Contextual Action Dock buttons (clickable on PC + ready for Milestone 6 touch!)
	TerminalUI.style_pill_button(btn_dock_primary, TerminalUI.ACCENT_GREEN, true)
	TerminalUI.style_pill_button(btn_dock_refuel, TerminalUI.ACCENT_GREEN, true)
	TerminalUI.style_pill_button(btn_dock_mine, TerminalUI.ACCENT_AMBER, true)
	TerminalUI.style_pill_button(btn_dock_autopath, TerminalUI.ACCENT_GREEN)
	TerminalUI.style_pill_button(btn_dock_cruise, TerminalUI.ACCENT_VIOLET)
	TerminalUI.style_pill_button(btn_dock_orbit, TerminalUI.ACCENT_CYAN)
	TerminalUI.style_pill_button(btn_dock_hangar, TerminalUI.ACCENT_CYAN, true)
	TerminalUI.style_pill_button(btn_dock_station, TerminalUI.ACCENT_CYAN, true)
	TerminalUI.style_pill_button(btn_dock_center, TerminalUI.ACCENT_AMBER)
	TerminalUI.style_pill_button(btn_dock_beacon, TerminalUI.BORDER_MUTED)
	TerminalUI.style_pill_button(btn_dock_lagrange, TerminalUI.BORDER_MUTED)
	TerminalUI.style_pill_button(btn_dock_galaxy, TerminalUI.ACCENT_VIOLET)

	btn_dock_primary.pressed.connect(_try_dock_or_land)
	btn_dock_refuel.pressed.connect(_try_orbital_refuel)
	btn_dock_mine.button_down.connect(func() -> void: dock_mining_held = true)
	btn_dock_mine.button_up.connect(func() -> void: dock_mining_held = false)
	btn_dock_autopath.pressed.connect(_toggle_autopilot_action)
	btn_dock_cruise.pressed.connect(_toggle_supercruise_action)
	btn_dock_orbit.pressed.connect(_toggle_orbit_or_lagrange_action)
	btn_dock_hangar.pressed.connect(_try_open_hangar)
	btn_dock_station.pressed.connect(_on_dock_station_pill_pressed)
	btn_dock_center.pressed.connect(_recenter_camera_action)
	btn_dock_beacon.pressed.connect(_deploy_warp_beacon)
	btn_dock_lagrange.pressed.connect(_cycle_lagrange_overlay)
	btn_dock_galaxy.pressed.connect(_open_galaxy_action)

	var dock_row: Container = $HUD/ActionDockPanel/DockRow
	btn_dock_weapon = Button.new()
	btn_dock_weapon.focus_mode = Control.FOCUS_NONE
	btn_dock_weapon.text = "⚡ LASER [TAB]"
	btn_dock_weapon.tooltip_text = "Cycle Ship Weapon: Pulse Laser / Kinetic Railgun / Seeker Torpedo [TAB]"
	TerminalUI.style_pill_button(btn_dock_weapon, TerminalUI.ACCENT_CYAN)
	btn_dock_weapon.pressed.connect(_cycle_ship_weapon_action)
	dock_row.add_child(btn_dock_weapon)
	dock_row.move_child(btn_dock_weapon, btn_dock_autopath.get_index())

	btn_dock_fire = Button.new()
	btn_dock_fire.focus_mode = Control.FOCUS_NONE
	btn_dock_fire.text = "🔥 FIRE [X]"
	btn_dock_fire.tooltip_text = "Fire active orbital ship weapon [Hold X or Click]"
	TerminalUI.style_pill_button(btn_dock_fire, TerminalUI.ACCENT_RED, true)
	btn_dock_fire.button_down.connect(func() -> void: weapon_fire_held = true)
	btn_dock_fire.button_up.connect(func() -> void: weapon_fire_held = false)
	dock_row.add_child(btn_dock_fire)
	dock_row.move_child(btn_dock_fire, btn_dock_autopath.get_index())

	btn_dock_tow = Button.new()
	btn_dock_tow.focus_mode = Control.FOCUS_NONE
	btn_dock_tow.text = "⛓ TOW [T]"
	btn_dock_tow.tooltip_text = "Toggle Verlet Spring Tow-Cable on nearby Salvage Cargo Pod or Asteroid [T]"
	TerminalUI.style_pill_button(btn_dock_tow, TerminalUI.ACCENT_GREEN)
	btn_dock_tow.pressed.connect(_toggle_tow_cable_action)
	dock_row.add_child(btn_dock_tow)
	dock_row.move_child(btn_dock_tow, btn_dock_autopath.get_index())

	btn_dock_lightbar = Button.new()
	btn_dock_lightbar.focus_mode = Control.FOCUS_NONE
	btn_dock_lightbar.text = "🔦 LIGHTBAR [K]"
	btn_dock_lightbar.tooltip_text = "Toggle Citadel Carrier Forward Floodlight Cone [K] (built for dark void / miasma navigation!)"
	TerminalUI.style_pill_button(btn_dock_lightbar, TerminalUI.ACCENT_CYAN)
	btn_dock_lightbar.pressed.connect(_toggle_citadel_lightbar)
	dock_row.add_child(btn_dock_lightbar)
	dock_row.move_child(btn_dock_lightbar, btn_dock_hangar.get_index())

	btn_dock_board_capship = Button.new()
	btn_dock_board_capship.focus_mode = Control.FOCUS_NONE
	btn_dock_board_capship.text = "🚶 BOARD DECKS [I]"
	btn_dock_board_capship.tooltip_text = "Step inside the 6-room walkable multiplayer decks of your Sovereign Capital Ship! [I]"
	TerminalUI.style_pill_button(btn_dock_board_capship, TerminalUI.ACCENT_VIOLET, true)
	btn_dock_board_capship.pressed.connect(_board_capital_ship_decks)
	dock_row.add_child(btn_dock_board_capship)
	dock_row.move_child(btn_dock_board_capship, btn_dock_hangar.get_index())

	btn_open_ship_bay.pressed.connect(func() -> void: _set_ship_selector_open(true))
	btn_close_selector.pressed.connect(func() -> void: _set_ship_selector_open(false))
	btn_take_carrier.pressed.connect(_take_carrier_helm)
	TerminalUI.style_pill_button(btn_open_logistics, TerminalUI.ACCENT_AMBER)
	btn_open_logistics.pressed.connect(func() -> void: _open_logistics_panel("carrier", ""))
	btn_open_capship = Button.new()
	btn_open_capship.focus_mode = Control.FOCUS_NONE
	btn_open_capship.text = "❖ SOVEREIGN CAPSHIP"
	btn_open_capship.tooltip_text = "Commission & configure your standalone boardable Sovereign Capital Ship (6 hardpoints + 6 walkable co-op decks!)"
	TerminalUI.style_pill_button(btn_open_capship, TerminalUI.ACCENT_VIOLET, true)
	btn_open_capship.pressed.connect(_on_open_capship_pressed)
	btn_open_logistics.get_parent().add_child(btn_open_capship)
	btn_open_logistics.get_parent().move_child(btn_open_capship, btn_open_logistics.get_index() + 1)
	# Capship Architect panel is built lazily on first open to keep SolarSystem disembark instant!

	# Milestone 10.1: Orbital Station Kit Fabrication buttons (visible when docked at an Orbital Fabricator Bay!)
	var fab_parent := btn_build_hauler.get_parent()
	if fab_parent != null:
		btn_fab_core_kit = Button.new()
		btn_fab_core_kit.focus_mode = Control.FOCUS_NONE
		btn_fab_core_kit.visible = false
		TerminalUI.style_pill_button(btn_fab_core_kit, TerminalUI.ACCENT_CYAN, true)
		btn_fab_core_kit.pressed.connect(_try_craft_orbital_kit.bind("craft_station_core_kit"))
		fab_parent.add_child(btn_fab_core_kit)

		btn_fab_frame_kits = Button.new()
		btn_fab_frame_kits.focus_mode = Control.FOCUS_NONE
		btn_fab_frame_kits.visible = false
		TerminalUI.style_pill_button(btn_fab_frame_kits, TerminalUI.ACCENT_GREEN, true)
		btn_fab_frame_kits.pressed.connect(_try_craft_orbital_kit.bind("craft_station_module_kits"))
		fab_parent.add_child(btn_fab_frame_kits)
		# Wrap FabCol in a vertical ScrollContainer so Hangar/Fabricator modals never overflow vertically!
		var fab_cols_parent := fab_parent.get_parent()
		if fab_cols_parent != null:
			var fab_scroll := ScrollContainer.new()
			fab_scroll.name = "FabScroll"
			fab_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			fab_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
			fab_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
			var fab_idx := fab_parent.get_index()
			fab_cols_parent.remove_child(fab_parent)
			fab_cols_parent.add_child(fab_scroll)
			fab_cols_parent.move_child(fab_scroll, fab_idx)
			fab_parent.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			fab_scroll.add_child(fab_parent)
	btn_pump_to_ship.pressed.connect(_on_pump_carrier_to_ship)
	btn_pump_to_carrier.pressed.connect(_on_pump_ship_to_carrier)
	btn_toggle_mode.pressed.connect(_on_toggle_progression_mode)
	btn_close_hangar.pressed.connect(func() -> void: _set_hangar_open(false))
	btn_mining_upgrade.pressed.connect(func() -> void: _craft_next_mining_head())
	btn_scoop_upgrade.pressed.connect(func() -> void: _craft_next_ramscoop())
	btn_hauler_scoop.pressed.connect(func() -> void: _try_craft("ramscoop_hauler"))
	btn_cargo_upgrade.pressed.connect(func() -> void: _try_craft("cargo_rack"))
	btn_warp_upgrade.pressed.connect(func() -> void: _try_craft("warp_capacitor"))
	btn_hull_patch.pressed.connect(func() -> void: _try_craft("hull_patch"))
	btn_build_hauler.pressed.connect(func() -> void: _try_craft("unlock_hauler"))
	var ship_fab_parent := btn_build_hauler.get_parent()
	if ship_fab_parent != null:
		btn_build_interceptor = Button.new()
		btn_build_interceptor.name = "BtnBuildInterceptor"
		btn_build_interceptor.focus_mode = Control.FOCUS_NONE
		TerminalUI.style_pill_button(btn_build_interceptor, TerminalUI.ACCENT_RED)
		btn_build_interceptor.pressed.connect(func() -> void: _try_craft("unlock_interceptor"))
		ship_fab_parent.add_child(btn_build_interceptor)
		ship_fab_parent.move_child(btn_build_interceptor, btn_build_hauler.get_index() + 1)
	hangar_panel.visible = false
	ship_selector_panel.visible = false
	station_panel.visible = false
	logistics_panel.visible = false
	trade_panel.visible = false
	_build_flare_vignette()
	_build_modal_dimmer()

	TerminalUI.style_panel(trade_panel, TerminalUI.ACCENT_AMBER, TerminalUI.BG_ELEVATED)
	trade_title.add_theme_font_size_override("font_size", 14)
	trade_title.add_theme_color_override("font_color", TerminalUI.ACCENT_AMBER)
	trade_summary.add_theme_font_size_override("font_size", 11)
	trade_summary.add_theme_color_override("font_color", Color(0.84, 0.92, 1.0))
	TerminalUI.style_pill_button(btn_close_trade, TerminalUI.BORDER_MUTED)
	btn_close_trade.pressed.connect(func() -> void: _set_trade_panel_open(false))

	TerminalUI.style_panel(logistics_panel, TerminalUI.ACCENT_AMBER, TerminalUI.BG_ELEVATED)
	logistics_title.add_theme_font_size_override("font_size", 14)
	logistics_title.add_theme_color_override("font_color", TerminalUI.ACCENT_AMBER)
	logistics_summary.add_theme_font_size_override("font_size", 11)
	logistics_summary.add_theme_color_override("font_color", Color(0.75, 0.86, 0.96))
	TerminalUI.style_pill_button(btn_log_pay_mode, TerminalUI.ACCENT_CYAN)
	TerminalUI.style_pill_button(btn_close_log, TerminalUI.BORDER_MUTED)
	TerminalUI.style_pill_button(btn_hire_fuel, TerminalUI.ACCENT_GREEN, true)
	TerminalUI.style_pill_button(btn_hire_ore, TerminalUI.ACCENT_AMBER, true)
	btn_log_pay_mode.pressed.connect(_on_toggle_logistics_pay_mode)
	btn_close_log.pressed.connect(func() -> void: _set_logistics_panel_open(false))
	btn_hire_fuel.pressed.connect(func() -> void: _hire_logistics_ship("fuel_tanker"))
	btn_hire_ore.pressed.connect(func() -> void: _hire_logistics_ship("ore_courier"))

	TerminalUI.style_pill_button(btn_stn_deposit, TerminalUI.ACCENT_AMBER)
	TerminalUI.style_pill_button(btn_stn_withdraw, TerminalUI.ACCENT_CYAN)
	TerminalUI.style_pill_button(btn_stn_fuel_to_ship, TerminalUI.ACCENT_GREEN)
	TerminalUI.style_pill_button(btn_stn_fuel_to_stn, TerminalUI.BORDER_MUTED)
	TerminalUI.style_pill_button(btn_stn_hangar, TerminalUI.ACCENT_CYAN, true)
	TerminalUI.style_pill_button(btn_stn_fab, TerminalUI.ACCENT_VIOLET, true)
	TerminalUI.style_pill_button(btn_stn_trade, TerminalUI.ACCENT_AMBER, true)
	TerminalUI.style_pill_button(btn_stn_jump_gate, TerminalUI.ACCENT_VIOLET, true)
	TerminalUI.style_pill_button(btn_stn_board, TerminalUI.ACCENT_CYAN, true)
	TerminalUI.style_pill_button(btn_stn_logistics, TerminalUI.ACCENT_AMBER)
	TerminalUI.style_pill_button(btn_stn_build_mode, TerminalUI.ACCENT_CYAN, true)
	TerminalUI.style_pill_button(btn_stn_center, TerminalUI.BORDER_MUTED)
	TerminalUI.style_pill_button(btn_stn_salvage, TerminalUI.ACCENT_RED)
	TerminalUI.style_pill_button(btn_stn_undock, TerminalUI.ACCENT_GREEN, true)
	btn_stn_deposit.pressed.connect(_on_station_deposit_ore)
	btn_stn_withdraw.pressed.connect(_on_station_withdraw_ore)
	btn_stn_fuel_to_ship.pressed.connect(_on_station_fuel_to_ship)
	btn_stn_fuel_to_stn.pressed.connect(_on_station_fuel_to_stn)
	btn_stn_hangar.pressed.connect(_on_station_open_hangar)
	btn_stn_fab.pressed.connect(_on_station_open_fab)
	btn_stn_trade.pressed.connect(func() -> void: _set_trade_panel_open(true))
	btn_stn_jump_gate.pressed.connect(_open_galaxy_action)
	btn_stn_board.pressed.connect(_on_station_board_interior)
	btn_stn_logistics.pressed.connect(func() -> void: _open_logistics_panel("station", docked_station_id))
	btn_stn_build_mode.pressed.connect(func() -> void: _set_station_build_mode(not station_build_mode))
	btn_stn_center.pressed.connect(_recenter_station_camera)
	btn_stn_salvage.pressed.connect(_on_station_toggle_salvage)
	btn_stn_undock.pressed.connect(_undock_from_station)
	btn_stn_security = Button.new()
	btn_stn_security.focus_mode = Control.FOCUS_NONE
	btn_stn_security.text = "⛨ SECURITY"
	btn_stn_security.tooltip_text = "Open Station Security Console — Sector Rating, Incident Log, Bounties & Standing"
	TerminalUI.style_pill_button(btn_stn_security, TerminalUI.ACCENT_CYAN)
	btn_stn_security.pressed.connect(func() -> void: _set_security_panel_open(true))
	station_ops_row.add_child(btn_stn_security)
	station_ops_row.move_child(btn_stn_security, btn_stn_undock.get_index())
	btn_stn_capship = Button.new()
	btn_stn_capship.focus_mode = Control.FOCUS_NONE
	btn_stn_capship.text = "❖ CAPSHIP DRYDOCK"
	btn_stn_capship.tooltip_text = "Build, moor, board, and outfit your Sovereign Capital Ship at a 3+ segment Capital Drydock Slipway!"
	TerminalUI.style_pill_button(btn_stn_capship, TerminalUI.ACCENT_VIOLET, true)
	btn_stn_capship.pressed.connect(_on_station_capship_drydock_pressed)
	btn_stn_capship.visible = false
	station_ops_row.add_child(btn_stn_capship)
	station_ops_row.move_child(btn_stn_capship, btn_stn_undock.get_index())
	btn_stn_repair = Button.new()
	btn_stn_repair.focus_mode = Control.FOCUS_NONE
	btn_stn_repair.text = "🔧 REPAIR SHIELDS"
	btn_stn_repair.tooltip_text = "Restore damaged Space Station shields using Iron + Titanium (open to all non-criminal pilots)"
	TerminalUI.style_pill_button(btn_stn_repair, TerminalUI.ACCENT_GREEN, true)
	btn_stn_repair.pressed.connect(_on_station_repair_pressed)
	btn_stn_repair.visible = false
	station_ops_row.add_child(btn_stn_repair)
	station_ops_row.move_child(btn_stn_repair, btn_stn_undock.get_index())
	# Station Architect buttons, Security Console, Landing Picker & Descent DSKY are built lazily on first use!
	var _t_ready1 := Time.get_ticks_msec()

	UniverseState.system_delta_updated.connect(_on_system_delta_updated)
	UniverseState.sector_events_updated.connect(_on_sector_events_updated)
	UniverseState.status_message.connect(_show_toast)
	NetworkClient.connection_changed.connect(_on_connection_changed)
	NetworkClient.room_event_received.connect(_on_room_event_received)
	NetworkClient.room_snapshot_mined.connect(_on_room_snapshot_mined)

	load_current_system()
	var _sr_ms := Time.get_ticks_msec() - _t_ready0
	if _sr_ms >= 35:
		print("[PERF] solar_ready=%dms (hud=%d sys=%d)" % [_sr_ms, _t_ready1 - _t_ready0, Time.get_ticks_msec() - _t_ready1])


func _exit_tree() -> void:
	SynthAudio.stop_loops()
	sync_orbital_state_to_universe()
	if UniverseState.active_ship_class == "carrier" and ship_particle != null:
		NetworkClient.sync_carrier_orbit(UniverseState.current_gx, UniverseState.current_gy, ship_particle.position, ship_particle.velocity, ship_angle, true)
	elif carrier_particle != null:
		NetworkClient.sync_carrier_orbit(UniverseState.current_gx, UniverseState.current_gy, carrier_particle.position, carrier_particle.velocity, carrier_angle, true)
	if NetworkClient.room_event_received.is_connected(_on_room_event_received):
		NetworkClient.room_event_received.disconnect(_on_room_event_received)
	if NetworkClient.room_snapshot_mined.is_connected(_on_room_snapshot_mined):
		NetworkClient.room_snapshot_mined.disconnect(_on_room_snapshot_mined)
	if NetworkClient.connection_changed.is_connected(_on_connection_changed):
		NetworkClient.connection_changed.disconnect(_on_connection_changed)
	if UniverseState.system_delta_updated.is_connected(_on_system_delta_updated):
		UniverseState.system_delta_updated.disconnect(_on_system_delta_updated)
	if UniverseState.sector_events_updated.is_connected(_on_sector_events_updated):
		UniverseState.sector_events_updated.disconnect(_on_sector_events_updated)
	if UniverseState.status_message.is_connected(_show_toast):
		UniverseState.status_message.disconnect(_show_toast)


func _build_starfield() -> void:
	if starfield_node == null:
		return
	var star_tint: Color = bodies[0].get("secondary_color", Color(0.45, 0.72, 1.0)) if not bodies.is_empty() else Color(0.45, 0.72, 1.0)
	var sf_seed := UniverseGenerator.hash_coords(UniverseState.universe_seed, UniverseState.current_gx, UniverseState.current_gy, 777)
	starfield_node.rebuild(sf_seed, star_tint)


func load_current_system() -> void:
	var is_session_start := UniverseState.pending_session_spawn
	var is_hyper_warp := UniverseState.pending_hyper_warp
	UniverseState.pending_session_spawn = false
	UniverseState.pending_hyper_warp = false

	var board_info := {}
	if is_session_start:
		board_info = UniverseState.board_citadel_for_session_start()

	system_data = UniverseState.current_system_data
	sector_security = UniverseState.compute_system_security(UniverseState.current_gx, UniverseState.current_gy)
	sector_faction = UniverseState.get_sector_faction(UniverseState.current_gx, UniverseState.current_gy)
	_set_capship_panel_open(false)
	_set_landing_picker_open(false)
	ram_grief_cooldown = 0.0
	patrol_fire_cooldown = 0.0
	patrol_lock_active = false
	_set_security_panel_open(false)
	if system_data.is_empty():
		system_data = UniverseState.load_system(UniverseState.current_gx, UniverseState.current_gy)
	bodies = system_data["bodies"]
	asteroids = system_data.get("asteroids", [])
	lagrange_points = system_data.get("lagrange_points", [])
	space_combat.reset_sector()
	space_combat.sync_for_ship(UniverseState.active_ship_class, true)
	space_combat.spawn_sector_drones(UniverseState.universe_seed, UniverseState.current_gx, UniverseState.current_gy, bodies, _get_sim_time())
	if lagrange_points.is_empty():
		lagrange_points = UniverseGenerator.compute_system_lagrange_points(bodies)
	for ast in asteroids:
		if UniverseState.mined_asteroids.has(String(ast["id"])):
			ast["mined"] = true

	_build_body_textures()
	_build_starfield()

	_sim_time = _get_sim_time()
	warp_trail.clear()
	_set_hangar_open(false)
	docked_in_carrier = false
	dock_anim_phase = ""
	dock_anim_t = 0.0
	docked_station_id = ""
	station_panel_open = false
	station_panel.visible = false
	if descent_active:
		_exit_orbital_descent("")
	ascent_active = false
	ascent_body_index = -1
	ascent_t = 0.0
	ascent_scale = 1.0
	station_build_mode = false
	station_salvage_mode = false
	station_cam_offset = Vector2.ZERO
	station_lmb_down = false
	station_lmb_dragged = false
	station_pan_dragging = false
	station_dock_phase = ""
	station_dock_t = 0.0
	camera_free_pan = false
	_clear_nav_target()
	_clear_orbit_lock()

	var spec := UniverseState.get_ship_spec()
	var ship_mass: float = float(spec["mass"])

	# Compute default safe solar orbit coordinates (pick the 2nd planet orbiting the star, never a moon!)
	var spawn_r := 760.0
	var star_planets: Array[Dictionary] = []
	for b in bodies:
		if not bool(b["is_star"]) and int(b["parent_index"]) == 0:
			star_planets.append(b)
	if star_planets.size() >= 2:
		spawn_r = float(star_planets[1]["orbit_radius"]) * 0.92
	elif star_planets.size() == 1:
		spawn_r = float(star_planets[0]["orbit_radius"]) * 1.15
	spawn_r = maxf(spawn_r, float(bodies[0]["radius"]) * 7.2)
	var star_mass: float = float(bodies[0]["mass"])
	var v_circ := sqrt((UniverseGenerator.G_CONST * star_mass) / spawn_r)

	# First-time bootstrap: initialize Citadel Carrier in stable solar orbit!
	if not UniverseState.carrier_initialized:
		UniverseState.carrier_initialized = true
		UniverseState.carrier_gx = UniverseState.current_gx
		UniverseState.carrier_gy = UniverseState.current_gy
		if UniverseState.active_ship_class == "carrier":
			UniverseState.carrier_deployed = false
			UniverseState.carrier_pos = Vector2(spawn_r + 45.0, 0.0)
			UniverseState.carrier_vel = Vector2(0.0, v_circ)
			UniverseState.carrier_angle = PI * 0.5
		else:
			UniverseState.carrier_deployed = true
			UniverseState.carrier_pos = Vector2(spawn_r, -55.0)
			UniverseState.carrier_vel = Vector2(0.0, v_circ)
			UniverseState.carrier_angle = PI * 0.5
			NetworkClient.sync_carrier_orbit(
				UniverseState.carrier_gx,
				UniverseState.carrier_gy,
				UniverseState.carrier_pos,
				UniverseState.carrier_vel,
				UniverseState.carrier_angle
			)

	# Spawn active player ship in priority order:
	# 1) Session start -> ALWAYS aboard the Citadel Carrier at its exact last saved orbital/Lagrange location!
	# 2) Liftoff from Planet Surface -> circular orbit above that planet
	# 3) Hyper-Warp jump from Galaxy Map -> Warp Relay drop-in or safe arrival solar orbit
	# 4) Return from Galaxy Map (no jump) -> exact saved ship position/velocity/orbit-lock
	# 5) Fallback -> safe solar orbit
	var relay_body := UniverseState.find_warp_relay_body(UniverseState.current_gx, UniverseState.current_gy)
	if UniverseState.return_docked_station_id != "":
		var ret_sid := UniverseState.return_docked_station_id
		var ret_mid := UniverseState.return_docked_module_id
		var do_flyout := UniverseState.return_hangar_flyout
		UniverseState.return_docked_station_id = ""
		UniverseState.return_docked_module_id = ""
		UniverseState.return_hangar_flyout = false
		var ret_st := UniverseState.get_station_by_id(UniverseState.current_gx, UniverseState.current_gy, ret_sid)
		var ret_spv: Dictionary = _get_station_world_pos_vel(ret_st) if not ret_st.is_empty() else {"valid": false}
		if bool(ret_spv.get("valid", false)):
			var is_car_ret := (UniverseState.active_ship_class == "carrier")
			var is_cs_ret := (UniverseState.active_ship_class == "capship")
			var rnode := StationRenderer.find_best_dock_node(ret_st, ret_spv["pos"], is_car_ret, UniverseState.get_universal_time(), Vector2.INF, ret_mid, is_cs_ret)
			var rpos: Vector2 = rnode.get("bay_pos", ret_spv["pos"])
			var rvel: Vector2 = ret_spv["vel"]
			var out_ang: float = float(rnode.get("angle", 0.0))
			var is_ext_ret := bool(rnode.get("is_capital_berth", false)) or bool(rnode.get("is_capship_drydock", false))
			if do_flyout:
				# Seamless physicalized Hangar Fly-Out: emerge straight out of the exterior pier mouth with live Verlet exit velocity!
				var out_dir := Vector2.RIGHT.rotated(out_ang)
				var launch_spd := 52.0 if is_ext_ret else 96.0
				var exit_pos := rpos + out_dir * (18.0 if is_ext_ret else 30.0)
				var exit_vel := rvel + out_dir * launch_spd
				ship_particle = VerletParticle.new(exit_pos.x, exit_pos.y, exit_vel.x, exit_vel.y, ship_mass)
				ship_angle = out_ang
				docked_station_id = ""
				station_dock_node = {}
				station_dock_phase = ""
				station_dock_t = 0.0
				station_panel_open = false
				station_panel.visible = false
				camera.position = exit_pos
				camera.zoom = Vector2(0.85, 0.85)
				_spawn_fx_burst(exit_pos - out_dir * 16.0, TerminalUI.ACCENT_CYAN, 18, 95.0, "▲ BAY LAUNCH!")
				SynthAudio.play("dock_lock", -4.0, 1.24)
				var sn_fo := String(GameCatalog.SHIPS.get(UniverseState.active_ship_class, {}).get("name", "SHIP")).to_upper()
				_show_toast("▲ %s CLEARED %s HANGAR BAY — FLYING FREE!" % [sn_fo, String(ret_st.get("name", "STATION")).to_upper()])
			else:
				var rang: float = out_ang
				if not is_ext_ret:
					rang += PI
				ship_particle = VerletParticle.new(rpos.x, rpos.y, rvel.x, rvel.y, ship_mass)
				ship_angle = rang
				docked_station_id = ret_sid
				station_dock_node = rnode
				station_dock_phase = "docked"
				station_dock_t = 1.0
				station_panel_open = true
				station_panel.visible = true
				camera.position = rpos
				_refresh_station_ui()
				_show_toast("RETURNED TO HELM — DOCKED AT %s" % String(ret_st.get("name", "STATION")).to_upper())
		else:
			ship_particle = VerletParticle.new(spawn_r + 45.0, 0.0, 0.0, v_circ, ship_mass)
			ship_angle = PI * 0.5
	elif is_session_start and UniverseState.active_ship_class == "carrier":
		var recalled_from := String(board_info.get("recalled_from", ""))
		var stowed_ore := int(board_info.get("stowed_ore", 0))
		var recall_note := ""
		if recalled_from != "":
			recall_note = " (%s STOWED%s)" % [recalled_from.to_upper(), (", +%d ORE TO VAULT" % stowed_ore) if stowed_ore > 0 else ""]
		var berthed_st := UniverseState.get_station_by_id(UniverseState.current_gx, UniverseState.current_gy, UniverseState.carrier_berthed_station_id) if UniverseState.carrier_berthed_station_id != "" else {}
		var berthed_spv: Dictionary = _get_station_world_pos_vel(berthed_st) if not berthed_st.is_empty() else {"valid": false}
		var restored_lp := _find_lagrange_by_id(UniverseState.carrier_lagrange_id)
		if bool(berthed_spv.get("valid", false)):
			var bnode := StationRenderer.find_best_dock_node(berthed_st, berthed_spv["pos"], true, UniverseState.get_universal_time(), Vector2.INF, UniverseState.carrier_berthed_module_id)
			var bpos: Vector2 = bnode.get("bay_pos", berthed_spv["pos"])
			var bvel: Vector2 = berthed_spv["vel"]
			var bang: float = float(bnode.get("angle", 0.0))
			if not bool(bnode.get("is_capital_berth", false)):
				bang += PI
			ship_particle = VerletParticle.new(bpos.x, bpos.y, bvel.x, bvel.y, ship_mass)
			ship_angle = bang
			docked_station_id = String(berthed_st["id"])
			station_dock_node = bnode
			station_dock_phase = "docked"
			station_dock_t = 1.0
			station_panel_open = true
			station_panel.visible = true
			camera.position = bpos
			_refresh_station_ui()
			sync_orbital_state_to_universe()
			NetworkClient.sync_carrier_orbit(UniverseState.current_gx, UniverseState.current_gy, bpos, bvel, ship_angle)
			_show_toast("ABOARD CITADEL CARRIER — BERTHED AT %s%s" % [String(berthed_st.get("name", "STATION")).to_upper(), recall_note])
		elif not restored_lp.is_empty():
			var lp_pos := UniverseGenerator.get_lagrange_position(restored_lp, _sim_time)
			var lp_vel := UniverseGenerator.get_lagrange_velocity(restored_lp, _sim_time)
			ship_particle = VerletParticle.new(lp_pos.x, lp_pos.y, lp_vel.x, lp_vel.y, ship_mass)
			ship_angle = lp_vel.angle()
			lagrange_lock_id = UniverseState.carrier_lagrange_id
			lagrange_lock_settled = true
			_show_toast("ABOARD CITADEL CARRIER — RESUMING %s STATION-KEEP%s" % [String(restored_lp["label"]).to_upper(), recall_note])
		elif UniverseState.carrier_orbit_body_index >= 0 and UniverseState.carrier_orbit_body_index < bodies.size() and UniverseState.carrier_orbit_radius > 1.0:
			var cb_idx := UniverseState.carrier_orbit_body_index
			var cb: Dictionary = bodies[cb_idx]
			var cb_pos := UniverseGenerator.get_body_position(bodies, cb_idx, _sim_time)
			var cb_vel := UniverseGenerator.get_body_velocity(bodies, cb_idx, _sim_time)
			var c_rad := UniverseState.carrier_orbit_radius
			var c_dir := UniverseState.carrier_orbit_dir if absf(UniverseState.carrier_orbit_dir) > 0.5 else 1.0
			var c_omega := sqrt((UniverseGenerator.G_CONST * float(cb["mass"])) / pow(c_rad, 3.0))
			var c_ang := wrapf(_sim_time * c_omega * c_dir, 0.0, TAU)
			var r_dir := Vector2(cos(c_ang), sin(c_ang))
			var t_dir := Vector2(-r_dir.y, r_dir.x) * c_dir
			var c_pos := cb_pos + r_dir * c_rad
			var c_vel := cb_vel + t_dir * sqrt((UniverseGenerator.G_CONST * float(cb["mass"])) / c_rad)
			ship_particle = VerletParticle.new(c_pos.x, c_pos.y, c_vel.x, c_vel.y, ship_mass)
			ship_angle = t_dir.angle()
			orbit_lock_body_index = cb_idx
			orbit_lock_radius = c_rad
			orbit_lock_dir = c_dir
			orbit_lock_settled = true
			_show_toast("ABOARD CITADEL CARRIER — RESUMING ORBIT AROUND %s%s" % [String(cb["name"]).to_upper(), recall_note])
		elif UniverseState.carrier_pos.length_squared() > 1.0 and UniverseState.carrier_gx == UniverseState.current_gx and UniverseState.carrier_gy == UniverseState.current_gy:
			ship_particle = VerletParticle.new(
				UniverseState.carrier_pos.x,
				UniverseState.carrier_pos.y,
				UniverseState.carrier_vel.x,
				UniverseState.carrier_vel.y,
				ship_mass
			)
			ship_angle = UniverseState.carrier_angle
			_keep_carrier_safe_from_surface(ship_particle)
			_show_toast("ABOARD CITADEL CARRIER — RESUMING LAST POSITION IN %s%s" % [String(system_data["name"]).to_upper(), recall_note])
		else:
			ship_particle = VerletParticle.new(spawn_r + 45.0, 0.0, 0.0, v_circ, ship_mass)
			ship_angle = PI * 0.5
			_show_toast("ABOARD CITADEL CARRIER IN %s — PRESS [H] TO UNDOCK SHUTTLES!" % String(system_data["name"]).to_upper())
		UniverseState.carrier_gx = UniverseState.current_gx
		UniverseState.carrier_gy = UniverseState.current_gy
		UniverseState.carrier_deployed = false
	elif UniverseState.saved_orbit_body_index > 0 and UniverseState.saved_orbit_body_index < bodies.size():
		var idx := UniverseState.saved_orbit_body_index
		UniverseState.saved_orbit_body_index = -1
		var b: Dictionary = bodies[idx]
		var b_pos := UniverseGenerator.get_body_position(bodies, idx, _sim_time)
		var b_vel := UniverseGenerator.get_body_velocity(bodies, idx, _sim_time)
		var origin_lon := wrapf(UniverseState.liftoff_longitude_rad, 0.0, TAU)
		var origin_lbl := UniverseState.liftoff_origin_label
		if DisplayServer.get_name() == "headless":
			var end_fr := OrbitalDescent.compute_ascent_frame(b, b_pos, b_vel, origin_lon, 1.0, 1.0)
			var ep: Vector2 = end_fr["pos"]
			var ev: Vector2 = end_fr["vel"]
			ship_particle = VerletParticle.new(ep.x, ep.y, ev.x, ev.y, ship_mass)
			ship_angle = float(end_fr["angle"])
			_show_toast("ORBITAL INSERTION COMPLETE — ORBITING %s" % String(b["name"]).to_upper())
		else:
			var start_fr := OrbitalDescent.compute_ascent_frame(b, b_pos, b_vel, origin_lon, 0.0, 1.0)
			var sp: Vector2 = start_fr["pos"]
			var sv: Vector2 = start_fr["vel"]
			ship_particle = VerletParticle.new(sp.x, sp.y, sv.x, sv.y, ship_mass)
			ship_angle = float(start_fr["angle"])
			ascent_active = true
			ascent_body_index = idx
			ascent_t = 0.0
			ascent_origin_lon = origin_lon
			ascent_origin_label = origin_lbl
			ascent_orbit_dir = 1.0
			ascent_scale = float(start_fr["scale"])
			_ascent_fx_timer = 0.0
			camera_free_pan = false
			manual_zoom_override = false
			camera.position = b_pos.lerp(sp, 0.45)
			if planet_visual_layer != null:
				planet_visual_layer.locked_body_index = idx
			action_dock_panel.visible = false
			SynthAudio.play("pdi_ignition", -4.5, 0.92)
			_add_shake(4.0)
			_spawn_fx_burst(sp, Color(1.0, 0.72, 0.24), 18, 95.0, "▲ LIFTOFF!")
			_show_toast("▲ OFF-WORLD ASCENT BURN FROM %s — CONTROLS LOCKED UNTIL ORBITAL INSERTION!" % (origin_lbl if origin_lbl != "" else String(b["name"]).to_upper()))
	elif not is_hyper_warp and UniverseState.saved_ship_valid and UniverseState.saved_ship_gx == UniverseState.current_gx and UniverseState.saved_ship_gy == UniverseState.current_gy:
		var saved_lp := _find_lagrange_by_id(UniverseState.saved_lagrange_lock_id)
		if not saved_lp.is_empty():
			var lp_pos := UniverseGenerator.get_lagrange_position(saved_lp, _sim_time)
			var lp_vel := UniverseGenerator.get_lagrange_velocity(saved_lp, _sim_time)
			ship_particle = VerletParticle.new(lp_pos.x, lp_pos.y, lp_vel.x, lp_vel.y, ship_mass)
			ship_angle = lp_vel.angle()
			lagrange_lock_id = UniverseState.saved_lagrange_lock_id
			lagrange_lock_settled = true
		elif UniverseState.saved_orbit_lock_body_index >= 0 and UniverseState.saved_orbit_lock_body_index < bodies.size() and UniverseState.saved_orbit_lock_radius > 1.0:
			var ob_idx := UniverseState.saved_orbit_lock_body_index
			var ob: Dictionary = bodies[ob_idx]
			var ob_pos := UniverseGenerator.get_body_position(bodies, ob_idx, _sim_time)
			var ob_vel := UniverseGenerator.get_body_velocity(bodies, ob_idx, _sim_time)
			var o_rad := UniverseState.saved_orbit_lock_radius
			var o_dir := UniverseState.saved_orbit_lock_dir if absf(UniverseState.saved_orbit_lock_dir) > 0.5 else 1.0
			var o_omega := sqrt((UniverseGenerator.G_CONST * float(ob["mass"])) / pow(o_rad, 3.0))
			var o_ang := wrapf(_sim_time * o_omega * o_dir, 0.0, TAU)
			var r_dir := Vector2(cos(o_ang), sin(o_ang))
			var t_dir := Vector2(-r_dir.y, r_dir.x) * o_dir
			var o_pos := ob_pos + r_dir * o_rad
			var o_vel := ob_vel + t_dir * sqrt((UniverseGenerator.G_CONST * float(ob["mass"])) / o_rad)
			ship_particle = VerletParticle.new(o_pos.x, o_pos.y, o_vel.x, o_vel.y, ship_mass)
			ship_angle = t_dir.angle()
			orbit_lock_body_index = ob_idx
			orbit_lock_radius = o_rad
			orbit_lock_dir = o_dir
			orbit_lock_settled = true
		else:
			ship_particle = VerletParticle.new(
				UniverseState.saved_ship_pos.x,
				UniverseState.saved_ship_pos.y,
				UniverseState.saved_ship_vel.x,
				UniverseState.saved_ship_vel.y,
				ship_mass
			)
			ship_angle = UniverseState.saved_ship_angle
			_keep_carrier_safe_from_surface(ship_particle)
	elif UniverseState.pending_gate_arrival_station_id != "":
		var gate_sid := UniverseState.pending_gate_arrival_station_id
		UniverseState.pending_gate_arrival_station_id = ""
		var gate_st := UniverseState.get_station_by_id(UniverseState.current_gx, UniverseState.current_gy, gate_sid)
		var gspv: Dictionary = _get_station_world_pos_vel(gate_st) if not gate_st.is_empty() else {"valid": false}
		if bool(gspv.get("valid", false)):
			var st_pos: Vector2 = gspv["pos"]
			var st_vel: Vector2 = gspv["vel"]
			var gnode := StationRenderer.find_jump_gate_exit_node(gate_st, st_pos, UniverseState.get_universal_time())
			var gpos: Vector2 = gnode["gate_pos"]
			var gang: float = float(gnode["angle"])
			ship_particle = VerletParticle.new(gpos.x, gpos.y, st_vel.x, st_vel.y, ship_mass)
			ship_angle = gang
			gate_exit_active = true
			gate_exit_station_id = gate_sid
			gate_exit_t = 0.0
			hud_fade_alpha = 0.0
			hud_fade_target = 0.0
			_apply_hud_fade(0.0)
			camera.position = gpos
			camera.zoom = Vector2(1.22, 1.22)
			target_zoom = 1.22
			if UniverseState.active_ship_class == "carrier":
				UniverseState.carrier_gx = UniverseState.current_gx
				UniverseState.carrier_gy = UniverseState.current_gy
				UniverseState.carrier_deployed = false
			_show_toast("◈ QUANTUM GATE EXIT — ARRIVED AT %s!" % String(gate_st.get("name", "STATION")).to_upper())
		else:
			ship_particle = VerletParticle.new(spawn_r + 45.0, 0.0, 0.0, v_circ, ship_mass)
			ship_angle = PI * 0.5
			_show_toast("◈ QUANTUM GATE JUMP COMPLETE — ARRIVED IN %s" % String(system_data["name"]).to_upper())
	elif relay_body > 0 and relay_body < bodies.size():
		# Direct Orbital Warp Relay Drop-In right into circular Verlet orbit above your colony!
		var rb: Dictionary = bodies[relay_body]
		var rb_pos := UniverseGenerator.get_body_position(bodies, relay_body, _sim_time)
		var rb_vel := UniverseGenerator.get_body_velocity(bodies, relay_body, _sim_time)
		var drop_r: float = float(rb["radius"]) * (2.95 if UniverseState.active_ship_class == "carrier" else 2.15)
		var spawn_pos := rb_pos + Vector2(drop_r, 0.0)
		var orbit_speed := sqrt((UniverseGenerator.G_CONST * float(rb["mass"])) / drop_r)
		var spawn_vel := rb_vel + Vector2(0.0, orbit_speed)
		ship_particle = VerletParticle.new(spawn_pos.x, spawn_pos.y, spawn_vel.x, spawn_vel.y, ship_mass)
		ship_angle = spawn_vel.angle()
		orbit_lock_body_index = relay_body
		orbit_lock_radius = drop_r
		orbit_lock_dir = 1.0
		orbit_lock_settled = true
		if UniverseState.active_ship_class == "carrier":
			UniverseState.carrier_gx = UniverseState.current_gx
			UniverseState.carrier_gy = UniverseState.current_gy
			UniverseState.carrier_deployed = false
		_show_toast("WARP RELAY LOCK — DROPPED INTO ORBIT ABOVE %s!" % String(rb["name"]).to_upper())
	else:
		ship_particle = VerletParticle.new(spawn_r + 45.0, 0.0, 0.0, v_circ, ship_mass)
		ship_angle = PI * 0.5
		if UniverseState.active_ship_class == "carrier":
			# Carrier jumped with you to this system!
			UniverseState.carrier_gx = UniverseState.current_gx
			UniverseState.carrier_gy = UniverseState.current_gy
			UniverseState.carrier_deployed = false
			_show_toast("CITADEL CARRIER ARRIVED IN %s — PARK IN ORBIT & PRESS [H] TO UNDOCK!" % String(system_data["name"]).to_upper())
		else:
			_show_toast("ARRIVED IN %s (%d, %d) — FLYING %s" % [String(system_data["name"]).to_upper(), UniverseState.current_gx, UniverseState.current_gy, String(spec["name"]).to_upper()])

	ship_particle.acceleration = UniverseGenerator.compute_gravity_at(bodies, ship_particle.position, _sim_time)
	sync_orbital_state_to_universe()
	if UniverseState.active_ship_class == "carrier" and ship_particle != null:
		NetworkClient.sync_carrier_orbit(UniverseState.current_gx, UniverseState.current_gy, ship_particle.position, ship_particle.velocity, ship_angle, true)

	# Restore parked Carrier in Verlet orbit or Lagrange station-keep if stationed in THIS solar system!
	carrier_particle = null
	carrier_orbit_body_index = -1
	carrier_orbit_radius = 0.0
	carrier_orbit_dir = 1.0
	carrier_lagrange_id = ""
	carrier_berthed_station_id = ""
	carrier_berthed_module_id = ""
	if UniverseState.active_ship_class != "carrier" and UniverseState.carrier_deployed and UniverseState.carrier_gx == UniverseState.current_gx and UniverseState.carrier_gy == UniverseState.current_gy:
		carrier_orbit_body_index = UniverseState.carrier_orbit_body_index
		carrier_orbit_radius = UniverseState.carrier_orbit_radius
		carrier_orbit_dir = UniverseState.carrier_orbit_dir
		carrier_lagrange_id = UniverseState.carrier_lagrange_id
		carrier_berthed_station_id = UniverseState.carrier_berthed_station_id
		carrier_berthed_module_id = UniverseState.carrier_berthed_module_id
		var berthed_c_st := UniverseState.get_station_by_id(UniverseState.current_gx, UniverseState.current_gy, carrier_berthed_station_id) if carrier_berthed_station_id != "" else {}
		var berthed_c_spv: Dictionary = _get_station_world_pos_vel(berthed_c_st) if not berthed_c_st.is_empty() else {"valid": false}
		var carrier_lp := _find_lagrange_by_id(carrier_lagrange_id)
		if bool(berthed_c_spv.get("valid", false)):
			var cbnode := StationRenderer.find_best_dock_node(berthed_c_st, berthed_c_spv["pos"], true, UniverseState.get_universal_time(), Vector2.INF, carrier_berthed_module_id)
			var cbpos: Vector2 = cbnode.get("bay_pos", berthed_c_spv["pos"])
			var cbvel: Vector2 = berthed_c_spv["vel"]
			var cbang: float = float(cbnode.get("angle", 0.0))
			if not bool(cbnode.get("is_capital_berth", false)):
				cbang += PI
			carrier_particle = VerletParticle.new(cbpos.x, cbpos.y, cbvel.x, cbvel.y, float(GameCatalog.SHIPS["carrier"]["mass"]))
			carrier_angle = cbang
		elif not carrier_lp.is_empty():
			var lp_pos := UniverseGenerator.get_lagrange_position(carrier_lp, _sim_time)
			var lp_vel := UniverseGenerator.get_lagrange_velocity(carrier_lp, _sim_time)
			carrier_particle = VerletParticle.new(lp_pos.x, lp_pos.y, lp_vel.x, lp_vel.y, float(GameCatalog.SHIPS["carrier"]["mass"]))
			carrier_angle = lp_vel.angle()
		elif carrier_orbit_body_index >= 0 and carrier_orbit_body_index < bodies.size() and carrier_orbit_radius > 1.0:
			# Snap parked Carrier onto its synchronized continuous orbit around its locked planet!
			var cb: Dictionary = bodies[carrier_orbit_body_index]
			var cb_pos := UniverseGenerator.get_body_position(bodies, carrier_orbit_body_index, _sim_time)
			var cb_vel := UniverseGenerator.get_body_velocity(bodies, carrier_orbit_body_index, _sim_time)
			var c_omega := sqrt((UniverseGenerator.G_CONST * float(cb["mass"])) / pow(carrier_orbit_radius, 3.0))
			var c_ang := wrapf(_sim_time * c_omega * carrier_orbit_dir, 0.0, TAU)
			var r_dir := Vector2(cos(c_ang), sin(c_ang))
			var t_dir := Vector2(-r_dir.y, r_dir.x) * carrier_orbit_dir
			var c_pos := cb_pos + r_dir * carrier_orbit_radius
			var c_vel := cb_vel + t_dir * sqrt((UniverseGenerator.G_CONST * float(cb["mass"])) / carrier_orbit_radius)
			carrier_particle = VerletParticle.new(c_pos.x, c_pos.y, c_vel.x, c_vel.y, float(GameCatalog.SHIPS["carrier"]["mass"]))
			carrier_angle = t_dir.angle()
		else:
			carrier_particle = VerletParticle.new(
				UniverseState.carrier_pos.x,
				UniverseState.carrier_pos.y,
				UniverseState.carrier_vel.x,
				UniverseState.carrier_vel.y,
				float(GameCatalog.SHIPS["carrier"]["mass"])
			)
			carrier_angle = UniverseState.carrier_angle
		carrier_particle.acceleration = UniverseGenerator.compute_gravity_at(bodies, carrier_particle.position, _sim_time)

	_rebuild_entities_from_delta()
	_refresh_sector_events()
	remote_blink_flashes.clear()
	last_flare_phase = "calm"
	if sector_bloom_active:
		_show_toast("SEISMIC CRYSTAL BLOOM ACTIVE IN %s — CAVES YIELD 2x ORE + BONUS CRYSTALS!" % String(system_data["name"]).to_upper())
	NetworkClient.send_presence(UniverseState.current_gx, UniverseState.current_gy, "space")
	NetworkClient.join_room("sector:%d,%d" % [UniverseState.current_gx, UniverseState.current_gy], {
		"x": ship_particle.position.x,
		"y": ship_particle.position.y,
		"vx": ship_particle.velocity.x,
		"vy": ship_particle.velocity.y,
		"angle": ship_angle,
		"ship_class": UniverseState.active_ship_class,
	})
	NetworkClient.fetch_system(UniverseState.current_gx, UniverseState.current_gy)
	NetworkClient.claim_discovery(UniverseState.current_gx, UniverseState.current_gy)


func _has_centered_modal_open() -> bool:
	return (
		hangar_open
		or ship_selector_open
		or logistics_panel_open
		or trade_panel_open
		or security_panel_open
		or capship_panel_open
		or landing_picker_open
	)


func is_modal_open() -> bool:
	return _has_centered_modal_open() or station_panel_open


func should_rstick_drive_mouse() -> bool:
	if is_modal_open() and not (station_panel_open and station_build_mode):
		return true
	return false


func _build_body_textures() -> void:
	body_sub_labels.clear()
	for i in range(bodies.size()):
		var b: Dictionary = bodies[i]
		if bool(b.get("is_star", false)):
			body_sub_labels.append("")
		else:
			var app: Dictionary = PlanetAppearanceScript.get_body_appearance(UniverseState.universe_seed, UniverseState.current_gx, UniverseState.current_gy, i, String(b.get("biome", "rocky")))
			body_sub_labels.append(String(app.get("sub_name", "")).to_upper())
	if planet_visual_layer != null:
		planet_visual_layer.call("rebuild_for_system", bodies, UniverseState.universe_seed, UniverseState.current_gx, UniverseState.current_gy)
		planet_visual_layer.call("update_positions", bodies, _sim_time, camera.position, camera.zoom.x)


func _rebuild_entities_from_delta() -> void:
	beacon_entities.clear()
	other_carriers.clear()
	var delta := UniverseState.get_system_delta(UniverseState.current_gx, UniverseState.current_gy)
	for b in delta.get("beacons", []):
		var p := VerletParticle.new(float(b.get("x", 0.0)), float(b.get("y", 0.0)), float(b.get("vx", 0.0)), float(b.get("vy", 0.0)), 0.5)
		p.acceleration = UniverseGenerator.compute_gravity_at(bodies, p.position, _sim_time)
		beacon_entities.append({
			"id": String(b.get("id", "")),
			"name": String(b.get("name", "Beacon")),
			"owner": String(b.get("owner", "Pilot")),
			"particle": p,
		})
	for c in delta.get("carriers", []):
		if String(c.get("owner", "")) == UniverseState.player_name:
			continue
		var cp := VerletParticle.new(float(c.get("x", 0.0)), float(c.get("y", 0.0)), float(c.get("vx", 0.0)), float(c.get("vy", 0.0)), 8.0)
		cp.acceleration = UniverseGenerator.compute_gravity_at(bodies, cp.position, _sim_time)
		other_carriers.append({
			"name": String(c.get("name", "Carrier")),
			"owner": String(c.get("owner", "Pilot")),
			"angle": float(c.get("angle", 0.0)),
			"berthed_station_id": String(c.get("berthed_station_id", "")),
			"berthed_module_id": String(c.get("berthed_module_id", "")),
			"lagrange_id": String(c.get("lagrange_id", "")),
			"particle": cp,
		})


func _on_system_delta_updated(gx: int, gy: int) -> void:
	if gx == UniverseState.current_gx and gy == UniverseState.current_gy:
		sector_security = UniverseState.compute_system_security(gx, gy)
		_rebuild_entities_from_delta()
		if security_panel_open:
			_refresh_security_console()
		if nav_target_type == "body" and nav_target_index >= 0 and nav_target_index < bodies.size():
			nav_target_label = String(bodies[nav_target_index]["name"])
		elif nav_target_type == "lagrange":
			var lp := _find_lagrange_by_id(nav_target_id)
			if not lp.is_empty():
				nav_target_label = String(lp["label"])


func _on_sector_events_updated(gx: int, gy: int) -> void:
	if gx == UniverseState.current_gx and gy == UniverseState.current_gy:
		_refresh_sector_events()


func _refresh_sector_events() -> void:
	var bloom := UniverseState.get_bloom_info(UniverseState.current_gx, UniverseState.current_gy)
	sector_bloom_active = bool(bloom.get("active", false))
	salvage_wrecks = UniverseState.get_sector_wrecks(UniverseState.current_gx, UniverseState.current_gy)


func _get_wreck_position(w: Dictionary) -> Vector2:
	var ang: float = float(w.get("orbit_phase", 0.0)) + float(w.get("angular_speed", 0.01)) * _sim_time
	return Vector2(cos(ang), sin(ang)) * float(w.get("orbit_radius", 1600.0))


func _get_wreck_velocity(w: Dictionary) -> Vector2:
	var ang: float = float(w.get("orbit_phase", 0.0)) + float(w.get("angular_speed", 0.01)) * _sim_time
	var spd: float = float(w.get("orbit_radius", 1600.0)) * float(w.get("angular_speed", 0.01))
	return Vector2(-sin(ang), cos(ang)) * spd


func _check_planetary_shadow(pt: Vector2) -> Dictionary:
	for i in range(1, bodies.size()):
		var b: Dictionary = bodies[i]
		var b_pos := UniverseGenerator.get_body_position(bodies, i, _sim_time)
		var d_body := b_pos.length()
		if d_body < 10.0:
			continue
		var r := float(b["radius"])
		var axis := b_pos / d_body
		var rel := pt - b_pos
		var along := rel.dot(axis)
		var max_len := maxf(maxf(r * 16.0, 1600.0), float(b.get("l2_offset", 0.0)) + 280.0)
		if along > 0.0 and along < max_len:
			var perp := absf(rel.x * (-axis.y) + rel.y * axis.x)
			var shadow_half := r * 1.05 + along * 0.035
			if perp <= shadow_half:
				return {"in_shadow": true, "body_name": String(b["name"]), "body_index": i}
	return {"in_shadow": false, "body_name": "", "body_index": -1}


func _find_lagrange_by_id(lp_id: String) -> Dictionary:
	if lp_id == "":
		return {}
	for lp in lagrange_points:
		if String(lp["id"]) == lp_id:
			return lp
	return {}


func _is_lagrange_visible(lp: Dictionary) -> bool:
	var lp_id := String(lp["id"])
	if lp_id == lagrange_lock_id or lp_id == carrier_lagrange_id:
		return true
	if nav_target_type == "lagrange" and nav_target_id == lp_id:
		return true
	if lagrange_view_mode == 0:
		return false
	if lagrange_view_mode == 2:
		return true
	if nav_target_type == "body" and nav_target_index == int(lp["body_index"]):
		return true
	if ship_particle != null:
		var lp_pos := UniverseGenerator.get_lagrange_position(lp, _sim_time)
		if ship_particle.position.distance_to(lp_pos) <= 1400.0:
			return true
		var p_pos := UniverseGenerator.get_body_position(bodies, int(lp["body_index"]), _sim_time)
		if ship_particle.position.distance_to(p_pos) <= 1200.0:
			return true
	return false


func _on_connection_changed(online: bool) -> void:
	_show_toast("LIVE UNIVERSE SERVER CONNECTED" if online else "OFFLINE MODE (START server.mjs FOR LIVE SYNC)")


func _on_room_snapshot_mined(mined_ast_ids: Array, _mined_cave_ids: Array) -> void:
	for aid in mined_ast_ids:
		var sid := String(aid)
		UniverseState.mined_asteroids[sid] = true
		for ast in asteroids:
			if String(ast["id"]) == sid:
				ast["mined"] = true


func _on_room_event_received(event_type: String, data: Dictionary) -> void:
	if event_type == "blink":
		remote_blink_flashes.append({
			"from": Vector2(float(data.get("from_x", 0.0)), float(data.get("from_y", 0.0))),
			"to": Vector2(float(data.get("to_x", 0.0)), float(data.get("to_y", 0.0))),
			"timer": 0.42,
		})
	elif event_type == "mine_asteroid":
		var sid := String(data.get("asteroid_id", ""))
		if sid != "":
			UniverseState.mined_asteroids[sid] = true
			for ast in asteroids:
				if String(ast["id"]) == sid:
					ast["mined"] = true
					break
	elif event_type == "wreck_claimed":
		var wid := String(data.get("wreck_id", ""))
		var by := String(data.get("player_name", "Pilot"))
		if wid != "":
			UniverseState.mark_wreck_claimed(UniverseState.current_gx, UniverseState.current_gy, wid, by)
			if by != UniverseState.player_name:
				_show_toast("SALVAGE WRECK %s CLAIMED BY %s" % [String(data.get("wreck_name", "DERELICT")).to_upper(), by.to_upper()])
	elif event_type == "security_alert":
		var inc: Dictionary = data.get("incident", {}) if data.get("incident") is Dictionary else {}
		var agg := String(inc.get("aggressor_name", "PILOT")).to_upper()
		var lbl := String(inc.get("label", "VIOLATION")).to_upper()
		var b_add := int(inc.get("bounty_added", 0))
		SynthAudio.play("ui_error", -6.0, 0.85)
		_show_toast("⛨ SECURITY ALERT: %s FLAGGED FOR %s (+%d Cr BOUNTY!)" % [agg, lbl, b_add])
		if security_panel_open:
			_refresh_security_console()
	elif event_type == "ship_weapon_fire":
		var listener_p := ship_particle.position if ship_particle != null else Vector2.ZERO
		space_combat.spawn_remote_weapon_fire(data, listener_p, Callable(self, "_spawn_fx_burst"))
	elif event_type == "ship_damage":
		var docked_safe := station_panel_open or (docked_in_carrier and UniverseState.active_ship_class != "carrier") or ascent_active
		if not docked_safe and String(data.get("target_id", "")) == UniverseState.player_id and ship_particle != null:
			var dmg := clampf(float(data.get("damage", data.get("dmg", 10.0))), 1.0, 95.0)
			var push := Vector2(float(data.get("px", 0.0)), float(data.get("py", 0.0)))
			space_combat.apply_player_damage(dmg, 1.0, 1.0, push, ship_particle, Callable(self, "_spawn_fx_burst"), Callable(self, "_on_player_ship_destroyed"))
	elif event_type == "space_enemy_sync":
		space_combat.apply_remote_enemy_sync(data)
	elif event_type == "space_enemy_hit":
		var my_pos_h := ship_particle.position if ship_particle != null else Vector2.INF
		space_combat.apply_remote_enemy_hit(data, my_pos_h, Callable(self, "_spawn_fx_burst"), Callable(self, "_show_toast"))
	elif event_type == "space_enemy_kill":
		var my_pos := ship_particle.position if ship_particle != null else Vector2.INF
		space_combat.apply_remote_enemy_kill(data, my_pos, Callable(self, "_spawn_fx_burst"), Callable(self, "_show_toast"))
	elif event_type == "space_enemy_shot":
		var listener_p2 := ship_particle.position if ship_particle != null else Vector2.ZERO
		space_combat.spawn_remote_enemy_shot(data, listener_p2)


func _show_toast(text: String) -> void:
	toast_text = text
	toast_timer = 4.4


func _get_sim_time() -> float:
	return UniverseState.get_universal_time()


func _set_hangar_open(open_state: bool) -> void:
	var was_open := hangar_open
	hangar_open = open_state
	hangar_panel.visible = hangar_open
	if not hangar_open:
		ship_selector_open = false
		ship_selector_panel.visible = false
	if hangar_open:
		charging_blink = false
		_refresh_hangar_ui()
	elif was_open and docked_in_carrier and carrier_particle != null and UniverseState.active_ship_class != "carrier":
		# Begin visible flight-deck launch glide out of the Citadel's bay doors!
		dock_anim_phase = "exiting"
		dock_anim_t = 0.0
		warp_trail.clear()
		SynthAudio.play("undock_launch", -5.0)
		_add_shake(2.6)
		_spawn_fx_burst(carrier_particle.position + Vector2.RIGHT.rotated(carrier_angle) * 14.0, Color(0.32, 1.0, 0.64), 10, 75.0)
		_show_toast("LAUNCHING FROM CITADEL FLIGHT DECK...")


func _set_ship_selector_open(open_state: bool) -> void:
	var can_use_citadel_bay := (UniverseState.active_ship_class == "carrier" or UniverseState.active_ship_class == "capship" or docked_in_carrier)
	if open_state and not can_use_citadel_bay:
		_show_toast("BOARD YOUR CITADEL CARRIER OR SOVEREIGN CAPSHIP TO LAUNCH SHUTTLES")
		return
	ship_selector_open = open_state
	if ship_selector_open and ship_selector_cards.is_empty():
		_build_ship_selector_cards()
	ship_selector_panel.visible = ship_selector_open
	if ship_selector_open:
		SynthAudio.play("ui_click", -8.0)
		_refresh_ship_selector_ui()


func _build_ship_selector_cards() -> void:
	for ch in ship_cards_grid.get_children():
		ch.queue_free()
	ship_selector_cards.clear()

	for cls_k in GameCatalog.SHIP_ORDER:
		if cls_k == "carrier" or cls_k == "capship":
			continue
		var sp: Dictionary = GameCatalog.SHIPS[cls_k]
		var accent: Color = sp.get("accent", TerminalUI.ACCENT_CYAN)

		var card := PanelContainer.new()
		card.custom_minimum_size = Vector2(246, 308)
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		TerminalUI.style_panel(card, accent, Color(0.035, 0.055, 0.10, 0.96))

		var m := MarginContainer.new()
		m.add_theme_constant_override("margin_left", 10)
		m.add_theme_constant_override("margin_right", 10)
		m.add_theme_constant_override("margin_top", 10)
		m.add_theme_constant_override("margin_bottom", 10)
		card.add_child(m)

		var vb := VBoxContainer.new()
		vb.add_theme_constant_override("separation", 6)
		m.add_child(vb)

		var top_row := HBoxContainer.new()
		top_row.add_theme_constant_override("separation", 6)
		vb.add_child(top_row)

		var name_lbl := Label.new()
		name_lbl.text = String(sp["name"]).to_upper()
		name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_lbl.add_theme_font_size_override("font_size", 13)
		name_lbl.add_theme_color_override("font_color", accent)
		top_row.add_child(name_lbl)

		var status_lbl := Label.new()
		status_lbl.text = "READY"
		status_lbl.add_theme_font_size_override("font_size", 10)
		status_lbl.add_theme_color_override("font_color", TerminalUI.ACCENT_GREEN)
		top_row.add_child(status_lbl)

		var role_lbl := Label.new()
		role_lbl.text = String(sp.get("class_label", "Ship")).to_upper()
		role_lbl.add_theme_font_size_override("font_size", 10)
		role_lbl.add_theme_color_override("font_color", Color(0.68, 0.80, 0.94))
		vb.add_child(role_lbl)

		# Pixel-art blueprint preview bay
		var bay_frame := PanelContainer.new()
		bay_frame.custom_minimum_size = Vector2(0, 96)
		TerminalUI.style_panel(bay_frame, Color(accent.r, accent.g, accent.b, 0.45), Color(0.015, 0.025, 0.055, 0.98))
		vb.add_child(bay_frame)

		var bay_m := MarginContainer.new()
		bay_m.add_theme_constant_override("margin_left", 14)
		bay_m.add_theme_constant_override("margin_right", 14)
		bay_m.add_theme_constant_override("margin_top", 10)
		bay_m.add_theme_constant_override("margin_bottom", 10)
		bay_frame.add_child(bay_m)

		var tex_rect := TextureRect.new()
		tex_rect.texture = ship_textures.get(cls_k, PixelSprites.make_ship_texture_for_class(cls_k))
		tex_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tex_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		tex_rect.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		bay_m.add_child(tex_rect)

		var g_fuel := TerminalUI.make_gauge_widget("FUEL", TerminalUI.ACCENT_CYAN)
		var g_hull := TerminalUI.make_gauge_widget("HULL", TerminalUI.ACCENT_GREEN)
		var g_spd := TerminalUI.make_gauge_widget("SPD", accent)
		var g_hold := TerminalUI.make_gauge_widget("HOLD", TerminalUI.ACCENT_AMBER)
		vb.add_child(g_fuel["root"])
		vb.add_child(g_hull["root"])
		vb.add_child(g_spd["root"])
		vb.add_child(g_hold["root"])

		var tags_lbl := Label.new()
		tags_lbl.add_theme_font_size_override("font_size", 10)
		tags_lbl.add_theme_color_override("font_color", Color(0.76, 0.86, 0.96))
		tags_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		tags_lbl.clip_text = true
		vb.add_child(tags_lbl)

		var btn := Button.new()
		btn.custom_minimum_size = Vector2(0, 32)
		btn.focus_mode = Control.FOCUS_NONE
		TerminalUI.style_pill_button(btn, accent, true)
		var target_cls: String = cls_k
		btn.pressed.connect(func() -> void:
			var cur_bay := "capship" if UniverseState.active_ship_class == "capship" else "carrier"
			var assigned_bay := UniverseState.get_ship_assignment(target_cls)
			if not UniverseState.is_ship_unlocked(target_cls):
				_set_ship_selector_open(false)
				_show_toast("FABRICATE %s IN THE RIGHT-HAND FABRICATOR PANEL!" % String(sp["name"]).to_upper())
			elif assigned_bay.begins_with("station:"):
				var st_id_parked := assigned_bay.substr(8)
				if docked_station_id != "" and docked_station_id == st_id_parked:
					_on_transfer_ship_bay(target_cls, cur_bay)
				else:
					SynthAudio.play("ui_error", -6.0)
					_show_toast("%s IS PARKED AT %s — FLY THERE TO BOARD OR TRANSFER!" % [String(sp["name"]).to_upper(), UniverseState.get_ship_location_label(target_cls)])
			elif UniverseState.capship_owned and assigned_bay != cur_bay:
				_on_transfer_ship_bay(target_cls, cur_bay)
			else:
				_launch_from_carrier(target_cls)
		)
		vb.add_child(btn)

		var btn_xfer := Button.new()
		btn_xfer.custom_minimum_size = Vector2(0, 26)
		btn_xfer.focus_mode = Control.FOCUS_NONE
		btn_xfer.visible = false
		TerminalUI.style_pill_button(btn_xfer, TerminalUI.ACCENT_VIOLET, false)
		btn_xfer.pressed.connect(_on_toggle_ship_bay_transfer.bind(String(cls_k)))
		vb.add_child(btn_xfer)

		ship_cards_grid.add_child(card)
		ship_selector_cards[cls_k] = {
			"card": card,
			"status": status_lbl,
			"g_fuel": g_fuel,
			"g_hull": g_hull,
			"g_spd": g_spd,
			"g_hold": g_hold,
			"tags": tags_lbl,
			"btn": btn,
			"btn_xfer": btn_xfer,
			"accent": accent,
		}


func _on_transfer_ship_bay(ship_key: String, target_bay: String, meta: Dictionary = {}) -> void:
	var r := UniverseState.transfer_ship_assignment(ship_key, target_bay, meta)
	if bool(r.get("ok", false)):
		SynthAudio.play("ui_confirm", -6.0)
		UniverseState.save_profile(true)
		var sname := String(GameCatalog.SHIPS.get(ship_key, {}).get("name", ship_key)).to_upper()
		var bname := "SOVEREIGN CAPSHIP HANGAR" if target_bay == "capship" else (String(meta.get("station_name", "SPACE STATION")).to_upper() if target_bay.begins_with("station:") else "CITADEL FLEET BAY")
		_show_toast("⇄ TRANSFERRED %s → %s!" % [sname, bname])
		_refresh_ship_selector_ui()
		_refresh_hangar_ui()
	else:
		SynthAudio.play("ui_error", -6.0)
		_show_toast(String(r.get("error", "TRANSFER FAILED")))


func _on_toggle_ship_bay_transfer(ship_key: String) -> void:
	var cur := UniverseState.get_ship_assignment(ship_key)
	if docked_station_id != "" and cur == "carrier" and not UniverseState.capship_owned:
		var dst_obj := UniverseState.get_station_by_id(UniverseState.current_gx, UniverseState.current_gy, docked_station_id)
		var st_name := String(dst_obj.get("name", "Space Station"))
		_on_transfer_ship_bay(ship_key, "station:" + docked_station_id, {
			"station_id": docked_station_id,
			"station_name": st_name,
			"gx": UniverseState.current_gx,
			"gy": UniverseState.current_gy,
		})
		return
	var dst := "carrier" if cur == "capship" else "capship"
	_on_transfer_ship_bay(ship_key, dst)


func _refresh_ship_selector_ui() -> void:
	var cargo_mult := 1.0 + float(UniverseState.cargo_upgrade_level) * float(GameCatalog.PROGRESSION.get("cargo_bonus_per_level", 0.35))
	var cur_bay := "capship" if UniverseState.active_ship_class == "capship" else "carrier"
	var idx := 1
	for cls_k in GameCatalog.SHIP_ORDER:
		if cls_k == "carrier" or cls_k == "capship" or not ship_selector_cards.has(cls_k):
			continue
		var sp: Dictionary = GameCatalog.SHIPS[cls_k]
		var w: Dictionary = ship_selector_cards[cls_k]
		var accent: Color = w["accent"]
		var unlocked := UniverseState.is_ship_unlocked(cls_k)
		var is_active := (UniverseState.active_ship_class == cls_k)
		var f_cap := float(sp["fuel_cap"])
		var f_cur := float(UniverseState.ship_fuels.get(cls_k, f_cap))
		var h_cap := float(sp["hull_cap"])
		var h_cur := float(UniverseState.ship_hulls.get(cls_k, h_cap))
		var eff_hold := int(roundf(float(sp["cargo_cap"]) * cargo_mult))

		TerminalUI.update_gauge(w["g_fuel"], f_cur, f_cap, "%.0f/%.0f" % [f_cur, f_cap], TerminalUI.ACCENT_CYAN)
		TerminalUI.update_gauge(w["g_hull"], h_cur, h_cap, "%.0f/%.0f" % [h_cur, h_cap], TerminalUI.ACCENT_GREEN)
		TerminalUI.update_gauge(w["g_spd"], float(sp["thrust"]), 320.0, "%.0f" % float(sp["thrust"]), accent)
		TerminalUI.update_gauge(w["g_hold"], float(eff_hold), 420.0, "%d" % eff_hold, TerminalUI.ACCENT_AMBER)

		var chips: Array[String] = []
		if bool(sp.get("can_land", false)):
			chips.append("LANDER")
		if bool(sp.get("can_blink", false)):
			chips.append("BLINK")
		if cls_k == "miner":
			chips.append("T%d HEAD" % UniverseState.mining_head_tier)
			chips.append("T%d SCOOP" % UniverseState.ramscoop_tier)
		elif cls_k == "hauler" and UniverseState.hauler_has_ramscoop:
			chips.append("T%d TANKER" % UniverseState.ramscoop_tier)
		elif float(sp.get("mining_yield_mult", 1.0)) > 1.05:
			chips.append("%.0fx ORE" % float(sp["mining_yield_mult"]))
		if bool(sp.get("has_point_defense", false)):
			chips.append("PD TURRET")
		if float(sp.get("weapon_mult", 1.0)) > 1.15:
			chips.append("+%d%% WEAPONS" % int(roundf((float(sp["weapon_mult"]) - 1.0) * 100.0)))
		(w["tags"] as Label).text = "  •  ".join(chips)

		var status_lbl: Label = w["status"]
		var btn: Button = w["btn"]
		var btn_xfer: Button = w.get("btn_xfer", null)
		var hk := String(sp.get("hotkey", str(idx)))
		var assigned_bay := UniverseState.get_ship_assignment(cls_k)
		var is_parked_station := assigned_bay.begins_with("station:")
		var parked_here := is_parked_station and docked_station_id != "" and assigned_bay == ("station:" + docked_station_id)
		var in_this_bay := (not is_parked_station) and ((not UniverseState.capship_owned) or (assigned_bay == cur_bay))
		if not unlocked:
			status_lbl.text = "LOCKED"
			status_lbl.add_theme_color_override("font_color", TerminalUI.ACCENT_AMBER)
			btn.text = "🔒 FABRICATE IN HANGAR"
			TerminalUI.style_pill_button(btn, TerminalUI.ACCENT_AMBER, false)
			TerminalUI.style_panel(w["card"], TerminalUI.BORDER_MUTED, Color(0.03, 0.04, 0.075, 0.92))
			if btn_xfer != null:
				btn_xfer.visible = false
		elif is_parked_station:
			status_lbl.text = "@ THIS STATION" if parked_here else "@ STATION"
			status_lbl.add_theme_color_override("font_color", TerminalUI.ACCENT_AMBER)
			if parked_here:
				btn.text = "⇄ LOAD → CITADEL (%d/%d)" % [UniverseState.get_citadel_bay_count(), UniverseState.CITADEL_SMALL_SHIP_CAP]
				TerminalUI.style_pill_button(btn, TerminalUI.ACCENT_AMBER, true)
			else:
				btn.text = "📍 %s" % UniverseState.get_ship_location_label(cls_k).left(20)
				TerminalUI.style_pill_button(btn, TerminalUI.BORDER_MUTED, false)
			TerminalUI.style_panel(w["card"], TerminalUI.ACCENT_AMBER if parked_here else TerminalUI.BORDER_MUTED, Color(0.03, 0.045, 0.08, 0.94))
			if btn_xfer != null:
				btn_xfer.visible = false
		else:
			var bay_tag := "ON CAPSHIP" if assigned_bay == "capship" else ("CITADEL %d/%d" % [UniverseState.get_citadel_bay_count(), UniverseState.CITADEL_SMALL_SHIP_CAP])
			status_lbl.text = "ACTIVE" if is_active else bay_tag
			status_lbl.add_theme_color_override("font_color", TerminalUI.ACCENT_CYAN if is_active else (TerminalUI.ACCENT_VIOLET if assigned_bay == "capship" else TerminalUI.ACCENT_GREEN))
			if in_this_bay:
				btn.text = "▲ UNDOCK [%s]" % hk
				TerminalUI.style_pill_button(btn, accent, true)
			else:
				btn.text = "⇄ TRANSFER TO %s" % ("CAPSHIP" if cur_bay == "capship" else "CITADEL")
				TerminalUI.style_pill_button(btn, TerminalUI.ACCENT_VIOLET, true)
			TerminalUI.style_panel(w["card"], accent if in_this_bay else TerminalUI.BORDER_MUTED, Color(0.035, 0.055, 0.10, 0.96))
			if btn_xfer != null:
				btn_xfer.visible = UniverseState.capship_owned or (docked_station_id != "" and assigned_bay == "carrier")
				if docked_station_id != "" and assigned_bay == "carrier" and not UniverseState.capship_owned:
					btn_xfer.text = "⬡ PARK AT STATION (BOARD [I])"
				else:
					btn_xfer.text = "⇄ SEND TO CITADEL BAY" if assigned_bay == "capship" else "⇄ TRANSFER → CAPSHIP"
		idx += 1


func _refresh_hangar_ui() -> void:
	UniverseState.save_active_ship_vitals()
	var orbit_status := "CLEAR ORBITAL TRAJECTORY"
	var check_collision := ghost_collision if UniverseState.active_ship_class == "carrier" else carrier_ghost_collision
	if check_collision:
		orbit_status = "WARNING: CARRIER ON COLLISION TRAJECTORY — ADJUST ORBIT!"
	elif lagrange_lock_id != "" or carrier_lagrange_id != "":
		var lid := lagrange_lock_id if lagrange_lock_id != "" else carrier_lagrange_id
		var lp := _find_lagrange_by_id(lid)
		if not lp.is_empty():
			orbit_status = "LAGRANGE STATION-KEEP: %s (%s)" % [String(lp["label"]).to_upper(), String(lp["role"]).to_upper()]
	elif orbit_lock_body_index >= 0 or carrier_orbit_body_index >= 0:
		var bi := orbit_lock_body_index if orbit_lock_body_index >= 0 else carrier_orbit_body_index
		orbit_status = "CONTINUOUS VERLET ORBIT LOCKED: %s" % String(bodies[bi]["name"]).to_upper()
	elif nearest_planet_index > 0:
		orbit_status = "ORBITING NEAR %s — SAFE FOR SHUTTLE LAUNCH" % String(bodies[nearest_planet_index]["name"]).to_upper()

	var stn_vault: Dictionary = {}
	var stn_fab_title := ""
	if docked_station_id != "":
		var dst := UniverseState.get_station_by_id(UniverseState.current_gx, UniverseState.current_gy, docked_station_id)
		if not dst.is_empty():
			var dstats := UniverseState.get_station_stats(dst)
			if bool(dstats["has_fabricator"]):
				stn_vault = dst.get("vault", {})
				stn_fab_title = "STATION FABRICATOR BAY: %s" % String(dst.get("name", "STATION")).to_upper()
			elif UniverseState.active_ship_class == "carrier":
				orbit_status = "BERTHED AT %s (CAPITAL BERTH)" % String(dst.get("name", "STATION")).to_upper()

	var m_head_name := String(GameCatalog.MINING_HEAD_TIERS[UniverseState.mining_head_tier]["name"])
	var scoop_name := String(GameCatalog.RAMSCOOP_TIERS[UniverseState.ramscoop_tier]["name"])
	var tot_fe := UniverseState.get_combined_ore("iron") + int(stn_vault.get("iron", 0))
	var tot_ti := UniverseState.get_combined_ore("titanium") + int(stn_vault.get("titanium", 0))
	var tot_cry := UniverseState.get_combined_ore("crystal") + int(stn_vault.get("crystal", 0))
	var header_line := ("%s   |   %s\n" % [stn_fab_title, orbit_status]) if stn_fab_title != "" else ("CITADEL CARRIER — MOBILE ORBITAL BASE   |   %s\n" % orbit_status)
	var ore_src_lbl := "HOLD + CITADEL + STATION VAULT" if not stn_vault.is_empty() else "VAULT + HOLD"
	hangar_info.text = (
		header_line
		+ "%s: Fe:%d  Ti:%d  Cry:%d  (Carrier Vault %d/1200)  |  CARRIER FUEL: %.0f/%.0f  HULL: %.0f/%.0f\n" % [
			ore_src_lbl,
			tot_fe,
			tot_ti,
			tot_cry,
			UniverseState.get_vault_used(),
			UniverseState.carrier_fuel, UniverseState.carrier_max_fuel,
			UniverseState.carrier_hull, UniverseState.carrier_max_hull,
		]
		+ "INSTALLED TECH:  %s   |   %s%s" % [
			m_head_name,
			scoop_name,
			" (+Hauler Tanker)" if UniverseState.hauler_has_ramscoop else "",
		]
	)

	var can_use_citadel_bay := (UniverseState.active_ship_class == "carrier" or UniverseState.active_ship_class == "capship" or docked_in_carrier)
	var ready_ships := 0
	for cls_k in GameCatalog.SHIP_ORDER:
		if cls_k != "carrier" and cls_k != "capship" and UniverseState.is_ship_unlocked(cls_k):
			ready_ships += 1
	btn_open_ship_bay.disabled = not can_use_citadel_bay
	btn_open_ship_bay.text = ("▲ LAUNCH SHIP BAY [U]  (%d READY)" % ready_ships) if can_use_citadel_bay else "SHIP BAY UNAVAILABLE (CITADEL NOT DOCKED)"
	if ship_selector_open:
		_refresh_ship_selector_ui()

	btn_take_carrier.text = "[5] RESUME CITADEL CARRIER HELM" if UniverseState.active_ship_class == "carrier" else ("[5] BOARD & TAKE CITADEL CARRIER HELM" if (docked_in_carrier or carrier_particle != null) else "STATION FABRICATOR MODE (CITADEL NOT DOCKED)")
	btn_take_carrier.disabled = (UniverseState.active_ship_class != "carrier" and carrier_particle == null)
	if btn_open_capship != null:
		if UniverseState.capship_owned:
			btn_open_capship.text = "❖ SOVEREIGN CAPSHIP ARCHITECT (%d/6)" % UniverseState.capship_modules.size()
			TerminalUI.style_pill_button(btn_open_capship, TerminalUI.ACCENT_VIOLET, true)
		else:
			btn_open_capship.text = "⊞ CAPSHIP REQUIRES 3+ STATION DRYDOCK (%d/3 BP)" % mini(UniverseState.capship_blueprint_fragments, 3)
			TerminalUI.style_pill_button(btn_open_capship, TerminalUI.ACCENT_AMBER, false)

	var on_carrier := (UniverseState.active_ship_class == "carrier" or UniverseState.active_ship_class == "capship")
	if not can_use_citadel_bay:
		btn_pump_to_ship.disabled = true
		btn_pump_to_carrier.disabled = true
		btn_pump_to_ship.text = "USE STATION FUEL BAR"
		btn_pump_to_carrier.text = "RIGHT PANEL: UPGRADE SHIP ->"
	elif on_carrier:
		var fleet_need := 0.0
		for cls_k in ["explorer", "miner", "hauler", "interceptor"]:
			if UniverseState.is_ship_unlocked(cls_k):
				var cap_k := float(GameCatalog.SHIPS[cls_k]["fuel_cap"])
				var cur_k := float(UniverseState.ship_fuels.get(cls_k, cap_k))
				fleet_need += maxf(0.0, cap_k - cur_k)
		btn_pump_to_ship.disabled = UniverseState.carrier_fuel < 1.0 or fleet_need < 0.5
		btn_pump_to_ship.text = "[R] REFUEL DOCKED FLEET (-%.0f)" % minf(fleet_need, UniverseState.carrier_fuel) if fleet_need >= 0.5 else "DOCKED FLEET TANKS FULL"
		btn_pump_to_carrier.disabled = true
		btn_pump_to_carrier.text = "CITADEL RESERVE: %.0f/%.0f" % [UniverseState.carrier_fuel, UniverseState.carrier_max_fuel]
	else:
		btn_pump_to_ship.disabled = UniverseState.carrier_fuel < 1.0 or UniverseState.fuel >= UniverseState.max_fuel - 0.5
		btn_pump_to_carrier.disabled = UniverseState.fuel <= 16.0 or UniverseState.carrier_fuel >= UniverseState.carrier_max_fuel - 0.5
		btn_pump_to_ship.text = "[F] PUMP: CITADEL -> SHIP (%.0f/%.0f)" % [UniverseState.fuel, UniverseState.max_fuel]
		btn_pump_to_carrier.text = "[T] PUMP: SHIP -> CITADEL (%.0f/%.0f)" % [UniverseState.carrier_fuel, UniverseState.carrier_max_fuel]
	btn_toggle_mode.text = "MODE: SANDBOX (ALL SHIPS UNLOCKED)" if UniverseState.sandbox_mode else "MODE: PROGRESSION (CRAFT TO UNLOCK)"

	# Fabricator button labels
	if UniverseState.mining_head_tier == 1:
		btn_mining_upgrade.text = _fmt_recipe("mining_head_2")
		btn_mining_upgrade.disabled = false
	elif UniverseState.mining_head_tier == 2:
		btn_mining_upgrade.text = _fmt_recipe("mining_head_3")
		btn_mining_upgrade.disabled = false
	else:
		btn_mining_upgrade.text = "MINING HEAD T3 [MAX INSTALLED]"
		btn_mining_upgrade.disabled = true

	if UniverseState.ramscoop_tier == 1:
		btn_scoop_upgrade.text = _fmt_recipe("ramscoop_2")
		btn_scoop_upgrade.disabled = false
	elif UniverseState.ramscoop_tier == 2:
		btn_scoop_upgrade.text = _fmt_recipe("ramscoop_3")
		btn_scoop_upgrade.disabled = false
	else:
		btn_scoop_upgrade.text = "RAMSCOOP T3 [MAX INSTALLED]"
		btn_scoop_upgrade.disabled = true

	if UniverseState.hauler_has_ramscoop:
		btn_hauler_scoop.text = "HAULER RAMSCOOP [MOUNTED]"
		btn_hauler_scoop.disabled = true
	else:
		btn_hauler_scoop.text = _fmt_recipe("ramscoop_hauler")
		btn_hauler_scoop.disabled = false

	if UniverseState.cargo_upgrade_level >= 3:
		btn_cargo_upgrade.text = "CARGO RACKS LV.3 [MAX]"
		btn_cargo_upgrade.disabled = true
	else:
		btn_cargo_upgrade.text = "%s (Lv.%d/3)" % [_fmt_recipe("cargo_rack"), UniverseState.cargo_upgrade_level]
		btn_cargo_upgrade.disabled = false

	if UniverseState.warp_upgrade_level >= 3:
		btn_warp_upgrade.text = "WARP CAPACITOR LV.3 [MAX]"
		btn_warp_upgrade.disabled = true
	else:
		btn_warp_upgrade.text = "%s (Lv.%d/3)" % [_fmt_recipe("warp_capacitor"), UniverseState.warp_upgrade_level]
		btn_warp_upgrade.disabled = false

	btn_hull_patch.text = _fmt_recipe("hull_patch")

	if bool(UniverseState.unlocked_ships.get("hauler", false)):
		btn_build_hauler.text = "ATLAS HAULER [FABRICATED]"
		btn_build_hauler.disabled = true
	else:
		btn_build_hauler.text = _fmt_recipe("unlock_hauler")
		btn_build_hauler.disabled = false

	if btn_build_interceptor != null:
		if bool(UniverseState.unlocked_ships.get("interceptor", false)):
			btn_build_interceptor.text = "VIPER INTERCEPTOR [FABRICATED]"
			btn_build_interceptor.disabled = true
		else:
			btn_build_interceptor.text = _fmt_recipe("unlock_interceptor")
			btn_build_interceptor.disabled = false

	# Milestone 10.1: Orbital Station Kit Fabrication (unlocked once Station has an Orbital Fabricator Bay!)
	var orb_fab_ready := (docked_station_id != "" and UniverseState.station_has_orbital_fabricator(docked_station_id))
	if btn_fab_core_kit != null and btn_fab_frame_kits != null:
		btn_fab_core_kit.visible = orb_fab_ready
		btn_fab_frame_kits.visible = orb_fab_ready
		if orb_fab_ready:
			var ctx := UniverseState.get_inventory_context()
			var st_now := UniverseState.get_station_by_id(UniverseState.current_gx, UniverseState.current_gy, docked_station_id)
			var st_v: Dictionary = st_now.get("vault", {}) if st_now.get("vault") is Dictionary else {}
			var can_ck := UniverseState.can_afford_ground_recipe("craft_station_core_kit", bool(ctx["can_access_citadel"]), st_v)
			var can_fk := UniverseState.can_afford_ground_recipe("craft_station_module_kits", bool(ctx["can_access_citadel"]), st_v)
			btn_fab_core_kit.disabled = not can_ck
			btn_fab_frame_kits.disabled = not can_fk
			btn_fab_core_kit.text = "❖ ORBITAL FAB: STATION CORE KIT x1 (Fe:20 Ti:10 Cry:4 + 1 Q-Core) [Have %d]" % UniverseState.get_accessible_item("station_core_kit")
			btn_fab_frame_kits.text = "⊞ ORBITAL FAB: STATION FRAME KITS x2 (Fe:16 Ti:8 Cry:2) [Have %d]" % UniverseState.get_accessible_item("station_module_kit")


func _try_craft_orbital_kit(recipe_key: String) -> void:
	if docked_station_id == "":
		return
	var st := UniverseState.get_station_by_id(UniverseState.current_gx, UniverseState.current_gy, docked_station_id)
	var st_v: Dictionary = st.get("vault", {}) if st.get("vault") is Dictionary else {}
	var ctx := UniverseState.get_inventory_context()
	var res := UniverseState.craft_ground_recipe(recipe_key, bool(ctx["can_access_citadel"]), st_v)
	if not bool(res.get("ok", false)):
		SynthAudio.play("ui_error", -6.0)
		_show_toast(String(res.get("msg", "INSUFFICIENT RESOURCES")))
		return
	var spent: Dictionary = res.get("station_spent", {})
	var d_fe := -int(spent.get("iron", 0))
	var d_ti := -int(spent.get("titanium", 0))
	var d_cry := -int(spent.get("crystal", 0))
	if d_fe != 0 or d_ti != 0 or d_cry != 0:
		NetworkClient.transfer_station(UniverseState.current_gx, UniverseState.current_gy, docked_station_id, d_fe, d_ti, d_cry, 0.0)
	SynthAudio.play("ui_confirm", -4.0)
	_show_toast("⚙ %s (PACKED IN SHIP HOLD!)" % String(res.get("msg", "FABRICATED")))
	UniverseState.save_profile(true)
	_refresh_hangar_ui()
	_refresh_station_ui()


func _fmt_recipe(key: String) -> String:
	var r: Dictionary = GameCatalog.FABRICATOR_RECIPES[key]
	var parts: Array[String] = []
	if int(r["cost_iron"]) > 0:
		parts.append("Fe:%d" % int(r["cost_iron"]))
	if int(r["cost_titanium"]) > 0:
		parts.append("Ti:%d" % int(r["cost_titanium"]))
	if int(r["cost_crystal"]) > 0:
		parts.append("Cry:%d" % int(r["cost_crystal"]))
	return "%s (%s)" % [String(r["name"]), " ".join(parts)]


func _craft_next_mining_head() -> void:
	if UniverseState.mining_head_tier == 1:
		_try_craft("mining_head_2")
	elif UniverseState.mining_head_tier == 2:
		_try_craft("mining_head_3")


func _craft_next_ramscoop() -> void:
	if UniverseState.ramscoop_tier == 1:
		_try_craft("ramscoop_2")
	elif UniverseState.ramscoop_tier == 2:
		_try_craft("ramscoop_3")


func _try_craft(recipe_key: String) -> void:
	var stn_vault: Dictionary = {}
	var use_station_id := ""
	if docked_station_id != "":
		var dst := UniverseState.get_station_by_id(UniverseState.current_gx, UniverseState.current_gy, docked_station_id)
		if not dst.is_empty():
			var dstats := UniverseState.get_station_stats(dst)
			if bool(dstats["has_fabricator"]):
				stn_vault = dst.get("vault", {})
				use_station_id = docked_station_id
	var res := UniverseState.craft_fabricator_recipe(recipe_key, stn_vault)
	if bool(res.get("ok", false)):
		var ss: Dictionary = res.get("station_spent", {})
		var sfe := int(ss.get("iron", 0))
		var sti := int(ss.get("titanium", 0))
		var scry := int(ss.get("crystal", 0))
		if use_station_id != "" and (sfe + sti + scry) > 0:
			NetworkClient.transfer_station_resources(UniverseState.current_gx, UniverseState.current_gy, use_station_id, -sfe, -sti, -scry, 0.0, func(_ok: bool, _app: Dictionary) -> void:
				if is_instance_valid(self):
					_refresh_station_ui()
					_refresh_hangar_ui()
			)
		UniverseState.save_profile(true)
		SynthAudio.play("ui_confirm", -5.0)
	else:
		SynthAudio.play("ui_error", -7.0)
	_show_toast(String(res["msg"]))
	_refresh_hangar_ui()
	if station_panel_open:
		_refresh_station_ui()


func _on_pump_carrier_to_ship() -> void:
	if UniverseState.active_ship_class == "carrier" or UniverseState.active_ship_class == "capship":
		var total_moved := 0.0
		for cls_k in ["explorer", "miner", "hauler", "interceptor"]:
			if not UniverseState.is_ship_unlocked(cls_k):
				continue
			var cap_k := float(GameCatalog.SHIPS[cls_k]["fuel_cap"])
			var cur_k := float(UniverseState.ship_fuels.get(cls_k, cap_k))
			var need_k := maxf(0.0, cap_k - cur_k)
			var give := minf(need_k, maxf(0.0, UniverseState.fuel - 5.0))
			if give > 0.1:
				UniverseState.ship_fuels[cls_k] = cur_k + give
				UniverseState.fuel -= give
				if UniverseState.active_ship_class == "carrier":
					UniverseState.carrier_fuel = UniverseState.fuel
				else:
					UniverseState.capship_fuel = UniverseState.fuel
				total_moved += give
		if total_moved > 0.5:
			UniverseState.save_profile(true)
			_show_toast("REFUELED DOCKED FLEET (-%.0f CITADEL FUEL)" % total_moved)
		else:
			_show_toast("DOCKED SHUTTLES FULL (OR CITADEL RESERVE LOW)")
		_refresh_hangar_ui()
		return
	var moved := UniverseState.pump_fuel_carrier_to_ship(999.0)
	if moved > 0.5:
		UniverseState.save_profile(true)
		_show_toast("PUMPED +%.0f FUEL FROM CITADEL CARRIER → SHIP!" % moved)
	else:
		_show_toast("NO FUEL TRANSFERRED (SHIP FULL OR CARRIER RESERVE EMPTY)")
	_refresh_hangar_ui()


func _on_pump_ship_to_carrier() -> void:
	var moved := UniverseState.pump_fuel_ship_to_carrier(999.0, 15.0)
	if moved > 0.5:
		UniverseState.save_profile(true)
		_show_toast("PUMPED +%.0f FUEL FROM SHIP TANKER → CITADEL RESERVE!" % moved)
	else:
		_show_toast("NO SPARE FUEL TO PUMP (KEEPS 15 UNIT RESERVE ON SHIP)")
	_refresh_hangar_ui()


func _on_toggle_progression_mode() -> void:
	if not UniverseState.sandbox_mode and UniverseState.profile_configured:
		SynthAudio.play("ui_error", -6.0)
		_show_toast("MODE LOCKED ON PROGRESSION PROFILES — START A NEW SANDBOX SLOT IN MENU TO TEST SANDBOX!")
		return
	UniverseState.sandbox_mode = not UniverseState.sandbox_mode
	UniverseState.save_profile(true)
	_show_toast("SANDBOX MODE: ALL SHIPS UNLOCKED" if UniverseState.sandbox_mode else "PROGRESSION MODE: FABRICATE HAULER & UPGRADES FROM ORE")
	_refresh_hangar_ui()


func _launch_from_carrier(target_class: String) -> void:
	if UniverseState.active_ship_class != "carrier" and UniverseState.active_ship_class != "capship" and not docked_in_carrier:
		_show_toast("BOARD YOUR CITADEL OR SOVEREIGN CAPSHIP TO LAUNCH SHIPS")
		return
	if not UniverseState.is_ship_unlocked(target_class):
		_show_toast("SHIP LOCKED IN PROGRESSION MODE — FABRICATE OR COMMISSION IT IN HANGAR!")
		return
	var asgn_launch := UniverseState.get_ship_assignment(target_class)
	if asgn_launch.begins_with("station:"):
		SynthAudio.play("ui_error", -6.0)
		_show_toast("%s IS PARKED AT %s — BOARD THAT STATION TO FLY IT!" % [String(GameCatalog.SHIPS.get(target_class, {}).get("name", target_class)).to_upper(), UniverseState.get_ship_location_label(target_class)])
		return
	# If currently piloting the Carrier, park it in live Verlet orbit (or latched to Station Capital Berth!)
	var was_berthed_station := ""
	if UniverseState.active_ship_class == "carrier":
		UniverseState.carrier_fuel = UniverseState.fuel
		UniverseState.carrier_hull = UniverseState.hull
		UniverseState.carrier_deployed = true
		UniverseState.carrier_gx = UniverseState.current_gx
		UniverseState.carrier_gy = UniverseState.current_gy
		UniverseState.carrier_pos = ship_particle.position
		UniverseState.carrier_vel = ship_particle.velocity
		UniverseState.carrier_angle = ship_angle
		# Carrier inherits continuous Verlet Orbit Lock, Lagrange Station-Keep, OR Station Capital Berth!
		carrier_orbit_body_index = orbit_lock_body_index
		carrier_orbit_radius = orbit_lock_radius
		carrier_orbit_dir = orbit_lock_dir
		carrier_lagrange_id = lagrange_lock_id
		carrier_berthed_station_id = ""
		carrier_berthed_module_id = ""
		if docked_station_id != "":
			was_berthed_station = docked_station_id
			carrier_berthed_station_id = docked_station_id
			carrier_berthed_module_id = String(station_dock_node.get("module_id", ""))
			var bst := UniverseState.get_station_by_id(UniverseState.current_gx, UniverseState.current_gy, docked_station_id)
			if not bst.is_empty():
				carrier_lagrange_id = String(bst.get("lagrange_id", ""))
			docked_station_id = ""
			station_dock_phase = ""
			station_dock_t = 0.0
			station_panel_open = false
			station_panel.visible = false
			station_salvage_mode = false
		UniverseState.carrier_orbit_body_index = carrier_orbit_body_index
		UniverseState.carrier_orbit_radius = carrier_orbit_radius
		UniverseState.carrier_orbit_dir = carrier_orbit_dir
		UniverseState.carrier_lagrange_id = carrier_lagrange_id
		UniverseState.carrier_berthed_station_id = carrier_berthed_station_id
		UniverseState.carrier_berthed_module_id = carrier_berthed_module_id
		_clear_orbit_lock()
		carrier_particle = ship_particle.duplicate_particle()
		carrier_angle = ship_angle
		NetworkClient.sync_carrier_orbit(
			UniverseState.carrier_gx,
			UniverseState.carrier_gy,
			carrier_particle.position,
			carrier_particle.velocity,
			carrier_angle
		)
	elif carrier_particle != null:
		UniverseState.deposit_cargo_to_carrier()

	var from_capship := (UniverseState.active_ship_class == "capship")
	if carrier_particle == null and not from_capship:
		_set_hangar_open(false)
		return
	var launch_anchor_pos := ship_particle.position if from_capship else carrier_particle.position
	var launch_anchor_vel := ship_particle.velocity if from_capship else carrier_particle.velocity
	var launch_anchor_ang := ship_angle if from_capship else carrier_angle

	UniverseState.set_active_ship_class(target_class)
	space_combat.sync_for_ship(target_class, true)
	UniverseState.withdraw_starter_kit_from_carrier()
	var spec := UniverseState.get_ship_spec(target_class)

	# Undock via visible Flight-Deck launch glide (or clean bow launch when launching from Sovereign Capship!)
	var forward := Vector2.RIGHT.rotated(launch_anchor_ang)
	var spawn_dist := 64.0 if from_capship else 4.0
	var bay_pos := launch_anchor_pos + forward * spawn_dist
	ship_particle = VerletParticle.new(bay_pos.x, bay_pos.y, launch_anchor_vel.x, launch_anchor_vel.y, float(spec["mass"]))
	ship_particle.acceleration = UniverseGenerator.compute_gravity_at(bodies, ship_particle.position, _sim_time)
	ship_angle = launch_anchor_ang
	if from_capship:
		docked_in_carrier = false
		dock_anim_phase = ""
		dock_anim_t = 0.0
		docked_station_id = ""
		station_dock_phase = ""
		station_panel_open = false
		station_panel.visible = false
	else:
		docked_in_carrier = (carrier_particle != null)
		dock_anim_phase = "exiting" if carrier_particle != null else ""
		dock_anim_t = 0.0
	warp_trail.clear()
	hangar_open = false
	hangar_panel.visible = false
	ship_selector_open = false
	ship_selector_panel.visible = false
	manual_zoom_override = false
	SynthAudio.play("undock_launch", -5.0)
	_add_shake(2.8)
	_spawn_fx_burst(bay_pos, Color(0.32, 1.0, 0.64), 10, 78.0)
	if was_berthed_station != "":
		_show_toast("LAUNCHING %s FROM BERTHED CITADEL FLIGHT DECK!" % String(spec["name"]).to_upper())
	else:
		_show_toast("LAUNCHING %s FROM CITADEL FLIGHT DECK!" % String(spec["name"]).to_upper())


func _take_carrier_helm() -> void:
	if UniverseState.active_ship_class == "carrier":
		_set_hangar_open(false)
		return
	if carrier_particle == null:
		_set_hangar_open(false)
		return

	var moved := UniverseState.deposit_cargo_to_carrier()
	UniverseState.set_active_ship_class("carrier")
	space_combat.sync_for_ship("carrier", true)
	UniverseState.carrier_deployed = false
	ship_particle = carrier_particle.duplicate_particle()
	ship_angle = carrier_angle
	# Resume the Carrier's Station Berth, continuous Verlet Orbit Lock, or Lagrange Station-Keep!
	var resumed_berth := carrier_berthed_station_id
	var resumed_berth_mod := carrier_berthed_module_id
	orbit_lock_body_index = carrier_orbit_body_index
	orbit_lock_radius = carrier_orbit_radius
	orbit_lock_dir = carrier_orbit_dir
	orbit_lock_settled = (orbit_lock_body_index >= 0)
	lagrange_lock_id = carrier_lagrange_id
	lagrange_lock_settled = (lagrange_lock_id != "")
	carrier_orbit_body_index = -1
	carrier_lagrange_id = ""
	carrier_berthed_station_id = ""
	carrier_berthed_module_id = ""
	carrier_particle = null
	docked_in_carrier = false
	dock_anim_phase = ""
	dock_anim_t = 0.0
	if resumed_berth != "":
		var bst := UniverseState.get_station_by_id(UniverseState.current_gx, UniverseState.current_gy, resumed_berth)
		if not bst.is_empty():
			docked_station_id = resumed_berth
			var bspv := _get_station_world_pos_vel(bst)
			if bool(bspv["valid"]):
				station_dock_node = StationRenderer.find_best_dock_node(bst, bspv["pos"], true, UniverseState.get_universal_time(), ship_particle.position, resumed_berth_mod)
			station_dock_phase = "docked"
			station_dock_t = 1.0
			station_panel_open = true
			station_panel.visible = true
			lagrange_lock_id = ""
			lagrange_lock_settled = false
			_refresh_station_ui()
	sync_orbital_state_to_universe()
	warp_trail.clear()
	_set_hangar_open(false)
	if docked_station_id != "":
		_show_toast("AT BERTHED CITADEL HELM%s — [F / ESC] UNDOCK FROM STATION" % ((" (+%d ORE STORED)" % moved) if moved > 0 else ""))
	elif moved > 0:
		_show_toast("AT CITADEL CARRIER HELM (+%d ORE STORED IN VAULT)" % moved)
	else:
		_show_toast("AT CITADEL CARRIER HELM — FLY TO A PLANET ORBIT OR HYPER-WARP [M]")


func _unhandled_input(event: InputEvent) -> void:
	InputBindings.track_input_device(event)
	if InputBindings.global_modal_open:
		return
	if ascent_active:
		# Hard control lock while off-world ascent burn completes!
		get_viewport().set_input_as_handled()
		return
	if landing_picker_open:
		if event.is_action_pressed("ui_back"):
			_set_landing_picker_open(false)
		elif event is InputEventKey and event.pressed and not event.echo:
			var lke := event as InputEventKey
			if lke.keycode == KEY_ENTER or lke.keycode == KEY_KP_ENTER:
				_confirm_land_at_zone(landing_picker_selected_id)
			elif lke.keycode >= KEY_1 and lke.keycode <= KEY_9:
				var idx := lke.keycode - KEY_1
				if idx >= 0 and idx < landing_picker_zones.size():
					_confirm_land_at_zone(String(landing_picker_zones[idx]["id"]))
		elif InputBindings.using_gamepad and not landing_picker_zones.is_empty():
			if event.is_action_pressed("interact"):
				_confirm_land_at_zone(landing_picker_selected_id)
			elif event.is_action_pressed("cycle_target_prev") or event.is_action_pressed("zoom_in"):
				var cur_i := 0
				for zi in range(landing_picker_zones.size()):
					if String(landing_picker_zones[zi]["id"]) == landing_picker_selected_id:
						cur_i = zi
						break
				var nxt_i := posmod(cur_i - 1, landing_picker_zones.size())
				landing_picker_selected_id = String(landing_picker_zones[nxt_i]["id"])
				SynthAudio.play("ui_click", -9.0)
				_refresh_landing_picker_ui()
			elif event.is_action_pressed("cycle_target_next") or event.is_action_pressed("zoom_out"):
				var cur_i := 0
				for zi in range(landing_picker_zones.size()):
					if String(landing_picker_zones[zi]["id"]) == landing_picker_selected_id:
						cur_i = zi
						break
				var nxt_i := posmod(cur_i + 1, landing_picker_zones.size())
				landing_picker_selected_id = String(landing_picker_zones[nxt_i]["id"])
				SynthAudio.play("ui_click", -9.0)
				_refresh_landing_picker_ui()
		return

	if capship_panel_open:
		if event.is_action_pressed("ui_back"):
			_set_capship_panel_open(false)
		return

	if security_panel_open:
		if event.is_action_pressed("ui_back"):
			_set_security_panel_open(false)
		return

	if trade_panel_open:
		if event.is_action_pressed("ui_back"):
			_set_trade_panel_open(false)
		return

	if logistics_panel_open:
		if event.is_action_pressed("ui_back"):
			_set_logistics_panel_open(false)
		return

	if ship_selector_open:
		if event.is_action_pressed("ui_back") or (event is InputEventKey and event.pressed and not event.echo and (event as InputEventKey).keycode == KEY_U):
			_set_ship_selector_open(false)
		elif event is InputEventKey and event.pressed and not event.echo:
			var ske := event as InputEventKey
			if ske.keycode >= KEY_1 and ske.keycode <= KEY_9:
				var hk_str := str(ske.keycode - KEY_0)
				for cls_k in GameCatalog.SHIP_ORDER:
					if cls_k != "carrier" and cls_k != "capship" and String(GameCatalog.SHIPS[cls_k].get("hotkey", "")) == hk_str:
						_launch_from_carrier(cls_k)
						break
		return

	if hangar_open:
		if event.is_action_pressed("ui_back") or event.is_action_pressed("hangar"):
			_set_hangar_open(false)
		elif InputBindings.using_gamepad and event.is_action_pressed("interact"):
			_set_ship_selector_open(true)
		elif event is InputEventKey and event.pressed and not event.echo:
			var ke := event as InputEventKey
			if ke.keycode == KEY_U or ke.keycode == KEY_SPACE:
				_set_ship_selector_open(true)
			elif ke.keycode == KEY_5:
				_take_carrier_helm()
			elif ke.keycode == KEY_F or ke.keycode == KEY_R:
				if not btn_pump_to_ship.disabled:
					_on_pump_carrier_to_ship()
			elif ke.keycode == KEY_T:
				if not btn_pump_to_carrier.disabled:
					_on_pump_ship_to_carrier()
			elif ke.keycode >= KEY_1 and ke.keycode <= KEY_9:
				var hk_str := str(ke.keycode - KEY_0)
				for cls_k in GameCatalog.SHIP_ORDER:
					if cls_k != "carrier" and cls_k != "capship" and String(GameCatalog.SHIPS[cls_k].get("hotkey", "")) == hk_str:
						_launch_from_carrier(cls_k)
						break
		return

	if station_panel_open:
		if event is InputEventMouseButton:
			var smb := event as InputEventMouseButton
			if smb.button_index == MOUSE_BUTTON_WHEEL_UP and smb.pressed:
				target_zoom = clampf(target_zoom * 1.18, 0.14, max_zoom)
				manual_zoom_override = true
			elif smb.button_index == MOUSE_BUTTON_WHEEL_DOWN and smb.pressed:
				target_zoom = clampf(target_zoom / 1.18, 0.14, max_zoom)
				manual_zoom_override = true
			elif smb.button_index == MOUSE_BUTTON_MIDDLE or smb.button_index == MOUSE_BUTTON_RIGHT:
				if smb.pressed:
					station_pan_dragging = true
					station_drag_start = smb.position
					station_drag_last = smb.position
				else:
					var was_short_rmb := (smb.button_index == MOUSE_BUTTON_RIGHT and smb.position.distance_to(station_drag_start) <= 6.0)
					station_pan_dragging = false
					if was_short_rmb:
						if station_salvage_mode:
							station_salvage_mode = false
							_refresh_station_ui()
						elif station_build_mode:
							_set_station_build_mode(false)
			elif smb.button_index == MOUSE_BUTTON_LEFT:
				if smb.pressed:
					station_lmb_down = true
					station_lmb_dragged = false
					station_drag_start = smb.position
					station_drag_last = smb.position
				else:
					if station_lmb_down and not station_lmb_dragged and station_build_mode:
						_handle_station_world_click(get_global_mouse_position())
					station_lmb_down = false
					station_lmb_dragged = false
		elif event is InputEventMouseMotion:
			var smm := event as InputEventMouseMotion
			if station_pan_dragging:
				var d_scr := smm.position - station_drag_last
				station_drag_last = smm.position
				station_cam_offset -= d_scr / maxf(camera.zoom.x, 0.10)
			elif station_lmb_down:
				if not station_lmb_dragged and smm.position.distance_to(station_drag_start) > 6.0:
					station_lmb_dragged = true
				if station_lmb_dragged:
					var d_scr := smm.position - station_drag_last
					station_drag_last = smm.position
					station_cam_offset -= d_scr / maxf(camera.zoom.x, 0.10)
		elif event.is_action_pressed("ui_back"):
			if station_salvage_mode:
				station_salvage_mode = false
				_refresh_station_ui()
			elif station_build_mode:
				_set_station_build_mode(false)
			else:
				_undock_from_station()
		elif event.is_action_pressed("zoom_in"):
			target_zoom = clampf(target_zoom * 1.18, 0.14, max_zoom)
			manual_zoom_override = true
		elif event.is_action_pressed("zoom_out"):
			target_zoom = clampf(target_zoom / 1.18, 0.14, max_zoom)
			manual_zoom_override = true
		elif event.is_action_pressed("recenter_cam"):
			_recenter_station_camera()
		elif event.is_action_pressed("salvage_mode"):
			_on_station_toggle_salvage()
		elif station_build_mode and (event.is_action_pressed("cycle_target_prev") or event.is_action_pressed("cycle_target_next")):
			var dir := 1 if event.is_action_pressed("cycle_target_next") else -1
			_cycle_station_build_module(dir)
		elif InputBindings.using_gamepad and event.is_action_pressed("hangar"):
			_set_station_build_mode(not station_build_mode)
		elif InputBindings.using_gamepad and event.is_action_pressed("interact"):
			if station_build_mode:
				_handle_station_world_click(camera.position)
			else:
				_on_station_board_interior()
		elif event is InputEventKey and event.pressed and not event.echo:
			var ske := event as InputEventKey
			if ske.keycode == KEY_F:
				_undock_from_station()
			elif ske.keycode == KEY_B:
				_set_station_build_mode(not station_build_mode)
			elif ske.keycode == KEY_H and UniverseState.active_ship_class == "carrier":
				_on_station_open_hangar()
			elif ske.keycode == KEY_I:
				_on_station_board_interior()
		return

	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			target_zoom = clampf(target_zoom * 1.22, min_zoom, max_zoom)
			manual_zoom_override = true
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			target_zoom = clampf(target_zoom / 1.22, min_zoom, max_zoom)
			manual_zoom_override = true
		elif mb.button_index == MOUSE_BUTTON_MIDDLE:
			mmb_dragging = mb.pressed
			drag_last_screen = mb.position
			if mb.pressed:
				camera_free_pan = true
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				lmb_down = true
				lmb_dragging = false
				drag_start_screen = mb.position
				drag_last_screen = mb.position
				if descent_active and _try_select_descent_rim_lz(get_global_mouse_position()):
					lmb_down = false
					return
				if mb.double_click:
					_select_nav_target_at(get_global_mouse_position())
					if nav_target_type != "":
						_set_autopilot(true)
			else:
				if lmb_down and not lmb_dragging:
					_select_nav_target_at(get_global_mouse_position())
				lmb_down = false
				lmb_dragging = false
		elif mb.button_index == MOUSE_BUTTON_RIGHT:
			if mb.pressed:
				_begin_blink_charge()
			elif charging_blink:
				_release_blink_warp()

	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if mmb_dragging:
			var d_scr := mm.position - drag_last_screen
			drag_last_screen = mm.position
			camera.position -= d_scr / maxf(camera.zoom.x, 0.05)
			camera_free_pan = true
		elif lmb_down:
			if not lmb_dragging and mm.position.distance_to(drag_start_screen) > 7.0:
				lmb_dragging = true
				camera_free_pan = true
			if lmb_dragging:
				var d_scr := mm.position - drag_last_screen
				drag_last_screen = mm.position
				camera.position -= d_scr / maxf(camera.zoom.x, 0.05)

	elif event.is_action_pressed("galaxy_map"):
		if descent_active and InputBindings.using_gamepad:
			_exit_orbital_descent("ORBITAL DESCENT ABORTED — FREE FLIGHT")
		else:
			_open_galaxy_action()
	elif event.is_action_pressed("deploy_beacon"):
		_deploy_warp_beacon()
	elif event.is_action_pressed("hangar"):
		_try_open_hangar()
	elif event.is_action_pressed("interact") and InputBindings.using_gamepad:
		if descent_active:
			_toggle_agc_pdi_burn()
		elif _has_space_interact_target():
			_try_dock_or_land()
		else:
			_select_nav_target_at(get_global_mouse_position())
	elif event.is_action_pressed("mine") and not InputBindings.using_gamepad:
		if not descent_active and _has_space_interact_target():
			_try_dock_or_land()
	elif event.is_action_pressed("cycle_target_prev"):
		if descent_active:
			_cycle_descent_target_lz(-1)
		elif InputBindings.using_gamepad and Input.is_action_pressed("fine_control"):
			_toggle_tow_cable_action()
		else:
			_cycle_nav_target(-1)
	elif event.is_action_pressed("cycle_target_next"):
		if descent_active:
			_cycle_descent_target_lz(1)
		elif InputBindings.using_gamepad and Input.is_action_pressed("fine_control"):
			_cycle_ship_weapon_action()
		else:
			_cycle_nav_target(1)
	elif event.is_action_pressed("recenter_cam"):
		if descent_active and InputBindings.using_gamepad:
			_toggle_agc_pdi_burn()
		elif camera_free_pan or not InputBindings.using_gamepad:
			_recenter_camera_action()
		else:
			_toggle_autopilot_action()
	elif event.is_action_pressed("autopilot"):
		if descent_active:
			_toggle_agc_pdi_burn()
		else:
			_toggle_autopilot_action()
	elif event.is_action_pressed("toggle_auto_zoom"):
		precision_zoom_enabled = not precision_zoom_enabled
		manual_zoom_override = false
		_show_toast("AUTO-ZOOM: %s" % ("ON" if precision_zoom_enabled else "OFF"))
	elif event.is_action_pressed("toggle_lagrange"):
		_cycle_lagrange_overlay()
	elif event.is_action_pressed("orbit_lock"):
		if descent_active:
			_circularize_descent_orbit()
		else:
			_toggle_orbit_or_lagrange_action()
	elif event.is_action_pressed("toggle_supercruise"):
		if not descent_active:
			_toggle_supercruise_action()
	elif event.is_action_pressed("ui_back"):
		var is_pad_b := (event is InputEventJoypadButton and (event as InputEventJoypadButton).button_index == JOY_BUTTON_B)
		if is_pad_b:
			# Dedicated Gamepad Apollo Descent abort chord: [LT] + [B] (plain [B] stays Retrograde SAS brake!)
			if descent_active and Input.is_action_pressed("fine_control"):
				_exit_orbital_descent("ORBITAL DESCENT ABORTED — FREE FLIGHT")
		elif descent_active:
			_exit_orbital_descent("ORBITAL DESCENT ABORTED — FREE FLIGHT")
		elif supercruise_active:
			_set_supercruise(false, "SUPERCRUISE DISENGAGED")
		elif orbit_lock_body_index >= 0 or lagrange_lock_id != "":
			_clear_orbit_lock()
			_show_toast("HOLD RELEASED")
		elif autopilot_active:
			_set_autopilot(false)
			_show_toast("AUTO-PATH CANCELLED")
		elif nav_target_type != "":
			_clear_nav_target()
			_show_toast("NAV TARGET CLEARED")
		elif camera_free_pan:
			camera_free_pan = false
			_show_toast("CAMERA LOCKED TO SHIP")
	elif event.is_action_pressed("zoom_out"):
		if InputBindings.using_gamepad and Input.is_action_pressed("fine_control") and _can_board_capship_decks():
			_board_capital_ship_decks()
		else:
			target_zoom = clampf(target_zoom / 1.28, min_zoom, max_zoom)
			manual_zoom_override = true
	elif event.is_action_pressed("zoom_in"):
		if InputBindings.using_gamepad and Input.is_action_pressed("fine_control") and UniverseState.active_ship_class == "carrier":
			_toggle_citadel_lightbar()
		else:
			target_zoom = clampf(target_zoom * 1.28, min_zoom, max_zoom)
			manual_zoom_override = true
	elif event.is_action_pressed("blink_warp"):
		_begin_blink_charge()
	elif event.is_action_released("blink_warp") and charging_blink:
		_release_blink_warp()
	elif event.is_action_pressed("cycle_weapon"):
		_cycle_ship_weapon_action()
	elif event.is_action_pressed("tow_cable"):
		_toggle_tow_cable_action()
	elif event.is_action_pressed("fire_weapon"):
		_fire_ship_weapon_once()
	elif event.is_action_pressed("toggle_lightbar") and UniverseState.active_ship_class == "carrier":
		_toggle_citadel_lightbar()
	elif event.is_action_pressed("board_interior") and _can_board_capship_decks():
		_board_capital_ship_decks()


func _open_galaxy_action() -> void:
	_save_carrier_before_leave()
	open_galaxy_map.emit()


func _recenter_camera_action() -> void:
	camera_free_pan = false
	manual_zoom_override = false
	_show_toast("CAMERA LOCKED TO SHIP")


func _cycle_lagrange_overlay() -> void:
	lagrange_view_mode = (lagrange_view_mode + 2) % 3
	var lm_names := ["OFF", "NEAR", "ALL"]
	_show_toast("LAGRANGE OVERLAY: %s" % lm_names[lagrange_view_mode])


func _is_coop_sector_active() -> bool:
	return NetworkClient.ws_connected and not NetworkClient.room_peers.is_empty()


func _toggle_orbit_or_lagrange_action() -> void:
	if orbit_lock_body_index >= 0 or lagrange_lock_id != "":
		_clear_orbit_lock()
		_show_toast("HOLD RELEASED — COASTING")
	else:
		_engage_orbit_or_lagrange_lock()


func _toggle_autopilot_action() -> void:
	if autopilot_active:
		_set_autopilot(false)
		_show_toast("AUTO-PATH CANCELLED")
	elif nav_target_type != "":
		_clear_orbit_lock()
		_set_autopilot(true)
	else:
		_show_toast("CLICK ANY TARGET FIRST, THEN AUTO-PATH [G]")


func _clear_nav_target() -> void:
	nav_target_type = ""
	nav_target_index = -1
	nav_target_id = ""
	nav_target_label = ""
	autopilot_active = false


func _clear_orbit_lock() -> void:
	orbit_lock_body_index = -1
	orbit_lock_radius = 0.0
	orbit_lock_settled = false
	orbit_lock_rcs_active = false
	lagrange_lock_id = ""
	lagrange_lock_settled = false


func _engage_orbit_or_lagrange_lock() -> void:
	# Priority 1: If targeting a Lagrange point within reasonable range, engage Lagrange Station-Keep!
	if nav_target_type == "lagrange":
		var nav_lp := _find_lagrange_by_id(nav_target_id)
		if not nav_lp.is_empty():
			var d_lp := ship_particle.position.distance_to(UniverseGenerator.get_lagrange_position(nav_lp, _sim_time))
			if d_lp <= 1650.0:
				_engage_lagrange_lock(String(nav_lp["id"]))
				return
	# Priority 2: If already near any Lagrange point, lock onto the closest one!
	var best_lp_id := ""
	var best_lp_dist := 280.0
	for lp in lagrange_points:
		var d := ship_particle.position.distance_to(UniverseGenerator.get_lagrange_position(lp, _sim_time))
		if d < best_lp_dist:
			best_lp_dist = d
			best_lp_id = String(lp["id"])
	if best_lp_id != "":
		_engage_lagrange_lock(best_lp_id)
		return
	# Fallback: standard planetary / solar Orbit Lock
	_engage_orbit_lock()


func _engage_lagrange_lock(lp_id: String, already_settled: bool = false) -> void:
	var lp := _find_lagrange_by_id(lp_id)
	if lp.is_empty():
		return
	_clear_orbit_lock()
	lagrange_lock_id = lp_id
	lagrange_lock_settled = already_settled
	autopilot_active = false
	_show_toast("LAGRANGE STATION-KEEP → %s (%s)" % [String(lp["label"]).to_upper(), String(lp["role"]).to_upper()])


func _engage_orbit_lock(preferred_body_idx: int = -1, preferred_radius: float = -1.0) -> void:
	var target_idx := preferred_body_idx
	if target_idx < 0:
		# Prefer locked Nav Target body if we're reasonably close to it
		if nav_target_type == "body" and nav_target_index >= 0 and nav_target_index < bodies.size():
			var nb: Dictionary = bodies[nav_target_index]
			var nb_pos := UniverseGenerator.get_body_position(bodies, nav_target_index, _sim_time)
			var max_lock_dist := maxf(float(nb["radius"]) * 9.5, 900.0) if nav_target_index > 0 else float(nb["scoop_radius"]) * 4.5
			if ship_particle.position.distance_to(nb_pos) <= max_lock_dist:
				target_idx = nav_target_index
		# Otherwise pick nearest planet/moon within gravitational influence, or fall back to central Star
		if target_idx < 0:
			var best_d := 999999.0
			for i in range(1, bodies.size()):
				var b: Dictionary = bodies[i]
				var cand_pos := UniverseGenerator.get_body_position(bodies, i, _sim_time)
				var d := ship_particle.position.distance_to(cand_pos)
				var influence := maxf(float(b["radius"]) * 7.5, 520.0)
				if d < influence and d < best_d:
					best_d = d
					target_idx = i
			if target_idx < 0:
				target_idx = 0

	var body: Dictionary = bodies[target_idx]
	var b_pos := UniverseGenerator.get_body_position(bodies, target_idx, _sim_time)
	var b_vel := UniverseGenerator.get_body_velocity(bodies, target_idx, _sim_time)
	var rel_pos := ship_particle.position - b_pos
	var rel_vel := ship_particle.velocity - b_vel
	var b_r: float = float(body["radius"])

	var min_safe_r := b_r * 1.65 if target_idx == 0 else b_r * 1.75
	var max_safe_r := b_r * 16.0 if target_idx == 0 else maxf(b_r * 6.5, 480.0)
	var lock_r := preferred_radius if preferred_radius > 0.0 else clampf(rel_pos.length(), min_safe_r, max_safe_r)

	# Preserve the ship's natural orbital handedness (CCW vs CW) via 2D cross product
	var cross_z := rel_pos.x * rel_vel.y - rel_pos.y * rel_vel.x
	orbit_lock_dir = -1.0 if cross_z < -1.0 else 1.0
	orbit_lock_body_index = target_idx
	orbit_lock_radius = lock_r
	orbit_lock_settled = false
	autopilot_active = false
	_show_toast("VERLET ORBIT LOCK → %s (ALT %.0fm) — CIRCULARIZING!" % [String(body["name"]).to_upper(), lock_r - b_r])


func _set_autopilot(enabled: bool) -> void:
	if not enabled:
		autopilot_active = false
		return
	if nav_target_type == "":
		return
	if UniverseState.fuel <= 0.1:
		_show_toast("CANNOT ENGAGE AUTO-PATH — NO FUEL!")
		return
	autopilot_active = true
	_show_toast("AUTO-PATH ENGAGED → %s ([WASD] OR [G] TO CANCEL)" % nav_target_label.to_upper())


func _cycle_nav_target(dir: int) -> void:
	# Steam Deck / Gamepad & Keyboard quick nav-target cycler (Stations -> Citadel -> Wrecks -> Planets/Moons -> Star)
	var items: Array[Dictionary] = []
	for st in UniverseState.get_system_stations(UniverseState.current_gx, UniverseState.current_gy):
		var spv := _get_station_world_pos_vel(st)
		if bool(spv["valid"]):
			items.append({"type": "station", "id": String(st.get("id", "")), "index": -1, "label": String(st.get("name", "Station"))})
	if carrier_particle != null and UniverseState.active_ship_class != "carrier":
		items.append({"type": "carrier", "id": "", "index": -1, "label": "Citadel Carrier"})
	for wi in range(salvage_wrecks.size()):
		if not bool(salvage_wrecks[wi].get("claimed", false)):
			items.append({"type": "wreck", "id": "", "index": wi, "label": "SOS: %s" % String(salvage_wrecks[wi].get("name", "Wreck"))})
	for bi in range(1, bodies.size()):
		items.append({"type": "body", "id": "", "index": bi, "label": String(bodies[bi].get("name", "Body"))})
	if not bodies.is_empty():
		items.append({"type": "body", "id": "", "index": 0, "label": String(bodies[0].get("name", "Star"))})
	if items.is_empty():
		return
	var cur := -1
	for i in range(items.size()):
		var it: Dictionary = items[i]
		if String(it["type"]) == nav_target_type and String(it["id"]) == nav_target_id and int(it["index"]) == nav_target_index:
			cur = i
			break
	var nxt := (0 if dir >= 0 else items.size() - 1) if cur < 0 else posmod(cur + dir, items.size())
	var pick: Dictionary = items[nxt]
	nav_target_type = String(pick["type"])
	nav_target_id = String(pick["id"])
	nav_target_index = int(pick["index"])
	nav_target_label = String(pick["label"])
	SynthAudio.play("ui_click", -8.0)
	_show_toast("NAV TARGET: %s — [L3 / G] AUTO-PATH" % nav_target_label.to_upper())


func _cycle_station_build_module(dir: int) -> void:
	var order: Array = GameCatalog.STATION_MODULE_ORDER
	if order.is_empty():
		return
	var idx := order.find(station_selected_module)
	var nxt := 0 if idx < 0 else posmod(idx + dir, order.size())
	station_salvage_mode = false
	station_selected_module = String(order[nxt])
	SynthAudio.play("ui_click", -8.0)
	_refresh_station_ui()


func _select_nav_target_at(world_pos: Vector2) -> void:
	var click_pad := clampf(26.0 / maxf(camera.zoom.x, min_zoom), 22.0, 320.0)

	# 0. Check Modular Lagrange Space Stations first!
	for st in UniverseState.get_system_stations(UniverseState.current_gx, UniverseState.current_gy):
		var spv := _get_station_world_pos_vel(st)
		if bool(spv["valid"]):
			var st_r := StationRenderer.get_station_radius(st) + click_pad
			if world_pos.distance_to(spv["pos"]) <= st_r:
				nav_target_type = "station"
				nav_target_id = String(st.get("id", ""))
				nav_target_index = -1
				nav_target_label = String(st.get("name", "Station"))
				_show_toast("NAV TARGET: %s — PRESS [G] OR DOUBLE-CLICK FOR AUTO-PATH" % nav_target_label.to_upper())
				return

	# 1. Check parked Citadel Carrier first
	if carrier_particle != null and world_pos.distance_to(carrier_particle.position) <= maxf(54.0, click_pad):
		nav_target_type = "carrier"
		nav_target_index = -1
		nav_target_label = "Citadel Carrier"
		_show_toast("NAV TARGET: CITADEL CARRIER — PRESS [G] OR DOUBLE-CLICK FOR AUTO-PATH")
		return

	# 2. Check planets, moons, and central star
	for i in range(bodies.size() - 1, -1, -1):
		var b: Dictionary = bodies[i]
		var b_phys := UniverseGenerator.get_body_position(bodies, i, _sim_time)
		var b_pos := b_phys + PlanetVisualLayerScript.compute_parallax_offset(b, b_phys, camera.position, camera.zoom.x)
		var pick_r := float(b["radius"]) + click_pad
		if world_pos.distance_to(b_pos) <= pick_r:
			nav_target_type = "body"
			nav_target_index = i
			nav_target_label = String(b["name"])
			var mode_hint := "ORBIT" if (i == 0 or UniverseState.active_ship_class == "carrier" or not bool(b["landable"])) else "APPROACH"
			_show_toast("NAV TARGET: %s (%s) — PRESS [G] OR DOUBLE-CLICK FOR AUTO-PATH" % [nav_target_label.to_upper(), mode_hint])
			return

	# 3. Check live Drifting Salvage Wrecks
	for w in salvage_wrecks:
		if bool(w.get("claimed", false)):
			continue
		var wpos := _get_wreck_position(w)
		if world_pos.distance_to(wpos) <= maxf(34.0, click_pad * 0.9):
			nav_target_type = "wreck"
			nav_target_id = String(w.get("id", ""))
			nav_target_label = "SOS: %s" % String(w.get("name", "Wreck"))
			_show_toast("NAV TARGET: %s — PRESS [G] FOR AUTO-PATH & [F] TO SALVAGE" % nav_target_label.to_upper())
			return

	# 3.5 Check visible Physicalized Lagrange Points (L1/L2/L4/L5)
	for lp in lagrange_points:
		if not _is_lagrange_visible(lp):
			continue
		var lpos := UniverseGenerator.get_lagrange_position(lp, _sim_time)
		if world_pos.distance_to(lpos) <= maxf(28.0, click_pad * 0.85):
			nav_target_type = "lagrange"
			nav_target_id = String(lp["id"])
			nav_target_label = String(lp["label"])
			_show_toast("NAV TARGET: %s (%s) — [G] AUTO-PATH | [O] STATION-KEEP" % [nav_target_label.to_upper(), String(lp["role"]).to_upper()])
			return

	# 4. Check live orbiting Warp Beacons
	for b_ent in beacon_entities:
		var bp: VerletParticle = b_ent["particle"]
		if world_pos.distance_to(bp.position) <= maxf(24.0, click_pad * 0.75):
			nav_target_type = "beacon"
			nav_target_id = String(b_ent["id"])
			nav_target_label = String(b_ent["name"])
			_show_toast("NAV TARGET: BEACON %s — PRESS [G] FOR AUTO-PATH" % nav_target_label.to_upper())
			return

	# 4. Otherwise set a custom Waypoint in space
	nav_target_type = "point"
	nav_waypoint_pos = world_pos
	nav_target_label = "Waypoint (%.0f, %.0f)" % [world_pos.x, world_pos.y]
	_show_toast("NAV WAYPOINT SET — PRESS [G] OR DOUBLE-CLICK TO FLY THERE")


func sync_orbital_state_to_universe() -> void:
	if ship_particle != null:
		UniverseState.saved_ship_valid = true
		UniverseState.saved_ship_gx = UniverseState.current_gx
		UniverseState.saved_ship_gy = UniverseState.current_gy
		UniverseState.saved_ship_pos = ship_particle.position
		UniverseState.saved_ship_vel = ship_particle.velocity
		UniverseState.saved_ship_angle = ship_angle
		UniverseState.saved_orbit_lock_body_index = orbit_lock_body_index
		UniverseState.saved_orbit_lock_radius = orbit_lock_radius
		UniverseState.saved_orbit_lock_dir = orbit_lock_dir
		UniverseState.saved_lagrange_lock_id = lagrange_lock_id
	if UniverseState.active_ship_class == "carrier" and ship_particle != null:
		UniverseState.carrier_fuel = UniverseState.fuel
		UniverseState.carrier_hull = UniverseState.hull
		UniverseState.carrier_gx = UniverseState.current_gx
		UniverseState.carrier_gy = UniverseState.current_gy
		UniverseState.carrier_pos = ship_particle.position
		UniverseState.carrier_vel = ship_particle.velocity
		UniverseState.carrier_angle = ship_angle
		UniverseState.carrier_orbit_body_index = orbit_lock_body_index
		UniverseState.carrier_orbit_radius = orbit_lock_radius
		UniverseState.carrier_orbit_dir = orbit_lock_dir
		UniverseState.carrier_lagrange_id = lagrange_lock_id
		UniverseState.carrier_berthed_station_id = docked_station_id if station_dock_phase == "docked" else ""
		UniverseState.carrier_berthed_module_id = String(station_dock_node.get("module_id", "")) if station_dock_phase == "docked" else ""
	elif carrier_particle != null:
		UniverseState.carrier_pos = carrier_particle.position
		UniverseState.carrier_vel = carrier_particle.velocity
		UniverseState.carrier_angle = carrier_angle
		UniverseState.carrier_orbit_body_index = carrier_orbit_body_index
		UniverseState.carrier_orbit_radius = carrier_orbit_radius
		UniverseState.carrier_orbit_dir = carrier_orbit_dir
		UniverseState.carrier_lagrange_id = carrier_lagrange_id
		UniverseState.carrier_berthed_station_id = carrier_berthed_station_id
		UniverseState.carrier_berthed_module_id = carrier_berthed_module_id


func _save_carrier_before_leave() -> void:
	sync_orbital_state_to_universe()


func _try_open_hangar() -> void:
	if UniverseState.active_ship_class == "carrier" or UniverseState.active_ship_class == "capship":
		_set_hangar_open(true)
		return
	if near_carrier_dock:
		_dock_with_carrier()
		return
	if carrier_particle != null:
		_show_toast("FLY INTO YOUR CITADEL CARRIER'S CYAN DOCKING RING TO OPEN HANGAR")
	else:
		_show_toast("YOUR CARRIER IS PARKED IN SECTOR (%d, %d)" % [UniverseState.carrier_gx, UniverseState.carrier_gy])


func _dock_with_carrier() -> void:
	if dock_anim_phase == "entering" or dock_anim_phase == "exiting":
		return
	if carrier_rel_speed > dock_max_rel_speed:
		_show_toast("TOO FAST TO DOCK WITH CARRIER (%.0f m/s — HOLD [R] TO MATCH SPEED)" % carrier_rel_speed)
		return
	# Begin animated Flight-Deck approach & bay-door glide!
	docked_in_carrier = true
	dock_anim_phase = "entering"
	dock_anim_t = 0.0
	autopilot_active = false
	_clear_orbit_lock()
	if carrier_particle != null:
		var world_off := ship_particle.position - carrier_particle.position
		dock_anim_local_start = world_off.rotated(-carrier_angle)
		dock_anim_angle_start = ship_angle
	dock_anim_pending_ore = UniverseState.deposit_cargo_to_carrier()
	UniverseState.heat = 0.0
	UniverseState.save_active_ship_vitals()
	if dock_anim_pending_ore > 0:
		UniverseState.save_profile(true)
	SynthAudio.play("dock_lock", -5.0)
	_add_shake(2.4)
	if carrier_particle != null:
		_spawn_fx_burst(carrier_particle.position + Vector2.RIGHT.rotated(carrier_angle) * 14.0, Color(0.32, 0.92, 1.0), 10, 68.0)
	_show_toast("DOCKING CLAMPS LOCKED — GLIDING INTO CITADEL BAY...")


func _try_orbital_refuel() -> void:
	if refinery_collecting_in_flight:
		return
	if nearest_refinery_body_index <= 0 or nearest_refinery_body_index >= bodies.size():
		_show_toast("ORBIT A PLANET WITH A POWERED FUEL REFINERY TO REFUEL IN ORBIT")
		return
	var need_fuel := maxf(0.0, UniverseState.max_fuel - UniverseState.fuel)
	if need_fuel < 0.5:
		_show_toast("FUEL TANKS ALREADY FULL (%.0f/%.0f)" % [UniverseState.fuel, UniverseState.max_fuel])
		return
	var target_bi := nearest_refinery_body_index
	var target_name := String(bodies[target_bi]["name"]).to_upper()
	refinery_collecting_in_flight = true
	NetworkClient.collect_outpost(
		UniverseState.current_gx,
		UniverseState.current_gy,
		target_bi,
		0,
		need_fuel,
		func(_got_ore: int, got_fuel: float) -> void:
			if not is_instance_valid(self):
				return
			refinery_collecting_in_flight = false
			if got_fuel >= 0.5:
				UniverseState.fuel = minf(UniverseState.max_fuel, UniverseState.fuel + got_fuel)
				UniverseState.save_active_ship_vitals()
				UniverseState.mark_dirty()
				refuel_beam_body_index = target_bi
				refuel_beam_timer = GameCatalog.ft("refuel_beam_sec", 2.2)
				SynthAudio.play("refuel_chime", -5.0)
				_spawn_fx_burst(ship_particle.position, Color(0.32, 1.0, 0.64), 12, 72.0, "+%.0f FUEL" % got_fuel)
				_show_toast("ORBITAL REFINERY LINK: +%.0f FUEL FROM %s (%.0f/%.0f)" % [got_fuel, target_name, UniverseState.fuel, UniverseState.max_fuel])
			else:
				_show_toast("%s REFINERY TANKS EMPTY" % target_name)
	)


func _should_prefer_carrier_over_station() -> bool:
	if not near_carrier_dock or carrier_particle == null or UniverseState.active_ship_class == "carrier" or UniverseState.active_ship_class == "capship" or ship_particle == null:
		return false
	if nearest_station_id == "":
		return true
	var st := UniverseState.get_station_by_id(UniverseState.current_gx, UniverseState.current_gy, nearest_station_id)
	if st.is_empty():
		return true
	var spv := _get_station_world_pos_vel(st)
	if not bool(spv["valid"]):
		return true
	var dnode := StationRenderer.find_best_dock_node(st, spv["pos"], false, UniverseState.get_universal_time(), ship_particle.position, "", false)
	var st_dock_pos: Vector2 = dnode.get("bay_pos", spv["pos"])
	var d_car := ship_particle.position.distance_to(carrier_particle.position)
	var d_stn := ship_particle.position.distance_to(st_dock_pos)
	return d_car <= d_stn + 14.0


func _should_prefer_planet_over_station() -> bool:
	if nearest_landable_index <= 0 or nearest_station_id == "" or ship_particle == null:
		return false
	var spec := UniverseState.get_ship_spec()
	if not bool(spec.get("can_land", false)):
		return false
	var st := UniverseState.get_station_by_id(UniverseState.current_gx, UniverseState.current_gy, nearest_station_id)
	if st.is_empty():
		return true
	var spv := _get_station_world_pos_vel(st)
	if not bool(spv["valid"]):
		return true
	var dnode := StationRenderer.find_best_dock_node(st, spv["pos"], UniverseState.active_ship_class == "carrier", UniverseState.get_universal_time(), ship_particle.position, "", UniverseState.active_ship_class == "capship")
	var st_dock_pos: Vector2 = dnode.get("bay_pos", spv["pos"])
	var d_stn := ship_particle.position.distance_to(st_dock_pos)
	var b: Dictionary = bodies[nearest_landable_index]
	var b_pos := UniverseGenerator.get_body_position(bodies, nearest_landable_index, _sim_time)
	var d_planet := maxf(0.0, ship_particle.position.distance_to(b_pos) - float(b["radius"]))
	return d_planet <= d_stn + 10.0


func _has_space_interact_target() -> bool:
	if nearest_wreck_index >= 0 and nearest_wreck_index < salvage_wrecks.size():
		return true
	if nearest_station_id != "" and station_dock_phase == "":
		return true
	if near_carrier_dock and UniverseState.active_ship_class != "carrier" and UniverseState.active_ship_class != "capship":
		return true
	var spec := UniverseState.get_ship_spec()
	if nearest_landable_index > 0 and bool(spec["can_land"]):
		return true
	if nearest_refinery_body_index > 0 and nearest_refinery_fuel >= 1.0 and UniverseState.fuel < UniverseState.max_fuel - 0.5:
		return true
	return false


func _try_dock_or_land() -> void:
	# Priority 0: Salvage nearby Drifting Wreck!
	if nearest_wreck_index >= 0 and nearest_wreck_index < salvage_wrecks.size():
		_try_claim_salvage_wreck(nearest_wreck_index)
		return

	# Priority 1: Whichever target is closer (Citadel Carrier vs Station Dock vs Planet Surface — matches tether beam!)
	var prefer_carrier := _should_prefer_carrier_over_station()
	var prefer_planet := _should_prefer_planet_over_station()
	if prefer_carrier:
		_dock_with_carrier()
		return
	if nearest_station_id != "" and station_dock_phase == "" and not prefer_planet:
		_dock_with_station(nearest_station_id)
		return
	if near_carrier_dock and UniverseState.active_ship_class != "carrier" and UniverseState.active_ship_class != "capship" and not prefer_planet:
		_dock_with_carrier()
		return

	# Priority 2: Land on planet (or Orbital Refinery Refuel if piloting the Carrier!)
	var spec := UniverseState.get_ship_spec()
	if not bool(spec["can_land"]):
		if nearest_refinery_body_index > 0 and nearest_refinery_fuel >= 1.0 and UniverseState.fuel < UniverseState.max_fuel - 0.5:
			_try_orbital_refuel()
			return
		_show_toast("CITADEL CARRIER CANNOT LAND — PRESS [H] TO LAUNCH YOUR EXPLORER SHUTTLE!")
		return

	if nearest_landable_index < 0:
		_show_toast("ENTER A PLANET'S GREEN RING TO LAND, OR YOUR CARRIER'S CYAN RING TO DOCK")
		return
	if nearest_landable_rel_speed > landing_max_rel_speed:
		_show_toast("TOO FAST TO LAND (%.0f m/s — HOLD [R] RETROGRADE TO BRAKE)" % nearest_landable_rel_speed)
		return

	_open_landing_picker(nearest_landable_index)


func _try_claim_salvage_wreck(idx: int) -> void:
	if claiming_wreck_in_flight or idx < 0 or idx >= salvage_wrecks.size():
		return
	var w: Dictionary = salvage_wrecks[idx]
	if bool(w.get("claimed", false)):
		return
	claiming_wreck_in_flight = true
	var wname := String(w.get("name", "Wreck")).to_upper()
	NetworkClient.claim_salvage_wreck(
		UniverseState.current_gx,
		UniverseState.current_gy,
		w,
		func(claimed: bool, already: bool, by_pilot: String, reward: Dictionary) -> void:
			if not is_instance_valid(self):
				return
			claiming_wreck_in_flight = false
			_refresh_sector_events()
			if claimed:
				var got_fe := UniverseState.add_ore("iron", int(reward.get("iron", 0)))
				var got_ti := UniverseState.add_ore("titanium", int(reward.get("titanium", 0)))
				var got_cry := UniverseState.add_ore("crystal", int(reward.get("crystal", 0)))
				var fuel_gain := float(reward.get("fuel", 0.0))
				UniverseState.fuel = minf(UniverseState.max_fuel, UniverseState.fuel + fuel_gain)
				var cred_gain := int(reward.get("credits", 0))
				UniverseState.credits += cred_gain
				UniverseState.record_charter_step("salvage_space_wreck")
				var is_frontier_sec := Vector2(float(UniverseState.current_gx), float(UniverseState.current_gy)).length() >= 2.0
				var f_bonus := GameCatalog.drop_rate("salvage_wreck_frontier_bonus", 0.25) if is_frontier_sec else 0.0
				var got_wreck_qcore := CharterDomain.roll_drop(UniverseState, "salvage_wreck_quantum_core", f_bonus, true)
				if got_wreck_qcore:
					UniverseState.add_ship_item("quantum_core", 1)
				var disc_bp := UniverseState.try_discover_frontier_blueprint(UniverseState.current_gx, UniverseState.current_gy)
				var sec_now := UniverseState.compute_system_security(UniverseState.current_gx, UniverseState.current_gy)
				if bool(sec_now.get("monitored", false)):
					var st_gain := int(GameCatalog.SECURITY_CFG.get("sos_rescue_standing_gain", 8))
					NetworkClient.commend_player_standing(st_gain)
				UniverseState.save_profile(true)
				if nav_target_type == "wreck" and nav_target_id == String(w.get("id", "")):
					_clear_nav_target()
				var q_str := "+1 QUANTUM CORE, " if got_wreck_qcore else ""
				if disc_bp != "":
					var bp_name := String(GameCatalog.BLUEPRINTS[disc_bp]["name"]).to_upper()
					var bp_tag := String(GameCatalog.BLUEPRINTS[disc_bp]["tag"])
					SynthAudio.play("salvage_claim", -4.0)
					_spawn_fx_burst(ship_particle.position, Color(1.0, 0.84, 0.28), 18, 125.0, "★ BLUEPRINT + Q-CORE!" if got_wreck_qcore else "★ BLUEPRINT!")
					_show_toast("★ RECOVERED %sBLUEPRINT: %s (%s)! +%d CR" % [q_str, bp_name, bp_tag, cred_gain])
				else:
					_spawn_fx_burst(ship_particle.position, Color(0.76, 0.48, 1.0), 16, 115.0, "+1 ◈ Q-CORE!" if got_wreck_qcore else "+%d CR!" % cred_gain)
					_show_toast("SALVAGED %s: %s+%d Fe +%d Ti +%d Cry +%.0f FUEL +%d CR!" % [wname, q_str, got_fe, got_ti, got_cry, fuel_gain, cred_gain])
			elif already:
				_show_toast("WRECK %s ALREADY SALVAGED BY %s!" % [wname, by_pilot.to_upper()])
	)


func _begin_blink_charge() -> void:
	if descent_active or ascent_active:
		_show_toast("MICRO-BLINK LOCKED DURING ORBITAL DESCENT / ASCENT")
		return
	var spec := UniverseState.get_ship_spec()
	if not bool(spec["can_blink"]):
		var hull_lbl := "SOVEREIGN CAPITAL SHIP" if UniverseState.active_ship_class == "capship" else "CITADEL CARRIER"
		_show_toast("%s CANNOT MICRO-BLINK — USE GALAXY HYPER-WARP [M] OR UNDOCK [H]" % hull_lbl)
		return
	var blink_cost: float = float(spec["blink_cost"])
	if UniverseState.warp_charge < blink_cost:
		_show_toast("WARP CAPACITOR CHARGING (NEED %d%% / HAVE %d%%)" % [int(blink_cost), int(UniverseState.warp_charge)])
		return
	charging_blink = true
	blink_charge = 0.0


func _release_blink_warp() -> void:
	charging_blink = false
	var spec := UniverseState.get_ship_spec()
	var blink_cost: float = float(spec["blink_cost"])
	if blink_blocked_reason != "":
		_show_toast("BLINK BLOCKED: %s" % blink_blocked_reason)
		return
	if UniverseState.warp_charge < blink_cost:
		_show_toast("WARP CAPACITOR CHARGING (NEED %d%%)" % int(blink_cost))
		return

	blink_from_pos = ship_particle.position
	blink_to_pos = blink_target_world
	ship_particle.position = blink_to_pos
	ship_particle.acceleration = UniverseGenerator.compute_gravity_at(bodies, ship_particle.position, _sim_time)
	UniverseState.warp_charge = maxf(0.0, UniverseState.warp_charge - blink_cost)
	blink_flash_timer = 0.38
	warp_trail.clear()
	SynthAudio.play("blink_warp", -5.0)
	_add_shake(5.2)
	_spawn_fx_burst(blink_to_pos, Color(0.76, 0.56, 1.0), 14, 115.0)
	NetworkClient.send_room_event("blink", {
		"from_x": blink_from_pos.x,
		"from_y": blink_from_pos.y,
		"to_x": blink_to_pos.x,
		"to_y": blink_to_pos.y,
	})
	_broadcast_realtime_ship_state(true)
	_show_toast("BLINK WARP EXECUTED — MOMENTUM PRESERVED")


func _deploy_warp_beacon() -> void:
	var count := beacon_entities.size() + 1
	var bname := "%s-%d" % [UniverseState.player_name, count]
	NetworkClient.deploy_beacon(
		UniverseState.current_gx,
		UniverseState.current_gy,
		bname,
		ship_particle.position,
		ship_particle.velocity
	)
	_show_toast("ORBITING WARP BEACON DEPLOYED: %s" % bname)


func _physics_process(delta: float) -> void:
	if bodies.is_empty() or ship_particle == null:
		return

	var spec := UniverseState.get_ship_spec()
	var precision_damping := 0.58 if ((in_corona_approach or Input.is_action_pressed("fine_control")) and not autopilot_active) else 1.0
	var cap_b := UniverseState.get_capship_module_bonuses() if UniverseState.active_ship_class == "capship" else (UniverseState.get_carrier_module_bonuses() if UniverseState.active_ship_class == "carrier" else {})
	var alien_b := UniverseState.get_alien_blueprint_bonuses()
	var cap_thrust_m := float(cap_b.get("thrust_mult", 1.0)) * float(alien_b.get("thrust_mult", 1.0))
	var thrust_accel: float = float(spec["thrust"]) * precision_damping * UniverseState.get_bp_thrust_mult() * cap_thrust_m
	var rev_accel: float = float(spec["reverse"]) * precision_damping * UniverseState.get_bp_thrust_mult() * cap_thrust_m
	var turn_spd: float = float(spec["turn_speed"]) * (0.72 if precision_damping < 1.0 else 1.0) * UniverseState.get_bp_turn_mult()
	var fuel_burn: float = float(spec["fuel_burn"]) * precision_damping * UniverseState.get_bp_fuel_burn_mult()
	# Mobile Refinery Core Capship Module passive fuel synthesis & hull mending!
	var ref_f := float(cap_b.get("fuel_regen_per_sec", 0.0))
	var ref_h := float(cap_b.get("hull_regen_per_sec", 0.0))
	if ref_f > 0.0 and UniverseState.fuel < UniverseState.max_fuel:
		UniverseState.fuel = minf(UniverseState.max_fuel, UniverseState.fuel + ref_f * delta)
	if ref_h > 0.0 and UniverseState.hull < UniverseState.max_hull:
		UniverseState.hull = minf(UniverseState.max_hull, UniverseState.hull + ref_h * delta)

	var lock_controls := (
		InputBindings.global_modal_open
		or ascent_active
		or hangar_open
		or trade_panel_open
		or logistics_panel_open
		or security_panel_open
		or ship_selector_open
		or capship_panel_open
		or landing_picker_open
		or dock_anim_phase != ""
		or station_panel_open
		or station_dock_phase != ""
		or gate_exit_active
		or warp_arrival_held
	)
	var ui_typing := get_viewport().gui_get_focus_owner() is LineEdit
	var turn_input := 0.0
	strafe_input = 0.0
	if not lock_controls and not ui_typing:
		if InputBindings.using_gamepad:
			if Input.is_action_pressed("fine_control"):
				# Hold [LT] + Left Stick Left/Right for real Lateral RCS Strafing on Steam Deck!
				strafe_input = Input.get_axis("move_left", "move_right")
				turn_input = 0.0
			else:
				turn_input = Input.get_axis("move_left", "move_right")
		else:
			turn_input = Input.get_axis("rotate_left", "rotate_right")
			strafe_input = Input.get_axis("move_left", "move_right")

	sas_retro_active = (not lock_controls) and (not ui_typing) and Input.is_action_pressed("retro_sas")
	var manual_thrust := (not lock_controls) and (not ui_typing) and Input.is_action_pressed("move_up") and UniverseState.fuel > 0.0
	var manual_reverse := (not lock_controls) and (not ui_typing) and Input.is_action_pressed("move_down") and UniverseState.fuel > 0.0
	var manual_strafe := (not lock_controls) and (not ui_typing) and absf(strafe_input) > 0.01 and UniverseState.fuel > 0.0

	# Any manual pilot input immediately cancels Auto-Path, Orbit Lock, Lagrange Hold, or Armed AGC PDI!
	if descent_active and descent_agc_phase != "" and (absf(turn_input) > 0.01 or manual_thrust or manual_reverse or manual_strafe or sas_retro_active):
		descent_agc_phase = ""
		_show_toast("MANUAL STICK OVERRIDE — AGC BURN_BABY_BURN DISARMED!")
	if (autopilot_active or orbit_lock_body_index >= 0 or lagrange_lock_id != "") and (absf(turn_input) > 0.01 or manual_thrust or manual_reverse or manual_strafe or sas_retro_active or charging_blink or hangar_open):
		if autopilot_active:
			autopilot_active = false
			if not hangar_open:
				_show_toast("MANUAL OVERRIDE — AUTO-PATH DISENGAGED")
		if (orbit_lock_body_index >= 0 or lagrange_lock_id != "") and not hangar_open:
			_clear_orbit_lock()
			_show_toast("STATION-KEEP / ORBIT LOCK RELEASED — COASTING ON VERLET MOMENTUM")

	if not autopilot_active and orbit_lock_body_index < 0 and lagrange_lock_id == "" and not (descent_active and descent_agc_phase != ""):
		if sas_retro_active:
			var ref_vel := Vector2.ZERO
			if descent_active and descent_body_index > 0 and descent_body_index < bodies.size():
				ref_vel = UniverseGenerator.get_body_velocity(bodies, descent_body_index, _sim_time)
			elif near_carrier_dock and carrier_particle != null:
				ref_vel = carrier_particle.velocity
			elif nearest_landable_index > 0:
				ref_vel = UniverseGenerator.get_body_velocity(bodies, nearest_landable_index, _sim_time)
			var rel_vel := ship_particle.velocity - ref_vel
			if rel_vel.length() > 3.5:
				var desired := (-rel_vel).angle()
				ship_angle = lerp_angle(ship_angle, desired, clampf(delta * (turn_spd * 2.4), 0.0, 1.0))
		else:
			ship_angle += turn_input * turn_spd * delta

	is_thrusting = manual_thrust
	is_reversing = manual_reverse
	orbit_lock_rcs_active = false

	# Step Live Supercruise spool & safety checks
	if supercruise_active:
		if lock_controls or UniverseState.fuel <= 0.1 or sas_retro_active or manual_reverse:
			_set_supercruise(false, "SUPERCRUISE DISENGAGED")
		elif _is_in_supercruise_gravity_well():
			_set_supercruise(false, "GRAVITY WELL — SUPERCRUISE DROPPED TO SUBLIGHT")
		else:
			var spool_sec := maxf(0.12, GameCatalog.ft("supercruise_spool_sec", 0.55) * UniverseState.get_bp_supercruise_spool_mult())
			supercruise_spool_t = minf(1.0, supercruise_spool_t + delta / spool_sec)

	var sc_engaged := supercruise_active and supercruise_spool_t >= 0.85
	var sc_thrust_mult := GameCatalog.ft("supercruise_thrust_mult", 4.6) if sc_engaged else 1.0
	var sc_fuel_mult := GameCatalog.ft("supercruise_fuel_mult", 0.85) if sc_engaged else 1.0
	var is_big_sc := (UniverseState.active_ship_class == "carrier" or UniverseState.active_ship_class == "capship")
	var sc_base_spd := GameCatalog.ft("supercruise_max_speed_carrier", 960.0) * (0.88 if UniverseState.active_ship_class == "capship" else 1.0) if is_big_sc else GameCatalog.ft("supercruise_max_speed_ship", 1350.0)
	var sc_max_spd := sc_base_spd * UniverseState.get_bp_supercruise_speed_mult()

	var step_dt := delta
	for s in range(1):
		_sim_time = _get_sim_time()
		var step_grav := UniverseGenerator.compute_gravity_at(bodies, ship_particle.position, _sim_time)
		var thrust_vec := Vector2.ZERO

		if descent_active and descent_body_index > 0 and descent_body_index < bodies.size():
			var d_body: Dictionary = bodies[descent_body_index]
			var d_bpos := UniverseGenerator.get_body_position(bodies, descent_body_index, _sim_time)
			var d_bacc := OrbitalAutopilot.get_body_frame_accel(bodies, descent_body_index, _sim_time)
			var d_relp := ship_particle.position - d_bpos
			var d_r := maxf(d_relp.length(), 1.0)
			var d_gbody := -(d_relp / d_r) * ((UniverseGenerator.G_CONST * float(d_body["mass"])) / (d_r * d_r))
			var d_tidal := (step_grav - d_gbody) - d_bacc
			if descent_agc_phase != "":
				var tgt_m := OrbitalDescent.find_marker_by_id(descent_lz_markers, descent_target_lz_id)
				var agc_res := OrbitalDescent.step_agc_pdi(
					bodies, descent_body_index, ship_particle, ship_angle, _sim_time, step_grav,
					tgt_m, descent_orbit_dir, descent_agc_phase, descent_pred, thrust_accel, turn_spd, step_dt
				)
				descent_agc_phase = String(agc_res["phase"])
				descent_pdi_eta = float(agc_res["eta_to_pdi"])
				descent_pdi_angle = float(agc_res["pdi_angle"])
				ship_angle = float(agc_res["ship_angle"])
				thrust_vec = agc_res["accel"]
				is_thrusting = bool(agc_res["main_burn"])
				is_reversing = false
				orbit_lock_rcs_active = bool(agc_res["rcs_active"])
				if is_thrusting and UniverseState.fuel > 0.0:
					UniverseState.fuel = maxf(0.0, UniverseState.fuel - (fuel_burn * float(agc_res["throttle"]) * 0.65) * step_dt)
				if bool(agc_res.get("just_ignited", false)):
					SynthAudio.play("pdi_ignition", -3.0, 1.0)
					_add_shake(3.4)
					_spawn_fx_burst(ship_particle.position, Color(1.0, 0.65, 0.18), 16, 105.0, "🔥 BURN_BABY_BURN!")
					_show_toast("🔥 AGC MASTER IGNITION: BURN_BABY_BURN! RETROGRADE PDI ACTIVE!")
			else:
				# Pure planet-frame Verlet orbit with scale-proportional Apollo Precision PDI Throttle!
				var pdi_scale := (0.10 if Input.is_action_pressed("fine_control") else 0.22) * OrbitalDescent.get_body_burn_scale(d_body)
				thrust_vec = -d_tidal
				if is_thrusting:
					thrust_vec += Vector2.RIGHT.rotated(ship_angle) * (thrust_accel * pdi_scale)
					UniverseState.fuel = maxf(0.0, UniverseState.fuel - (fuel_burn * pdi_scale) * step_dt)
				elif is_reversing:
					thrust_vec += Vector2.RIGHT.rotated(ship_angle) * (-rev_accel * pdi_scale)
					UniverseState.fuel = maxf(0.0, UniverseState.fuel - (fuel_burn * pdi_scale * 0.5) * step_dt)
				if manual_strafe and UniverseState.fuel > 0.0:
					var right_d := Vector2(-sin(ship_angle), cos(ship_angle))
					thrust_vec += right_d * (strafe_input * thrust_accel * pdi_scale * 0.8)
					UniverseState.fuel = maxf(0.0, UniverseState.fuel - (fuel_burn * pdi_scale * 0.45 * absf(strafe_input)) * step_dt)
		elif autopilot_active:
			var ap_res := _step_autopilot_control(step_dt, step_grav, thrust_accel * sc_thrust_mult, turn_spd)
			is_thrusting = bool(ap_res["firing"])
			is_reversing = false
			if is_thrusting and UniverseState.fuel > 0.0:
				var throttle: float = float(ap_res["throttle"])
				thrust_vec = Vector2.RIGHT.rotated(ship_angle) * (thrust_accel * sc_thrust_mult * throttle)
				UniverseState.fuel = maxf(0.0, UniverseState.fuel - (fuel_burn * sc_fuel_mult * throttle * GameCatalog.ft("autopilot_fuel_mult", 0.72)) * step_dt)
		elif lagrange_lock_id != "":
			var ll_res := _step_player_lagrange_lock(step_dt, step_grav, thrust_accel, turn_spd, fuel_burn)
			thrust_vec = ll_res["accel"]
			is_thrusting = bool(ll_res["main_burn"])
			is_reversing = false
			orbit_lock_rcs_active = bool(ll_res["rcs_active"])
		elif orbit_lock_body_index >= 0 and orbit_lock_body_index < bodies.size():
			var ol_res := _step_player_orbit_lock(step_dt, step_grav, thrust_accel, turn_spd, fuel_burn)
			thrust_vec = ol_res["accel"]
			is_thrusting = bool(ol_res["main_burn"])
			is_reversing = false
			orbit_lock_rcs_active = bool(ol_res["rcs_active"])
		else:
			if sc_engaged and UniverseState.fuel > 0.0:
				# Supercruise slipstream smoothly guides velocity vector along ship nose up to sc_max_spd!
				var desired_v := Vector2.RIGHT.rotated(ship_angle) * sc_max_spd
				var corr := desired_v - ship_particle.velocity
				thrust_vec = corr.limit_length(thrust_accel * sc_thrust_mult) - step_grav * 0.85
				is_thrusting = true
				UniverseState.fuel = maxf(0.0, UniverseState.fuel - (fuel_burn * sc_fuel_mult) * step_dt)
			elif is_thrusting:
				thrust_vec = Vector2.RIGHT.rotated(ship_angle) * thrust_accel
				UniverseState.fuel = maxf(0.0, UniverseState.fuel - fuel_burn * step_dt)
			elif is_reversing:
				thrust_vec = Vector2.RIGHT.rotated(ship_angle) * -rev_accel
				UniverseState.fuel = maxf(0.0, UniverseState.fuel - (fuel_burn * GameCatalog.ft("reverse_fuel_mult", 0.45)) * step_dt)
			if not sc_engaged and manual_strafe and UniverseState.fuel > 0.0:
				var right_vec := Vector2(-sin(ship_angle), cos(ship_angle))
				thrust_vec += right_vec * (strafe_input * thrust_accel * 0.62)
				UniverseState.fuel = maxf(0.0, UniverseState.fuel - (fuel_burn * 0.45 * absf(strafe_input)) * step_dt)

		# Step player ship via Velocity Verlet (or hold magnetic docking clamp / Quantum Gate Exit / Off-World Ascent Burn!)
		var clamped_in_station := (docked_station_id != "" and station_dock_phase != "")
		if ascent_active:
			_step_orbital_ascent(step_dt)
		elif not warp_arrival_held and not gate_exit_active and not clamped_in_station and not (docked_in_carrier and carrier_particle != null and UniverseState.active_ship_class != "carrier"):
			ship_particle.update_position(step_dt)
			var grav := UniverseGenerator.compute_gravity_at(bodies, ship_particle.position, _sim_time)
			ship_particle.update_velocity(grav + thrust_vec, step_dt)
			if descent_active and descent_body_index > 0 and descent_body_index < bodies.size():
				if _check_descent_surface_touchdown():
					return

		# Step Cinematic Quantum Jump Gate Exit Glide!
		if gate_exit_active:
			_step_gate_exit_glide(step_dt)

		# Step Modular Lagrange Station Hybrid Docking Node Glide (Pier bay throat OR exterior Citadel Berth!)
		if clamped_in_station:
			_step_station_dock_glide(step_dt)

		# Step parked Citadel Carrier (clamped to Station Capital Berth if berthed, else live Verlet orbit!)
		if carrier_particle != null:
			var berthed_clamped := false
			if carrier_berthed_station_id != "":
				var bst := UniverseState.get_station_by_id(UniverseState.current_gx, UniverseState.current_gy, carrier_berthed_station_id)
				if not bst.is_empty():
					var bspv := _get_station_world_pos_vel(bst)
					if bool(bspv["valid"]):
						var occ_parked := _get_occupied_berth_counts(carrier_berthed_station_id, bst, bspv["pos"])
						var bnode := StationRenderer.find_best_dock_node(bst, bspv["pos"], true, UniverseState.get_universal_time(), carrier_particle.position, carrier_berthed_module_id, false, occ_parked)
						if not bnode.is_empty():
							var bang: float = float(bnode.get("angle", 0.0))
							if not bool(bnode.get("is_capital_berth", false)):
								bang += PI
							carrier_particle.position = bnode["bay_pos"]
							carrier_particle.velocity = bspv["vel"]
							carrier_angle = bang
							berthed_clamped = true
			if not berthed_clamped:
				carrier_particle.update_position(step_dt)
				var c_grav := UniverseGenerator.compute_gravity_at(bodies, carrier_particle.position, _sim_time)
				var c_rcs := Vector2.ZERO
				if carrier_lagrange_id != "":
					var clp := _find_lagrange_by_id(carrier_lagrange_id)
					if not clp.is_empty():
						var c_ll := _compute_lagrange_lock_vectors(carrier_particle, clp, _sim_time, c_grav, 110.0)
						c_rcs = c_ll["cmd_accel"]
						carrier_angle = lerp_angle(carrier_angle, float(c_ll["prograde_angle"]), clampf(step_dt * 4.0, 0.0, 1.0))
				elif carrier_orbit_body_index >= 0 and carrier_orbit_body_index < bodies.size() and carrier_orbit_radius > 1.0:
					var c_ol := _compute_orbit_lock_vectors(
						carrier_particle,
						carrier_orbit_body_index,
						carrier_orbit_radius,
						carrier_orbit_dir,
						_sim_time,
						c_grav,
						110.0
					)
					c_rcs = c_ol["cmd_accel"]
					carrier_angle = lerp_angle(carrier_angle, float(c_ol["prograde_angle"]), clampf(step_dt * 4.0, 0.0, 1.0))
				carrier_particle.update_velocity(c_grav + c_rcs, step_dt)
				_keep_carrier_safe_from_surface(carrier_particle)
			UniverseState.carrier_pos = carrier_particle.position
			UniverseState.carrier_vel = carrier_particle.velocity
			UniverseState.carrier_angle = carrier_angle
			if docked_in_carrier and UniverseState.active_ship_class != "carrier":
				if dock_anim_phase == "entering":
					dock_anim_t = minf(1.0, dock_anim_t + step_dt / dock_enter_dur)
					var local_p := Vector2.ZERO
					if dock_anim_t < 0.48:
						var u := dock_anim_t / 0.48
						var ease_u := 1.0 - pow(1.0 - u, 3.0)
						local_p = dock_anim_local_start.lerp(Vector2(54.0, 0.0), ease_u)
						ship_angle = lerp_angle(dock_anim_angle_start, carrier_angle + PI, ease_u)
					else:
						var u := (dock_anim_t - 0.48) / 0.52
						var smooth_u := u * u * (3.0 - 2.0 * u)
						local_p = Vector2(54.0, 0.0).lerp(Vector2(4.0, 0.0), smooth_u)
						ship_angle = carrier_angle + PI
					ship_particle.position = carrier_particle.position + local_p.rotated(carrier_angle)
					ship_particle.velocity = carrier_particle.velocity
					if dock_anim_t >= 1.0:
						dock_anim_phase = "docked"
						var moved := dock_anim_pending_ore
						dock_anim_pending_ore = 0
						if moved > 0:
							_show_toast("DOCKED IN CITADEL BAY (+%d ORE → VAULT) — [F]/[T] PUMP FUEL  •  [1-4] SWAP SHIP" % moved)
						else:
							_show_toast("DOCKED IN CITADEL BAY — [F]/[T] PUMP FUEL  •  [1-4] SWAP SHIP  •  [H/ESC] UNDOCK")
						_set_hangar_open(true)
				elif dock_anim_phase == "exiting":
					dock_anim_t = minf(1.0, dock_anim_t + step_dt / dock_exit_dur)
					var ease_o := 1.0 - pow(1.0 - dock_anim_t, 2.4)
					var local_p := Vector2(4.0, 0.0).lerp(Vector2(58.0, 0.0), ease_o)
					ship_particle.position = carrier_particle.position + local_p.rotated(carrier_angle)
					ship_particle.velocity = carrier_particle.velocity
					ship_angle = carrier_angle
					is_thrusting = true
					if dock_anim_t >= 1.0:
						dock_anim_phase = ""
						docked_in_carrier = false
						var fwd := Vector2.RIGHT.rotated(carrier_angle)
						ship_particle.position = carrier_particle.position + fwd * 58.0
						ship_particle.velocity = carrier_particle.velocity + fwd * 30.0
						ship_angle = carrier_angle
						is_thrusting = false
				else:
					ship_particle.position = carrier_particle.position
					ship_particle.velocity = carrier_particle.velocity
					ship_angle = carrier_angle

		# Step live beacons and other pilots' carriers
		for b_ent in beacon_entities:
			var bp: VerletParticle = b_ent["particle"]
			bp.update_position(step_dt)
			bp.update_velocity(UniverseGenerator.compute_gravity_at(bodies, bp.position, _sim_time), step_dt)
		# Other pilots' already-berthed Citadels keep rock-solid berth ownership; never kick them off when we dock/undock!
		var used_berth_keys: Dictionary = {}
		for oc in other_carriers:
			var ocp: VerletParticle = oc["particle"]
			var oc_bsid := String(oc.get("berthed_station_id", ""))
			var oc_lpid := String(oc.get("lagrange_id", ""))
			var locked_oc := false
			if oc_bsid != "":
				var oc_st := UniverseState.get_station_by_id(UniverseState.current_gx, UniverseState.current_gy, oc_bsid)
				if not oc_st.is_empty():
					var oc_spv := _get_station_world_pos_vel(oc_st)
					if bool(oc_spv.get("valid", false)):
						var oc_node := StationRenderer.find_best_dock_node(oc_st, oc_spv["pos"], true, UniverseState.get_universal_time(), Vector2.INF, String(oc.get("berthed_module_id", "")))
						var oc_bpos: Vector2 = oc_node.get("bay_pos", oc_spv["pos"])
						var oc_ang: float = float(oc_node.get("angle", 0.0))
						if not bool(oc_node.get("is_capital_berth", false)):
							oc_ang += PI
						var bkey := "%s::%s" % [oc_bsid, String(oc_node.get("module_id", ""))]
						var stack_idx := int(used_berth_keys.get(bkey, 0))
						used_berth_keys[bkey] = stack_idx + 1
						if stack_idx > 0:
							oc_bpos += Vector2.RIGHT.rotated(oc_ang) * (76.0 * float(stack_idx))
						ocp.position = oc_bpos
						ocp.velocity = oc_spv["vel"]
						oc["angle"] = oc_ang
						locked_oc = true
			if not locked_oc and oc_lpid != "":
				var oc_lp := _find_lagrange_by_id(oc_lpid)
				if not oc_lp.is_empty():
					var lp_p := UniverseGenerator.get_lagrange_position(oc_lp, _sim_time)
					var lp_v := UniverseGenerator.get_lagrange_velocity(oc_lp, _sim_time)
					ocp.position = lp_p
					ocp.velocity = lp_v
					locked_oc = true
			if not locked_oc:
				ocp.update_position(step_dt)
				ocp.update_velocity(UniverseGenerator.compute_gravity_at(bodies, ocp.position, _sim_time), step_dt)

	sync_orbital_state_to_universe()
	# Periodically persist our Citadel's live berth/Lagrange/orbital state to the server (every 15s) so it persists across logouts!
	if UniverseState.active_ship_class == "carrier" and ship_particle != null:
		NetworkClient.sync_carrier_orbit(UniverseState.current_gx, UniverseState.current_gy, ship_particle.position, ship_particle.velocity, ship_angle, false)
	elif carrier_particle != null:
		NetworkClient.sync_carrier_orbit(UniverseState.current_gx, UniverseState.current_gy, carrier_particle.position, carrier_particle.velocity, carrier_angle, false)

	# Breadcrumb trail
	if warp_trail.is_empty() or warp_trail[warp_trail.size() - 1].distance_to(ship_particle.position) > 10.0:
		warp_trail.append(ship_particle.position)
		if warp_trail.size() > 90:
			warp_trail.remove_at(0)

	# Recharge warp capacitor (scaled by Warp Capacitor upgrade!) & tiny emergency trickle
	var warp_bonus := float(GameCatalog.PROGRESSION.get("warp_bonus_per_level", 0.25))
	var warp_regen := 14.0 * (1.0 + float(UniverseState.warp_upgrade_level) * warp_bonus)
	UniverseState.warp_charge = minf(100.0, UniverseState.warp_charge + warp_regen * delta)
	var dist_to_star := ship_particle.position.length()
	if UniverseState.fuel < 8.0 and not is_thrusting and not is_reversing:
		var trickle := clampf(1200.0 / maxf(dist_to_star, 450.0), 0.35, 0.80)
		UniverseState.fuel = minf(8.0, minf(UniverseState.max_fuel, UniverseState.fuel + trickle * delta))

	if refuel_beam_timer > 0.0:
		refuel_beam_timer = maxf(0.0, refuel_beam_timer - delta)
	_evaluate_ship_environment(delta)
	_update_precision_zoom()
	_update_asteroid_mining(delta)

	if charging_blink:
		blink_charge = minf(1.0, blink_charge + delta * 1.4)
		_update_blink_preview()
	else:
		blink_ghost_points.clear()

	# High-Comfort Station Crew Bays passively mend docked ship hulls!
	if station_panel_open and docked_station_id != "" and UniverseState.hull < UniverseState.max_hull:
		var dst := UniverseState.get_station_by_id(UniverseState.current_gx, UniverseState.current_gy, docked_station_id)
		if not dst.is_empty():
			var dstats := UniverseState.get_station_stats(dst)
			var comf := int(dstats.get("comfort_score", 0))
			if comf > 0:
				UniverseState.hull = minf(UniverseState.max_hull, UniverseState.hull + (1.2 * float(comf)) * delta)

	# Throttle N-body Verlet Ghost Arc simulation (25 Hz while burning/blinking, 16 Hz coasting; skip while docked!)
	if not station_panel_open and not (docked_in_carrier and UniverseState.active_ship_class != "carrier"):
		_ghost_arc_timer += delta
		var arc_interval := 0.04 if (is_thrusting or is_reversing or charging_blink) else 0.06
		if _ghost_arc_timer >= arc_interval or ghost_points.is_empty():
			_ghost_arc_timer = 0.0
			_compute_ghost_arcs()

	var rstick := InputBindings.get_right_stick()
	# Off-world Ascent Burn camera framing
	if ascent_active and ascent_body_index > 0 and ascent_body_index < bodies.size():
		var ab_pos_c := UniverseGenerator.get_body_position(bodies, ascent_body_index, _sim_time)
		var cam_goal_a := ab_pos_c.lerp(ship_particle.position, 0.42)
		camera.position = camera.position.lerp(cam_goal_a, clampf(delta * 9.0, 0.0, 1.0))
		var target_r_a := OrbitalDescent.get_target_orbit_radius(bodies[ascent_body_index])
		target_zoom = clampf(265.0 / maxf(target_r_a + 55.0, 180.0), 0.56, 1.05)
	# Live Apollo Verlet Descent prediction + camera framing
	elif descent_active and descent_body_index > 0 and descent_body_index < bodies.size():
		_descent_pred_timer += delta
		var d_iv := 0.03 if (is_thrusting or is_reversing or descent_agc_phase == "pdi_burn") else 0.05
		if _descent_pred_timer >= d_iv or descent_pred.is_empty():
			_descent_pred_timer = 0.0
			descent_pred = OrbitalDescent.predict_planet_frame_arc(bodies, descent_body_index, ship_particle, _sim_time, descent_lz_markers)
			SolarModals.refresh_descent_dsky_ui(self)
		# Atmospheric plasma reentry sparks, heat feedback & hot-entry DSKY alarm!
		var d_alt := float(descent_pred.get("current_alt", 999.0))
		var d_hot := bool(descent_pred.get("entry_hot", false))
		if d_alt < OrbitalDescent.ATMO_HEIGHT_PX:
			_descent_reentry_fx_timer += delta
			if _descent_reentry_fx_timer >= 0.08:
				_descent_reentry_fx_timer = 0.0
				_spawn_fx_burst(ship_particle.position, Color(1.0, 0.36, 0.12) if d_hot else Color(1.0, 0.72, 0.24), 4 if d_hot else 2, 55.0)
			if d_hot:
				UniverseState.heat = minf(88.0, UniverseState.heat + 22.0 * delta)
				_add_shake(0.45)
		if d_hot:
			_descent_alarm_timer += delta
			if _descent_alarm_timer >= 0.95:
				_descent_alarm_timer = 0.0
				SynthAudio.play("reentry_alarm", -8.0, 1.0)
		else:
			_descent_alarm_timer = 0.65
		var db_pos_c := UniverseGenerator.get_body_position(bodies, descent_body_index, _sim_time)
		var db_rad_c := float(bodies[descent_body_index]["radius"])
		var max_orbit_d := maxf(descent_orbit_r, ship_particle.position.distance_to(db_pos_c))
		if max_orbit_d > db_rad_c * 5.2:
			_exit_orbital_descent("ESCAPED PLANET GRAVITY WELL — FREE FLIGHT")
		else:
			var cam_goal_d := db_pos_c.lerp(ship_particle.position, 0.24)
			camera.position = camera.position.lerp(cam_goal_d, clampf(delta * 8.0, 0.0, 1.0))
			if not manual_zoom_override:
				target_zoom = clampf(250.0 / maxf(descent_orbit_r + 60.0, 180.0), 0.52, 0.98)
	elif (station_panel_open or station_dock_phase == "entering") and docked_station_id != "":
		var pad_pan_station := station_panel_open and (not InputBindings.global_modal_open) and (not _has_centered_modal_open()) and InputBindings.using_gamepad and Input.is_action_pressed("fine_control") and rstick != Vector2.ZERO
		if pad_pan_station:
			station_cam_offset += rstick * (460.0 / maxf(camera.zoom.x, 0.14)) * delta
		var dst := UniverseState.get_station_by_id(UniverseState.current_gx, UniverseState.current_gy, docked_station_id)
		var dspv := _get_station_world_pos_vel(dst)
		if bool(dspv["valid"]):
			var st_cam_goal: Vector2 = ((dspv["pos"] as Vector2) + station_cam_offset) if station_panel_open else (ship_particle.position.lerp(dspv["pos"] as Vector2, clampf(station_dock_t, 0.0, 1.0)))
			if station_pan_dragging or station_lmb_dragged or pad_pan_station:
				camera.position = st_cam_goal
			else:
				camera.position = camera.position.lerp(st_cam_goal, clampf(delta * 8.5, 0.0, 1.0))
			if not manual_zoom_override:
				target_zoom = 1.05
			var is_panned := station_cam_offset.length() > 12.0
			if btn_stn_center != null and btn_stn_center.visible != is_panned:
				btn_stn_center.visible = is_panned
			if btn_stn_build_center != null and btn_stn_build_center.visible != is_panned:
				btn_stn_build_center.visible = is_panned
	else:
		# On Steam Deck / Gamepad, Right Stick automatically drives the global Virtual Mouse Cursor in main.gd
		# so it never hijacks the camera during space flight!
		if not camera_free_pan:
			camera.position = camera.position.lerp(ship_particle.position, clampf(delta * 10.0, 0.0, 1.0))
	var z := lerpf(camera.zoom.x, target_zoom, clampf(delta * 6.5, 0.0, 1.0))
	camera.zoom = Vector2(z, z)

	if starfield_node != null:
		starfield_node.position = camera.position * 0.58
	if planet_visual_layer != null:
		planet_visual_layer.call("update_positions", bodies, _sim_time, camera.position, camera.zoom.x)

	if station_panel_open:
		_station_ui_timer += delta
		if _station_ui_timer >= 0.35:
			_station_ui_timer = 0.0
			_refresh_station_ui()

	if blink_flash_timer > 0.0:
		blink_flash_timer = maxf(0.0, blink_flash_timer - delta)
	_step_space_combat(delta)
	_step_security_enforcement(delta)
	_step_fx_and_audio(delta)
	for i in range(remote_blink_flashes.size() - 1, -1, -1):
		remote_blink_flashes[i]["timer"] = float(remote_blink_flashes[i]["timer"]) - delta
		if float(remote_blink_flashes[i]["timer"]) <= 0.0:
			remote_blink_flashes.remove_at(i)
	if toast_timer > 0.0:
		toast_timer = maxf(0.0, toast_timer - delta)
	if hangar_open:
		_hangar_ui_timer += delta
		if _hangar_ui_timer >= 0.25:
			_hangar_ui_timer = 0.0
			_refresh_hangar_ui()

	_outpost_cache_timer += delta
	if _outpost_cache_timer >= 0.5:
		_outpost_cache_timer = 0.0
		_outpost_yield_cache.clear()
		for bi in range(1, bodies.size()):
			if UniverseState.body_has_outpost(UniverseState.current_gx, UniverseState.current_gy, bi):
				_outpost_yield_cache[bi] = UniverseState.compute_outpost_yield(UniverseState.current_gx, UniverseState.current_gy, bi)

	_broadcast_realtime_ship_state(false)
	# Smooth HUD fade-in after Warp Transit / Jump Gate Exit!
	if absf(hud_fade_alpha - hud_fade_target) > 0.005:
		hud_fade_alpha = move_toward(hud_fade_alpha, hud_fade_target, delta * 1.85)
		_apply_hud_fade(hud_fade_alpha)
	_hud_refresh_timer += delta
	if _hud_refresh_timer >= 0.065:
		_hud_refresh_timer = 0.0
		_update_hud()
		_update_edge_radar()
	_step_logistics_couriers()
	queue_redraw()


func _broadcast_realtime_ship_state(force: bool) -> void:
	if ship_particle == null:
		return
	var m_tx := 0.0
	var m_ty := 0.0
	if is_mining_asteroid and mining_target_index >= 0 and mining_target_index < asteroids.size():
		var tpos := UniverseGenerator.get_asteroid_position(asteroids[mining_target_index], _sim_time)
		m_tx = tpos.x
		m_ty = tpos.y
	var d_mode := ""
	var d_hot := false
	if ascent_active:
		d_mode = "ascent"
	elif descent_active:
		var d_alt_b := float(descent_pred.get("current_alt", 999.0))
		if d_alt_b < OrbitalDescent.ATMO_HEIGHT_PX:
			d_mode = "reentry"
			d_hot = bool(descent_pred.get("entry_hot", false))
		elif descent_agc_phase == "pdi_burn" or descent_agc_phase == "terminal":
			d_mode = "pdi"
	NetworkClient.send_realtime_state({
		"x": ship_particle.position.x,
		"y": ship_particle.position.y,
		"vx": ship_particle.velocity.x,
		"vy": ship_particle.velocity.y,
		"angle": ship_angle,
		"ship_class": UniverseState.active_ship_class,
		"thrusting": is_thrusting,
		"reversing": is_reversing,
		"mining": is_mining_asteroid and mining_target_index >= 0,
		"mining_tx": m_tx,
		"mining_ty": m_ty,
		"mining_blocked": mining_blocked_tier > 0,
		"scooping": is_scooping,
		"scoop_body": scoop_body_index,
		"supercruise": supercruise_active and supercruise_spool_t >= 0.85,
		"lightbar": citadel_lightbar_on and UniverseState.active_ship_class == "carrier",
		"descent_mode": d_mode,
		"reentry_hot": d_hot,
	}, force)


func _get_nav_target_state() -> Dictionary:
	if nav_target_type == "station":
		var st := UniverseState.get_station_by_id(UniverseState.current_gx, UniverseState.current_gy, nav_target_id)
		if st.is_empty():
			return {"valid": false}
		var spv := _get_station_world_pos_vel(st)
		if not bool(spv["valid"]):
			return {"valid": false}
		var st_r := StationRenderer.get_station_radius(st)
		return {
			"valid": true,
			"center": spv["pos"],
			"goal_pos": spv["pos"],
			"goal_vel": spv["vel"],
			"arrive_dist": st_r + 58.0,
			"arrive_speed": 42.0,
			"arrive_msg": "ARRIVED AT %s — PRESS [E] TO DOCK!" % String(st.get("name", "STATION")).to_upper(),
			"ignore_body": -1,
			"lock_lagrange_id": String(st.get("lagrange_id", "")),
		}
	if nav_target_type == "carrier":
		if carrier_particle == null:
			return {"valid": false}
		var dock_r: float = float(GameCatalog.SHIPS["carrier"]["docking_radius"])
		return {
			"valid": true,
			"center": carrier_particle.position,
			"goal_pos": carrier_particle.position,
			"goal_vel": carrier_particle.velocity,
			"arrive_dist": dock_r * 0.65,
			"arrive_speed": 38.0,
			"arrive_msg": "RENDEZVOUS WITH CITADEL CARRIER — PRESS [E] OR [H] TO DOCK!",
			"ignore_body": -1,
		}
	elif nav_target_type == "body":
		if nav_target_index < 0 or nav_target_index >= bodies.size():
			return {"valid": false}
		var b: Dictionary = bodies[nav_target_index]
		var b_pos := UniverseGenerator.get_body_position(bodies, nav_target_index, _sim_time)
		var b_vel := UniverseGenerator.get_body_velocity(bodies, nav_target_index, _sim_time)
		var b_r: float = float(b["radius"])
		var radial := ship_particle.position - b_pos
		var r_dir := radial.normalized() if radial.length() > 1.0 else Vector2.RIGHT

		# Carrier, Star, or Gas Giant -> establish clean circular Verlet orbit!
		if nav_target_index == 0 or UniverseState.active_ship_class == "carrier" or not bool(b["landable"]):
			var orb_r := b_r * 2.25 if nav_target_index == 0 else maxf(b_r * 2.95, float(b["mass_lock_radius"]) * 1.04)
			var tangent := Vector2(-r_dir.y, r_dir.x)
			var orb_spd := sqrt((UniverseGenerator.G_CONST * float(b["mass"])) / orb_r)
			var goal_p := b_pos + r_dir * orb_r
			var goal_v := b_vel + tangent * orb_spd
			var msg := "CORONA ORBIT ESTABLISHED AROUND %s!" % String(b["name"]).to_upper()
			if nav_target_index > 0 and UniverseState.active_ship_class == "carrier":
				msg = "CARRIER ORBIT ESTABLISHED AROUND %s — PRESS [H] TO UNDOCK SHUTTLE!" % String(b["name"]).to_upper()
			elif nav_target_index > 0:
				msg = "ORBIT ESTABLISHED AROUND %s!" % String(b["name"]).to_upper()
			return {
				"valid": true,
				"center": b_pos,
				"goal_pos": goal_p,
				"goal_vel": goal_v,
				"arrive_dist": 48.0,
				"arrive_speed": 34.0,
				"arrive_msg": msg,
				"ignore_body": nav_target_index,
				"lock_orbit_body": nav_target_index,
				"lock_orbit_radius": orb_r,
			}
		else:
			# Landable ship approaching a landable planet/moon -> insert into low orbit inside landing ring!
			var land_r := float(b.get("landing_radius", b_r * 1.72))
			var low_orb_r := b_r * 1.48
			var tangent := Vector2(-r_dir.y, r_dir.x)
			var orb_spd := sqrt((UniverseGenerator.G_CONST * float(b["mass"])) / low_orb_r)
			var goal_p := b_pos + r_dir * low_orb_r
			return {
				"valid": true,
				"center": b_pos,
				"goal_pos": goal_p,
				"goal_vel": b_vel + tangent * orb_spd,
				"arrive_dist": maxf(44.0, (land_r - b_r) * 0.55),
				"arrive_speed": 48.0,
				"arrive_msg": "LOW ORBIT LOCKED AROUND %s — PRESS [E] TO LAND!" % String(b["name"]).to_upper(),
				"ignore_body": nav_target_index,
				"lock_orbit_body": nav_target_index,
				"lock_orbit_radius": low_orb_r,
			}
	elif nav_target_type == "lagrange":
		var lp := _find_lagrange_by_id(nav_target_id)
		if lp.is_empty():
			return {"valid": false}
		var lpos := UniverseGenerator.get_lagrange_position(lp, _sim_time)
		var lvel := UniverseGenerator.get_lagrange_velocity(lp, _sim_time)
		var extra := " (SAFE IN FLARE SHADOW!)" if String(lp["code"]) == "L2" else ""
		var car_hint := " — [H] UNDOCK SHUTTLE" if UniverseState.active_ship_class == "carrier" else ""
		return {
			"valid": true,
			"center": lpos,
			"goal_pos": lpos,
			"goal_vel": lvel,
			"arrive_dist": 36.0,
			"arrive_speed": 26.0,
			"arrive_msg": "LAGRANGE HOLD LOCKED: %s%s%s" % [String(lp["label"]).to_upper(), extra, car_hint],
			"ignore_body": -1,
			"lock_lagrange_id": String(lp["id"]),
		}
	elif nav_target_type == "wreck":
		for w in salvage_wrecks:
			if String(w.get("id", "")) == nav_target_id and not bool(w.get("claimed", false)):
				var wp := _get_wreck_position(w)
				var wv := _get_wreck_velocity(w)
				return {
					"valid": true,
					"center": wp,
					"goal_pos": wp,
					"goal_vel": wv,
					"arrive_dist": 68.0,
					"arrive_speed": 42.0,
					"arrive_msg": "ARRIVED AT %s — PRESS [E] TO SALVAGE WRECK!" % String(w.get("name", "Wreck")).to_upper(),
					"ignore_body": -1,
				}
		return {"valid": false}
	elif nav_target_type == "beacon":
		for b_ent in beacon_entities:
			if String(b_ent["id"]) == nav_target_id:
				var bp: VerletParticle = b_ent["particle"]
				return {
					"valid": true,
					"center": bp.position,
					"goal_pos": bp.position,
					"goal_vel": bp.velocity,
					"arrive_dist": 45.0,
					"arrive_speed": 30.0,
					"arrive_msg": "ARRIVED AT BEACON %s!" % nav_target_label.to_upper(),
					"ignore_body": -1,
				}
		return {"valid": false}
	elif nav_target_type == "point":
		return {
			"valid": true,
			"center": nav_waypoint_pos,
			"goal_pos": nav_waypoint_pos,
			"goal_vel": Vector2.ZERO,
			"arrive_dist": 38.0,
			"arrive_speed": 25.0,
			"arrive_msg": "ARRIVED AT NAV WAYPOINT!",
			"ignore_body": -1,
		}
	return {"valid": false}


func _step_autopilot_control(dt: float, grav: Vector2, thrust_accel: float, turn_spd: float) -> Dictionary:
	if UniverseState.fuel <= 0.05:
		autopilot_active = false
		_show_toast("AUTO-PATH PAUSED — OUT OF FUEL!")
		return {"firing": false, "throttle": 0.0}

	var st := _get_nav_target_state()
	if not bool(st.get("valid", false)):
		_clear_nav_target()
		return {"firing": false, "throttle": 0.0}

	var goal_pos: Vector2 = st["goal_pos"]
	var goal_vel: Vector2 = st["goal_vel"]
	var ignore_body: int = int(st["ignore_body"])

	var to_goal := goal_pos - ship_particle.position
	var dist := to_goal.length()
	var rel_vel := ship_particle.velocity - goal_vel

	# Check arrival!
	if dist <= float(st["arrive_dist"]) and rel_vel.length() <= float(st["arrive_speed"]):
		autopilot_active = false
		var lock_lp := String(st.get("lock_lagrange_id", ""))
		var lock_body := int(st.get("lock_orbit_body", -1))
		if lock_lp != "":
			_engage_lagrange_lock(lock_lp, true)
		elif lock_body >= 0:
			_engage_orbit_lock(lock_body, float(st.get("lock_orbit_radius", -1.0)))
			orbit_lock_settled = true
		_show_toast(String(st["arrive_msg"]))
		return {"firing": false, "throttle": 0.0}

	# Moving-target lead prediction (supports Live Supercruise overdrive + smart final braking drop!)
	var max_cruise: float = GameCatalog.ft("autopilot_carrier_cruise", 380.0) if UniverseState.active_ship_class == "carrier" else GameCatalog.ft("autopilot_ship_cruise", 580.0)
	if supercruise_active:
		if dist <= GameCatalog.ft("supercruise_autopilot_drop_dist", 380.0):
			_set_supercruise(false, "APPROACHING TARGET — SUPERCRUISE DROPPED FOR BRAKING")
		elif supercruise_spool_t >= 0.85:
			max_cruise = GameCatalog.ft("supercruise_max_speed_carrier", 960.0) if UniverseState.active_ship_class == "carrier" else GameCatalog.ft("supercruise_max_speed_ship", 1350.0)

	var steer: Dictionary = OrbitalAutopilot.compute_autopilot_steer(
		bodies, _sim_time, ship_particle.position, ship_particle.velocity, ship_angle,
		goal_pos, goal_vel, ignore_body, max_cruise, grav, thrust_accel, turn_spd, dt
	)
	autopilot_goal_pos = steer["goal_pos"]
	autopilot_eta = float(steer["eta"])
	ship_angle = float(steer["ship_angle"])
	return {"firing": bool(steer["firing"]), "throttle": float(steer["throttle"])}


func _get_body_frame_accel(body_idx: int, sim_t: float) -> Vector2:
	return OrbitalAutopilot.get_body_frame_accel(bodies, body_idx, sim_t)


func _compute_orbit_lock_vectors(p: VerletParticle, body_idx: int, target_r: float, dir: float, sim_t: float, total_grav: Vector2, max_accel: float) -> Dictionary:
	return OrbitalAutopilot.compute_orbit_lock_vectors(bodies, p, body_idx, target_r, dir, sim_t, total_grav, max_accel)


func _step_player_orbit_lock(dt: float, total_grav: Vector2, thrust_accel: float, turn_spd: float, fuel_burn: float) -> Dictionary:
	var ol := _compute_orbit_lock_vectors(
		ship_particle,
		orbit_lock_body_index,
		orbit_lock_radius,
		orbit_lock_dir,
		_sim_time,
		total_grav,
		thrust_accel
	)
	var cmd_accel: Vector2 = ol["cmd_accel"]
	var was_settled := orbit_lock_settled
	if bool(ol["settled"]):
		orbit_lock_settled = true
		if not was_settled:
			var bname := String(bodies[orbit_lock_body_index]["name"]).to_upper()
			_show_toast("CONTINUOUS VERLET ORBIT LOCKED AROUND %s — STATION-KEEPING ACTIVE" % bname)

	if orbit_lock_settled:
		# Phase 2: Continuous Station-Keeping! Point smoothly prograde & apply subtle Verlet micro-RCS
		ship_angle = lerp_angle(ship_angle, float(ol["prograde_angle"]), clampf(dt * 4.5, 0.0, 1.0))
		var rcs_limit := minf(thrust_accel * 0.55, 65.0)
		var rcs_vec := cmd_accel.limit_length(rcs_limit)
		return {
			"accel": rcs_vec,
			"main_burn": false,
			"rcs_active": rcs_vec.length() > 1.5,
		}
	else:
		# Phase 1: Real circularization burn using main thrusters & fuel!
		if UniverseState.fuel <= 0.05:
			_clear_orbit_lock()
			_show_toast("ORBIT CIRCULARIZATION ABORTED — OUT OF FUEL!")
			return {"accel": Vector2.ZERO, "main_burn": false, "rcs_active": false}
		var des_ang := cmd_accel.angle()
		var max_turn := turn_spd * 2.4 * dt
		ship_angle += clampf(wrapf(des_ang - ship_angle, -PI, PI), -max_turn, max_turn)
		var aligned := absf(wrapf(des_ang - ship_angle, -PI, PI)) < 0.52
		if aligned and cmd_accel.length() > 6.0:
			var throttle := clampf(cmd_accel.length() / maxf(thrust_accel, 1.0), 0.15, 1.0)
			var burn_vec := Vector2.RIGHT.rotated(ship_angle) * (thrust_accel * throttle)
			UniverseState.fuel = maxf(0.0, UniverseState.fuel - (fuel_burn * throttle) * dt)
			return {"accel": burn_vec, "main_burn": true, "rcs_active": false}
		return {"accel": Vector2.ZERO, "main_burn": false, "rcs_active": false}


func _compute_lagrange_lock_vectors(p: VerletParticle, lp: Dictionary, sim_t: float, total_grav: Vector2, max_accel: float) -> Dictionary:
	return OrbitalAutopilot.compute_lagrange_lock_vectors(p, lp, sim_t, total_grav, max_accel)


func _step_player_lagrange_lock(dt: float, total_grav: Vector2, thrust_accel: float, turn_spd: float, fuel_burn: float) -> Dictionary:
	var lp := _find_lagrange_by_id(lagrange_lock_id)
	if lp.is_empty():
		_clear_orbit_lock()
		return {"accel": Vector2.ZERO, "main_burn": false, "rcs_active": false}

	var ll := _compute_lagrange_lock_vectors(ship_particle, lp, _sim_time, total_grav, thrust_accel)
	var cmd_accel: Vector2 = ll["cmd_accel"]
	var was_settled := lagrange_lock_settled
	if bool(ll["settled"]):
		lagrange_lock_settled = true
		if not was_settled:
			var extra := " — SAFE IN PLANETARY SHADOW!" if String(lp["code"]) == "L2" else ""
			_show_toast("LAGRANGE STATION-KEEP LOCKED: %s%s" % [String(lp["label"]).to_upper(), extra])

	if lagrange_lock_settled:
		ship_angle = lerp_angle(ship_angle, float(ll["prograde_angle"]), clampf(dt * 4.5, 0.0, 1.0))
		var rcs_limit := minf(thrust_accel * 0.50, 60.0)
		var rcs_vec := cmd_accel.limit_length(rcs_limit)
		return {
			"accel": rcs_vec,
			"main_burn": false,
			"rcs_active": rcs_vec.length() > 1.2,
		}
	else:
		if UniverseState.fuel <= 0.05:
			_clear_orbit_lock()
			_show_toast("LAGRANGE INSERTION ABORTED — OUT OF FUEL!")
			return {"accel": Vector2.ZERO, "main_burn": false, "rcs_active": false}
		var des_ang := cmd_accel.angle()
		var max_turn := turn_spd * 2.4 * dt
		ship_angle += clampf(wrapf(des_ang - ship_angle, -PI, PI), -max_turn, max_turn)
		var aligned := absf(wrapf(des_ang - ship_angle, -PI, PI)) < 0.52
		if aligned and cmd_accel.length() > 6.0:
			var throttle := clampf(cmd_accel.length() / maxf(thrust_accel, 1.0), 0.15, 1.0)
			var burn_vec := Vector2.RIGHT.rotated(ship_angle) * (thrust_accel * throttle)
			UniverseState.fuel = maxf(0.0, UniverseState.fuel - (fuel_burn * throttle) * dt)
			return {"accel": burn_vec, "main_burn": true, "rcs_active": false}
		return {"accel": Vector2.ZERO, "main_burn": false, "rcs_active": false}


func _keep_carrier_safe_from_surface(cp: VerletParticle) -> void:
	# Emergency auto-thruster deflection ONLY from deadly Stars (planets/moons glide cleanly on a lower depth plane beneath orbital vessels!)
	for i in range(bodies.size()):
		var b: Dictionary = bodies[i]
		if not bool(b.get("is_star", false)):
			continue
		var b_pos := UniverseGenerator.get_body_position(bodies, i, _sim_time)
		var b_vel := UniverseGenerator.get_body_velocity(bodies, i, _sim_time)
		var min_alt := maxf(float(b["radius"]) * 2.15, float(b["radius"]) + 80.0)
		var dvec := cp.position - b_pos
		if dvec.length() < min_alt:
			var n := dvec.normalized() if dvec.length() > 0.1 else Vector2.RIGHT
			cp.position = b_pos + n * min_alt
			var rel_v := cp.velocity - b_vel
			cp.velocity = b_vel + rel_v.bounce(n) * 0.65


func _update_asteroid_mining(delta: float) -> void:
	mining_target_index = -1
	is_mining_asteroid = false
	if hangar_open:
		return

	var spec := UniverseState.get_ship_spec()
	var m_power: float = float(spec["mining_power"])
	var m_range: float = float(spec["mining_range"])
	if m_power <= 0.0 or m_range <= 0.0:
		return

	var best_dist := m_range
	for i in range(asteroids.size()):
		var ast: Dictionary = asteroids[i]
		if bool(ast["mined"]):
			continue
		var a_pos := UniverseGenerator.get_asteroid_position(ast, _sim_time)
		var d := ship_particle.position.distance_to(a_pos)
		if d < best_dist:
			best_dist = d
			mining_target_index = i

	var want_mine := (not InputBindings.global_modal_open) and (not _has_centered_modal_open()) and (dock_mining_held or Input.is_action_pressed("mine") or (Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) and not lmb_dragging and not camera_free_pan and get_viewport().gui_get_hovered_control() == null))
	mining_blocked_tier = 0
	if mining_target_index >= 0 and want_mine:
		var ast: Dictionary = asteroids[mining_target_index]
		var ast_tier := int(ast.get("density_tier", 1))
		var my_tier := UniverseState.get_effective_mining_tier()
		if my_tier < ast_tier:
			is_mining_asteroid = true
			mining_blocked_tier = ast_tier
			if toast_timer <= 0.2:
				var roman: String = ["", "I", "II", "III"][clampi(ast_tier, 1, 3)]
				_show_toast("CLASS %s DENSE ASTEROID — REQUIRES PROSPECTOR MINING HEAD T%d (CARRIER HANGAR [H])!" % [roman, ast_tier])
			return
		var head_mult := float(GameCatalog.MINING_HEAD_TIERS[my_tier]["power_mult"]) * UniverseState.get_bp_mining_mult()
		is_mining_asteroid = true
		ast["hp"] = float(ast["hp"]) - delta * m_power * head_mult
		if float(ast["hp"]) <= 0.0:
			ast["mined"] = true
			UniverseState.mined_asteroids[String(ast["id"])] = true
			NetworkClient.send_room_event("mine_asteroid", {"asteroid_id": String(ast["id"])})
			var otype := String(ast["ore_type"])
			var frontier_mult := UniverseState.get_frontier_richness_mult(UniverseState.current_gx, UniverseState.current_gy)
			var raw_amt := maxi(1, int(roundf(float(ast["yield_amount"]) * float(spec["mining_yield_mult"]) * frontier_mult * UniverseState.get_bp_mining_mult() * UniverseState.get_station_yield_mult())))
			var added := UniverseState.add_ore(otype, raw_amt)
			var oname := String(GameCatalog.ORES[otype]["name"]).to_upper()
			if added > 0:
				var ocol: Color = GameCatalog.ORES[otype]["color"]
				var apos := UniverseGenerator.get_asteroid_position(ast, _sim_time)
				SynthAudio.play("mine_pop", -6.0, randf_range(0.92, 1.12))
				_add_shake(3.0)
				_spawn_fx_burst(apos, ocol, 14, 105.0, "+%d %s" % [added, oname.left(3)])
				_show_toast("MINED CLASS %d ASTEROID: +%d %s (%d/%d CARGO)" % [ast_tier, added, oname, UniverseState.get_cargo_used(), UniverseState.get_cargo_cap()])
				UniverseState.record_charter_step("mine_or_scoop")
			else:
				_show_toast("CARGO HOLD FULL! DOCK AT CITADEL CARRIER [E] TO UNLOAD!")


func _evaluate_ship_environment(delta: float) -> void:
	in_mass_lock = false
	mass_lock_body_name = ""
	is_scooping = false
	scoop_body_name = ""
	scoop_body_index = -1
	scoop_rate_active = 0.0
	scoop_status_msg = ""
	in_scoop_zone_body = -1
	nearest_landable_index = -1
	nearest_landable_rel_speed = 9999.0
	nearest_refinery_body_index = -1
	nearest_refinery_fuel = 0.0
	var nearest_refinery_dist := 99999.0
	nearest_planet_index = -1
	var nearest_planet_dist := 99999.0
	nearest_wreck_index = -1
	var nearest_wreck_dist := 135.0
	for wi in range(salvage_wrecks.size()):
		var w: Dictionary = salvage_wrecks[wi]
		if bool(w.get("claimed", false)):
			continue
		var wd := ship_particle.position.distance_to(_get_wreck_position(w))
		if wd < nearest_wreck_dist:
			nearest_wreck_dist = wd
			nearest_wreck_index = wi

	# Evaluate live Solar Flare phase & Planetary Shadow Cover (docked inside Station/Citadel = 100% shielded!)
	solar_flare_state = UniverseState.get_solar_flare_state(UniverseState.current_gx, UniverseState.current_gy)
	var flare_phase := String(solar_flare_state.get("phase", "calm"))
	var sheltered_in_dock := (docked_station_id != "" and station_dock_phase != "") or (docked_in_carrier and UniverseState.active_ship_class != "carrier")
	var shad := _check_planetary_shadow(ship_particle.position)
	if sheltered_in_dock:
		in_planetary_shadow = true
		shadow_body_name = "STATION HULL" if docked_station_id != "" else "CITADEL BAY"
	else:
		in_planetary_shadow = bool(shad["in_shadow"])
		shadow_body_name = String(shad["body_name"])
	if flare_phase != last_flare_phase:
		if flare_phase == "warning":
			SynthAudio.play("flare_alarm", -7.0)
			_show_toast("SOLAR FLARE DETECTED (%ds) — MOVE INTO A PLANET'S SHADOW CONE!" % int(solar_flare_state.get("phase_remaining_sec", 20)))
		elif flare_phase == "active":
			SynthAudio.play("flare_alarm", -5.0, 1.12)
			_add_shake(4.0)
			_show_toast("SOLAR FLARE SURGE ACTIVE! SEEK PLANETARY SHADOW COVER!")
		elif last_flare_phase == "active":
			_show_toast("SOLAR FLARE SUBSIDED — SPACE CLEAR!")
		last_flare_phase = flare_phase

	# Check Modular Lagrange Space Station docking proximity (tight node-accurate trigger so nearby planets stay landable!)
	nearest_station_id = ""
	nearest_station_rel_speed = 9999.0
	near_foundable_lp_id = ""
	var stations_here := UniverseState.get_system_stations(UniverseState.current_gx, UniverseState.current_gy)
	var occupied_lps: Dictionary = {}
	var best_stn_d := 999999.0
	var is_car_now := (UniverseState.active_ship_class == "carrier")
	var is_cs_now := (UniverseState.active_ship_class == "capship")
	var now_u_env := UniverseState.get_universal_time()
	for st in stations_here:
		occupied_lps[String(st.get("lagrange_id", ""))] = true
		var spv := _get_station_world_pos_vel(st)
		if not bool(spv["valid"]):
			continue
		var st_pos: Vector2 = spv["pos"]
		var dnode := StationRenderer.find_best_dock_node(st, st_pos, is_car_now, now_u_env, ship_particle.position, "", is_cs_now)
		var d_core := ship_particle.position.distance_to(st_pos)
		var d_bay := ship_particle.position.distance_to(dnode["bay_pos"]) if not dnode.is_empty() else d_core
		var d_app := ship_particle.position.distance_to(dnode["approach_pos"]) if not dnode.is_empty() else d_core
		var eff_d := minf(d_bay, d_app) if (is_cs_now and not dnode.is_empty()) else minf(minf(d_bay, d_app), d_core)
		var node_trigger_r := 148.0 if is_cs_now else (96.0 if is_car_now else 68.0)
		var hull_trigger_r := (105.0 if dnode.is_empty() else 0.0) if is_cs_now else (64.0 if is_car_now else 46.0)
		if (minf(d_bay, d_app) <= node_trigger_r or d_core <= hull_trigger_r) and eff_d < best_stn_d:
			best_stn_d = eff_d
			nearest_station_id = String(st.get("id", ""))
			nearest_station_rel_speed = (ship_particle.velocity - (spv["vel"] as Vector2)).length()
	if nearest_station_id == "":
		var best_lp_d := 240.0
		for lp in lagrange_points:
			var lid := String(lp.get("id", ""))
			if occupied_lps.has(lid):
				continue
			var ld := ship_particle.position.distance_to(UniverseGenerator.get_lagrange_position(lp, _sim_time))
			if ld < best_lp_d:
				best_lp_d = ld
				near_foundable_lp_id = lid

	# Check Citadel Carrier docking proximity (Sovereign Capital Ships NEVER dock inside a Citadel Carrier!)
	near_carrier_dock = false
	carrier_rel_speed = 9999.0
	if carrier_particle != null and UniverseState.active_ship_class != "carrier" and UniverseState.active_ship_class != "capship":
		var dock_r: float = float(GameCatalog.SHIPS["carrier"]["docking_radius"])
		var d_car := ship_particle.position.distance_to(carrier_particle.position)
		if d_car < dock_r:
			near_carrier_dock = true
			carrier_rel_speed = (ship_particle.velocity - carrier_particle.velocity).length()

	for i in range(bodies.size()):
		var b: Dictionary = bodies[i]
		var b_pos := UniverseGenerator.get_body_position(bodies, i, _sim_time)
		var b_vel := UniverseGenerator.get_body_velocity(bodies, i, _sim_time)
		var delta_pos := ship_particle.position - b_pos
		var dist := delta_pos.length()
		var radius := float(b["radius"])

		if i > 0 and dist < nearest_planet_dist and dist < radius * 6.0:
			nearest_planet_dist = dist
			nearest_planet_index = i

		if dist < float(b["mass_lock_radius"]):
			in_mass_lock = true
			mass_lock_body_name = String(b["name"])

		if bool(b["scoopable"]) and dist < float(b["scoop_radius"]) and dist > radius:
			in_scoop_zone_body = i
			scoop_body_name = String(b["name"])
			var scoop_tier := UniverseState.get_effective_ramscoop_tier()
			var scoop_def: Dictionary = GameCatalog.RAMSCOOP_TIERS[scoop_tier]
			var is_star_body := bool(b["is_star"])
			var in_inner_corona := is_star_body and dist < float(b.get("corona_inner_radius", radius * 1.50))

			# Thermal heat builds regardless of whether you have a scoop when diving into a Star!
			var base_heat := GameCatalog.ft("corona_inner_heat", 48.0) if in_inner_corona else (GameCatalog.ft("corona_outer_heat", 26.0) if is_star_body else GameCatalog.ft("gas_scoop_heat", 8.0))
			if scoop_tier > 0 or is_star_body:
				UniverseState.heat = minf(100.0, UniverseState.heat + base_heat * float(scoop_def["heat_mult"]) * UniverseState.get_bp_heat_mult() * delta)

			if scoop_tier <= 0:
				scoop_status_msg = "NO RAMSCOOP INSTALLED (USE PROSPECTOR MINER OR MOUNT ON HAULER)"
			else:
				var rate := float(scoop_def["inner_star_rate"]) if in_inner_corona else (float(scoop_def["outer_star_rate"]) if is_star_body else float(scoop_def["gas_rate"]))
				if rate <= 0.01:
					scoop_status_msg = "INNER CORONA TOO HOT FOR T%d SCOOP — UPGRADE TO T2/T3 RAMSCOOP!" % scoop_tier
				else:
					is_scooping = true
					UniverseState.record_charter_step("mine_or_scoop")
					scoop_body_index = i
					scoop_rate_active = rate
					if UniverseState.fuel >= UniverseState.max_fuel - 0.2:
						scoop_status_msg = "TANK FULL (%.0f/%.0f) — DOCK AT CARRIER TO PUMP FUEL!" % [UniverseState.fuel, UniverseState.max_fuel]
					else:
						UniverseState.fuel = minf(UniverseState.max_fuel, UniverseState.fuel + rate * delta)
						var zone_lbl := "DEEP CORONA" if in_inner_corona else ("STAR CORONA" if is_star_body else "ATMOSPHERE")
						scoop_status_msg = "RAMSCOOP T%d (%s): +%.0f FUEL/s" % [scoop_tier, zone_lbl, rate]

		if bool(b["landable"]) and dist < float(b.get("landing_radius", radius * 2.2)):
			var rel_spd := (ship_particle.velocity - b_vel).length()
			if nearest_landable_index == -1 or dist < ship_particle.position.distance_to(UniverseGenerator.get_body_position(bodies, nearest_landable_index, _sim_time)):
				nearest_landable_index = i
				nearest_landable_rel_speed = rel_spd

		# Orbital Refinery Fuel Link: any ship (including Citadel Carrier!) in orbit above a powered Fuel Refinery can refuel directly!
		if i > 0 and UniverseState.body_has_outpost(UniverseState.current_gx, UniverseState.current_gy, i):
			var refuel_range := maxf(radius * 4.8, float(b.get("landing_radius", radius * 2.2)) * 1.9)
			if dist <= refuel_range or orbit_lock_body_index == i:
				var oy_ref: Dictionary = _outpost_yield_cache.get(i, {})
				if oy_ref.is_empty():
					oy_ref = UniverseState.compute_outpost_yield(UniverseState.current_gx, UniverseState.current_gy, i)
					_outpost_yield_cache[i] = oy_ref
				var pend_f := float(oy_ref.get("pending_fuel", 0.0))
				if pend_f >= 1.0 and dist < nearest_refinery_dist:
					nearest_refinery_dist = dist
					nearest_refinery_body_index = i
					nearest_refinery_fuel = pend_f

		# Only Stars physically eject ships on photosphere impact; planets & moons sit on a deeper orbital plane beneath ships & stations!
		if bool(b["is_star"]) and dist < radius + 8.0:
			var normal := delta_pos.normalized() if dist > 0.01 else Vector2.RIGHT
			ship_particle.position = b_pos + normal * (radius + 8.5)
			UniverseState.hull = maxf(0.0, UniverseState.hull - 38.0)
			UniverseState.heat = 100.0
			ship_particle.velocity = b_vel + normal * 170.0
			SynthAudio.play("impact_thud", -3.0, 0.78)
			_add_shake(8.5)
			_spawn_fx_burst(ship_particle.position, Color(1.0, 0.48, 0.16), 18, 145.0, "CORONA!")
			_show_toast("CORONA IMPACT! EMERGENCY EJECT!")

	var flare_phase_now := String(solar_flare_state.get("phase", "calm"))
	if planet_visual_layer != null:
		var target_star_fl := 1.0 if flare_phase_now == "active" else (0.48 if flare_phase_now == "warning" else 0.0)
		planet_visual_layer.set_star_flare_intensity(target_star_fl)
	# Keep bottom StationPanel tucked away & show backdrop dimmer whenever a centered modal is open!
	var any_center_modal := _has_centered_modal_open()
	if station_panel != null:
		var want_stn_vis := station_panel_open and not any_center_modal
		if station_panel.visible != want_stn_vis:
			station_panel.visible = want_stn_vis
	if modal_dimmer != null and modal_dimmer.visible != any_center_modal:
		modal_dimmer.visible = any_center_modal
	var vp_now := get_viewport_rect().size
	if vp_now != _last_modal_vp_size and vp_now.x > 100.0:
		_last_modal_vp_size = vp_now
		_clamp_all_modals_to_viewport(vp_now)
	var flare_active_sunlit := flare_phase_now == "active" and not in_planetary_shadow and not sheltered_in_dock
	var target_flare_exp := 1.0 if flare_active_sunlit else (0.28 if (String(solar_flare_state.get("phase", "calm")) == "warning" and not in_planetary_shadow and not sheltered_in_dock) else 0.0)
	flare_exposure_intensity = lerpf(flare_exposure_intensity, target_flare_exp, minf(1.0, delta * (3.2 if target_flare_exp > flare_exposure_intensity else 4.5)))
	if flare_vignette_rect != null and flare_vignette_mat != null:
		flare_vignette_rect.visible = flare_exposure_intensity > 0.015
		if flare_vignette_rect.visible:
			flare_vignette_mat.set_shader_parameter("intensity", flare_exposure_intensity)
			flare_vignette_mat.set_shader_parameter("heat_ratio", clampf(UniverseState.heat / 100.0, 0.0, 1.0))
	if sheltered_in_dock:
		UniverseState.heat = maxf(0.0, UniverseState.heat - 45.0 * delta)
	elif flare_active_sunlit:
		var is_big_hull := (UniverseState.active_ship_class == "carrier" or UniverseState.active_ship_class == "capship")
		var flare_heat := (GameCatalog.ft("flare_heat_carrier", 14.0) if is_big_hull else GameCatalog.ft("flare_heat_ship", 26.0)) * UniverseState.get_bp_heat_mult()
		UniverseState.heat = minf(100.0, UniverseState.heat + flare_heat * delta)
		shake_strength = maxf(shake_strength, (1.55 + clampf(UniverseState.heat / 100.0, 0.0, 1.0) * 1.65) * flare_exposure_intensity)
		if UniverseState.heat >= GameCatalog.ft("flare_hull_heat_threshold", 75.0):
			UniverseState.hull = maxf(0.0, UniverseState.hull - GameCatalog.ft("flare_hull_dmg_per_sec", 5.5) * delta)

	if not sheltered_in_dock:
		if in_scoop_zone_body < 0 and not flare_active_sunlit:
			UniverseState.heat = maxf(0.0, UniverseState.heat - 18.0 * delta)
		elif UniverseState.heat >= 98.0:
			UniverseState.hull = maxf(0.0, UniverseState.hull - 14.0 * delta)

	if UniverseState.hull <= 0.0:
		_on_player_ship_destroyed()

	# Keep live physicalized inventory access flags synced with exact orbital proximity!
	UniverseState.active_citadel_accessible = (UniverseState.active_ship_class == "carrier") or near_carrier_dock or docked_in_carrier
	UniverseState.active_docked_station_id = docked_station_id if station_dock_phase == "docked" else ""


func _update_blink_preview() -> void:
	var max_range: float = UniverseState.get_effective_blink_range()
	var min_range := 65.0

	var aim_vec: Vector2
	if Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
		aim_vec = get_global_mouse_position() - ship_particle.position
	else:
		var dist := lerpf(min_range, max_range, blink_charge)
		aim_vec = Vector2.RIGHT.rotated(ship_angle) * dist

	var clamped_len := clampf(aim_vec.length(), min_range, max_range)
	var dir := aim_vec.normalized() if aim_vec.length() > 1.0 else Vector2.RIGHT.rotated(ship_angle)
	blink_target_world = ship_particle.position + dir * clamped_len

	blink_blocked_reason = ""
	if in_mass_lock:
		blink_blocked_reason = "MASS-LOCKED BY %s" % mass_lock_body_name.to_upper()
	else:
		for i in range(bodies.size()):
			var b: Dictionary = bodies[i]
			var b_pos := UniverseGenerator.get_body_position(bodies, i, _sim_time)
			if blink_target_world.distance_to(b_pos) < float(b["radius"]) + 24.0:
				blink_blocked_reason = "TARGET INSIDE %s" % String(b["name"]).to_upper()
				break

	var sim_p := VerletParticle.new(blink_target_world.x, blink_target_world.y, ship_particle.velocity.x, ship_particle.velocity.y, ship_particle.mass)
	sim_p.acceleration = UniverseGenerator.compute_gravity_at(bodies, sim_p.position, _sim_time)
	var res := _simulate_verlet_arc(sim_p, 95, 0.065)
	blink_ghost_points = res["points"]
	blink_ghost_collision = res["collision"]


func _update_precision_zoom() -> void:
	var star: Dictionary = bodies[0]
	var star_r: float = float(star["radius"])
	var star_scoop_r: float = float(star["scoop_radius"])
	var d_star := ship_particle.position.length()
	star_altitude = maxf(0.0, d_star - star_r)

	var was_active := precision_zone_active
	precision_zone_active = false
	precision_zone_label = ""
	in_corona_approach = false
	var desired_auto_zoom := target_zoom

	# Priority 1: Star Corona Approach -> glide into crisp close-up + fine handling!
	if d_star < star_scoop_r * 1.42:
		in_corona_approach = true
		precision_zone_active = true
		precision_zone_label = "SOLAR CORONA PRECISION (ALT %.0fm)" % star_altitude
		var depth := clampf(1.0 - (d_star - star_r) / maxf(star_scoop_r * 1.42 - star_r, 1.0), 0.0, 1.0)
		desired_auto_zoom = lerpf(0.85, 1.45, depth)
	# Priority 2: Gas Giant Atmosphere or Landable Planet Approach
	elif is_scooping:
		precision_zone_active = true
		precision_zone_label = "ATMOSPHERE SCOOP PRECISION"
		desired_auto_zoom = 1.15
	elif nearest_landable_index > 0:
		precision_zone_active = true
		precision_zone_label = "LANDING APPROACH PRECISION"
		desired_auto_zoom = 1.05
	elif near_carrier_dock:
		precision_zone_active = true
		precision_zone_label = "CARRIER DOCK PRECISION"
		desired_auto_zoom = 1.15

	if not precision_zone_active and was_active:
		manual_zoom_override = false

	if precision_zoom_enabled and precision_zone_active and not manual_zoom_override and not camera_free_pan:
		target_zoom = maxf(target_zoom, desired_auto_zoom)


func _compute_ghost_arcs() -> void:
	var res := _simulate_verlet_arc(ship_particle.duplicate_particle(), 180, 0.085)
	ghost_points = res["points"]
	ghost_collision = res["collision"]
	ghost_collision_pos = res["collision_pos"]

	if carrier_particle != null:
		var cres := _simulate_verlet_arc(carrier_particle.duplicate_particle(), 110, 0.10)
		carrier_ghost_points = cres["points"]
		carrier_ghost_collision = cres["collision"]
	else:
		carrier_ghost_points.clear()
		carrier_ghost_collision = false


func _simulate_verlet_arc(sim_p: VerletParticle, steps: int, dt: float) -> Dictionary:
	return OrbitalAutopilot.simulate_verlet_arc(bodies, sim_p, _sim_time, steps, dt)


func _update_hud() -> void:
	var spec := UniverseState.get_ship_spec()
	var speed := ship_particle.velocity.length()
	var peer_cnt := NetworkClient.get_room_peer_count()
	var online_str := "OFFLINE"
	if NetworkClient.is_online:
		if NetworkClient.ws_connected:
			online_str = "LIVE WS (%d)" % (peer_cnt + 1) if peer_cnt > 0 else "LIVE WS"
		else:
			online_str = "LIVE HTTP"
	var cargo_str := ""
	if UniverseState.active_ship_class == "capship":
		cargo_str = "%d/%d" % [UniverseState.get_vault_used(), UniverseState.get_capship_vault_cap()]
	elif UniverseState.active_ship_class == "carrier":
		cargo_str = "%d/%d" % [UniverseState.get_vault_used(), UniverseState.get_carrier_vault_cap()]
	else:
		cargo_str = "%d/%d" % [UniverseState.get_cargo_used(), UniverseState.get_cargo_cap()]

	var nav_str := ""
	if lagrange_lock_id != "":
		var lp := _find_lagrange_by_id(lagrange_lock_id)
		if not lp.is_empty():
			nav_str = "  •  HOLD %s" % String(lp["label"]).to_upper()
	elif orbit_lock_body_index >= 0 and orbit_lock_body_index < bodies.size():
		nav_str = "  •  ORBIT %s" % String(bodies[orbit_lock_body_index]["name"]).to_upper()
	elif autopilot_active:
		nav_str = "  •  PATH → %s (%.0fs)" % [nav_target_label.to_upper(), autopilot_eta]
	elif nav_target_type != "":
		nav_str = "  •  TGT %s" % nav_target_label.to_upper()

	var bloom_badge := "  ✦ BLOOM" if sector_bloom_active else ""
	if sector_security.is_empty():
		sector_security = UniverseState.compute_system_security(UniverseState.current_gx, UniverseState.current_gy)
	var sec_badge := "SEC %.1f %s" % [float(sector_security.get("rating", 0.0)), String(sector_security.get("short", "FRONTIER"))]
	var fac_badge := "  •  ☠ %s" % String(sector_faction.get("short", "ALIEN")) if bool(sector_faction.get("present", false)) else ""
	hud_top_left.text = "%s (%d,%d)  •  [%s]%s  •  %s%s" % [
		String(system_data.get("name", "")).to_upper(),
		UniverseState.current_gx, UniverseState.current_gy,
		sec_badge,
		fac_badge,
		String(spec["name"]).to_upper(),
		bloom_badge,
	]
	var wd := space_combat.get_weapon_def()
	var tow_tag := "  •  ⛓ TOWING" if space_combat.tow_active else ""
	var rcs_tag := "  •  ⇄ RCS STRAFE" if (InputBindings.using_gamepad and Input.is_action_pressed("fine_control") and not station_panel_open) else ""
	hud_sub_label.text = "SPD %.0f m/s  •  SHD %.0f/%.0f  •  WPN %s  •  CARGO %s%s%s%s" % [
		speed,
		space_combat.ship_shield,
		space_combat.ship_max_shield,
		String(wd.get("short", "LASER")),
		cargo_str,
		tow_tag,
		rcs_tag,
		nav_str,
	]
	if InputBindings.device_change_seq != _last_dev_seq:
		_last_dev_seq = InputBindings.device_change_seq
		_last_cruise_mode = -1
		_last_station_style_sig = ""
		if btn_dock_hangar != null:
			btn_dock_hangar.text = InputBindings.btn("HANGAR", "H", "Y")
		if btn_dock_beacon != null:
			btn_dock_beacon.text = InputBindings.btn("BEACON", "B", "")
		if btn_dock_galaxy != null:
			btn_dock_galaxy.text = InputBindings.btn("GALAXY", "M", "VIEW")
		if btn_dock_center != null:
			btn_dock_center.text = InputBindings.btn("CENTER", "C", "L3")
		if btn_stn_hangar != null:
			btn_stn_hangar.text = InputBindings.btn("⊞ CITADEL HANGAR", "H", "Y")
		if btn_stn_board != null:
			btn_stn_board.text = InputBindings.btn("🚶 BOARD INTERIOR", "I", "")
		if btn_stn_build_mode != null:
			btn_stn_build_mode.text = InputBindings.btn("🔨 BUILD MODE", "B", "Y")
		if btn_stn_center != null:
			btn_stn_center.text = InputBindings.btn("◎ CENTER", "C", "L3")
		if btn_stn_undock != null:
			btn_stn_undock.text = InputBindings.btn("▲ UNDOCK", "F / ESC", "B")
		if btn_stn_build_salvage != null:
			btn_stn_build_salvage.text = InputBindings.btn("✕ SALVAGE", "X", "R3")
		if btn_stn_build_center != null:
			btn_stn_build_center.text = InputBindings.btn("◎ CENTER", "C", "L3")
		if btn_stn_build_done != null:
			btn_stn_build_done.text = InputBindings.btn("✓ DONE", "B / ESC", "B")
	if btn_dock_weapon != null:
		btn_dock_weapon.text = InputBindings.btn("⚡ %s" % String(wd.get("short", "LASER")), "TAB", "LT+D→")
	if btn_dock_tow != null:
		btn_dock_tow.text = InputBindings.btn("✕ RELEASE TOW", "T", "LT+D←") if space_combat.tow_active else InputBindings.btn("⛓ TOW", "T", "LT+D←")

	# Glanceable color-coded bar gauges
	var fuel_pct := UniverseState.fuel / maxf(UniverseState.max_fuel, 1.0)
	var hull_pct := UniverseState.hull / maxf(UniverseState.max_hull, 1.0)
	var f_col := TerminalUI.ACCENT_RED if fuel_pct < 0.20 else (TerminalUI.ACCENT_GREEN if is_scooping else TerminalUI.ACCENT_CYAN)
	var h_col := TerminalUI.ACCENT_RED if hull_pct < 0.30 else (TerminalUI.ACCENT_AMBER if hull_pct < 0.60 else TerminalUI.ACCENT_GREEN)
	var t_col := TerminalUI.ACCENT_RED if UniverseState.heat > 72.0 else TerminalUI.ACCENT_AMBER
	var w_col := TerminalUI.ACCENT_CYAN if UniverseState.warp_charge >= 99.0 else TerminalUI.ACCENT_VIOLET
	TerminalUI.update_gauge(gauge_fuel, UniverseState.fuel, UniverseState.max_fuel, "%.0f/%.0f" % [UniverseState.fuel, UniverseState.max_fuel], f_col)
	TerminalUI.update_gauge(gauge_hull, UniverseState.hull, UniverseState.max_hull, "%.0f/%.0f" % [UniverseState.hull, UniverseState.max_hull], h_col)
	TerminalUI.update_gauge(gauge_heat, UniverseState.heat, 100.0, "%2.0f%%" % UniverseState.heat, t_col)
	TerminalUI.update_gauge(gauge_warp, UniverseState.warp_charge, 100.0, "%3.0f%%" % UniverseState.warp_charge, w_col)

	var st_tier := UniverseState.get_standing_tier(UniverseState.standing, UniverseState.bounty_cr, UniverseState.is_pilot_criminal())
	var st_str := "⚠ WANTED %d Cr" % UniverseState.bounty_cr if UniverseState.bounty_cr > 0 else (
		"⚠ CRIMINAL" if UniverseState.is_pilot_criminal() else "%s (%+d)" % [String(st_tier.get("label", "NEUTRAL")), UniverseState.standing]
	)
	hud_top_right.text = (
		"%s  •  %s  •  %s  •  %d Cr\n" % [UniverseState.player_name.to_upper(), st_str, online_str, UniverseState.credits]
		+ "HOLD Fe:%d Ti:%d Cry:%d  |  VAULT Fe:%d Ti:%d Cry:%d" % [
			int(UniverseState.inventory.get("iron", 0)),
			int(UniverseState.inventory.get("titanium", 0)),
			int(UniverseState.inventory.get("crystal", 0)),
			int(UniverseState.carrier_vault.get("iron", 0)),
			int(UniverseState.carrier_vault.get("titanium", 0)),
			int(UniverseState.carrier_vault.get("crystal", 0)),
		]
	)

	# --- Bottom Contextual Action Dock (shows ONLY valid actions right now — stays hidden during Apollo Descent / Ascent!) ---
	action_dock_panel.visible = (not station_panel_open) and (not descent_active) and (not ascent_active)
	var primary_mode := ""
	var prefer_carrier := _should_prefer_carrier_over_station()
	var prefer_planet := _should_prefer_planet_over_station()
	var act_k := InputBindings.hint("F", "A")
	var brk_k := InputBindings.hint("R", "B")
	var mine_k := InputBindings.hint("F", "X")
	var path_k := InputBindings.hint("G", "L3")
	var cruise_k := InputBindings.hint("V", "LB")
	var orb_k := InputBindings.hint("O", "R3")
	if nearest_wreck_index >= 0 and nearest_wreck_index < salvage_wrecks.size():
		primary_mode = "salvage"
		btn_dock_primary.text = "✦ SALVAGE [%s]" % act_k
		btn_dock_primary.visible = true
	elif prefer_carrier:
		if carrier_rel_speed <= dock_max_rel_speed:
			primary_mode = "dock_ok"
			btn_dock_primary.text = "⬡ DOCK CITADEL [%s]" % act_k
		else:
			primary_mode = "dock_fast"
			btn_dock_primary.text = "BRAKE <%.0f [%s]" % [dock_max_rel_speed, brk_k]
		btn_dock_primary.visible = true
	elif nearest_station_id != "" and station_dock_phase == "" and not prefer_planet:
		if nearest_station_rel_speed <= dock_max_rel_speed:
			primary_mode = "station_ok"
			btn_dock_primary.text = "❖ DOCK STATION [%s]" % act_k
		else:
			primary_mode = "station_fast"
			btn_dock_primary.text = "BRAKE <%.0f [%s]" % [dock_max_rel_speed, brk_k]
		btn_dock_primary.visible = true
	elif near_carrier_dock and UniverseState.active_ship_class != "carrier" and not prefer_planet:
		if carrier_rel_speed <= dock_max_rel_speed:
			primary_mode = "dock_ok"
			btn_dock_primary.text = "⬡ DOCK CITADEL [%s]" % act_k
		else:
			primary_mode = "dock_fast"
			btn_dock_primary.text = "BRAKE <%.0f [%s]" % [dock_max_rel_speed, brk_k]
		btn_dock_primary.visible = true
	elif nearest_landable_index > 0 and bool(spec["can_land"]):
		if nearest_landable_rel_speed <= landing_max_rel_speed:
			primary_mode = "land_ok"
			btn_dock_primary.text = "▼ LAND [%s]" % act_k
		else:
			primary_mode = "land_fast"
			btn_dock_primary.text = "BRAKE <%.0f [%s]" % [landing_max_rel_speed, brk_k]
		btn_dock_primary.visible = true
	else:
		btn_dock_primary.visible = false

	if primary_mode != _last_primary_mode:
		_last_primary_mode = primary_mode
		if primary_mode.ends_with("_fast"):
			TerminalUI.style_pill_button(btn_dock_primary, TerminalUI.ACCENT_AMBER, true)
		else:
			TerminalUI.style_pill_button(btn_dock_primary, TerminalUI.ACCENT_GREEN, true)

	btn_dock_refuel.visible = (
		nearest_refinery_body_index > 0
		and nearest_refinery_fuel >= 1.0
		and UniverseState.fuel < UniverseState.max_fuel - 0.5
	)
	if btn_dock_refuel.visible:
		var take_preview := int(floor(minf(nearest_refinery_fuel, UniverseState.max_fuel - UniverseState.fuel)))
		btn_dock_refuel.text = "⛽ REFUEL +%d" % maxi(1, take_preview)
		btn_dock_refuel.disabled = refinery_collecting_in_flight

	btn_dock_mine.visible = (mining_target_index >= 0)
	if not btn_dock_mine.visible:
		dock_mining_held = false
	btn_dock_mine.text = "◈ MINING..." if is_mining_asteroid else ("◈ MINE [%s]" % mine_k)

	btn_dock_autopath.visible = (nav_target_type != "" or autopilot_active)
	btn_dock_autopath.text = ("✕ STOP PATH [%s]" % path_k) if autopilot_active else ("◎ PATH [%s]" % path_k)

	btn_dock_cruise.visible = (dock_anim_phase == "" and station_dock_phase == "")
	var cruise_mode := 2 if (supercruise_active and supercruise_spool_t >= 0.85) else (1 if supercruise_active else 0)
	if cruise_mode != _last_cruise_mode:
		_last_cruise_mode = cruise_mode
		if cruise_mode == 2:
			btn_dock_cruise.text = "» CRUISE ON [%s]" % cruise_k
			TerminalUI.style_pill_button(btn_dock_cruise, TerminalUI.ACCENT_VIOLET, true)
		elif cruise_mode == 1:
			btn_dock_cruise.text = "» SPOOLING..."
			TerminalUI.style_pill_button(btn_dock_cruise, TerminalUI.ACCENT_VIOLET, true)
		else:
			btn_dock_cruise.text = "» CRUISE [%s]" % cruise_k
			TerminalUI.style_pill_button(btn_dock_cruise, TerminalUI.ACCENT_VIOLET, false)

	var near_lp := (nav_target_type == "lagrange")
	if not near_lp and ship_particle != null:
		for lp in lagrange_points:
			if ship_particle.position.distance_to(UniverseGenerator.get_lagrange_position(lp, _sim_time)) < 280.0:
				near_lp = true
				break
	if lagrange_lock_id != "" or orbit_lock_body_index >= 0:
		btn_dock_orbit.text = "✕ RELEASE [%s]" % orb_k
	elif near_lp:
		btn_dock_orbit.text = "◇ L-HOLD [%s]" % orb_k
	else:
		btn_dock_orbit.text = "○ ORBIT [%s]" % orb_k

	btn_dock_hangar.visible = (UniverseState.active_ship_class == "carrier") or (UniverseState.active_ship_class == "capship") or near_carrier_dock
	if btn_dock_lightbar != null:
		btn_dock_lightbar.visible = (UniverseState.active_ship_class == "carrier")
		if btn_dock_lightbar.visible:
			btn_dock_lightbar.text = InputBindings.btn("🔦 LIGHT ON" if citadel_lightbar_on else "🔦 LIGHTBAR", "K", "")
	if btn_dock_board_capship != null:
		var can_board_cs := _can_board_capship_decks()
		btn_dock_board_capship.visible = can_board_cs
		if can_board_cs:
			btn_dock_board_capship.text = InputBindings.btn("🚶 BOARD CAPSHIP", "I", "")
	btn_dock_station.visible = (near_foundable_lp_id != "" and nearest_station_id == "")
	if btn_dock_station.visible:
		var lp_f := _find_lagrange_by_id(near_foundable_lp_id)
		var lp_c := String(lp_f.get("code", "LP"))
		var csp: Dictionary = GameCatalog.STATION_MODULES.get("core_hub", {})
		btn_dock_station.text = "❖ FOUND %s STATION" % lp_c
		btn_dock_station.tooltip_text = "Anchor Modular Space Station Core Hub at %s (Fe:%d Ti:%d Cry:%d)" % [
			String(lp_f.get("label", lp_c)),
			int(csp.get("cost_iron", 40)),
			int(csp.get("cost_titanium", 16)),
			int(csp.get("cost_crystal", 6)),
		]
	btn_dock_center.visible = camera_free_pan
	var lm_short := ["L:OFF", "L:NEAR", "L:ALL"]
	btn_dock_lagrange.text = lm_short[lagrange_view_mode]

	# --- Auto-hiding Toast / Alert Banner (only shows urgent alerts or active toasts!) ---
	var f_phase := String(solar_flare_state.get("phase", "calm"))
	var f_rem := int(solar_flare_state.get("phase_remaining_sec", 0))
	var alert_txt := ""
	if toast_timer > 0.0:
		alert_txt = toast_text
	elif f_phase == "active":
		alert_txt = "SOLAR FLARE (%ds) — SAFE IN %s SHADOW" % [f_rem, shadow_body_name.to_upper()] if in_planetary_shadow else "⚠ SOLAR FLARE (%ds) — HIDE IN A BLUE SHADOW CONE!" % f_rem
	elif f_phase == "warning":
		alert_txt = "SOLAR FLARE IN %ds — SAFE IN SHADOW" % f_rem if in_planetary_shadow else "⚠ SOLAR FLARE IN %ds — MOVE TO PLANET SHADOW / L2!" % f_rem
	elif in_scoop_zone_body >= 0 and scoop_status_msg != "":
		alert_txt = scoop_status_msg

	bottom_banner.visible = (alert_txt != "")
	if bottom_banner.visible:
		hud_bottom.text = alert_txt
		var bb_bottom := -62.0
		if descent_active and descent_dsky_panel != null and descent_dsky_panel.visible:
			bb_bottom = -142.0
		elif station_panel != null and station_panel.visible:
			bb_bottom = -maxf(120.0, station_panel.size.y + 18.0)
		bottom_banner.offset_bottom = bb_bottom
		bottom_banner.offset_top = bb_bottom - 32.0


func _update_edge_radar() -> void:
	if edge_radar == null or ship_particle == null or bodies.is_empty():
		return
	var cam_center := camera.get_screen_center_position()
	var vp := get_viewport_rect().size
	var zoom_x := maxf(camera.zoom.x, 0.01)
	var half_w := (vp.x * 0.5) / zoom_x * 0.94
	var half_h := (vp.y * 0.5) / zoom_x * 0.94
	var markers: Array[Dictionary] = []

	var try_add := func(wpos: Vector2, icon: String, label: String, col: Color) -> void:
		var rel := wpos - cam_center
		if absf(rel.x) <= half_w and absf(rel.y) <= half_h:
			return
		markers.append({
			"dir": rel.normalized(),
			"dist": ship_particle.position.distance_to(wpos),
			"icon": icon,
			"label": label,
			"color": col,
		})

	# 0. Modular Lagrange Space Stations
	for st in UniverseState.get_system_stations(UniverseState.current_gx, UniverseState.current_gy):
		var spv := _get_station_world_pos_vel(st)
		if bool(spv["valid"]):
			try_add.call(spv["pos"], "❖", String(st.get("name", "STATION")).to_upper().left(11), Color(0.45, 0.96, 1.0))

	# 1. Parked Citadel Carrier (highest priority!)
	if carrier_particle != null and UniverseState.active_ship_class != "carrier":
		try_add.call(carrier_particle.position, "◆", "CITADEL", Color(0.35, 0.88, 1.0))

	# 2. Active Nav Target (planet, waypoint, beacon, wreck, lagrange)
	if nav_target_type != "":
		var nt := _get_nav_target_state()
		if bool(nt.get("valid", false)):
			var nt_col := Color(0.28, 1.0, 0.65) if autopilot_active else Color(0.76, 0.56, 1.0)
			try_add.call(nt["goal_pos"], "◎", nav_target_label.to_upper().left(12), nt_col)

	# 3. Unclaimed Drifting Salvage Wrecks
	for w in salvage_wrecks:
		if not bool(w.get("claimed", false)):
			try_add.call(_get_wreck_position(w), "▲", "SOS", Color(1.0, 0.78, 0.24))

	# 4. Star & Outpost Planets (plus up to 2 nearest regular planets for clean spatial bearings)
	var star_pos := UniverseGenerator.get_body_position(bodies, 0, _sim_time)
	try_add.call(star_pos, "★", String(bodies[0]["name"]).to_upper().left(10), Color(1.0, 0.72, 0.30))

	var nearest_reg: Array[Dictionary] = []
	for i in range(1, bodies.size()):
		var b: Dictionary = bodies[i]
		var bpos := UniverseGenerator.get_body_position(bodies, i, _sim_time)
		var bname := String(b["name"]).to_upper().left(11)
		if UniverseState.body_has_outpost(UniverseState.current_gx, UniverseState.current_gy, i):
			try_add.call(bpos, "■", bname, Color(0.98, 0.84, 0.30))
		elif int(b.get("parent_index", 0)) == 0:
			nearest_reg.append({"pos": bpos, "name": bname, "d": ship_particle.position.distance_to(bpos)})

	nearest_reg.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["d"]) < float(b["d"]))
	for pi in range(mini(2, nearest_reg.size())):
		try_add.call(nearest_reg[pi]["pos"], "●", String(nearest_reg[pi]["name"]), Color(0.58, 0.76, 0.94))

	edge_radar.set_markers(markers)


func _draw() -> void:
	SolarWorldRenderer.draw_world(self)


func _build_flare_vignette() -> void:
	var hud_node := get_node_or_null("HUD")
	if hud_node == null:
		return
	flare_vignette_rect = ColorRect.new()
	flare_vignette_rect.name = "FlareExposureVignette"
	flare_vignette_rect.visible = false
	flare_vignette_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	flare_vignette_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	var sh := Shader.new()
	sh.code = """
shader_type canvas_item;
uniform float intensity : hint_range(0.0, 1.0) = 0.0;
uniform float heat_ratio : hint_range(0.0, 1.0) = 0.0;
void fragment() {
	vec2 uv = UV * 2.0 - 1.0;
	float edge = clamp(length(uv * vec2(0.88, 1.0)) - 0.34, 0.0, 1.25);
	float pulse = 0.84 + 0.16 * sin(TIME * 5.2 + UV.y * 8.0);
	float shimmer = 0.92 + 0.08 * sin(TIME * 11.0 + UV.x * 18.0 + UV.y * 12.0);
	float vig = smoothstep(0.0, 1.05, edge) * pulse * shimmer;
	float wash = 0.11 * intensity;
	vec3 col = mix(vec3(1.0, 0.56, 0.14), vec3(1.0, 0.22, 0.08), clamp(heat_ratio * 0.75 + vig * 0.35, 0.0, 1.0));
	float alpha = clamp((wash + vig * 0.54) * intensity, 0.0, 0.68);
	COLOR = vec4(col, alpha);
}
"""
	flare_vignette_mat = ShaderMaterial.new()
	flare_vignette_mat.shader = sh
	flare_vignette_rect.material = flare_vignette_mat
	hud_node.add_child(flare_vignette_rect)
	hud_node.move_child(flare_vignette_rect, 0)


func _build_modal_dimmer() -> void:
	var hud_node := get_node_or_null("HUD")
	if hud_node == null or hangar_panel == null:
		return
	modal_dimmer = ColorRect.new()
	modal_dimmer.name = "ModalBackdropDimmer"
	modal_dimmer.visible = false
	modal_dimmer.color = Color(0.01, 0.02, 0.045, 0.54)
	modal_dimmer.set_anchors_preset(Control.PRESET_FULL_RECT)
	modal_dimmer.mouse_filter = Control.MOUSE_FILTER_STOP
	hud_node.add_child(modal_dimmer)
	hud_node.move_child(modal_dimmer, hangar_panel.get_index())


func _clamp_all_modals_to_viewport(vp: Vector2) -> void:
	TerminalUI.clamp_centered_modal(hangar_panel, 940.0, 540.0, vp)
	TerminalUI.clamp_centered_modal(ship_selector_panel, 820.0, 476.0, vp)
	TerminalUI.clamp_centered_modal(logistics_panel, 780.0, 470.0, vp)
	TerminalUI.clamp_centered_modal(trade_panel, 870.0, 484.0, vp)
	TerminalUI.clamp_centered_modal(security_panel, 760.0, 460.0, vp)
	TerminalUI.clamp_centered_modal(capship_panel, 770.0, 530.0, vp)
	TerminalUI.clamp_centered_modal(landing_picker_panel, 720.0, 460.0, vp)
	if descent_dsky_panel != null:
		var dw := minf(980.0, maxf(540.0, vp.x - 32.0))
		descent_dsky_panel.offset_left = -dw * 0.5
		descent_dsky_panel.offset_right = dw * 0.5
	if station_panel != null:
		var sw := minf(1120.0, maxf(640.0, vp.x - 32.0))
		station_panel.offset_left = -sw * 0.5
		station_panel.offset_right = sw * 0.5
	if action_dock_panel != null:
		var aw := minf(1080.0, maxf(540.0, vp.x - 28.0))
		action_dock_panel.offset_left = -aw * 0.5
		action_dock_panel.offset_right = aw * 0.5


func _draw_dotted_arc(pts: PackedVector2Array, base_color: Color) -> void:
	SolarWorldRenderer.draw_dotted_arc(self, pts, base_color)


func _add_shake(amount: float) -> void:
	shake_strength = minf(14.0, shake_strength + amount)


func _spawn_fx_burst(world_pos: Vector2, col: Color, count: int = 10, spd: float = 90.0, float_glyph: String = "") -> void:
	WorldFxHelper.spawn_burst(fx_bursts, world_pos, col, count, spd, float_glyph)


func _step_fx_and_audio(delta: float) -> void:
	WorldFxHelper.step_bursts(fx_bursts, delta)

	# Smoothly decay subtle camera shake
	if shake_strength > 0.05:
		shake_strength = lerpf(shake_strength, 0.0, clampf(delta * 10.5, 0.0, 1.0))
		camera.offset = Vector2(randf_range(-1.0, 1.0), randf_range(-1.0, 1.0)) * shake_strength
	else:
		shake_strength = 0.0
		camera.offset = Vector2.ZERO

	# Drive smooth continuous retro-terminal synth loops
	var thr_amt := 1.0 if is_thrusting else (0.5 if is_reversing else (0.42 if absf(strafe_input) > 0.05 and UniverseState.fuel > 0.0 else (0.14 if orbit_lock_rcs_active else 0.0)))
	if hangar_open or dock_anim_phase == "docked":
		thr_amt = 0.0
	var thr_pitch := 0.70 if UniverseState.active_ship_class == "carrier" else (0.85 if UniverseState.active_ship_class == "hauler" else 1.05)
	var mine_amt := 1.0 if (is_mining_asteroid and mining_blocked_tier == 0) else 0.0
	var sc_amt := 1.0 if is_scooping else 0.0
	var fl_phase := String(solar_flare_state.get("phase", "calm"))
	var fl_amt := (0.30 if in_planetary_shadow else 0.85) if fl_phase == "active" else 0.0
	SynthAudio.set_continuous_loops(thr_amt, thr_pitch, mine_amt, sc_amt, fl_amt)
	var ci: Dictionary = space_combat.get_combat_intensity()
	SynthAudio.set_combat_intensity(float(ci.get("intensity", 0.0)), bool(ci.get("is_boss", false)))


func _draw_fx_bursts(font: Font, label_scale: float) -> void:
	WorldFxHelper.draw_bursts(self, fx_bursts, font, label_scale)


# --- Milestone 6.1: Modular Lagrange Space Stations (Founding, Hybrid Docking & Snap-Socket Architect) ---
func _get_station_world_pos_vel(station: Dictionary) -> Dictionary:
	var lp := _find_lagrange_by_id(String(station.get("lagrange_id", "")))
	if lp.is_empty():
		return {"valid": false, "pos": Vector2.ZERO, "vel": Vector2.ZERO}
	return {
		"valid": true,
		"pos": UniverseGenerator.get_lagrange_position(lp, _sim_time),
		"vel": UniverseGenerator.get_lagrange_velocity(lp, _sim_time),
	}


func _build_station_architect_buttons() -> void:
	for child in station_modules_row.get_children():
		child.queue_free()
	station_module_buttons.clear()

	var mod_flow := HFlowContainer.new()
	mod_flow.alignment = FlowContainer.ALIGNMENT_CENTER
	mod_flow.add_theme_constant_override("h_separation", 6)
	mod_flow.add_theme_constant_override("v_separation", 5)
	station_modules_row.add_child(mod_flow)

	for mkey in GameCatalog.STATION_MODULE_ORDER:
		var sp: Dictionary = GameCatalog.STATION_MODULES[mkey]
		var btn := Button.new()
		btn.focus_mode = Control.FOCUS_NONE
		btn.text = "%s %s" % [String(sp.get("glyph", "■")), String(sp.get("name", mkey)).to_upper()]
		btn.tooltip_text = "%s (%ds build | Fe:%d Ti:%d Cry:%d) — %s" % [
			String(sp.get("name", mkey)),
			int(roundf(float(sp.get("build_duration_sec", 15.0)))),
			int(sp.get("cost_iron", 0)),
			int(sp.get("cost_titanium", 0)),
			int(sp.get("cost_crystal", 0)),
			String(sp.get("desc", "")),
		]
		var mod_col: Color = sp.get("color", TerminalUI.ACCENT_CYAN)
		TerminalUI.style_pill_button(btn, mod_col)
		btn.pressed.connect(func() -> void:
			station_salvage_mode = false
			station_selected_module = mkey
			SynthAudio.play("ui_click", -8.0)
			_refresh_station_ui()
		)
		mod_flow.add_child(btn)
		station_module_buttons[mkey] = btn

	var ctrl_row := HBoxContainer.new()
	ctrl_row.alignment = BoxContainer.ALIGNMENT_CENTER
	ctrl_row.add_theme_constant_override("separation", 8)
	station_modules_row.add_child(ctrl_row)

	btn_stn_build_salvage = Button.new()
	btn_stn_build_salvage.focus_mode = Control.FOCUS_NONE
	btn_stn_build_salvage.text = "✕ SALVAGE MODULE [X]"
	btn_stn_build_salvage.tooltip_text = "Click any non-core station section to dismantle it for a 50% ore refund"
	TerminalUI.style_pill_button(btn_stn_build_salvage, TerminalUI.ACCENT_RED, false)
	btn_stn_build_salvage.pressed.connect(_on_station_toggle_salvage)
	ctrl_row.add_child(btn_stn_build_salvage)

	btn_stn_build_center = Button.new()
	btn_stn_build_center.focus_mode = Control.FOCUS_NONE
	btn_stn_build_center.visible = false
	btn_stn_build_center.text = "◎ CENTER STATION [C]"
	TerminalUI.style_pill_button(btn_stn_build_center, TerminalUI.BORDER_MUTED, false)
	btn_stn_build_center.pressed.connect(_recenter_station_camera)
	ctrl_row.add_child(btn_stn_build_center)

	btn_stn_build_done = Button.new()
	btn_stn_build_done.focus_mode = Control.FOCUS_NONE
	btn_stn_build_done.text = "← DONE BUILDING [B / ESC]"
	TerminalUI.style_pill_button(btn_stn_build_done, TerminalUI.ACCENT_GREEN, true)
	btn_stn_build_done.pressed.connect(func() -> void: _set_station_build_mode(false))
	ctrl_row.add_child(btn_stn_build_done)


func _set_station_build_mode(enabled: bool) -> void:
	station_build_mode = enabled
	if enabled and station_module_buttons.is_empty():
		_build_station_architect_buttons()
	if not enabled:
		station_salvage_mode = false
	SynthAudio.play("ui_click", -8.0)
	_refresh_station_ui()


func _recenter_station_camera() -> void:
	station_cam_offset = Vector2.ZERO
	manual_zoom_override = false
	SynthAudio.play("ui_click", -8.0)
	_show_toast("CAMERA CENTERED ON STATION")


func _on_dock_station_pill_pressed() -> void:
	if near_foundable_lp_id == "":
		return
	var lp := _find_lagrange_by_id(near_foundable_lp_id)
	if lp.is_empty():
		return
	if not UniverseState.can_afford_station_module("core_hub"):
		SynthAudio.play("ui_error", -6.0)
		_show_toast("NEED 1x STATION CORE KIT! BUILD A GROUND FABRICATOR ON A PLANET & CRAFT ONE WITH A QUANTUM CORE!")
		return
	var snap_sitems := UniverseState.ship_items.duplicate(true)
	var snap_citems := UniverseState.carrier_items.duplicate(true)
	UniverseState.spend_for_station_module("core_hub")
	var lp_lbl := String(lp.get("label", "Lagrange"))
	var stn_name := "%s Bastion" % lp_lbl
	var lp_pos := UniverseGenerator.get_lagrange_position(lp, _sim_time)
	NetworkClient.found_station(UniverseState.current_gx, UniverseState.current_gy, near_foundable_lp_id, stn_name, func(ok: bool, stn: Dictionary, err: String) -> void:
		if not ok:
			UniverseState.ship_items = snap_sitems
			UniverseState.carrier_items = snap_citems
		if not is_instance_valid(self):
			return
		if ok:
			UniverseState.record_charter_step("found_station")
			SynthAudio.play("build_place", -4.0)
			_add_shake(3.5)
			_spawn_fx_burst(lp_pos, Color(0.32, 0.96, 1.0), 18, 120.0, "❖ CORE HUB")
			_show_toast("FOUNDED %s — CORE HUB ASSEMBLING (15s)!" % String(stn.get("name", stn_name)).to_upper())
		else:
			SynthAudio.play("ui_error", -6.0)
			_show_toast("COULD NOT FOUND STATION (KIT REFUNDED): %s" % err.to_upper())
	)


func _get_occupied_berth_counts(station_id: String, st: Dictionary, st_pos: Vector2) -> Dictionary:
	var counts: Dictionary = {}
	if station_id == "" or st.is_empty():
		return counts
	var now_u := UniverseState.get_universal_time()
	for oc in other_carriers:
		if String(oc.get("berthed_station_id", "")) != station_id:
			continue
		var oc_mid := String(oc.get("berthed_module_id", ""))
		if oc_mid == "":
			var res_node := StationRenderer.find_best_dock_node(st, st_pos, true, now_u, Vector2.INF, "")
			oc_mid = String(res_node.get("module_id", ""))
		if oc_mid != "":
			counts[oc_mid] = int(counts.get(oc_mid, 0)) + 1
	return counts


func _dock_with_station(station_id: String) -> void:
	if station_dock_phase != "":
		return
	if nearest_station_rel_speed > dock_max_rel_speed:
		_show_toast("TOO FAST TO DOCK AT STATION (%.0f m/s — HOLD [R] TO MATCH SPEED)" % nearest_station_rel_speed)
		return
	var st := UniverseState.get_station_by_id(UniverseState.current_gx, UniverseState.current_gy, station_id)
	if st.is_empty():
		return
	var spv := _get_station_world_pos_vel(st)
	if not bool(spv["valid"]):
		return
	var is_car := (UniverseState.active_ship_class == "carrier")
	var is_cs := (UniverseState.active_ship_class == "capship")
	var occ_berths := _get_occupied_berth_counts(station_id, st, spv["pos"]) if is_car else {}
	var dnode := StationRenderer.find_best_dock_node(st, spv["pos"], is_car, UniverseState.get_universal_time(), ship_particle.position, "", is_cs, occ_berths)
	if dnode.is_empty():
		if is_cs:
			_show_toast("SOVEREIGN CAPSHIP REQUIRES A COMPLETED 3+ SEGMENT CAPITAL DRYDOCK ON THIS STATION!")
		else:
			_show_toast("CORE HUB STILL UNDER CONSTRUCTION — WAIT FOR SCAFFOLDING TO COMPLETE!")
		return
	if is_cs:
		UniverseState.capship_moored_station_id = station_id
		UniverseState.capship_gx = UniverseState.current_gx
		UniverseState.capship_gy = UniverseState.current_gy
	docked_station_id = station_id
	station_dock_node = dnode
	station_dock_local_bay = (dnode.get("bay_pos", spv["pos"]) as Vector2) - (spv["pos"] as Vector2)
	station_dock_local_app = (dnode.get("approach_pos", (spv["pos"] as Vector2) + Vector2(64.0, 0.0)) as Vector2) - (spv["pos"] as Vector2)
	_station_dock_refresh_t = 0.0
	station_dock_phase = "entering"
	station_dock_t = 0.0
	station_dock_start_offset = ship_particle.position - (spv["pos"] as Vector2)
	station_dock_start_angle = ship_angle
	autopilot_active = false
	_clear_orbit_lock()
	UniverseState.heat = 0.0
	SynthAudio.play("dock_lock", -5.0)
	_add_shake(2.5)
	_spawn_fx_burst(dnode["bay_pos"], Color(0.32, 0.96, 1.0), 10, 70.0)
	if is_car and int(dnode.get("tandem_slot", 0)) > 0:
		_show_toast("BERTH OCCUPIED — ENGAGING TANDEM MOORING HOLD AT %s..." % String(st.get("name", "STATION")).to_upper())
	else:
		_show_toast("DOCKING AT %s — ENGAGING APPROACH RAIL..." % String(st.get("name", "STATION")).to_upper())


func _undock_from_station() -> void:
	if docked_station_id == "":
		return
	station_panel_open = false
	station_panel.visible = false
	if descent_active:
		_exit_orbital_descent("")
	ascent_active = false
	ascent_body_index = -1
	ascent_t = 0.0
	ascent_scale = 1.0
	station_build_mode = false
	station_salvage_mode = false
	station_cam_offset = Vector2.ZERO
	station_lmb_down = false
	station_lmb_dragged = false
	station_pan_dragging = false
	manual_zoom_override = false
	station_dock_phase = "exiting"
	station_dock_t = 0.0
	warp_trail.clear()
	SynthAudio.play("undock_launch", -5.0)
	_add_shake(2.8)
	_show_toast("UNDOCKING FROM STATION BAY...")


func _step_station_dock_glide(step_dt: float) -> void:
	var st := UniverseState.get_station_by_id(UniverseState.current_gx, UniverseState.current_gy, docked_station_id)
	if st.is_empty():
		docked_station_id = ""
		station_dock_phase = ""
		station_panel_open = false
		station_panel.visible = false
		return
	var spv := _get_station_world_pos_vel(st)
	if not bool(spv["valid"]):
		return
	var st_pos: Vector2 = spv["pos"]
	var st_vel: Vector2 = spv["vel"]
	# Only re-resolve station berth topology at 1 Hz (or if uncached) instead of 60 Hz!
	_station_dock_refresh_t += step_dt
	if station_dock_node.is_empty() or _station_dock_refresh_t >= 1.0:
		_station_dock_refresh_t = 0.0
		var is_car := (UniverseState.active_ship_class == "carrier")
		var is_cs := (UniverseState.active_ship_class == "capship")
		var locked_mid := String(station_dock_node.get("module_id", ""))
		var occ_live := _get_occupied_berth_counts(docked_station_id, st, st_pos) if is_car else {}
		var live_node := StationRenderer.find_best_dock_node(st, st_pos, is_car, UniverseState.get_universal_time(), ship_particle.position, locked_mid, is_cs, occ_live)
		if not live_node.is_empty():
			station_dock_node = live_node
			station_dock_local_bay = (live_node.get("bay_pos", st_pos) as Vector2) - st_pos
			station_dock_local_app = (live_node.get("approach_pos", st_pos + Vector2(64.0, 0.0)) as Vector2) - st_pos
	var bay_pos: Vector2 = st_pos + station_dock_local_bay
	var app_pos: Vector2 = st_pos + station_dock_local_app
	var node_ang: float = float(station_dock_node.get("angle", 0.0))
	var is_berth := bool(station_dock_node.get("is_capital_berth", false)) or bool(station_dock_node.get("is_capship_drydock", false))
	var target_ang := node_ang if is_berth else (node_ang + PI)

	if station_dock_phase == "entering":
		station_dock_t = minf(1.0, station_dock_t + step_dt / dock_enter_dur)
		# Single continuous Quadratic Bezier arc (start -> approach -> bay) with smooth cubic ease-in-out
		# Eliminates the mid-air dead-stop stall at approach_pos!
		var u := station_dock_t
		var ease_t := (4.0 * u * u * u) if u < 0.5 else (1.0 - pow(-2.0 * u + 2.0, 3.0) * 0.5)
		var p0 := st_pos + station_dock_start_offset
		var p1 := app_pos
		var p2 := bay_pos
		var omt := 1.0 - ease_t
		ship_particle.position = (omt * omt) * p0 + (2.0 * omt * ease_t) * p1 + (ease_t * ease_t) * p2
		ship_angle = lerp_angle(station_dock_start_angle, target_ang, clampf(ease_t * 1.15, 0.0, 1.0))
		ship_particle.velocity = st_vel
		if station_dock_t >= 1.0:
			var t_dk0 := Time.get_ticks_msec()
			station_dock_phase = "docked"
			station_panel_open = true
			station_panel.visible = true
			var t_dk1 := Time.get_ticks_msec()
			station_build_mode = false
			station_salvage_mode = false
			station_cam_offset = Vector2.ZERO
			station_lmb_down = false
			station_lmb_dragged = false
			station_pan_dragging = false
			manual_zoom_override = false
			_refresh_station_ui()
			var t_dk2 := Time.get_ticks_msec()
			if UniverseState.active_ship_class == "carrier" and ship_particle != null:
				sync_orbital_state_to_universe()
				NetworkClient.sync_carrier_orbit(UniverseState.current_gx, UniverseState.current_gy, ship_particle.position, ship_particle.velocity, ship_angle)
			var t_dk3 := Time.get_ticks_msec()
			_show_toast("DOCKED AT %s — DRAG TO PAN • PRESS [B] FOR BUILD MODE" % String(st.get("name", "STATION")).to_upper())
			var dk_ms := Time.get_ticks_msec() - t_dk0
			if dk_ms >= 35:
				print("[PERF] dock_complete=%dms (vis=%d ui=%d net=%d)" % [dk_ms, t_dk1 - t_dk0, t_dk2 - t_dk1, t_dk3 - t_dk2])
	elif station_dock_phase == "exiting":
		station_dock_t = minf(1.0, station_dock_t + step_dt / dock_exit_dur)
		var ease_o := 1.0 - pow(1.0 - station_dock_t, 2.4)
		ship_particle.position = bay_pos.lerp(app_pos, ease_o)
		ship_particle.velocity = st_vel
		ship_angle = node_ang
		is_thrusting = true
		if station_dock_t >= 1.0:
			var fwd := Vector2.RIGHT.rotated(node_ang)
			ship_particle.position = app_pos
			if bool(station_dock_node.get("is_capship_drydock", false)):
				var ms: Vector2 = station_dock_node.get("moor_side", Vector2.RIGHT)
				ship_particle.velocity = st_vel + ms * 22.0 + fwd * 14.0
			else:
				ship_particle.velocity = st_vel + fwd * 30.0
			ship_angle = node_ang
			is_thrusting = false
			station_dock_phase = ""
			docked_station_id = ""
	else:
		ship_particle.position = bay_pos
		ship_particle.velocity = st_vel
		ship_angle = target_ang


func _handle_station_world_click(world_pos: Vector2) -> void:
	if docked_station_id == "":
		return
	var st := UniverseState.get_station_by_id(UniverseState.current_gx, UniverseState.current_gy, docked_station_id)
	if st.is_empty():
		return
	var spv := _get_station_world_pos_vel(st)
	if not bool(spv["valid"]):
		return
	var st_pos: Vector2 = spv["pos"]
	var half := GameCatalog.STATION_CELL_PX * 0.5
	var now_u := UniverseState.get_universal_time()

	if station_salvage_mode:
		for m in st.get("modules", []):
			if String(m.get("type", "")) == "core_hub":
				continue
			var mpos := StationRenderer.cell_world_pos(st_pos, int(m["cell_x"]), int(m["cell_y"]))
			if world_pos.distance_to(mpos) < half:
				var mtype := String(m["type"])
				var mid := String(m["id"])
				var salv_chk := UniverseState.can_salvage_station_module(st, mid)
				if not bool(salv_chk.get("ok", false)):
					SynthAudio.play("ui_error", -6.0)
					_show_toast("CANNOT SALVAGE: %s" % String(salv_chk.get("reason", "BLOCKED")).to_upper())
					return
				NetworkClient.remove_station_module(UniverseState.current_gx, UniverseState.current_gy, docked_station_id, mid, func(ok: bool, rem_mod: Dictionary, err: String) -> void:
					if not is_instance_valid(self):
						return
					if not ok:
						SynthAudio.play("ui_error", -6.0)
						_show_toast("SALVAGE BLOCKED: %s" % err.to_upper())
						return
					var was_kit := bool(rem_mod.get("paid_with_kit", m.get("paid_with_kit", false)))
					var ref := UniverseState.refund_station_module(mtype, was_kit)
					SynthAudio.play("build_salvage", -5.0)
					_spawn_fx_burst(mpos, Color(1.0, 0.45, 0.30), 12, 85.0, "+50% SALVAGE")
					_show_toast("SALVAGED SECTION (+%d Fe, +%d Ti, +%d Cry)" % [int(ref["iron"]), int(ref["titanium"]), int(ref["crystal"])])
					_refresh_station_ui()
				)
				return
		return

	if station_selected_module == "":
		return
	var open_sockets := UniverseState.get_station_open_sockets(st, now_u, station_selected_module)
	for sk in open_sockets:
		var spos := StationRenderer.cell_world_pos(st_pos, int(sk["cell_x"]), int(sk["cell_y"]))
		if world_pos.distance_to(spos) < half:
			if not UniverseState.can_afford_station_module(station_selected_module, docked_station_id):
				SynthAudio.play("ui_error", -6.0)
				_show_toast("CANNOT BUILD: NEED %s" % UniverseState.get_station_build_requirement_text(station_selected_module, docked_station_id))
				return
			var mkey := station_selected_module
			var snap_inv := UniverseState.inventory.duplicate(true)
			var snap_vault := UniverseState.carrier_vault.duplicate(true)
			var snap_si := UniverseState.ship_items.duplicate(true)
			var snap_ci := UniverseState.carrier_items.duplicate(true)
			UniverseState.spend_for_station_module(mkey, docked_station_id)
			var used_kit := UniverseState.last_station_mod_paid_with_kit
			var v_spend := UniverseState.last_station_vault_spend.duplicate(true)
			var sp_ok: Dictionary = GameCatalog.STATION_MODULES[mkey]
			NetworkClient.build_station_module(UniverseState.current_gx, UniverseState.current_gy, docked_station_id, mkey, int(sk["cell_x"]), int(sk["cell_y"]), int(sk["rot"]), func(ok: bool, _mod: Dictionary, err: String) -> void:
				if not ok:
					UniverseState.inventory = snap_inv
					UniverseState.carrier_vault = snap_vault
					UniverseState.ship_items = snap_si
					UniverseState.carrier_items = snap_ci
				if not is_instance_valid(self):
					return
				if ok:
					UniverseState.evaluate_charter_retroactive()
					SynthAudio.play("build_place", -5.0)
					_add_shake(2.4)
					_spawn_fx_burst(spos, sp_ok.get("color", TerminalUI.ACCENT_CYAN), 12, 85.0, String(sp_ok.get("glyph", "■")))
					_show_toast("ASSEMBLING %s (%ds)..." % [String(sp_ok["name"]).to_upper(), int(roundf(float(sp_ok["build_duration_sec"])))])
					_refresh_station_ui()
				else:
					SynthAudio.play("ui_error", -6.0)
					_show_toast("BUILD FAILED (REFUNDED): %s" % err.to_upper())
			, used_kit, v_spend)
			return


func _refresh_station_ui() -> void:
	if docked_station_id == "":
		return
	var st := UniverseState.get_station_by_id(UniverseState.current_gx, UniverseState.current_gy, docked_station_id)
	if st.is_empty():
		return
	var stats := UniverseState.get_station_stats(st)
	var v: Dictionary = st.get("vault", {})
	var b_str := "  •  BUILDING:%d" % int(stats["building_count"]) if int(stats["building_count"]) > 0 else ""
	var fpm := float(stats.get("fuel_per_min", 0.0))
	var fpm_str := (" (+%.1f/m)" % fpm) if (fpm > 0.1 and int(stats["net_power"]) >= 0) else ""
	var buff_bits: Array[String] = []
	var y_p := int(roundf(float(stats.get("yield_bonus_pct", 0.0)) * 100.0))
	var t_p := int(roundf(float(stats.get("trade_bonus_pct", 0.0)) * 100.0))
	var c_s := int(stats.get("comfort_score", 0))
	if y_p > 0:
		buff_bits.append("YIELD +%d%%" % y_p)
	if t_p > 0:
		buff_bits.append("TRADE +%d%%" % t_p)
	if c_s > 0:
		buff_bits.append("COMF %d (HULL MEND)" % c_s)
	var buff_str := ("  •  DECK BUFFS: " + ", ".join(buff_bits)) if not buff_bits.is_empty() else ""
	var mode_hint := (
		"R-STICK: CURSOR ([A] CLICK) • HOLD [LT]+R-STICK: PAN • [D-PAD U/D] ZOOM • [Y] BUILD MODE"
		if InputBindings.using_gamepad
		else "DRAG MAP TO PAN • SCROLL TO ZOOM • PRESS [B] TO ENTER BUILD MODE"
	)
	if station_build_mode:
		if InputBindings.using_gamepad:
			mode_hint = "SALVAGE MODE: POINT R-STICK & PRESS [A] ON ANY NON-CORE SECTION (50% REFUND)" if station_salvage_mode else "BUILD MODE: [D-PAD L/R] PICK MODULE • POINT R-STICK & [A] ON ANY '+' SOCKET • [R3] SALVAGE"
		else:
			mode_hint = "SALVAGE MODE: CLICK ANY NON-CORE SECTION FOR 50% REFUND (DRAG TO PAN)" if station_salvage_mode else "BUILD MODE: PICK A MODULE BELOW & CLICK ANY GLOWING '+' SOCKET (DRAG MAP TO PAN)"
	var sh_info := UniverseState.get_station_shield_info(st)
	var sh_str := ""
	if bool(sh_info["damaged"]) or bool(sh_info["reinforced"]):
		var r_tag := " [REINFORCED %dm]" % maxi(1, int(ceil(float(sh_info["reinforcement_remaining_sec"]) / 60.0))) if bool(sh_info["reinforced"]) else ""
		sh_str = "  •  SHD %.0f/%.0f%s" % [float(sh_info["shield_hp"]), float(sh_info["max_shield"]), r_tag]
	station_info_label.text = (
		"❖ %s  •  PWR:%+d  •  SEC:%d%s  •  VAULT %d/%d (Fe:%d Ti:%d Cry:%d)  •  FUEL %.0f/%d%s%s%s\n"
		% [
			String(st.get("name", "STATION")).to_upper(),
			int(stats["net_power"]),
			int(stats["security"]),
			sh_str,
			int(stats["vault_used"]), int(stats["vault_cap"]),
			int(v.get("iron", 0)), int(v.get("titanium", 0)), int(v.get("crystal", 0)),
			float(stats["live_fuel"]), int(stats["fuel_cap"]),
			fpm_str,
			buff_str,
			b_str,
		]
		+ mode_hint
	)
	station_ops_row.visible = not station_build_mode
	station_modules_row.visible = station_build_mode
	btn_stn_hangar.visible = (UniverseState.active_ship_class == "carrier")
	var has_fab_mod := false
	var has_fab_done := false
	var has_trade_mod := false
	var has_trade_done := false
	var has_gate_mod := false
	var has_gate_done := false
	var now_u := UniverseState.get_universal_time()
	for m in st.get("modules", []):
		var m_t := String(m.get("type", ""))
		if m_t == "fabricator_bay":
			has_fab_mod = true
			if UniverseState.get_station_module_progress(m, now_u) >= 1.0:
				has_fab_done = true
		elif m_t == "trade_concourse":
			has_trade_mod = true
			if UniverseState.get_station_module_progress(m, now_u) >= 1.0:
				has_trade_done = true
		elif m_t == "jump_gate":
			has_gate_mod = true
			if UniverseState.get_station_module_progress(m, now_u) >= 1.0:
				has_gate_done = true
	var fab_state := 3 if bool(stats["has_fabricator"]) else (2 if has_fab_done else (1 if has_fab_mod else 0))
	var trade_state := 3 if bool(stats["has_trade_hub"]) else (2 if has_trade_done else (1 if has_trade_mod else 0))
	var gate_state := 3 if bool(stats["has_jump_gate"]) else (2 if has_gate_done else (1 if has_gate_mod else 0))
	var drydocks := StationRenderer.find_capship_drydocks(st, Vector2.ZERO, now_u)
	var max_dry_len := 0
	var max_dry_built := 0
	var dry_ready := false
	for dd in drydocks:
		max_dry_len = maxi(max_dry_len, int(dd["length"]))
		max_dry_built = maxi(max_dry_built, int(dd["built_count"]))
		if bool(dd["ready"]):
			dry_ready = true
	var dry_state := (4 if UniverseState.capship_owned else 3) if (dry_ready and int(stats["net_power"]) >= 0) else (2 if dry_ready else (1 if max_dry_len > 0 else 0))
	var is_crim_now := UniverseState.is_criminal_flagged()
	var sh_damaged := bool(sh_info["damaged"])
	var sh_cost_fe := 0 if UniverseState.sandbox_mode else int(sh_info["repair_iron"])
	var sh_cost_ti := 0 if UniverseState.sandbox_mode else int(sh_info["repair_ti"])
	var style_sig := "%d|%d|%d|%d|%d|%s|%s|%s|%s|%d|%s" % [fab_state, trade_state, gate_state, dry_state, max_dry_built, str(station_build_mode), str(station_salvage_mode), station_selected_module, str(sh_damaged), sh_cost_fe, str(is_crim_now)]
	if style_sig != _last_station_style_sig:
		_last_station_style_sig = style_sig
		if btn_stn_repair != null:
			btn_stn_repair.visible = sh_damaged
			if sh_damaged:
				if is_crim_now:
					btn_stn_repair.disabled = true
					btn_stn_repair.text = "⛔ REPAIR DENIED [CRIMINAL]"
					TerminalUI.style_pill_button(btn_stn_repair, TerminalUI.ACCENT_RED, false)
				else:
					btn_stn_repair.disabled = false
					btn_stn_repair.text = ("🔧 REPAIR SHD (FREE)" if UniverseState.sandbox_mode else "🔧 REPAIR SHD (%dFe %dTi)" % [sh_cost_fe, sh_cost_ti])
					TerminalUI.style_pill_button(btn_stn_repair, TerminalUI.ACCENT_GREEN, true)
		btn_stn_fab.visible = (fab_state > 0)
		btn_stn_fab.disabled = (fab_state < 3)
		if fab_state == 3:
			btn_stn_fab.text = "⚙ FABRICATOR"
			TerminalUI.style_pill_button(btn_stn_fab, TerminalUI.ACCENT_VIOLET, true)
		elif fab_state == 2:
			btn_stn_fab.text = "⚙ FABRICATOR [LOW PWR]"
			TerminalUI.style_pill_button(btn_stn_fab, TerminalUI.ACCENT_AMBER, false)
		elif fab_state == 1:
			btn_stn_fab.text = "⚙ FABRICATOR [BUILDING]"
			TerminalUI.style_pill_button(btn_stn_fab, TerminalUI.ACCENT_AMBER, false)

		btn_stn_trade.visible = (trade_state > 0)
		btn_stn_trade.disabled = (trade_state < 3)
		if trade_state == 3:
			btn_stn_trade.text = "¤ TRADE MARKET"
			TerminalUI.style_pill_button(btn_stn_trade, TerminalUI.ACCENT_AMBER, true)
		elif trade_state == 2:
			btn_stn_trade.text = "¤ TRADE [LOW PWR]"
			TerminalUI.style_pill_button(btn_stn_trade, TerminalUI.ACCENT_AMBER, false)
		elif trade_state == 1:
			btn_stn_trade.text = "¤ TRADE [BUILDING]"
			TerminalUI.style_pill_button(btn_stn_trade, TerminalUI.ACCENT_AMBER, false)

		btn_stn_jump_gate.visible = (gate_state > 0)
		btn_stn_jump_gate.disabled = (gate_state < 3)
		if gate_state == 3:
			btn_stn_jump_gate.text = "◈ JUMP GATE"
			TerminalUI.style_pill_button(btn_stn_jump_gate, TerminalUI.ACCENT_VIOLET, true)
		elif gate_state == 2:
			btn_stn_jump_gate.text = "◈ JUMP GATE [LOW PWR]"
			TerminalUI.style_pill_button(btn_stn_jump_gate, TerminalUI.ACCENT_AMBER, false)
		elif gate_state == 1:
			btn_stn_jump_gate.text = "◈ JUMP GATE [BUILDING]"
			TerminalUI.style_pill_button(btn_stn_jump_gate, TerminalUI.ACCENT_AMBER, false)

		if btn_stn_capship != null:
			btn_stn_capship.visible = (dry_state > 0)
			btn_stn_capship.disabled = (dry_state < 3)
			if dry_state == 4:
				btn_stn_capship.text = "❖ SOVEREIGN DRYDOCK"
				TerminalUI.style_pill_button(btn_stn_capship, TerminalUI.ACCENT_VIOLET, true)
			elif dry_state == 3:
				btn_stn_capship.text = "★ BUILD SOVEREIGN CAPSHIP"
				TerminalUI.style_pill_button(btn_stn_capship, TerminalUI.ACCENT_GREEN, true)
			elif dry_state == 2:
				btn_stn_capship.text = "⊞ DRYDOCK [LOW PWR]"
				TerminalUI.style_pill_button(btn_stn_capship, TerminalUI.ACCENT_AMBER, false)
			elif dry_state == 1:
				btn_stn_capship.text = "⊞ DRYDOCK (%d/3)" % mini(max_dry_built, 3)
				TerminalUI.style_pill_button(btn_stn_capship, TerminalUI.ACCENT_AMBER, false)

		TerminalUI.style_pill_button(btn_stn_salvage, TerminalUI.ACCENT_RED, station_salvage_mode)
		if btn_stn_build_salvage != null:
			TerminalUI.style_pill_button(btn_stn_build_salvage, TerminalUI.ACCENT_RED, station_salvage_mode)
		if station_build_mode:
			for mkey_raw in station_module_buttons.keys():
				var mkey := String(mkey_raw)
				var btn: Button = station_module_buttons[mkey]
				var sp: Dictionary = GameCatalog.STATION_MODULES[mkey]
				var is_sel: bool = (not station_salvage_mode and station_selected_module == mkey)
				TerminalUI.style_pill_button(btn, sp.get("color", TerminalUI.ACCENT_CYAN), is_sel)


func _on_station_board_interior() -> void:
	if docked_station_id == "":
		return
	SynthAudio.play("ui_confirm", -5.0)
	var mod_id := String(station_dock_node.get("module_id", ""))
	enter_station_interior.emit(docked_station_id, mod_id)


func _on_station_repair_pressed() -> void:
	if docked_station_id == "":
		return
	if UniverseState.is_criminal_flagged():
		SynthAudio.play("ui_error", -6.0)
		_show_toast("⛔ CRIMINAL / OUTLAW PILOTS CANNOT ACCESS STATION REPAIR SERVICES")
		return
	var st := UniverseState.get_station_by_id(UniverseState.current_gx, UniverseState.current_gy, docked_station_id)
	if st.is_empty():
		return
	var sh_info := UniverseState.get_station_shield_info(st)
	if not bool(sh_info["damaged"]):
		_show_toast("STATION SHIELDS ARE ALREADY AT 100%%!")
		return
	var need_ore: int = 0 if UniverseState.sandbox_mode else int(sh_info["repair_iron"])
	var is_owner := (not bool(st.get("is_npc", false))) and String(st.get("owner", "")).strip_edges().to_lower() == UniverseState.player_name.strip_edges().to_lower()
	var sv: Dictionary = st.get("vault", {})
	var avail_fe: int = int(UniverseState.inventory.get("iron", 0)) + (int(sv.get("iron", 0)) if is_owner else 0)
	var avail_ti: int = int(UniverseState.inventory.get("titanium", 0)) + (int(sv.get("titanium", 0)) if is_owner else 0)
	if not UniverseState.sandbox_mode and (avail_fe < need_ore or avail_ti < need_ore):
		SynthAudio.play("ui_error", -6.0)
		var src_note := "STATION VAULT + SHIP HOLD" if is_owner else "SHIP HOLD"
		_show_toast("NEED %d Fe + %d Ti IN %s TO REPAIR SHIELDS!" % [need_ore, need_ore, src_note])
		return
	var st_id_cap := docked_station_id
	NetworkClient.repair_station(UniverseState.current_gx, UniverseState.current_gy, st_id_cap, is_owner, func(ok: bool, data: Dictionary) -> void:
		if not is_instance_valid(self):
			return
		if not ok:
			SynthAudio.play("ui_error", -6.0)
			_show_toast("REPAIR FAILED: %s" % String(data.get("error", "DENIED")).to_upper())
			return
		SynthAudio.play("ui_confirm", -5.0)
		var spv_r := _get_station_world_pos_vel(st)
		if bool(spv_r.get("valid", false)):
			_spawn_fx_burst(spv_r["pos"], Color(0.32, 0.96, 0.72), 18, 95.0, "SHD 100%!")
		var rep_hp := int(data.get("repaired_hp", 0))
		_show_toast("🔧 STATION SHIELDS RESTORED (+%d SHD — 100%% ONLINE)" % rep_hp)
		_refresh_station_ui()
	)


func _on_station_deposit_ore() -> void:
	if docked_station_id == "" or _station_transfer_in_flight:
		return
	var src: Dictionary = UniverseState.carrier_vault if UniverseState.active_ship_class == "carrier" else UniverseState.inventory
	var di := int(src.get("iron", 0))
	var dt := int(src.get("titanium", 0))
	var dc := int(src.get("crystal", 0))
	if di + dt + dc <= 0:
		_show_toast("NO ORE TO DEPOSIT")
		return
	_station_transfer_in_flight = true
	NetworkClient.transfer_station_resources(UniverseState.current_gx, UniverseState.current_gy, docked_station_id, di, dt, dc, 0.0, func(ok: bool, app: Dictionary) -> void:
		_station_transfer_in_flight = false
		if not is_instance_valid(self) or not ok:
			return
		var ai := int(app.get("iron", 0))
		var at := int(app.get("titanium", 0))
		var ac := int(app.get("crystal", 0))
		src["iron"] = maxi(0, int(src.get("iron", 0)) - ai)
		src["titanium"] = maxi(0, int(src.get("titanium", 0)) - at)
		src["crystal"] = maxi(0, int(src.get("crystal", 0)) - ac)
		UniverseState.mark_dirty()
		var total_dep := ai + at + ac
		if total_dep <= 0:
			_show_toast("STATION VAULT FULL (OR CORE STILL BUILDING)")
		else:
			SynthAudio.play("ui_confirm", -6.0)
			_show_toast("DEPOSITED +%d ORE INTO STATION VAULT" % total_dep)
		_refresh_station_ui()
	)


func _on_station_withdraw_ore() -> void:
	if docked_station_id == "" or _station_transfer_in_flight:
		return
	var st := UniverseState.get_station_by_id(UniverseState.current_gx, UniverseState.current_gy, docked_station_id)
	var v: Dictionary = st.get("vault", {})
	var cap := 1200 if UniverseState.active_ship_class == "carrier" else UniverseState.get_cargo_cap()
	var used := UniverseState.get_vault_used() if UniverseState.active_ship_class == "carrier" else UniverseState.get_cargo_used()
	var free := maxi(0, cap - used)
	if free <= 0:
		_show_toast("SHIP/CITADEL HOLD FULL")
		return
	var ti := mini(free, int(v.get("iron", 0)))
	free -= ti
	var tt := mini(free, int(v.get("titanium", 0)))
	free -= tt
	var tc := mini(free, int(v.get("crystal", 0)))
	if ti + tt + tc <= 0:
		_show_toast("STATION VAULT EMPTY")
		return
	var dst: Dictionary = UniverseState.carrier_vault if UniverseState.active_ship_class == "carrier" else UniverseState.inventory
	_station_transfer_in_flight = true
	NetworkClient.transfer_station_resources(UniverseState.current_gx, UniverseState.current_gy, docked_station_id, -ti, -tt, -tc, 0.0, func(ok: bool, app: Dictionary) -> void:
		_station_transfer_in_flight = false
		if not is_instance_valid(self) or not ok:
			return
		var gi := -int(app.get("iron", 0))
		var gt := -int(app.get("titanium", 0))
		var gc := -int(app.get("crystal", 0))
		dst["iron"] = int(dst.get("iron", 0)) + gi
		dst["titanium"] = int(dst.get("titanium", 0)) + gt
		dst["crystal"] = int(dst.get("crystal", 0)) + gc
		UniverseState.mark_dirty()
		SynthAudio.play("ui_confirm", -6.0)
		_show_toast("WITHDREW +%d ORE FROM STATION VAULT" % (gi + gt + gc))
		_refresh_station_ui()
	)


func _on_station_fuel_to_ship() -> void:
	if docked_station_id == "" or _station_transfer_in_flight:
		return
	var need := maxf(0.0, UniverseState.max_fuel - UniverseState.fuel)
	if need < 0.5:
		_show_toast("SHIP FUEL TANK FULL")
		return
	_station_transfer_in_flight = true
	NetworkClient.transfer_station_resources(UniverseState.current_gx, UniverseState.current_gy, docked_station_id, 0, 0, 0, -need, func(ok: bool, app: Dictionary) -> void:
		_station_transfer_in_flight = false
		if not is_instance_valid(self) or not ok:
			return
		var got := -float(app.get("fuel", 0.0))
		if got >= 0.5:
			UniverseState.fuel = minf(UniverseState.max_fuel, UniverseState.fuel + got)
			UniverseState.save_active_ship_vitals()
			UniverseState.mark_dirty()
			SynthAudio.play("refuel_chime", -5.0)
			_show_toast("REFUELED +%.0f FROM STATION FUEL DEPOT" % got)
		else:
			_show_toast("STATION FUEL RESERVE EMPTY")
		_refresh_station_ui()
	)


func _on_station_fuel_to_stn() -> void:
	if docked_station_id == "" or _station_transfer_in_flight:
		return
	var spare := maxf(0.0, UniverseState.fuel - 15.0)
	if spare < 1.0:
		_show_toast("KEEPING 15 FUEL RESERVE ON SHIP")
		return
	_station_transfer_in_flight = true
	NetworkClient.transfer_station_resources(UniverseState.current_gx, UniverseState.current_gy, docked_station_id, 0, 0, 0, spare, func(ok: bool, app: Dictionary) -> void:
		_station_transfer_in_flight = false
		if not is_instance_valid(self) or not ok:
			return
		var sent := float(app.get("fuel", 0.0))
		if sent >= 0.5:
			UniverseState.fuel = maxf(0.0, UniverseState.fuel - sent)
			UniverseState.save_active_ship_vitals()
			UniverseState.mark_dirty()
			SynthAudio.play("refuel_chime", -6.0)
			_show_toast("TRANSFERRED +%.0f FUEL TO STATION DEPOT" % sent)
		else:
			_show_toast("STATION FUEL DEPOT FULL")
		_refresh_station_ui()
	)


func _on_station_open_hangar() -> void:
	_set_hangar_open(true)


func _on_station_open_fab() -> void:
	_set_hangar_open(true)


func _on_station_toggle_salvage() -> void:
	if not station_build_mode:
		station_build_mode = true
		station_salvage_mode = true
	else:
		station_salvage_mode = not station_salvage_mode
	SynthAudio.play("ui_click", -8.0)
	_refresh_station_ui()


# --- Milestone 6.4: Live Supercruise & Physicalized Automated Logistics Fleet ---
func _is_in_supercruise_gravity_well() -> bool:
	if ship_particle == null:
		return false
	if in_corona_approach:
		return true
	var margin := GameCatalog.ft("supercruise_safe_body_margin", 95.0)
	for i in range(bodies.size()):
		var b: Dictionary = bodies[i]
		var b_pos := UniverseGenerator.get_body_position(bodies, i, _sim_time)
		var b_r := float(b["radius"])
		var safe_r := (b_r * 1.9 + margin) if bool(b.get("is_star", false)) else (b_r + margin)
		if ship_particle.position.distance_to(b_pos) < safe_r:
			return true
	return false


func _toggle_supercruise_action() -> void:
	if supercruise_active:
		_set_supercruise(false, "SUPERCRUISE DISENGAGED — SUBLIGHT THRUSTERS")
		return
	if dock_anim_phase != "" or station_dock_phase != "" or hangar_open or station_panel_open:
		return
	if UniverseState.fuel < 2.0:
		SynthAudio.play("ui_error", -6.0)
		_show_toast("INSUFFICIENT FUEL FOR SUPERCRUISE OVERDRIVE")
		return
	if _is_in_supercruise_gravity_well():
		SynthAudio.play("ui_error", -6.0)
		_show_toast("TOO CLOSE TO GRAVITY WELL — CLEAR PLANET/STAR BEFORE SUPERCRUISE!")
		return
	_clear_orbit_lock()
	_set_supercruise(true, "ENGAGING LIVE SUPERCRUISE OVERDRIVE [V]...")


func _set_supercruise(enabled: bool, msg: String = "") -> void:
	if supercruise_active == enabled:
		return
	supercruise_active = enabled
	supercruise_spool_t = 0.0
	if enabled:
		SynthAudio.play("supercruise_engage", -5.0)
		_add_shake(2.6)
		if ship_particle != null:
			_spawn_fx_burst(ship_particle.position, Color(0.55, 0.42, 1.0), 12, 95.0, "» CRUISE")
	else:
		SynthAudio.play("supercruise_drop", -6.0)
		_add_shake(1.8)
	_broadcast_realtime_ship_state(true)
	if msg != "":
		_show_toast(msg)


func _is_my_logistics_route(route: Dictionary) -> bool:
	var route_owner := String(route.get("owner", "")).strip_edges().to_lower()
	return route_owner == "" or route_owner == UniverseState.player_name.strip_edges().to_lower()


func _get_my_logistics_routes() -> Array[Dictionary]:
	var mine: Array[Dictionary] = []
	for r_raw in UniverseState.get_system_logistics_routes(UniverseState.current_gx, UniverseState.current_gy):
		if r_raw is Dictionary and _is_my_logistics_route(r_raw):
			mine.append(r_raw)
	return mine


func _resolve_logistics_dest(route: Dictionary) -> Dictionary:
	var dtype := String(route.get("dest_type", "station"))
	if dtype == "carrier":
		if _is_my_logistics_route(route):
			if UniverseState.active_ship_class == "carrier" and ship_particle != null:
				return {"valid": true, "pos": ship_particle.position, "name": "CITADEL", "is_carrier": true, "station_id": ""}
			if carrier_particle != null:
				return {"valid": true, "pos": carrier_particle.position, "name": "CITADEL", "is_carrier": true, "station_id": ""}
			return {"valid": false}
		# Remote pilot's carrier-bound drone: target ONLY that owner's Citadel (never the local player's!)
		var owner_low := String(route.get("owner", "")).strip_edges().to_lower()
		for pid in NetworkClient.room_peers.keys():
			var peer: Dictionary = NetworkClient.room_peers[pid]
			if String(peer.get("player_name", "")).strip_edges().to_lower() == owner_low and String(peer.get("ship_class", "")) == "carrier":
				return {"valid": true, "pos": Vector2(peer.get("render_pos", Vector2.ZERO)), "name": "%s CITADEL" % String(route.get("owner", "ALLY")).to_upper().left(8), "is_carrier": true, "station_id": ""}
		for oc in other_carriers:
			if String(oc.get("owner", "")).strip_edges().to_lower() == owner_low:
				var ocp: VerletParticle = oc["particle"]
				return {"valid": true, "pos": ocp.position, "name": "%s CITADEL" % String(oc.get("owner", "ALLY")).to_upper().left(8), "is_carrier": true, "station_id": ""}
		return {"valid": false}
	var sid := String(route.get("dest_station_id", ""))
	var st := UniverseState.get_station_by_id(UniverseState.current_gx, UniverseState.current_gy, sid)
	if st.is_empty():
		return {"valid": false}
	var spv := _get_station_world_pos_vel(st)
	if not bool(spv["valid"]):
		return {"valid": false}
	return {"valid": true, "pos": spv["pos"], "name": String(st.get("name", "STATION")).to_upper().left(14), "is_carrier": false, "station_id": sid}


func _step_logistics_couriers() -> void:
	live_logistics_states.clear()
	var routes := UniverseState.get_system_logistics_routes(UniverseState.current_gx, UniverseState.current_gy)
	if routes.is_empty():
		return
	var t_now := _sim_time
	for r_raw in routes:
		if not (r_raw is Dictionary):
			continue
		var r: Dictionary = r_raw
		var src_idx := int(r.get("source_body_index", -1))
		if src_idx <= 0 or src_idx >= bodies.size():
			continue
		var dst := _resolve_logistics_dest(r)
		if not bool(dst.get("valid", false)):
			continue
		var src_pos := UniverseGenerator.get_body_position(bodies, src_idx, t_now)
		var dst_pos: Vector2 = dst["pos"]
		var cs := LogisticsRenderer.compute_courier_state(r, src_pos, dst_pos, t_now)
		cs["id"] = String(r.get("id", ""))
		cs["ship_type"] = String(r.get("ship_type", "fuel_tanker"))
		cs["src_name"] = String(bodies[src_idx].get("name", "PLANET")).to_upper().left(12)
		cs["dest_name"] = String(dst["name"])
		cs["owner"] = String(r.get("owner", ""))
		cs["is_mine"] = _is_my_logistics_route(r)
		live_logistics_states.append(cs)

		# Detect visible arrival at destination hub (only execute resource collection for YOUR own drones!)
		if bool(cs["is_mine"]):
			var rid := String(r.get("id", ""))
			var cur_cyc := int(cs["cycle_index"])
			var cur_out := bool(cs["outbound"])
			if logistics_last_phase.has(rid):
				var prev: Dictionary = logistics_last_phase[rid]
				var prev_out := bool(prev.get("outbound", false))
				var prev_cyc := int(prev.get("cycle", -1))
				if prev_out and not cur_out and cur_cyc == prev_cyc:
					_execute_courier_delivery(r, dst, dst_pos)
			logistics_last_phase[rid] = {"cycle": cur_cyc, "outbound": cur_out}

	if logistics_panel_open:
		_logistics_ui_timer += get_physics_process_delta_time()
		if _logistics_ui_timer >= 0.65:
			_logistics_ui_timer = 0.0
			_refresh_logistics_routes_list()


func _execute_courier_delivery(route: Dictionary, dst: Dictionary, dst_pos: Vector2) -> void:
	var ship_type := String(route.get("ship_type", "fuel_tanker"))
	var sp: Dictionary = GameCatalog.LOGISTICS_SHIPS.get(ship_type, {})
	var cap := float(sp.get("capacity", 80.0))
	var src_idx := int(route.get("source_body_index", -1))
	if src_idx <= 0 or src_idx >= bodies.size():
		return
	var is_carrier := bool(dst.get("is_carrier", false))
	var sid := String(dst.get("station_id", ""))
	var want_ore := int(cap) if ship_type == "ore_courier" else 0
	var want_fuel := cap if ship_type == "fuel_tanker" else 0.0

	NetworkClient.collect_outpost(UniverseState.current_gx, UniverseState.current_gy, src_idx, want_ore, want_fuel, func(got_ore: int, got_fuel: float) -> void:
		if not is_instance_valid(self):
			return
		if ship_type == "fuel_tanker" and got_fuel >= 0.5:
			if is_carrier:
				if UniverseState.active_ship_class == "carrier":
					UniverseState.fuel = minf(UniverseState.max_fuel, UniverseState.fuel + got_fuel)
					UniverseState.carrier_fuel = UniverseState.fuel
				else:
					UniverseState.carrier_fuel = minf(UniverseState.carrier_max_fuel, UniverseState.carrier_fuel + got_fuel)
				UniverseState.mark_dirty()
				_spawn_fx_burst(dst_pos, Color(0.24, 0.96, 0.62), 10, 72.0, "+%.0f FUEL" % got_fuel)
			elif sid != "":
				NetworkClient.transfer_station_resources(UniverseState.current_gx, UniverseState.current_gy, sid, 0, 0, 0, got_fuel, func(_ok: bool, _app: Dictionary) -> void:
					if is_instance_valid(self):
						_spawn_fx_burst(dst_pos, Color(0.24, 0.96, 0.62), 10, 72.0, "+%.0f FUEL" % got_fuel)
						if station_panel_open:
							_refresh_station_ui()
				)
		elif ship_type == "ore_courier" and got_ore > 0:
			var add_fe := int(roundf(float(got_ore) * 0.65))
			var add_ti := int(roundf(float(got_ore) * 0.25))
			var add_cry := maxi(0, got_ore - add_fe - add_ti)
			if is_carrier:
				UniverseState.carrier_vault["iron"] = int(UniverseState.carrier_vault.get("iron", 0)) + add_fe
				UniverseState.carrier_vault["titanium"] = int(UniverseState.carrier_vault.get("titanium", 0)) + add_ti
				UniverseState.carrier_vault["crystal"] = int(UniverseState.carrier_vault.get("crystal", 0)) + add_cry
				UniverseState.mark_dirty()
				_spawn_fx_burst(dst_pos, Color(1.0, 0.78, 0.28), 10, 72.0, "+%d ORE" % got_ore)
			elif sid != "":
				NetworkClient.transfer_station_resources(UniverseState.current_gx, UniverseState.current_gy, sid, add_fe, add_ti, add_cry, 0.0, func(_ok: bool, _app: Dictionary) -> void:
					if is_instance_valid(self):
						_spawn_fx_burst(dst_pos, Color(1.0, 0.78, 0.28), 10, 72.0, "+%d ORE" % got_ore)
						if station_panel_open:
							_refresh_station_ui()
				)
	)


func _open_logistics_panel(dest_type: String, station_id: String) -> void:
	logistics_dest_type = dest_type
	logistics_dest_station_id = station_id
	_set_logistics_panel_open(true)


func _set_logistics_panel_open(open_state: bool) -> void:
	logistics_panel_open = open_state
	logistics_panel.visible = open_state
	if open_state:
		SynthAudio.play("ui_click", -8.0)
		_refresh_logistics_ui()


func _on_toggle_logistics_pay_mode() -> void:
	logistics_pay_credits = not logistics_pay_credits
	SynthAudio.play("ui_click", -8.0)
	_refresh_logistics_ui()


func _refresh_logistics_ui() -> void:
	var routes := _get_my_logistics_routes()
	var dest_label := "CITADEL CARRIER"
	if logistics_dest_type == "station" and logistics_dest_station_id != "":
		var st := UniverseState.get_station_by_id(UniverseState.current_gx, UniverseState.current_gy, logistics_dest_station_id)
		if not st.is_empty():
			dest_label = String(st.get("name", "STATION")).to_upper()
	logistics_title.text = "AUTOMATED LOGISTICS FLEET  →  %s  (%d/%d)" % [dest_label, routes.size(), GameCatalog.LOGISTICS_MAX_PER_SYSTEM]
	btn_log_pay_mode.text = ("PAY: CREDITS (%d Cr)" % UniverseState.credits) if logistics_pay_credits else ("PAY: ORE (Fe:%d Ti:%d)" % [UniverseState.get_combined_ore("iron"), UniverseState.get_combined_ore("titanium")])
	logistics_summary.text = "Hired couriers fly live orbital arcs between planetary Outposts and %s while you are in this sector (pause cleanly when you leave)." % dest_label

	# Populate planetary outpost source dropdown
	var prev_sel := log_source_select.selected
	log_source_select.clear()
	logistics_source_body_indices.clear()
	for i in range(1, bodies.size()):
		var b: Dictionary = bodies[i]
		var rates: Dictionary = UniverseState.compute_outpost_yield(UniverseState.current_gx, UniverseState.current_gy, i)
		if int(rates.get("module_count", 0)) <= 0:
			continue
		logistics_source_body_indices.append(i)
		log_source_select.add_item("%s  (Ore %.0f/m | Fuel %.0f/m)" % [
			String(b.get("name", "Body")).to_upper(),
			float(rates.get("ore_per_min", 0.0)),
			float(rates.get("fuel_per_min", 0.0)),
		])
	if logistics_source_body_indices.is_empty():
		log_source_select.add_item("NO PLANETARY OUTPOSTS IN THIS SECTOR YET")
		btn_hire_fuel.disabled = true
		btn_hire_ore.disabled = true
	else:
		log_source_select.select(clampi(prev_sel, 0, logistics_source_body_indices.size() - 1))
		var at_cap := routes.size() >= GameCatalog.LOGISTICS_MAX_PER_SYSTEM
		btn_hire_fuel.disabled = at_cap
		btn_hire_ore.disabled = at_cap

	var f_sp: Dictionary = GameCatalog.LOGISTICS_SHIPS.get("fuel_tanker", {})
	var o_sp: Dictionary = GameCatalog.LOGISTICS_SHIPS.get("ore_courier", {})
	if logistics_pay_credits:
		btn_hire_fuel.text = "+ FUEL TANKER (%d Cr)" % int(f_sp.get("cost_credits", 120))
		btn_hire_ore.text = "+ ORE COURIER (%d Cr)" % int(o_sp.get("cost_credits", 100))
	else:
		btn_hire_fuel.text = "+ FUEL TANKER (Fe:%d Ti:%d)" % [int(f_sp.get("cost_iron", 25)), int(f_sp.get("cost_titanium", 12))]
		btn_hire_ore.text = "+ ORE COURIER (Fe:%d Ti:%d)" % [int(o_sp.get("cost_iron", 22)), int(o_sp.get("cost_titanium", 10))]

	_refresh_logistics_routes_list()


func _refresh_logistics_routes_list() -> void:
	for ch in log_routes_list.get_children():
		ch.queue_free()
	var routes := _get_my_logistics_routes()
	if routes.is_empty():
		var empty_lbl := Label.new()
		empty_lbl.text = "No active logistics ships in this sector. Select a planetary Outpost above and hire a Fuel Tanker or Ore Courier!"
		empty_lbl.add_theme_font_size_override("font_size", 11)
		empty_lbl.add_theme_color_override("font_color", Color(0.65, 0.76, 0.88))
		log_routes_list.add_child(empty_lbl)
		return

	for r_raw in routes:
		var r: Dictionary = r_raw
		var rid := String(r.get("id", ""))
		var stype := String(r.get("ship_type", "fuel_tanker"))
		var sp: Dictionary = GameCatalog.LOGISTICS_SHIPS.get(stype, {})
		var col: Color = sp.get("color", TerminalUI.ACCENT_GREEN)
		var bidx := int(r.get("source_body_index", -1))
		var src_name := String(bodies[bidx].get("name", "PLANET")).to_upper() if (bidx > 0 and bidx < bodies.size()) else "OUTPOST"
		var dst := _resolve_logistics_dest(r)
		var dst_name := String(dst.get("name", "HUB")) if bool(dst.get("valid", false)) else "OFFLINE"

		var status_str := "STANDBY"
		for ls in live_logistics_states:
			if String(ls.get("id", "")) == rid:
				var pct := int(roundf(float(ls.get("leg_progress", 0.0)) * 100.0))
				status_str = ("EN ROUTE → %s (%d%%)" % [dst_name, pct]) if bool(ls.get("outbound", false)) else ("RETURNING → %s (%d%%)" % [src_name, pct])
				break

		var row_panel := PanelContainer.new()
		TerminalUI.style_panel(row_panel, Color(col.r, col.g, col.b, 0.55), Color(0.04, 0.06, 0.11, 0.94))
		var hb := HBoxContainer.new()
		hb.add_theme_constant_override("separation", 10)
		row_panel.add_child(hb)

		var lbl := Label.new()
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lbl.add_theme_font_size_override("font_size", 11)
		lbl.add_theme_color_override("font_color", col)
		var icon := "⛽" if stype == "fuel_tanker" else "⛏"
		lbl.text = "  %s %s  |  %s → %s  |  %s" % [icon, String(sp.get("short", stype)).to_upper(), src_name, dst_name, status_str]
		hb.add_child(lbl)

		var btn_rec := Button.new()
		btn_rec.text = "✕ RECALL"
		TerminalUI.style_pill_button(btn_rec, TerminalUI.ACCENT_RED)
		var target_rid: String = rid
		btn_rec.pressed.connect(func() -> void: _recall_logistics_route(target_rid))
		hb.add_child(btn_rec)

		log_routes_list.add_child(row_panel)


func _hire_logistics_ship(ship_type: String) -> void:
	if logistics_source_body_indices.is_empty():
		SynthAudio.play("ui_error", -6.0)
		_show_toast("BUILD A PLANETARY OUTPOST FIRST TO ASSIGN LOGISTICS SHIPS!")
		return
	var sel_i := clampi(log_source_select.selected, 0, logistics_source_body_indices.size() - 1)
	var src_body_idx := logistics_source_body_indices[sel_i]
	if not UniverseState.can_afford_logistics_ship(ship_type, logistics_pay_credits):
		SynthAudio.play("ui_error", -6.0)
		_show_toast("INSUFFICIENT %s TO HIRE LOGISTICS SHIP" % ("CREDITS" if logistics_pay_credits else "ORE"))
		return
	UniverseState.spend_for_logistics_ship(ship_type, logistics_pay_credits)
	NetworkClient.assign_logistics_route(
		UniverseState.current_gx,
		UniverseState.current_gy,
		ship_type,
		src_body_idx,
		logistics_dest_type,
		logistics_dest_station_id,
		func(ok: bool, _route: Dictionary, err: String) -> void:
			if not is_instance_valid(self):
				return
			if ok:
				SynthAudio.play("ui_confirm", -5.0)
				var sp: Dictionary = GameCatalog.LOGISTICS_SHIPS.get(ship_type, {})
				_show_toast("DISPATCHED %s FROM %s!" % [String(sp.get("name", ship_type)).to_upper(), String(bodies[src_body_idx].get("name", "OUTPOST")).to_upper()])
				_refresh_logistics_ui()
			else:
				SynthAudio.play("ui_error", -6.0)
				_show_toast("DISPATCH FAILED: %s" % err.to_upper())
	)


func _recall_logistics_route(route_id: String) -> void:
	NetworkClient.remove_logistics_route(UniverseState.current_gx, UniverseState.current_gy, route_id, func(ok: bool, _rem: Dictionary) -> void:
		if not is_instance_valid(self):
			return
		if ok:
			logistics_last_phase.erase(route_id)
			SynthAudio.play("build_salvage", -6.0)
			_show_toast("LOGISTICS COURIER RECALLED & DECOMMISSIONED")
			_refresh_logistics_ui()
	)


# --- Milestone 6.3: Orbital Trade Concourse & Exotic Frontier Blueprints ---
func _set_trade_panel_open(open_state: bool) -> void:
	trade_panel_open = open_state
	trade_panel.visible = open_state
	if open_state:
		SynthAudio.play("ui_click", -8.0)
		_refresh_trade_ui()


func _refresh_trade_ui() -> void:
	var prices := UniverseState.get_sector_market_prices(UniverseState.current_gx, UniverseState.current_gy)
	var f_zone := UniverseState.get_frontier_risk_label(UniverseState.current_gx, UniverseState.current_gy)
	var f_rich := UniverseState.get_frontier_richness_mult(UniverseState.current_gx, UniverseState.current_gy)
	var st := UniverseState.get_station_by_id(UniverseState.current_gx, UniverseState.current_gy, docked_station_id) if docked_station_id != "" else {}
	var st_vault: Dictionary = st.get("vault", {})
	trade_summary.text = (
		"CREDITS: %d Cr  •  %s (%.2fx FRONTIER RICHNESS)  •  BLUEPRINTS: %d/%d  •  SELLS PULL FROM HOLD + CITADEL + STATION VAULT"
		% [UniverseState.credits, f_zone, f_rich, UniverseState.unlocked_blueprints.size(), GameCatalog.BLUEPRINT_ORDER.size()]
	)

	# Rebuild Left Column: Commodity Exchange
	for ch in trade_market_rows.get_children():
		ch.queue_free()
	var comm_order: Array[String] = ["iron", "titanium", "crystal", "fuel"]
	for ckey in comm_order:
		if not GameCatalog.COMMODITIES.has(ckey) or not prices.has(ckey):
			continue
		var cd: Dictionary = GameCatalog.COMMODITIES[ckey]
		var pr: Dictionary = prices[ckey]
		var col: Color = cd.get("color", TerminalUI.ACCENT_CYAN)
		var sell_p := int(pr["sell"])
		var buy_p := int(pr["buy"])
		var lot := int(pr["lot_size"])
		var wave := float(pr["wave"])
		var trend := "▲ HIGH" if wave >= 1.08 else ("▼ LOW" if wave <= 0.92 else "• NORM")

		var row_card := PanelContainer.new()
		TerminalUI.style_panel(row_card, Color(col.r, col.g, col.b, 0.50), Color(0.04, 0.06, 0.11, 0.95))
		var vb := VBoxContainer.new()
		vb.add_theme_constant_override("separation", 4)
		row_card.add_child(vb)

		var top_lbl := Label.new()
		top_lbl.add_theme_font_size_override("font_size", 11)
		top_lbl.add_theme_color_override("font_color", col)
		if ckey == "fuel":
			top_lbl.text = "  ⛽ %s  |  Buy %d Cr/u  %s" % [String(cd["name"]).to_upper(), buy_p, trend]
		else:
			var avail := UniverseState.get_combined_ore(ckey) + int(st_vault.get(ckey, 0))
			top_lbl.text = "  ◆ %s (%d avail)  |  Sell %d Cr  •  Buy %d Cr  %s" % [String(cd["name"]).to_upper(), avail, sell_p, buy_p, trend]
		vb.add_child(top_lbl)

		var btns := HBoxContainer.new()
		btns.add_theme_constant_override("separation", 6)
		vb.add_child(btns)

		if ckey != "fuel":
			var b_s10 := Button.new()
			b_s10.text = "SELL 10 (+%dCr)" % (10 * sell_p)
			TerminalUI.style_pill_button(b_s10, TerminalUI.ACCENT_GREEN)
			var k1: String = ckey
			b_s10.pressed.connect(func() -> void: _trade_sell_ore(k1, 10))
			btns.add_child(b_s10)

			var b_sall := Button.new()
			b_sall.text = "SELL ALL"
			TerminalUI.style_pill_button(b_sall, TerminalUI.ACCENT_AMBER)
			b_sall.pressed.connect(func() -> void: _trade_sell_ore(k1, 99999))
			btns.add_child(b_sall)

		var b_buy := Button.new()
		b_buy.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b_buy.text = "BUY +%d %s (-%dCr)" % [lot, String(cd["short"]), lot * buy_p]
		TerminalUI.style_pill_button(b_buy, col)
		var k2: String = ckey
		b_buy.pressed.connect(func() -> void: _trade_buy_lot(k2))
		btns.add_child(b_buy)

		trade_market_rows.add_child(row_card)

	# Rebuild Right Column: Exotic Frontier Blueprints
	for ch in trade_bp_list.get_children():
		ch.queue_free()
	for bp_id in GameCatalog.BLUEPRINT_ORDER:
		var bp: Dictionary = GameCatalog.BLUEPRINTS[bp_id]
		var col: Color = bp.get("color", TerminalUI.ACCENT_VIOLET)
		var owned := UniverseState.has_blueprint(bp_id)
		var bp_card := PanelContainer.new()
		TerminalUI.style_panel(bp_card, TerminalUI.ACCENT_GREEN if owned else Color(col.r, col.g, col.b, 0.55), Color(0.04, 0.06, 0.11, 0.95))
		var hb := HBoxContainer.new()
		hb.add_theme_constant_override("separation", 8)
		bp_card.add_child(hb)

		var info_v := VBoxContainer.new()
		info_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		hb.add_child(info_v)

		var name_l := Label.new()
		name_l.add_theme_font_size_override("font_size", 11)
		name_l.add_theme_color_override("font_color", TerminalUI.ACCENT_GREEN if owned else col)
		name_l.text = "  %s %s  [%s]" % ["✓" if owned else "★", String(bp["name"]).to_upper(), String(bp["tag"])]
		info_v.add_child(name_l)

		var desc_l := Label.new()
		desc_l.add_theme_font_size_override("font_size", 10)
		desc_l.add_theme_color_override("font_color", Color(0.72, 0.82, 0.92))
		desc_l.text = "  %s (or salvage at %.1f+ LY)" % [String(bp["desc"]), float(bp.get("min_frontier_ly", 1.5))]
		desc_l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		info_v.add_child(desc_l)

		var btn_bp := Button.new()
		if owned:
			btn_bp.text = "✓ INSTALLED"
			btn_bp.disabled = true
			TerminalUI.style_pill_button(btn_bp, TerminalUI.ACCENT_GREEN, false)
		else:
			btn_bp.text = "BUY %d Cr" % int(bp.get("cost_credits", 300))
			TerminalUI.style_pill_button(btn_bp, col, true)
			var target_bp: String = bp_id
			btn_bp.pressed.connect(func() -> void: _trade_buy_blueprint(target_bp))
		hb.add_child(btn_bp)

		trade_bp_list.add_child(bp_card)


func _trade_sell_ore(ore_key: String, max_qty: int) -> void:
	if _trade_sell_in_flight:
		return
	var prices := UniverseState.get_sector_market_prices(UniverseState.current_gx, UniverseState.current_gy)
	if not prices.has(ore_key):
		return
	var sell_p := int(prices[ore_key]["sell"])
	var st := UniverseState.get_station_by_id(UniverseState.current_gx, UniverseState.current_gy, docked_station_id) if docked_station_id != "" else {}
	var owns_stn := (
		not st.is_empty()
		and not bool(st.get("is_npc", false))
		and String(st.get("owner", "")).strip_edges().to_lower() == UniverseState.player_name.strip_edges().to_lower()
	)
	var st_vault: Dictionary = st.get("vault", {}) if owns_stn else {}
	var avail_local := UniverseState.get_combined_ore(ore_key)
	var avail_stn := int(st_vault.get(ore_key, 0)) if owns_stn else 0
	var want := mini(max_qty, avail_local + avail_stn)
	if want <= 0:
		SynthAudio.play("ui_error", -6.0)
		_show_toast("NO %s TO SELL" % ore_key.to_upper())
		return
	var take_local := mini(want, avail_local)
	var take_stn := want - take_local
	if take_local > 0:
		UniverseState._spend_combined_ore(ore_key, take_local)
		UniverseState.credits += take_local * sell_p
		UniverseState.save_profile(true)
	if take_stn > 0 and docked_station_id != "" and owns_stn:
		_trade_sell_in_flight = true
		var di := -take_stn if ore_key == "iron" else 0
		var dt := -take_stn if ore_key == "titanium" else 0
		var dc := -take_stn if ore_key == "crystal" else 0
		NetworkClient.transfer_station_resources(UniverseState.current_gx, UniverseState.current_gy, docked_station_id, di, dt, dc, 0.0, func(ok: bool, app: Dictionary) -> void:
			_trade_sell_in_flight = false
			if not is_instance_valid(self):
				return
			var confirmed_stn := -int(app.get(ore_key, 0)) if ok else 0
			var total_sold := take_local + maxi(0, confirmed_stn)
			if confirmed_stn > 0:
				UniverseState.credits += confirmed_stn * sell_p
				UniverseState.save_profile(true)
			if total_sold > 0:
				SynthAudio.play("ui_confirm", -5.0)
				_show_toast("SOLD %d %s FOR +%d Cr!" % [total_sold, ore_key.to_upper(), total_sold * sell_p])
			else:
				SynthAudio.play("ui_error", -6.0)
				_show_toast("STATION VAULT SALE REJECTED")
			_refresh_trade_ui()
			_refresh_station_ui()
		)
		return
	SynthAudio.play("ui_confirm", -5.0)
	_show_toast("SOLD %d %s FOR +%d Cr!" % [take_local, ore_key.to_upper(), take_local * sell_p])
	_refresh_trade_ui()
	_refresh_station_ui()


func _trade_buy_lot(comm_key: String) -> void:
	var prices := UniverseState.get_sector_market_prices(UniverseState.current_gx, UniverseState.current_gy)
	if not prices.has(comm_key):
		return
	var pr: Dictionary = prices[comm_key]
	var lot := int(pr["lot_size"])
	if comm_key != "fuel":
		var cap := 1200 if UniverseState.active_ship_class == "carrier" else UniverseState.get_cargo_cap()
		var used := UniverseState.get_vault_used() if UniverseState.active_ship_class == "carrier" else UniverseState.get_cargo_used()
		var free_cap := maxi(0, cap - used)
		if free_cap <= 0:
			SynthAudio.play("ui_error", -6.0)
			_show_toast("CARGO HOLD FULL (%d/%d) — UNLOAD BEFORE BUYING!" % [used, cap])
			return
		lot = mini(lot, free_cap)
	var cost := lot * int(pr["buy"])
	if not UniverseState.sandbox_mode and UniverseState.credits < cost:
		SynthAudio.play("ui_error", -6.0)
		_show_toast("NEED %d Cr (HAVE %d Cr)" % [cost, UniverseState.credits])
		return
	if not UniverseState.sandbox_mode:
		UniverseState.credits -= cost
	if comm_key == "fuel":
		UniverseState.fuel = minf(UniverseState.max_fuel, UniverseState.fuel + float(lot))
		if UniverseState.active_ship_class == "carrier":
			UniverseState.carrier_fuel = UniverseState.fuel
		UniverseState.save_active_ship_vitals()
		SynthAudio.play("refuel_chime", -5.0)
		_show_toast("PURCHASED +%d REFINED FUEL (-%d Cr)" % [lot, cost])
	else:
		var dst: Dictionary = UniverseState.carrier_vault if UniverseState.active_ship_class == "carrier" else UniverseState.inventory
		dst[comm_key] = int(dst.get(comm_key, 0)) + lot
		SynthAudio.play("ui_confirm", -5.0)
		_show_toast("PURCHASED +%d %s (-%d Cr)" % [lot, comm_key.to_upper(), cost])
	UniverseState.save_profile(true)
	_refresh_trade_ui()
	_refresh_station_ui()


func _trade_buy_blueprint(bp_id: String) -> void:
	var res := UniverseState.buy_blueprint(bp_id)
	if bool(res.get("ok", false)):
		UniverseState.save_profile(true)
		SynthAudio.play("salvage_claim", -5.0)
		_spawn_fx_burst(ship_particle.position, Color(1.0, 0.84, 0.28), 16, 110.0, "★ BLUEPRINT!")
	else:
		SynthAudio.play("ui_error", -6.0)
	_show_toast(String(res["msg"]))
	_refresh_trade_ui()


# --- Cinematic Warp Arrival Hold, Jump Gate Exit Glide & Smooth HUD Fade-In ---
func hold_warp_arrival_reveal() -> void:
	warp_arrival_held = true
	hud_fade_alpha = 0.0
	hud_fade_target = 0.0
	_apply_hud_fade(0.0)
	if gate_exit_active:
		gate_exit_held = true


func release_warp_arrival_reveal() -> void:
	warp_arrival_held = false
	if gate_exit_active:
		gate_exit_held = false
		gate_exit_t = 0.0
		SynthAudio.play("blink_warp", -5.0, 0.92)
		_add_shake(4.2)
		if ship_particle != null:
			_spawn_fx_burst(ship_particle.position, Color(0.62, 0.42, 1.0), 18, 130.0, "◈ GATE EXIT")
	else:
		hud_fade_target = 1.0
		SynthAudio.play("blink_warp", -6.0, 1.04)
		_add_shake(3.0)
		if ship_particle != null:
			_spawn_fx_burst(ship_particle.position, Color(0.32, 0.94, 1.0), 16, 120.0, "⚡ WARP ARRIVAL")


func _apply_hud_fade(a: float) -> void:
	var c := Color(1.0, 1.0, 1.0, clampf(a, 0.0, 1.0))
	if top_left_panel != null:
		top_left_panel.modulate = c
	if top_right_panel != null:
		top_right_panel.modulate = c
	if action_dock_panel != null:
		action_dock_panel.modulate = c
	if bottom_banner != null:
		bottom_banner.modulate = c
	if edge_radar != null:
		edge_radar.modulate = c


func _step_gate_exit_glide(step_dt: float) -> void:
	var st := UniverseState.get_station_by_id(UniverseState.current_gx, UniverseState.current_gy, gate_exit_station_id)
	if st.is_empty():
		gate_exit_active = false
		gate_exit_held = false
		hud_fade_target = 1.0
		return
	var spv := _get_station_world_pos_vel(st)
	if not bool(spv["valid"]):
		gate_exit_active = false
		gate_exit_held = false
		hud_fade_target = 1.0
		return
	var st_pos: Vector2 = spv["pos"]
	var st_vel: Vector2 = spv["vel"]
	var gnode := StationRenderer.find_jump_gate_exit_node(st, st_pos, UniverseState.get_universal_time())
	var gpos: Vector2 = gnode["gate_pos"]
	var epos: Vector2 = gnode["exit_pos"]
	var gang: float = float(gnode["angle"])
	var gfwd: Vector2 = gnode["fwd"]

	if gate_exit_held:
		ship_particle.position = gpos
		ship_particle.velocity = st_vel
		ship_angle = gang
		return

	gate_exit_t = minf(1.0, gate_exit_t + step_dt / 1.18)
	var ease_out := 1.0 - pow(1.0 - gate_exit_t, 2.8)
	ship_particle.position = gpos.lerp(epos, ease_out)
	ship_particle.velocity = st_vel
	ship_angle = gang
	is_thrusting = (gate_exit_t < 0.72)
	target_zoom = lerpf(1.22, GameCatalog.ft("default_zoom", 0.58), clampf((gate_exit_t - 0.35) / 0.65, 0.0, 1.0))

	if gate_exit_t >= 1.0:
		gate_exit_active = false
		gate_exit_station_id = ""
		is_thrusting = false
		ship_particle.position = epos
		ship_particle.velocity = st_vel + gfwd * 24.0
		lagrange_lock_id = String(st.get("lagrange_id", ""))
		lagrange_lock_settled = (lagrange_lock_id != "")
		hud_fade_target = 1.0
		_spawn_fx_burst(epos, Color(0.32, 0.96, 1.0), 10, 75.0)


# --- Milestone 8.1: Monitored Space Enforcement, Ram-Griefing Guard & Station Security Console ---
func _step_security_enforcement(delta: float) -> void:
	patrol_lock_active = false
	if ram_grief_cooldown > 0.0:
		ram_grief_cooldown = maxf(0.0, ram_grief_cooldown - delta)
	if patrol_fire_cooldown > 0.0:
		patrol_fire_cooldown = maxf(0.0, patrol_fire_cooldown - delta)
	if ship_particle == null or station_panel_open or station_dock_phase != "" or dock_anim_phase != "" or hangar_open or gate_exit_active:
		return
	if sector_security.is_empty():
		sector_security = UniverseState.compute_system_security(UniverseState.current_gx, UniverseState.current_gy)
	if not bool(sector_security.get("monitored", false)):
		return

	var min_ram_spd := float(GameCatalog.SECURITY_CFG.get("ram_grief_min_rel_speed", 135.0))
	var now_u := UniverseState.get_universal_time()
	var stations := UniverseState.get_system_stations(UniverseState.current_gx, UniverseState.current_gy)

	# 1. High-Speed Ram-Grief Detection (honors low-speed safety margin so gentle docking bumps never trigger!)
	if ram_grief_cooldown <= 0.0:
		for pid in NetworkClient.room_peers.keys():
			var peer: Dictionary = NetworkClient.room_peers[pid]
			var p_pos: Vector2 = peer.get("render_pos", Vector2.ZERO)
			var p_vel: Vector2 = peer.get("render_vel", Vector2.ZERO)
			if ship_particle.position.distance_to(p_pos) < 30.0:
				var rel_spd := (ship_particle.velocity - p_vel).length()
				if rel_spd >= min_ram_spd:
					ram_grief_cooldown = 8.0
					var push_d := (ship_particle.position - p_pos).normalized()
					if push_d.length_squared() < 0.01:
						push_d = Vector2.RIGHT
					ship_particle.velocity = p_vel + push_d * 55.0
					_add_shake(4.5)
					SynthAudio.play("ui_error", -4.0, 0.72)
					_spawn_fx_burst(ship_particle.position, Color(1.0, 0.30, 0.25), 14, 110.0, "⚠ RAM VIOLATION")
					var vname := String(peer.get("player_name", "Pilot"))
					NetworkClient.report_security_incident(UniverseState.current_gx, UniverseState.current_gy, "ram_grief", vname)
					_show_toast("⛨ MONITORED SPACE VIOLATION: RAMMED %s AT %.0f m/s — BOUNTY ISSUED!" % [vname.to_upper(), rel_spd])
					break

	# 2. Outlaw / Criminal Security Patrol & Station Security Spire Enforcement
	if UniverseState.is_pilot_criminal(now_u) and bool(sector_security.get("patrol_enforced", false)):
		var best_origin := Vector2.ZERO
		var best_dist := 980.0
		var found_enforcer := false
		for st in stations:
			var st_stats := UniverseState.get_station_stats(st, now_u)
			if int(st_stats.get("net_power", 0)) < 0 or int(st_stats.get("security", 0)) <= 0:
				continue
			var spv := _get_station_world_pos_vel(st)
			if not bool(spv["valid"]):
				continue
			var d := ship_particle.position.distance_to(spv["pos"])
			if d < best_dist:
				best_dist = d
				best_origin = spv["pos"]
				found_enforcer = true
		if not found_enforcer and String(sector_security.get("zone_id", "")) == "core_monitored" and not bodies.is_empty():
			# Core Government Patrol Grid enforces throughout Core space near Star / Planets!
			for bi in range(bodies.size()):
				var bpos := UniverseGenerator.get_body_position(bodies, bi, _sim_time)
				var d := ship_particle.position.distance_to(bpos)
				if d < 1400.0 and d < best_dist + 420.0:
					best_dist = d
					best_origin = bpos
					found_enforcer = true
		if found_enforcer:
			patrol_lock_active = true
			patrol_lock_origin = best_origin
			if patrol_fire_cooldown <= 0.0:
				patrol_fire_cooldown = 2.0
				UniverseState.hull = maxf(15.0, UniverseState.hull - 6.0)
				_add_shake(3.0)
				SynthAudio.play("shield_hit", -6.0, 0.85)
				_spawn_fx_burst(ship_particle.position, Color(1.0, 0.28, 0.30), 10, 85.0, "-6 HULL")
				_show_toast("⛨ SECURITY PATROL FIRING ON WANTED VESSEL — DOCK TO PAY BOUNTY OR FLEE TO FRONTIER!")


func _build_security_console_panel() -> void:
	SolarModals.build_security_console_panel(self)


func _set_security_panel_open(open: bool) -> void:
	security_panel_open = open
	if open and security_panel == null:
		_build_security_console_panel()
	if security_panel != null:
		security_panel.visible = open
	if open:
		NetworkClient.fetch_galactic_bounties(func(_b: Array) -> void:
			if is_instance_valid(self) and security_panel_open:
				_refresh_security_console()
		)
		_refresh_security_console()


func _refresh_security_console() -> void:
	SolarModals.refresh_security_console(self)


func _on_sec_pay_bounty_pressed() -> void:
	var cost := UniverseState.bounty_cr
	if UniverseState.credits < cost:
		SynthAudio.play("ui_error", -6.0)
		_show_toast("NEED %d Cr TO PAY OFF BOUNTY!" % cost)
		return
	UniverseState.credits = maxi(0, UniverseState.credits - cost)
	NetworkClient.clear_player_bounty(func(_ok: bool, _paid: int) -> void:
		if is_instance_valid(self):
			SynthAudio.play("ui_confirm", -4.0)
			_show_toast("⛨ BOUNTY CLEARED (-%d Cr) — MONITORED SPACE STANDING RESTORED!" % cost)
			NetworkClient.fetch_galactic_bounties(func(_b: Array) -> void:
				if is_instance_valid(self) and security_panel_open:
					_refresh_security_console()
			)
	)


func _on_sec_donate_pressed() -> void:
	var cost := int(GameCatalog.SECURITY_CFG.get("civic_donation_cost_credits", 150))
	var gain := int(GameCatalog.SECURITY_CFG.get("civic_donation_standing_gain", 12))
	if UniverseState.credits < cost:
		SynthAudio.play("ui_error", -6.0)
		_show_toast("NEED %d Cr FOR CIVIC DONATION" % cost)
		return
	UniverseState.credits -= cost
	NetworkClient.commend_player_standing(gain, func(_ok: bool, new_st: int) -> void:
		if is_instance_valid(self):
			SynthAudio.play("ui_confirm", -4.0)
			_show_toast("⛨ CIVIC DONATION LOGGED: STANDING NOW %+d!" % new_st)
			_refresh_security_console()
	)


func _on_sec_test_drill_pressed() -> void:
	var st := UniverseState.get_station_by_id(UniverseState.current_gx, UniverseState.current_gy, docked_station_id)
	var st_name := String(st.get("name", "Station"))
	NetworkClient.report_security_incident(UniverseState.current_gx, UniverseState.current_gy, "ram_grief", "Patrol Drone (Drill)", st_name, func(enforced: bool, _res: Dictionary) -> void:
		if is_instance_valid(self):
			if enforced:
				SynthAudio.play("ui_error", -5.0)
				_show_toast("⛨ SECURITY DRILL LOGGED — CHECK INCIDENT FEED & BOUNTY BOARD!")
			else:
				_show_toast("UNMONITORED FRONTIER — BUILD A SECURITY SPIRE TO ENABLE INCIDENT LOGGING!")
			NetworkClient.fetch_galactic_bounties(func(_b: Array) -> void:
				if is_instance_valid(self) and security_panel_open:
					_refresh_security_console()
			)
	)


# ==============================================================================
# MILESTONE 8.2 — SHIP WEAPONRY, TOW-CABLE, WRECKS & 8H STATION REINFORCEMENT
# ==============================================================================

func _cycle_ship_weapon_action() -> void:
	var wkey := space_combat.cycle_weapon(1)
	var wd := space_combat.get_weapon_def(wkey)
	SynthAudio.play("ui_click", -7.0)
	_show_toast("WEAPON ARMED: %s — %s" % [String(wd.get("name", "LASER")).to_upper(), String(wd.get("desc", ""))])


func _toggle_tow_cable_action() -> void:
	if ship_particle == null or station_panel_open or docked_in_carrier:
		return
	var res := space_combat.toggle_tow_cable(ship_particle, asteroids, _sim_time, Callable(self, "_spawn_fx_burst"))
	if bool(res.get("attached", false)):
		_show_toast("⛓ VERLET TOW-CABLE ATTACHED TO %s — FLY SMOOTHLY TO TOW!" % String(res.get("label", "OBJECT")))
	elif space_combat.tow_active == false and String(res.get("label", "")) == "":
		_show_toast("NO CARGO POD OR ASTEROID WITHIN TOW RANGE (210m)")


func _fire_ship_weapon_once() -> void:
	if ship_particle == null or station_panel_open or hangar_open or trade_panel_open or logistics_panel_open or security_panel_open or ship_selector_open or docked_in_carrier:
		return
	space_combat.fire_player_weapon(ship_particle, ship_angle, UniverseState.active_ship_class, nav_target_id, Callable(self, "_spawn_fx_burst"))


func _step_space_combat(delta: float) -> void:
	var docked_safe := station_panel_open or (docked_in_carrier and UniverseState.active_ship_class != "carrier") or warp_arrival_held or gate_exit_active
	var modals_open := hangar_open or capship_panel_open or landing_picker_open or trade_panel_open or logistics_panel_open or security_panel_open or ship_selector_open
	if not docked_safe and not modals_open:
		var pad_fire := InputBindings.using_gamepad and Input.is_action_pressed("mine") and mining_target_index < 0
		var fire_pressed := weapon_fire_held or Input.is_physical_key_pressed(KEY_X) or pad_fire
		if fire_pressed:
			space_combat.fire_player_weapon(ship_particle, ship_angle, UniverseState.active_ship_class, nav_target_id, Callable(self, "_spawn_fx_burst"))

	var stns := UniverseState.get_system_stations(UniverseState.current_gx, UniverseState.current_gy)
	space_combat.step(
		delta,
		ship_particle,
		UniverseState.active_ship_class,
		bodies,
		asteroids,
		stns,
		Callable(self, "_get_station_world_pos_vel"),
		_sim_time,
		docked_safe,
		Callable(self, "_spawn_fx_burst"),
		Callable(self, "_show_toast"),
		Callable(self, "_on_player_ship_destroyed"),
		Callable(self, "_on_station_weapon_hit")
	)


func _on_station_weapon_hit(st: Dictionary, dmg: float, hit_pos: Vector2) -> void:
	var st_id := String(st.get("id", ""))
	if st_id == "":
		return
	var res := UniverseState.apply_local_station_damage(UniverseState.current_gx, UniverseState.current_gy, st_id, dmg)
	if bool(res.get("reinforced", false)):
		_spawn_fx_burst(hit_pos, Color(0.98, 0.84, 0.34), 10, 80.0, "⛨ REINFORCED")
		var rem_s := int(res.get("remaining_sec", 0))
		_show_toast("⛨ %s IS UNDER 8H REINFORCEMENT PROTECTION (%dh %02dm REMAINING)!" % [String(st.get("name", "STATION")).to_upper(), floori(float(rem_s) / 3600.0), floori(float(rem_s % 3600) / 60.0)])
	elif bool(res.get("triggered_reinforcement", false)):
		SynthAudio.play("shield_hit", -3.0, 0.72)
		_spawn_fx_burst(hit_pos, Color(0.98, 0.84, 0.34), 20, 140.0, "⛨ 8H SHIELD LOCK!")
		_show_toast("⛨ %s SHIELD HIT 50%% — 8-HOUR REINFORCEMENT PROTECTION ENGAGED!" % String(st.get("name", "STATION")).to_upper())
	else:
		SynthAudio.play("shield_hit", -6.0)
		_spawn_fx_burst(hit_pos, Color(0.34, 0.92, 1.0), 8, 70.0, "-%d SHD" % int(roundf(dmg)))
	NetworkClient.damage_station(UniverseState.current_gx, UniverseState.current_gy, st_id, dmg)


func _on_player_ship_destroyed() -> void:
	if ship_particle == null:
		return
	if descent_active:
		_exit_orbital_descent("")
	ascent_active = false
	# Drop 60% of current cargo hold into a physicalized, towable Salvage Cargo Pod!
	var drop_fe := int(floorf(float(UniverseState.inventory.get("iron", 0)) * 0.6))
	var drop_ti := int(floorf(float(UniverseState.inventory.get("titanium", 0)) * 0.6))
	var drop_cry := int(floorf(float(UniverseState.inventory.get("crystal", 0)) * 0.6))
	UniverseState.inventory["iron"] = maxi(0, int(UniverseState.inventory.get("iron", 0)) - drop_fe)
	UniverseState.inventory["titanium"] = maxi(0, int(UniverseState.inventory.get("titanium", 0)) - drop_ti)
	UniverseState.inventory["crystal"] = maxi(0, int(UniverseState.inventory.get("crystal", 0)) - drop_cry)
	if drop_fe + drop_ti + drop_cry > 0:
		space_combat.spawn_cargo_pod(ship_particle.position, ship_particle.velocity * 0.3, drop_fe, drop_ti, drop_cry, 0, "%s CARGO WRECK" % UniverseState.player_name.to_upper())
	_spawn_fx_burst(ship_particle.position, Color(1.0, 0.42, 0.20), 26, 165.0, "HULL BREACH!")
	SynthAudio.play("ui_error", -2.5, 0.55)
	_add_shake(14.0)

	# Insured Emergency Hull Reconstruction at Citadel Carrier or safe orbit!
	UniverseState.hull = UniverseState.max_hull
	UniverseState.heat = 0.0
	space_combat.sync_for_ship(UniverseState.active_ship_class, true)
	space_combat.release_tow()
	if carrier_particle != null and UniverseState.active_ship_class != "carrier" and UniverseState.active_ship_class != "capship":
		ship_particle.position = carrier_particle.position + Vector2(65.0, 0.0)
		ship_particle.velocity = carrier_particle.velocity
		_show_toast("⚠ HULL BREACH! INSURED RECONSTRUCTION AT CITADEL — RECOVER YOUR CARGO WRECK POD!")
	else:
		var safe_r := float(bodies[0].get("radius", 90.0)) * 11.5 if not bodies.is_empty() else 1200.0
		var v_c := sqrt((UniverseGenerator.G_CONST * float(bodies[0].get("mass", 400000.0))) / safe_r) if not bodies.is_empty() else 120.0
		ship_particle.position = Vector2(safe_r, 0.0)
		ship_particle.velocity = Vector2(0.0, v_c)
		var hull_tag := "SOVEREIGN CAPSHIP" if UniverseState.active_ship_class == "capship" else "CITADEL"
		_show_toast("⚠ HULL BREACH! INSURED %s RECONSTRUCTION IN SAFE ORBIT!" % hull_tag)
	UniverseState.mark_dirty()


# ==============================================================================
# MILESTONE 9.3 — STANDALONE BOARDABLE CAPITAL SHIP ARCHITECT & CITADEL LIGHTBAR
# ==============================================================================

func _toggle_citadel_lightbar() -> void:
	citadel_lightbar_on = not citadel_lightbar_on
	SynthAudio.play("ui_click", -5.0, 1.15 if citadel_lightbar_on else 0.85)
	if btn_dock_lightbar != null:
		TerminalUI.style_pill_button(btn_dock_lightbar, TerminalUI.ACCENT_CYAN, citadel_lightbar_on)
	_broadcast_realtime_ship_state(true)
	_show_toast("🔦 CITADEL FORWARD LIGHTBAR: %s" % ("FLOODLIGHT ACTIVE" if citadel_lightbar_on else "STANDBY"))


func _find_nearby_coop_capship_id() -> String:
	if ship_particle == null:
		return ""
	for pid in NetworkClient.room_peers.keys():
		var peer: Dictionary = NetworkClient.room_peers[pid]
		if String(peer.get("ship_class", "")) == "capship":
			var ppos: Vector2 = peer.get("render_pos", Vector2.ZERO)
			if ship_particle.position.distance_to(ppos) <= 230.0:
				return "capship_%s" % UniverseState.callsign_to_slug(String(peer.get("player_name", "pilot")))
	return ""


func _can_board_capship_decks() -> bool:
	if UniverseState.active_ship_class == "capship":
		return true
	return _find_nearby_coop_capship_id() != ""


func _board_capital_ship_decks() -> void:
	if ship_particle == null:
		return
	var target_cs_id := ""
	if UniverseState.active_ship_class == "capship":
		target_cs_id = UniverseState.get_capship_station_id()
	else:
		target_cs_id = _find_nearby_coop_capship_id()
	if target_cs_id == "":
		_show_toast("COMMISSION OR APPROACH A SOVEREIGN CAPITAL SHIP TO BOARD ITS DECKS!")
		return
	sync_orbital_state_to_universe()
	UniverseState.save_active_ship_vitals()
	_set_capship_panel_open(false)
	_set_hangar_open(false)
	SynthAudio.play("dock_lock", -4.0)
	enter_station_interior.emit(target_cs_id, "cs_bridge")


func _station_has_ready_capship_drydock(st_id: String) -> bool:
	if st_id == "":
		return false
	var st := UniverseState.get_station_by_id(UniverseState.current_gx, UniverseState.current_gy, st_id)
	if st.is_empty():
		return false
	var now_u := UniverseState.get_universal_time()
	for dd in StationRenderer.find_capship_drydocks(st, Vector2.ZERO, now_u):
		if bool(dd["ready"]):
			return true
	return false


func _on_station_capship_drydock_pressed() -> void:
	if docked_station_id == "":
		return
	if not _station_has_ready_capship_drydock(docked_station_id):
		SynthAudio.play("ui_error", -6.0)
		_show_toast("BUILD 3+ CONTIGUOUS CAPITAL DRYDOCK GANTRIES IN A STRAIGHT LINE FIRST!")
		return
	if not UniverseState.capship_owned:
		var res := UniverseState.commission_capital_ship(docked_station_id)
		if bool(res.get("ok", false)):
			SynthAudio.play("salvage_claim", -3.0)
			_add_shake(4.5)
			UniverseState.save_profile(true)
			_show_toast("★ SOVEREIGN CAPITAL SHIP BUILT AT STATION DRYDOCK! TAKE HELM, BOLT HARDPOINTS, OR TRANSFER SHUTTLES!")
			_refresh_station_ui()
			_refresh_hangar_ui()
			_refresh_ship_selector_ui()
			_set_capship_panel_open(true)
		else:
			SynthAudio.play("ui_error", -5.0)
			_show_toast(String(res.get("error", "CANNOT COMMISSION CAPITAL SHIP")))
		return
	if UniverseState.capship_moored_station_id == "":
		UniverseState.capship_moored_station_id = docked_station_id
		UniverseState.capship_gx = UniverseState.current_gx
		UniverseState.capship_gy = UniverseState.current_gy
	_set_capship_panel_open(true)


func _on_open_capship_pressed() -> void:
	if not UniverseState.capship_owned:
		if station_panel_open and _station_has_ready_capship_drydock(docked_station_id):
			_on_station_capship_drydock_pressed()
		else:
			SynthAudio.play("ui_error", -6.0)
			_show_toast("A CAPITAL SHIP CANNOT DOCK ON A CITADEL — BUILD A 3+ SEGMENT CAPITAL DRYDOCK ON A SPACE STATION FIRST!")
		return
	_set_capship_panel_open(true)


func _take_capship_helm() -> void:
	if not UniverseState.capship_owned:
		_on_open_capship_pressed()
		return
	if UniverseState.active_ship_class == "capship":
		_set_capship_panel_open(false)
		_set_hangar_open(false)
		_show_toast("ALREADY AT SOVEREIGN CAPITAL SHIP HELM")
		return
	# Launch directly from the Space Station's 3+ Capital Drydock slipway (never from inside the Citadel!)
	var moor_st_id := docked_station_id if (docked_station_id != "" and _station_has_ready_capship_drydock(docked_station_id)) else UniverseState.capship_moored_station_id
	var st := UniverseState.get_station_by_id(UniverseState.current_gx, UniverseState.current_gy, moor_st_id)
	if st.is_empty():
		SynthAudio.play("ui_error", -6.0)
		_show_toast("DOCK AT THE SPACE STATION HOLDING YOUR 3+ CAPITAL DRYDOCK TO BOARD YOUR SOVEREIGN CAPSHIP!")
		return
	var spv := _get_station_world_pos_vel(st)
	if not bool(spv["valid"]):
		return
	var dry_node := StationRenderer.find_best_dock_node(st, spv["pos"], false, UniverseState.get_universal_time(), Vector2.INF, "", true)
	if dry_node.is_empty():
		SynthAudio.play("ui_error", -6.0)
		_show_toast("STATION CAPITAL DRYDOCK NEEDS 3+ COMPLETED SEGMENTS TO LAUNCH SOVEREIGN CAPSHIP!")
		return
	# Safely park the Citadel Carrier at this station berth / orbit before stepping onto the Capital Ship bridge!
	if UniverseState.active_ship_class == "carrier" and ship_particle != null:
		UniverseState.carrier_fuel = UniverseState.fuel
		UniverseState.carrier_hull = UniverseState.hull
		UniverseState.carrier_deployed = true
		UniverseState.carrier_gx = UniverseState.current_gx
		UniverseState.carrier_gy = UniverseState.current_gy
		UniverseState.carrier_pos = ship_particle.position
		UniverseState.carrier_vel = ship_particle.velocity
		UniverseState.carrier_angle = ship_angle
		UniverseState.carrier_berthed_station_id = moor_st_id
		UniverseState.carrier_berthed_module_id = String(station_dock_node.get("module_id", ""))
		carrier_berthed_station_id = moor_st_id
		carrier_berthed_module_id = UniverseState.carrier_berthed_module_id
		carrier_particle = ship_particle.duplicate_particle()
		carrier_angle = ship_angle
	UniverseState.set_active_ship_class("capship")
	space_combat.sync_for_ship("capship", true)
	var cs_spec := UniverseState.get_ship_spec("capship")
	var app_pos: Vector2 = dry_node["approach_pos"]
	var st_vel: Vector2 = spv["vel"]
	ship_particle = VerletParticle.new(app_pos.x, app_pos.y, st_vel.x, st_vel.y, float(cs_spec["mass"]))
	ship_particle.acceleration = UniverseGenerator.compute_gravity_at(bodies, ship_particle.position, _sim_time)
	ship_angle = float(dry_node["angle"])
	docked_station_id = ""
	station_dock_phase = ""
	station_panel_open = false
	station_panel.visible = false
	if descent_active:
		_exit_orbital_descent("")
	ascent_active = false
	ascent_body_index = -1
	ascent_t = 0.0
	ascent_scale = 1.0
	docked_in_carrier = false
	dock_anim_phase = ""
	hangar_open = false
	hangar_panel.visible = false
	_set_capship_panel_open(false)
	SynthAudio.play("undock_launch", -4.0)
	_add_shake(4.0)
	_spawn_fx_burst(app_pos, Color(0.76, 0.48, 1.0), 16, 95.0, "❖ CAPSHIP UNDOCKED!")
	_show_toast("🚀 SOVEREIGN CAPITAL SHIP LAUNCHED FROM STATION DRYDOCK! PRESS [I] ANYTIME TO WALK DECKS!")


func _draw_capship_modules() -> void:
	SolarWorldRenderer.draw_capship_modules(self)


func _draw_carrier_modules() -> void:
	pass


func _on_capship_mod_selected(mod_key: String) -> void:
	capship_selected_mod = mod_key
	SynthAudio.play("ui_click", -8.0)
	_refresh_capship_architect_panel()


func _on_capship_slot_install(slot_id: String) -> void:
	var sp: Dictionary = GameCatalog.CAPSHIP_MODULES.get(capship_selected_mod, {})
	var sel_short := String(sp.get("short", capship_selected_mod.to_upper()))
	var r := UniverseState.install_capship_module(slot_id, capship_selected_mod)
	if bool(r.get("ok", false)):
		space_combat.sync_for_ship(UniverseState.active_ship_class, false)
		SynthAudio.play("ui_confirm", -4.0)
		_show_toast("❖ BOLTED %s ONTO SOVEREIGN CAPSHIP %s!" % [sel_short, slot_id.to_upper()])
		_refresh_capship_architect_panel()
		_refresh_hangar_ui()
	else:
		SynthAudio.play("ui_error", -6.0)
		_show_toast(String(r.get("error", "INSUFFICIENT ORE")))


func _on_capship_slot_salvage(slot_id: String) -> void:
	var r := UniverseState.salvage_capship_module(slot_id)
	if bool(r.get("ok", false)):
		space_combat.sync_for_ship(UniverseState.active_ship_class, false)
		SynthAudio.play("ui_click", -6.0)
		_show_toast("SALVAGED HARDPOINT (+Fe:%d Ti:%d Cry:%d)" % [int(r["refund_fe"]), int(r["refund_ti"]), int(r["refund_cry"])])
		_refresh_capship_architect_panel()
		_refresh_hangar_ui()


func _build_capship_architect_panel() -> void:
	SolarModals.build_capship_architect_panel(self)


func _set_capship_panel_open(open_state: bool) -> void:
	capship_panel_open = open_state
	if open_state and capship_panel == null:
		_build_capship_architect_panel()
	if capship_panel != null:
		capship_panel.visible = open_state
	if open_state:
		_refresh_capship_architect_panel()


func _refresh_capship_architect_panel() -> void:
	SolarModals.refresh_capship_architect_panel(self)


# ==============================================================================
# MILESTONE 9.2 — ORBITAL LANDING-ZONE PICKER (CLICKABLE PLANET DISK PINS + FOBs)
# ==============================================================================

func _build_landing_picker_panel() -> void:
	SolarModals.build_landing_picker_panel(self)


func _set_landing_picker_open(open_state: bool) -> void:
	landing_picker_open = open_state
	if open_state and landing_picker_panel == null:
		_build_landing_picker_panel()
	if landing_picker_panel != null:
		landing_picker_panel.visible = open_state


func _open_landing_picker(bi: int) -> void:
	if bi <= 0 or bi >= bodies.size():
		return
	_enter_orbital_descent(bi)


func _enter_orbital_descent(bi: int) -> void:
	if bi <= 0 or bi >= bodies.size() or ship_particle == null:
		return
	if descent_dsky_panel == null:
		SolarModals.build_descent_dsky_panel(self)
	var b: Dictionary = bodies[bi]
	var b_key := String(b.get("biome", "desert"))
	var b_rad := float(b.get("radius", 120.0))
	var b_moon := int(b.get("parent_index", 0)) > 0
	landing_picker_body_index = bi
	landing_picker_cm = ContinentMapScript.build_for_planet(UniverseState.universe_seed, UniverseState.current_gx, UniverseState.current_gy, bi, b_key, b_rad, b_moon)
	var ops := UniverseState.get_body_outposts(UniverseState.current_gx, UniverseState.current_gy, bi)
	landing_picker_zones = landing_picker_cm.get_all_landing_zones_with_fobs(ops)
	descent_lz_markers = OrbitalDescent.build_rim_lz_markers(landing_picker_zones, landing_picker_cm)
	descent_target_lz_id = String(descent_lz_markers[0]["id"]) if not descent_lz_markers.is_empty() else "lz_01"

	autopilot_active = false
	_clear_orbit_lock()
	if supercruise_active:
		_set_supercruise(false, "")
	camera_free_pan = false
	manual_zoom_override = false

	var inj := OrbitalDescent.inject_clean_orbit(bodies, bi, ship_particle, _sim_time)
	descent_orbit_dir = float(inj["orbit_dir"])
	descent_orbit_r = float(inj["orbit_r"])
	ship_angle = float(inj["ship_angle"])
	descent_body_index = bi
	descent_active = true
	descent_agc_phase = ""
	descent_pdi_eta = 0.0
	descent_pred = OrbitalDescent.predict_planet_frame_arc(bodies, bi, ship_particle, _sim_time, descent_lz_markers)
	if planet_visual_layer != null:
		planet_visual_layer.locked_body_index = bi
	action_dock_panel.visible = false
	bottom_banner.visible = false
	if descent_dsky_panel != null:
		descent_dsky_panel.visible = true
		SolarModals.rebuild_descent_lz_buttons(self)
		SolarModals.refresh_descent_dsky_ui(self)
	SynthAudio.play("dock_lock", -6.0, 1.08)
	_show_toast("ORBITAL DESCENT: %s — BURN RETROGRADE OR ARM 🔥 BURN_BABY_BURN [G]!" % String(b.get("name", "PLANET")).to_upper())


func _exit_orbital_descent(msg: String = "") -> void:
	descent_active = false
	descent_body_index = -1
	descent_agc_phase = ""
	descent_pred = {}
	if planet_visual_layer != null:
		planet_visual_layer.locked_body_index = -1
	if descent_dsky_panel != null:
		descent_dsky_panel.visible = false
	action_dock_panel.visible = true
	bottom_banner.visible = true
	manual_zoom_override = false
	if msg != "":
		_show_toast(msg)


func _toggle_agc_pdi_burn() -> void:
	if not descent_active or descent_body_index <= 0:
		return
	if descent_agc_phase != "":
		descent_agc_phase = ""
		SynthAudio.play("ui_click", -7.0)
		_show_toast("AGC DISARMED — MANUAL VERLET DESCENT CONTROL")
	else:
		if not UniverseState.sandbox_mode and UniverseState.fuel < 2.0:
			SynthAudio.play("ui_error", -6.0)
			_show_toast("⚠ FUEL DEPLETED — USE INSTANT LAND OR CIRCULARIZE EMERGENCY RCS!")
			return
		descent_agc_phase = "coast"
		var tgt := OrbitalDescent.find_marker_by_id(descent_lz_markers, descent_target_lz_id)
		SynthAudio.play("ui_confirm", -5.0)
		_show_toast("🔥 AGC ARMED FOR %s — COASTING TO PDI IGNITION WINDOW!" % String(tgt.get("code", "LZ-01")))
	SolarModals.refresh_descent_dsky_ui(self)


func _circularize_descent_orbit() -> void:
	if not descent_active or descent_body_index <= 0 or ship_particle == null:
		return
	if not UniverseState.sandbox_mode and UniverseState.fuel < 2.0:
		SynthAudio.play("ui_error", -6.0)
		_show_toast("⚠ NEED 2.0 FUEL TO RE-CIRCULARIZE ORBIT!")
		return
	if not UniverseState.sandbox_mode:
		UniverseState.fuel = maxf(0.0, UniverseState.fuel - 2.0)
	descent_agc_phase = ""
	var inj := OrbitalDescent.inject_clean_orbit(bodies, descent_body_index, ship_particle, _sim_time)
	descent_orbit_dir = float(inj["orbit_dir"])
	descent_orbit_r = float(inj["orbit_r"])
	ship_angle = float(inj["ship_angle"])
	descent_pred = OrbitalDescent.predict_planet_frame_arc(bodies, descent_body_index, ship_particle, _sim_time, descent_lz_markers)
	SolarModals.refresh_descent_dsky_ui(self)
	SynthAudio.play("ui_confirm", -6.0)
	_show_toast("ORBIT RE-CIRCULARIZED AT %.0fm — READY FOR NEW DESCENT PASS" % (descent_orbit_r - float(bodies[descent_body_index]["radius"])))


func _cycle_descent_target_lz(step_dir: int) -> void:
	if descent_lz_markers.is_empty():
		return
	var cur_i := 0
	for i in range(descent_lz_markers.size()):
		if String(descent_lz_markers[i]["id"]) == descent_target_lz_id:
			cur_i = i
			break
	var next_i := posmod(cur_i + step_dir, descent_lz_markers.size())
	descent_target_lz_id = String(descent_lz_markers[next_i]["id"])
	if descent_agc_phase != "":
		descent_agc_phase = "coast"
	SolarModals.rebuild_descent_lz_buttons(self)
	SolarModals.refresh_descent_dsky_ui(self)
	SynthAudio.play("ui_click", -8.0)


func _try_select_descent_rim_lz(world_pos: Vector2) -> bool:
	if not descent_active or descent_body_index <= 0 or descent_body_index >= bodies.size():
		return false
	var b_pos := UniverseGenerator.get_body_position(bodies, descent_body_index, _sim_time)
	var b_rad := float(bodies[descent_body_index]["radius"])
	var best_id := ""
	var best_d := 34.0 / maxf(camera.zoom.x, 0.3)
	for m in descent_lz_markers:
		var mp := b_pos + Vector2.RIGHT.rotated(float(m["angle"])) * (b_rad + 14.0)
		var d := world_pos.distance_to(mp)
		if d < best_d:
			best_d = d
			best_id = String(m["id"])
	if best_id != "":
		descent_target_lz_id = best_id
		if descent_agc_phase != "":
			descent_agc_phase = "coast"
		SolarModals.rebuild_descent_lz_buttons(self)
		SolarModals.refresh_descent_dsky_ui(self)
		SynthAudio.play("ui_click", -7.0)
		var sel_m := OrbitalDescent.find_marker_by_id(descent_lz_markers, best_id)
		_show_toast("TARGET LZ LOCKED: %s — %s" % [String(sel_m.get("code", "")), String(sel_m.get("name", ""))])
		return true
	return false


func _instant_land_from_descent() -> void:
	if not descent_active or descent_body_index <= 0:
		return
	var bi := descent_body_index
	var lz_id := descent_target_lz_id if descent_target_lz_id != "" else "lz_01"
	_exit_orbital_descent("")
	landing_picker_body_index = bi
	_confirm_land_at_zone(lz_id)


func _check_descent_surface_touchdown() -> bool:
	if not descent_active or descent_body_index <= 0 or descent_body_index >= bodies.size() or ship_particle == null:
		return false
	var bi := descent_body_index
	var b: Dictionary = bodies[bi]
	var b_pos := UniverseGenerator.get_body_position(bodies, bi, _sim_time)
	var b_vel := UniverseGenerator.get_body_velocity(bodies, bi, _sim_time)
	var b_rad := float(b.get("radius", 120.0))
	var rel_p := ship_particle.position - b_pos
	var dist := rel_p.length()
	if dist > b_rad + OrbitalDescent.TOUCHDOWN_MARGIN_PX:
		return false

	var n_dir := (rel_p / dist) if dist > 0.01 else Vector2.RIGHT
	var impact_ang := wrapf(n_dir.angle(), 0.0, TAU)
	var rel_v := ship_particle.velocity - b_vel
	var rad_spd := maxf(0.0, -rel_v.dot(n_dir))
	var matched_lz := OrbitalDescent.find_lz_at_angle(descent_lz_markers, impact_ang)
	var lz_id := ""
	if not matched_lz.is_empty():
		lz_id = String(matched_lz["id"])
	elif descent_agc_phase == "terminal" and descent_target_lz_id != "":
		lz_id = descent_target_lz_id
	else:
		lz_id = "wild:%d" % (int(roundf(rad_to_deg(impact_ang))) % 360)

	# Forgiving prototype entry evaluation: hot entry scuffs shields & spikes heat, never instakills!
	UniverseState.record_charter_step("apollo_descent")
	if rad_spd >= OrbitalDescent.HOT_ENTRY_RADIAL_SPD:
		if space_combat != null:
			space_combat.ship_shield = maxf(0.0, space_combat.ship_shield - minf(space_combat.ship_max_shield * 0.25, 22.0))
		UniverseState.heat = minf(92.0, UniverseState.heat + 35.0)
		SynthAudio.play("impact_thud", -3.0, 0.92)
		_add_shake(7.0)
		UniverseState.notify("🔥 HOT ATMOSPHERIC ENTRY (%.0f m/s) — ROUGH TOUCHDOWN!" % rad_spd)
	else:
		SynthAudio.play("contact_light", -3.5, 1.0)
		_spawn_fx_burst(ship_particle.position, Color(0.28, 1.0, 0.64), 16, 85.0, "CONTACT LIGHT!")
		UniverseState.notify("✓ CONTACT LIGHT — SMOOTH APOLLO TOUCHDOWN!")

	_exit_orbital_descent("")
	landing_picker_body_index = bi
	_confirm_land_at_zone(lz_id)
	return true


func _step_orbital_ascent(step_dt: float) -> void:
	if not ascent_active or ascent_body_index <= 0 or ascent_body_index >= bodies.size() or ship_particle == null:
		ascent_active = false
		return
	var b: Dictionary = bodies[ascent_body_index]
	var b_pos := UniverseGenerator.get_body_position(bodies, ascent_body_index, _sim_time)
	var b_vel := UniverseGenerator.get_body_velocity(bodies, ascent_body_index, _sim_time)
	ascent_t = minf(1.0, ascent_t + step_dt / maxf(ascent_dur, 0.5))
	var fr := OrbitalDescent.compute_ascent_frame(b, b_pos, b_vel, ascent_origin_lon, ascent_t, ascent_orbit_dir)
	ship_particle.position = fr["pos"]
	ship_particle.velocity = fr["vel"]
	ship_angle = float(fr["angle"])
	ascent_scale = float(fr["scale"])
	is_thrusting = true
	is_reversing = false
	orbit_lock_rcs_active = false

	_ascent_fx_timer += step_dt
	if _ascent_fx_timer >= 0.075:
		_ascent_fx_timer = 0.0
		var tail_pos: Vector2 = ship_particle.position - Vector2.RIGHT.rotated(ship_angle) * 14.0
		var fx_col := Color(1.0, 0.72, 0.24) if bool(fr["in_atmo"]) else Color(0.35, 0.94, 1.0)
		_spawn_fx_burst(tail_pos, fx_col, 4 if bool(fr["in_atmo"]) else 2, 65.0)
	if bool(fr["in_atmo"]):
		_add_shake(0.55)

	if ascent_t >= 1.0:
		ascent_active = false
		ascent_body_index = -1
		ascent_scale = 1.0
		is_thrusting = false
		if planet_visual_layer != null:
			planet_visual_layer.locked_body_index = -1
		action_dock_panel.visible = true
		warp_trail.clear()
		# Guarantee emergency orbital RCS reserve (60s cooldown so liftoff cannot be looped for free fuel!)
		var now_lift := UniverseState.get_universal_time()
		if not UniverseState.sandbox_mode and UniverseState.fuel < 8.0 and (now_lift - UniverseState.last_liftoff_reserve_sec) >= 60.0:
			UniverseState.fuel = 8.0
			UniverseState.last_liftoff_reserve_sec = now_lift
			UniverseState.save_active_ship_vitals()
		SynthAudio.play("contact_light", -3.5, 1.0)
		_spawn_fx_burst(ship_particle.position, Color(0.28, 1.0, 0.68), 18, 95.0, "✓ ORBIT INSERTED")
		_show_toast("✓ ORBITAL INSERTION COMPLETE — %s ORBIT ESTABLISHED • CONTROLS ONLINE!" % String(b.get("name", "PLANET")).to_upper())


func _refresh_landing_picker_ui() -> void:
	SolarModals.refresh_landing_picker_ui(self)


func _draw_landing_picker_disk() -> void:
	SolarModals.draw_landing_picker_disk(self)


func _on_landing_picker_disk_input(event: InputEvent) -> void:
	SolarModals.handle_landing_picker_disk_input(self, event)


func _confirm_land_at_zone(lz_id: String) -> void:
	var bi := landing_picker_body_index
	if bi <= 0 or bi >= bodies.size():
		_set_landing_picker_open(false)
		return
	_set_landing_picker_open(false)
	_save_carrier_before_leave()
	SynthAudio.play("planet_land", -4.5)
	UniverseState.selected_landing_zone_id = lz_id
	UniverseState.saved_orbit_body_index = bi
	UniverseState.landed_body_index = bi
	land_on_body.emit(bi)
