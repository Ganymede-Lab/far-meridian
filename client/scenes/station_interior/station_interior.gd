extends Node2D
## Milestone 6.5 — Walkable Co-op Modular Space Station Interior, Upgradeable Room Components & Research Buffs.
## Dynamically generates a 1:1 navigable top-down deck map directly from your station's
## exact snap-socket (cell_x, cell_y) modules, connects adjacent rooms with pressurized doors,
## renders distinct visual themes per module type (Solar Glass Walkways, Command Bridge,
## Docking Bays, Trade Promenade, Quantum Chamber, Tactical Ops, Crew Lounges & Hydroponics),
## and hosts live co-op WebSocket hangout rooms (`station:<gx>,<gy>:<station_id>`).

signal return_to_ship(station_id: String, module_id: String, boarded_ship_class: String, is_flyout: bool)

@warning_ignore("shadowed_global_identifier")
const WorldFxHelper := preload("res://core/ui/world_fx_helper.gd")

const WALK_SPEED := 195.0
const PLAYER_RADIUS := 13.0
const DIR_VECS: Array[Vector2i] = [
	Vector2i(1, 0),
	Vector2i(0, 1),
	Vector2i(-1, 0),
	Vector2i(0, -1),
]
const EMOTE_CYCLE: Array[String] = [
	"👋 HELLO!",
	"⚡ MAX POWER!",
	"🔬 RESEARCHING",
	"☕ VIBING",
	"❖ NICE STATION!",
]

var room_size: float = 260.0
var door_width: float = 76.0
var wall_thick: float = 18.0

var station_id: String = ""
var entry_module_id: String = ""
var station_data: Dictionary = {}
var rooms_by_cell: Dictionary = {} # Vector2i -> Dictionary
var rooms_by_mod_id: Dictionary = {} # String -> Dictionary
var interactive_slots: Array[Dictionary] = []
var interactive_terminals: Array[Dictionary] = []
var backdrop_stars: Array[Dictionary] = []

var astronaut_pos: Vector2 = Vector2.ZERO
var astronaut_facing: float = 0.0
var astronaut_tex: ImageTexture
var docked_ship_tex: Texture2D = null
var carrier_tex: Texture2D = null
var ship_textures_by_class: Dictionary = {} # ship_class -> Texture2D
var active_shuttle_bay_id: String = ""
var moored_citadel_berths: Dictionary = {}
var bay_order: Array[String] = [] # Sorted built docking_pier module IDs -> BAY 01..NN
var berth_order: Array[String] = [] # Sorted built citadel_berth module IDs -> BERTH 01..NN
var bay_occupancy: Dictionary = {} # module_id -> { bay_label, kind, ship_class, owner, is_active }
var berth_occupancy: Dictionary = {} # module_id -> { berth_label, occupied, is_local, owner }
var local_citadel_berth_id: String = ""
var has_any_built_bays: bool = false
var arrived_ship_class: String = ""
var arrived_bay_id: String = ""
var staged_bay_id: String = "" # The SINGLE active Launch Bay currently holding the pilot's staged small ship
var staged_ship_class: String = "" # The ship currently staged on staged_bay_id (all other parked ships rest in Sub-Deck Storage!)
var subdeck_ships: Array[String] = [] # Unlocked player ships stowed below deck at this station (alliance-scalable!)
var subdeck_capacity: int = 0

# 2-Stage Hydraulic Hangar Pad Elevator state:
#  - "lowering": retracts current ship cleanly into Sub-Deck shaft (0.85s) before raising the called ship!
#  - "raising": elevates called ship onto the pad (0.95s)
var elev_phase: String = "" # "", "lowering", "raising"
var elev_bay_id: String = ""
var elev_t: float = 1.0
var elev_old_ship_class: String = ""
var elev_queued_ship_class: String = ""
var elev_queued_bay_id: String = ""

# Physicalized Hangar Blast-Door Fly-Out Launch Sequence state!
var flyout_active: bool = false
var flyout_t: float = 0.0
var flyout_bay_id: String = ""
var flyout_ship_class: String = ""
var flyout_bay_center: Vector2 = Vector2.ZERO
var flyout_is_citadel: bool = false
const FLYOUT_DURATION := 1.35

var guide_target_mod_id: String = ""
var guide_target_label: String = ""
var guide_path_cells: Array[Vector2i] = []
var _last_guide_room_cell: Vector2i = Vector2i(9999, 9999)

var nearest_slot: Dictionary = {}
var nearest_terminal: Dictionary = {}
var current_room_cell: Vector2i = Vector2i.ZERO

var modal_mode: String = "" # "", "slot", "research"
var room_modal_open: bool = false
var modal_slot_info: Dictionary = {}
var modal_research_tracks: Array[String] = []
var modal_research_title: String = ""

var _hud_timer: float = 0.0
var _last_dock_sig: String = ""
var _last_peer_sig: String = ""
var _cached_station_stats: Dictionary = {}
var _room_grid_rel_pts: PackedVector2Array = PackedVector2Array()
var _deferred_labels: Array[Dictionary] = []
var _emote_idx: int = 0
var _toast_text: String = ""
var _toast_timer: float = 0.0
var _anim_t: float = 0.0
var fx_bursts: Array[Dictionary] = []
var floating_emotes: Array[Dictionary] = []
var peer_visuals: Dictionary = {} # player_id -> { pos, facing }

@onready var camera: Camera2D = $Camera2D
@onready var top_left_panel: PanelContainer = $HUD/TopLeftPanel
@onready var title_label: Label = $HUD/TopLeftPanel/Margin/VBox/TitleLabel
@onready var stats_label: Label = $HUD/TopLeftPanel/Margin/VBox/StatsLabel
@onready var room_label: Label = $HUD/TopLeftPanel/Margin/VBox/RoomLabel
@onready var bottom_banner: PanelContainer = $HUD/BottomBanner
@onready var prompt_label: Label = $HUD/BottomBanner/Margin/PromptLabel
@onready var action_dock_panel: PanelContainer = $HUD/ActionDockPanel
@onready var btn_interact: Button = $HUD/ActionDockPanel/DockRow/BtnInteract
@onready var btn_research: Button = $HUD/ActionDockPanel/DockRow/BtnResearch
@onready var btn_wave: Button = $HUD/ActionDockPanel/DockRow/BtnWave
@onready var btn_board_ship: Button = $HUD/ActionDockPanel/DockRow/BtnBoardShip
@onready var modal_panel: PanelContainer = $HUD/ModalPanel
@onready var modal_title: Label = $HUD/ModalPanel/Margin/VBox/HeaderRow/ModalTitle
@onready var btn_close_modal: Button = $HUD/ModalPanel/Margin/VBox/HeaderRow/BtnCloseModal
@onready var modal_sub: Label = $HUD/ModalPanel/Margin/VBox/ModalSub
@onready var cards_list: VBoxContainer = $HUD/ModalPanel/Margin/VBox/Scroll/CardsList
@onready var minimap_ctrl: Control = $HUD/MiniMapControl


func sync_location_state_to_universe() -> void:
	UniverseState.saved_scene_mode = "station_interior"
	UniverseState.saved_station_id = station_id
	UniverseState.saved_station_module_id = entry_module_id


func _ready() -> void:
	var t_si0 := Time.get_ticks_msec()
	InputBindings.ensure_registered()
	room_size = float(GameCatalog.STATION_INTERIORS.get("room_size_px", 260.0))
	door_width = float(GameCatalog.STATION_INTERIORS.get("door_width_px", 76.0))
	wall_thick = float(GameCatalog.STATION_INTERIORS.get("wall_thickness_px", 18.0))
	# Pre-compute relative floor tile grid segments once so each visible room renders its grid in 1 draw_multiline() call!
	_room_grid_rel_pts.clear()
	var g_half := room_size * 0.5 - wall_thick
	var g_step := 36.0
	var gx_r := -g_half + g_step
	while gx_r < g_half - 4.0:
		_room_grid_rel_pts.append(Vector2(gx_r, -g_half))
		_room_grid_rel_pts.append(Vector2(gx_r, g_half))
		gx_r += g_step
	var gy_r := -g_half + g_step
	while gy_r < g_half - 4.0:
		_room_grid_rel_pts.append(Vector2(-g_half, gy_r))
		_room_grid_rel_pts.append(Vector2(g_half, gy_r))
		gy_r += g_step

	astronaut_tex = PixelSprites.make_astronaut_texture()
	docked_ship_tex = PixelSprites.make_ship_texture_for_class(UniverseState.active_ship_class)
	carrier_tex = PixelSprites.make_ship_texture_for_class("carrier")
	for cls_k in ["explorer", "miner", "hauler", "interceptor", "carrier", "capship"]:
		ship_textures_by_class[cls_k] = PixelSprites.make_ship_texture_for_class(cls_k)
	_init_backdrop_stars()

	TerminalUI.style_panel(top_left_panel, TerminalUI.BORDER_CYAN)
	TerminalUI.style_panel(bottom_banner, TerminalUI.ACCENT_AMBER, TerminalUI.BG_ELEVATED)
	TerminalUI.style_panel(action_dock_panel, TerminalUI.BORDER_CYAN)
	TerminalUI.style_panel(modal_panel, TerminalUI.ACCENT_CYAN, TerminalUI.BG_ELEVATED)
	TerminalUI.style_pill_button(btn_interact, TerminalUI.ACCENT_GREEN, true)
	TerminalUI.style_pill_button(btn_research, TerminalUI.ACCENT_CYAN)
	TerminalUI.style_pill_button(btn_wave, TerminalUI.ACCENT_VIOLET)
	TerminalUI.style_pill_button(btn_board_ship, TerminalUI.ACCENT_AMBER)
	TerminalUI.style_pill_button(btn_close_modal, TerminalUI.BORDER_MUTED)

	title_label.add_theme_font_size_override("font_size", 13)
	title_label.add_theme_color_override("font_color", TerminalUI.ACCENT_CYAN)
	stats_label.add_theme_font_size_override("font_size", 11)
	stats_label.add_theme_color_override("font_color", Color(0.84, 0.92, 1.0))
	room_label.add_theme_font_size_override("font_size", 11)
	room_label.add_theme_color_override("font_color", TerminalUI.ACCENT_AMBER)
	prompt_label.add_theme_font_size_override("font_size", 12)
	modal_title.add_theme_font_size_override("font_size", 14)
	modal_title.add_theme_color_override("font_color", TerminalUI.ACCENT_CYAN)
	modal_sub.add_theme_font_size_override("font_size", 11)
	modal_sub.add_theme_color_override("font_color", Color(0.76, 0.86, 0.96))

	btn_interact.pressed.connect(_on_interact_pressed)
	btn_research.pressed.connect(func() -> void: _open_research_modal())
	btn_wave.pressed.connect(_trigger_coop_wave)
	btn_board_ship.pressed.connect(_exit_to_ship)
	btn_close_modal.pressed.connect(_close_modal)
	minimap_ctrl.draw.connect(_draw_minimap)

	UniverseState.system_delta_updated.connect(_on_system_delta_updated)
	NetworkClient.room_event_received.connect(_on_room_event_received)
	NetworkClient.room_peers_changed.connect(_on_room_peers_changed)

	setup_interior(UniverseState.boarded_station_id, UniverseState.boarded_station_module_id)
	var si_ms := Time.get_ticks_msec() - t_si0
	if si_ms >= 35:
		print("[PERF] station_interior_ready=%dms" % si_ms)


func _exit_tree() -> void:
	if UniverseState.system_delta_updated.is_connected(_on_system_delta_updated):
		UniverseState.system_delta_updated.disconnect(_on_system_delta_updated)
	if NetworkClient.room_event_received.is_connected(_on_room_event_received):
		NetworkClient.room_event_received.disconnect(_on_room_event_received)
	if NetworkClient.room_peers_changed.is_connected(_on_room_peers_changed):
		NetworkClient.room_peers_changed.disconnect(_on_room_peers_changed)


func _on_room_peers_changed() -> void:
	if station_id == "" or flyout_active:
		return
	var sig_parts: PackedStringArray = PackedStringArray()
	for pid in NetworkClient.room_peers.keys():
		var p: Dictionary = NetworkClient.room_peers[pid]
		sig_parts.append("%s:%s" % [String(pid), String(p.get("ship_class", ""))])
	sig_parts.sort()
	var next_sig := "|".join(sig_parts)
	if next_sig == _last_peer_sig:
		return
	_last_peer_sig = next_sig
	_rebuild_layout(false)


func _init_backdrop_stars() -> void:
	backdrop_stars.clear()
	var rng := RandomNumberGenerator.new()
	rng.seed = 900165 + UniverseState.current_gx * 37 + UniverseState.current_gy * 91
	for _i in range(220):
		backdrop_stars.append({
			"pos": Vector2(rng.randf_range(-2400.0, 2400.0), rng.randf_range(-2400.0, 2400.0)),
			"r": rng.randf_range(0.9, 2.4),
			"a": rng.randf_range(0.18, 0.72),
			"phase": rng.randf_range(0.0, TAU),
		})


func setup_interior(p_station_id: String, p_entry_module_id: String = "") -> void:
	station_id = p_station_id
	entry_module_id = p_entry_module_id
	arrived_ship_class = UniverseState.active_ship_class
	staged_bay_id = ""
	staged_ship_class = ""
	elev_phase = ""
	elev_bay_id = ""
	elev_t = 1.0
	elev_old_ship_class = ""
	elev_queued_ship_class = ""
	elev_queued_bay_id = ""
	flyout_active = false
	flyout_t = 0.0
	guide_target_mod_id = ""
	guide_target_label = ""
	guide_path_cells.clear()
	_rebuild_layout(true)
	if station_id != "":
		NetworkClient.ws_join_station(UniverseState.current_gx, UniverseState.current_gy, station_id)
		NetworkClient.send_presence(UniverseState.current_gx, UniverseState.current_gy, "station")


func _on_system_delta_updated(gx: int, gy: int) -> void:
	if gx != UniverseState.current_gx or gy != UniverseState.current_gy:
		return
	_rebuild_layout(false)
	if modal_mode == "slot" and not modal_slot_info.is_empty():
		var m_mod_id := String(modal_slot_info.get("module_id", ""))
		var m_skey := String(modal_slot_info.get("slot_key", ""))
		var refreshed_slot: Dictionary = {}
		if rooms_by_mod_id.has(m_mod_id):
			for sl in interactive_slots:
				if String(sl.get("slot_key", "")) == m_skey:
					refreshed_slot = sl
					break
		if refreshed_slot.is_empty():
			_close_modal()
		else:
			_open_slot_modal(refreshed_slot)
	elif modal_mode == "research":
		_open_research_modal(modal_research_tracks, modal_research_title)
	elif modal_mode == "bay_dispatch" or modal_mode == "citadel_airlock":
		_close_modal()


func _on_room_event_received(event_type: String, data: Dictionary) -> void:
	if event_type == "station_emote":
		var pname := String(data.get("player_name", "Pilot"))
		var txt := String(data.get("text", "👋 HELLO!"))
		var pos := Vector2(float(data.get("x", 0.0)), float(data.get("y", 0.0)))
		floating_emotes.append({
			"pos": pos + Vector2(0.0, -28.0),
			"text": "%s: %s" % [pname.to_upper(), txt],
			"t": 0.0,
			"dur": 2.6,
			"color": Color(0.45, 0.95, 1.0),
		})
		SynthAudio.play("ui_click", -8.0, 1.25)


func _rebuild_layout(place_player_at_entry: bool) -> void:
	station_data = UniverseState.get_station_by_id(UniverseState.current_gx, UniverseState.current_gy, station_id)
	if station_data.is_empty():
		var stns := UniverseState.get_system_stations(UniverseState.current_gx, UniverseState.current_gy)
		if not stns.is_empty():
			station_data = stns[0]
			station_id = String(station_data.get("id", ""))
	rooms_by_cell.clear()
	rooms_by_mod_id.clear()
	interactive_slots.clear()
	interactive_terminals.clear()
	_cached_station_stats.clear()
	if station_data.is_empty():
		return
	_cached_station_stats = UniverseState.get_station_stats(station_data)

	var now_sec := UniverseState.get_universal_time()
	var comps: Dictionary = station_data.get("interior_components", {}) if station_data.get("interior_components", null) is Dictionary else {}
	var mods: Array = station_data.get("modules", [])

	for m in mods:
		var cx := int(m.get("cell_x", 0))
		var cy := int(m.get("cell_y", 0))
		var cell := Vector2i(cx, cy)
		var mtype := String(m.get("type", "corridor"))
		var mod_id := String(m.get("id", ""))
		var sp: Dictionary = GameCatalog.STATION_MODULES.get(mtype, {})
		var int_meta: Dictionary = sp.get("interior", {})
		var rtype := String(int_meta.get("room_type", "corridor_walkway"))
		var theme: Dictionary = GameCatalog.ROOM_THEMES.get(rtype, GameCatalog.ROOM_THEMES.get("corridor_walkway", {}))
		var prog := UniverseState.get_station_module_progress(m, now_sec)
		var built := prog >= 1.0
		var center := Vector2(float(cx) * room_size, float(cy) * room_size)
		var slot_count := int(int_meta.get("internal_slots", 0))
		var term_id := String(int_meta.get("terminal", ""))

		var room_info := {
			"cell": cell,
			"module": m,
			"module_id": mod_id,
			"module_type": mtype,
			"room_type": rtype,
			"theme": theme,
			"center": center,
			"built": built,
			"progress": prog,
			"doors": [false, false, false, false],
			"slot_count": slot_count,
			"terminal": term_id,
			"solar_inverter_count": 0,
			"has_shield_emitter": false,
		}
		rooms_by_cell[cell] = room_info
		rooms_by_mod_id[mod_id] = room_info

	# Precompute per-room installed component counts so _draw_room() does ZERO string splits per frame!
	for ck in comps.keys():
		var ce = comps[ck]
		if not (ce is Dictionary):
			continue
		var c_mid := String(ce.get("module_id", String(ck).split(":")[0]))
		if not rooms_by_mod_id.has(c_mid):
			continue
		var c_type := String(ce.get("type", ""))
		var rm: Dictionary = rooms_by_mod_id[c_mid]
		if c_type == "solar_inverter":
			rm["solar_inverter_count"] = int(rm.get("solar_inverter_count", 0)) + 1
		elif c_type == "shield_emitter":
			rm["has_shield_emitter"] = true

	# Build deterministic numbered Bay (BAY 01..NN) & Citadel Berth (BERTH 01..NN) registries!
	active_shuttle_bay_id = ""
	moored_citadel_berths.clear()
	bay_order.clear()
	berth_order.clear()
	bay_occupancy.clear()
	berth_occupancy.clear()
	local_citadel_berth_id = ""
	arrived_bay_id = ""
	var is_cap_int := bool(station_data.get("is_capship", false))

	if not is_cap_int:
		var bay_rooms: Array[Dictionary] = []
		var berth_rooms: Array[Dictionary] = []
		for rm_val in rooms_by_mod_id.values():
			if not bool(rm_val["built"]):
				continue
			var mtype_s := String(rm_val["module_type"])
			if String(rm_val["room_type"]) == "docking_bay":
				bay_rooms.append(rm_val)
			elif mtype_s == "citadel_berth":
				berth_rooms.append(rm_val)
		var cell_sorter := func(a: Dictionary, b: Dictionary) -> bool:
			var ca: Vector2i = a["cell"]
			var cb: Vector2i = b["cell"]
			return ca.x < cb.x if ca.x != cb.x else ca.y < cb.y
		bay_rooms.sort_custom(cell_sorter)
		berth_rooms.sort_custom(cell_sorter)

		for bi_i in range(bay_rooms.size()):
			var bmid := String(bay_rooms[bi_i]["module_id"])
			bay_order.append(bmid)
			bay_occupancy[bmid] = {
				"bay_label": "BAY %02d" % (bi_i + 1),
				"kind": "vacant",
				"ship_class": "",
				"owner": "",
				"is_active": false,
			}
		for cbi_i in range(berth_rooms.size()):
			var cbmid := String(berth_rooms[cbi_i]["module_id"])
			berth_order.append(cbmid)
			berth_occupancy[cbmid] = {
				"berth_label": "BERTH %02d" % (cbi_i + 1),
				"occupied": false,
				"is_local": false,
				"owner": "",
			}
		has_any_built_bays = (not bay_order.is_empty()) or (not berth_order.is_empty())

		# 1. Alliance-Scalable Sub-Deck Hangar Storage + 1 Active Launch Bay per Live Pilot!
		# All station-parked ships live cleanly below deck; ONLY the pilot's 1 active/summoned ship occupies an exterior pad!
		subdeck_ships = UniverseState.get_station_parked_ships(station_id)
		subdeck_capacity = UniverseState.get_station_subdeck_capacity(station_data)
		var arr_cls := arrived_ship_class if arrived_ship_class != "" else UniverseState.active_ship_class
		var arrived_is_shuttle := arr_cls != "carrier" and arr_cls != "capship" and arr_cls != ""

		# If pilot hasn't explicitly staged a ship yet, stage their arrived small ship on entry_module_id (or first bay)!
		if staged_ship_class == "" and arrived_is_shuttle:
			staged_ship_class = arr_cls
			if entry_module_id != "" and bay_occupancy.has(entry_module_id):
				staged_bay_id = entry_module_id
			elif not bay_order.is_empty():
				staged_bay_id = bay_order[0]
		# Keep staged_ship_class valid if it was transferred off-station (e.g. loaded onto Citadel!)
		if staged_ship_class != "":
			var still_here := (staged_ship_class == arr_cls or subdeck_ships.has(staged_ship_class))
			if not still_here:
				staged_ship_class = ""
				staged_bay_id = ""
		if elev_phase != "" and (elev_bay_id == "" or not bay_occupancy.has(elev_bay_id)):
			elev_phase = ""
			elev_bay_id = ""
			elev_queued_bay_id = ""
			elev_queued_ship_class = ""
			elev_old_ship_class = ""
			elev_t = 1.0
		if staged_ship_class != "" and (staged_bay_id == "" or not bay_occupancy.has(staged_bay_id)):
			staged_bay_id = bay_order[0] if not bay_order.is_empty() else ""

		if staged_ship_class != "" and staged_bay_id != "" and bay_occupancy.has(staged_bay_id):
			bay_occupancy[staged_bay_id]["kind"] = "player_ship"
			bay_occupancy[staged_bay_id]["ship_class"] = staged_ship_class
			bay_occupancy[staged_bay_id]["owner"] = UniverseState.player_name
			bay_occupancy[staged_bay_id]["is_active"] = true
			active_shuttle_bay_id = staged_bay_id
			arrived_bay_id = staged_bay_id

		# 2. Assign live co-op pilots currently aboard this station into remaining open Shuttle Bays (1 bay per live pilot)!
		for pid in NetworkClient.room_peers.keys():
			var pinfo: Dictionary = NetworkClient.room_peers[pid]
			var pname := String(pinfo.get("player_name", "Pilot"))
			if pname.to_lower() == UniverseState.player_name.to_lower():
				continue
			var pcls := String(pinfo.get("ship_class", "explorer"))
			if pcls == "astronaut" or not ship_textures_by_class.has(pcls) or pcls == "carrier" or pcls == "capship":
				pcls = "explorer"
			for bmid in bay_order:
				if String(bay_occupancy[bmid]["kind"]) == "vacant":
					bay_occupancy[bmid]["kind"] = "coop_ship"
					bay_occupancy[bmid]["ship_class"] = pcls
					bay_occupancy[bmid]["owner"] = pname
					bay_occupancy[bmid]["is_active"] = false
					break

		# 4. Populate Citadel Capital Berths (local arrived Citadel, deployed local Citadel, and co-op Citadels)!
		if arr_cls == "carrier":
			var c_mid := ""
			if entry_module_id != "" and berth_occupancy.has(entry_module_id):
				c_mid = entry_module_id
			elif not berth_order.is_empty():
				c_mid = berth_order[0]
			if c_mid != "":
				moored_citadel_berths[c_mid] = true
				local_citadel_berth_id = c_mid
				arrived_bay_id = c_mid
				berth_occupancy[c_mid]["occupied"] = true
				berth_occupancy[c_mid]["is_local"] = true
				berth_occupancy[c_mid]["owner"] = UniverseState.player_name
		if local_citadel_berth_id == "" and UniverseState.carrier_deployed and UniverseState.carrier_gx == UniverseState.current_gx and UniverseState.carrier_gy == UniverseState.current_gy and UniverseState.carrier_berthed_station_id == station_id and UniverseState.carrier_berthed_module_id != "":
			var cm := UniverseState.carrier_berthed_module_id
			moored_citadel_berths[cm] = true
			if berth_occupancy.has(cm):
				local_citadel_berth_id = cm
				berth_occupancy[cm]["occupied"] = true
				berth_occupancy[cm]["is_local"] = true
				berth_occupancy[cm]["owner"] = UniverseState.player_name
		var sys_delta: Dictionary = UniverseState.get_system_delta(UniverseState.current_gx, UniverseState.current_gy)
		for c_entry in sys_delta.get("carriers", []):
			if c_entry is Dictionary and String(c_entry.get("berthed_station_id", "")) == station_id:
				var bm := String(c_entry.get("berthed_module_id", ""))
				var c_own := String(c_entry.get("owner", "Pilot"))
				if bm != "":
					moored_citadel_berths[bm] = true
					if berth_occupancy.has(bm) and not bool(berth_occupancy[bm]["occupied"]):
						berth_occupancy[bm]["occupied"] = true
						berth_occupancy[bm]["is_local"] = (c_own.to_lower() == UniverseState.player_name.to_lower())
						berth_occupancy[bm]["owner"] = c_own
						if bool(berth_occupancy[bm]["is_local"]) and local_citadel_berth_id == "":
							local_citadel_berth_id = bm
	else:
		has_any_built_bays = false

	# Compute open pressurized doors between adjacent BUILT rooms!
	for cell in rooms_by_cell.keys():
		var r: Dictionary = rooms_by_cell[cell]
		if not bool(r["built"]):
			continue
		var doors: Array = r["doors"]
		for d in range(4):
			var ncell: Vector2i = cell + DIR_VECS[d]
			if rooms_by_cell.has(ncell) and bool(rooms_by_cell[ncell]["built"]):
				doors[d] = true
		r["doors"] = doors

		# Place room upgrade slots neatly clear of the central doorway axes!
		var center: Vector2 = r["center"]
		var scount := int(r["slot_count"])
		var offsets: Array[Vector2] = _slot_offsets_for_count(scount, String(r["room_type"]))
		var mod_id := String(r["module_id"])
		for si in range(mini(scount, offsets.size())):
			var skey := "%s:%d" % [mod_id, si]
			var inst = comps.get(skey, null)
			interactive_slots.append({
				"slot_key": skey,
				"module_id": mod_id,
				"module_type": String(r["module_type"]),
				"room_type": String(r["room_type"]),
				"room_title": String(r["theme"].get("title", "DECK ROOM")),
				"slot_index": si,
				"pos": center + offsets[si],
				"installed": inst if (inst is Dictionary) else {},
				"allowed_categories": r["theme"].get("allowed_categories", ["comfort", "utility"]),
			})

		# Place room terminal (Room-Scoped Research Lab, Airlock Board Ship, or Command Overview)
		var term_id := String(r["terminal"])
		var r_tracks_raw: Array = r["theme"].get("research_tracks", [])
		var r_tracks: Array[String] = []
		for rt_item in r_tracks_raw:
			r_tracks.append(String(rt_item))
		var t_title := String(r["theme"].get("terminal_title", ""))
		if term_id != "" and (term_id == "airlock_dispatch" or term_id == "citadel_umbilical" or term_id == "airlock" or term_id == "station_command" or not r_tracks.is_empty()):
			var t_kind := "research"
			var t_label := t_title if t_title != "" else "RESEARCH LAB"
			if term_id == "airlock_dispatch" or term_id == "citadel_umbilical" or term_id == "airlock":
				t_kind = "airlock"
				if String(r["room_type"]) == "capital_airlock":
					t_label = "CAPITAL DRYDOCK AIRLOCK"
				else:
					t_label = "BOARD SHIP AIRLOCK" if term_id == "airlock_dispatch" else "CITADEL AIRLOCK"
			elif term_id == "station_command":
				t_kind = "overview"
				t_label = "STATION COMMAND OVERVIEW"
			var t_offset := Vector2(0.0, -room_size * 0.27) if t_kind != "airlock" else Vector2(0.0, room_size * 0.24)
			interactive_terminals.append({
				"module_id": mod_id,
				"room_type": String(r["room_type"]),
				"terminal_id": term_id,
				"kind": t_kind,
				"label": t_label,
				"research_tracks": r_tracks,
				"pos": center + t_offset,
			})

	if place_player_at_entry or not _is_point_walkable(astronaut_pos):
		var was_evac := (not place_player_at_entry) and (not _is_point_walkable(astronaut_pos))
		var spawn_room: Dictionary = {}
		if place_player_at_entry and entry_module_id != "" and rooms_by_mod_id.has(entry_module_id) and bool(rooms_by_mod_id[entry_module_id]["built"]):
			spawn_room = rooms_by_mod_id[entry_module_id]
		elif rooms_by_cell.has(Vector2i.ZERO):
			spawn_room = rooms_by_cell[Vector2i.ZERO]
		elif not rooms_by_cell.is_empty():
			spawn_room = rooms_by_cell.values()[0]
		if not spawn_room.is_empty():
			astronaut_pos = Vector2(spawn_room["center"]) + Vector2(0.0, 14.0)
			current_room_cell = spawn_room["cell"]
			camera.position = astronaut_pos
			camera.reset_smoothing()
			if was_evac:
				_show_toast("⚠ DECK MODULE DEPRESSURIZED — EMERGENCY BULKHEAD RECALL TO CORE HUB!")

	_update_hud_labels()
	minimap_ctrl.queue_redraw()
	queue_redraw()


func _slot_offsets_for_count(count: int, room_type: String) -> Array[Vector2]:
	var q := room_size * 0.28
	if count <= 0:
		return []
	if count == 1:
		return [Vector2(q, -q)]
	if count == 2:
		if room_type == "solar_walkway":
			return [Vector2(-q, -q), Vector2(q, q)]
		return [Vector2(-q, -q), Vector2(q, -q)]
	return [Vector2(-q, -q), Vector2(q, -q), Vector2(-q, q)]


func _unhandled_input(event: InputEvent) -> void:
	InputBindings.track_input_device(event)
	if InputBindings.global_modal_open or flyout_active:
		return
	if event.is_action_pressed("ui_back"):
		if modal_mode != "":
			_close_modal()
		else:
			_exit_to_ship()
		get_viewport().set_input_as_handled()
		return
	if modal_mode != "":
		return
	if event.is_action_pressed("interact"):
		_on_interact_pressed()
		get_viewport().set_input_as_handled()
	elif InputBindings.using_gamepad and event.is_action_pressed("hangar"):
		_trigger_coop_wave()
		get_viewport().set_input_as_handled()
	elif InputBindings.using_gamepad and event.is_action_pressed("toggle_supercruise"):
		_open_research_modal([], "STATION COMMAND OVERVIEW")
		get_viewport().set_input_as_handled()
	elif event is InputEventKey and event.pressed and not event.echo:
		var ke := event as InputEventKey
		if ke.keycode == KEY_R:
			_open_research_modal([], "STATION COMMAND OVERVIEW")
			get_viewport().set_input_as_handled()
		elif ke.keycode == KEY_H:
			_trigger_coop_wave()
			get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		var wpos := get_global_mouse_position()
		for sl in interactive_slots:
			if wpos.distance_to(Vector2(sl["pos"])) <= 30.0 and astronaut_pos.distance_to(Vector2(sl["pos"])) <= 185.0:
				_open_slot_modal(sl)
				get_viewport().set_input_as_handled()
				return
		for tm in interactive_terminals:
			if wpos.distance_to(Vector2(tm["pos"])) <= 30.0 and astronaut_pos.distance_to(Vector2(tm["pos"])) <= 195.0:
				if String(tm["kind"]) == "airlock":
					_handle_airlock_interact(tm)
				else:
					var r_tr: Array[String] = []
					for rt in tm.get("research_tracks", []):
						r_tr.append(String(rt))
					_open_research_modal(r_tr, String(tm.get("label", "STATION RESEARCH")))
				get_viewport().set_input_as_handled()
				return


func _physics_process(delta: float) -> void:
	_anim_t += delta
	if _toast_timer > 0.0:
		_toast_timer = maxf(0.0, _toast_timer - delta)
	if elev_phase == "lowering":
		elev_t = minf(1.0, elev_t + delta / 0.85)
		if elev_t >= 1.0:
			# Old ship cleared below deck -> swap cleanly and raise the newly called ship!
			staged_ship_class = elev_queued_ship_class
			staged_bay_id = elev_queued_bay_id
			elev_old_ship_class = ""
			elev_queued_ship_class = ""
			elev_queued_bay_id = ""
			elev_bay_id = staged_bay_id
			elev_phase = "raising"
			elev_t = 0.0
			_rebuild_layout(false)
			SynthAudio.play("dock_lock", -6.0, 1.02)
			var up_name := String(GameCatalog.SHIPS.get(staged_ship_class, {}).get("name", staged_ship_class)).to_upper()
			var up_lbl := String(bay_occupancy.get(staged_bay_id, {}).get("bay_label", "BAY"))
			_show_toast("⬆ ELEVATING %s ONTO %s!" % [up_name, up_lbl])
	elif elev_phase == "raising":
		elev_t = minf(1.0, elev_t + delta / 0.95)
		if elev_t >= 1.0:
			elev_phase = ""
			var rdy_name := String(GameCatalog.SHIPS.get(staged_ship_class, {}).get("name", staged_ship_class)).to_upper()
			var rdy_lbl := String(bay_occupancy.get(staged_bay_id, {}).get("bay_label", "BAY"))
			SynthAudio.play("ui_confirm", -7.0, 1.12)
			_show_toast("✓ %s READY ON %s — PRESS [E] AT AIRLOCK TO LAUNCH!" % [rdy_name, rdy_lbl])

	# Physicalized Hangar Blast-Door Fly-Out Launch Sequence!
	if flyout_active:
		flyout_t += delta
		var p := clampf(flyout_t / FLYOUT_DURATION, 0.0, 1.0)
		var launch_p := clampf((p - 0.34) / 0.66, 0.0, 1.0)
		var move_y := (-220.0 if flyout_is_citadel else 320.0) * launch_p * launch_p
		camera.position = flyout_bay_center + Vector2(0.0, move_y * 0.55)
		queue_redraw()
		if flyout_t >= FLYOUT_DURATION:
			flyout_active = false
			return_to_ship.emit(station_id, flyout_bay_id, flyout_ship_class, true)
		return

	# Step on-foot movement with clean room-and-doorway collision
	var move_vec := Vector2.ZERO
	if modal_mode == "" and not InputBindings.global_modal_open and not (get_viewport().gui_get_focus_owner() is LineEdit):
		move_vec = Vector2(
			Input.get_axis("move_left", "move_right"),
			Input.get_axis("move_up", "move_down")
		)
	if move_vec.length_squared() > 0.01:
		move_vec = move_vec.normalized()
		astronaut_facing = move_vec.angle()
		var next_pos := astronaut_pos + move_vec * WALK_SPEED * delta
		astronaut_pos = _resolve_walk_collision(astronaut_pos, next_pos)

	current_room_cell = _pos_to_cell(astronaut_pos)
	if guide_target_mod_id != "" and current_room_cell != _last_guide_room_cell:
		_last_guide_room_cell = current_room_cell
		_recompute_guide_path()
	camera.position = astronaut_pos

	# Find nearest interactive upgrade slot and terminal
	nearest_slot = {}
	var best_sd := 64.0
	for sl in interactive_slots:
		var d := astronaut_pos.distance_to(Vector2(sl["pos"]))
		if d < best_sd:
			best_sd = d
			nearest_slot = sl

	nearest_terminal = {}
	var best_td := 66.0
	for tm in interactive_terminals:
		var d := astronaut_pos.distance_to(Vector2(tm["pos"]))
		if d < best_td:
			best_td = d
			nearest_terminal = tm

	# Broadcast live astronaut position to co-op pilots in the same station interior!
	var vel := move_vec * WALK_SPEED
	NetworkClient.send_realtime_state({
		"x": astronaut_pos.x,
		"y": astronaut_pos.y,
		"vx": vel.x,
		"vy": vel.y,
		"angle": astronaut_facing,
		"ship_class": "astronaut",
		"thrusting": move_vec.length_squared() > 0.01,
	})

	# Smoothly interpolate remote co-op astronauts
	var active_pids: Dictionary = {}
	for pid in NetworkClient.room_peers.keys():
		active_pids[pid] = true
		var p: Dictionary = NetworkClient.room_peers[pid]
		var tgt: Vector2 = p.get("render_pos", Vector2(float(p.get("x", 0.0)), float(p.get("y", 0.0))))
		var ang := float(p.get("render_angle", float(p.get("angle", 0.0))))
		if not peer_visuals.has(pid):
			peer_visuals[pid] = {"pos": tgt, "facing": ang}
		else:
			var pv: Dictionary = peer_visuals[pid]
			pv["pos"] = Vector2(pv["pos"]).lerp(tgt, clampf(delta * 12.0, 0.0, 1.0))
			pv["facing"] = lerp_angle(float(pv["facing"]), ang, clampf(delta * 12.0, 0.0, 1.0))
	for pid in peer_visuals.keys():
		if not active_pids.has(pid):
			peer_visuals.erase(pid)

	# Step FX bursts & floating co-op emotes
	WorldFxHelper.step_bursts(fx_bursts, delta)
	var j := floating_emotes.size() - 1
	while j >= 0:
		var e: Dictionary = floating_emotes[j]
		e["t"] = float(e["t"]) + delta
		if float(e["t"]) >= float(e["dur"]):
			floating_emotes.remove_at(j)
		j -= 1

	# Throttled HUD refresh (10 Hz — zero 60fps GUI thrashing!)
	_hud_timer += delta
	if _hud_timer >= 0.10:
		_hud_timer = 0.0
		_update_hud_labels()
		minimap_ctrl.queue_redraw()

	queue_redraw()


func _pos_to_cell(pos: Vector2) -> Vector2i:
	return Vector2i(int(roundf(pos.x / room_size)), int(roundf(pos.y / room_size)))


func _is_point_walkable(pt: Vector2) -> bool:
	var cell := _pos_to_cell(pt)
	if not rooms_by_cell.has(cell):
		return false
	var r: Dictionary = rooms_by_cell[cell]
	if not bool(r["built"]):
		return false
	var local := pt - Vector2(r["center"])
	var half_inner := room_size * 0.5 - wall_thick - PLAYER_RADIUS
	var half_door := maxf(8.0, door_width * 0.5 - PLAYER_RADIUS * 0.65)
	var doors: Array = r["doors"]

	if absf(local.x) <= half_inner and absf(local.y) <= half_inner:
		return true
	# Doorway corridors: East(0), South(1), West(2), North(3)
	if local.x > half_inner and bool(doors[0]) and absf(local.y) <= half_door:
		return true
	if local.x < -half_inner and bool(doors[2]) and absf(local.y) <= half_door:
		return true
	if local.y > half_inner and bool(doors[1]) and absf(local.x) <= half_door:
		return true
	if local.y < -half_inner and bool(doors[3]) and absf(local.x) <= half_door:
		return true
	return false


func _resolve_walk_collision(old_pos: Vector2, target_pos: Vector2) -> Vector2:
	if _is_point_walkable(target_pos):
		return target_pos
	# Axis-separated sliding so walls & doorways glide like butter!
	var try_x := Vector2(target_pos.x, old_pos.y)
	if _is_point_walkable(try_x):
		return try_x
	var try_y := Vector2(old_pos.x, target_pos.y)
	if _is_point_walkable(try_y):
		return try_y
	return old_pos


func _set_bay_guide(target_mod_id: String, label: String) -> void:
	guide_target_mod_id = target_mod_id
	guide_target_label = label
	_last_guide_room_cell = Vector2i(9999, 9999)
	_recompute_guide_path()
	SynthAudio.play("ui_click", -7.0, 1.18)
	_show_toast("◎ FLOOR GUIDE ACTIVE → FOLLOW CHEVRONS TO %s" % label.to_upper())
	queue_redraw()
	minimap_ctrl.queue_redraw()


func _recompute_guide_path() -> void:
	guide_path_cells.clear()
	if guide_target_mod_id == "" or not rooms_by_mod_id.has(guide_target_mod_id):
		guide_target_mod_id = ""
		return
	var target_cell: Vector2i = rooms_by_mod_id[guide_target_mod_id]["cell"]
	if current_room_cell == target_cell:
		var lbl := guide_target_label
		guide_target_mod_id = ""
		guide_target_label = ""
		SynthAudio.play("ui_confirm", -7.0, 1.15)
		_show_toast("✓ ARRIVED AT %s — WALK TO AIRLOCK TO BOARD!" % lbl.to_upper())
		return
	# Shortest path BFS through built open station doors
	var visited: Dictionary = {current_room_cell: true}
	var parent_of: Dictionary = {}
	var queue: Array[Vector2i] = [current_room_cell]
	var found := false
	while not queue.is_empty():
		var cur: Vector2i = queue.pop_front()
		if cur == target_cell:
			found = true
			break
		if not rooms_by_cell.has(cur):
			continue
		var doors: Array = rooms_by_cell[cur]["doors"]
		for d in range(4):
			if not bool(doors[d]):
				continue
			var nxt: Vector2i = cur + DIR_VECS[d]
			if not visited.has(nxt) and rooms_by_cell.has(nxt) and bool(rooms_by_cell[nxt]["built"]):
				visited[nxt] = true
				parent_of[nxt] = cur
				queue.append(nxt)
	if not found:
		return
	var rev: Array[Vector2i] = []
	var step_c: Vector2i = target_cell
	while step_c != current_room_cell:
		rev.append(step_c)
		step_c = parent_of[step_c]
	rev.append(current_room_cell)
	rev.reverse()
	guide_path_cells = rev


func _launch_from_bay(mod_id: String, ship_cls: String, animate_flyout: bool = true) -> void:
	if flyout_active:
		return
	if elev_phase != "" and mod_id == elev_bay_id:
		SynthAudio.play("ui_error", -7.0)
		_show_toast("⏳ HYDRAULIC PAD ELEVATOR IN MOTION — STANDBY!")
		return
	var is_real_bay := rooms_by_mod_id.has(mod_id) and (bay_occupancy.has(mod_id) or berth_occupancy.has(mod_id))
	if animate_flyout and is_real_bay and DisplayServer.get_name() != "headless":
		_close_modal()
		flyout_active = true
		flyout_t = 0.0
		flyout_bay_id = mod_id
		flyout_ship_class = ship_cls
		flyout_bay_center = Vector2(rooms_by_mod_id[mod_id]["center"])
		flyout_is_citadel = (ship_cls == "carrier")
		guide_target_mod_id = ""
		guide_path_cells.clear()
		SynthAudio.play("dock_lock", -4.0, 1.12)
		var sname := String(GameCatalog.SHIPS.get(ship_cls, {}).get("name", ship_cls)).to_upper()
		_show_toast("▲ BLAST DOORS OPENING — LAUNCHING %s FROM BAY!" % sname)
		_spawn_fx(flyout_bay_center, TerminalUI.ACCENT_CYAN, 18)
		return
	SynthAudio.play("ui_confirm", -5.0)
	return_to_ship.emit(station_id, mod_id, ship_cls, is_real_bay and animate_flyout)


func _summon_subdeck_ship_to_bay(ship_key: String, preferred_bay_id: String = "") -> void:
	if elev_phase != "":
		SynthAudio.play("ui_error", -6.0)
		_show_toast("⏳ HYDRAULIC ELEVATOR CURRENTLY CYCLING — WAIT A MOMENT!")
		return
	var target_bay := preferred_bay_id
	# Keep the pilot's EXISTING assigned pad when calling another ship (no jumping pad-to-pad!)
	# Only pick a fresh open pad if the pilot doesn't already have an assigned pad (or explicitly clicked DELIVER HERE inside another vacant bay!)
	if target_bay == "" or not bay_occupancy.has(target_bay) or String(bay_occupancy[target_bay].get("kind", "")) == "coop_ship":
		if staged_bay_id != "" and bay_occupancy.has(staged_bay_id) and String(bay_occupancy[staged_bay_id].get("kind", "")) != "coop_ship":
			target_bay = staged_bay_id
		else:
			target_bay = _find_first_vacant_bay()
		if target_bay == "" and not bay_order.is_empty():
			target_bay = bay_order[0]
	if target_bay == "":
		SynthAudio.play("ui_error", -6.0)
		_show_toast("NO SHUTTLE DOCKING BAYS AVAILABLE — BUILD A SHUTTLE PIER!")
		return

	var prev_ship := staged_ship_class
	var prev_bay := staged_bay_id
	if prev_ship == ship_key and prev_bay == target_bay:
		_close_modal()
		return

	# Ensure previously staged ship is recorded in Station Sub-Deck Storage before lowering it below deck!
	if prev_ship != "" and prev_ship != ship_key:
		var prev_asgn := UniverseState.get_ship_assignment(prev_ship)
		if prev_asgn != "station:" + station_id:
			var st_name := String(station_data.get("name", "Space Station"))
			UniverseState.park_ship_at_station(prev_ship, station_id, st_name, UniverseState.current_gx, UniverseState.current_gy, prev_bay)
	UniverseState.save_profile(true)
	_close_modal()

	var sname := String(GameCatalog.SHIPS.get(ship_key, {}).get("name", ship_key)).to_upper()
	var blbl := String(bay_occupancy[target_bay]["bay_label"])

	# Clear stale corridor guide lights if the target bay is the room we are ALREADY standing in!
	if rooms_by_mod_id.has(target_bay) and rooms_by_mod_id[target_bay]["cell"] == current_room_cell:
		guide_target_mod_id = ""
		guide_target_label = ""
		guide_path_cells.clear()
	else:
		_set_bay_guide(target_bay, "%s (%s)" % [blbl, sname])

	if prev_ship != "" and prev_bay != "" and bay_occupancy.has(prev_bay):
		# Stage 1: Physically LOWER the current ship into the Sub-Deck elevator shaft FIRST, then raise the called ship!
		elev_phase = "lowering"
		elev_bay_id = prev_bay
		elev_t = 0.0
		elev_old_ship_class = prev_ship
		elev_queued_ship_class = ship_key
		elev_queued_bay_id = target_bay
		var old_name := String(GameCatalog.SHIPS.get(prev_ship, {}).get("name", prev_ship)).to_upper()
		var old_lbl := String(bay_occupancy[prev_bay]["bay_label"])
		SynthAudio.play("dock_lock", -6.0, 0.78)
		_show_toast("⬇ LOWERING %s INTO SUB-DECK (%s) → QUEUED %s!" % [old_name, old_lbl, sname])
	else:
		# No ship currently on pad -> raise directly onto target_bay!
		staged_ship_class = ship_key
		staged_bay_id = target_bay
		elev_phase = "raising"
		elev_bay_id = target_bay
		elev_t = 0.0
		elev_old_ship_class = ""
		elev_queued_ship_class = ""
		elev_queued_bay_id = ""
		_rebuild_layout(false)
		SynthAudio.play("dock_lock", -6.0, 0.96)
		_show_toast("⬆ ELEVATING %s ONTO %s!" % [sname, blbl])


func _on_interact_pressed() -> void:
	if not nearest_slot.is_empty():
		_open_slot_modal(nearest_slot)
	elif not nearest_terminal.is_empty():
		if String(nearest_terminal["kind"]) == "airlock":
			_handle_airlock_interact(nearest_terminal)
		else:
			var r_tr: Array[String] = []
			for rt in nearest_terminal.get("research_tracks", []):
				r_tr.append(String(rt))
			_open_research_modal(r_tr, String(nearest_terminal.get("label", "STATION RESEARCH")))
	else:
		_open_research_modal([], "STATION COMMAND & FLEET DISPATCH")


func _handle_airlock_interact(tm: Dictionary) -> void:
	if bool(station_data.get("is_capship", false)) or not has_any_built_bays:
		_launch_from_bay(String(tm.get("module_id", entry_module_id)), UniverseState.active_ship_class)
		return
	var mod_id := String(tm.get("module_id", ""))
	var rtype := String(tm.get("room_type", ""))
	if rtype == "docking_bay" and bay_occupancy.has(mod_id):
		var occ: Dictionary = bay_occupancy[mod_id]
		var kind := String(occ.get("kind", "vacant"))
		if kind == "player_ship":
			_launch_from_bay(mod_id, String(occ["ship_class"]))
		elif kind == "coop_ship":
			SynthAudio.play("ui_error", -6.0)
			_show_toast("%s OCCUPIED BY %s — WALK TO YOUR OWN SHIP'S BAY!" % [String(occ["bay_label"]), String(occ["owner"]).to_upper()])
		else:
			_open_vacant_bay_modal(mod_id, occ)
	elif berth_occupancy.has(mod_id):
		var bocc: Dictionary = berth_occupancy[mod_id]
		if bool(bocc.get("occupied", false)) and bool(bocc.get("is_local", false)):
			_open_citadel_airlock_modal(mod_id, bocc)
		elif bool(bocc.get("occupied", false)):
			SynthAudio.play("ui_error", -6.0)
			_show_toast("%s OCCUPIED BY %s'S CITADEL!" % [String(bocc["berth_label"]), String(bocc["owner"]).to_upper()])
		else:
			SynthAudio.play("ui_click", -7.0)
			_show_toast("%s OPEN — MOOR YOUR CITADEL CARRIER HERE FROM SPACE!" % String(bocc["berth_label"]))
	else:
		_launch_from_bay(mod_id, UniverseState.active_ship_class)


func _trigger_coop_wave() -> void:
	var txt := EMOTE_CYCLE[_emote_idx % EMOTE_CYCLE.size()]
	_emote_idx += 1
	floating_emotes.append({
		"pos": astronaut_pos + Vector2(0.0, -28.0),
		"text": "%s: %s" % [UniverseState.player_name.to_upper(), txt],
		"t": 0.0,
		"dur": 2.4,
		"color": TerminalUI.ACCENT_GREEN,
	})
	_spawn_fx(astronaut_pos, TerminalUI.ACCENT_VIOLET, 10)
	SynthAudio.play("ui_confirm", -8.0, 1.15)
	NetworkClient.ws_send_station_emote(astronaut_pos, txt)


func _exit_to_ship() -> void:
	# Capships & 1-module Core-only stations launch immediately without a separate bay walk
	if bool(station_data.get("is_capship", false)) or not has_any_built_bays:
		_launch_from_bay(entry_module_id, UniverseState.active_ship_class)
		return
	# Strictly physical walk-in: if currently inside a bay holding YOUR ship (or moored Citadel), launch from THIS bay!
	var cur_r: Dictionary = rooms_by_cell.get(current_room_cell, {})
	if not cur_r.is_empty():
		var cur_mid := String(cur_r.get("module_id", ""))
		if bay_occupancy.has(cur_mid) and String(bay_occupancy[cur_mid].get("kind", "")) == "player_ship":
			_launch_from_bay(cur_mid, String(bay_occupancy[cur_mid]["ship_class"]))
			return
		if berth_occupancy.has(cur_mid) and bool(berth_occupancy[cur_mid].get("is_local", false)):
			_launch_from_bay(cur_mid, "carrier")
			return
		if String(cur_r.get("module_type", "")) == "capship_drydock":
			_launch_from_bay(cur_mid, UniverseState.active_ship_class)
			return
	# Otherwise guide the pilot straight to their arrived/occupied bay via animated BFS floor chevrons!
	var target_mid := arrived_bay_id
	var target_lbl := "YOUR DOCKED BAY"
	if target_mid != "" and bay_occupancy.has(target_mid):
		var occ: Dictionary = bay_occupancy[target_mid]
		var sname := String(GameCatalog.SHIPS.get(String(occ["ship_class"]), {}).get("name", "SHIP")).to_upper()
		target_lbl = "%s (%s)" % [String(occ["bay_label"]), sname]
	elif target_mid != "" and berth_occupancy.has(target_mid):
		target_lbl = "%s (CITADEL CARRIER)" % String(berth_occupancy[target_mid]["berth_label"])
	else:
		for bmid in bay_order:
			if String(bay_occupancy[bmid].get("kind", "")) == "player_ship":
				target_mid = bmid
				var sname2 := String(GameCatalog.SHIPS.get(String(bay_occupancy[bmid]["ship_class"]), {}).get("name", "SHIP")).to_upper()
				target_lbl = "%s (%s)" % [String(bay_occupancy[bmid]["bay_label"]), sname2]
				break
		if target_mid == "" and local_citadel_berth_id != "":
			target_mid = local_citadel_berth_id
			target_lbl = "%s (CITADEL CARRIER)" % String(berth_occupancy[local_citadel_berth_id]["berth_label"])
	if target_mid != "" and rooms_by_mod_id.has(target_mid):
		_set_bay_guide(target_mid, target_lbl)
		_show_toast("WALK TO %s TO BOARD — FOLLOW FLOOR GUIDE LIGHTS!" % target_lbl)
	else:
		# Zero-soft-lock emergency fallback if no bay holds a local ship
		_launch_from_bay(entry_module_id, UniverseState.active_ship_class)


func _show_toast(msg: String) -> void:
	_toast_text = msg
	_toast_timer = 3.2


func is_modal_open() -> bool:
	return room_modal_open or modal_mode != ""


func should_rstick_drive_mouse() -> bool:
	return is_modal_open()


func _spawn_fx(pos: Vector2, col: Color, count: int = 12) -> void:
	WorldFxHelper.spawn_burst(fx_bursts, pos, col, count, 85.0, "")


func _close_modal() -> void:
	modal_mode = ""
	room_modal_open = false
	modal_slot_info = {}
	modal_panel.visible = false
	SynthAudio.play("ui_click", -8.0)


func _clear_modal_cards() -> void:
	if modal_panel != null:
		TerminalUI.clamp_centered_modal(modal_panel, 760.0, 500.0, get_viewport_rect().size)
	for ch in cards_list.get_children():
		ch.queue_free()


func _open_slot_modal(slot_info: Dictionary) -> void:
	if bool(station_data.get("is_npc", false)):
		SynthAudio.play("ui_error", -6.0)
		_show_toast("⚑ NPC FACTION STATION — READ-ONLY DECKS (DOCK & TRADE AT THE CONCOURSE!)")
		return
	var st_owner := String(station_data.get("owner", "")).strip_edges()
	if not station_id.begins_with("capship_") and st_owner != "" and st_owner.to_lower() != UniverseState.player_name.strip_edges().to_lower():
		SynthAudio.play("ui_error", -6.0)
		_show_toast("ONLY STATION OWNER %s CAN MODIFY INTERIOR ROOM SLOTS!" % st_owner.to_upper())
		return
	modal_mode = "slot"
	room_modal_open = true
	modal_slot_info = slot_info.duplicate(true)
	modal_panel.visible = true
	_clear_modal_cards()

	var rtitle := String(slot_info.get("room_title", "DECK ROOM"))
	var sidx := int(slot_info.get("slot_index", 0)) + 1
	var allowed: Array = slot_info.get("allowed_categories", [])
	var inst: Dictionary = slot_info.get("installed", {})
	modal_title.text = "⚙ %s — INTERNAL SLOT #%d" % [rtitle, sidx]
	modal_sub.text = "COMPATIBLE CATEGORIES: %s  •  CREDITS: %d Cr  •  ORE DRAWS FROM HOLD + CITADEL + STATION VAULT" % [", ".join(allowed).to_upper(), UniverseState.credits]

	if not inst.is_empty():
		var ctype := String(inst.get("type", ""))
		var csp: Dictionary = GameCatalog.INTERIOR_COMPONENTS.get(ctype, {})
		var cur_card := PanelContainer.new()
		TerminalUI.style_panel(cur_card, csp.get("color", TerminalUI.ACCENT_GREEN), TerminalUI.BG_DARK)
		var cm := MarginContainer.new()
		cm.add_theme_constant_override("margin_left", 10)
		cm.add_theme_constant_override("margin_top", 8)
		cm.add_theme_constant_override("margin_right", 10)
		cm.add_theme_constant_override("margin_bottom", 8)
		cur_card.add_child(cm)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 12)
		cm.add_child(row)
		var lbl := Label.new()
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		lbl.text = "INSTALLED: %s %s — %s" % [String(csp.get("glyph", "⚙")), String(csp.get("name", ctype)).to_upper(), String(csp.get("desc", ""))]
		lbl.add_theme_font_size_override("font_size", 11)
		lbl.add_theme_color_override("font_color", TerminalUI.ACCENT_GREEN)
		row.add_child(lbl)
		var btn_rem := Button.new()
		btn_rem.text = "× SALVAGE (50%)"
		btn_rem.custom_minimum_size = Vector2(126.0, 34.0)
		btn_rem.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		TerminalUI.style_pill_button(btn_rem, TerminalUI.ACCENT_RED)
		var mid := String(slot_info["module_id"])
		var si := int(slot_info["slot_index"])
		btn_rem.pressed.connect(func() -> void: _salvage_slot_component(mid, si, ctype))
		row.add_child(btn_rem)
		cards_list.add_child(cur_card)

	for comp_key in GameCatalog.INTERIOR_COMPONENT_ORDER:
		var csp: Dictionary = GameCatalog.INTERIOR_COMPONENTS[comp_key]
		var cat := String(csp.get("category", "utility"))
		if not allowed.is_empty() and not allowed.has(cat):
			continue
		var can_aff := UniverseState.can_afford_interior_component(comp_key, station_id)
		var already_installed := (not inst.is_empty() and String(inst.get("type", "")) == comp_key)
		var col: Color = csp.get("color", TerminalUI.ACCENT_CYAN)

		var card := PanelContainer.new()
		TerminalUI.style_panel(card, col if can_aff else TerminalUI.BORDER_MUTED, TerminalUI.BG_DARK)
		var mg := MarginContainer.new()
		mg.add_theme_constant_override("margin_left", 10)
		mg.add_theme_constant_override("margin_top", 8)
		mg.add_theme_constant_override("margin_right", 10)
		mg.add_theme_constant_override("margin_bottom", 8)
		card.add_child(mg)
		var hbox := HBoxContainer.new()
		hbox.add_theme_constant_override("separation", 12)
		mg.add_child(hbox)

		var info_v := VBoxContainer.new()
		info_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		hbox.add_child(info_v)
		var name_l := Label.new()
		name_l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		name_l.text = "%s %s  [%s]" % [String(csp.get("glyph", "⚙")), String(csp.get("name", comp_key)).to_upper(), cat.to_upper()]
		name_l.add_theme_font_size_override("font_size", 12)
		name_l.add_theme_color_override("font_color", col)
		info_v.add_child(name_l)
		var desc_l := Label.new()
		desc_l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		desc_l.text = "%s\nCOST: %d Cr  •  Fe:%d  Ti:%d  Cry:%d" % [
			String(csp.get("desc", "")),
			int(csp.get("cost_credits", 0)),
			int(csp.get("cost_iron", 0)),
			int(csp.get("cost_titanium", 0)),
			int(csp.get("cost_crystal", 0)),
		]
		desc_l.add_theme_font_size_override("font_size", 11)
		desc_l.add_theme_color_override("font_color", Color(0.80, 0.88, 0.96))
		info_v.add_child(desc_l)

		var btn := Button.new()
		btn.text = "INSTALLED" if already_installed else ("INSTALL" if can_aff else "NEED RES")
		btn.disabled = already_installed or not can_aff
		btn.custom_minimum_size = Vector2(118.0, 34.0)
		btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		TerminalUI.style_pill_button(btn, col if (can_aff and not already_installed) else TerminalUI.BORDER_MUTED, can_aff and not already_installed)
		var mid := String(slot_info["module_id"])
		var si := int(slot_info["slot_index"])
		btn.pressed.connect(func() -> void: _install_slot_component(mid, si, comp_key))
		hbox.add_child(btn)
		cards_list.add_child(card)

	SynthAudio.play("ui_click", -6.0)


func _format_component_buff_callout(sp: Dictionary) -> String:
	var bits: Array[String] = []
	var pb := int(sp.get("power_bonus", 0))
	if pb > 0:
		bits.append("+%d PWR" % pb)
	var vb := int(sp.get("vault_bonus", 0))
	if vb > 0:
		bits.append("+%d VAULT" % vb)
	var sb := int(sp.get("security_bonus", 0))
	if sb > 0:
		bits.append("+%d SEC SHIELD" % sb)
	var fp := int(roundf(float(sp.get("fuel_synth_pct", 0.0)) * 100.0))
	if fp > 0:
		bits.append("+%d%% FUEL" % fp)
	var yp := int(roundf(float(sp.get("yield_pct", 0.0)) * 100.0))
	if yp > 0:
		bits.append("+%d%% YIELD" % yp)
	var pp := int(roundf(float(sp.get("production_pct", 0.0)) * 100.0))
	if pp > 0:
		bits.append("+%d%% PROD" % pp)
	var tp := int(roundf(float(sp.get("trade_pct", 0.0)) * 100.0))
	if tp > 0:
		bits.append("+%d%% TRADE" % tp)
	var cb := int(sp.get("comfort_bonus", 0))
	if cb > 0:
		bits.append("+%d COMFORT" % cb)
	return "  ".join(bits) if not bits.is_empty() else "INSTALLED!"


func _install_slot_component(module_id: String, slot_index: int, comp_key: String) -> void:
	var snap_cr := UniverseState.credits
	var snap_inv := UniverseState.inventory.duplicate(true)
	var snap_vault := UniverseState.carrier_vault.duplicate(true)
	if not UniverseState.spend_for_interior_component(comp_key, station_id):
		SynthAudio.play("ui_error", -6.0)
		_show_toast("INSUFFICIENT CREDITS OR ORE!")
		return
	var sp: Dictionary = GameCatalog.INTERIOR_COMPONENTS.get(comp_key, {})
	if station_id.begins_with("capship_"):
		UniverseState.install_capship_interior_component(module_id, slot_index, comp_key)
		UniverseState.save_profile(true)
		SynthAudio.play("build_place", -4.0)
		var col: Color = sp.get("color", TerminalUI.ACCENT_GREEN)
		var delta_txt := _format_component_buff_callout(sp)
		_spawn_fx(astronaut_pos, col, 18)
		floating_emotes.append({
			"pos": astronaut_pos + Vector2(0.0, -34.0),
			"text": "★ %s" % delta_txt,
			"t": 0.0,
			"dur": 2.6,
			"color": col,
		})
		_show_toast("CAPSHIP DECK ONLINE: %s (%s)" % [String(sp.get("name", comp_key)).to_upper(), delta_txt])
		_rebuild_layout(false)
		_close_modal()
		return
	var v_spend_ic := UniverseState.last_station_vault_spend.duplicate(true)
	NetworkClient.install_station_component(UniverseState.current_gx, UniverseState.current_gy, station_id, module_id, slot_index, comp_key, func(ok: bool, _comp: Dictionary, err: String) -> void:
		if not ok:
			UniverseState.credits = snap_cr
			UniverseState.inventory = snap_inv
			UniverseState.carrier_vault = snap_vault
		if not is_instance_valid(self):
			return
		if ok:
			SynthAudio.play("build_place", -4.0)
			var col: Color = sp.get("color", TerminalUI.ACCENT_GREEN)
			var delta_txt := _format_component_buff_callout(sp)
			_spawn_fx(astronaut_pos, col, 18)
			floating_emotes.append({
				"pos": astronaut_pos + Vector2(0.0, -34.0),
				"text": "★ %s" % delta_txt,
				"t": 0.0,
				"dur": 2.6,
				"color": col,
			})
			_show_toast("ONLINE: %s (%s)" % [String(sp.get("name", comp_key)).to_upper(), delta_txt])
			_rebuild_layout(false)
			_close_modal()
		else:
			SynthAudio.play("ui_error", -6.0)
			_show_toast("INSTALL FAILED (REFUNDED): %s" % err)
	, v_spend_ic)


func _salvage_slot_component(module_id: String, slot_index: int, comp_key: String) -> void:
	if station_id.begins_with("capship_"):
		UniverseState.remove_capship_interior_component(module_id, slot_index)
		var ref := UniverseState.refund_interior_component(comp_key)
		UniverseState.save_profile(true)
		SynthAudio.play("ui_click", -5.0)
		_show_toast("SALVAGED (+%d Cr, +%d Fe, +%d Ti)" % [int(ref["credits"]), int(ref["iron"]), int(ref["titanium"])])
		_rebuild_layout(false)
		_close_modal()
		return
	NetworkClient.remove_station_component(UniverseState.current_gx, UniverseState.current_gy, station_id, module_id, slot_index, func(ok: bool, _rem: Dictionary, err: String) -> void:
		if not is_instance_valid(self):
			return
		if ok:
			var ref := UniverseState.refund_interior_component(comp_key)
			SynthAudio.play("ui_click", -5.0)
			_show_toast("SALVAGED (+%d Cr, +%d Fe, +%d Ti)" % [int(ref["credits"]), int(ref["iron"]), int(ref["titanium"])])
			_rebuild_layout(false)
			_close_modal()
		else:
			SynthAudio.play("ui_error", -6.0)
			_show_toast("SALVAGE FAILED: %s" % err)
	)


func _open_research_modal(scoped_tracks: Array = [], custom_title: String = "") -> void:
	modal_mode = "research"
	room_modal_open = true
	modal_slot_info = {}
	modal_research_tracks = []
	for st_item in scoped_tracks:
		modal_research_tracks.append(String(st_item))
	modal_research_title = custom_title
	modal_panel.visible = true
	_clear_modal_cards()

	var is_overview := scoped_tracks.is_empty()
	var stats := UniverseState.get_station_stats(station_data)
	var rmap: Dictionary = station_data.get("research", {}) if station_data.get("research", null) is Dictionary else {}
	var st_name := String(station_data.get("name", "STATION")).to_upper()
	if is_overview:
		modal_title.text = "❖ STATION COMMAND & FLEET DISPATCH — %s" % st_name
		modal_sub.text = "LIVE BUFFS: PWR %+d • SEC %d • COMFORT %d • YIELD +%d%% • PROD +%d%% • TRADE +%d%%  |  CITADEL BAY: %d/%d" % [
			int(stats["net_power"]),
			int(stats["security"]),
			int(stats["comfort_score"]),
			int(roundf(float(stats["yield_bonus_pct"]) * 100.0)),
			int(roundf(float(stats["production_bonus_pct"]) * 100.0)),
			int(roundf(float(stats["trade_bonus_pct"]) * 100.0)),
			UniverseState.get_citadel_bay_count(),
			UniverseState.CITADEL_SMALL_SHIP_CAP,
		]
		if not bool(station_data.get("is_capship", false)):
			_populate_fleet_dispatch_cards()
	else:
		modal_title.text = "🔬 %s — %s" % [custom_title.to_upper() if custom_title != "" else "WING RESEARCH TERMINAL", st_name]
		modal_sub.text = "SPECIALIZED WING RESEARCH (SYNCED LIVE TO CO-OP!)  •  CREDITS: %d Cr  •  PWR: %+d" % [UniverseState.credits, int(stats["net_power"])]

	var track_list: Array[String] = GameCatalog.STATION_RESEARCH_ORDER if is_overview else modal_research_tracks
	for rid in track_list:
		if not GameCatalog.STATION_RESEARCH.has(rid):
			continue
		var rsp: Dictionary = GameCatalog.STATION_RESEARCH[rid]
		var cur_rank := int(rmap.get(rid, 0))
		var max_rank := int(rsp.get("max_rank", 3))
		var is_max := cur_rank >= max_rank
		var can_aff := UniverseState.can_afford_station_research(station_data, rid)
		var cost := UniverseState.get_research_upgrade_cost(rid, cur_rank)
		var col: Color = rsp.get("color", TerminalUI.ACCENT_CYAN)

		var pips := ""
		for p in range(max_rank):
			pips += "■ " if p < cur_rank else "□ "

		var card := PanelContainer.new()
		TerminalUI.style_panel(card, col if (is_max or can_aff or is_overview) else TerminalUI.BORDER_MUTED, TerminalUI.BG_DARK)
		var mg := MarginContainer.new()
		mg.add_theme_constant_override("margin_left", 10)
		mg.add_theme_constant_override("margin_top", 8)
		mg.add_theme_constant_override("margin_right", 10)
		mg.add_theme_constant_override("margin_bottom", 8)
		card.add_child(mg)
		var hbox := HBoxContainer.new()
		hbox.add_theme_constant_override("separation", 12)
		mg.add_child(hbox)

		var info_v := VBoxContainer.new()
		info_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		hbox.add_child(info_v)
		var nl := Label.new()
		nl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		nl.text = "%s %s   %s(%d/%d)" % [String(rsp.get("glyph", "🔬")), String(rsp.get("name", rid)).to_upper(), pips, cur_rank, max_rank]
		nl.add_theme_font_size_override("font_size", 12)
		nl.add_theme_color_override("font_color", col)
		info_v.add_child(nl)
		var dl := Label.new()
		dl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		var hint_room := String(rsp.get("room_hint", "Specialized Wing"))
		if is_max:
			dl.text = "%s\n[MAX RANK ACTIVE]" % String(rsp.get("desc", ""))
		elif is_overview:
			dl.text = "%s\nTERMINAL LOCATION: %s" % [String(rsp.get("desc", "")), hint_room.to_upper()]
		else:
			dl.text = "%s\nRANK %d COST: %d Cr  •  Fe:%d  Ti:%d  Cry:%d" % [
				String(rsp.get("desc", "")),
				cur_rank + 1,
				int(cost.get("credits", 0)),
				int(cost.get("iron", 0)),
				int(cost.get("titanium", 0)),
				int(cost.get("crystal", 0)),
			]
		dl.add_theme_font_size_override("font_size", 11)
		dl.add_theme_color_override("font_color", Color(0.80, 0.88, 0.96))
		info_v.add_child(dl)

		var btn := Button.new()
		btn.custom_minimum_size = Vector2(124.0, 34.0)
		btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		if is_overview:
			btn.text = "WING LAB"
			btn.disabled = true
			TerminalUI.style_pill_button(btn, TerminalUI.BORDER_MUTED, false)
		else:
			btn.text = "MAXED" if is_max else ("RESEARCH R%d" % (cur_rank + 1))
			btn.disabled = is_max or not can_aff
			TerminalUI.style_pill_button(btn, col if (can_aff and not is_max) else TerminalUI.BORDER_MUTED, can_aff and not is_max)
			btn.pressed.connect(func() -> void: _trigger_research_upgrade(rid))
		hbox.add_child(btn)
		cards_list.add_child(card)

	SynthAudio.play("ui_click", -6.0)


func _find_first_vacant_bay() -> String:
	for bmid in bay_order:
		if String(bay_occupancy[bmid].get("kind", "")) == "vacant":
			return bmid
	return ""


func _transfer_ship_between_citadel_and_station(ship_key: String, to_station: bool, preferred_bay_id: String = "") -> void:
	var st_name := String(station_data.get("name", "Space Station"))
	var res: Dictionary
	if to_station:
		var cap := maxi(4, subdeck_capacity)
		var cur_stored := UniverseState.get_station_parked_ships(station_id).size()
		if cur_stored >= cap:
			SynthAudio.play("ui_error", -6.0)
			_show_toast("SUB-DECK HANGAR FULL (%d/%d) — BUILD ANOTHER SHUTTLE PIER!" % [cur_stored, cap])
			return
		res = UniverseState.park_ship_at_station(ship_key, station_id, st_name, UniverseState.current_gx, UniverseState.current_gy, preferred_bay_id)
	else:
		res = UniverseState.transfer_ship_assignment(ship_key, "carrier")
	if not bool(res.get("ok", false)):
		SynthAudio.play("ui_error", -6.0)
		_show_toast(String(res.get("error", "TRANSFER FAILED")))
		return
	if not to_station:
		if staged_ship_class == ship_key:
			staged_ship_class = ""
			staged_bay_id = ""
		if arrived_ship_class == ship_key:
			arrived_ship_class = ""
	UniverseState.save_profile(true)
	_rebuild_layout(false)
	var sname := String(GameCatalog.SHIPS.get(ship_key, {}).get("name", ship_key)).to_upper()
	SynthAudio.play("ui_confirm", -5.0)
	if to_station:
		if preferred_bay_id != "" and bay_occupancy.has(preferred_bay_id):
			_summon_subdeck_ship_to_bay(ship_key, preferred_bay_id)
		else:
			_show_toast("⇄ STOWED %s IN STATION SUB-DECK HANGAR (%d/%d)!" % [sname, subdeck_ships.size(), maxi(4, subdeck_capacity)])
			if modal_mode == "citadel_airlock" and local_citadel_berth_id != "" and berth_occupancy.has(local_citadel_berth_id):
				_open_citadel_airlock_modal(local_citadel_berth_id, berth_occupancy[local_citadel_berth_id])
			elif modal_mode == "research":
				_open_research_modal([], "STATION COMMAND & FLEET DISPATCH")
	else:
		_show_toast("⇄ LOADED %s ABOARD CITADEL BAY (%d/%d)!" % [sname, UniverseState.get_citadel_bay_count(), UniverseState.CITADEL_SMALL_SHIP_CAP])
		if modal_mode == "citadel_airlock" and local_citadel_berth_id != "" and berth_occupancy.has(local_citadel_berth_id):
			_open_citadel_airlock_modal(local_citadel_berth_id, berth_occupancy[local_citadel_berth_id])
		elif modal_mode == "research":
			_open_research_modal([], "STATION COMMAND & FLEET DISPATCH")


func _add_dispatch_card(title_txt: String, sub_txt: String, accent_col: Color, btn1_txt: String, btn1_cb: Callable, btn2_txt: String = "", btn2_cb: Callable = Callable()) -> void:
	var card := PanelContainer.new()
	TerminalUI.style_panel(card, accent_col, TerminalUI.BG_DARK)
	var mg := MarginContainer.new()
	mg.add_theme_constant_override("margin_left", 10)
	mg.add_theme_constant_override("margin_top", 8)
	mg.add_theme_constant_override("margin_right", 10)
	mg.add_theme_constant_override("margin_bottom", 8)
	card.add_child(mg)
	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 10)
	mg.add_child(hbox)
	var info_v := VBoxContainer.new()
	info_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hbox.add_child(info_v)
	var nl := Label.new()
	nl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	nl.text = title_txt
	nl.add_theme_font_size_override("font_size", 12)
	nl.add_theme_color_override("font_color", accent_col)
	info_v.add_child(nl)
	var dl := Label.new()
	dl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	dl.text = sub_txt
	dl.add_theme_font_size_override("font_size", 11)
	dl.add_theme_color_override("font_color", Color(0.80, 0.88, 0.96))
	info_v.add_child(dl)
	if btn1_txt != "":
		var b1 := Button.new()
		b1.custom_minimum_size = Vector2(132.0, 34.0)
		b1.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		b1.text = btn1_txt
		TerminalUI.style_pill_button(b1, accent_col, true)
		b1.pressed.connect(btn1_cb)
		hbox.add_child(b1)
	if btn2_txt != "":
		var b2 := Button.new()
		b2.custom_minimum_size = Vector2(138.0, 34.0)
		b2.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		b2.text = btn2_txt
		TerminalUI.style_pill_button(b2, TerminalUI.ACCENT_VIOLET, false)
		b2.pressed.connect(btn2_cb)
		hbox.add_child(b2)
	cards_list.add_child(card)


func _populate_fleet_dispatch_cards() -> void:
	var occ_bays := 0
	for bmid in bay_order:
		if String(bay_occupancy[bmid].get("kind", "")) != "vacant":
			occ_bays += 1
	var hdr := Label.new()
	hdr.text = "❖ FLEET DISPATCH & SUB-DECK HANGAR  (%d/%d ACTIVE [S] BAYS • %d/%d SUB-DECK • %d/%d [M] BERTHS)" % [
		occ_bays, bay_order.size(), subdeck_ships.size(), maxi(4, subdeck_capacity), moored_citadel_berths.size(), berth_order.size(),
	]
	hdr.add_theme_font_size_override("font_size", 11)
	hdr.add_theme_color_override("font_color", TerminalUI.ACCENT_AMBER)
	cards_list.add_child(hdr)

	var citadel_here := (local_citadel_berth_id != "")
	var cit_count := UniverseState.get_citadel_bay_count()

	# 1. Local Medium Berth (Citadel Carrier — future 2-3 crew Corvettes also moor here!)
	if citadel_here and berth_occupancy.has(local_citadel_berth_id):
		var blbl := String(berth_occupancy[local_citadel_berth_id]["berth_label"])
		var bmid_cap := local_citadel_berth_id
		_add_dispatch_card(
			"❖ %s [M] — CITADEL CARRIER (MOORED)" % blbl,
			"CITADEL FLEET BAY: %d/%d  •  HULL %.0f/%.0f  •  FUEL %.0f/%.0f\nWalk to %s airlock to launch Citadel or transfer shuttles." % [
				cit_count, UniverseState.CITADEL_SMALL_SHIP_CAP,
				UniverseState.carrier_hull, UniverseState.carrier_max_hull,
				UniverseState.carrier_fuel, UniverseState.carrier_max_fuel, blbl,
			],
			TerminalUI.ACCENT_CYAN,
			"◎ GUIDE TO BERTH",
			func() -> void:
				_close_modal()
				_set_bay_guide(bmid_cap, "%s (CITADEL CARRIER)" % blbl)
		)

	# 2. Currently Staged Active Launch Bay (1 active exterior bay per live pilot — alliance scalable!)
	for bmid in bay_order:
		var occ: Dictionary = bay_occupancy[bmid]
		var kind := String(occ.get("kind", "vacant"))
		if kind == "player_ship":
			var scls := String(occ["ship_class"])
			var sp: Dictionary = GameCatalog.SHIPS.get(scls, {})
			var sname := String(sp.get("name", scls)).to_upper()
			var f_cap := float(sp.get("fuel_cap", 100.0))
			var h_cap := float(sp.get("hull_cap", 100.0))
			var f_cur := float(UniverseState.ship_fuels.get(scls, f_cap))
			var h_cur := float(UniverseState.ship_hulls.get(scls, h_cap))
			var blbl := String(occ["bay_label"])
			var cap_bmid := bmid
			var cap_scls := scls
			var load_txt := ("⇄ LOAD → CITADEL" if cit_count < UniverseState.CITADEL_SMALL_SHIP_CAP else "CITADEL FULL (%d/2)" % cit_count) if citadel_here else ""
			_add_dispatch_card(
				"⬡ %s [S] — %s [STAGED FOR LAUNCH]" % [blbl, sname],
				"HULL %.0f/%.0f  •  FUEL %.0f/%.0f  •  Walk to %s & press [E] to fly straight out of the hangar!" % [h_cur, h_cap, f_cur, f_cap, blbl],
				TerminalUI.ACCENT_GREEN,
				"◎ GUIDE TO BAY",
				func() -> void:
					_close_modal()
					_set_bay_guide(cap_bmid, "%s (%s)" % [blbl, sname]),
				load_txt,
				func() -> void: _transfer_ship_between_citadel_and_station(cap_scls, false)
			)
		elif kind == "coop_ship":
			var sname_c := String(GameCatalog.SHIPS.get(String(occ["ship_class"]), {}).get("name", "SHUTTLE")).to_upper()
			_add_dispatch_card(
				"⬡ %s [S] — %s [CO-OP: %s]" % [String(occ["bay_label"]), sname_c, String(occ["owner"]).to_upper()],
				"Active launch bay occupied by visiting co-op pilot.",
				TerminalUI.ACCENT_VIOLET, "", Callable()
			)

	# 3. Sub-Deck Hangar Stored Ships (stowed neatly below deck — click ELEVATE TO BAY to deliver via hydraulic pad lift!)
	for sk in subdeck_ships:
		if sk == staged_ship_class:
			continue
		var sp_sd: Dictionary = GameCatalog.SHIPS.get(sk, {})
		var sname_sd := String(sp_sd.get("name", sk)).to_upper()
		var sz_tag := String(sp_sd.get("size_class", "small")).left(1).to_upper()
		var f_cap_sd := float(sp_sd.get("fuel_cap", 100.0))
		var h_cap_sd := float(sp_sd.get("hull_cap", 100.0))
		var f_cur_sd := float(UniverseState.ship_fuels.get(sk, f_cap_sd))
		var h_cur_sd := float(UniverseState.ship_hulls.get(sk, h_cap_sd))
		var cap_sd: String = String(sk)
		var load_sd_txt := ("⇄ LOAD → CITADEL" if cit_count < UniverseState.CITADEL_SMALL_SHIP_CAP else "CITADEL FULL (%d/2)" % cit_count) if citadel_here else ""
		_add_dispatch_card(
			"▤ SUB-DECK [%s] — %s [STOWED]" % [sz_tag, sname_sd],
			"HULL %.0f/%.0f  •  FUEL %.0f/%.0f  •  Elevate onto an open launch bay (auto-stows your current bay ship below deck)." % [h_cur_sd, h_cap_sd, f_cur_sd, f_cap_sd],
			TerminalUI.ACCENT_AMBER,
			"⬆ ELEVATE TO BAY",
			func() -> void: _summon_subdeck_ship_to_bay(cap_sd),
			load_sd_txt,
			func() -> void: _transfer_ship_between_citadel_and_station(cap_sd, false)
		)

	# 4. Ships stowed inside your moored Citadel (offload into Sub-Deck Storage or elevate directly!)
	if citadel_here:
		for sk in ["explorer", "miner", "hauler", "interceptor"]:
			if not UniverseState.is_ship_unlocked(sk):
				continue
			if UniverseState.get_ship_assignment(sk) != "carrier":
				continue
			if sk == staged_ship_class:
				continue
			var sname := String(GameCatalog.SHIPS.get(sk, {}).get("name", sk)).to_upper()
			var cap_sk: String = String(sk)
			_add_dispatch_card(
				"◈ ABOARD MOORED CITADEL [S] — %s" % sname,
				"Stowed in Citadel Fleet Bay (%d/%d). Offload into Station Sub-Deck Storage to free Citadel bay space!" % [cit_count, UniverseState.CITADEL_SMALL_SHIP_CAP],
				TerminalUI.ACCENT_CYAN,
				"⇄ STOW IN SUB-DECK",
				func() -> void: _transfer_ship_between_citadel_and_station(cap_sk, true)
			)

	# 5. Remote ships parked at OTHER stations or aboard Sovereign Capship (telemetry)
	var remote_lines: Array[String] = []
	for sk in ["explorer", "miner", "hauler", "interceptor"]:
		if not UniverseState.is_ship_unlocked(sk):
			continue
		var asgn := UniverseState.get_ship_assignment(sk)
		if asgn == "station:" + station_id:
			continue
		if asgn == "carrier" and citadel_here:
			continue
		var sname := String(GameCatalog.SHIPS.get(sk, {}).get("name", sk)).to_upper()
		remote_lines.append("%s → %s" % [sname, UniverseState.get_ship_location_label(sk)])
	if not remote_lines.is_empty():
		_add_dispatch_card(
			"📡 REMOTE FLEET TELEMETRY",
			"  |  ".join(remote_lines),
			TerminalUI.BORDER_MUTED, "", Callable()
		)

	var res_hdr := Label.new()
	res_hdr.text = "🔬 STATION WING RESEARCH OVERVIEW"
	res_hdr.add_theme_font_size_override("font_size", 11)
	res_hdr.add_theme_color_override("font_color", TerminalUI.ACCENT_CYAN)
	cards_list.add_child(res_hdr)


func _open_vacant_bay_modal(bay_mod_id: String, occ: Dictionary) -> void:
	modal_mode = "bay_dispatch"
	room_modal_open = true
	modal_panel.visible = true
	_clear_modal_cards()
	var blbl := String(occ.get("bay_label", "SHUTTLE BAY"))
	modal_title.text = "⬡ %s [S] — OPEN LAUNCH PAD" % blbl
	modal_sub.text = "SUMMON A SUB-DECK SHIP DIRECTLY ONTO %s VIA HYDRAULIC ELEVATOR, OR FOLLOW GUIDE LIGHTS TO YOUR STAGED SHIP" % blbl

	# 1. Elevate any Sub-Deck stored ship directly onto THIS vacant bay right in front of the player!
	for sk in subdeck_ships:
		if sk == staged_ship_class:
			continue
		var sname_s := String(GameCatalog.SHIPS.get(sk, {}).get("name", sk)).to_upper()
		var cap_sk_s: String = String(sk)
		var cap_bay_s := bay_mod_id
		_add_dispatch_card(
			"⬆ ELEVATE %s FROM SUB-DECK → %s" % [sname_s, blbl],
			"Raises %s directly onto %s right in front of you (auto-stows previous bay ship below deck)." % [sname_s, blbl],
			TerminalUI.ACCENT_AMBER,
			"DELIVER HERE",
			func() -> void: _summon_subdeck_ship_to_bay(cap_sk_s, cap_bay_s)
		)

	# 2. Or offload directly from moored Citadel onto THIS bay!
	var citadel_here := (local_citadel_berth_id != "")
	if citadel_here:
		for sk in ["explorer", "miner", "hauler", "interceptor"]:
			if not UniverseState.is_ship_unlocked(sk):
				continue
			if UniverseState.get_ship_assignment(sk) != "carrier":
				continue
			var sname := String(GameCatalog.SHIPS.get(sk, {}).get("name", sk)).to_upper()
			var cap_sk: String = String(sk)
			var cap_bay := bay_mod_id
			_add_dispatch_card(
				"⇄ CALL %s FROM MOORED CITADEL → %s" % [sname, blbl],
				"Transfers %s off your Citadel (%d/%d) directly onto %s!" % [sname, UniverseState.get_citadel_bay_count(), UniverseState.CITADEL_SMALL_SHIP_CAP, blbl],
				TerminalUI.ACCENT_GREEN,
				"OFFLOAD HERE",
				func() -> void: _transfer_ship_between_citadel_and_station(cap_sk, true, cap_bay)
			)
	for bmid in bay_order:
		var bocc: Dictionary = bay_occupancy[bmid]
		if String(bocc.get("kind", "")) == "player_ship":
			var sname := String(GameCatalog.SHIPS.get(String(bocc["ship_class"]), {}).get("name", "SHIP")).to_upper()
			var olbl := String(bocc["bay_label"])
			var cap_m := bmid
			_add_dispatch_card(
				"◎ YOUR %s IS STAGED AT %s" % [sname, olbl],
				"Activate corridor floor guide-lights straight to %s to board & fly out!" % olbl,
				TerminalUI.ACCENT_CYAN,
				"GUIDE TO %s" % olbl,
				func() -> void:
					_close_modal()
					_set_bay_guide(cap_m, "%s (%s)" % [olbl, sname])
			)
	if local_citadel_berth_id != "" and berth_occupancy.has(local_citadel_berth_id):
		var cblbl := String(berth_occupancy[local_citadel_berth_id]["berth_label"])
		var cap_cm := local_citadel_berth_id
		_add_dispatch_card(
			"❖ YOUR CITADEL CARRIER IS MOORED AT %s [M]" % cblbl,
			"Walk to %s umbilical airlock to board your Citadel Carrier!" % cblbl,
			TerminalUI.ACCENT_CYAN,
			"GUIDE TO %s" % cblbl,
			func() -> void:
				_close_modal()
				_set_bay_guide(cap_cm, "%s (CITADEL CARRIER)" % cblbl)
		)
	SynthAudio.play("ui_click", -6.0)


func _open_citadel_airlock_modal(berth_mod_id: String, bocc: Dictionary) -> void:
	modal_mode = "citadel_airlock"
	room_modal_open = true
	modal_panel.visible = true
	_clear_modal_cards()
	var blbl := String(bocc.get("berth_label", "CITADEL BERTH"))
	var cit_count := UniverseState.get_citadel_bay_count()
	modal_title.text = "❖ %s — CITADEL UMBILICAL AIRLOCK" % blbl
	modal_sub.text = "CITADEL CARRIER MOORED  •  SMALL-SHIP BAY: %d/%d  •  HULL %.0f/%.0f  •  FUEL %.0f/%.0f" % [
		cit_count, UniverseState.CITADEL_SMALL_SHIP_CAP,
		UniverseState.carrier_hull, UniverseState.carrier_max_hull,
		UniverseState.carrier_fuel, UniverseState.carrier_max_fuel,
	]
	var cap_bm := berth_mod_id
	_add_dispatch_card(
		"▲ BOARD & LAUNCH CITADEL CARRIER",
		"Step through the %s umbilical collar onto the Citadel bridge and undock into space." % blbl,
		TerminalUI.ACCENT_CYAN,
		"LAUNCH CITADEL",
		func() -> void:
			_close_modal()
			_launch_from_bay(cap_bm, "carrier")
	)
	var has_vacant := (_find_first_vacant_bay() != "")
	for sk in ["explorer", "miner", "hauler", "interceptor"]:
		if not UniverseState.is_ship_unlocked(sk):
			continue
		var sname := String(GameCatalog.SHIPS.get(sk, {}).get("name", sk)).to_upper()
		var asgn := UniverseState.get_ship_assignment(sk)
		var cap_sk: String = String(sk)
		if asgn == "carrier":
			_add_dispatch_card(
				"◈ %s — ABOARD CITADEL (%d/%d)" % [sname, cit_count, UniverseState.CITADEL_SMALL_SHIP_CAP],
				"Offload to an open Shuttle Bay on this station to free Citadel bay space or launch directly from the station.",
				TerminalUI.ACCENT_AMBER,
				"⇄ OFFLOAD TO BAY" if has_vacant else "BAYS FULL",
				func() -> void: _transfer_ship_between_citadel_and_station(cap_sk, true)
			)
		elif asgn == "station:" + station_id:
			_add_dispatch_card(
				"⬡ %s — PARKED AT THIS STATION" % sname,
				"Load aboard your Citadel Fleet Bay (%d/%d) to carry it with you across star systems." % [cit_count, UniverseState.CITADEL_SMALL_SHIP_CAP],
				TerminalUI.ACCENT_GREEN,
				"⇄ LOAD → CITADEL" if cit_count < UniverseState.CITADEL_SMALL_SHIP_CAP else "CITADEL FULL",
				func() -> void: _transfer_ship_between_citadel_and_station(cap_sk, false)
			)
	SynthAudio.play("ui_click", -6.0)


func _trigger_research_upgrade(research_id: String) -> void:
	var snap_cr := UniverseState.credits
	var snap_inv := UniverseState.inventory.duplicate(true)
	var snap_vault := UniverseState.carrier_vault.duplicate(true)
	if not UniverseState.spend_for_station_research(station_data, research_id):
		SynthAudio.play("ui_error", -6.0)
		_show_toast("INSUFFICIENT CREDITS OR ORE FOR RESEARCH!")
		return
	var rsp: Dictionary = GameCatalog.STATION_RESEARCH.get(research_id, {})
	if station_id.begins_with("capship_"):
		var new_rank := UniverseState.upgrade_capship_research(research_id)
		UniverseState.save_profile(true)
		SynthAudio.play("ui_confirm", -3.0)
		var col: Color = rsp.get("color", TerminalUI.ACCENT_CYAN)
		_spawn_fx(astronaut_pos, col, 18)
		floating_emotes.append({
			"pos": astronaut_pos + Vector2(0.0, -34.0),
			"text": "★ %s R%d!" % [String(rsp.get("tag", research_id)).to_upper(), new_rank],
			"t": 0.0,
			"dur": 2.6,
			"color": col,
		})
		_show_toast("CAPSHIP RESEARCH COMPLETE: %s RANK %d!" % [String(rsp.get("name", research_id)).to_upper(), new_rank])
		_rebuild_layout(false)
		_open_research_modal(modal_research_tracks, modal_research_title)
		return
	var v_spend_res := UniverseState.last_station_vault_spend.duplicate(true)
	NetworkClient.upgrade_station_research(UniverseState.current_gx, UniverseState.current_gy, station_id, research_id, func(ok: bool, new_rank: int, err: String) -> void:
		if not ok:
			UniverseState.credits = snap_cr
			UniverseState.inventory = snap_inv
			UniverseState.carrier_vault = snap_vault
		if not is_instance_valid(self):
			return
		if ok:
			SynthAudio.play("ui_confirm", -3.0)
			var col: Color = rsp.get("color", TerminalUI.ACCENT_CYAN)
			_spawn_fx(astronaut_pos, col, 18)
			floating_emotes.append({
				"pos": astronaut_pos + Vector2(0.0, -34.0),
				"text": "★ %s R%d!" % [String(rsp.get("tag", research_id)).to_upper(), new_rank],
				"t": 0.0,
				"dur": 2.6,
				"color": col,
			})
			_show_toast("RESEARCH COMPLETE: %s RANK %d!" % [String(rsp.get("name", research_id)).to_upper(), new_rank])
			_rebuild_layout(false)
			_open_research_modal(modal_research_tracks, modal_research_title)
		else:
			SynthAudio.play("ui_error", -6.0)
			_show_toast("RESEARCH FAILED (REFUNDED): %s" % err)
	, v_spend_res)


func _update_hud_labels() -> void:
	if station_data.is_empty():
		return
	var stats: Dictionary = _cached_station_stats if not _cached_station_stats.is_empty() else UniverseState.get_station_stats(station_data)
	var st_name := String(station_data.get("name", "LAGRANGE STATION")).to_upper()
	var coop_cnt := NetworkClient.room_peers.size()
	var coop_tag := (" • %d CO-OP ABOARD" % (coop_cnt + 1)) if coop_cnt > 0 else " • SOLO DECK"
	title_label.text = "❖ %s%s" % [st_name, coop_tag]
	stats_label.text = "PWR %+d • SEC %d • COMF %d • YIELD +%d%% • PROD +%d%% • TRADE +%d%% • %d Cr" % [
		int(stats["net_power"]),
		int(stats["security"]),
		int(stats["comfort_score"]),
		int(roundf(float(stats["yield_bonus_pct"]) * 100.0)),
		int(roundf(float(stats["production_bonus_pct"]) * 100.0)),
		int(roundf(float(stats["trade_bonus_pct"]) * 100.0)),
		UniverseState.credits,
	]
	var cur_r: Dictionary = rooms_by_cell.get(current_room_cell, {})
	var rtitle := String(cur_r.get("theme", {}).get("title", "STATION DECK")) if not cur_r.is_empty() else "STATION DECK"
	var rdesc := String(cur_r.get("theme", {}).get("desc", "")) if not cur_r.is_empty() else ""
	room_label.text = "DECK: %s — %s" % [rtitle, rdesc]

	var act_k := InputBindings.hint("E", "A")
	var res_k := InputBindings.hint("R", "LB")
	var wave_k := InputBindings.hint("H", "Y")
	var exit_k := InputBindings.hint("ESC", "B")
	if _toast_timer > 0.0:
		prompt_label.text = _toast_text
	elif not nearest_slot.is_empty():
		var inst: Dictionary = nearest_slot.get("installed", {})
		if inst.is_empty():
			prompt_label.text = "EMPTY ROOM UPGRADE SLOT — PRESS [%s] TO INSTALL COMPONENT!" % act_k
		else:
			var csp: Dictionary = GameCatalog.INTERIOR_COMPONENTS.get(String(inst.get("type", "")), {})
			prompt_label.text = "%s INSTALLED — PRESS [%s] TO RECONFIGURE OR SALVAGE" % [String(csp.get("name", "COMPONENT")).to_upper(), act_k]
	elif not nearest_terminal.is_empty():
		var t_mid := String(nearest_terminal.get("module_id", ""))
		if String(nearest_terminal["kind"]) == "airlock" and bay_occupancy.has(t_mid):
			var bocc_p: Dictionary = bay_occupancy[t_mid]
			var blbl_p := String(bocc_p["bay_label"])
			if String(bocc_p["kind"]) == "player_ship":
				var sn_p := String(GameCatalog.SHIPS.get(String(bocc_p["ship_class"]), {}).get("name", "SHIP")).to_upper()
				prompt_label.text = "%s — PRESS [%s] TO BOARD & LAUNCH %s!" % [blbl_p, act_k, sn_p]
			elif String(bocc_p["kind"]) == "coop_ship":
				prompt_label.text = "%s — OCCUPIED BY %s" % [blbl_p, String(bocc_p["owner"]).to_upper()]
			else:
				prompt_label.text = "%s VACANT — PRESS [%s] TO CALL SHIP / DISPATCH" % [blbl_p, act_k]
		elif String(nearest_terminal["kind"]) == "airlock" and berth_occupancy.has(t_mid):
			var cb_p: Dictionary = berth_occupancy[t_mid]
			if bool(cb_p.get("is_local", false)):
				prompt_label.text = "%s — CITADEL UMBILICAL: PRESS [%s] TO BOARD OR TRANSFER SHIPS!" % [String(cb_p["berth_label"]), act_k]
			else:
				prompt_label.text = "%s — %s" % [String(cb_p["berth_label"]), "OCCUPIED" if bool(cb_p["occupied"]) else "OPEN FOR CITADEL MOORING"]
		else:
			prompt_label.text = "%s — PRESS [%s] TO ACCESS" % [String(nearest_terminal["label"]), act_k]
	elif guide_target_mod_id != "":
		prompt_label.text = "◎ FOLLOWING FLOOR GUIDE LIGHTS → %s" % guide_target_label.to_upper()
	else:
		var move_hint := "L-STICK" if InputBindings.using_gamepad else "WASD"
		prompt_label.text = "%s: EXPLORE STATION  •  [%s] SLOTS / TERMINALS  •  [%s] FLEET DISPATCH  •  [%s] CO-OP WAVE" % [move_hint, act_k, res_k, wave_k]

	var dock_sig := ""
	if not nearest_slot.is_empty():
		dock_sig = "slot"
		btn_interact.text = "⚙ UPGRADE SLOT [%s]" % act_k
	elif not nearest_terminal.is_empty() and String(nearest_terminal["kind"]) == "airlock":
		dock_sig = "airlock"
		var am_id := String(nearest_terminal.get("module_id", ""))
		if bay_occupancy.has(am_id) and String(bay_occupancy[am_id]["kind"]) == "player_ship":
			var sn_b := String(GameCatalog.SHIPS.get(String(bay_occupancy[am_id]["ship_class"]), {}).get("name", "SHIP")).to_upper()
			btn_interact.text = "▲ LAUNCH %s [%s]" % [sn_b.left(12), act_k]
		elif berth_occupancy.has(am_id) and bool(berth_occupancy[am_id].get("is_local", false)):
			btn_interact.text = "❖ CITADEL AIRLOCK [%s]" % act_k
		else:
			btn_interact.text = "⬡ BAY DISPATCH [%s]" % act_k
	elif not nearest_terminal.is_empty():
		dock_sig = "terminal"
		btn_interact.text = "❖ DISPATCH [%s]" % act_k if String(nearest_terminal["kind"]) == "overview" else "🔬 TERMINAL [%s]" % act_k
	else:
		dock_sig = "idle"
		btn_interact.text = "❖ DISPATCH [%s]" % act_k
	btn_research.text = "❖ DISPATCH [%s]" % res_k
	btn_wave.text = "👋 WAVE [%s]" % wave_k
	var cur_rm_chk: Dictionary = rooms_by_cell.get(current_room_cell, {})
	var cur_m_chk := String(cur_rm_chk.get("module_id", ""))
	var in_own_bay := (
		bool(station_data.get("is_capship", false))
		or not has_any_built_bays
		or (bay_occupancy.has(cur_m_chk) and String(bay_occupancy[cur_m_chk].get("kind", "")) == "player_ship")
		or (berth_occupancy.has(cur_m_chk) and bool(berth_occupancy[cur_m_chk].get("is_local", false)))
	)
	btn_board_ship.text = ("▲ BOARD SHIP [%s]" % exit_k) if in_own_bay else ("◎ GUIDE TO BAY [%s]" % exit_k)

	if dock_sig != _last_dock_sig:
		_last_dock_sig = dock_sig
		var col := TerminalUI.ACCENT_GREEN if dock_sig == "slot" else (TerminalUI.ACCENT_AMBER if dock_sig == "airlock" else TerminalUI.ACCENT_CYAN)
		TerminalUI.style_pill_button(btn_interact, col, dock_sig != "idle")


func _queue_label(pos: Vector2, text: String, align: HorizontalAlignment, width: float, font_size: int, color: Color) -> void:
	_deferred_labels.append({
		"pos": pos,
		"text": text,
		"align": align,
		"width": width,
		"size": font_size,
		"color": color,
	})


func _draw() -> void:
	_deferred_labels.clear()
	var cam_pos: Vector2 = camera.position if camera != null else astronaut_pos
	var cam_z: float = maxf(camera.zoom.x, 0.25) if camera != null else 1.0
	var vp_half: Vector2 = (get_viewport_rect().size / cam_z) * 0.50 + Vector2(room_size * 0.56, room_size * 0.56)

	# 1. Deep space backdrop & subtle stars visible outside station panoramic viewports!
	draw_rect(Rect2(cam_pos - vp_half, vp_half * 2.0), Color(0.014, 0.020, 0.042, 1.0))
	for st in backdrop_stars:
		var sp: Vector2 = st["pos"]
		if absf(sp.x - cam_pos.x) > vp_half.x or absf(sp.y - cam_pos.y) > vp_half.y:
			continue
		var tw := 0.72 + 0.28 * sin(_anim_t * 2.1 + float(st["phase"]))
		draw_circle(sp, float(st["r"]), Color(0.75, 0.88, 1.0, float(st["a"]) * tw))

	# 2. Draw visible station module rooms 1:1 with their snap-socket layout (viewport-culled!)
	for cell in rooms_by_cell.keys():
		var r: Dictionary = rooms_by_cell[cell]
		var rc: Vector2 = r["center"]
		if absf(rc.x - cam_pos.x) > vp_half.x or absf(rc.y - cam_pos.y) > vp_half.y:
			continue
		_draw_room(r)

	# 2.5 Animated BFS corridor floor guide-lights leading straight to selected Ship Bay / Berth!
	if guide_path_cells.size() >= 2:
		_draw_guide_lights()

	# 3. Draw visible interactive upgrade slots + installed room component hardware!
	for sl in interactive_slots:
		var slp: Vector2 = sl["pos"]
		if absf(slp.x - cam_pos.x) > vp_half.x or absf(slp.y - cam_pos.y) > vp_half.y:
			continue
		_draw_upgrade_slot(sl)

	# 4. Draw visible interactive room terminals (Research / Airlock)
	for tm in interactive_terminals:
		var tmp: Vector2 = tm["pos"]
		if absf(tmp.x - cam_pos.x) > vp_half.x or absf(tmp.y - cam_pos.y) > vp_half.y:
			continue
		_draw_terminal(tm)

	# 5. Diegetic PixelJunk-style glowing tether to nearest slot or terminal
	if not nearest_slot.is_empty():
		var spos: Vector2 = nearest_slot["pos"]
		draw_line(astronaut_pos, spos, Color(0.24, 0.96, 0.62, 0.55), 2.0, true)
	elif not nearest_terminal.is_empty():
		var tpos: Vector2 = nearest_terminal["pos"]
		var tcol := TerminalUI.ACCENT_AMBER if String(nearest_terminal["kind"]) == "airlock" else TerminalUI.ACCENT_CYAN
		draw_line(astronaut_pos, tpos, Color(tcol.r, tcol.g, tcol.b, 0.55), 2.0, true)

	# 6. Draw co-op astronauts currently hanging out inside this station!
	var font := ThemeDB.fallback_font
	for pid in peer_visuals.keys():
		var pv: Dictionary = peer_visuals[pid]
		var pinfo: Dictionary = NetworkClient.room_peers.get(pid, {})
		var ppos: Vector2 = pv["pos"]
		var pname := String(pinfo.get("player_name", "Pilot")).to_upper()
		draw_circle(ppos, 18.0, Color(0.32, 0.92, 1.0, 0.14))
		draw_arc(ppos, 16.0, 0.0, TAU, 24, Color(0.32, 0.92, 1.0, 0.75), 1.6, true)
		if astronaut_tex != null:
			draw_texture_rect(astronaut_tex, Rect2(ppos - Vector2(14.0, 14.0), Vector2(28.0, 28.0)), false, Color(0.75, 0.96, 1.0))
		if font != null:
			draw_string(font, ppos + Vector2(-28.0, -20.0), pname, HORIZONTAL_ALIGNMENT_CENTER, 56.0, 10, Color(0.45, 0.95, 1.0))

	# 7. Draw local player astronaut (hidden inside cockpit during Hangar Blast-Door Fly-Out!)
	if not flyout_active:
		draw_circle(astronaut_pos, 32.0, Color(0.35, 0.88, 1.0, 0.08))
		draw_circle(astronaut_pos + Vector2(0.0, 10.0), 10.0, Color(0.0, 0.0, 0.0, 0.35))
		if astronaut_tex != null:
			draw_texture_rect(astronaut_tex, Rect2(astronaut_pos - Vector2(15.0, 15.0), Vector2(30.0, 30.0)), false)
	else:
		# 7.5 Physicalized Hangar Blast-Door Fly-Out Ship Render (glides straight out of open launch bay into deep space!)
		var p_fo := clampf(flyout_t / FLYOUT_DURATION, 0.0, 1.0)
		var launch_p := clampf((p_fo - 0.34) / 0.66, 0.0, 1.0)
		var fo_tex: Texture2D = ship_textures_by_class.get(flyout_ship_class, docked_ship_tex)
		if flyout_is_citadel:
			var cpos := flyout_bay_center + Vector2(0.0, -47.0 - 220.0 * launch_p * launch_p)
			if carrier_tex != null:
				draw_texture_rect(carrier_tex, Rect2(cpos - Vector2(54.0, 31.0), Vector2(108.0, 62.0)), false, Color(0.95, 0.99, 1.0, 1.0 - launch_p * 0.25))
			if launch_p > 0.02:
				var pl_len := 26.0 + launch_p * 42.0
				draw_colored_polygon(PackedVector2Array([
					cpos + Vector2(-14.0, 26.0), cpos + Vector2(14.0, 26.0), cpos + Vector2(0.0, 26.0 + pl_len)
				]), Color(0.32, 0.92, 1.0, 0.85))
		elif fo_tex != null:
			var sp_fo: Dictionary = GameCatalog.SHIPS.get(flyout_ship_class, {})
			var pscale := float(sp_fo.get("pad_scale", 1.0))
			var tsz := fo_tex.get_size()
			var dsz := tsz * ((56.0 * pscale) / maxf(1.0, maxf(tsz.x, tsz.y)))
			var spos := flyout_bay_center + Vector2(0.0, -32.0 + 340.0 * launch_p * launch_p)
			var rot_p := clampf(p_fo / 0.34, 0.0, 1.0)
			var ship_rot := lerpf(0.0, PI * 0.5, rot_p)
			draw_set_transform(spos, ship_rot, Vector2.ONE)
			if launch_p > 0.01:
				var pl_len := 18.0 + launch_p * 54.0 + 6.0 * sin(_anim_t * 36.0)
				draw_colored_polygon(PackedVector2Array([
					Vector2(-dsz.x * 0.45, -7.0), Vector2(-dsz.x * 0.45 - pl_len, 0.0), Vector2(-dsz.x * 0.45, 7.0)
				]), Color(0.30, 0.92, 1.0, 0.90))
				draw_colored_polygon(PackedVector2Array([
					Vector2(-dsz.x * 0.45, -3.5), Vector2(-dsz.x * 0.45 - pl_len * 0.65, 0.0), Vector2(-dsz.x * 0.45, 3.5)
				]), Color(0.95, 0.99, 1.0, 0.95))
			draw_texture_rect(fo_tex, Rect2(-dsz * 0.5, dsz), false, Color(1.0, 1.0, 1.0, 1.0))
			draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	# 8. FX bursts, floating co-op wave emotes & single batched label pass (avoids mid-frame font pipeline switches!)
	WorldFxHelper.draw_bursts(self, fx_bursts, font, 1.0)
	if font != null:
		for lbl in _deferred_labels:
			draw_string(font, Vector2(lbl["pos"]), String(lbl["text"]), int(lbl["align"]) as HorizontalAlignment, float(lbl["width"]), int(lbl["size"]), lbl["color"])
		for e in floating_emotes:
			var u := clampf(float(e["t"]) / float(e["dur"]), 0.0, 1.0)
			var ep: Vector2 = Vector2(e["pos"]) + Vector2(0.0, -u * 26.0)
			var ec: Color = e["color"]
			ec.a = 1.0 - clampf((u - 0.65) / 0.35, 0.0, 1.0)
			draw_string(font, ep + Vector2(-60.0, 0.0), String(e["text"]), HORIZONTAL_ALIGNMENT_CENTER, 120.0, 11, ec)


func _draw_room(r: Dictionary) -> void:
	var c: Vector2 = r["center"]
	var half := room_size * 0.5
	var outer := Rect2(c - Vector2(half, half), Vector2(room_size, room_size))
	var inner := Rect2(c - Vector2(half - wall_thick, half - wall_thick), Vector2(room_size - wall_thick * 2.0, room_size - wall_thick * 2.0))
	var theme: Dictionary = r["theme"]
	var built: bool = bool(r["built"])
	var floor_col: Color = theme.get("floor_color", Color(0.08, 0.12, 0.20))
	var trim_col: Color = theme.get("trim_color", Color(0.20, 0.34, 0.50))
	var acc_col: Color = theme.get("accent_color", TerminalUI.ACCENT_CYAN)
	var pat := String(theme.get("pattern", "corridor"))
	var font := ThemeDB.fallback_font

	if not built:
		# Under-construction wireframe bulkhead chamber visible through airlock!
		draw_rect(outer, Color(0.08, 0.07, 0.05, 0.65))
		draw_rect(outer, Color(1.0, 0.72, 0.24, 0.72), false, 2.2)
		var prog := int(roundf(float(r["progress"]) * 100.0))
		if font != null:
			draw_string(font, c + Vector2(-80.0, 4.0), "SCAFFOLDING %d%%" % prog, HORIZONTAL_ALIGNMENT_CENTER, 160.0, 12, Color(1.0, 0.78, 0.32))
		return

	# Hull exterior casing & interior deck floor
	draw_rect(outer, trim_col.darkened(0.45))
	draw_rect(inner, floor_col)

	# Subtle deck floor tile grid (single batched draw_multiline call instead of 14 draw_line calls!)
	if not _room_grid_rel_pts.is_empty():
		var grid_col := Color(trim_col.r, trim_col.g, trim_col.b, 0.22)
		var gpts := PackedVector2Array()
		gpts.resize(_room_grid_rel_pts.size())
		for gi in range(_room_grid_rel_pts.size()):
			gpts[gi] = c + _room_grid_rel_pts[gi]
		draw_multiline(gpts, grid_col, 1.0)

	# Room-specific visual identity & architecture!
	if pat == "bridge_holo":
		# Central spinning holographic Lagrange orbital table
		draw_circle(c, 34.0, Color(acc_col.r, acc_col.g, acc_col.b, 0.14))
		draw_arc(c, 34.0, 0.0, TAU, 32, Color(acc_col.r, acc_col.g, acc_col.b, 0.65), 2.0, true)
		draw_arc(c, 21.0, _anim_t * 0.9, _anim_t * 0.9 + PI * 1.4, 24, Color(1.0, 0.80, 0.32, 0.72), 1.8, true)
		var orb_pt := c + Vector2.RIGHT.rotated(_anim_t * 1.2) * 21.0
		draw_circle(c, 6.5, Color(1.0, 0.82, 0.36, 0.85))
		draw_circle(orb_pt, 3.8, acc_col)
	elif pat == "solar_glass":
		var inv_cnt := int(r.get("solar_inverter_count", 0))
		var glow_a := 0.14 + float(inv_cnt) * 0.08
		var spd := 0.55 + float(inv_cnt) * 0.42
		draw_rect(Rect2(c.x - 95.0, c.y - 46.0, 190.0, 92.0), Color(1.0, 0.68, 0.20, glow_a))
		draw_rect(Rect2(c.x - 95.0, c.y - 46.0, 190.0, 92.0), Color(1.0, 0.80, 0.34, 0.48 + float(inv_cnt) * 0.18), false, 1.8)
		var lanes: Array[float] = [-22.0, 22.0]
		if inv_cnt > 0:
			lanes = [-28.0, 0.0, 28.0]
		for lane in lanes:
			draw_line(Vector2(inner.position.x + 12.0, c.y + lane), Vector2(inner.end.x - 12.0, c.y + lane), Color(1.0, 0.82, 0.30, 0.48 + float(inv_cnt) * 0.18), 2.2)
			var pulse_x := lerpf(inner.position.x + 16.0, inner.end.x - 16.0, fposmod(_anim_t * spd + absf(lane) * 0.02, 1.0))
			draw_circle(Vector2(pulse_x, c.y + lane), 3.8 + float(inv_cnt) * 0.9, Color(1.0, 0.96, 0.62, 0.94))
	elif pat == "habitat":
		# Warm emerald-gold pressurized Habitat & Crew Bio-Atrium!
		draw_circle(c, 42.0, Color(0.24, 0.88, 0.56, 0.12))
		draw_arc(c, 42.0, 0.0, TAU, 32, Color(0.38, 0.94, 0.68, 0.48), 2.0, true)
		draw_circle(c, 16.0, Color(1.0, 0.82, 0.42, 0.16))
		draw_arc(c, 26.0, 0.0, TAU, 24, Color(1.0, 0.82, 0.42, 0.36), 1.4, true)
	elif pat == "runway":
		# Upgraded Physicalized Small Hangar Bay [S] — sliding blast doors, hydraulic pad elevator, pad_scale sizing & telemetry!
		var mod_id_str := String(r["module_id"])
		var bocc: Dictionary = bay_occupancy.get(mod_id_str, {})
		var bkind := String(bocc.get("kind", "vacant"))
		var blbl := String(bocc.get("bay_label", "BAY"))
		var is_guided := (guide_target_mod_id == mod_id_str)
		var is_launching_here := flyout_active and not flyout_is_citadel and flyout_bay_id == mod_id_str
		var is_lowering := (elev_phase == "lowering" and elev_bay_id == mod_id_str)
		var is_raising := (elev_phase == "raising" and elev_bay_id == mod_id_str)
		var is_elevating := is_lowering or is_raising
		var blast_open := clampf(flyout_t / 0.40, 0.0, 1.0) if is_launching_here else 0.0

		# Heavy launch bulkhead sliding blast doors + hazard striping along South bulkhead
		var hazard_y := inner.end.y - 11.0
		if blast_open > 0.02:
			# Deep-space launch opening revealed as blast doors slide left/right!
			var open_w := (inner.size.x * 0.56) * blast_open
			draw_rect(Rect2(c.x - open_w * 0.5, inner.end.y - 14.0, open_w, wall_thick + 16.0), Color(0.012, 0.018, 0.038, 1.0))
			draw_line(Vector2(c.x - open_w * 0.5, inner.end.y - 14.0), Vector2(c.x - open_w * 0.5, outer.end.y), TerminalUI.ACCENT_CYAN, 2.5)
			draw_line(Vector2(c.x + open_w * 0.5, inner.end.y - 14.0), Vector2(c.x + open_w * 0.5, outer.end.y), TerminalUI.ACCENT_CYAN, 2.5)
		else:
			for hx_i in range(0, int((inner.size.x - 16.0) / 18.0)):
				var sx := inner.position.x + 8.0 + float(hx_i) * 18.0
				var hcol := Color(1.0, 0.74, 0.18, 0.42) if (hx_i % 2 == 0) else Color(0.08, 0.10, 0.14, 0.55)
				draw_rect(Rect2(sx, hazard_y, 12.0, 6.0), hcol)

		# Recessed magnetic landing cradle + Hydraulic Sub-Deck Elevator perimeter
		var cradle := Rect2(c + Vector2(-48.0, -74.0), Vector2(96.0, 84.0))
		var pad_col := TerminalUI.ACCENT_CYAN if (is_guided or is_launching_here) else (TerminalUI.ACCENT_AMBER if is_elevating else (TerminalUI.ACCENT_GREEN if bkind == "player_ship" else (TerminalUI.ACCENT_VIOLET if bkind == "coop_ship" else Color(0.28, 0.72, 0.56))))
		draw_rect(cradle, Color(pad_col.r, pad_col.g, pad_col.b, 0.14 if is_elevating else (0.08 if bkind != "vacant" else 0.03)))
		draw_rect(cradle, Color(pad_col.r, pad_col.g, pad_col.b, 0.85 if is_elevating else (0.55 if bkind != "vacant" else 0.25)), false, 2.4 if is_elevating else 1.8)
		# Port & starboard gantry crane struts (retract slightly during launch!)
		var retract := blast_open * 16.0
		draw_line(Vector2(inner.position.x + 6.0, c.y - 44.0), Vector2(cradle.position.x + 6.0 - retract, c.y - 44.0), Color(0.55, 0.68, 0.80, 0.65), 4.0)
		draw_line(Vector2(inner.end.x - 6.0, c.y - 44.0), Vector2(cradle.end.x - 6.0 + retract, c.y - 44.0), Color(0.55, 0.68, 0.80, 0.65), 4.0)
		draw_line(Vector2(inner.position.x + 6.0, c.y - 16.0), Vector2(cradle.position.x + 10.0 - retract, c.y - 16.0), Color(0.45, 0.56, 0.68, 0.50), 2.5)
		draw_line(Vector2(inner.end.x - 6.0, c.y - 16.0), Vector2(cradle.end.x - 10.0 + retract, c.y - 16.0), Color(0.45, 0.56, 0.68, 0.50), 2.5)

		# Animated landing-strip strobe chevrons (flip to rapid downward launch strobe during Fly-Out!)
		var chev_spd := 12.0 if is_launching_here else 3.8
		for k in range(-2, 3):
			var cy_s := c.y + float(k) * 24.0
			var pulse_k := 0.35 + 0.55 * clampf(sin(_anim_t * chev_spd - float(k) * (0.85 if not is_launching_here else -0.95)), 0.0, 1.0)
			var chev_col := Color(pad_col.r, pad_col.g, pad_col.b, pulse_k if (bkind != "vacant" or is_launching_here) else 0.22)
			var dy_tip := 8.0 if is_launching_here else -8.0
			draw_line(Vector2(c.x - 15.0, cy_s), Vector2(c.x, cy_s + dy_tip), chev_col, 2.2 if is_launching_here else 2.0)
			draw_line(Vector2(c.x + 15.0, cy_s), Vector2(c.x, cy_s + dy_tip), chev_col, 2.2 if is_launching_here else 2.0)

		# Painted floor bay stencil (BAY 01 [S])
		if font != null and not bool(station_data.get("is_capship", false)):
			draw_string(font, Vector2(inner.end.x - 84.0, inner.position.y + 15.0), "%s [S]" % blbl, HORIZONTAL_ALIGNMENT_RIGHT, 76.0, 11, Color(1.0, 0.82, 0.34, 0.88))

		if not is_launching_here and (bkind == "player_ship" or bkind == "coop_ship") and not bool(station_data.get("is_capship", false)):
			var scls := elev_old_ship_class if (is_lowering and elev_old_ship_class != "") else String(bocc.get("ship_class", "explorer"))
			var stex: Texture2D = ship_textures_by_class.get(scls, docked_ship_tex)
			var sp_s: Dictionary = GameCatalog.SHIPS.get(scls, {})
			var pscale := float(sp_s.get("pad_scale", 1.0))
			var e_ease := 1.0
			if is_lowering:
				e_ease = pow(1.0 - elev_t, 2.2) # Smoothly sinks down into sub-deck shaft (1.0 -> 0.0)!
			elif is_raising:
				e_ease = 1.0 - pow(1.0 - elev_t, 3.0) # Smoothly rises up out of sub-deck shaft (0.0 -> 1.0)!
			var lift_scale := lerpf(0.36, 1.0, e_ease)
			var lift_alpha := lerpf(0.18, 0.96, e_ease)
			# Dark sub-deck elevator pit visible while pad is in motion!
			if is_elevating:
				draw_rect(cradle.grow(-4.0), Color(0.015, 0.022, 0.042, 0.72 * (1.0 - e_ease * 0.55)))
			# Fueling umbilical conduit hooks up only when elevator is locked at deck level!
			if not is_elevating:
				draw_line(Vector2(inner.position.x + 8.0, c.y - 30.0), c + Vector2(-20.0, -32.0), Color(0.24, 0.90, 1.0, 0.72), 2.2)
			draw_circle(c + Vector2(0.0, -32.0), 30.0 * lift_scale, Color(pad_col.r, pad_col.g, pad_col.b, 0.14))
			if stex != null:
				var tsz := stex.get_size()
				var max_dim := 56.0 * pscale * lift_scale
				var fit_scale := max_dim / maxf(1.0, maxf(tsz.x, tsz.y))
				var dsz := tsz * fit_scale
				draw_texture_rect(stex, Rect2(c + Vector2(-dsz.x * 0.5, -32.0 - dsz.y * 0.5), dsz), false, Color(1.0, 1.0, 1.0, lift_alpha))
			if font != null:
				var s_lbl := String(sp_s.get("name", scls)).to_upper()
				if is_lowering:
					s_lbl = "⬇ STOWING %s..." % s_lbl
				elif is_raising:
					s_lbl = "⬆ ELEVATING %s..." % s_lbl
				elif bkind == "coop_ship":
					s_lbl = "%s (%s)" % [String(bocc["owner"]).to_upper().left(10), scls.to_upper()]
				draw_string(font, c + Vector2(-88.0, 18.0), s_lbl, HORIZONTAL_ALIGNMENT_CENTER, 176.0, 10, pad_col)
				if bkind == "player_ship" and not is_elevating:
					var f_cap := maxf(1.0, float(sp_s.get("fuel_cap", 100.0)))
					var h_cap := maxf(1.0, float(sp_s.get("hull_cap", 100.0)))
					var f_r := clampf(float(UniverseState.ship_fuels.get(scls, f_cap)) / f_cap, 0.0, 1.0)
					var h_r := clampf(float(UniverseState.ship_hulls.get(scls, h_cap)) / h_cap, 0.0, 1.0)
					draw_rect(Rect2(c.x - 42.0, c.y + 23.0, 38.0, 4.0), Color(0.10, 0.14, 0.18, 0.85))
					draw_rect(Rect2(c.x - 42.0, c.y + 23.0, 38.0 * h_r, 4.0), TerminalUI.ACCENT_GREEN)
					draw_rect(Rect2(c.x + 4.0, c.y + 23.0, 38.0, 4.0), Color(0.10, 0.14, 0.18, 0.85))
					draw_rect(Rect2(c.x + 4.0, c.y + 23.0, 38.0 * f_r, 4.0), TerminalUI.ACCENT_CYAN)
		elif not is_launching_here and font != null and not bool(station_data.get("is_capship", false)):
			draw_string(font, c + Vector2(-76.0, -28.0), "%s • OPEN [E] CALL" % blbl, HORIZONTAL_ALIGNMENT_CENTER, 152.0, 10, Color(0.36, 0.84, 0.62, 0.50))
	elif pat == "umbilical":
		# Upgraded Medium Berth [M] — Citadel Carrier & future 2-3 crew Corvettes!
		var mod_id_str := String(r["module_id"])
		var cbocc: Dictionary = berth_occupancy.get(mod_id_str, {})
		var cblbl := String(cbocc.get("berth_label", "BERTH"))
		var is_occ := bool(cbocc.get("occupied", false)) or moored_citadel_berths.has(mod_id_str)
		var is_loc := bool(cbocc.get("is_local", false))
		var is_launching_cit := flyout_active and flyout_is_citadel and flyout_bay_id == mod_id_str

		var vp_rect := Rect2(c.x - 74.0, c.y - 84.0, 148.0, 74.0)
		draw_rect(vp_rect, Color(0.015, 0.030, 0.060, 0.92))
		draw_rect(vp_rect, Color(0.32, 0.88, 1.0, 0.65 if is_occ else 0.30), false, 2.2)
		draw_rect(Rect2(c.x - 56.0, c.y - 12.0, 112.0, 16.0), Color(0.16, 0.24, 0.34, 0.90))
		draw_rect(Rect2(c.x - 56.0, c.y - 12.0, 112.0, 16.0), Color(0.38, 0.88, 1.0, 0.55), false, 1.4)
		if font != null:
			draw_string(font, Vector2(inner.end.x - 94.0, inner.position.y + 15.0), "%s [M]" % cblbl, HORIZONTAL_ALIGNMENT_RIGHT, 86.0, 11, Color(0.45, 0.92, 1.0, 0.88))

		if carrier_tex != null and is_occ and not is_launching_cit:
			draw_texture_rect(carrier_tex, Rect2(c + Vector2(-54.0, -78.0), Vector2(108.0, 62.0)), false, Color(0.92, 0.98, 1.0, 0.92))
			var rp := 0.45 + 0.35 * sin(_anim_t * 3.2)
			draw_circle(c + Vector2(0.0, -47.0), 9.0, Color(0.28, 0.94, 1.0, rp))
			if fposmod(_anim_t, 1.6) < 0.25:
				draw_circle(c + Vector2(-38.0, -44.0), 3.0, Color(1.0, 0.28, 0.28, 0.95))
				draw_circle(c + Vector2(38.0, -44.0), 3.0, Color(0.28, 1.0, 0.48, 0.95))
			draw_line(c + Vector2(0.0, -14.0), c + Vector2(0.0, 38.0), Color(0.32, 0.92, 1.0, 0.50 + 0.25 * sin(_anim_t * 4.5)), 3.0)
			if font != null:
				var c_tag := ("CITADEL CARRIER • BAY %d/%d" % [UniverseState.get_citadel_bay_count(), UniverseState.CITADEL_SMALL_SHIP_CAP]) if is_loc else ("%s'S CITADEL" % String(cbocc.get("owner", "PILOT")).to_upper())
				draw_string(font, c + Vector2(-88.0, 20.0), c_tag, HORIZONTAL_ALIGNMENT_CENTER, 176.0, 10, TerminalUI.ACCENT_CYAN)
		elif not is_launching_cit and font != null:
			draw_string(font, c + Vector2(-76.0, -44.0), "%s [M] • OPEN" % cblbl, HORIZONTAL_ALIGNMENT_CENTER, 152.0, 10, Color(0.42, 0.88, 1.0, 0.45))
	elif pat == "quantum_ring":
		# Pulsing Quantum Gate containment coils in floor!
		var p := 0.5 + 0.5 * sin(_anim_t * 3.0)
		draw_circle(c, 46.0, Color(0.62, 0.36, 1.0, 0.14 + p * 0.08))
		draw_arc(c, 46.0, _anim_t, _anim_t + TAU * 0.82, 32, Color(0.68, 0.44, 1.0, 0.85), 3.0, true)
		draw_arc(c, 30.0, -_anim_t * 1.4, -_anim_t * 1.4 + TAU * 0.72, 24, Color(0.32, 0.96, 1.0, 0.82), 2.2, true)
	elif pat == "tactical":
		# Sweeping Crimson-Cyan Tactical Radar Screen!
		draw_circle(c, 42.0, Color(1.0, 0.32, 0.36, 0.10))
		draw_arc(c, 42.0, 0.0, TAU, 28, Color(1.0, 0.38, 0.38, 0.52), 1.6, true)
		draw_arc(c, 24.0, 0.0, TAU, 20, Color(1.0, 0.38, 0.38, 0.35), 1.2, true)
		var sweep := Vector2.RIGHT.rotated(_anim_t * 1.8) * 42.0
		draw_line(c, c + sweep, Color(1.0, 0.48, 0.48, 0.88), 2.2, true)
	elif pat == "promenade":
		draw_rect(Rect2(c.x - 64.0, c.y - 26.0, 128.0, 52.0), Color(1.0, 0.82, 0.30, 0.10))
		draw_rect(Rect2(c.x - 64.0, c.y - 26.0, 128.0, 52.0), Color(1.0, 0.82, 0.30, 0.45), false, 1.6)
	elif pat == "workshop":
		draw_rect(Rect2(c.x - 46.0, c.y - 46.0, 92.0, 92.0), Color(0.76, 0.44, 1.0, 0.11))
		draw_arc(c, 32.0, 0.0, TAU, 6, Color(0.78, 0.48, 1.0, 0.65), 2.0, true)
	elif pat == "cryo_pipes":
		for px in [-56.0, 56.0]:
			draw_line(Vector2(c.x + px, inner.position.y + 14.0), Vector2(c.x + px, inner.end.y - 14.0), Color(0.24, 0.96, 0.64, 0.48), 4.0)
	elif pat == "vault_deck":
		for vx in [-56.0, 56.0]:
			draw_rect(Rect2(c.x + vx - 14.0, c.y + 34.0, 28.0, 20.0), Color(1.0, 0.82, 0.30, 0.30))
			draw_rect(Rect2(c.x + vx - 14.0, c.y + 34.0, 28.0, 20.0), Color(1.0, 0.82, 0.30, 0.62), false, 1.4)
	elif pat == "atrium":
		draw_arc(c, 38.0, 0.0, TAU, 8, Color(acc_col.r, acc_col.g, acc_col.b, 0.36), 1.8, true)

	# Perimeter bulkhead walls + open doorways (and scenic glass viewports on sealed exterior walls!)
	if bool(r.get("has_shield_emitter", false)):
		var spulse := 0.22 + 0.12 * sin(_anim_t * 3.4)
		draw_rect(inner.grow(-2.0), Color(1.0, 0.34, 0.42, spulse), false, 3.0)
		draw_rect(inner.grow(-6.0), Color(0.32, 0.90, 1.0, spulse * 0.75), false, 1.4)

	var doors: Array = r["doors"]
	var half_d := door_width * 0.5
	# Top wall (North = dir 3)
	_draw_wall_segment(Vector2(outer.position.x, outer.position.y), Vector2(outer.end.x, outer.position.y), bool(doors[3]), half_d, true, trim_col, acc_col, c)
	# Bottom wall (South = dir 1)
	_draw_wall_segment(Vector2(outer.position.x, outer.end.y), Vector2(outer.end.x, outer.end.y), bool(doors[1]), half_d, true, trim_col, acc_col, c)
	# Left wall (West = dir 2)
	_draw_wall_segment(Vector2(outer.position.x, outer.position.y), Vector2(outer.position.x, outer.end.y), bool(doors[2]), half_d, false, trim_col, acc_col, c)
	# Right wall (East = dir 0)
	_draw_wall_segment(Vector2(outer.end.x, outer.position.y), Vector2(outer.end.x, outer.end.y), bool(doors[0]), half_d, false, trim_col, acc_col, c)

	# Crisp corner room tag (batched into final text pass!)
	if font != null:
		_queue_label(inner.position + Vector2(8.0, 14.0), String(theme.get("title", "ROOM")), HORIZONTAL_ALIGNMENT_LEFT, -1.0, 10, Color(acc_col.r, acc_col.g, acc_col.b, 0.72))


func _draw_guide_lights() -> void:
	# Scrolling animated cyan/amber floor chevrons along the BFS corridor path to the target bay!
	var col_line := Color(0.28, 0.94, 1.0, 0.34)
	var col_chev := Color(0.42, 0.98, 1.0, 0.86)
	for i in range(guide_path_cells.size() - 1):
		var a := Vector2(float(guide_path_cells[i].x) * room_size, float(guide_path_cells[i].y) * room_size)
		var b := Vector2(float(guide_path_cells[i + 1].x) * room_size, float(guide_path_cells[i + 1].y) * room_size)
		var seg_v := b - a
		var seg_len := seg_v.length()
		if seg_len < 1.0:
			continue
		var dir := seg_v / seg_len
		var perp := Vector2(-dir.y, dir.x)
		draw_line(a, b, col_line, 3.0, true)
		var spacing := 44.0
		var phase_off := fposmod(_anim_t * 95.0, spacing)
		var dist := phase_off
		while dist < seg_len:
			var pt := a + dir * dist
			var tip := pt + dir * 7.0
			var wing_l := pt - dir * 5.0 + perp * 8.0
			var wing_r := pt - dir * 5.0 - perp * 8.0
			draw_line(wing_l, tip, col_chev, 2.2, true)
			draw_line(wing_r, tip, col_chev, 2.2, true)
			dist += spacing


func _draw_wall_segment(p0: Vector2, p1: Vector2, has_door: bool, half_d: float, horizontal: bool, trim_col: Color, acc_col: Color, room_center: Vector2) -> void:
	if has_door:
		if horizontal:
			var y := p0.y
			var rect_a := Rect2(p0.x, y - wall_thick * 0.5, (room_center.x - half_d) - p0.x, wall_thick)
			var rect_b := Rect2(room_center.x + half_d, y - wall_thick * 0.5, p1.x - (room_center.x + half_d), wall_thick)
			draw_rect(rect_a, trim_col)
			draw_rect(rect_b, trim_col)
			# Pressurized doorway threshold glow
			draw_line(Vector2(room_center.x - half_d, y), Vector2(room_center.x + half_d, y), Color(acc_col.r, acc_col.g, acc_col.b, 0.42), 2.5)
		else:
			var x := p0.x
			var rect_a := Rect2(x - wall_thick * 0.5, p0.y, wall_thick, (room_center.y - half_d) - p0.y)
			var rect_b := Rect2(x - wall_thick * 0.5, room_center.y + half_d, wall_thick, p1.y - (room_center.y + half_d))
			draw_rect(rect_a, trim_col)
			draw_rect(rect_b, trim_col)
			draw_line(Vector2(x, room_center.y - half_d), Vector2(x, room_center.y + half_d), Color(acc_col.r, acc_col.g, acc_col.b, 0.42), 2.5)
	else:
		# Solid bulkhead with panoramic starfield viewport window in the center!
		if horizontal:
			var y := p0.y
			draw_rect(Rect2(p0.x, y - wall_thick * 0.5, p1.x - p0.x, wall_thick), trim_col)
			draw_rect(Rect2(room_center.x - 42.0, y - 4.0, 84.0, 8.0), Color(0.08, 0.22, 0.36, 0.92))
			draw_line(Vector2(room_center.x - 42.0, y), Vector2(room_center.x + 42.0, y), Color(acc_col.r, acc_col.g, acc_col.b, 0.55), 1.4)
		else:
			var x := p0.x
			draw_rect(Rect2(x - wall_thick * 0.5, p0.y, wall_thick, p1.y - p0.y), trim_col)
			draw_rect(Rect2(x - 4.0, room_center.y - 42.0, 8.0, 84.0), Color(0.08, 0.22, 0.36, 0.92))
			draw_line(Vector2(x, room_center.y - 42.0), Vector2(x, room_center.y + 42.0), Color(acc_col.r, acc_col.g, acc_col.b, 0.55), 1.4)


func _draw_upgrade_slot(sl: Dictionary) -> void:
	var pos: Vector2 = sl["pos"]
	var inst: Dictionary = sl.get("installed", {})
	var is_near := (not nearest_slot.is_empty() and String(nearest_slot.get("slot_key", "")) == String(sl["slot_key"]))
	var font := ThemeDB.fallback_font
	if inst.is_empty():
		var slot_pulse := 0.5 + 0.5 * sin(_anim_t * 3.6)
		var slot_col := TerminalUI.ACCENT_GREEN if is_near else Color(0.45, 0.72, 0.92, 0.55)
		# Recessed deck mounting socket with 4 corner brackets (blends cleanly into floor!)
		var hr := 18.0
		draw_rect(Rect2(pos - Vector2(hr, hr), Vector2(hr * 2.0, hr * 2.0)), Color(slot_col.r, slot_col.g, slot_col.b, 0.06 + slot_pulse * 0.06))
		for sx in [-1.0, 1.0]:
			for sy in [-1.0, 1.0]:
				var corner := pos + Vector2(sx * hr, sy * hr)
				draw_line(corner, corner + Vector2(-sx * 7.0, 0.0), slot_col, 2.0 if is_near else 1.4)
				draw_line(corner, corner + Vector2(0.0, -sy * 7.0), slot_col, 2.0 if is_near else 1.4)
		if font != null:
			_queue_label(pos + Vector2(-4.0, 5.0), "+", HORIZONTAL_ALIGNMENT_LEFT, -1.0, 14, slot_col)
			if is_near:
				_queue_label(pos + Vector2(-46.0, 31.0), "UPGRADE [%s]" % InputBindings.hint("E", "A"), HORIZONTAL_ALIGNMENT_CENTER, 92.0, 10, TerminalUI.ACCENT_GREEN)
		return

	# Bespoke integrated architectural hardware blended into the room floor!
	var ctype := String(inst.get("type", ""))
	var csp: Dictionary = GameCatalog.INTERIOR_COMPONENTS.get(ctype, {})
	var col: Color = csp.get("color", TerminalUI.ACCENT_CYAN)
	var pulse := 0.5 + 0.5 * sin(_anim_t * 4.0)

	# Subtle recessed deck mounting shadow & ambient fixture glow
	draw_circle(pos, 26.0, Color(col.r, col.g, col.b, 0.09 + pulse * 0.05))
	if is_near:
		draw_arc(pos, 28.0, 0.0, TAU, 24, Color(col.r, col.g, col.b, 0.65), 1.6, true)

	if ctype == "solar_inverter":
		# Dual bolted photovoltaic transformer coils + glowing copper-gold power busbars!
		draw_rect(Rect2(pos + Vector2(-24.0, -14.0), Vector2(48.0, 28.0)), Color(0.16, 0.13, 0.10, 0.92))
		draw_rect(Rect2(pos + Vector2(-24.0, -14.0), Vector2(48.0, 28.0)), Color(0.58, 0.42, 0.22, 0.85), false, 1.4)
		for cx_o in [-12.0, 12.0]:
			draw_circle(pos + Vector2(cx_o, 0.0), 8.5, Color(0.32, 0.20, 0.10))
			draw_arc(pos + Vector2(cx_o, 0.0), 7.2, 0.0, TAU, 16, Color(1.0, 0.72, 0.24, 0.92), 2.2, true)
			draw_circle(pos + Vector2(cx_o, 0.0), 3.4, Color(1.0, 0.94, 0.56, 0.75 + pulse * 0.25))
		draw_line(pos + Vector2(-22.0, 0.0), pos + Vector2(22.0, 0.0), Color(0.38, 0.96, 1.0, 0.78), 2.0, true)
	elif ctype == "shield_emitter":
		# Heavy hexagonal armored defense pylon with rotating crimson-cyan shield arcs!
		var hex := PackedVector2Array()
		for hi in range(6):
			var ha := float(hi) * TAU / 6.0 + PI / 6.0
			hex.append(pos + Vector2(cos(ha), sin(ha)) * 20.0)
		draw_colored_polygon(hex, Color(0.18, 0.10, 0.14, 0.94))
		hex.append(hex[0])
		draw_polyline(hex, Color(1.0, 0.36, 0.42, 0.88), 2.0, true)
		draw_arc(pos, 13.0, _anim_t * 2.2, _anim_t * 2.2 + PI * 1.35, 20, Color(0.34, 0.92, 1.0, 0.92), 2.4, true)
		draw_circle(pos, 5.5, Color(1.0, 0.45, 0.48, 0.80 + pulse * 0.20))
	elif ctype == "trade_ticker":
		# Wide angled holographic commodity brokerage desk with animated live market bars!
		draw_rect(Rect2(pos + Vector2(-26.0, -13.0), Vector2(52.0, 26.0)), Color(0.16, 0.14, 0.09, 0.94))
		draw_rect(Rect2(pos + Vector2(-26.0, -13.0), Vector2(52.0, 26.0)), Color(1.0, 0.80, 0.28, 0.78), false, 1.5)
		for bi in range(6):
			var bh := 5.0 + 10.0 * (0.5 + 0.5 * sin(_anim_t * 2.6 + float(bi) * 1.1))
			var bx := pos.x - 19.0 + float(bi) * 7.2
			var bcol := TerminalUI.ACCENT_GREEN if (bi % 2 == 0) else TerminalUI.ACCENT_AMBER
			draw_rect(Rect2(Vector2(bx, pos.y + 8.0 - bh), Vector2(4.6, bh)), bcol)
	elif ctype == "research_core":
		# Twin-console workstation wrapping a floating cyan holographic data core!
		draw_rect(Rect2(pos + Vector2(-24.0, -12.0), Vector2(10.0, 24.0)), Color(0.10, 0.18, 0.28, 0.95))
		draw_rect(Rect2(pos + Vector2(14.0, -12.0), Vector2(10.0, 24.0)), Color(0.10, 0.18, 0.28, 0.95))
		draw_circle(pos, 12.0, Color(0.24, 0.84, 1.0, 0.24))
		draw_arc(pos, 12.0, -_anim_t * 1.8, -_anim_t * 1.8 + PI * 1.4, 20, TerminalUI.ACCENT_CYAN, 2.2, true)
		draw_circle(pos, 5.2, Color(0.75, 0.98, 1.0, 0.88))
	elif ctype == "deep_scanner_node":
		# Concentric violet interferometer dish with sweeping phase-beam radar wedge!
		draw_circle(pos, 19.0, Color(0.14, 0.10, 0.24, 0.92))
		draw_arc(pos, 19.0, 0.0, TAU, 24, Color(0.68, 0.44, 1.0, 0.80), 1.8, true)
		draw_arc(pos, 11.5, 0.0, TAU, 18, Color(0.36, 0.92, 1.0, 0.65), 1.3, true)
		var sw := Vector2.RIGHT.rotated(_anim_t * 2.4) * 18.0
		draw_line(pos, pos + sw, Color(0.84, 0.66, 1.0, 0.95), 2.2, true)
		draw_circle(pos, 3.5, Color(0.95, 0.88, 1.0))
	elif ctype == "fabricator_lathe":
		# Articulated dual-rail industrial gantry frame with sliding welding laser head!
		draw_rect(Rect2(pos + Vector2(-24.0, -16.0), Vector2(48.0, 32.0)), Color(0.15, 0.11, 0.22, 0.92))
		draw_line(pos + Vector2(-22.0, -12.0), pos + Vector2(22.0, -12.0), Color(0.74, 0.46, 1.0, 0.82), 3.0)
		draw_line(pos + Vector2(-22.0, 12.0), pos + Vector2(22.0, 12.0), Color(0.74, 0.46, 1.0, 0.82), 3.0)
		var gx_head := sin(_anim_t * 2.2) * 14.0
		draw_line(pos + Vector2(gx_head, -12.0), pos + Vector2(gx_head, 12.0), Color(0.86, 0.72, 1.0, 0.90), 2.5)
		draw_circle(pos + Vector2(gx_head, 0.0), 4.0, Color(1.0, 0.82, 0.34, 0.92))
	elif ctype == "crew_lounge":
		# Cozy warm-amber semicircular seating booth around a glowing circular coffee/strategy table!
		draw_circle(pos, 22.0, Color(1.0, 0.76, 0.34, 0.10))
		draw_arc(pos, 18.0, PI * 0.18, PI * 1.82, 24, Color(0.62, 0.42, 0.22, 0.95), 7.5, true)
		draw_arc(pos, 18.0, PI * 0.22, PI * 1.78, 22, Color(0.92, 0.68, 0.34, 0.82), 2.0, true)
		draw_circle(pos, 8.5, Color(0.16, 0.22, 0.30, 0.95))
		draw_arc(pos, 8.5, 0.0, TAU, 16, Color(0.42, 0.90, 1.0, 0.72), 1.4, true)
	elif ctype == "hydroponics_bay":
		# Lush curved glass bioluminescent terrarium planter with layered emerald canopy & UV glow bar!
		draw_rect(Rect2(pos + Vector2(-25.0, -15.0), Vector2(50.0, 30.0)), Color(0.08, 0.22, 0.16, 0.94))
		draw_rect(Rect2(pos + Vector2(-25.0, -15.0), Vector2(50.0, 30.0)), Color(0.36, 0.96, 0.66, 0.78), false, 1.8)
		for p_off in [Vector2(-12.0, -2.0), Vector2(0.0, 2.0), Vector2(12.0, -2.0), Vector2(-6.0, 5.0), Vector2(7.0, 4.0)]:
			draw_circle(pos + p_off, 7.2, Color(0.16, 0.68, 0.38, 0.88))
			draw_circle(pos + p_off + Vector2(-1.5, -1.5), 3.4, Color(0.48, 1.0, 0.68, 0.82))
		draw_line(pos + Vector2(-21.0, -11.0), pos + Vector2(21.0, -11.0), Color(0.75, 0.96, 1.0, 0.62 + pulse * 0.25), 1.8)
	else:
		draw_circle(pos, 16.0, col.darkened(0.55))
		draw_arc(pos, 16.0, 0.0, TAU, 20, col, 2.0, true)

	if font != null and is_near:
		_queue_label(pos + Vector2(-56.0, 32.0), "%s [%s]" % [String(csp.get("tag", ctype.to_upper())), InputBindings.hint("E", "A")], HORIZONTAL_ALIGNMENT_CENTER, 112.0, 10, col)


func _draw_terminal(tm: Dictionary) -> void:
	var pos: Vector2 = tm["pos"]
	var tkind := String(tm["kind"])
	var rtype := String(tm.get("room_type", ""))
	var is_air := (tkind == "airlock")
	var col := TerminalUI.ACCENT_AMBER if is_air else TerminalUI.ACCENT_CYAN
	var tag := "▲ AIRLOCK"
	if not is_air:
		if tkind == "overview":
			tag = "❖ COMMAND"
			col = TerminalUI.ACCENT_CYAN
		elif rtype == "trade_promenade":
			tag = "¤ TRADE LAB"
			col = TerminalUI.ACCENT_AMBER
		elif rtype == "tactical_ops":
			tag = "⛨ OPS LAB"
			col = TerminalUI.ACCENT_RED
		elif rtype == "quantum_chamber":
			tag = "◎ SCAN LAB"
			col = TerminalUI.ACCENT_VIOLET
		else:
			tag = "⚙ PROD LAB"
			col = TerminalUI.ACCENT_GREEN
	var is_near := (not nearest_terminal.is_empty() and String(nearest_terminal.get("module_id", "")) == String(tm["module_id"]) and String(nearest_terminal.get("terminal_id", "")) == String(tm["terminal_id"]))
	draw_rect(Rect2(pos - Vector2(24.0, 13.0), Vector2(48.0, 26.0)), Color(0.06, 0.10, 0.16, 0.94))
	draw_rect(Rect2(pos - Vector2(24.0, 13.0), Vector2(48.0, 26.0)), col, false, 2.4 if is_near else 1.6)
	draw_rect(Rect2(pos - Vector2(16.0, 6.0), Vector2(32.0, 12.0)), Color(col.r, col.g, col.b, 0.28 + 0.12 * sin(_anim_t * 5.0)))
	var font := ThemeDB.fallback_font
	if font != null:
		_queue_label(pos + Vector2(-56.0, 25.0), tag, HORIZONTAL_ALIGNMENT_CENTER, 112.0, 9, col)


func _draw_minimap() -> void:
	var sz := minimap_ctrl.size
	minimap_ctrl.draw_rect(Rect2(Vector2.ZERO, sz), Color(0.04, 0.07, 0.12, 0.88))
	minimap_ctrl.draw_rect(Rect2(Vector2.ZERO, sz), TerminalUI.BORDER_CYAN, false, 1.4)
	var font := ThemeDB.fallback_font
	if font != null:
		minimap_ctrl.draw_string(font, Vector2(8.0, 14.0), "DECK SCHEMATIC", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, TerminalUI.ACCENT_CYAN)
	if rooms_by_cell.is_empty():
		return

	var min_x := 0
	var max_x := 0
	var min_y := 0
	var max_y := 0
	for c in rooms_by_cell.keys():
		min_x = mini(min_x, c.x)
		max_x = maxi(max_x, c.x)
		min_y = mini(min_y, c.y)
		max_y = maxi(max_y, c.y)
	var span_x := maxi(1, max_x - min_x + 1)
	var span_y := maxi(1, max_y - min_y + 1)
	var cell_px := minf((sz.x - 28.0) / float(span_x), (sz.y - 36.0) / float(span_y))
	cell_px = clampf(cell_px, 8.0, 26.0)
	var mid_cell := Vector2(float(min_x + max_x) * 0.5, float(min_y + max_y) * 0.5)
	var map_center := Vector2(sz.x * 0.5, sz.y * 0.5 + 8.0)

	for c_raw in rooms_by_cell.keys():
		var c: Vector2i = c_raw
		var r: Dictionary = rooms_by_cell[c]
		var p := map_center + (Vector2(float(c.x), float(c.y)) - mid_cell) * cell_px
		var rect := Rect2(p - Vector2(cell_px * 0.44, cell_px * 0.44), Vector2(cell_px * 0.88, cell_px * 0.88))
		var col: Color = r["theme"].get("accent_color", TerminalUI.ACCENT_CYAN)
		if not bool(r["built"]):
			minimap_ctrl.draw_rect(rect, Color(1.0, 0.72, 0.24, 0.28))
			minimap_ctrl.draw_rect(rect, Color(1.0, 0.72, 0.24, 0.75), false, 1.0)
		else:
			var is_cur: bool = (c == current_room_cell)
			minimap_ctrl.draw_rect(rect, Color(col.r, col.g, col.b, 0.48 if is_cur else 0.22))
			minimap_ctrl.draw_rect(rect, Color.WHITE if is_cur else col, false, 1.6 if is_cur else 1.0)

	# Draw active BFS guide path line on Deck Schematic minimap!
	if guide_path_cells.size() >= 2:
		for gi in range(guide_path_cells.size() - 1):
			var ga := map_center + (Vector2(float(guide_path_cells[gi].x), float(guide_path_cells[gi].y)) - mid_cell) * cell_px
			var gb := map_center + (Vector2(float(guide_path_cells[gi + 1].x), float(guide_path_cells[gi + 1].y)) - mid_cell) * cell_px
			minimap_ctrl.draw_line(ga, gb, Color(0.32, 0.96, 1.0, 0.92), 2.2, true)
		var g_end := map_center + (Vector2(float(guide_path_cells[-1].x), float(guide_path_cells[-1].y)) - mid_cell) * cell_px
		minimap_ctrl.draw_arc(g_end, cell_px * 0.48, 0.0, TAU, 16, TerminalUI.ACCENT_AMBER, 1.6, true)

	# Draw local pilot dot + co-op pilot dots on schematic
	var p_norm := astronaut_pos / room_size
	var p_dot := map_center + (p_norm - mid_cell) * cell_px
	minimap_ctrl.draw_circle(p_dot, 3.2, TerminalUI.ACCENT_GREEN)
	for pid in peer_visuals.keys():
		var pv_norm: Vector2 = Vector2(peer_visuals[pid]["pos"]) / room_size
		var pd := map_center + (pv_norm - mid_cell) * cell_px
		minimap_ctrl.draw_circle(pd, 2.8, TerminalUI.ACCENT_CYAN)
