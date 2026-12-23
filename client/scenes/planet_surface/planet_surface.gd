extends Node2D
## Milestone 7.1 — Top-Down Planetary Surface with:
## 1) 1:1 Orbit-to-Surface Sub-Biome Cohesion (`PlanetAppearance`: 20 sub-biomes, terrain glyphs, live weather & quirks)
## 2) Fortified Safe Colony Compound (0..23 x 0..17, 100% preserving saved outposts) + Open Overworld Gates
## 3) Seamless Wild Overworld (52x42 continuous map) with Wild Mineral Outcrops, Ancient Monolith Relic & Exterior Drop-Zone
## 4) Shared 4-Pad Reinforced Landing Apron (Pads A-D, zero co-op ship stacking!) + Animated Touchdown & Launch Ascent!

signal launch_to_orbit()
signal enter_cave(body_index: int)

const PlanetAppearanceScript := preload("res://core/visuals/planet_appearance.gd")
const SurfaceTilesetScript := preload("res://core/visuals/surface_tileset.gd")
const FaunaCombatScript := preload("res://core/combat/fauna_combat.gd")
const ContinentMapScript := preload("res://core/universe/continent_map.gd")
@warning_ignore("shadowed_global_identifier")
const WorldFxHelper := preload("res://core/ui/world_fx_helper.gd")
const OrbitalDescentScript := preload("res://scenes/solar_system/orbital_descent.gd")
const SkiffRendererScript := preload("res://core/art/skiff_renderer.gd")

const TILE_SIZE := 44.0
const DESCENT_DUR := 1.12
const ASCENT_DUR := 0.80

var body_index: int = 1
var body_data: Dictionary = {}
var biome_def: Dictionary = {}
var appearance: Dictionary = {}
var surface_map: Dictionary = {}
var continent_map = null # ContinentMap (256x192 lazy 16x16 chunk streamer!)
var tileset_pack: Dictionary = {}
var wild_props: Array[Dictionary] = []
var combat = null # FaunaCombat instance

var astronaut_pos: Vector2 = Vector2.ZERO
var astronaut_tex: ImageTexture
var skiff_tex: ImageTexture
var ship_tex: ImageTexture
var peer_ship_textures: Dictionary = {}

# Milestone 9.2 / Track B — Physicalized Surface Hover-Skiff ([V]), Saddlebag, Flora & Continent Map ([M])
var in_skiff: bool = false # True when actively steering at the Zephyr Chase Bow Helm
var on_skiff_deck: bool = false # True when physically standing/walking on the Zephyr Chase deck (even while coasting!)
var skiff_deployed: bool = false
var skiff_world_pos: Vector2 = Vector2.ZERO
var skiff_local_offset: Vector2 = Vector2(22.0, 0.0) # Astronaut position in skiff-local coordinates
var skiff_vel: Vector2 = Vector2.ZERO
var skiff_angle: float = 0.0
var skiff_wake_timer: float = 0.0
var skiff_boost_active: bool = false
var active_lz_code: String = "LZ-01"
var active_lz_name: String = "Colony Compound"
var continent_map_open: bool = false
var ground_fab_panel_open: bool = false
var ground_fab_panel: PanelContainer = null
var ground_fab_hold_label: Label = null
var ground_fab_list: VBoxContainer = null
var _near_ground_fab: bool = false
var _near_fob_pad_tile: Vector2i = Vector2i(-999, -999)
var continent_map_panel: PanelContainer = null
var continent_map_canvas: Control = null
var btn_skiff: Button = null
var btn_continent_map: Button = null
var _near_cave_dict: Dictionary = {}
var _near_relic_dict: Dictionary = {}
var _near_tower_dict: Dictionary = {}
var _near_wreck_dict: Dictionary = {}
var _active_minable_node: Dictionary = {}
var _last_macro_key: String = ""
var _last_region_label: String = ""
var _fauna_seed: int = 0
var _continent_map_title: Label = null
var _flora_textures: Array[ImageTexture] = []
var region_banner_panel: PanelContainer = null
var region_banner_label: Label = null
var region_banner_timer: float = 0.0
var has_custom_waypoint: bool = false
var custom_waypoint_tile: Vector2i = Vector2i.ZERO

# 4-Pad Co-op Landing & Animated Touchdown / Ascent State
var assigned_pad_index: int = 0
var assigned_pad_tile: Vector2i = Vector2i(11, 9)
var ship_anim_phase: String = "" # "", "descending", "ascending"
var ship_anim_t: float = 0.0
var shake_strength: float = 0.0

var selected_building: String = "" # Empty = explore mode, or key from GameCatalog.BUILDINGS
var surface_build_mode: bool = false
var demolish_mode: bool = false
var outposts_by_tile: Dictionary = {} # Vector2i -> Dictionary
var hover_tile: Vector2i = Vector2i(-1, -1)
var gamepad_aim_dir: Vector2 = Vector2.RIGHT
var gamepad_build_cursor: Vector2 = Vector2.ZERO
var terminal_tile: Vector2i = Vector2i(10, 9)
var collecting_in_flight: bool = false

# Wild Overworld Mining & Rock-Drill Wall Tear-Down
var mining_surface_idx: int = -1
var is_mining_surface: bool = false
var dock_mining_held: bool = false
var drill_target_tile: Vector2i = Vector2i(-999, -999)
var drill_progress: float = 0.0
var is_drilling_wall: bool = false

var toast_text: String = ""
var toast_timer: float = 0.0
var fx_bursts: Array[Dictionary] = []
var weather_particles: Array[Dictionary] = []
var _hud_timer: float = 0.0
var _tile_win_buf: PackedInt32Array = PackedInt32Array()
var _weather_active: bool = true
var _last_primary_sig: String = ""
var _cached_stats: Dictionary = {}
var _anim_t: float = 0.0

@onready var camera: Camera2D = $Camera2D
@onready var weather_overlay: Control = $HUD/WeatherOverlay
@onready var top_panel: PanelContainer = $HUD/TopPanel
@onready var bottom_panel: PanelContainer = $HUD/BottomPanel
@onready var action_dock_panel: PanelContainer = $HUD/ActionDockPanel
@onready var dock_row: HFlowContainer = $HUD/ActionDockPanel/DockRow
@onready var info_label: Label = $HUD/TopPanel/Margin/InfoLabel
@onready var prompt_label: Label = $HUD/BottomPanel/Margin/PromptLabel
@onready var minimap_ctrl: Control = $HUD/MiniMapControl

var btn_primary: Button
var btn_mine: Button
var btn_collect: Button
var btn_weapon: Button
var btn_scan: Button
var btn_build_mode: Button
var btn_salvage: Button
var btn_build_done: Button
var build_buttons: Dictionary = {} # building_key -> Button
var _last_weapon_sig: String = ""


func sync_location_state_to_universe() -> void:
	UniverseState.saved_scene_mode = "surface"
	UniverseState.landed_body_index = body_index
	UniverseState.saved_orbit_body_index = body_index
	UniverseState.saved_astronaut_valid = true
	UniverseState.saved_astronaut_pos = astronaut_pos
	UniverseState.saved_skiff_planet_key = "%d,%d,%d" % [UniverseState.current_gx, UniverseState.current_gy, body_index]
	UniverseState.saved_skiff_deployed = skiff_deployed
	UniverseState.saved_skiff_pos = skiff_world_pos
	UniverseState.saved_skiff_angle = skiff_angle


func _ready() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	InputBindings.ensure_registered()
	astronaut_tex = PixelSprites.make_astronaut_texture()
	skiff_tex = SurfaceTilesetScript.build_hover_skiff_texture()
	ship_tex = PixelSprites.make_ship_texture_for_class(UniverseState.active_ship_class)
	for cls_k in GameCatalog.SHIP_ORDER:
		peer_ship_textures[cls_k] = PixelSprites.make_ship_texture_for_class(cls_k)

	TerminalUI.style_panel(top_panel, TerminalUI.BORDER_CYAN)
	TerminalUI.style_panel(bottom_panel, TerminalUI.ACCENT_AMBER, TerminalUI.BG_ELEVATED)
	TerminalUI.style_panel(action_dock_panel, TerminalUI.BORDER_CYAN)
	info_label.add_theme_font_size_override("font_size", 11)
	prompt_label.add_theme_font_size_override("font_size", 12)
	_build_action_dock()

	weather_overlay.draw.connect(_draw_weather_overlay)
	minimap_ctrl.draw.connect(_draw_minimap)
	minimap_ctrl.gui_input.connect(func(ev: InputEvent) -> void:
		if ev is InputEventMouseButton and (ev as InputEventMouseButton).pressed and (ev as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
			_set_continent_map_open(not continent_map_open)
	)
	_build_continent_map_overlay()
	_build_ground_fab_panel()
	UniverseState.system_delta_updated.connect(_on_delta_updated)
	NetworkClient.room_event_received.connect(_on_room_event_received)
	NetworkClient.room_snapshot_drilled.connect(_on_room_snapshot_drilled)
	combat = FaunaCombatScript.new()
	setup_surface(UniverseState.landed_body_index)
	UniverseState.record_charter_step("land_planet")


func _exit_tree() -> void:
	SynthAudio.stop_loops()
	if UniverseState.system_delta_updated.is_connected(_on_delta_updated):
		UniverseState.system_delta_updated.disconnect(_on_delta_updated)
	if NetworkClient.room_event_received.is_connected(_on_room_event_received):
		NetworkClient.room_event_received.disconnect(_on_room_event_received)
	if NetworkClient.room_snapshot_drilled.is_connected(_on_room_snapshot_drilled):
		NetworkClient.room_snapshot_drilled.disconnect(_on_room_snapshot_drilled)


func _on_room_snapshot_drilled(drilled_tiles: Array) -> void:
	if surface_map.is_empty():
		return
	for raw_k in drilled_tiles:
		var parts := String(raw_k).split(",")
		if parts.size() == 2:
			_apply_drilled_tile(Vector2i(int(parts[0]), int(parts[1])), false)


func _on_room_event_received(event_type: String, data: Dictionary) -> void:
	if event_type == "drill_tile":
		_apply_drilled_tile(Vector2i(int(data.get("tx", -999)), int(data.get("ty", -999))), false)
		return
	if combat == null:
		return
	if event_type == "blaster_shot":
		combat.spawn_remote_blaster_fx(data, astronaut_pos, _spawn_fx)
	elif event_type == "fauna_hit":
		combat.apply_remote_fauna_hit(data, _spawn_fx, func(cr: Dictionary, loot_txt: String) -> void:
			_show_toast("DEFEATED %s — %s" % [String(cr["name"]).to_upper(), loot_txt])
			minimap_ctrl.queue_redraw()
		)
	elif event_type == "fauna_kill":
		combat.apply_remote_fauna_kill(data, _spawn_fx)
		minimap_ctrl.queue_redraw()
	elif event_type == "fauna_shot":
		combat.spawn_remote_fauna_shot(data, _spawn_fx)
	elif event_type == "turret_shot":
		combat.spawn_remote_turret_fx(data, astronaut_pos, _spawn_fx)
	elif event_type == "fauna_sync":
		combat.apply_remote_fauna_sync(data)


func _build_action_dock() -> void:
	btn_primary = Button.new()
	btn_primary.visible = false
	btn_primary.pressed.connect(_try_interact)
	TerminalUI.style_pill_button(btn_primary, TerminalUI.ACCENT_GREEN, true)
	dock_row.add_child(btn_primary)

	btn_mine = Button.new()
	btn_mine.visible = false
	btn_mine.text = "⛏ MINE [F]"
	btn_mine.button_down.connect(func() -> void: dock_mining_held = true)
	btn_mine.button_up.connect(func() -> void: dock_mining_held = false)
	TerminalUI.style_pill_button(btn_mine, TerminalUI.ACCENT_AMBER, true)
	dock_row.add_child(btn_mine)

	btn_collect = Button.new()
	btn_collect.visible = false
	btn_collect.text = "✦ COLLECT [C]"
	btn_collect.pressed.connect(_try_collect_outpost)
	TerminalUI.style_pill_button(btn_collect, TerminalUI.ACCENT_AMBER, true)
	dock_row.add_child(btn_collect)

	btn_weapon = Button.new()
	btn_weapon.text = "⚡ BLASTER [Q]"
	btn_weapon.tooltip_text = "Left-Click / [Space] to Fire • Click or [Q] to switch Pulse Blaster / Arc Scatter"
	btn_weapon.pressed.connect(_toggle_weapon_mode)
	TerminalUI.style_pill_button(btn_weapon, TerminalUI.ACCENT_CYAN, true)
	dock_row.add_child(btn_weapon)

	btn_scan = Button.new()
	btn_scan.focus_mode = Control.FOCUS_NONE
	btn_scan.text = "◎ BIO-SCAN [R]"
	btn_scan.tooltip_text = "Bio-Scan Sonar Pulse — reveals wild fauna & awards +25 Cr per new species"
	btn_scan.pressed.connect(_trigger_bio_scan)
	TerminalUI.style_pill_button(btn_scan, TerminalUI.ACCENT_GREEN, false)
	dock_row.add_child(btn_scan)

	btn_skiff = Button.new()
	btn_skiff.focus_mode = Control.FOCUS_NONE
	btn_skiff.text = "⚡ SKIFF [V]"
	btn_skiff.tooltip_text = "Deploy / Stow Surface Hover-Skiff for fast planetary continent traversal [V]"
	btn_skiff.pressed.connect(_toggle_hover_skiff)
	TerminalUI.style_pill_button(btn_skiff, TerminalUI.ACCENT_CYAN, false)
	dock_row.add_child(btn_skiff)

	btn_continent_map = Button.new()
	btn_continent_map.focus_mode = Control.FOCUS_NONE
	btn_continent_map.text = "🗺 CONTINENT [M]"
	btn_continent_map.tooltip_text = "Open Full 256×192 Continent Tactical Map (Landing Zones, Wild FOBs, Caves & Wreck Lairs) [M]"
	btn_continent_map.pressed.connect(func() -> void: _set_continent_map_open(not continent_map_open))
	TerminalUI.style_pill_button(btn_continent_map, TerminalUI.ACCENT_VIOLET, false)
	dock_row.add_child(btn_continent_map)

	btn_build_mode = Button.new()
	btn_build_mode.focus_mode = Control.FOCUS_NONE
	btn_build_mode.text = "🔨 BUILD MODE [B]"
	btn_build_mode.tooltip_text = "Open Colony Outpost Build Mode (Solar Array, Extractor, Refinery, Silo, Relay, Shield Dome, Turret)"
	btn_build_mode.pressed.connect(func() -> void: _set_surface_build_mode(not surface_build_mode))
	TerminalUI.style_pill_button(btn_build_mode, TerminalUI.ACCENT_AMBER, true)
	dock_row.add_child(btn_build_mode)

	for bkey in GameCatalog.BUILDING_ORDER:
		var bdef: Dictionary = GameCatalog.BUILDINGS[bkey]
		var btn := Button.new()
		btn.focus_mode = Control.FOCUS_NONE
		btn.visible = false
		btn.text = "[%s] %s" % [String(bdef["hotkey"]), String(bdef["name"]).to_upper()]
		btn.tooltip_text = "%s (Fe:%d Ti:%d Cry:%d) — %s" % [
			String(bdef["name"]),
			int(bdef["cost_iron"]),
			int(bdef["cost_titanium"]),
			int(bdef["cost_crystal"]),
			String(bdef["desc"]),
		]
		btn.pressed.connect(func() -> void: _select_building_mode(bkey))
		TerminalUI.style_pill_button(btn, bdef["color"], false)
		dock_row.add_child(btn)
		build_buttons[bkey] = btn

	btn_salvage = Button.new()
	btn_salvage.focus_mode = Control.FOCUS_NONE
	btn_salvage.visible = false
	btn_salvage.text = "[X] SALVAGE"
	btn_salvage.tooltip_text = "Demolish any outpost module for 50% ore refund (or Right-Click)"
	btn_salvage.pressed.connect(_toggle_salvage_mode)
	TerminalUI.style_pill_button(btn_salvage, TerminalUI.ACCENT_RED, false)
	dock_row.add_child(btn_salvage)

	btn_build_done = Button.new()
	btn_build_done.focus_mode = Control.FOCUS_NONE
	btn_build_done.visible = false
	btn_build_done.text = "← DONE BUILDING [B / ESC]"
	btn_build_done.pressed.connect(func() -> void: _set_surface_build_mode(false))
	TerminalUI.style_pill_button(btn_build_done, TerminalUI.ACCENT_GREEN, true)
	dock_row.add_child(btn_build_done)


func is_modal_open() -> bool:
	return continent_map_open or ground_fab_panel_open


func should_rstick_drive_mouse() -> bool:
	return continent_map_open or ground_fab_panel_open


func _set_surface_build_mode(enabled: bool) -> void:
	surface_build_mode = enabled
	if enabled:
		gamepad_build_cursor = astronaut_pos + gamepad_aim_dir * TILE_SIZE
		if selected_building == "" and not demolish_mode and not GameCatalog.BUILDING_ORDER.is_empty():
			selected_building = GameCatalog.BUILDING_ORDER[0]
	else:
		selected_building = ""
		demolish_mode = false
	SynthAudio.play("ui_click", -8.0)
	_refresh_build_button_styles()


func _cycle_surface_building(dir: int) -> void:
	var order: Array = GameCatalog.BUILDING_ORDER
	if order.is_empty():
		return
	surface_build_mode = true
	demolish_mode = false
	var idx := order.find(selected_building)
	var nxt := 0 if idx < 0 else posmod(idx + dir, order.size())
	selected_building = String(order[nxt])
	SynthAudio.play("ui_click", -8.0)
	_refresh_build_button_styles()


func _select_building_mode(bkey: String) -> void:
	surface_build_mode = true
	demolish_mode = false
	selected_building = "" if selected_building == bkey else bkey
	_refresh_build_button_styles()


func _toggle_salvage_mode() -> void:
	surface_build_mode = true
	selected_building = ""
	demolish_mode = not demolish_mode
	_refresh_build_button_styles()


func _toggle_weapon_mode() -> void:
	if combat == null:
		return
	surface_build_mode = false
	selected_building = ""
	demolish_mode = false
	_refresh_build_button_styles()
	combat.toggle_weapon()
	var wd: Dictionary = combat.get_weapon_def()
	SynthAudio.play("ui_click", -7.0)
	_show_toast("EQUIPPED %s — [LMB / SPACE] FIRE" % String(wd["name"]).to_upper())


func _trigger_bio_scan() -> void:
	if combat == null or ship_anim_phase != "":
		return
	var res: Dictionary = combat.trigger_bio_scan(astronaut_pos, _spawn_fx)
	if not bool(res.get("ok", false)):
		return
	var bonus := int(res.get("bonus_credits", 0))
	var det := int(res.get("detected", 0))
	var new_sp: Array = res.get("new_species", [])
	if bonus > 0:
		_show_toast("◎ BIO-SCAN: CATALOGED %s (+%d Cr!)" % [", ".join(new_sp).to_upper(), bonus])
	else:
		_show_toast("◎ BIO-SCAN PULSE: %d WILD FAUNA SIGNATURES IN RANGE" % det)
	minimap_ctrl.queue_redraw()


func _fire_active_weapon(aim_world: Vector2) -> void:
	if combat == null or ship_anim_phase != "":
		return
	combat.fire_player_weapon(astronaut_pos, aim_world, _spawn_fx)


func _refresh_build_button_styles() -> void:
	for bkey in build_buttons.keys():
		var btn: Button = build_buttons[bkey]
		btn.visible = surface_build_mode
		var bdef: Dictionary = GameCatalog.BUILDINGS[bkey]
		TerminalUI.style_pill_button(btn, bdef["color"], selected_building == bkey)
	btn_salvage.visible = surface_build_mode
	btn_build_done.visible = surface_build_mode
	TerminalUI.style_pill_button(btn_salvage, TerminalUI.ACCENT_RED, demolish_mode)
	if btn_build_mode != null:
		btn_build_mode.visible = not surface_build_mode
	if btn_weapon != null:
		btn_weapon.visible = not surface_build_mode
	if btn_scan != null:
		btn_scan.visible = not surface_build_mode
	if bottom_panel != null:
		bottom_panel.offset_top = -132.0 if surface_build_mode else -96.0
		bottom_panel.offset_bottom = -98.0 if surface_build_mode else -62.0
	if not _cached_stats.is_empty():
		_update_hud(_cached_stats)


func _init_weather_particles() -> void:
	weather_particles.clear()
	var wtype := String(appearance.get("weather", "clear"))
	if wtype == "clear":
		return
	var count := 68 if (wtype == "dust_storm" or wtype == "snow") else (48 if wtype == "smog" else 42)
	var rng := RandomNumberGenerator.new()
	rng.seed = 71001 + body_index * 97
	for _i in range(count):
		weather_particles.append({
			"x": rng.randf_range(0.0, 1.0),
			"y": rng.randf_range(0.0, 1.0),
			"spd": rng.randf_range(0.45, 1.35),
			"sz": rng.randf_range(1.6, 5.5) if wtype != "smog" else rng.randf_range(26.0, 68.0),
			"a": rng.randf_range(0.18, 0.72) if wtype != "smog" else rng.randf_range(0.05, 0.14),
			"phase": rng.randf_range(0.0, TAU),
		})


func _pick_assigned_pad_index() -> int:
	# Deterministic slot spreading so co-op pilots land cleanly on Pads A-D with zero ship stacking!
	var pads: Array = surface_map.get("pad_tiles", [Vector2i(11, 9)])
	var pad_count := maxi(1, pads.size())
	var peer_cnt := NetworkClient.room_peers.size()
	if peer_cnt <= 0:
		return 0
	var used: Dictionary = {}
	for pid in NetworkClient.room_peers.keys():
		var pi := absi(hash(String(pid))) % pad_count
		used[pi] = true
	var my_pref := absi(hash(UniverseState.session_id)) % pad_count
	if not used.has(my_pref):
		return my_pref
	for i in range(pad_count):
		if not used.has(i):
			return i
	return my_pref


func setup_surface(p_body_index: int) -> void:
	var bodies: Array = UniverseState.current_system_data.get("bodies", [])
	body_index = clampi(p_body_index, 1, maxi(1, bodies.size() - 1))
	body_data = bodies[body_index]
	var biome_key := String(body_data["biome"])
	biome_def = GameCatalog.BIOMES.get(biome_key, GameCatalog.BIOMES["rocky"])
	appearance = PlanetAppearanceScript.get_body_appearance(
		UniverseState.universe_seed,
		UniverseState.current_gx,
		UniverseState.current_gy,
		body_index,
		biome_key
	)
	var b_rad := float(body_data.get("radius", 120.0))
	var b_moon := int(body_data.get("parent_index", 0)) > 0
	continent_map = ContinentMapScript.build_for_planet(
		UniverseState.universe_seed,
		UniverseState.current_gx,
		UniverseState.current_gy,
		body_index,
		biome_key,
		b_rad,
		b_moon
	)
	# Re-apply persisted drilled rock tiles so player-breached tunnels stay open across visits!
	for raw_dt in UniverseState.get_drilled_surface_tiles(UniverseState.current_gx, UniverseState.current_gy, body_index):
		var dt_parts := String(raw_dt).split(",")
		if dt_parts.size() == 2:
			var dtc := Vector2i(int(dt_parts[0]), int(dt_parts[1]))
			continent_map.set_tile(dtc, 0 if continent_map.safe_rect.has_point(dtc) else 6)
	surface_map = {
		"width": 24,
		"height": 18,
		"min_x": 0,
		"max_x": continent_map.map_w - 1,
		"min_y": 0,
		"max_y": continent_map.map_h - 1,
		"safe_rect": continent_map.safe_rect,
		"pad_tile": continent_map.pad_tile,
		"pad_tiles": continent_map.pad_tiles,
		"gate_tiles": continent_map.gate_tiles,
		"cave_tile": continent_map.cave_tile,
		"drop_zone_tile": continent_map.drop_zone_tile,
	}
	var ts_seed := UniverseGenerator.hash_coords(
		UniverseState.universe_seed,
		UniverseState.current_gx,
		UniverseState.current_gy,
		81000 + body_index * 71
	)
	_fauna_seed = ts_seed
	tileset_pack = SurfaceTilesetScript.build_biome_pack(appearance, ts_seed)
	var _weather_str := String(appearance.get("weather", "clear"))
	_weather_active = (_weather_str != "clear" or float(appearance.get("haze", 0.0)) > 0.01)
	weather_overlay.queue_redraw()
	_populate_wild_props(ts_seed)

	# Restore already-mined outcrops, scanned relics, signal towers & salvaged wreck lairs for this planet
	var ow_prefix := "surf_%d_%d_%d_" % [UniverseState.current_gx, UniverseState.current_gy, body_index]
	for mk in UniverseState.mined_cave_nodes.keys():
		var mks := String(mk)
		if mks.begins_with(ow_prefix):
			var rid := mks.substr(ow_prefix.length())
			continent_map.mark_node_mined(rid)
			continent_map.mark_poi_claimed(rid)

	_sync_outposts_from_state()
	# Resolve chosen Orbital Landing Zone (LZ-01..LZ-05 or Player-Built Wild FOB Pad!)
	var all_lzs: Array = continent_map.get_all_landing_zones_with_fobs(UniverseState.get_body_outposts(UniverseState.current_gx, UniverseState.current_gy, body_index))
	var chosen_lz: Dictionary = all_lzs[0]
	var want_lz := UniverseState.selected_landing_zone_id
	var is_wild_drop := false
	if want_lz.begins_with("wild:"):
		var lon_deg: int = clampi(int(want_lz.substr(5)), 0, 359)
		var mw: int = maxi(1, int(continent_map.map_w))
		var mh: int = maxi(1, int(continent_map.map_h))
		var wx: int = int(roundf((float(lon_deg) / 360.0) * float(mw))) % mw
		var wy: int = floori(float(mh) * 0.5)
		var wtile: Vector2i = continent_map.wrap_tile(Vector2i(wx, wy))
		# Nudge to nearest walkable open ground tile so wild touchdown never spawns inside a cliff!
		for rad in range(0, 14):
			var found_open := false
			for dy in range(-rad, rad + 1):
				for dx in range(-rad, rad + 1):
					if rad > 0 and absi(dx) != rad and absi(dy) != rad:
						continue
					var cand: Vector2i = continent_map.wrap_tile(Vector2i(wx + dx, wy + dy))
					var tv: int = _get_world_tile(cand)
					if tv != 1 and tv != 5:
						wtile = cand
						found_open = true
						break
				if found_open:
					break
			if found_open:
				break
		chosen_lz = {
			"id": want_lz,
			"code": "WILD %03d°" % lon_deg,
			"name": "Uncharted Equatorial Touchdown",
			"tile": wtile,
			"pads": [wtile],
		}
		is_wild_drop = true
	else:
		for lz in all_lzs:
			if String(lz["id"]) == want_lz:
				chosen_lz = lz
				break
	active_lz_code = String(chosen_lz.get("code", "LZ-01"))
	active_lz_name = String(chosen_lz.get("name", "Colony Compound"))
	if is_wild_drop:
		UniverseState.notify("WILD VERLET TOUCHDOWN AT %s!" % active_lz_code)
	assigned_pad_index = _pick_assigned_pad_index()
	var lz_pads: Array = chosen_lz.get("pads", [chosen_lz["tile"]])
	assigned_pad_tile = continent_map.wrap_tile(lz_pads[clampi(assigned_pad_index, 0, lz_pads.size() - 1)])
	terminal_tile = Vector2i(10, 9)
	in_skiff = false
	on_skiff_deck = false
	skiff_deployed = false
	skiff_world_pos = _tile_center(assigned_pad_tile) + Vector2(36.0, 22.0)
	skiff_local_offset = Vector2(22.0, 0.0)
	skiff_vel = Vector2.ZERO
	skiff_boost_active = false
	has_custom_waypoint = false
	_last_macro_key = ""
	_last_region_label = ""
	_build_biome_flora_textures()
	_build_region_banner()
	_set_continent_map_open(false)
	UniverseState.skiff_deployed_surface = false
	UniverseState.skiff_accessible_now = true
	UniverseState.skiff_near_ship_pad = true

	var from_cave := UniverseState.surface_spawn_from_cave
	var restore_saved := UniverseState.restore_surface_saved_pos
	UniverseState.surface_spawn_from_cave = false
	UniverseState.restore_surface_saved_pos = false
	var cur_p_key := "%d,%d,%d" % [UniverseState.current_gx, UniverseState.current_gy, body_index]
	if (from_cave or restore_saved) and UniverseState.saved_skiff_deployed and UniverseState.saved_skiff_planet_key == cur_p_key:
		skiff_deployed = true
		skiff_world_pos = continent_map.wrap_world_pos(UniverseState.saved_skiff_pos, TILE_SIZE) if continent_map != null else UniverseState.saved_skiff_pos
		skiff_angle = UniverseState.saved_skiff_angle
		UniverseState.skiff_deployed_surface = true
	if restore_saved and UniverseState.saved_astronaut_valid:
		var cand_pos: Vector2 = continent_map.wrap_world_pos(UniverseState.saved_astronaut_pos, TILE_SIZE)
		var ct := _world_to_tile(cand_pos)
		var ctv := _get_world_tile(ct)
		if ctv != 1 and ctv != 5:
			astronaut_pos = cand_pos
		else:
			astronaut_pos = _tile_center(assigned_pad_tile) + Vector2(0.0, TILE_SIZE * 0.65)
		camera.position = astronaut_pos
		ship_anim_phase = ""
		ship_anim_t = 1.0
	elif from_cave:
		var ret_t: Vector2i = UniverseState.active_cave_return_tile
		if ret_t == Vector2i(-1, -1):
			ret_t = continent_map.cave_tile
		astronaut_pos = _tile_center(continent_map.wrap_tile(ret_t)) + Vector2(0.0, TILE_SIZE * 0.90)
		camera.position = astronaut_pos
		ship_anim_phase = ""
		ship_anim_t = 1.0
	else:
		astronaut_pos = _tile_center(assigned_pad_tile) + Vector2(0.0, TILE_SIZE * 0.65)
		camera.position = _tile_center(assigned_pad_tile)
		if DisplayServer.get_name() != "headless":
			ship_anim_phase = "descending"
			ship_anim_t = 0.0
			SynthAudio.play("supercruise_drop", -7.0, 0.85)
		else:
			ship_anim_phase = ""
			ship_anim_t = 1.0
	# Chart landing Macro-Sector silently & stream active regional fauna around landing spot!
	var start_mc: Vector2i = continent_map.macro_coord_for_tile(_world_to_tile(astronaut_pos))
	_last_macro_key = continent_map.macro_key(start_mc)
	UniverseState.chart_planet_sector(UniverseState.current_gx, UniverseState.current_gy, body_index, _last_macro_key, 0)
	if combat != null:
		combat.reset_suit()
		combat.reset_fauna_stream()
		combat.fauna_sprites = SurfaceTilesetScript.build_fauna_sprites(appearance)
		combat.sync_continent_fauna_around(continent_map, astronaut_pos, biome_key, TILE_SIZE, _fauna_seed)
	sync_location_state_to_universe()

	_init_weather_particles()
	_sync_outposts_from_state()
	_cached_stats = UniverseState.compute_outpost_yield(UniverseState.current_gx, UniverseState.current_gy, body_index)

	NetworkClient.send_presence(UniverseState.current_gx, UniverseState.current_gy, "surface")
	NetworkClient.join_room("surface:%d,%d:%d" % [UniverseState.current_gx, UniverseState.current_gy, body_index], {
		"x": astronaut_pos.x,
		"y": astronaut_pos.y,
		"vx": 0.0,
		"vy": 0.0,
		"ship_class": UniverseState.active_ship_class,
	})
	NetworkClient.fetch_system(UniverseState.current_gx, UniverseState.current_gy)
	if restore_saved:
		_show_toast("RESUMED EXPEDITION ON %s — %s" % [String(body_data["name"]).to_upper(), String(appearance["sub_name"]).to_upper()])
	elif from_cave:
		_show_toast("EMERGED FROM SEISMIC CAVERN ONTO %s" % String(body_data["name"]).to_upper())
	else:
		_show_toast("TOUCHDOWN ON %s — %s (%s)" % [
			String(body_data["name"]).to_upper(),
			String(appearance["sub_name"]).to_upper(),
			String(appearance["quirk"]).to_upper(),
		])
	_update_hud(_cached_stats)
	minimap_ctrl.queue_redraw()


func _on_delta_updated(gx: int, gy: int) -> void:
	if gx == UniverseState.current_gx and gy == UniverseState.current_gy:
		_sync_outposts_from_state()


func _sync_outposts_from_state() -> void:
	outposts_by_tile.clear()
	var delta := UniverseState.get_system_delta(UniverseState.current_gx, UniverseState.current_gy)
	for o in delta.get("outposts", []):
		if int(o.get("body_index", -1)) == body_index:
			var t := Vector2i(int(o.get("tile_x", 0)), int(o.get("tile_y", 0)))
			outposts_by_tile[t] = o
	minimap_ctrl.queue_redraw()
	queue_redraw()


func _tile_center(t: Vector2i) -> Vector2:
	return Vector2((float(t.x) + 0.5) * TILE_SIZE, (float(t.y) + 0.5) * TILE_SIZE)


func _world_to_tile(p: Vector2) -> Vector2i:
	return Vector2i(int(floor(p.x / TILE_SIZE)), int(floor(p.y / TILE_SIZE)))


func _wrap_world_pos_near(world_pos: Vector2, ref_pos: Vector2) -> Vector2:
	if continent_map == null:
		return world_pos
	var pw := float(continent_map.map_w) * TILE_SIZE
	var ph := float(continent_map.map_h) * TILE_SIZE
	var dx := world_pos.x - ref_pos.x
	var dy := world_pos.y - ref_pos.y
	if dx > pw * 0.5:
		dx -= pw
	elif dx < -pw * 0.5:
		dx += pw
	if dy > ph * 0.5:
		dy -= ph
	elif dy < -ph * 0.5:
		dy += ph
	return Vector2(ref_pos.x + dx, ref_pos.y + dy)


func _get_world_tile(t: Vector2i) -> int:
	if continent_map != null:
		return continent_map.get_tile(t)
	var wt: Dictionary = surface_map.get("world_tiles", {})
	return int(wt.get(t, 1))


func _is_in_safe_zone(t: Vector2i) -> bool:
	var sr: Rect2i = surface_map.get("safe_rect", Rect2i(0, 0, 24, 18))
	return sr.has_point(t)


func _populate_wild_props(ts_seed: int) -> void:
	wild_props.clear()
	if surface_map.is_empty():
		return
	var blocked: Dictionary = {}
	var cave_t: Vector2i = surface_map.get("cave_tile", Vector2i(16, 4))
	blocked[cave_t] = true
	blocked[cave_t + Vector2i(0, 1)] = true
	blocked[terminal_tile] = true
	for pt in surface_map.get("pad_tiles", []):
		blocked[pt] = true
	for sn in surface_map.get("surface_nodes", []):
		blocked[sn["tile"]] = true
	var relic: Dictionary = surface_map.get("overworld_relic", {})
	if not relic.is_empty():
		blocked[relic["tile"]] = true
	var drop_t: Vector2i = surface_map.get("drop_zone_tile", Vector2i(-999, -999))
	blocked[drop_t] = true

	# Place twin weathered ruin pillars flanking the Seismic Cave Archway (iconic 3/4 dungeon entrance!)
	for dx in [-1, 1]:
		var pt := cave_t + Vector2i(dx, 1)
		var tv := _get_world_tile(pt)
		if (tv == 0 or tv == 6) and not blocked.has(pt):
			blocked[pt] = true
			wild_props.append({
				"tile": pt,
				"pos": _tile_center(pt) + Vector2(float(dx) * -4.0, -4.0),
				"prop_idx": 3, # ruin pillar
				"size": Vector2(40.0, 48.0),
			})

	# Scatter biome-authentic grounded 3/4 props around the Safe Colony collar (outer 256x192 chunks stream props lazily!)
	var min_x: int = maxi(-14, int(surface_map["min_x"]))
	var max_x: int = mini(37, int(surface_map["max_x"]))
	var min_y: int = maxi(-12, int(surface_map["min_y"]))
	var max_y: int = mini(29, int(surface_map["max_y"]))
	var rng := RandomNumberGenerator.new()
	rng.seed = ts_seed ^ 0x5A17C3
	for y in range(min_y + 1, max_y):
		for x in range(min_x + 1, max_x):
			var tc := Vector2i(x, y)
			if _get_world_tile(tc) != 6 or blocked.has(tc):
				continue
			# Leave clear corridors right outside Overworld Gates & around Drop-Zone
			if tc.distance_to(drop_t) < 2.2:
				continue
			var near_gate := false
			for gt in [Vector2i(11, 0), Vector2i(12, 0), Vector2i(23, 8), Vector2i(23, 9)]:
				if tc.distance_to(gt) < 2.4:
					near_gate = true
					break
			if near_gate:
				continue
			# Slightly higher chance of boulders/flora tucking naturally near cliff bases!
			var near_cliff := (_get_world_tile(Vector2i(x, y - 1)) == 1 or _get_world_tile(Vector2i(x - 1, y)) == 1 or _get_world_tile(Vector2i(x + 1, y)) == 1)
			var chance := 0.20 if near_cliff else 0.095
			if rng.randf() >= chance:
				continue
			var roll := rng.randf()
			var pidx := 2 # signature biome flora/feature (shrub, pine, lush tree, crystal spire, magma vent)
			var sz := Vector2(40.0, 44.0)
			if roll < 0.36:
				pidx = 0 # small boulder
				sz = Vector2(36.0, 36.0)
			elif roll < 0.56:
				pidx = 1 # large boulder cluster
				sz = Vector2(44.0, 42.0)
			elif roll > 0.94:
				pidx = 3 # ancient weathered ruin pillar
				sz = Vector2(38.0, 46.0)
			var jitter := Vector2(rng.randf_range(-5.0, 5.0), rng.randf_range(-4.0, 4.0))
			wild_props.append({
				"tile": tc,
				"pos": _tile_center(tc) + jitter,
				"prop_idx": pidx,
				"size": sz,
			})
			# Mark neighbors so props have natural breathing room
			blocked[tc + Vector2i(1, 0)] = true
			blocked[tc + Vector2i(0, 1)] = true

	wild_props.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["pos"].y) < float(b["pos"].y))


func _show_toast(msg: String) -> void:
	toast_text = msg
	toast_timer = 3.8


func _unhandled_input(event: InputEvent) -> void:
	InputBindings.track_input_device(event)
	if InputBindings.global_modal_open or ship_anim_phase != "" or get_viewport().gui_get_focus_owner() is LineEdit:
		return
	if continent_map_open:
		if event.is_action_pressed("ui_back") or event.is_action_pressed("galaxy_map") or (event is InputEventKey and event.pressed and not event.echo and (event as InputEventKey).keycode == KEY_M):
			_set_continent_map_open(false)
		return
	if ground_fab_panel_open:
		if event.is_action_pressed("ui_back"):
			_set_ground_fab_open(false)
		return
	if event.is_action_pressed("galaxy_map") and InputBindings.using_gamepad:
		_set_continent_map_open(true)
		return
	if event.is_action_pressed("recenter_cam") and InputBindings.using_gamepad and not surface_build_mode:
		_toggle_hover_skiff()
		return
	if event.is_action_pressed("salvage_mode"):
		_toggle_salvage_mode()
	elif event.is_action_pressed("ui_back"):
		if surface_build_mode or selected_building != "" or demolish_mode:
			_set_surface_build_mode(false)
	elif event.is_action_pressed("collect_outpost"):
		_try_collect_outpost()
	elif event.is_action_pressed("retro_sas") and not (InputBindings.using_gamepad and event.is_action_pressed("ui_back")):
		_trigger_bio_scan()
	elif InputBindings.using_gamepad and event.is_action_pressed("toggle_supercruise"):
		if surface_build_mode:
			_cycle_surface_building(-1)
		else:
			_trigger_bio_scan()
	elif event.is_action_pressed("weapon_switch"):
		if surface_build_mode and InputBindings.using_gamepad:
			_cycle_surface_building(1)
		else:
			_toggle_weapon_mode()
	elif surface_build_mode and (event.is_action_pressed("cycle_target_prev") or event.is_action_pressed("cycle_target_next")):
		_cycle_surface_building(1 if event.is_action_pressed("cycle_target_next") else -1)
	elif InputBindings.using_gamepad and event.is_action_pressed("hangar"):
		_set_surface_build_mode(not surface_build_mode)
	elif event.is_action_pressed("blink_warp"):
		if not surface_build_mode:
			var aim_pt := (astronaut_pos + gamepad_aim_dir * 140.0) if InputBindings.using_gamepad else get_global_mouse_position()
			_fire_active_weapon(aim_pt)
	elif event.is_action_pressed("interact"):
		if surface_build_mode and InputBindings.using_gamepad:
			if demolish_mode:
				_try_salvage_building(hover_tile)
			elif selected_building != "":
				_try_place_building(hover_tile)
		else:
			_try_interact()
	elif event is InputEventKey and event.pressed and not event.echo:
		var ke := event as InputEventKey
		if ke.keycode == KEY_B:
			_set_surface_build_mode(not surface_build_mode)
			return
		var idx := -1
		match ke.keycode:
			KEY_1: idx = 0
			KEY_2: idx = 1
			KEY_3: idx = 2
			KEY_4: idx = 3
			KEY_5: idx = 4
			KEY_6: idx = 5
			KEY_7: idx = 6
			KEY_8: idx = 7
			KEY_9: idx = 8
			KEY_0: idx = 9
			KEY_V:
				_toggle_hover_skiff()
				return
			KEY_M:
				_set_continent_map_open(not continent_map_open)
				return
		if idx >= 0 and idx < GameCatalog.BUILDING_ORDER.size():
			_select_building_mode(GameCatalog.BUILDING_ORDER[idx])
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed:
			if demolish_mode:
				_try_salvage_building(hover_tile)
			elif selected_building != "":
				_try_place_building(hover_tile)
			else:
				_fire_active_weapon(get_global_mouse_position())
		elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			if surface_build_mode or selected_building != "" or demolish_mode:
				_set_surface_build_mode(false)
			elif outposts_by_tile.has(hover_tile):
				_try_salvage_building(hover_tile)


func _try_interact() -> void:
	if ship_anim_phase != "":
		return
	var pad_pos := _tile_center(assigned_pad_tile)
	var term_pos := _tile_center(terminal_tile)
	var d_pad_e: float = continent_map.wrapped_world_delta(astronaut_pos, pad_pos, TILE_SIZE).length() if continent_map != null else astronaut_pos.distance_to(pad_pos)
	var d_term_e: float = astronaut_pos.distance_to(term_pos)

	if d_term_e < TILE_SIZE * 1.15 and d_term_e < d_pad_e:
		_try_collect_outpost()
		return

	if _near_fob_pad_tile != Vector2i(-999, -999):
		_interact_wild_fob_pad()
		return

	if _is_near_ground_fabricator():
		_try_open_ground_fab()
		return

	# If currently standing/walking on the Zephyr Chase deck, [E] steps off onto terrain (or takes helm if near bow)
	if on_skiff_deck:
		_dismount_skiff_to_terrain()
		return

	# If on foot right next to your parked physical Zephyr Chase Skiff (away from ship), [E] steps right onto the deck!
	if not on_skiff_deck and skiff_deployed:
		var d_sk: float = continent_map.wrapped_world_delta(astronaut_pos, skiff_world_pos, TILE_SIZE).length() if continent_map != null else astronaut_pos.distance_to(skiff_world_pos)
		if d_sk < TILE_SIZE * 2.1 and d_pad_e >= TILE_SIZE * 1.60:
			on_skiff_deck = true
			in_skiff = true
			skiff_local_offset = Vector2(12.0, 0.0)
			astronaut_pos = skiff_world_pos + skiff_local_offset.rotated(skiff_angle)
			SynthAudio.play("supercruise_engage", -8.0, 1.2)
			_spawn_fx(astronaut_pos, Color(0.32, 0.96, 1.0), 10, "☸ AT HELM")
			_show_toast("☸ BOARDED ZEPHYR CHASE — [V] COAST & WALK DECK • [E] DISMOUNT!")
			_update_hud(_cached_stats)
			return

	if d_pad_e < TILE_SIZE * 1.60:
		in_skiff = false
		on_skiff_deck = false
		skiff_deployed = false
		UniverseState.skiff_deployed_surface = false
		UniverseState.saved_skiff_deployed = false
		UniverseState.saved_skiff_planet_key = ""
		var unloaded_sk := UniverseState.unload_skiff_to_ship()
		if unloaded_sk > 0:
			_show_toast("⚡ SKIFF STOWED & UNLOADED +%d ORE INTO SHIP HOLD!" % unloaded_sk)
		_record_liftoff_origin_longitude()
		UniverseState.save_active_ship_vitals()
		SynthAudio.play("planet_liftoff", -4.5)
		if DisplayServer.get_name() == "headless":
			launch_to_orbit.emit()
		else:
			ship_anim_phase = "ascending"
			ship_anim_t = 0.0
			_spawn_fx(pad_pos, appearance.get("weather_color", Color(1.0, 0.8, 0.4)), 18, "▲ LIFTOFF")
		return

	if continent_map != null:
		var near_secs: Array = continent_map.get_nearby_macro_sectors(_world_to_tile(astronaut_pos), 1)
		for sec in near_secs:
			for cv in sec.get("caves", []):
				if continent_map.wrapped_world_delta(astronaut_pos, _tile_center(cv["tile"]), TILE_SIZE).length() < TILE_SIZE * 1.65:
					in_skiff = false
					on_skiff_deck = false
					sync_location_state_to_universe()
					UniverseState.active_cave_dungeon_id = int(cv["dungeon_id"])
					UniverseState.active_cave_return_tile = cv["tile"]
					UniverseState.active_cave_name = String(cv["name"])
					enter_cave.emit(body_index)
					return
			for st in sec.get("signal_towers", []):
				if not bool(st.get("scanned", false)) and continent_map.wrapped_world_delta(astronaut_pos, _tile_center(st["tile"]), TILE_SIZE).length() < TILE_SIZE * 1.85:
					_scan_signal_tower(st)
					return
			for rl in sec.get("relics", []):
				if not bool(rl.get("scanned", false)) and continent_map.wrapped_world_delta(astronaut_pos, _tile_center(rl["tile"]), TILE_SIZE).length() < TILE_SIZE * 1.75:
					_scan_overworld_relic(rl)
					return
		for wl in continent_map.apex_wreck_lairs:
			if not bool(wl.get("salvaged", false)) and continent_map.wrapped_world_delta(astronaut_pos, _tile_center(wl["tile"]), TILE_SIZE).length() < TILE_SIZE * 2.25:
				_salvage_wreck_lair(wl)
				return

	_show_toast("DEPLOY HOVER-SKIFF [V], DEPLOY SURVEY BEACON [9], OR OPEN PLANETARY MAP [M]!")


func _scan_overworld_relic(relic: Dictionary) -> void:
	relic["scanned"] = true
	if continent_map != null:
		continent_map.mark_poi_claimed(String(relic["id"]))
	var ow_prefix := "surf_%d_%d_%d_" % [UniverseState.current_gx, UniverseState.current_gy, body_index]
	UniverseState.mined_cave_nodes[ow_prefix + String(relic["id"])] = true
	var cr := int(relic.get("credits", 220))
	var cry := int(relic.get("crystal", 4))
	UniverseState.credits += cr
	UniverseState.add_ore("crystal", cry)
	var got_mono_qcore := CharterDomain.roll_drop(UniverseState, "overworld_monolith_quantum_core", 0.0, true)
	if got_mono_qcore:
		UniverseState.add_ship_item("quantum_core", 1)
	var bp_unlocked := UniverseState.try_discover_frontier_blueprint(UniverseState.current_gx, UniverseState.current_gy)
	UniverseState.mark_dirty()
	UniverseState.save_profile(true)
	SynthAudio.play("ui_confirm", -3.0)
	shake_strength = minf(6.0, shake_strength + 3.0)
	var rpos := _tile_center(relic["tile"])
	var fx_m := ("+1 ◈ Q-CORE +%d Cr" % cr) if got_mono_qcore else ("+%d Cr +%d Cry" % [cr, cry])
	_spawn_fx(rpos, Color(0.76, 0.48, 1.0), 20, fx_m)
	var mq_txt := "+1 QUANTUM CORE, " if got_mono_qcore else ""
	if bp_unlocked != "":
		var bp_name := String(GameCatalog.BLUEPRINTS.get(bp_unlocked, {}).get("name", bp_unlocked)).to_upper()
		_show_toast("★ ANCIENT MONOLITH DECODED: %s+%d Cr, +%d Cry & BLUEPRINT [%s]!" % [mq_txt, cr, cry, bp_name])
	else:
		_show_toast("★ ANCIENT MONOLITH SCANNED: %s+%d Cr & +%d WARP CRYSTAL!" % [mq_txt, cr, cry])


func _record_liftoff_origin_longitude() -> void:
	## Computes the exact 1:1 orbital rim longitude matching OrbitalDescent so liftoff in SolarSystem
	## rises straight out of the exact Landing Zone or Wild Touchdown spot we just left!
	var lon: float = 0.0
	var matched_marker: bool = false
	if continent_map != null:
		var ops := UniverseState.get_body_outposts(UniverseState.current_gx, UniverseState.current_gy, body_index)
		var all_lzs: Array = continent_map.get_all_landing_zones_with_fobs(ops)
		var rim_markers := OrbitalDescentScript.build_rim_lz_markers(all_lzs, continent_map)
		var want_id := UniverseState.selected_landing_zone_id
		for m in rim_markers:
			if String(m.get("id", "")) == want_id:
				lon = float(m["angle"])
				matched_marker = true
				break
		if not matched_marker:
			var mw: float = maxf(1.0, float(continent_map.map_w))
			lon = wrapf((float(assigned_pad_tile.x) / mw) * TAU, 0.0, TAU)
	UniverseState.liftoff_longitude_rad = lon
	UniverseState.liftoff_origin_label = active_lz_code if active_lz_code != "" else "SURFACE"


func _try_collect_outpost() -> void:
	if collecting_in_flight:
		return
	var stats := UniverseState.compute_outpost_yield(UniverseState.current_gx, UniverseState.current_gy, body_index)
	var avail_ore := int(floor(float(stats["pending_ore"])))
	var avail_fuel := float(stats["pending_fuel"])
	var free_cargo := maxi(0, UniverseState.get_cargo_cap() - UniverseState.get_cargo_used())
	var need_fuel := maxf(0.0, UniverseState.max_fuel - UniverseState.fuel)

	if avail_ore <= 0 and avail_fuel < 1.0:
		_show_toast("OUTPOST SILO EMPTY — BUILD POWER + EXTRACTOR/REFINERY TO PRODUCE")
		return
	if avail_ore > 0 and free_cargo <= 0 and (avail_fuel < 1.0 or need_fuel < 1.0):
		_show_toast("SHIP CARGO FULL (%d/%d) — UNLOAD AT CITADEL CARRIER OR USE HAULER!" % [UniverseState.get_cargo_used(), UniverseState.get_cargo_cap()])
		return

	collecting_in_flight = true
	var rich_ore := String(biome_def.get("rich_ore", "iron"))
	var ore_name := String(GameCatalog.ORES[rich_ore]["name"]).to_upper()
	NetworkClient.collect_outpost(
		UniverseState.current_gx,
		UniverseState.current_gy,
		body_index,
		free_cargo,
		need_fuel,
		func(got_ore: int, got_fuel: float) -> void:
			if not is_instance_valid(self):
				return
			collecting_in_flight = false
			if got_ore > 0:
				UniverseState.add_ore(rich_ore, got_ore)
			if got_fuel > 0.0:
				UniverseState.fuel = minf(UniverseState.max_fuel, UniverseState.fuel + got_fuel)
			if got_ore > 0 and got_fuel >= 1.0:
				SynthAudio.play("refuel_chime", -5.0)
				_spawn_fx(_tile_center(terminal_tile), Color(0.32, 1.0, 0.64), 10, "+%d ORE +%.0f FUEL" % [got_ore, got_fuel])
				_show_toast("COLLECTED +%d %s & +%.0f FUEL FROM OUTPOST!" % [got_ore, ore_name, got_fuel])
			elif got_ore > 0:
				SynthAudio.play("mine_pop", -5.0)
				_spawn_fx(_tile_center(terminal_tile), Color(0.98, 0.84, 0.30), 10, "+%d %s" % [got_ore, ore_name.left(3)])
				_show_toast("COLLECTED +%d %s (%d/%d CARGO)" % [got_ore, ore_name, UniverseState.get_cargo_used(), UniverseState.get_cargo_cap()])
			elif got_fuel >= 1.0:
				SynthAudio.play("refuel_chime", -5.0)
				_spawn_fx(_tile_center(terminal_tile), Color(0.32, 1.0, 0.64), 10, "+%.0f FUEL" % got_fuel)
				_show_toast("REFUELED +%.0f FUEL FROM OUTPOST REFINERY!" % got_fuel)
			else:
				_show_toast("NOTHING COLLECTED — HOLD OR FUEL TANK FULL")
	)


func _try_place_building(tile: Vector2i) -> void:
	if not _is_tile_buildable(tile):
		_show_toast("BUILD ON CLEAR COLONY GROUND — OR DEPLOY FOB PAD / SOLAR / SHIELD / TURRET IN THE WILDS!")
		return
	if not UniverseState.can_afford_building(selected_building):
		_show_toast("INSUFFICIENT ORE — MINE THE SEISMIC CAVE OR WILD OVERWORLD!")
		return
	UniverseState.spend_for_building(selected_building)
	var wt: Vector2i = continent_map.wrap_tile(tile) if continent_map != null else tile
	NetworkClient.place_outpost(
		UniverseState.current_gx,
		UniverseState.current_gy,
		body_index,
		wt.x,
		wt.y,
		selected_building
	)
	var bname := String(GameCatalog.BUILDINGS[selected_building]["name"]).to_upper()
	var bcol: Color = GameCatalog.BUILDINGS[selected_building]["color"]
	var bsym := String(PixelSprites.get_building_glyph(selected_building).get("symbol", "■"))
	SynthAudio.play("build_place", -5.0)
	_spawn_fx(_tile_center(tile), bcol, 12, bsym)
	if selected_building == "survey_beacon" and continent_map != null:
		var post_stats := UniverseState.compute_outpost_yield(UniverseState.current_gx, UniverseState.current_gy, body_index)
		var pmap: Dictionary = post_stats.get("bldg_powered", {})
		var s_online := bool(pmap.get("%d,%d" % [wt.x, wt.y], false))
		if not s_online:
			UniverseState.evaluate_charter_retroactive()
			UniverseState.save_profile(true)
			_show_toast("◎ SURVEY BEACON PLACED (⚡ NO LOCAL POWER) — PLACE A SOLAR ARRAY WITHIN 12 TILES TO ACTIVATE!")
			return
		var bmc: Vector2i = continent_map.macro_coord_for_tile(wt)
		var newly := 0
		for dy in range(-1, 2):
			for dx in range(-1, 2):
				var mk: String = continent_map.macro_key(bmc + Vector2i(dx, dy))
				if UniverseState.chart_planet_sector(UniverseState.current_gx, UniverseState.current_gy, body_index, mk, 0):
					newly += 1
		var bonus := 120 if newly > 0 else 0
		UniverseState.credits += bonus
		UniverseState.mark_dirty()
		UniverseState.save_profile(true)
		_show_toast("◎ SURVEY BEACON ONLINE! CHARTED 3×3 MACRO-SECTORS (+%d NEW SECTORS, +%d Cr!)" % [newly, bonus])
		return
	if selected_building == "solar_array" and continent_map != null:
		# Activating a local Solar Array powers any nearby un-scanned Survey Beacons within 12 tiles!
		var post_stats_s := UniverseState.compute_outpost_yield(UniverseState.current_gx, UniverseState.current_gy, body_index)
		var pmap_s: Dictionary = post_stats_s.get("bldg_powered", {})
		var charted_bonus := 0
		for tk in outposts_by_tile.keys():
			if String(outposts_by_tile[tk].get("type", "")) != "survey_beacon":
				continue
			var tv_b: Vector2i = tk
			if Vector2(tv_b - wt).length() <= OutpostEconomy.POWER_GRID_RADIUS_TILES and bool(pmap_s.get("%d,%d" % [tv_b.x, tv_b.y], false)):
				var bmc2: Vector2i = continent_map.macro_coord_for_tile(tv_b)
				for dy in range(-1, 2):
					for dx in range(-1, 2):
						var mk2: String = continent_map.macro_key(bmc2 + Vector2i(dx, dy))
						if UniverseState.chart_planet_sector(UniverseState.current_gx, UniverseState.current_gy, body_index, mk2, 0):
							charted_bonus += 1
		if charted_bonus > 0:
			UniverseState.credits += 120
			UniverseState.mark_dirty()
			UniverseState.save_profile(true)
			_show_toast("⚡ SOLAR ARRAY ONLINE — POWERED SURVEY BEACON CHARTED +%d SECTORS (+120 Cr)!" % charted_bonus)
			return
	UniverseState.evaluate_charter_retroactive()
	UniverseState.save_profile(true)
	if selected_building == "ground_fabricator":
		_show_toast("CONSTRUCTED GROUND FABRICATOR — WALK UP & PRESS [%s] TO CRAFT STATION KITS!" % InputBindings.hint("E", "A"))
	else:
		_show_toast("CONSTRUCTED %s (SYNCED TO LIVE UNIVERSE)" % bname)


func _try_salvage_building(tile: Vector2i) -> void:
	var wt: Vector2i = continent_map.wrap_tile(tile) if continent_map != null else tile
	if not outposts_by_tile.has(wt):
		_show_toast("NO OUTPOST MODULE ON THAT TILE TO SALVAGE")
		return
	var target_out: Dictionary = outposts_by_tile[wt]
	var out_owner := String(target_out.get("owner", "")).strip_edges()
	var my_name := UniverseState.player_name.strip_edges()
	if out_owner != "" and my_name != "" and out_owner.to_lower() != my_name.to_lower():
		SynthAudio.play("ui_error", -6.0)
		_show_toast("ONLY %s CAN SALVAGE THIS OUTPOST STRUCTURE!" % out_owner.to_upper())
		return
	var removed := NetworkClient.remove_outpost(
		UniverseState.current_gx,
		UniverseState.current_gy,
		body_index,
		wt.x,
		wt.y
	)
	if removed.is_empty():
		return
	var bkey := String(removed.get("type", "solar_array"))
	var ref := UniverseState.refund_for_building(bkey)
	var bname := String(GameCatalog.BUILDINGS.get(bkey, {}).get("name", "Module")).to_upper()
	SynthAudio.play("build_salvage", -5.0)
	_spawn_fx(_tile_center(tile), Color(1.0, 0.45, 0.30), 12, "+50% SALVAGE")
	UniverseState.save_profile(true)
	_show_toast("SALVAGED %s (+%d Fe, +%d Ti, +%d Cry)" % [bname, int(ref["iron"]), int(ref["titanium"]), int(ref["crystal"])])


func _is_tile_buildable(t: Vector2i) -> bool:
	var wt: Vector2i = continent_map.wrap_tile(t) if continent_map != null else t
	if wt == terminal_tile or outposts_by_tile.has(wt):
		return false
	var tv := _get_world_tile(wt)
	if tv == 0:
		var w: int = surface_map["width"]
		var h: int = surface_map["height"]
		return wt.x > 0 and wt.y > 0 and wt.x < w - 1 and wt.y < h - 1
	# Milestone 9.2+: Buildable Wild FOBs & Planetary Survey Beacons anywhere across the N/S/E/W wrapped globe!
	if tv == 6 and (selected_building == "fob_pad" or selected_building == "survey_beacon" or selected_building == "solar_array" or selected_building == "shield_dome" or selected_building == "defense_turret" or selected_building == "ground_fabricator"):
		return true
	return false


func _can_walk_to(p: Vector2) -> bool:
	var t := _world_to_tile(p)
	var tv := _get_world_tile(t)
	return tv != 1 and tv != 5


func _is_tile_drillable(tc: Vector2i) -> bool:
	if surface_map.is_empty():
		return false
	return _get_world_tile(tc) == 1


func _find_drill_target() -> Vector2i:
	var base := _world_to_tile(astronaut_pos)
	var aim_w := (astronaut_pos + gamepad_aim_dir * TILE_SIZE * 1.4) if InputBindings.using_gamepad else get_global_mouse_position()
	var best_t := Vector2i(-999, -999)
	var best_score := 999999.0
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			if dx == 0 and dy == 0:
				continue
			var tc := base + Vector2i(dx, dy)
			if not _is_tile_drillable(tc):
				continue
			var c := _tile_center(tc)
			var d_astro := astronaut_pos.distance_to(c)
			if d_astro > TILE_SIZE * 1.65:
				continue
			var score := d_astro + c.distance_to(aim_w) * 0.45
			if score < best_score:
				best_score = score
				best_t = tc
	return best_t


func _apply_drilled_tile(tc: Vector2i, is_local: bool) -> void:
	if not _is_tile_drillable(tc):
		return
	var in_safe := _is_in_safe_zone(tc)
	if continent_map != null:
		continent_map.set_tile(tc, 0 if in_safe else 6)
	else:
		surface_map["world_tiles"][tc] = 0 if in_safe else 6
	var wp := _tile_center(tc)
	var rubble_col: Color = appearance.get("wall", biome_def.get("wall", Color(0.55, 0.50, 0.45)))
	_spawn_fx(wp, rubble_col.lightened(0.18), 14, "BREACHED!" if is_local else "")
	if is_local:
		var wtc: Vector2i = continent_map.wrap_tile(tc) if continent_map != null else tc
		UniverseState.record_drilled_surface_tile(UniverseState.current_gx, UniverseState.current_gy, body_index, wtc.x, wtc.y)
		var ore_k := "titanium" if (String(body_data.get("biome", "")) == "volcanic" or String(body_data.get("biome", "")) == "crystal") else "iron"
		var added := UniverseState.add_ore(ore_k, 1)
		SynthAudio.play("rock_fracture", -4.0, randf_range(0.92, 1.08))
		shake_strength = minf(6.5, shake_strength + 3.2)
		NetworkClient.send_room_event("drill_tile", {"tx": tc.x, "ty": tc.y})
		if added > 0:
			_show_toast("⛏ DRILLED THROUGH ROCK WALL (+1 %s)" % String(GameCatalog.ORES[ore_k]["name"]).to_upper())
		else:
			_show_toast("⛏ DRILLED THROUGH ROCK WALL!")
	minimap_ctrl.queue_redraw()
	queue_redraw()


func _update_surface_mining(delta: float) -> void:
	mining_surface_idx = -1
	_active_minable_node = {}
	is_mining_surface = false
	is_drilling_wall = false
	var nodes: Array = continent_map.get_active_nodes_near(_world_to_tile(astronaut_pos), 1) if continent_map != null else surface_map.get("surface_nodes", [])
	var best_d := TILE_SIZE * 2.15
	for i in range(nodes.size()):
		var n: Dictionary = nodes[i]
		if bool(n.get("mined", false)):
			continue
		var d := astronaut_pos.distance_to(_tile_center(n["tile"]))
		if d < best_d:
			best_d = d
			mining_surface_idx = i
			_active_minable_node = n

	var ui_typing := get_viewport().gui_get_focus_owner() is LineEdit
	var want_mine := (not ui_typing) and (Input.is_action_pressed("mine") or dock_mining_held) and ship_anim_phase == ""
	if want_mine and not _active_minable_node.is_empty():
		drill_target_tile = Vector2i(-999, -999)
		drill_progress = 0.0
		is_mining_surface = true
		var n: Dictionary = _active_minable_node
		var spd := 0.95 * UniverseState.get_bp_mining_mult()
		n["hp"] = float(n["hp"]) - spd * delta
		if float(n["hp"]) <= 0.0:
			n["mined"] = true
			if continent_map != null:
				continent_map.mark_node_mined(String(n["id"]))
			var ow_prefix := "surf_%d_%d_%d_" % [UniverseState.current_gx, UniverseState.current_gy, body_index]
			UniverseState.mined_cave_nodes[ow_prefix + String(n["id"])] = true
			var otype := String(n["ore_type"])
			var fmult := UniverseState.get_frontier_richness_mult(UniverseState.current_gx, UniverseState.current_gy)
			var amt := maxi(1, int(roundf(float(n["yield_amount"]) * fmult * UniverseState.get_station_yield_mult())))
			var sk_added := 0
			var added := 0
			if on_skiff_deck:
				sk_added = UniverseState.add_skiff_ore(otype, amt)
				var rem_o := amt - sk_added
				if rem_o > 0:
					added = UniverseState.add_ore(otype, rem_o)
			else:
				added = UniverseState.add_ore(otype, amt)
			var tot_added := sk_added + added
			var oname := String(GameCatalog.ORES[otype]["name"]).to_upper()
			var ocol: Color = GameCatalog.ORES[otype]["color"]
			if tot_added > 0:
				SynthAudio.play("mine_pop", -5.5)
				shake_strength = minf(5.0, shake_strength + 2.2)
				_spawn_fx(_tile_center(n["tile"]), ocol, 12, "+%d %s" % [tot_added, oname.left(3)])
				if sk_added > 0:
					_show_toast("⚡ SKIFF MINED +%d %s (SADDLEBAG %d/%d • HOLD %d/%d)" % [tot_added, oname, UniverseState.get_skiff_cargo_used(), UniverseState.get_skiff_cargo_cap(), UniverseState.get_cargo_used(), UniverseState.get_cargo_cap()])
				else:
					_show_toast("MINED WILD OUTCROP: +%d %s (%d/%d CARGO)" % [tot_added, oname, UniverseState.get_cargo_used(), UniverseState.get_cargo_cap()])
			else:
				SynthAudio.play("ui_error", -6.0)
				_show_toast("HOLD & SKIFF SADDLEBAG FULL! RETURN TO SHIP OR FOB PAD!")
			minimap_ctrl.queue_redraw()
	elif mining_surface_idx < 0:
		var cand_drill := _find_drill_target()
		if cand_drill != drill_target_tile:
			drill_target_tile = cand_drill
			drill_progress = 0.0
		if want_mine and drill_target_tile != Vector2i(-999, -999):
			is_drilling_wall = true
			drill_progress += delta * 0.78 * UniverseState.get_bp_mining_mult()
			if drill_progress >= 1.0:
				var breached := drill_target_tile
				drill_target_tile = Vector2i(-999, -999)
				drill_progress = 0.0
				_apply_drilled_tile(breached, true)
		else:
			drill_progress = maxf(0.0, drill_progress - delta * 1.4)
	else:
		drill_target_tile = Vector2i(-999, -999)
		drill_progress = 0.0
	var skiff_hum := (0.36 if skiff_boost_active else 0.16) if (on_skiff_deck and skiff_vel.length() > 24.0) else (0.06 if on_skiff_deck else 0.0)
	var skiff_pitch := (0.88 if skiff_boost_active else 0.62) if on_skiff_deck else 1.0
	SynthAudio.set_continuous_loops(skiff_hum, skiff_pitch, 1.0 if (is_mining_surface or is_drilling_wall) else 0.0, 0.0)


func _step_surface_combat(delta: float) -> void:
	if combat == null or ship_anim_phase != "":
		return
	var live_stats := _cached_stats if not _cached_stats.is_empty() else UniverseState.compute_outpost_yield(UniverseState.current_gx, UniverseState.current_gy, body_index)
	var pmap: Dictionary = live_stats.get("bldg_powered", {})
	var domes: Array[Dictionary] = []
	var turrets: Array[Dictionary] = []
	for tk in outposts_by_tile.keys():
		var btype := String(outposts_by_tile[tk].get("type", ""))
		if btype != "shield_dome" and btype != "defense_turret":
			continue
		# Require local 12-tile Solar micro-grid power per building (no unpowered wild boss-melter domes!)
		if not bool(pmap.get("%d,%d" % [tk.x, tk.y], false)):
			continue
		if btype == "shield_dome":
			domes.append({"tile": tk, "pos": _tile_center(tk), "radius": TILE_SIZE * 2.85})
		elif btype == "defense_turret":
			turrets.append({"tile": tk, "pos": _tile_center(tk)})
	var sr: Rect2i = surface_map.get("safe_rect", Rect2i(0, 0, 24, 18))
	var safe_px := Rect2(Vector2(sr.position) * TILE_SIZE, Vector2(sr.size) * TILE_SIZE)
	combat.step(
		delta,
		astronaut_pos,
		_can_walk_to,
		domes,
		turrets,
		safe_px,
		_spawn_fx,
		func(_dmg: float, push_dir: Vector2) -> void:
			shake_strength = minf(6.0, shake_strength + 2.8)
			if on_skiff_deck and skiff_deployed:
				if not in_skiff:
					skiff_local_offset += (push_dir * 12.0).rotated(-skiff_angle)
					skiff_local_offset.x = clampf(skiff_local_offset.x, SkiffRendererScript.DECK_MIN_X, SkiffRendererScript.DECK_MAX_X)
					skiff_local_offset.y = clampf(skiff_local_offset.y, -SkiffRendererScript.DECK_HALF_Y, SkiffRendererScript.DECK_HALF_Y)
					astronaut_pos = skiff_world_pos + skiff_local_offset.rotated(skiff_angle)
				else:
					skiff_vel += push_dir * 45.0
			else:
				var knocked := astronaut_pos + push_dir * 18.0
				if _can_walk_to(knocked):
					astronaut_pos = knocked,
		func(cr: Dictionary, loot_txt: String) -> void:
			_show_toast("DEFEATED %s — %s" % [String(cr["name"]).to_upper(), loot_txt])
			minimap_ctrl.queue_redraw(),
		func() -> void:
			in_skiff = false
			on_skiff_deck = false
			skiff_boost_active = false
			astronaut_pos = _tile_center(assigned_pad_tile) + Vector2(0.0, TILE_SIZE * 0.65)
			camera.position = astronaut_pos
			shake_strength = 6.5
			_spawn_fx(astronaut_pos, Color(0.32, 0.96, 0.85), 18, "MED-EVAC!")
			_show_toast("SUIT BREACHED — EMERGENCY BEACON RECALLED YOU TO LANDING PAD!")
	)
	var surf_c_lvl := 0.0
	var surf_boss := false
	for cr in combat.creatures:
		if not bool(cr.get("alive", false)):
			continue
		var d_c := astronaut_pos.distance_to(Vector2(cr["pos"]))
		if bool(cr.get("is_boss", false)) and d_c < 720.0:
			surf_c_lvl = 1.0
			surf_boss = true
			break
		elif d_c < float(cr.get("aggro_range", 240.0)) * 1.15:
			surf_c_lvl = maxf(surf_c_lvl, 0.68)
	SynthAudio.set_combat_intensity(surf_c_lvl, surf_boss)


func _process(delta: float) -> void:
	if surface_map.is_empty():
		return
	_anim_t += delta

	# Step Animated Touchdown Descent / Launch Ascent!
	if ship_anim_phase == "descending":
		ship_anim_t = minf(1.0, ship_anim_t + delta / DESCENT_DUR)
		if ship_anim_t >= 1.0:
			ship_anim_phase = ""
			shake_strength = minf(7.0, shake_strength + 5.0)
			SynthAudio.play("landing_thud", -3.0)
			_spawn_fx(_tile_center(assigned_pad_tile), appearance.get("weather_color", Color(0.95, 0.78, 0.42)), 20, "TOUCHDOWN")
	elif ship_anim_phase == "ascending":
		ship_anim_t = minf(1.0, ship_anim_t + delta / ASCENT_DUR)
		if ship_anim_t >= 1.0:
			ship_anim_phase = ""
			_record_liftoff_origin_longitude()
			SynthAudio.stop_loops()
			launch_to_orbit.emit()
			return

	# Top-down on-foot OR Surface Hover-Skiff ([V]) momentum-drift movement!
	var ui_typing := (get_viewport().gui_get_focus_owner() is LineEdit) or InputBindings.global_modal_open
	var move := Vector2.ZERO if (ui_typing or ship_anim_phase != "" or continent_map_open or ground_fab_panel_open) else Input.get_vector("move_left", "move_right", "move_up", "move_down")
	var prev_pos := astronaut_pos
	# Physicalized Zephyr Chase Repulsor Skiff — Boat-Like Coasting Physics + Walkable Combat Deck!
	if skiff_deployed:
		if in_skiff:
			# Piloting at Bow Helm: smooth rudder turn + boat-like low-drag momentum coasting!
			skiff_boost_active = (not ui_typing and move != Vector2.ZERO and (Input.is_key_pressed(KEY_SHIFT) or Input.is_action_pressed("strafe_mod")))
			var max_skiff_spd := 560.0 if skiff_boost_active else 390.0
			if move != Vector2.ZERO:
				var desired_ang := move.angle()
				skiff_angle = lerp_angle(skiff_angle, desired_ang, clampf(delta * (5.2 if skiff_boost_active else 4.2), 0.0, 1.0))
				var thrust_dir := Vector2.RIGHT.rotated(skiff_angle)
				var accel := 540.0 if skiff_boost_active else 360.0
				skiff_vel += thrust_dir * accel * delta
				# Gentle keel lateral stabilization (gives authentic boat drift through turns!)
				var fwd_spd := skiff_vel.dot(thrust_dir)
				var lat_dir := Vector2(-thrust_dir.y, thrust_dir.x)
				var lat_spd := skiff_vel.dot(lat_dir) * pow(0.14, delta)
				skiff_vel = (thrust_dir * clampf(fwd_spd, -max_skiff_spd * 0.45, max_skiff_spd)) + lat_dir * lat_spd
			else:
				# Low boat-like repulsor coasting drag (~4-5 seconds of smooth glide!)
				skiff_vel = skiff_vel * pow(0.62, delta)
		else:
			# Nobody at helm (either walking on coasting deck OR parked on terrain): coasts smoothly like a boat!
			skiff_boost_active = false
			var coast_drag := 0.78 if on_skiff_deck else 0.24
			skiff_vel = skiff_vel * pow(coast_drag, delta)
			if skiff_vel.length() < 3.0:
				skiff_vel = Vector2.ZERO

		# Integrate physical Zephyr Chase hull movement with soft cliff deflection
		if skiff_vel.length() > 3.0:
			var cand_sk := skiff_world_pos + skiff_vel * delta
			if _can_walk_to(cand_sk):
				skiff_world_pos = cand_sk
			elif _can_walk_to(Vector2(cand_sk.x, skiff_world_pos.y)):
				skiff_world_pos.x = cand_sk.x
				skiff_vel.y *= -0.35
			elif _can_walk_to(Vector2(skiff_world_pos.x, cand_sk.y)):
				skiff_world_pos.y = cand_sk.y
				skiff_vel.x *= -0.35
			else:
				skiff_vel *= -0.35
			skiff_wake_timer += delta
			var wake_interval := 0.045 if skiff_boost_active else 0.085
			if skiff_wake_timer >= wake_interval and skiff_vel.length() > 85.0:
				skiff_wake_timer = 0.0
				var wake_c: Color = Color(0.32, 0.96, 1.0) if skiff_boost_active else appearance.get("weather_color", Color(0.85, 0.78, 0.55))
				var stern := skiff_world_pos - Vector2.RIGHT.rotated(skiff_angle) * 28.0
				_spawn_fx(stern, wake_c, 3 if skiff_boost_active else 2)

	if on_skiff_deck and skiff_deployed:
		if in_skiff:
			# Smoothly position pilot behind the glowing cyan Bow Helm console
			skiff_local_offset = skiff_local_offset.lerp(Vector2(12.0, 0.0), clampf(delta * 12.0, 0.0, 1.0))
		elif move != Vector2.ZERO:
			# Walk freely around the moving/coasting Zephyr Chase deck to fire from any rail!
			var deck_walk_world := move.normalized() * 145.0 * delta
			var deck_walk_local := deck_walk_world.rotated(-skiff_angle)
			skiff_local_offset += deck_walk_local
			skiff_local_offset.x = clampf(skiff_local_offset.x, SkiffRendererScript.DECK_MIN_X, SkiffRendererScript.DECK_MAX_X)
			skiff_local_offset.y = clampf(skiff_local_offset.y, -SkiffRendererScript.DECK_HALF_Y, SkiffRendererScript.DECK_HALF_Y)
		astronaut_pos = skiff_world_pos + skiff_local_offset.rotated(skiff_angle)
	else:
		skiff_boost_active = false
		if move != Vector2.ZERO:
			var grav_g := float(body_data.get("gravity_g", 1.0))
			var speed := clampf(198.0 / sqrt(maxf(grav_g, 0.35)), 128.0, 255.0)
			var candidate := astronaut_pos + move.normalized() * speed * delta
			if _can_walk_to(candidate):
				astronaut_pos = candidate
			elif _can_walk_to(Vector2(candidate.x, astronaut_pos.y)):
				astronaut_pos.x = candidate.x
			elif _can_walk_to(Vector2(astronaut_pos.x, candidate.y)):
				astronaut_pos.y = candidate.y
			if not skiff_deployed:
				skiff_angle = move.angle()

	# Sync physicalized Skiff proximity flags for [J] Cargo Manifest
	UniverseState.skiff_deployed_surface = skiff_deployed
	if not skiff_deployed:
		UniverseState.skiff_accessible_now = astronaut_pos.distance_to(_tile_center(assigned_pad_tile)) < TILE_SIZE * 2.8
		UniverseState.skiff_near_ship_pad = UniverseState.skiff_accessible_now
	else:
		var d_sk_me: float = continent_map.wrapped_world_delta(astronaut_pos, skiff_world_pos, TILE_SIZE).length() if continent_map != null else astronaut_pos.distance_to(skiff_world_pos)
		UniverseState.skiff_accessible_now = on_skiff_deck or d_sk_me < TILE_SIZE * 3.0
		var d_sk_pad: float = continent_map.wrapped_world_delta(skiff_world_pos, _tile_center(assigned_pad_tile), TILE_SIZE).length() if continent_map != null else skiff_world_pos.distance_to(_tile_center(assigned_pad_tile))
		UniverseState.skiff_near_ship_pad = d_sk_pad < TILE_SIZE * 3.2 or _find_nearby_fob_pad(skiff_world_pos, TILE_SIZE * 3.2) != Vector2i(-999, -999)

	# Fade Region-Entry HUD Banner smoothly
	if region_banner_panel != null and region_banner_timer > 0.0:
		region_banner_timer = maxf(0.0, region_banner_timer - delta)
		var a_b := clampf(region_banner_timer / 0.75, 0.0, 1.0)
		region_banner_panel.modulate.a = a_b
		region_banner_panel.visible = region_banner_timer > 0.01

	# Seamless N/S/E/W Torus Globe Wrap (shifts astronaut, camera, and FX together in one frame — ZERO seam!)
	if continent_map != null:
		var pw := float(continent_map.map_w) * TILE_SIZE
		var ph := float(continent_map.map_h) * TILE_SIZE
		var shift := Vector2.ZERO
		if astronaut_pos.x < 0.0:
			shift.x = pw
		elif astronaut_pos.x >= pw:
			shift.x = -pw
		if astronaut_pos.y < 0.0:
			shift.y = ph
		elif astronaut_pos.y >= ph:
			shift.y = -ph
		if shift != Vector2.ZERO:
			astronaut_pos += shift
			if skiff_deployed:
				skiff_world_pos = _wrap_world_pos_near(skiff_world_pos + shift, astronaut_pos)
			camera.position += shift
			for p in fx_bursts:
				p["pos"] = (p["pos"] as Vector2) + shift
			if combat != null:
				for cr in combat.creatures:
					cr["pos"] = _wrap_world_pos_near(Vector2(cr["pos"]), astronaut_pos)
					if cr.has("home"):
						cr["home"] = _wrap_world_pos_near(Vector2(cr["home"]), astronaut_pos)
					if cr.has("sync_target_pos"):
						cr["sync_target_pos"] = _wrap_world_pos_near(Vector2(cr["sync_target_pos"]), astronaut_pos)
				for pr in combat.projectiles:
					pr["pos"] = _wrap_world_pos_near(Vector2(pr["pos"]), astronaut_pos)
		# Auto-chart new 128x128 Macro-Sectors, show Region-Entry Banner & stream regional fauna!
		var cur_mc: Vector2i = continent_map.macro_coord_for_tile(_world_to_tile(astronaut_pos))
		var cur_mk: String = continent_map.macro_key(cur_mc)
		if cur_mk != _last_macro_key:
			_last_macro_key = cur_mk
			var sec_enter: Dictionary = continent_map.get_macro_sector(cur_mc)
			var reg_lbl: String = String(sec_enter.get("label", "FRONTIER"))
			if reg_lbl != _last_region_label:
				_last_region_label = reg_lbl
				_show_region_banner("%s  •  SECTOR [%d, %d]" % [reg_lbl.to_upper(), cur_mc.x, cur_mc.y])
			if UniverseState.chart_planet_sector(UniverseState.current_gx, UniverseState.current_gy, body_index, cur_mk, 45):
				SynthAudio.play("ui_confirm", -6.0)
				_spawn_fx(astronaut_pos, TerminalUI.ACCENT_CYAN, 14, "+45 Cr CHARTED!")
				_show_toast("★ REGION CHARTED: %s [SEC %d,%d] (+45 Cr CARTOGRAPHY!)" % [reg_lbl, cur_mc.x, cur_mc.y])
			if combat != null:
				combat.sync_continent_fauna_around(continent_map, astronaut_pos, String(body_data["biome"]), TILE_SIZE, _fauna_seed)

	var vel := (astronaut_pos - prev_pos) / maxf(delta, 0.001)
	if astronaut_pos.distance_squared_to(UniverseState.saved_astronaut_pos) > 16384.0:
		sync_location_state_to_universe()
		UniverseState.mark_dirty()
	NetworkClient.send_realtime_state({
		"x": astronaut_pos.x,
		"y": astronaut_pos.y,
		"vx": vel.x,
		"vy": vel.y,
		"angle": skiff_angle,
		"in_skiff": on_skiff_deck,
		"on_skiff_deck": on_skiff_deck,
		"skiff_x": skiff_world_pos.x,
		"skiff_y": skiff_world_pos.y,
		"ship_class": UniverseState.active_ship_class,
		"mining": is_mining_surface,
	})

	_update_surface_mining(delta)
	_step_surface_combat(delta)

	var rstick := InputBindings.get_right_stick()
	if rstick != Vector2.ZERO:
		gamepad_aim_dir = rstick.normalized()
	elif move != Vector2.ZERO and InputBindings.using_gamepad:
		gamepad_aim_dir = move.normalized()
	if InputBindings.using_gamepad and not surface_build_mode and not ui_typing and ship_anim_phase == "" and Input.is_action_pressed("blink_warp"):
		_fire_active_weapon(astronaut_pos + gamepad_aim_dir * 140.0)

	var cam_target := _tile_center(assigned_pad_tile) if ship_anim_phase != "" else astronaut_pos
	camera.position = camera.position.lerp(cam_target, clampf(delta * 9.0, 0.0, 1.0))
	if shake_strength > 0.05:
		shake_strength = maxf(0.0, shake_strength - delta * 14.0)
		camera.offset = Vector2(randf_range(-shake_strength, shake_strength), randf_range(-shake_strength, shake_strength))
	else:
		camera.offset = Vector2.ZERO
	if InputBindings.using_gamepad and surface_build_mode:
		if rstick != Vector2.ZERO:
			gamepad_build_cursor += rstick * 240.0 * delta
		elif move != Vector2.ZERO:
			gamepad_build_cursor += move.normalized() * 160.0 * delta
		gamepad_build_cursor = astronaut_pos + (gamepad_build_cursor - astronaut_pos).limit_length(TILE_SIZE * 5.0)
		hover_tile = _world_to_tile(gamepad_build_cursor)
	else:
		hover_tile = _world_to_tile(get_global_mouse_position())

	if toast_timer > 0.0:
		toast_timer = maxf(0.0, toast_timer - delta)
	WorldFxHelper.step_bursts(fx_bursts, delta)

	# Throttled HUD & Outpost yield refresh (10 Hz)
	_hud_timer += delta
	if _hud_timer >= 0.10:
		_hud_timer = 0.0
		_cached_stats = UniverseState.compute_outpost_yield(UniverseState.current_gx, UniverseState.current_gy, body_index)
		_update_hud(_cached_stats)
		minimap_ctrl.queue_redraw()

	if _weather_active:
		weather_overlay.queue_redraw()
	queue_redraw()


func _update_hud(stats: Dictionary) -> void:
	if stats.is_empty():
		return
	var pwr: int = int(stats["net_power"])
	var pwr_state := "ONLINE" if pwr >= 0 else "LOW PWR!"
	var rich_ore := String(biome_def.get("rich_ore", "iron"))
	var ore_sym := "Fe" if rich_ore == "iron" else ("Ti" if rich_ore == "titanium" else "Cry")
	var pend_ore := int(floor(float(stats["pending_ore"])))
	var pend_fuel := int(floor(float(stats["pending_fuel"])))
	var cur_tile := _world_to_tile(astronaut_pos)
	var zone_tag: String = String(continent_map.get_region_name(cur_tile)) if continent_map != null else ("SAFE COLONY" if _is_in_safe_zone(cur_tile) else "WILD OVERWORLD")
	var skiff_tag := (" • ☸ ZEPHYR HELM (%d/%d)" % [UniverseState.get_skiff_cargo_used(), UniverseState.get_skiff_cargo_cap()]) if in_skiff else ((" • 🔫 ZEPHYR DECK (COASTING %d/%d)" % [UniverseState.get_skiff_cargo_used(), UniverseState.get_skiff_cargo_cap()]) if on_skiff_deck else (" • ZEPHYR PARKED" if skiff_deployed else ""))
	var coop_cnt := NetworkClient.get_room_peer_count()
	var coop_txt := " • CO-OP:%d" % (coop_cnt + 1) if coop_cnt > 0 else ""

	var suit_txt := ""
	if combat != null:
		suit_txt = "  •  SUIT HP:%d SHD:%d  •  FAUNA:%d" % [int(roundf(combat.suit_hp)), int(roundf(combat.suit_shield)), combat.count_alive()]
	var sig_txt := ""
	if continent_map != null:
		var pings := UniverseState.get_signal_pings_for_body(UniverseState.current_gx, UniverseState.current_gy, body_index)
		if pings >= 3:
			var nlair: Dictionary = continent_map.get_nearest_unclaimed_wreck_lair(cur_tile)
			if not nlair.is_empty():
				var wd: Vector2 = continent_map.wrapped_tile_delta(cur_tile, nlair["tile"])
				sig_txt = "  •  ☠ APEX LAIR %dm %s" % [int(roundf(wd.length() * 5.0)), _compass_dir(wd)]
		else:
			sig_txt = "  •  ◈ SIGNALS %d/3" % pings
		if has_custom_waypoint:
			var wpd: Vector2 = continent_map.wrapped_tile_delta(cur_tile, custom_waypoint_tile)
			sig_txt += "  •  ⌖ PIN %dm %s" % [int(roundf(wpd.length() * 5.0)), _compass_dir(wpd)]
	info_label.text = (
		"%s  •  %s  •  [%s]%s%s\n" % [String(body_data["name"]).to_upper(), String(appearance.get("sub_name", "WORLD")).to_upper(), zone_tag, skiff_tag, coop_txt]
		+ "%s  •  PWR %+d (%s)  •  SILO %d/%d %s  •  FUEL %d/%d%s\n" % [String(appearance.get("quirk", "")).to_upper(), pwr, pwr_state, pend_ore, int(stats["ore_cap"]), ore_sym, pend_fuel, int(stats["fuel_cap"]), sig_txt]
		+ "HOLD %d/%d (Fe:%d Ti:%d Cry:%d)%s" % [
			UniverseState.get_cargo_used(), UniverseState.get_cargo_cap(),
			int(UniverseState.inventory.get("iron", 0)),
			int(UniverseState.inventory.get("titanium", 0)),
			int(UniverseState.inventory.get("crystal", 0)),
			suit_txt,
		]
	)

	var pad_pos := _tile_center(assigned_pad_tile)
	var term_pos := _tile_center(terminal_tile)
	_near_cave_dict = {}
	_near_relic_dict = {}
	_near_tower_dict = {}
	_near_wreck_dict = {}
	if continent_map != null:
		var near_secs: Array = continent_map.get_nearby_macro_sectors(cur_tile, 1)
		for sec in near_secs:
			for cv in sec.get("caves", []):
				if continent_map.wrapped_world_delta(astronaut_pos, _tile_center(cv["tile"]), TILE_SIZE).length() < TILE_SIZE * 1.65:
					_near_cave_dict = cv
					break
			for st in sec.get("signal_towers", []):
				if not bool(st.get("scanned", false)) and continent_map.wrapped_world_delta(astronaut_pos, _tile_center(st["tile"]), TILE_SIZE).length() < TILE_SIZE * 1.85:
					_near_tower_dict = st
					break
			for rl in sec.get("relics", []):
				if not bool(rl.get("scanned", false)) and continent_map.wrapped_world_delta(astronaut_pos, _tile_center(rl["tile"]), TILE_SIZE).length() < TILE_SIZE * 1.75:
					_near_relic_dict = rl
					break
		for wl in continent_map.apex_wreck_lairs:
			if not bool(wl.get("salvaged", false)) and continent_map.wrapped_world_delta(astronaut_pos, _tile_center(wl["tile"]), TILE_SIZE).length() < TILE_SIZE * 2.25:
				_near_wreck_dict = wl
				break
	var near_relic := not _near_relic_dict.is_empty()
	var near_tower := not _near_tower_dict.is_empty()
	var near_wreck := not _near_wreck_dict.is_empty()
	var d_pad_hud: float = continent_map.wrapped_world_delta(astronaut_pos, pad_pos, TILE_SIZE).length() if continent_map != null else astronaut_pos.distance_to(pad_pos)
	var d_term_hud: float = astronaut_pos.distance_to(term_pos)
	var near_term := d_term_hud < TILE_SIZE * 1.15 and d_term_hud < d_pad_hud
	var near_pad := d_pad_hud < TILE_SIZE * 1.60
	var near_cave := not _near_cave_dict.is_empty()
	_near_ground_fab = _is_near_ground_fabricator()
	_near_fob_pad_tile = _find_nearby_fob_pad(astronaut_pos, TILE_SIZE * 2.1)
	var near_fob := _near_fob_pad_tile != Vector2i(-999, -999)
	var d_skiff_now: float = (continent_map.wrapped_world_delta(astronaut_pos, skiff_world_pos, TILE_SIZE).length() if continent_map != null else astronaut_pos.distance_to(skiff_world_pos)) if skiff_deployed else 9999.0
	var near_parked_skiff := (not on_skiff_deck) and skiff_deployed and d_skiff_now < TILE_SIZE * 2.2

	var act_k := InputBindings.hint("E", "A")
	var mine_k := InputBindings.hint("F", "X")
	var wpn_k := InputBindings.hint("Q", "D→")
	var scan_k := InputBindings.hint("R", "LB")
	var skiff_k := InputBindings.hint("V", "L3")
	var map_k := InputBindings.hint("M", "VIEW")
	var bld_k := InputBindings.hint("B", "Y")
	var slv_k := InputBindings.hint("X", "R3")
	var back_k := InputBindings.hint("ESC", "B")
	var psig := ""
	if surface_build_mode:
		psig = "none"
		btn_primary.visible = false
	elif near_term:
		psig = "term"
		btn_primary.text = "✦ COLLECT [%s]" % act_k
		btn_primary.visible = true
	elif near_fob:
		psig = "fob"
		btn_primary.text = "★ FOB TERMINAL [%s]" % act_k
		btn_primary.visible = true
	elif _near_ground_fab:
		psig = "gfab"
		btn_primary.text = "⚙ GROUND FAB [%s]" % act_k
		btn_primary.visible = true
	elif on_skiff_deck:
		psig = "dismount"
		btn_primary.text = "↓ DISMOUNT ZEPHYR [%s]" % act_k
		btn_primary.visible = true
	elif near_pad:
		psig = "pad"
		btn_primary.text = "▲ LAUNCH [%s]" % act_k
		btn_primary.visible = true
	elif near_parked_skiff:
		psig = "skiff"
		btn_primary.text = "☸ BOARD ZEPHYR [%s]" % act_k
		btn_primary.visible = true
	elif near_cave:
		psig = "cave"
		btn_primary.text = "▼ ENTER %s [%s]" % [String(_near_cave_dict.get("name", "CAVE")).to_upper().left(14), act_k]
		btn_primary.visible = true
	elif near_tower:
		psig = "tower"
		btn_primary.text = "◈ TRIANGULATE SIGNAL [%s]" % act_k
		btn_primary.visible = true
	elif near_wreck:
		psig = "wreck"
		btn_primary.text = "★ SALVAGE APEX WRECK [%s]" % act_k
		btn_primary.visible = true
	elif near_relic:
		psig = "relic"
		btn_primary.text = "★ SCAN RELIC [%s]" % act_k
		btn_primary.visible = true
	else:
		psig = "none"
		btn_primary.visible = false

	if psig != _last_primary_sig:
		_last_primary_sig = psig
		var pcol := TerminalUI.ACCENT_CYAN if (psig == "tower" or psig == "skiff" or psig == "dismount") else (TerminalUI.ACCENT_VIOLET if (psig == "cave" or psig == "relic" or psig == "gfab") else (TerminalUI.ACCENT_AMBER if (psig == "term" or psig == "wreck") else TerminalUI.ACCENT_GREEN))
		TerminalUI.style_pill_button(btn_primary, pcol, true)
	if btn_skiff != null:
		btn_skiff.visible = not surface_build_mode
		if in_skiff:
			btn_skiff.text = "🔫 WALK DECK (COAST) [%s]" % skiff_k
		elif on_skiff_deck:
			btn_skiff.text = "☸ TAKE HELM [%s]" % skiff_k
		elif skiff_deployed:
			btn_skiff.text = ("☸ BOARD ZEPHYR [%s]" % skiff_k) if near_parked_skiff else (("⚡ RECALL ZEPHYR [%s]" % skiff_k) if (near_pad or near_fob) else ("⌖ ZEPHYR %dm" % int(roundf(d_skiff_now / TILE_SIZE * 5.0))))
		else:
			btn_skiff.text = ("⚡ OFFLOAD ZEPHYR [%s]" % skiff_k) if (near_pad or near_fob) else ("⚡ ZEPHYR (AT SHIP)")
	if btn_continent_map != null:
		btn_continent_map.visible = not surface_build_mode
		btn_continent_map.text = "🗺 CONTINENT [%s]" % map_k
	if btn_build_mode != null:
		btn_build_mode.text = "🔨 BUILD MODE [%s]" % bld_k
	if btn_salvage != null:
		btn_salvage.text = "✕ SALVAGE [%s]" % slv_k
	if btn_build_done != null:
		btn_build_done.text = "✓ DONE [%s]" % back_k

	btn_mine.visible = (not surface_build_mode) and (mining_surface_idx >= 0 or drill_target_tile != Vector2i(-999, -999))
	if not btn_mine.visible:
		dock_mining_held = false
	if mining_surface_idx >= 0:
		btn_mine.text = "⛏ MINING..." if is_mining_surface else ("⛏ MINE [%s]" % mine_k)
	elif drill_target_tile != Vector2i(-999, -999):
		btn_mine.text = "⛏ DRILLING..." if is_drilling_wall else ("⛏ DRILL WALL [%s]" % mine_k)
	btn_collect.visible = (not surface_build_mode) and (pend_ore > 0 or pend_fuel >= 1) and not near_term
	if btn_collect.visible:
		btn_collect.text = (InputBindings.btn("✦ +%d %s" % [pend_ore, ore_sym], "C", "")) if pend_ore > 0 else (InputBindings.btn("✦ +%d FUEL" % pend_fuel, "C", ""))
	if combat != null and btn_weapon != null:
		var wd: Dictionary = combat.get_weapon_def()
		var wsig := "%s|%d" % [String(combat.active_weapon), InputBindings.device_change_seq]
		if wsig != _last_weapon_sig:
			_last_weapon_sig = wsig
			btn_weapon.text = "⚡ %s [%s]" % [String(wd.get("name", "Pulse Blaster")).to_upper(), wpn_k]
			TerminalUI.style_pill_button(btn_weapon, wd.get("color", TerminalUI.ACCENT_CYAN), true)
		btn_scan.text = ("◎ BIO-SCAN [%s]" % scan_k) if combat.scan_cooldown <= 0.0 else "◎ SCAN %.0fs" % ceilf(combat.scan_cooldown)

	var alert_txt := ""
	if toast_timer > 0.0:
		alert_txt = toast_text
	elif demolish_mode:
		alert_txt = ("SALVAGE MODE: POINT R-STICK & [A] ON ANY MODULE (50%% REFUND)  •  [B] CANCEL" if InputBindings.using_gamepad else "SALVAGE MODE: CLICK ANY MODULE FOR 50%% REFUND  •  [RMB/ESC] CANCEL")
	elif selected_building != "":
		var bdef: Dictionary = GameCatalog.BUILDINGS[selected_building]
		var place_hint := "AIM & [A] PLACE  •  [D-PAD L/R] PICK  •  [B] CANCEL" if InputBindings.using_gamepad else "CLICK SAFE COLONY GROUND  •  [RMB/ESC] CANCEL"
		alert_txt = "BUILD %s (Fe:%d Ti:%d Cry:%d) — %s" % [String(bdef["name"]).to_upper(), int(bdef["cost_iron"]), int(bdef["cost_titanium"]), int(bdef["cost_crystal"]), place_hint]
	bottom_panel.visible = (alert_txt != "")
	if bottom_panel.visible:
		prompt_label.text = alert_txt


func _draw() -> void:
	if surface_map.is_empty():
		return

	var ga: Color = appearance.get("ground_a", biome_def["ground_a"])
	var gb: Color = appearance.get("ground_b", biome_def["ground_b"])
	var wga: Color = appearance.get("wild_ground_a", ga.darkened(0.06))
	var wgb: Color = appearance.get("wild_ground_b", gb.darkened(0.08))
	var wc: Color = appearance.get("wall", biome_def["wall"])
	var acc_col: Color = appearance.get("accent", Color(0.32, 0.90, 1.0))
	var font := ThemeDB.fallback_font
	var pulse := 0.5 + 0.5 * sin(_anim_t * 4.5)
	var ground_tiles: Array = tileset_pack.get("ground_tiles", [])
	var cliff_face_tiles: Array = tileset_pack.get("cliff_face_tiles", [])
	var rock_outcrop_tiles: Array = tileset_pack.get("rock_outcrop_tiles", [])
	var mesa_top_tiles: Array = tileset_pack.get("mesa_top_tiles", [])
	var mesa_top_tex: Texture2D = tileset_pack.get("mesa_top", null)
	var cave_arch_tex: Texture2D = tileset_pack.get("cave_arch", null)
	var prop_texs: Array = tileset_pack.get("props", [])
	var ink_col: Color = tileset_pack.get("ink", Color(0.14, 0.10, 0.08))
	var shadow_col: Color = tileset_pack.get("shadow_col", Color(0.08, 0.05, 0.04, 0.34))
	var hi_col: Color = tileset_pack.get("highlight", Color(0.95, 0.85, 0.65))
	var rim_mid: Color = tileset_pack.get("rim_mid", wc)

	# Unclamped viewport culling so seamless N/S/E/W torus wrap renders smoothly across all 4 meridians at 60+ FPS!
	var vp_half := (get_viewport_rect().size / maxf(0.25, camera.zoom.x)) * 0.5 + Vector2(TILE_SIZE * 2.5, TILE_SIZE * 2.5)
	var vx0 := int(floor((camera.position.x - vp_half.x) / TILE_SIZE))
	var vx1 := int(ceil((camera.position.x + vp_half.x) / TILE_SIZE))
	var vy0 := int(floor((camera.position.y - vp_half.y) / TILE_SIZE))
	var vy1 := int(ceil((camera.position.y + vp_half.y) / TILE_SIZE))

	var pads: Array = surface_map.get("pad_tiles", [surface_map["pad_tile"]])
	var pad_labels := ["PAD A", "PAD B", "PAD C", "PAD D"]
	var visible_caves: Array[Dictionary] = []
	var visible_chunks: Array[Dictionary] = continent_map.ensure_chunks_for_rect(vx0, vx1, vy0, vy1) if continent_map != null else []
	# Pre-fetch visible tile window (+2px border for cliff/shadow neighbor checks) in ONE bulk pass (zero per-tile get_chunk/LRU overhead!)
	var wx0 := vx0 - 2
	var wy0 := vy0 - 2
	var win_w := (vx1 + 1) - wx0 + 1
	var win_h := (vy1 + 1) - wy0 + 1
	if continent_map != null:
		_tile_win_buf = continent_map.fill_tile_window(wx0, wy0, win_w, win_h, _tile_win_buf)
	var use_win := (continent_map != null and _tile_win_buf.size() == win_w * win_h)

	for y in range(vy0, vy1 + 1):
		var row_c := (y - wy0) * win_w
		var row_n1 := (y - 1 - wy0) * win_w
		var row_n2 := (y - 2 - wy0) * win_w
		var row_s1 := (y + 1 - wy0) * win_w
		for x in range(vx0, vx1 + 1):
			var tc := Vector2i(x, y)
			var wtc: Vector2i = continent_map.wrap_tile(tc) if continent_map != null else tc
			var rect := Rect2(x * TILE_SIZE, y * TILE_SIZE, TILE_SIZE, TILE_SIZE)
			var cx_i := x - wx0
			var tval: int = _tile_win_buf[row_c + cx_i] if use_win else _get_world_tile(tc)
			var thash := absi(wtc.x * 73 + wtc.y * 151 + body_index * 31)
			if tval == 1:
				var north_rock: bool = (_tile_win_buf[row_n1 + cx_i] == 1) if use_win else (_get_world_tile(Vector2i(x, y - 1)) == 1)
				var south_rock: bool = (_tile_win_buf[row_s1 + cx_i] == 1) if use_win else (_get_world_tile(Vector2i(x, y + 1)) == 1)
				var west_rock: bool = (_tile_win_buf[row_c + cx_i - 1] == 1) if use_win else (_get_world_tile(Vector2i(x - 1, y)) == 1)
				var east_rock: bool = (_tile_win_buf[row_c + cx_i + 1] == 1) if use_win else (_get_world_tile(Vector2i(x + 1, y)) == 1)
				var is_isolated := (not north_rock and not south_rock and not west_rock and not east_rock)
				if is_isolated and not rock_outcrop_tiles.is_empty():
					# Render isolated 1x1 rock as an organic multi-boulder outcrop over natural terrain (no boxy cubes!)
					if not ground_tiles.is_empty():
						var bg_g: Texture2D = ground_tiles[thash % ground_tiles.size()]
						var bg_mod := Color(0.91, 0.93, 0.97, 1.0) if _is_in_safe_zone(tc) else Color.WHITE
						draw_texture_rect(bg_g, rect, false, bg_mod)
					var otex: Texture2D = rock_outcrop_tiles[thash % rock_outcrop_tiles.size()]
					draw_texture_rect(otex, Rect2(rect.position - Vector2(4.0, 5.0), Vector2(TILE_SIZE + 8.0, TILE_SIZE + 8.0)), false)
				else:
					if not south_rock and not cliff_face_tiles.is_empty():
						var ctex: Texture2D = cliff_face_tiles[thash % cliff_face_tiles.size()]
						draw_texture_rect(ctex, rect, false)
					elif not mesa_top_tiles.is_empty():
						var mtex: Texture2D = mesa_top_tiles[thash % mesa_top_tiles.size()]
						draw_texture_rect(mtex, rect, false)
					elif mesa_top_tex != null:
						draw_texture_rect(mesa_top_tex, rect, false)
					else:
						draw_rect(rect, wc)
					# Soft painterly mesa rim highlights & warm-dark outer bevels (zero harsh black boxes!)
					var edge_dark := Color(ink_col.r, ink_col.g, ink_col.b, 0.72)
					if not north_rock:
						draw_rect(Rect2(rect.position, Vector2(TILE_SIZE, 2.0)), edge_dark)
						draw_rect(Rect2(rect.position + Vector2(2.0, 2.0), Vector2(TILE_SIZE - 4.0, 2.5)), Color(hi_col.r, hi_col.g, hi_col.b, 0.65))
					if not west_rock:
						draw_rect(Rect2(rect.position, Vector2(2.0, TILE_SIZE)), edge_dark)
						draw_rect(Rect2(rect.position + Vector2(2.0, 2.0), Vector2(2.0, TILE_SIZE - 4.0)), Color(hi_col.r, hi_col.g, hi_col.b, 0.36))
					if not east_rock:
						draw_rect(Rect2(rect.position + Vector2(TILE_SIZE - 2.0, 0.0), Vector2(2.0, TILE_SIZE)), edge_dark)
					# Subtle outer corner chamfers where two exposed cliff sides meet open ground
					if not north_rock and not west_rock:
						draw_rect(Rect2(rect.position, Vector2(4.0, 4.0)), Color(rim_mid.r, rim_mid.g, rim_mid.b, 0.55))
					if not north_rock and not east_rock:
						draw_rect(Rect2(rect.position + Vector2(TILE_SIZE - 4.0, 0.0), Vector2(4.0, 4.0)), Color(rim_mid.r, rim_mid.g, rim_mid.b, 0.55))
			elif tval == 5:
				# Fortified Colony Safe-Zone Perimeter Wall (3/4 armored bulkhead with top lip & shadow!)
				draw_rect(rect, Color(0.09, 0.13, 0.20))
				draw_rect(Rect2(rect.position, Vector2(TILE_SIZE, 14.0)), Color(0.22, 0.30, 0.42))
				draw_rect(Rect2(rect.position + Vector2(2.0, 2.0), Vector2(TILE_SIZE - 4.0, 3.0)), Color(0.45, 0.85, 0.98, 0.55))
				draw_rect(Rect2(rect.position + Vector2(3.0, 16.0), Vector2(TILE_SIZE - 6.0, TILE_SIZE - 20.0)), Color(0.14, 0.20, 0.30))
				draw_line(rect.position + Vector2(6.0, 27.0), rect.position + Vector2(TILE_SIZE - 6.0, 27.0), Color(0.32, 0.88, 1.0, 0.42), 2.0)
				draw_rect(Rect2(rect.position + Vector2(0.0, TILE_SIZE - 3.0), Vector2(TILE_SIZE, 3.0)), ink_col)
			else:
				var is_wild := (tval == 6 or tval == 7)
				if not ground_tiles.is_empty():
					var gtex: Texture2D = ground_tiles[thash % ground_tiles.size()]
					var g_mod := Color.WHITE if is_wild else Color(0.91, 0.93, 0.97, 1.0)
					draw_texture_rect(gtex, rect, false, g_mod)
				else:
					var base_g := (wga if ((x + y) % 2 == 0) else wgb) if is_wild else (ga if ((x + y) % 2 == 0) else gb)
					draw_rect(rect, base_g)
				# Grounded 3/4 cliff & wall cast drop-shadows onto adjacent terrain (skip isolated boulders since they carry their own oval shadow!)
				var north_t: int = _tile_win_buf[row_n1 + cx_i] if use_win else _get_world_tile(Vector2i(x, y - 1))
				var nw_rock: bool = (_tile_win_buf[row_n1 + cx_i - 1] == 1) if use_win else (_get_world_tile(Vector2i(x - 1, y - 1)) == 1)
				var ne_rock: bool = (_tile_win_buf[row_n1 + cx_i + 1] == 1) if use_win else (_get_world_tile(Vector2i(x + 1, y - 1)) == 1)
				var n2_rock: bool = (_tile_win_buf[row_n2 + cx_i] == 1) if use_win else (_get_world_tile(Vector2i(x, y - 2)) == 1)
				if north_t == 5 or (north_t == 1 and (nw_rock or ne_rock or n2_rock)):
					draw_rect(Rect2(rect.position, Vector2(TILE_SIZE, 9.0)), shadow_col)
					draw_rect(Rect2(rect.position, Vector2(TILE_SIZE, 3.0)), Color(ink_col.r, ink_col.g, ink_col.b, 0.42))
				var west_t: int = _tile_win_buf[row_c + cx_i - 1] if use_win else _get_world_tile(Vector2i(x - 1, y))
				var w2_rock: bool = (_tile_win_buf[row_c + cx_i - 2] == 1) if use_win else (_get_world_tile(Vector2i(x - 2, y)) == 1)
				var sw_rock: bool = (_tile_win_buf[row_s1 + cx_i - 1] == 1) if use_win else (_get_world_tile(Vector2i(x - 1, y + 1)) == 1)
				if west_t == 1 and (w2_rock or nw_rock or sw_rock):
					draw_rect(Rect2(rect.position, Vector2(4.0, TILE_SIZE)), Color(shadow_col.r, shadow_col.g, shadow_col.b, 0.24))
				if selected_building != "" and tval == 0:
					draw_rect(rect, Color(0.45, 0.90, 1.0, 0.14), false, 1.0)

			if tval == 4:
				# Open Illuminated Overworld Gate Threshold!
				draw_rect(rect.grow(-2.0), Color(0.10, 0.22, 0.26, 0.72))
				draw_rect(rect.grow(-2.0), Color(0.28, 0.96, 0.72, 0.80), false, 1.8)
				if font != null and (tc == Vector2i(11, 0) or tc == Vector2i(23, 9)):
					draw_string(font, rect.position + Vector2(-28.0, -8.0 if y == 0 else 54.0), "OVERWORLD GATE →", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, TerminalUI.ACCENT_GREEN)
			elif tval == 2:
				var pidx := pads.find(tc)
				var is_mine := (pidx == assigned_pad_index)
				draw_rect(rect.grow(-2.0), Color(0.11, 0.15, 0.22))
				draw_rect(rect.grow(-5.0), Color(0.16, 0.22, 0.30))
				draw_rect(rect.grow(-5.0), Color(0.32, 0.96, 0.68, 0.92) if is_mine else Color(0.96, 0.78, 0.22, 0.62), false, 2.0)
				if font != null and pidx >= 0 and pidx < pad_labels.size():
					draw_string(font, rect.position + Vector2(6.0, rect.size.y - 6.0), pad_labels[pidx], HORIZONTAL_ALIGNMENT_LEFT, -1, 8, Color(0.75, 0.88, 1.0, 0.72))
			elif tval == 3:
				visible_caves.append({"tile": tc, "rect": rect})
			elif tval == 7:
				# Wild Exterior Drop-Zone (M8 Raiders)
				var dc := rect.get_center()
				draw_arc(dc, TILE_SIZE * 0.52, 0.0, TAU, 24, Color(1.0, 0.38, 0.28, 0.55 + pulse * 0.25), 2.0, true)
				if font != null:
					draw_string(font, dc + Vector2(-46.0, -28.0), "EXTERIOR DROP-ZONE", HORIZONTAL_ALIGNMENT_LEFT, -1, 9, Color(1.0, 0.52, 0.42, 0.85))

	# Draw Recessed Stacked-Stone Seismic Cave Hillside Archways for ALL visible Regional Caves!
	for vc in visible_caves:
		var crect: Rect2 = vc["rect"]
		var ctile: Vector2i = vc["tile"]
		var c := crect.get_center()
		if cave_arch_tex != null:
			var arch_rect := Rect2(crect.position - Vector2(26.0, 34.0), Vector2(96.0, 88.0))
			draw_texture_rect(cave_arch_tex, arch_rect, false)
			draw_circle(c + Vector2(0.0, -4.0), 15.0, Color(acc_col.r, acc_col.g, acc_col.b, 0.14 + pulse * 0.08))
		else:
			draw_circle(c, TILE_SIZE * 0.42, Color(0.04, 0.03, 0.07))
			draw_arc(c, TILE_SIZE * 0.42, 0.0, TAU, 24, Color(0.84, 0.48, 1.0, 0.88), 2.4)
		if font != null:
			var cname := "SEISMIC CAVE"
			if continent_map != null:
				var wct: Vector2i = continent_map.wrap_tile(ctile)
				var sec: Dictionary = continent_map.get_macro_sector(continent_map.macro_coord_for_tile(wct))
				for cv in sec.get("caves", []):
					if cv["tile"] == wct:
						cname = String(cv["name"]).to_upper()
						break
			draw_string(font, c + Vector2(-48.0, -38.0), cname, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0.95, 0.88, 1.0))

	# Draw Grounded 3/4 Biome Props (Colony collar + Lazy outer ContinentMap chunk props!)
	if not prop_texs.is_empty():
		var cull_rect := Rect2(
			Vector2(vx0 * TILE_SIZE - TILE_SIZE, vy0 * TILE_SIZE - TILE_SIZE),
			Vector2((vx1 - vx0 + 3) * TILE_SIZE, (vy1 - vy0 + 3) * TILE_SIZE)
		)
		for wp in wild_props:
			var ppos: Vector2 = wp["pos"]
			if not cull_rect.has_point(ppos):
				continue
			var pidx: int = clampi(int(wp["prop_idx"]), 0, prop_texs.size() - 1)
			var psz: Vector2 = wp["size"]
			var ptex: Texture2D = prop_texs[pidx]
			draw_texture_rect(ptex, Rect2(ppos - Vector2(psz.x * 0.5, psz.y * 0.68), psz), false)
		for ch in visible_chunks:
			for cp in ch["props"]:
				var cpt: Vector2i = cp["tile"]
				if cpt.x >= -14 and cpt.x <= 37 and cpt.y >= -12 and cpt.y <= 29:
					continue
				var cpos := _wrap_world_pos_near(_tile_center(cpt), camera.position)
				if not cull_rect.has_point(cpos):
					continue
				var pidx := clampi(int(cp["kind"]), 0, prop_texs.size() - 1)
				var ptex: Texture2D = prop_texs[pidx]
				draw_texture_rect(ptex, Rect2(cpos - Vector2(19.0, 26.0), Vector2(38.0, 40.0)), false)

	# Track B1: Regional Visual Cues & Biome-Shifted Flora / Lush Tree Groves (zero collision traps!)
	if not _flora_textures.is_empty() and continent_map != null:
		var flora_cull := Rect2(
			Vector2(vx0 * TILE_SIZE - TILE_SIZE, vy0 * TILE_SIZE - TILE_SIZE),
			Vector2((vx1 - vx0 + 3) * TILE_SIZE, (vy1 - vy0 + 3) * TILE_SIZE)
		)
		var is_lush_b := String(body_data.get("biome", "")) == "lush"
		for ch in visible_chunks:
			var ch_ox: int = int(ch.get("cx", 0)) * 16
			var ch_oy: int = int(ch.get("cy", 0)) * 16
			var sec_ch: Dictionary = continent_map.get_macro_sector(continent_map.macro_coord_for_tile(Vector2i(ch_ox + 8, ch_oy + 8)))
			var arch_ch: String = String(sec_ch.get("archetype", "open_plains"))
			var flora_count: int = (6 if arch_ch == "open_plains" else 4) if is_lush_b else (3 if arch_ch == "open_plains" else 2)
			for fi in range(flora_count):
				var fh := absi((ch_ox + fi * 13) * 73856093 ^ (ch_oy + fi * 29) * 19349663 ^ body_index * 83492791)
				var lx := (fh % 14) + 1
				var ly := ((fh >> 5) % 14) + 1
				var ftc := Vector2i(ch_ox + lx, ch_oy + ly)
				if _is_in_safe_zone(ftc) or outposts_by_tile.has(ftc):
					continue
				if _get_world_tile(ftc) != 6:
					continue
				var fpos := _wrap_world_pos_near(_tile_center(ftc), camera.position)
				if not flora_cull.has_point(fpos):
					continue
				if arch_ch == "ruin_shelf" and (fi % 2 == 0):
					# Ancient weathered flagstones cue
					draw_rect(Rect2(fpos - Vector2(14.0, 10.0), Vector2(28.0, 20.0)), Color(0.55, 0.48, 0.72, 0.24))
					draw_rect(Rect2(fpos - Vector2(14.0, 10.0), Vector2(28.0, 20.0)), Color(0.76, 0.56, 1.0, 0.32), false, 1.2)
				elif arch_ch == "crater_basin" and (fi % 2 == 0):
					draw_arc(fpos, 18.0, 0.0, TAU, 16, Color(0.08, 0.08, 0.12, 0.42), 2.4, true)
					draw_arc(fpos, 14.0, 0.0, TAU, 16, Color(hi_col.r, hi_col.g, hi_col.b, 0.22), 1.2, true)
				elif arch_ch == "toxic_fault" and (fi % 2 == 0):
					draw_line(fpos - Vector2(14.0, -6.0), fpos + Vector2(14.0, 6.0), Color(0.56, 1.0, 0.24, 0.45), 2.6, true)
					draw_line(fpos - Vector2(6.0, 10.0), fpos + Vector2(8.0, -8.0), Color(0.86, 1.0, 0.34, 0.35), 1.5, true)
				else:
					var ftex: ImageTexture = _flora_textures[fh % _flora_textures.size()]
					var fscale := 1.15 if (is_lush_b and arch_ch == "open_plains") else 0.95
					var fsz := Vector2(40.0, 44.0) * fscale
					draw_texture_rect(ftex, Rect2(fpos - Vector2(fsz.x * 0.5, fsz.y * 0.76), fsz), false)

	# Wild Overworld Mineral Outcrops (streamed lazily from visible 16x16 chunks!)
	var active_id := String(_active_minable_node.get("id", ""))
	for ch in visible_chunks:
		for sn in ch["nodes"]:
			if bool(sn.get("mined", false)):
				continue
			var sp := _wrap_world_pos_near(_tile_center(sn["tile"]), camera.position)
			var otype := String(sn["ore_type"])
			var ocol: Color = GameCatalog.ORES.get(otype, {}).get("color", Color.WHITE)
			var is_t := (String(sn["id"]) == active_id and active_id != "")
			draw_circle(sp, 14.0 if is_t else 11.0, Color(ocol.r, ocol.g, ocol.b, 0.22 + pulse * 0.12))
			draw_arc(sp, 11.0, 0.0, TAU, 6, ocol, 2.2 if is_t else 1.5, true)
			draw_circle(sp, 5.5, ocol.lightened(0.25))
			if is_t and font != null:
				draw_string(font, sp + Vector2(-28.0, -18.0), "%s [F]" % otype.to_upper(), HORIZONTAL_ALIGNMENT_LEFT, -1, 9, ocol)
	if is_mining_surface and not _active_minable_node.is_empty():
		var tp := _tile_center(_active_minable_node["tile"])
		draw_line(astronaut_pos, tp, Color(1.0, 0.78, 0.28, 0.90), 3.0, true)
		draw_line(astronaut_pos, tp, Color(1.0, 0.96, 0.76, 0.95), 1.3, true)
	elif drill_target_tile != Vector2i(-999, -999) and ship_anim_phase == "":
		var dp := _tile_center(drill_target_tile)
		var drect := Rect2(drill_target_tile.x * TILE_SIZE + 2.0, drill_target_tile.y * TILE_SIZE + 2.0, TILE_SIZE - 4.0, TILE_SIZE - 4.0)
		draw_rect(drect, Color(1.0, 0.68, 0.22, 0.24 if is_drilling_wall else 0.12))
		draw_rect(drect, Color(1.0, 0.76, 0.28, 0.85 if is_drilling_wall else 0.45), false, 2.0 if is_drilling_wall else 1.4)
		if is_drilling_wall:
			draw_line(astronaut_pos, dp, Color(1.0, 0.62, 0.18, 0.92), 3.4, true)
			draw_line(astronaut_pos, dp, Color(1.0, 0.96, 0.78, 0.98), 1.4, true)
			draw_circle(dp, 5.0 + 3.0 * sin(_anim_t * 36.0), Color(1.0, 0.84, 0.34, 0.85))
		if drill_progress > 0.01:
			draw_arc(dp, 15.0, -PI * 0.5, -PI * 0.5 + TAU * clampf(drill_progress, 0.0, 1.0), 24, Color(1.0, 0.82, 0.28, 0.95), 3.0, true)
		elif font != null:
			draw_string(font, dp + Vector2(-24.0, -24.0), "DRILL [%s]" % InputBindings.hint("F", "X"), HORIZONTAL_ALIGNMENT_LEFT, -1, 9, Color(1.0, 0.82, 0.36, 0.88))

	# Scannable Regional Monoliths, Signal Relay Towers & Apex Wreck Lairs from nearby Macro-Sectors!
	var world_act_k := InputBindings.hint("E", "A")
	if continent_map != null:
		var near_secs: Array = continent_map.get_nearby_macro_sectors(_world_to_tile(astronaut_pos), 1)
		for sec in near_secs:
			for relic in sec.get("relics", []):
				var rp := _wrap_world_pos_near(_tile_center(relic["tile"]), camera.position)
				var scanned := bool(relic.get("scanned", false))
				var rcol := Color(0.45, 0.55, 0.65, 0.55) if scanned else Color(0.84, 0.48, 1.0, 0.92)
				draw_circle(rp, 22.0, Color(rcol.r, rcol.g, rcol.b, 0.14 if not scanned else 0.04))
				draw_rect(Rect2(rp - Vector2(9.0, 16.0), Vector2(18.0, 32.0)), Color(0.10, 0.08, 0.18))
				draw_rect(Rect2(rp - Vector2(9.0, 16.0), Vector2(18.0, 32.0)), rcol, false, 2.2)
				if font != null:
					draw_string(font, rp + Vector2(-42.0, -22.0), "MONOLITH [SCANNED]" if scanned else ("★ ANCIENT MONOLITH [%s]" % world_act_k), HORIZONTAL_ALIGNMENT_LEFT, -1, 9, rcol)
			for st in sec.get("signal_towers", []):
				var sp := _wrap_world_pos_near(_tile_center(st["tile"]), camera.position)
				var scanned := bool(st.get("scanned", false))
				var scol := Color(0.42, 0.52, 0.60, 0.55) if scanned else Color(0.28, 0.92, 1.0, 0.95)
				if not scanned:
					draw_arc(sp, 18.0 + pulse * 18.0, 0.0, TAU, 24, Color(scol.r, scol.g, scol.b, 0.55 - pulse * 0.35), 1.8, true)
				draw_line(sp + Vector2(0.0, 14.0), sp + Vector2(0.0, -18.0), scol, 3.0)
				draw_circle(sp + Vector2(0.0, -18.0), 5.0, scol)
				draw_rect(Rect2(sp + Vector2(-10.0, 8.0), Vector2(20.0, 8.0)), Color(0.10, 0.16, 0.24))
				draw_rect(Rect2(sp + Vector2(-10.0, 8.0), Vector2(20.0, 8.0)), scol, false, 1.6)
				if font != null:
					draw_string(font, sp + Vector2(-46.0, -26.0), "SIGNAL RELAY [LOCKED]" if scanned else ("◈ SIGNAL TOWER [%s]" % world_act_k), HORIZONTAL_ALIGNMENT_LEFT, -1, 9, scol)
		for wl in continent_map.apex_wreck_lairs:
			var wp := _wrap_world_pos_near(_tile_center(wl["tile"]), camera.position)
			var salv := bool(wl.get("salvaged", false))
			var wcol := Color(0.45, 0.52, 0.58, 0.55) if salv else Color(0.62, 1.0, 0.26, 0.95)
			draw_arc(wp, 78.0, 0.0, TAU, 36, Color(0.52, 1.0, 0.22, 0.30 if not salv else 0.09), 2.2, true)
			draw_circle(wp, 34.0, Color(wcol.r, wcol.g, wcol.b, 0.14 if not salv else 0.05))
			draw_set_transform(wp, -0.35, Vector2(1.45, 1.45))
			draw_texture_rect(ship_tex, Rect2(-Vector2(20.0, 20.0), Vector2(40.0, 40.0)), false, Color(0.55, 0.52, 0.48, 0.92))
			draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
			if not salv:
				draw_circle(wp + Vector2(14.0, -10.0), 5.0 + pulse * 4.0, Color(0.62, 1.0, 0.24, 0.72))
			if font != null:
				var wlbl := "WRECKAGE [SALVAGED]" if salv else ("☠ %s [%s]" % [String(wl.get("name", "DOWNED CORVETTE WRECK")), world_act_k])
				draw_string(font, wp + Vector2(-68.0, -36.0), wlbl, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, wcol)

	# Live Local Power Grid Conduits (strict 12-tile micro-grid radius!) & Outpost Buildings
	var live_stats := _cached_stats if not _cached_stats.is_empty() else UniverseState.compute_outpost_yield(UniverseState.current_gx, UniverseState.current_gy, body_index)
	var bldg_powered_map: Dictionary = live_stats.get("bldg_powered", {})
	var grid_radius_px := OutpostEconomy.POWER_GRID_RADIUS_TILES * TILE_SIZE
	var solar_tiles: Array[Vector2i] = []
	for tk in outposts_by_tile.keys():
		if String(outposts_by_tile[tk].get("type", "")) == "solar_array":
			solar_tiles.append(tk)
	if not solar_tiles.is_empty():
		for tk in outposts_by_tile.keys():
			if String(outposts_by_tile[tk].get("type", "")) == "solar_array":
				if surface_build_mode:
					var sc_ring := _wrap_world_pos_near(_tile_center(tk), camera.position)
					if absf(sc_ring.x - camera.position.x) <= vp_half.x + grid_radius_px and absf(sc_ring.y - camera.position.y) <= vp_half.y + grid_radius_px:
						draw_arc(sc_ring, grid_radius_px, 0.0, TAU, 48, Color(0.28, 0.84, 1.0, 0.24), 1.5, true)
				continue
			var t_vec: Vector2i = tk
			var nearest_st := solar_tiles[0]
			var best_td := Vector2(t_vec - nearest_st).length()
			for st in solar_tiles:
				var td := Vector2(t_vec - st).length()
				if td < best_td:
					best_td = td
					nearest_st = st
			# ONLY draw conduit if within the 12-tile local micro-grid radius!
			if best_td <= OutpostEconomy.POWER_GRID_RADIUS_TILES:
				var mc := _wrap_world_pos_near(_tile_center(t_vec), camera.position)
				var sc_w := _wrap_world_pos_near(_tile_center(nearest_st), mc)
				if absf(mc.x - camera.position.x) <= vp_half.x + grid_radius_px and absf(mc.y - camera.position.y) <= vp_half.y + grid_radius_px:
					var tstr_c := "%d,%d" % [t_vec.x, t_vec.y]
					var is_link_on := bool(bldg_powered_map.get(tstr_c, true))
					var wire_col := Color(0.28, 0.84, 1.0, 0.34 + pulse * 0.16) if is_link_on else Color(1.0, 0.38, 0.22, 0.28 + pulse * 0.20)
					draw_line(sc_w, mc, wire_col, 2.0, true)

	for tile_key in outposts_by_tile.keys():
		var t: Vector2i = tile_key
		var o: Dictionary = outposts_by_tile[t]
		var bkey := String(o.get("type", "solar_array"))
		var bdef: Dictionary = GameCatalog.BUILDINGS.get(bkey, GameCatalog.BUILDINGS["solar_array"])
		var gdef := PixelSprites.get_building_glyph(bkey)
		var c := _wrap_world_pos_near(_tile_center(t), camera.position)
		if absf(c.x - camera.position.x) > vp_half.x + TILE_SIZE * 3.0 or absf(c.y - camera.position.y) > vp_half.y + TILE_SIZE * 3.0:
			continue
		var tstr_b := "%d,%d" % [t.x, t.y]
		var mod_online := bool(bldg_powered_map.get(tstr_b, true))
		var rect := Rect2(c.x - TILE_SIZE * 0.5 + 4.0, c.y - TILE_SIZE * 0.5 + 4.0, TILE_SIZE - 8.0, TILE_SIZE - 8.0)
		var col: Color = bdef["color"]
		draw_rect(rect, Color(0.06, 0.09, 0.15, 0.94))
		draw_rect(rect.grow(-3.0), Color(col.r, col.g, col.b, 0.20 if mod_online else 0.09))
		draw_rect(rect, col if mod_online else col.darkened(0.45), false, 2.0)
		if bkey == "shield_dome" and mod_online:
			draw_circle(c, TILE_SIZE * 2.85, Color(0.28, 0.88, 1.0, 0.08 + pulse * 0.04))
			draw_arc(c, TILE_SIZE * 2.85, 0.0, TAU, 36, Color(0.36, 0.92, 1.0, 0.55 + pulse * 0.25), 2.0, true)
		elif bkey == "defense_turret" and mod_online:
			var ts: Dictionary = combat.turret_states.get(t, {}) if combat != null else {}
			var tang := float(ts.get("angle", -PI * 0.5))
			var tdir := Vector2.RIGHT.rotated(tang)
			draw_arc(c, float(GameCatalog.TURRET_CONFIG.get("range", 325.0)), 0.0, TAU, 40, Color(1.0, 0.66, 0.24, 0.14), 1.2, true)
			draw_line(c, c + tdir * 16.0, Color(1.0, 0.82, 0.36), 4.0, true)
			if float(ts.get("flash", 0.0)) > 0.0:
				draw_circle(c + tdir * 18.0, 7.0, Color(1.0, 0.92, 0.52, 0.9))
		elif bkey == "warp_relay" and mod_online:
			draw_arc(c, 16.0 + pulse * 14.0, 0.0, TAU, 24, Color(0.82, 0.48, 1.0, 0.80 - pulse * 0.45), 2.0, true)
		if font != null:
			draw_string(font, c + Vector2(-7.0, 2.0), String(gdef.get("symbol", "■")), HORIZONTAL_ALIGNMENT_LEFT, -1, 15, col.lightened(0.28) if mod_online else Color(0.65, 0.42, 0.42))
			draw_string(font, rect.position + Vector2(5.0, rect.size.y - 3.0), String(bdef.get("tag", "MOD")), HORIZONTAL_ALIGNMENT_LEFT, -1, 8, Color(0.84, 0.92, 1.0, 0.82))
			if not mod_online:
				draw_string(font, rect.position + Vector2(-4.0, -5.0), "⚡ NO PWR", HORIZONTAL_ALIGNMENT_LEFT, -1, 8, Color(1.0, 0.42, 0.30, 0.95))

	# Build or Salvage cursor preview
	if demolish_mode:
		var has_mod := outposts_by_tile.has(hover_tile)
		var hrect := Rect2(hover_tile.x * TILE_SIZE, hover_tile.y * TILE_SIZE, TILE_SIZE, TILE_SIZE)
		draw_rect(hrect, Color(1.0, 0.24, 0.20, 0.36) if has_mod else Color(0.6, 0.6, 0.6, 0.14))
		draw_rect(hrect, Color(1.0, 0.34, 0.26, 0.95) if has_mod else Color(0.7, 0.7, 0.7, 0.4), false, 2.2)
	elif selected_building != "":
		var ok := _is_tile_buildable(hover_tile) and UniverseState.can_afford_building(selected_building)
		var hrect := Rect2(hover_tile.x * TILE_SIZE, hover_tile.y * TILE_SIZE, TILE_SIZE, TILE_SIZE)
		draw_rect(hrect, Color(0.28, 0.95, 0.55, 0.30) if ok else Color(1.0, 0.25, 0.25, 0.30))
		draw_rect(hrect, Color(0.35, 1.0, 0.65, 0.9) if ok else Color(1.0, 0.32, 0.32, 0.9), false, 2.0)
		if selected_building == "solar_array":
			draw_arc(hrect.get_center(), grid_radius_px, 0.0, TAU, 48, Color(0.28, 0.92, 1.0, 0.42), 1.6, true)

	# Outpost Supply Terminal (compact kiosk tucked slightly left of Pad A so larger landed spacecraft never clip!)
	var term_rect := Rect2(terminal_tile.x * TILE_SIZE + 5.0, terminal_tile.y * TILE_SIZE + 9.0, TILE_SIZE - 18.0, TILE_SIZE - 18.0)
	var ready_ore := int(floor(float(live_stats["pending_ore"])))
	var ready_fuel := int(floor(float(live_stats["pending_fuel"])))
	var has_stock := ready_ore > 0 or ready_fuel >= 1
	draw_rect(term_rect, Color(0.16, 0.24, 0.34))
	draw_rect(term_rect.grow(-4.0), Color(0.26, 0.86, 0.68) if has_stock else Color(0.32, 0.44, 0.56))
	draw_rect(term_rect, Color(0.95, 0.85, 0.30) if has_stock else Color(0.70, 0.82, 0.92), false, 2.0)
	if ready_fuel >= 1:
		draw_line(term_rect.get_center(), _tile_center(assigned_pad_tile), Color(0.32, 0.96, 0.62, 0.75), 3.0)
	if font != null:
		var term_label := ("SILO +%d [%s]" % [ready_ore, world_act_k]) if ready_ore > 0 else (("FUEL +%d [%s]" % [ready_fuel, world_act_k]) if ready_fuel >= 1 else "TERMINAL")
		draw_string(font, term_rect.position + Vector2(-18.0, -8.0), term_label, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0.98, 0.88, 0.35) if has_stock else Color(0.72, 0.85, 0.96))

	# Draw Co-op Peers' Landed Ships on their separate Pads B-D (zero stacking!) + their Astronauts!
	for pid in NetworkClient.room_peers.keys():
		var peer: Dictionary = NetworkClient.room_peers[pid]
		var p_pad_idx := absi(hash(String(pid))) % pads.size()
		if p_pad_idx == assigned_pad_index:
			p_pad_idx = (assigned_pad_index + 1) % pads.size()
		var p_pad_c := _tile_center(pads[p_pad_idx])
		var p_cls := String(peer.get("ship_class", "explorer"))
		var p_stex: Texture2D = peer_ship_textures.get(p_cls, ship_tex)
		draw_circle(p_pad_c + Vector2(0.0, 6.0), 18.0, Color(0.0, 0.0, 0.0, 0.32))
		var p_tsz := p_stex.get_size() if p_stex != null else Vector2(40.0, 40.0)
		var p_pscale := float(GameCatalog.SHIPS.get(p_cls, {}).get("pad_scale", 1.0))
		var p_ssz := p_tsz * ((76.0 * p_pscale) / maxf(1.0, maxf(p_tsz.x, p_tsz.y)))
		draw_texture_rect(p_stex, Rect2(p_pad_c - p_ssz * 0.5, p_ssz), false, Color(0.95, 0.92, 0.82))

		var rpos: Vector2 = _wrap_world_pos_near(peer.get("render_pos", Vector2.ZERO), camera.position)
		var peer_on_skiff := bool(peer.get("in_skiff", false)) or bool(peer.get("on_skiff_deck", false))
		if peer_on_skiff:
			var raw_sk_pos := Vector2(float(peer.get("skiff_x", rpos.x)), float(peer.get("skiff_y", rpos.y)))
			var p_sk_pos := _wrap_world_pos_near(raw_sk_pos, rpos)
			if p_sk_pos.distance_squared_to(rpos) > 10000.0:
				p_sk_pos = rpos
			SkiffRendererScript.draw_skiff(self, p_sk_pos, float(peer.get("render_angle", float(peer.get("angle", 0.0)))), _anim_t, 0.35, false, true, "sand_frontier")
		draw_circle(rpos + Vector2(0.0, 8.0), 7.0, Color(0.0, 0.0, 0.0, 0.32))
		draw_arc(rpos, 14.0, 0.0, TAU, 24, Color(1.0, 0.85, 0.32, 0.72), 1.6, true)
		draw_texture_rect(astronaut_tex, Rect2(rpos - Vector2(12.0, 12.0), Vector2(24.0, 24.0)), false)
		if font != null:
			draw_string(font, rpos + Vector2(-24.0, -22.0), String(peer.get("player_name", "Pilot")).to_upper(), HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(1.0, 0.88, 0.42))

	# Draw Local Ship with Animated Touchdown Descent / Launch Ascent!
	var pad_center := _wrap_world_pos_near(_tile_center(assigned_pad_tile), camera.position)
	var ship_scale := 1.0
	var ship_lift_y := 0.0
	var shadow_scale := 1.0
	var ship_alpha := 1.0
	var firing_retro := false
	if ship_anim_phase == "descending":
		var e := 1.0 - pow(1.0 - ship_anim_t, 2.6)
		ship_scale = lerpf(2.35, 1.0, e)
		ship_lift_y = lerpf(-135.0, 0.0, e)
		shadow_scale = lerpf(0.32, 1.0, e)
		firing_retro = (ship_anim_t < 0.92)
		var ring_r := lerpf(6.0, 56.0, ship_anim_t)
		var dust_c: Color = appearance.get("weather_color", Color(0.92, 0.78, 0.46))
		draw_arc(pad_center, ring_r, 0.0, TAU, 28, Color(dust_c.r, dust_c.g, dust_c.b, (1.0 - ship_anim_t) * 0.75), 3.0, true)
	elif ship_anim_phase == "ascending":
		var e := ship_anim_t * ship_anim_t
		ship_scale = lerpf(1.0, 2.45, e)
		ship_lift_y = lerpf(0.0, -165.0, e)
		shadow_scale = lerpf(1.0, 0.25, e)
		ship_alpha = 1.0 - clampf((ship_anim_t - 0.65) / 0.35, 0.0, 1.0)
		firing_retro = true
		var ring_r := lerpf(12.0, 74.0, ship_anim_t)
		draw_arc(pad_center, ring_r, 0.0, TAU, 28, Color(0.42, 0.90, 1.0, (1.0 - ship_anim_t) * 0.82), 3.2, true)

	draw_circle(pad_center + Vector2(0.0, 8.0), 30.0 * shadow_scale, Color(0.0, 0.0, 0.0, 0.38 * shadow_scale))
	var ship_draw_pos := pad_center + Vector2(0.0, ship_lift_y)
	if firing_retro:
		var fl := (24.0 + 12.0 * sin(_anim_t * 42.0)) * ship_scale
		draw_colored_polygon(PackedVector2Array([
			ship_draw_pos + Vector2(-12.0 * ship_scale, 20.0 * ship_scale),
			ship_draw_pos + Vector2(0.0, 20.0 * ship_scale + fl),
			ship_draw_pos + Vector2(12.0 * ship_scale, 20.0 * ship_scale),
		]), Color(0.32, 0.88, 1.0, 0.85 * ship_alpha))
		draw_colored_polygon(PackedVector2Array([
			ship_draw_pos + Vector2(-6.0 * ship_scale, 20.0 * ship_scale),
			ship_draw_pos + Vector2(0.0, 20.0 * ship_scale + fl * 0.62),
			ship_draw_pos + Vector2(6.0 * ship_scale, 20.0 * ship_scale),
		]), Color(1.0, 0.96, 0.78, 0.95 * ship_alpha))
	var t_raw := ship_tex.get_size() if ship_tex != null else Vector2(40.0, 40.0)
	var my_pscale := float(GameCatalog.SHIPS.get(UniverseState.active_ship_class, {}).get("pad_scale", 1.0))
	var ssz := t_raw * ((78.0 * my_pscale) / maxf(1.0, maxf(t_raw.x, t_raw.y))) * ship_scale
	draw_texture_rect(ship_tex, Rect2(ship_draw_pos - ssz * 0.5, ssz), false, Color(1.0, 1.0, 1.0, ship_alpha))
	if font != null and ship_anim_phase == "":
		draw_string(font, pad_center + Vector2(-24.0, -ssz.y * 0.5 - 8.0), "SHIP [%s]" % world_act_k, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.45, 0.92, 1.0))

	# Draw Physical Zephyr Chase Walkable Skiff (ALWAYS drawn beneath the astronaut when deployed — parked, coasting, or helmed!)
	if skiff_deployed:
		var sk_draw := _wrap_world_pos_near(skiff_world_pos, camera.position)
		var thrust_ratio := clampf(skiff_vel.length() / 360.0, 0.0, 1.0)
		if not on_skiff_deck:
			draw_arc(sk_draw, 29.0, 0.0, TAU, 28, Color(0.28, 0.94, 1.0, 0.34 + pulse * 0.22), 1.5, true)
		elif not in_skiff:
			# Subtle cyan deck perimeter indicator while free-walking on the coasting boat deck
			draw_arc(sk_draw, 32.0, 0.0, TAU, 28, Color(0.32, 0.96, 1.0, 0.22 + pulse * 0.14), 1.2, true)
		SkiffRendererScript.draw_skiff(self, sk_draw, skiff_angle, _anim_t, thrust_ratio, skiff_boost_active, in_skiff, "sand_frontier")
		if font != null:
			if not on_skiff_deck:
				var sk_lbl := "☸ ZEPHYR [%s/%s] (%d/%d)" % [world_act_k, InputBindings.hint("V", "L3"), UniverseState.get_skiff_cargo_used(), UniverseState.get_skiff_cargo_cap()]
				draw_string(font, sk_draw + Vector2(-56.0, -28.0), sk_lbl, HORIZONTAL_ALIGNMENT_LEFT, -1, 9, TerminalUI.ACCENT_CYAN)
			elif not in_skiff:
				var coast_lbl := "🔫 COASTING • [%s] HELM • [%s] DISMOUNT" % [InputBindings.hint("V", "L3"), world_act_k]
				draw_string(font, sk_draw + Vector2(-88.0, -30.0), coast_lbl, HORIZONTAL_ALIGNMENT_LEFT, -1, 9, Color(0.45, 0.96, 1.0, 0.90))

	# Draw Custom Map Waypoint Beacon & Direction Arrow when pinned!
	if has_custom_waypoint and continent_map != null:
		var wp_world := _wrap_world_pos_near(_tile_center(custom_waypoint_tile), camera.position)
		var wp_delta: Vector2 = continent_map.wrapped_world_delta(astronaut_pos, _tile_center(custom_waypoint_tile), TILE_SIZE)
		if wp_delta.length() < 520.0:
			draw_arc(wp_world, 18.0 + pulse * 6.0, 0.0, TAU, 24, Color(1.0, 0.86, 0.28, 0.85), 2.2, true)
			draw_circle(wp_world, 5.0, Color(1.0, 0.92, 0.45))
			if font != null:
				draw_string(font, wp_world + Vector2(-24.0, -24.0), "⌖ WAYPOINT", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(1.0, 0.88, 0.32))
		else:
			var wdir := wp_delta.normalized()
			var tip := astronaut_pos + wdir * 64.0
			var perp := Vector2(-wdir.y, wdir.x)
			draw_colored_polygon(PackedVector2Array([tip, tip - wdir * 12.0 + perp * 6.0, tip - wdir * 12.0 - perp * 6.0]), Color(1.0, 0.86, 0.28, 0.90))
			if font != null:
				draw_string(font, tip + Vector2(8.0, 4.0), "⌖ %dm" % int(roundf(wp_delta.length() / TILE_SIZE * 5.0)), HORIZONTAL_ALIGNMENT_LEFT, -1, 9, Color(1.0, 0.88, 0.34, 0.92))

	# Draw Local Astronaut ALWAYS ON TOP (stands physically at the Zephyr Chase bow helm OR walks the open rails firing!)
	if ship_anim_phase == "":
		draw_circle(astronaut_pos + Vector2(0.0, 8.0), 6.5 if on_skiff_deck else 8.0, Color(0.0, 0.0, 0.0, 0.32))
		if combat != null:
			if combat.suit_hit_flash > 0.0:
				draw_circle(astronaut_pos, 15.0, Color(1.0, 0.34, 0.28, 0.35))
			elif float(combat.suit_shield) > 1.0:
				var sa: float = 0.22 + 0.25 * (float(combat.suit_shield) / maxf(1.0, float(combat.suit_max_shield)))
				draw_arc(astronaut_pos, 14.5, 0.0, TAU, 24, Color(0.32, 0.90, 1.0, sa), 1.5, true)
		draw_texture_rect(astronaut_tex, Rect2(astronaut_pos - Vector2(12.0, 12.0), Vector2(24.0, 24.0)), false)
		# Twin-stick aim reticle when playing on Steam Deck / Gamepad
		if InputBindings.using_gamepad and not surface_build_mode:
			var aim_p := astronaut_pos + gamepad_aim_dir * 48.0
			var wcol: Color = combat.get_weapon_def().get("color", TerminalUI.ACCENT_CYAN) if combat != null else TerminalUI.ACCENT_CYAN
			draw_arc(aim_p, 7.0, 0.0, TAU, 16, Color(wcol.r, wcol.g, wcol.b, 0.85), 1.6, true)
			draw_circle(aim_p, 2.0, Color(1.0, 1.0, 1.0, 0.9))

	# Draw Wild Fauna, Bio-Scan Sonar Ring, Blaster & Sentry Turret Bolts!
	if combat != null:
		var combat_cull := Rect2(
			Vector2(vx0 * TILE_SIZE - TILE_SIZE * 2.0, vy0 * TILE_SIZE - TILE_SIZE * 2.0),
			Vector2((vx1 - vx0 + 5) * TILE_SIZE, (vy1 - vy0 + 5) * TILE_SIZE)
		)
		combat.draw_combat(self, combat_cull, font, _anim_t)

	for p in fx_bursts:
		var a := clampf(float(p["life"]) / maxf(float(p["max_life"]), 0.05), 0.0, 1.0)
		var col: Color = p["color"]
		col.a = a
		var g := String(p["glyph"])
		if g != "" and font != null:
			draw_string(font, p["pos"], g, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, col)
		else:
			draw_circle(p["pos"], float(p["size"]) * (0.45 + 0.55 * a), col)


func _draw_weather_overlay() -> void:
	var vp := weather_overlay.get_viewport_rect().size
	if vp.x < 64.0 or vp.y < 64.0:
		return
	var wtype := String(appearance.get("weather", "clear"))
	var wcol: Color = appearance.get("weather_color", Color.WHITE)
	var haze := float(appearance.get("haze_alpha", 0.06))
	if haze > 0.01:
		weather_overlay.draw_rect(Rect2(Vector2.ZERO, vp), Color(wcol.r, wcol.g, wcol.b, haze * 0.45))
	if wtype == "clear" or weather_particles.is_empty():
		return

	for wp in weather_particles:
		var spd := float(wp["spd"])
		var x_n := float(wp["x"])
		var y_n := float(wp["y"])
		if wtype == "dust_storm":
			x_n = fposmod(x_n + _anim_t * 0.24 * spd, 1.15) - 0.08
			y_n = fposmod(y_n + _anim_t * 0.05 * spd, 1.0)
			var pt := Vector2(x_n * vp.x, y_n * vp.y)
			weather_overlay.draw_line(pt, pt + Vector2(float(wp["sz"]) * 6.5, 2.2), Color(wcol.r, wcol.g, wcol.b, float(wp["a"])), 1.6)
		elif wtype == "smog":
			x_n = fposmod(x_n + _anim_t * 0.035 * spd, 1.24) - 0.12
			y_n = fposmod(y_n + sin(_anim_t * 0.4 + float(wp["phase"])) * 0.01, 1.0)
			weather_overlay.draw_circle(Vector2(x_n * vp.x, y_n * vp.y), float(wp["sz"]), Color(wcol.r, wcol.g, wcol.b, float(wp["a"])))
		elif wtype == "snow":
			x_n = fposmod(x_n + sin(_anim_t * 1.2 + float(wp["phase"])) * 0.02 + _anim_t * 0.04 * spd, 1.0)
			y_n = fposmod(y_n + _anim_t * 0.14 * spd, 1.0)
			weather_overlay.draw_circle(Vector2(x_n * vp.x, y_n * vp.y), float(wp["sz"]) * 0.55, Color(wcol.r, wcol.g, wcol.b, float(wp["a"])))
		elif wtype == "embers" or wtype == "plasma_sparks":
			x_n = fposmod(x_n + sin(_anim_t * 2.1 + float(wp["phase"])) * 0.015, 1.0)
			y_n = fposmod(y_n - _anim_t * 0.12 * spd, 1.0)
			weather_overlay.draw_circle(Vector2(x_n * vp.x, y_n * vp.y), float(wp["sz"]) * 0.6, Color(wcol.r, wcol.g, wcol.b, float(wp["a"])))
		else:
			# Floating spores / crystal motes
			x_n = fposmod(x_n + _anim_t * 0.03 * spd, 1.0)
			y_n = fposmod(y_n + sin(_anim_t * 0.9 + float(wp["phase"])) * 0.025, 1.0)
			weather_overlay.draw_circle(Vector2(x_n * vp.x, y_n * vp.y), float(wp["sz"]) * 0.52, Color(wcol.r, wcol.g, wcol.b, float(wp["a"])))


func _draw_minimap() -> void:
	if surface_map.is_empty():
		return
	var sz := minimap_ctrl.size
	minimap_ctrl.draw_rect(Rect2(Vector2.ZERO, sz), Color(0.035, 0.065, 0.11, 0.90))
	minimap_ctrl.draw_rect(Rect2(Vector2.ZERO, sz), TerminalUI.BORDER_CYAN, false, 1.4)
	var font := ThemeDB.fallback_font
	if font != null:
		var title_s := ("LOCAL RADAR • [%s] MAP" % InputBindings.hint("M", "VIEW")) if continent_map != null else "SURFACE RADAR"
		minimap_ctrl.draw_string(font, Vector2(8.0, 14.0), title_s, HORIZONTAL_ALIGNMENT_LEFT, -1, 9, TerminalUI.ACCENT_CYAN)

	var area := Rect2(8.0, 20.0, sz.x - 16.0, sz.y - 28.0)
	var area_c := area.get_center()
	var my_tile := astronaut_pos / TILE_SIZE
	var my_tile_i := _world_to_tile(astronaut_pos)
	var local_half_x := 64.0
	var local_half_y := local_half_x * (area.size.y / maxf(1.0, area.size.x))

	var min_x: float = float(surface_map["min_x"])
	var max_x: float = float(surface_map["max_x"])
	var min_y: float = float(surface_map["min_y"])
	var max_y: float = float(surface_map["max_y"])
	var span_x := maxf(1.0, max_x - min_x + 1.0)
	var span_y := maxf(1.0, max_y - min_y + 1.0)

	var map_pt := func(tile_v: Vector2) -> Vector2:
		if continent_map != null:
			var pw := float(continent_map.map_w)
			var ph := float(continent_map.map_h)
			var dx := fposmod(tile_v.x - my_tile.x + pw * 0.5, pw) - pw * 0.5
			var dy := fposmod(tile_v.y - my_tile.y + ph * 0.5, ph) - ph * 0.5
			return Vector2(
				area_c.x + (dx / local_half_x) * (area.size.x * 0.5),
				area_c.y + (dy / local_half_y) * (area.size.y * 0.5)
			)
		return Vector2(
			area.position.x + ((tile_v.x - min_x) / span_x) * area.size.x,
			area.position.y + ((tile_v.y - min_y) / span_y) * area.size.y
		)

	var in_radar := func(pt: Vector2) -> bool:
		return area.grow(-2.0).has_point(pt)

	# Tactical range rings & crosshair centered on the pilot
	if continent_map != null:
		minimap_ctrl.draw_line(Vector2(area.position.x, area_c.y), Vector2(area.end.x, area_c.y), Color(0.22, 0.52, 0.68, 0.16), 1.0)
		minimap_ctrl.draw_line(Vector2(area_c.x, area.position.y), Vector2(area_c.x, area.end.y), Color(0.22, 0.52, 0.68, 0.16), 1.0)
		var r_inner := minf(area.size.x, area.size.y) * 0.24
		var r_outer := minf(area.size.x, area.size.y) * 0.44
		minimap_ctrl.draw_arc(area_c, r_inner, 0.0, TAU, 28, Color(0.25, 0.65, 0.80, 0.20), 1.0, true)
		minimap_ctrl.draw_arc(area_c, r_outer, 0.0, TAU, 36, Color(0.25, 0.65, 0.80, 0.14), 1.0, true)

	# Safe Colony Compound box (clamped smoothly to local radar area when nearby; guarded against torus seam wrap!)
	var sr: Rect2i = surface_map["safe_rect"]
	var s_p0: Vector2 = map_pt.call(Vector2(sr.position))
	var s_p1: Vector2 = map_pt.call(Vector2(sr.end))
	if area.size.x > 2.0 and area.size.y > 2.0 and s_p1.x > s_p0.x and s_p1.y > s_p0.y:
		var s_rect := Rect2(s_p0, s_p1 - s_p0).intersection(area)
		if s_rect.size.x > 1.0 and s_rect.size.y > 1.0:
			minimap_ctrl.draw_rect(s_rect, Color(0.16, 0.36, 0.48, 0.28))
			minimap_ctrl.draw_rect(s_rect, TerminalUI.ACCENT_CYAN, false, 1.2)

	# Outposts, 5 Orbital Landing Zones, Nearby Caves/Towers/Relics & Apex Wreck Lairs!
	for tk in outposts_by_tile.keys():
		var opt: Vector2 = map_pt.call(Vector2(tk))
		if not in_radar.call(opt):
			continue
		var bt := String(outposts_by_tile[tk].get("type", ""))
		var bcol := Color(0.32, 0.98, 0.80) if bt == "fob_pad" else (TerminalUI.ACCENT_CYAN if bt == "survey_beacon" else TerminalUI.ACCENT_AMBER)
		minimap_ctrl.draw_circle(opt, 3.0 if (bt == "fob_pad" or bt == "survey_beacon") else 2.2, bcol)
	if continent_map != null:
		var tri_ok := UniverseState.is_apex_lair_triangulated(UniverseState.current_gx, UniverseState.current_gy, body_index)
		for lz in continent_map.landing_zones:
			var lpt: Vector2 = map_pt.call(Vector2(lz["tile"]))
			if in_radar.call(lpt):
				minimap_ctrl.draw_circle(lpt, 3.0, TerminalUI.ACCENT_GREEN if bool(lz["is_safe"]) else TerminalUI.ACCENT_CYAN)
		for sec in continent_map.get_nearby_macro_sectors(my_tile_i, 1):
			for cv in sec.get("caves", []):
				var cpt: Vector2 = map_pt.call(Vector2(cv["tile"]))
				if in_radar.call(cpt):
					minimap_ctrl.draw_circle(cpt, 2.8, TerminalUI.ACCENT_VIOLET)
			for st in sec.get("signal_towers", []):
				if not bool(st.get("scanned", false)):
					var spt: Vector2 = map_pt.call(Vector2(st["tile"]))
					if in_radar.call(spt):
						minimap_ctrl.draw_circle(spt, 3.0, TerminalUI.ACCENT_CYAN)
			for rl in sec.get("relics", []):
				if not bool(rl.get("scanned", false)):
					var rpt: Vector2 = map_pt.call(Vector2(rl["tile"]))
					if in_radar.call(rpt):
						minimap_ctrl.draw_circle(rpt, 3.0, Color(1.0, 0.82, 0.30))
		if skiff_deployed and not in_skiff:
			var skpt: Vector2 = map_pt.call(skiff_world_pos / TILE_SIZE)
			if in_radar.call(skpt):
				minimap_ctrl.draw_arc(skpt, 4.5, 0.0, TAU, 12, TerminalUI.ACCENT_CYAN, 1.6, true)
				minimap_ctrl.draw_circle(skpt, 2.2, Color.WHITE)
		if has_custom_waypoint:
			var wpt: Vector2 = map_pt.call(Vector2(custom_waypoint_tile))
			if in_radar.call(wpt):
				minimap_ctrl.draw_arc(wpt, 5.2, 0.0, TAU, 14, Color(1.0, 0.86, 0.28), 1.6, true)
				minimap_ctrl.draw_circle(wpt, 2.4, Color(1.0, 0.92, 0.45))
		for wl in continent_map.apex_wreck_lairs:
			var wmk: String = continent_map.macro_key(wl["macro"])
			if not bool(wl.get("salvaged", false)) and (tri_ok or UniverseState.is_planet_sector_charted(UniverseState.current_gx, UniverseState.current_gy, body_index, wmk)):
				var wpt: Vector2 = map_pt.call(Vector2(wl["tile"]))
				if in_radar.call(wpt):
					minimap_ctrl.draw_arc(wpt, 5.5, 0.0, TAU, 16, Color(0.56, 1.0, 0.24, 0.72), 1.4, true)
					minimap_ctrl.draw_circle(wpt, 3.4, TerminalUI.ACCENT_RED)

	# Landed Ship blip (clamped to radar edge if you've ridden far away so you always know which way home is!)
	var ship_pt: Vector2 = map_pt.call(Vector2(assigned_pad_tile))
	if in_radar.call(ship_pt):
		minimap_ctrl.draw_circle(ship_pt, 3.4, Color.WHITE)
	else:
		var clamped_ship := Vector2(
			clampf(ship_pt.x, area.position.x + 4.0, area.end.x - 4.0),
			clampf(ship_pt.y, area.position.y + 4.0, area.end.y - 4.0)
		)
		minimap_ctrl.draw_arc(clamped_ship, 3.6, 0.0, TAU, 12, Color(1.0, 1.0, 1.0, 0.85), 1.4, true)

	# Wild Fauna blips (Toxic Hulk Boss pulses bright toxic green!)
	if combat != null:
		for cr in combat.creatures:
			if not bool(cr["alive"]):
				continue
			var cpos: Vector2 = cr["pos"]
			var is_boss := bool(cr.get("is_boss", false))
			var detect_r := 1800.0 if is_boss else 780.0
			if combat.scan_reveal_timer > 0.0 or cpos.distance_to(astronaut_pos) < detect_r:
				var mpt: Vector2 = map_pt.call(cpos / TILE_SIZE)
				if not in_radar.call(mpt):
					continue
				if is_boss:
					var bp := 0.5 + 0.5 * sin(_anim_t * 7.0)
					minimap_ctrl.draw_arc(mpt, 5.6 + bp * 2.0, 0.0, TAU, 18, Color(0.56, 1.0, 0.22, 0.90), 1.6, true)
					minimap_ctrl.draw_circle(mpt, 3.4, Color(0.68, 1.0, 0.28, 1.0))
				else:
					minimap_ctrl.draw_circle(mpt, 2.5 if bool(cr.get("elite", false)) else 2.0, Color(1.0, 0.42, 0.22, 0.92))

	# Local Pilot (center of Local Radar) & Co-op Pilots
	minimap_ctrl.draw_circle(map_pt.call(my_tile), 3.4, TerminalUI.ACCENT_GREEN)
	for pid in NetworkClient.room_peers.keys():
		var rpos: Vector2 = NetworkClient.room_peers[pid].get("render_pos", Vector2.ZERO)
		var ppt: Vector2 = map_pt.call(rpos / TILE_SIZE)
		if in_radar.call(ppt):
			minimap_ctrl.draw_circle(ppt, 3.0, TerminalUI.ACCENT_AMBER)


func _spawn_fx(world_pos: Vector2, col: Color, count: int = 10, glyph: String = "") -> void:
	WorldFxHelper.spawn_burst(fx_bursts, world_pos, col, count, 88.0, glyph)


# ==============================================================================
# MILESTONE 9.2 / TRACK B — PHYSICALIZED HOVER-SKIFF, WILD FOB PARITY & CONTINENT MAP [M]
# ==============================================================================

func _find_nearby_fob_pad(world_p: Vector2, max_dist: float) -> Vector2i:
	for tk in outposts_by_tile.keys():
		if String(outposts_by_tile[tk].get("type", "")) != "fob_pad":
			continue
		var fp := _tile_center(tk)
		var d: float = continent_map.wrapped_world_delta(world_p, fp, TILE_SIZE).length() if continent_map != null else world_p.distance_to(fp)
		if d <= max_dist:
			return tk
	return Vector2i(-999, -999)


func _interact_wild_fob_pad() -> void:
	# Wild FOB Landing Pad Terminal Parity: Collect planet Outpost Ore/Fuel + auto-unload Skiff Saddlebag!
	var unloaded := 0
	if UniverseState.skiff_near_ship_pad or not skiff_deployed:
		unloaded = UniverseState.unload_skiff_to_ship()
	_try_collect_outpost()
	if unloaded > 0:
		UniverseState.save_profile(true)
		_spawn_fx(astronaut_pos, TerminalUI.ACCENT_CYAN, 14, "+%d SKIFF → HOLD" % unloaded)
		_show_toast("★ WILD FOB PAD: COLLECTED OUTPOST + UNLOADED +%d ORE FROM SKIFF SADDLEBAG!" % unloaded)


func _dismount_skiff_to_terrain() -> void:
	if not on_skiff_deck:
		return
	var pad_pos := _tile_center(assigned_pad_tile)
	var d_ship: float = continent_map.wrapped_world_delta(skiff_world_pos, pad_pos, TILE_SIZE).length() if continent_map != null else skiff_world_pos.distance_to(pad_pos)
	var near_ramp := (d_ship < TILE_SIZE * 2.8) or (_find_nearby_fob_pad(skiff_world_pos, TILE_SIZE * 2.8) != Vector2i(-999, -999))
	in_skiff = false
	on_skiff_deck = false
	skiff_deployed = true
	skiff_boost_active = false
	var step_right := skiff_world_pos + Vector2(0.0, 28.0).rotated(skiff_angle)
	var step_left := skiff_world_pos + Vector2(0.0, -28.0).rotated(skiff_angle)
	if _can_walk_to(step_right):
		astronaut_pos = step_right
	elif _can_walk_to(step_left):
		astronaut_pos = step_left
	else:
		astronaut_pos = skiff_world_pos
	SynthAudio.play("supercruise_drop", -8.0, 1.25)
	_spawn_fx(skiff_world_pos, Color(0.32, 0.96, 1.0), 10, "ZEPHYR PARKED")
	if near_ramp:
		var mv := UniverseState.unload_skiff_to_ship()
		if mv > 0:
			UniverseState.save_profile(true)
			_show_toast("ZEPHYR CHASE PARKED BY RAMP — UNLOADED +%d SADDLEBAG ORE → SHIP HOLD!" % mv)
		else:
			_show_toast("ZEPHYR CHASE PARKED BY RAMP — WALK TO SHIP [E] OR RE-BOARD [E/V]!")
	else:
		_show_toast("ZEPHYR CHASE PARKED ON TERRAIN (SADDLEBAG %d/%d) — [E/V] TO RE-BOARD!" % [UniverseState.get_skiff_cargo_used(), UniverseState.get_skiff_cargo_cap()])
	_update_hud(_cached_stats)


func _toggle_hover_skiff() -> void:
	if ship_anim_phase != "":
		return
	var pad_pos := _tile_center(assigned_pad_tile)
	var d_ship: float = continent_map.wrapped_world_delta(astronaut_pos, pad_pos, TILE_SIZE).length() if continent_map != null else astronaut_pos.distance_to(pad_pos)
	var near_ramp := (d_ship < TILE_SIZE * 2.8) or (_find_nearby_fob_pad(astronaut_pos, TILE_SIZE * 2.8) != Vector2i(-999, -999))

	if in_skiff:
		# Release bow helm while staying aboard the open deck — Zephyr Chase keeps coasting like a boat!
		in_skiff = false
		on_skiff_deck = true
		skiff_boost_active = false
		SynthAudio.play("ui_click", -7.0, 1.15)
		_spawn_fx(astronaut_pos, Color(0.38, 0.96, 1.0), 8, "🔫 DECK FREE-WALK")
		_show_toast("🔫 DECK FREE-WALK — ZEPHYR COASTING! WALK RAILS TO FIRE • [V] RETAKE HELM • [E] DISMOUNT!")
		_update_hud(_cached_stats)
		return

	if on_skiff_deck and skiff_deployed:
		# Retake the glowing cyan Bow Helm console!
		in_skiff = true
		skiff_local_offset = Vector2(12.0, 0.0)
		astronaut_pos = skiff_world_pos + skiff_local_offset.rotated(skiff_angle)
		SynthAudio.play("supercruise_engage", -8.0, 1.25)
		_spawn_fx(astronaut_pos, Color(0.32, 0.96, 1.0), 10, "☸ BOW HELM")
		_show_toast("☸ BOW HELM ENGAGED — [SHIFT]/[LT] BOOST • [V] COAST & WALK DECK • [E] DISMOUNT!")
		_update_hud(_cached_stats)
		return

	if skiff_deployed:
		var d_sk: float = continent_map.wrapped_world_delta(astronaut_pos, skiff_world_pos, TILE_SIZE).length() if continent_map != null else astronaut_pos.distance_to(skiff_world_pos)
		if d_sk < TILE_SIZE * 2.4:
			on_skiff_deck = true
			in_skiff = true
			skiff_local_offset = Vector2(12.0, 0.0)
			astronaut_pos = skiff_world_pos + skiff_local_offset.rotated(skiff_angle)
			SynthAudio.play("supercruise_engage", -8.0, 1.25)
			_spawn_fx(astronaut_pos, Color(0.32, 0.96, 1.0), 12, "☸ ZEPHYR ONLINE")
			_show_toast("☸ BOARDED ZEPHYR CHASE — [SHIFT]/[LT] BOOST • [V] WALK COASTING DECK • [E] DISMOUNT!")
		elif near_ramp:
			# Recall parked Zephyr Chase back to ship / Wild FOB ramp so players can never soft-lock!
			skiff_world_pos = astronaut_pos
			skiff_vel = Vector2.ZERO
			on_skiff_deck = true
			in_skiff = true
			skiff_local_offset = Vector2(12.0, 0.0)
			astronaut_pos = skiff_world_pos + skiff_local_offset.rotated(skiff_angle)
			SynthAudio.play("supercruise_engage", -7.0, 1.15)
			_spawn_fx(astronaut_pos, Color(0.32, 0.96, 1.0), 16, "☸ ZEPHYR RECALLED")
			_show_toast("☸ ZEPHYR CHASE RECALLED TO LANDING RAMP — READY TO PILOT!")
		else:
			var wd: Vector2 = continent_map.wrapped_world_delta(astronaut_pos, skiff_world_pos, TILE_SIZE) if continent_map != null else (skiff_world_pos - astronaut_pos)
			SynthAudio.play("ui_error", -7.0)
			_show_toast("☸ ZEPHYR CHASE PARKED %dm %s — WALK BACK TO BOARD OR RECALL AT SHIP / FOB PAD!" % [int(roundf(wd.length() / TILE_SIZE * 5.0)), _compass_dir(wd)])
		_update_hud(_cached_stats)
		return

	# Zephyr Chase is currently stowed aboard ship ramp -> offload physically when beside ship or Wild FOB Pad!
	if near_ramp:
		skiff_deployed = true
		on_skiff_deck = true
		in_skiff = true
		skiff_world_pos = astronaut_pos
		skiff_vel = Vector2.ZERO
		skiff_local_offset = Vector2(12.0, 0.0)
		astronaut_pos = skiff_world_pos + skiff_local_offset.rotated(skiff_angle)
		SynthAudio.play("supercruise_engage", -7.5, 1.25)
		_spawn_fx(astronaut_pos, Color(0.32, 0.96, 1.0), 16, "☸ ZEPHYR OFFLOADED")
		_show_toast("☸ ZEPHYR CHASE OFFLOADED — [SHIFT]/[LT] BOOST • [V] COAST & WALK DECK • [E] DISMOUNT!")
	else:
		SynthAudio.play("ui_error", -7.0)
		_show_toast("☸ ZEPHYR CHASE IS STOWED ABOARD SHIP — RETURN TO YOUR LANDED SHIP OR A WILD FOB PAD TO OFFLOAD!")
	_update_hud(_cached_stats)


func _build_region_banner() -> void:
	if region_banner_panel != null and is_instance_valid(region_banner_panel):
		return
	region_banner_panel = PanelContainer.new()
	region_banner_panel.name = "RegionBanner"
	region_banner_panel.visible = false
	region_banner_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	region_banner_panel.anchor_left = 0.5
	region_banner_panel.anchor_right = 0.5
	region_banner_panel.anchor_top = 0.0
	region_banner_panel.anchor_bottom = 0.0
	region_banner_panel.offset_left = -220.0
	region_banner_panel.offset_right = 220.0
	region_banner_panel.offset_top = 56.0
	region_banner_panel.offset_bottom = 86.0
	TerminalUI.style_panel(region_banner_panel, TerminalUI.ACCENT_CYAN, Color(0.03, 0.07, 0.12, 0.88))
	var mg := MarginContainer.new()
	mg.add_theme_constant_override("margin_left", 14)
	mg.add_theme_constant_override("margin_right", 14)
	mg.add_theme_constant_override("margin_top", 4)
	mg.add_theme_constant_override("margin_bottom", 4)
	region_banner_panel.add_child(mg)
	region_banner_label = Label.new()
	region_banner_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	region_banner_label.add_theme_font_size_override("font_size", 11)
	region_banner_label.add_theme_color_override("font_color", TerminalUI.ACCENT_CYAN)
	mg.add_child(region_banner_label)
	$HUD.add_child(region_banner_panel)


func _show_region_banner(title: String) -> void:
	if region_banner_panel == null or region_banner_label == null:
		return
	region_banner_label.text = "◈ ENTERING: %s" % title
	region_banner_timer = 3.2
	region_banner_panel.modulate.a = 1.0
	region_banner_panel.visible = true


func _build_biome_flora_textures() -> void:
	_flora_textures.clear()
	var bkey := String(body_data.get("biome", "rocky"))
	var ga: Color = appearance.get("ground_a", biome_def.get("ground_a", Color(0.3, 0.5, 0.3)))
	var acc: Color = appearance.get("accent", Color(0.35, 0.92, 0.65))
	var wc: Color = appearance.get("wall", biome_def.get("wall", Color(0.4, 0.35, 0.3)))
	# Derive biome-shifted canopy/flora palette directly from each planet's unique sub-biome ramp!
	var leaf_dark: Color
	var leaf_mid: Color
	var leaf_hi: Color
	var trunk_col := Color(0.28, 0.19, 0.13)
	if bkey == "lush":
		leaf_mid = ga.lerp(acc, 0.48)
		leaf_dark = leaf_mid.darkened(0.42)
		leaf_hi = leaf_mid.lightened(0.28)
	elif bkey == "ice":
		leaf_mid = Color(0.55, 0.86, 0.96).lerp(acc, 0.35)
		leaf_dark = leaf_mid.darkened(0.38)
		leaf_hi = Color(0.92, 0.98, 1.0)
		trunk_col = Color(0.24, 0.38, 0.54)
	elif bkey == "crystal":
		leaf_mid = acc.lerp(Color(0.76, 0.42, 1.0), 0.45)
		leaf_dark = leaf_mid.darkened(0.45)
		leaf_hi = leaf_mid.lightened(0.38)
		trunk_col = Color(0.22, 0.16, 0.34)
	elif bkey == "volcanic":
		leaf_mid = wc.darkened(0.20)
		leaf_dark = Color(0.14, 0.10, 0.10)
		leaf_hi = Color(1.0, 0.54, 0.18)
		trunk_col = Color(0.20, 0.14, 0.12)
	else:
		leaf_mid = ga.lerp(Color(0.46, 0.54, 0.28), 0.45)
		leaf_dark = leaf_mid.darkened(0.38)
		leaf_hi = leaf_mid.lightened(0.22)

	var outline := Color(0.08, 0.10, 0.14, 0.92)
	for variant in range(3):
		var img := Image.create(40, 44, false, Image.FORMAT_RGBA8)
		# Soft grounded oval shadow at base
		for py in range(34, 43):
			for px in range(10, 30):
				var dx := (float(px) - 20.0) / 10.0
				var dy := (float(py) - 38.5) / 4.2
				if dx * dx + dy * dy <= 1.0:
					img.set_pixel(px, py, Color(0.04, 0.05, 0.08, 0.36))
		if bkey == "lush" or bkey == "ice":
			# Crisp 3/4 pixel tree / frost pine cluster (single or twin-trunk grove)
			var trunks: Array[Vector2] = []
			if variant == 0:
				trunks = [Vector2(20, 36)]
			elif variant == 1:
				trunks = [Vector2(15, 36), Vector2(26, 35)]
			else:
				trunks = [Vector2(20, 37), Vector2(13, 35), Vector2(27, 36)]
			for trk: Vector2 in trunks:
				for ty in range(int(trk.y) - 10, int(trk.y) + 2):
					for tx in range(int(trk.x) - 2, int(trk.x) + 3):
						if tx >= 0 and tx < 40 and ty >= 0 and ty < 44:
							img.set_pixel(tx, ty, trunk_col.darkened(0.2) if tx == int(trk.x) - 2 else trunk_col)
			var puffs: Array[Vector3] = []
			if variant == 0:
				puffs = [Vector3(20, 18, 10), Vector3(14, 22, 7), Vector3(26, 22, 7), Vector3(20, 12, 7)]
			elif variant == 1:
				puffs = [Vector3(15, 20, 8), Vector3(26, 19, 8), Vector3(20, 15, 7)]
			else:
				puffs = [Vector3(20, 16, 9), Vector3(12, 23, 7), Vector3(28, 23, 7)]
			for pf: Vector3 in puffs:
				var cx_p: float = pf.x
				var cy_p: float = pf.y
				var r_p: float = pf.z
				for py in range(maxi(1, int(cy_p - r_p - 1)), mini(43, int(cy_p + r_p + 2))):
					for px in range(maxi(1, int(cx_p - r_p - 1)), mini(39, int(cx_p + r_p + 2))):
						var d := Vector2(float(px) - cx_p, float(py) - cy_p).length()
						if d <= r_p + 0.9:
							if d > r_p - 0.35:
								if img.get_pixel(px, py).a < 0.5:
									img.set_pixel(px, py, outline)
							else:
								var shade := (float(py) - (cy_p - r_p)) / maxf(1.0, r_p * 2.0)
								var c := leaf_hi if shade < 0.36 else (leaf_mid if shade < 0.72 else leaf_dark)
								img.set_pixel(px, py, c)
		elif bkey == "crystal" or bkey == "volcanic":
			# Jagged crystal spires / glowing basalt fumarole cluster
			var spires: Array[Vector3] = []
			if variant != 1:
				spires = [Vector3(20, 36, 22), Vector3(13, 37, 14), Vector3(27, 37, 15)]
			else:
				spires = [Vector3(17, 37, 20), Vector3(25, 36, 17)]
			for sp: Vector3 in spires:
				var sx: int = int(sp.x)
				var base_y: int = int(sp.y)
				var h: int = int(sp.z)
				for dy in range(h):
					var py := base_y - dy
					var half_w := maxi(1, int(roundf((1.0 - float(dy) / float(h)) * 4.5)))
					for px in range(maxi(1, sx - half_w), mini(39, sx + half_w + 1)):
						if py >= 1 and py < 43:
							var is_edge := (px == sx - half_w or px == sx + half_w or dy == h - 1)
							var c := outline if is_edge else (leaf_hi if (dy > h * 0.55 or px < sx) else (leaf_mid if px == sx else leaf_dark))
							img.set_pixel(px, py, c)
		else:
			# Rocky desert agave / hardy frontier scrub rosette
			for arm in range(5 + variant):
				var ang := -PI * 0.92 + float(arm) * (PI * 0.84 / float(4 + variant))
				for step_i in range(2, 14):
					var px := int(roundf(20.0 + cos(ang) * float(step_i)))
					var py := int(roundf(36.0 + sin(ang) * float(step_i) * 0.85))
					if px >= 1 and px < 39 and py >= 1 and py < 43:
						img.set_pixel(px, py, leaf_hi if step_i > 9 else leaf_mid)
						if py + 1 < 43:
							img.set_pixel(px, py + 1, leaf_dark)
		_flora_textures.append(ImageTexture.create_from_image(img))


func _compass_dir(d: Vector2) -> String:
	var ang := rad_to_deg(d.angle())
	var dirs := ["E", "SE", "S", "SW", "W", "NW", "N", "NE"]
	var idx := posmod(int(roundf(ang / 45.0)), 8)
	return dirs[idx]


func _scan_signal_tower(st: Dictionary) -> void:
	st["scanned"] = true
	var ow_prefix := "surf_%d_%d_%d_" % [UniverseState.current_gx, UniverseState.current_gy, body_index]
	UniverseState.mined_cave_nodes[ow_prefix + String(st["id"])] = true
	if continent_map != null:
		continent_map.mark_poi_claimed(String(st["id"]))
	var pings := UniverseState.add_signal_ping_for_body(UniverseState.current_gx, UniverseState.current_gy, body_index)
	UniverseState.credits += 140
	UniverseState.mark_dirty()
	UniverseState.save_profile(true)
	SynthAudio.play("ui_confirm", -3.0, 1.15)
	shake_strength = minf(6.0, shake_strength + 3.0)
	var sp := _tile_center(st["tile"])
	_spawn_fx(sp, TerminalUI.ACCENT_CYAN, 18, "◈ SIGNAL %d/3 (+140 Cr)" % mini(pings, 3))
	if pings >= 3:
		_show_toast("☠ SIGNAL TRIANGULATED (3/3)! APEX CORVETTE WRECK LAIRS LOCKED ON PLANETARY MAP [M]!")
	else:
		_show_toast("◈ SIGNAL RELAY DECODED (%d/3, +140 Cr) — SCAN %d MORE TO TRIANGULATE APEX LAIR!" % [pings, 3 - pings])
	minimap_ctrl.queue_redraw()


func _salvage_wreck_lair(wl: Dictionary) -> void:
	wl["salvaged"] = true
	var ow_prefix := "surf_%d_%d_%d_" % [UniverseState.current_gx, UniverseState.current_gy, body_index]
	UniverseState.mined_cave_nodes[ow_prefix + String(wl["id"])] = true
	if continent_map != null:
		continent_map.mark_poi_claimed(String(wl["id"]))
	var cr := int(wl.get("credits", 480))
	var ti := int(wl.get("titanium", 18))
	var cry := int(wl.get("crystal", 8))
	UniverseState.credits += cr
	UniverseState.add_ore("titanium", ti)
	UniverseState.add_ore("crystal", cry)
	var bp_unlocked := UniverseState.try_discover_frontier_blueprint(UniverseState.current_gx, UniverseState.current_gy)
	var frag := UniverseState.grant_capship_blueprint_fragment()
	var f_cnt := int(frag["fragments"])
	var f_need := int(frag["needed"])
	var frag_str := "CAPSHIP BLUEPRINT COMPLETE (%d/%d)!" % [f_cnt, f_need] if bool(frag["just_completed"]) else "CAPSHIP BP FRAGMENT (%d/%d)" % [mini(f_cnt, f_need), f_need]
	UniverseState.mark_dirty()
	UniverseState.save_profile(true)
	SynthAudio.play("salvage_claim", -3.0)
	shake_strength = minf(7.5, shake_strength + 4.0)
	var wp := _tile_center(wl["tile"])
	_spawn_fx(wp, Color(0.62, 1.0, 0.28), 26, "+%d Cr • %s" % [cr, frag_str])
	if bp_unlocked != "":
		var bp_name := String(GameCatalog.BLUEPRINTS.get(bp_unlocked, {}).get("name", bp_unlocked)).to_upper()
		_show_toast("★ DOWNED CORVETTE SALVAGED: +%d Cr, +%d Ti, +%d Cry, BLUEPRINT [%s] & %s" % [cr, ti, cry, bp_name, frag_str])
	else:
		_show_toast("★ DOWNED CORVETTE SALVAGED: +%d Cr, +%d Ti, +%d Cry & %s" % [cr, ti, cry, frag_str])
	minimap_ctrl.queue_redraw()


func _build_continent_map_overlay() -> void:
	continent_map_panel = PanelContainer.new()
	continent_map_panel.name = "ContinentMapPanel"
	continent_map_panel.visible = false
	continent_map_panel.anchor_left = 0.5
	continent_map_panel.anchor_right = 0.5
	continent_map_panel.anchor_top = 0.5
	continent_map_panel.anchor_bottom = 0.5
	continent_map_panel.offset_left = -380.0
	continent_map_panel.offset_right = 380.0
	continent_map_panel.offset_top = -270.0
	continent_map_panel.offset_bottom = 270.0
	TerminalUI.style_panel(continent_map_panel, TerminalUI.ACCENT_VIOLET, TerminalUI.BG_ELEVATED)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 14)
	margin.add_theme_constant_override("margin_right", 14)
	margin.add_theme_constant_override("margin_top", 12)
	margin.add_theme_constant_override("margin_bottom", 12)
	continent_map_panel.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 8)
	margin.add_child(vbox)

	var hdr := HBoxContainer.new()
	vbox.add_child(hdr)
	_continent_map_title = Label.new()
	_continent_map_title.text = "🗺 PLANETARY CARTOGRAPHY MAP — FOG OF WAR, LANDING ZONES, FOBs & SIGNALS"
	_continent_map_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_continent_map_title.add_theme_font_size_override("font_size", 13)
	_continent_map_title.add_theme_color_override("font_color", TerminalUI.ACCENT_VIOLET)
	hdr.add_child(_continent_map_title)
	var btn_cl := Button.new()
	btn_cl.focus_mode = Control.FOCUS_NONE
	btn_cl.text = "✕ CLOSE [M / ESC]"
	TerminalUI.style_pill_button(btn_cl, TerminalUI.BORDER_MUTED)
	btn_cl.pressed.connect(func() -> void: _set_continent_map_open(false))
	hdr.add_child(btn_cl)

	continent_map_canvas = Control.new()
	continent_map_canvas.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	continent_map_canvas.size_flags_vertical = Control.SIZE_EXPAND_FILL
	continent_map_canvas.draw.connect(_draw_continent_map_canvas)
	continent_map_canvas.gui_input.connect(_on_continent_map_gui_input)
	vbox.add_child(continent_map_canvas)

	var legend := Label.new()
	legend.text = "CLICK MAP TO PIN CUSTOM WAYPOINT (RMB CLEAR)  •  ● Green=Colony  ● Cyan=LZ/Signal/Skiff  ★ Mint=FOB  ● Violet=Cave  ⌖ Gold=Waypoint  ☠ Red=Apex Lair"
	legend.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	legend.add_theme_font_size_override("font_size", 10)
	legend.add_theme_color_override("font_color", Color(0.78, 0.88, 0.96))
	vbox.add_child(legend)

	$HUD.add_child(continent_map_panel)


func _set_continent_map_open(open_state: bool) -> void:
	continent_map_open = open_state
	if continent_map_panel != null:
		continent_map_panel.visible = open_state
	if open_state and continent_map_canvas != null:
		if _continent_map_title != null and continent_map != null:
			var charted_cnt := UniverseState.get_charted_sectors_for_body(UniverseState.current_gx, UniverseState.current_gy, body_index).size()
			var total_sec: int = continent_map.macro_cols * continent_map.macro_rows
			var pings := UniverseState.get_signal_pings_for_body(UniverseState.current_gx, UniverseState.current_gy, body_index)
			_continent_map_title.text = "🗺 %s  •  CHARTED %d/%d SECTORS  •  SIGNALS %d/3" % [
				String(continent_map.get_size_summary()), charted_cnt, total_sec, mini(pings, 3)
			]
		continent_map_canvas.queue_redraw()


func _draw_continent_map_canvas() -> void:
	if continent_map_canvas == null or continent_map == null:
		return
	var sz := continent_map_canvas.size
	continent_map_canvas.draw_rect(Rect2(Vector2.ZERO, sz), Color(0.015, 0.025, 0.050, 0.98))
	continent_map_canvas.draw_rect(Rect2(Vector2.ZERO, sz), TerminalUI.BORDER_CYAN, false, 1.4)
	var font := ThemeDB.fallback_font
	var pad := 16.0
	var area := Rect2(pad, pad, sz.x - pad * 2.0, sz.y - pad * 2.0)
	var mcols: int = continent_map.macro_cols
	var mrows: int = continent_map.macro_rows
	var cell_w := area.size.x / float(mcols)
	var cell_h := area.size.y / float(mrows)
	var charted: Array = UniverseState.get_charted_sectors_for_body(UniverseState.current_gx, UniverseState.current_gy, body_index)
	var charted_set: Dictionary = {}
	for mk in charted:
		charted_set[String(mk)] = true

	var to_pt := func(tile_v: Vector2) -> Vector2:
		return Vector2(
			area.position.x + (fposmod(tile_v.x, float(continent_map.map_w)) / float(continent_map.map_w)) * area.size.x,
			area.position.y + (fposmod(tile_v.y, float(continent_map.map_h)) / float(continent_map.map_h)) * area.size.y
		)

	# Fog-of-War Macro-Sector Grid (charted sectors glow by regional archetype; uncharted stay dark!)
	var arch_cols := {
		"open_plains": Color(0.14, 0.24, 0.30, 0.55),
		"canyon_maze": Color(0.26, 0.20, 0.16, 0.55),
		"crater_basin": Color(0.20, 0.22, 0.32, 0.55),
		"ruin_shelf": Color(0.24, 0.16, 0.32, 0.55),
		"toxic_fault": Color(0.32, 0.14, 0.16, 0.62),
	}
	for my in range(mrows):
		for mx in range(mcols):
			var crect := Rect2(area.position.x + float(mx) * cell_w, area.position.y + float(my) * cell_h, cell_w - 1.0, cell_h - 1.0)
			var mkey := "%d,%d" % [mx, my]
			if charted_set.has(mkey):
				var sec: Dictionary = continent_map.get_macro_sector(Vector2i(mx, my))
				var ac: Color = arch_cols.get(String(sec["archetype"]), Color(0.16, 0.24, 0.32, 0.5))
				continent_map_canvas.draw_rect(crect, ac)
				continent_map_canvas.draw_rect(crect, Color(0.32, 0.68, 0.86, 0.28), false, 1.0)
				# Reveal charted Regional Caves, Signal Towers & Monoliths inside this sector!
				for cv in sec.get("caves", []):
					continent_map_canvas.draw_circle(to_pt.call(Vector2(cv["tile"])), 3.6, TerminalUI.ACCENT_VIOLET)
				for st in sec.get("signal_towers", []):
					var sc := bool(st.get("scanned", false))
					continent_map_canvas.draw_circle(to_pt.call(Vector2(st["tile"])), 3.8, Color(0.4, 0.5, 0.58) if sc else TerminalUI.ACCENT_CYAN)
				for rl in sec.get("relics", []):
					if not bool(rl.get("scanned", false)):
						continent_map_canvas.draw_circle(to_pt.call(Vector2(rl["tile"])), 3.6, Color(1.0, 0.84, 0.30))
			else:
				continent_map_canvas.draw_rect(crect, Color(0.03, 0.045, 0.08, 0.85))
				continent_map_canvas.draw_rect(crect, Color(0.14, 0.22, 0.34, 0.22), false, 1.0)

	# Deployed Survey Beacons & Wild Outposts
	for tk in outposts_by_tile.keys():
		var bt := String(outposts_by_tile[tk].get("type", ""))
		if bt == "survey_beacon":
			var bp: Vector2 = to_pt.call(Vector2(tk))
			continent_map_canvas.draw_arc(bp, maxf(cell_w, cell_h) * 1.45, 0.0, TAU, 24, Color(0.38, 0.86, 1.0, 0.38), 1.4, true)
			continent_map_canvas.draw_circle(bp, 3.8, TerminalUI.ACCENT_CYAN)

	# All 5 Hemispheric Orbital Landing Zones + Player Wild FOB Pads
	var all_lzs: Array = continent_map.get_all_landing_zones_with_fobs(UniverseState.get_body_outposts(UniverseState.current_gx, UniverseState.current_gy, body_index))
	for lz in all_lzs:
		var pt: Vector2 = to_pt.call(Vector2(lz["tile"]))
		var col := TerminalUI.ACCENT_GREEN if bool(lz.get("is_safe", false)) else (Color(0.32, 0.98, 0.80) if bool(lz.get("is_fob", false)) else TerminalUI.ACCENT_CYAN)
		continent_map_canvas.draw_circle(pt, 5.0, col)
		if font != null:
			continent_map_canvas.draw_string(font, pt + Vector2(7.0, 4.0), String(lz["code"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 10, col)

	# Triangulated OR Charted Apex Wreck Lairs!
	var tri_ok := UniverseState.is_apex_lair_triangulated(UniverseState.current_gx, UniverseState.current_gy, body_index)
	for wl in continent_map.apex_wreck_lairs:
		var wmk: String = continent_map.macro_key(wl["macro"])
		if not tri_ok and not charted_set.has(wmk):
			continue
		var pt: Vector2 = to_pt.call(Vector2(wl["tile"]))
		var salv := bool(wl.get("salvaged", false))
		var wcol := Color(0.45, 0.50, 0.56) if salv else TerminalUI.ACCENT_RED
		continent_map_canvas.draw_arc(pt, 10.0, 0.0, TAU, 24, wcol, 1.8, true)
		continent_map_canvas.draw_circle(pt, 5.0, wcol)
		if font != null:
			continent_map_canvas.draw_string(font, pt + Vector2(11.0, 4.0), "☠ APEX LAIR (DONE)" if salv else "☠ APEX WRECK LAIR", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, wcol)

	# Your Landed Ship + Parked Skiff + Custom Waypoint Pin + Live Pilot Position + Co-op Peers
	var ship_pt: Vector2 = to_pt.call(Vector2(assigned_pad_tile))
	continent_map_canvas.draw_arc(ship_pt, 8.0, 0.0, TAU, 16, Color.WHITE, 1.8, true)
	if skiff_deployed and not in_skiff:
		var sk_pt: Vector2 = to_pt.call(skiff_world_pos / TILE_SIZE)
		continent_map_canvas.draw_arc(sk_pt, 6.5, 0.0, TAU, 14, TerminalUI.ACCENT_CYAN, 1.8, true)
		if font != null:
			continent_map_canvas.draw_string(font, sk_pt + Vector2(8.0, 4.0), "⚡ SKIFF", HORIZONTAL_ALIGNMENT_LEFT, -1, 9, TerminalUI.ACCENT_CYAN)
	if has_custom_waypoint:
		var wp_pt: Vector2 = to_pt.call(Vector2(custom_waypoint_tile))
		continent_map_canvas.draw_arc(wp_pt, 8.5, 0.0, TAU, 18, Color(1.0, 0.86, 0.28), 2.0, true)
		continent_map_canvas.draw_circle(wp_pt, 3.6, Color(1.0, 0.94, 0.48))
		if font != null:
			continent_map_canvas.draw_string(font, wp_pt + Vector2(10.0, 4.0), "⌖ WAYPOINT", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(1.0, 0.88, 0.32))
	var me_pt: Vector2 = to_pt.call(astronaut_pos / TILE_SIZE)
	continent_map_canvas.draw_circle(me_pt, 5.2, TerminalUI.ACCENT_GREEN)
	continent_map_canvas.draw_arc(me_pt, 9.0, 0.0, TAU, 20, Color.WHITE, 1.6, true)
	if font != null:
		continent_map_canvas.draw_string(font, me_pt + Vector2(10.0, -4.0), "YOU (%s)" % ("SKIFF" if in_skiff else "FOOT"), HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color.WHITE)
	for pid in NetworkClient.room_peers.keys():
		var peer_pt: Vector2 = to_pt.call(Vector2(NetworkClient.room_peers[pid].get("render_pos", Vector2.ZERO)) / TILE_SIZE)
		continent_map_canvas.draw_circle(peer_pt, 4.5, TerminalUI.ACCENT_AMBER)


func _on_continent_map_gui_input(event: InputEvent) -> void:
	if continent_map_canvas == null or continent_map == null:
		return
	if event is InputEventMouseButton and event.pressed:
		var mb := event as InputEventMouseButton
		var sz := continent_map_canvas.size
		var pad := 16.0
		var area := Rect2(pad, pad, sz.x - pad * 2.0, sz.y - pad * 2.0)
		if not area.has_point(mb.position):
			return
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			if has_custom_waypoint:
				has_custom_waypoint = false
				SynthAudio.play("ui_click", -8.0)
				_show_toast("CUSTOM WAYPOINT CLEARED")
				continent_map_canvas.queue_redraw()
				minimap_ctrl.queue_redraw()
			return
		if mb.button_index == MOUSE_BUTTON_LEFT:
			var fx := clampf((mb.position.x - area.position.x) / maxf(1.0, area.size.x), 0.0, 0.999)
			var fy := clampf((mb.position.y - area.position.y) / maxf(1.0, area.size.y), 0.0, 0.999)
			var clicked_tile := Vector2i(int(fx * float(continent_map.map_w)), int(fy * float(continent_map.map_h)))
			if has_custom_waypoint and continent_map.wrapped_tile_delta(custom_waypoint_tile, clicked_tile).length() < float(continent_map.map_w) * 0.03:
				has_custom_waypoint = false
				SynthAudio.play("ui_click", -8.0)
				_show_toast("CUSTOM WAYPOINT CLEARED")
			else:
				has_custom_waypoint = true
				custom_waypoint_tile = clicked_tile
				SynthAudio.play("ui_confirm", -7.0, 1.15)
				var wd: Vector2 = continent_map.wrapped_tile_delta(_world_to_tile(astronaut_pos), custom_waypoint_tile)
				_show_toast("⌖ WAYPOINT PINNED (%dm %s)" % [int(roundf(wd.length() * 5.0)), _compass_dir(wd)])
			continent_map_canvas.queue_redraw()
			minimap_ctrl.queue_redraw()


# ==============================================================================
# MILESTONE 10.1 — GROUND FABRICATOR CONSOLE (LOCAL SURFACE HOLD ONLY)
# ==============================================================================

func _is_near_ground_fabricator() -> bool:
	for tkey in outposts_by_tile.keys():
		var op: Dictionary = outposts_by_tile[tkey]
		if String(op.get("type", "")) != "ground_fabricator":
			continue
		var fpos: Vector2 = _tile_center(tkey)
		var d: float = continent_map.wrapped_world_delta(astronaut_pos, fpos, TILE_SIZE).length() if continent_map != null else astronaut_pos.distance_to(fpos)
		if d < TILE_SIZE * 1.75:
			return true
	return false


func _try_open_ground_fab() -> void:
	var stats: Dictionary = UniverseState.compute_outpost_yield(UniverseState.current_gx, UniverseState.current_gy, body_index)
	if int(stats.get("net_power", 0)) < 0 and not UniverseState.sandbox_mode:
		SynthAudio.play("ui_error", -6.0)
		_show_toast("GROUND FABRICATOR UNPOWERED (PWR %+d) — BUILD A SOLAR ARRAY FIRST!" % int(stats.get("net_power", 0)))
		return
	_set_ground_fab_open(true)


func _build_ground_fab_panel() -> void:
	ground_fab_panel = PanelContainer.new()
	ground_fab_panel.name = "GroundFabPanel"
	ground_fab_panel.visible = false
	ground_fab_panel.set_anchors_preset(Control.PRESET_CENTER)
	ground_fab_panel.offset_left = -330.0
	ground_fab_panel.offset_right = 330.0
	ground_fab_panel.offset_top = -225.0
	ground_fab_panel.offset_bottom = 225.0
	TerminalUI.style_panel(ground_fab_panel, TerminalUI.ACCENT_VIOLET, TerminalUI.BG_ELEVATED)
	$HUD.add_child(ground_fab_panel)

	var mg := MarginContainer.new()
	mg.add_theme_constant_override("margin_left", 16)
	mg.add_theme_constant_override("margin_right", 16)
	mg.add_theme_constant_override("margin_top", 14)
	mg.add_theme_constant_override("margin_bottom", 14)
	ground_fab_panel.add_child(mg)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 10)
	mg.add_child(vb)

	var hdr := HBoxContainer.new()
	vb.add_child(hdr)
	var title := Label.new()
	title.text = "⚙ PLANETARY GROUND FABRICATOR — ORBITAL ASSEMBLY BAY"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_font_size_override("font_size", 14)
	title.add_theme_color_override("font_color", TerminalUI.ACCENT_VIOLET)
	hdr.add_child(title)
	var btn_close := Button.new()
	btn_close.focus_mode = Control.FOCUS_NONE
	btn_close.text = "✕ CLOSE [%s]" % InputBindings.hint("ESC", "B")
	TerminalUI.style_pill_button(btn_close, TerminalUI.BORDER_MUTED)
	btn_close.pressed.connect(func() -> void: _set_ground_fab_open(false))
	hdr.add_child(btn_close)

	ground_fab_hold_label = Label.new()
	ground_fab_hold_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	ground_fab_hold_label.add_theme_font_size_override("font_size", 11)
	ground_fab_hold_label.add_theme_color_override("font_color", Color(0.84, 0.92, 1.0))
	vb.add_child(ground_fab_hold_label)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vb.add_child(scroll)

	ground_fab_list = VBoxContainer.new()
	ground_fab_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ground_fab_list.add_theme_constant_override("separation", 8)
	scroll.add_child(ground_fab_list)


func _set_ground_fab_open(open_state: bool) -> void:
	ground_fab_panel_open = open_state
	if ground_fab_panel != null:
		ground_fab_panel.visible = open_state
	if open_state:
		_refresh_ground_fab_panel()
		SynthAudio.play("ui_click", -7.0)


func _refresh_ground_fab_panel() -> void:
	if ground_fab_panel == null:
		return
	var fe := int(UniverseState.inventory.get("iron", 0))
	var ti := int(UniverseState.inventory.get("titanium", 0))
	var cry := int(UniverseState.inventory.get("crystal", 0))
	var qcores := UniverseState.get_ship_item("quantum_core")
	var core_kits := UniverseState.get_ship_item("station_core_kit")
	var frame_kits := UniverseState.get_ship_item("station_module_kit")
	ground_fab_hold_label.text = (
		"LOCAL LANDED HOLD ONLY (CITADEL VAULT IS IN ORBIT):  Fe:%d  •  Ti:%d  •  Cry:%d  •  ◈ Q-CORES:%d\n" % [fe, ti, cry, qcores]
		+ "PACKED IN HOLD:  ❖ STATION CORE KITS: %d   |   ⊞ STATION FRAME KITS: %d" % [core_kits, frame_kits]
	)
	for ch in ground_fab_list.get_children():
		ch.queue_free()

	for rk in GameCatalog.GROUND_RECIPE_ORDER:
		var rec: Dictionary = GameCatalog.GROUND_RECIPES.get(rk, {})
		if rec.is_empty():
			continue
		var card := PanelContainer.new()
		var col: Color = rec.get("color", TerminalUI.ACCENT_CYAN)
		TerminalUI.style_panel(card, col, Color(0.06, 0.09, 0.14, 0.94))
		var cm := MarginContainer.new()
		cm.add_theme_constant_override("margin_left", 10)
		cm.add_theme_constant_override("margin_right", 10)
		cm.add_theme_constant_override("margin_top", 8)
		cm.add_theme_constant_override("margin_bottom", 8)
		card.add_child(cm)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		cm.add_child(row)

		var info_v := VBoxContainer.new()
		info_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(info_v)
		var nm := Label.new()
		nm.text = String(rec.get("name", rk)).to_upper()
		nm.add_theme_font_size_override("font_size", 12)
		nm.add_theme_color_override("font_color", col)
		info_v.add_child(nm)

		var cost_parts: Array[String] = []
		if int(rec.get("cost_iron", 0)) > 0:
			cost_parts.append("Fe:%d" % int(rec["cost_iron"]))
		if int(rec.get("cost_titanium", 0)) > 0:
			cost_parts.append("Ti:%d" % int(rec["cost_titanium"]))
		if int(rec.get("cost_crystal", 0)) > 0:
			cost_parts.append("Cry:%d" % int(rec["cost_crystal"]))
		var req_items: Dictionary = rec.get("cost_items", {})
		for ik in req_items.keys():
			var iname := String(GameCatalog.ITEMS.get(ik, {}).get("short", String(ik).to_upper()))
			cost_parts.append("%dx %s" % [int(req_items[ik]), iname])
		var dl := Label.new()
		dl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		dl.text = "COST: %s\n%s" % ["  ".join(cost_parts), String(rec.get("desc", ""))]
		dl.add_theme_font_size_override("font_size", 10)
		dl.add_theme_color_override("font_color", Color(0.76, 0.86, 0.96))
		info_v.add_child(dl)

		var can_craft := UniverseState.can_afford_ground_recipe(rk, false, {})
		var btn := Button.new()
		btn.focus_mode = Control.FOCUS_NONE
		btn.text = "⚙ FABRICATE"
		btn.disabled = not can_craft
		TerminalUI.style_pill_button(btn, col if can_craft else TerminalUI.BORDER_MUTED, can_craft)
		btn.pressed.connect(_on_craft_ground_recipe.bind(String(rk)))
		row.add_child(btn)
		ground_fab_list.add_child(card)


func _on_craft_ground_recipe(recipe_key: String) -> void:
	var res := UniverseState.craft_ground_recipe(recipe_key, false, {})
	if bool(res.get("ok", false)):
		var silo_spent := int(res.get("silo_iron_spent", 0))
		if silo_spent > 0:
			# Deduct the exact surface silo ore consumed from the server outpost ledger atomically!
			NetworkClient.collect_outpost(UniverseState.current_gx, UniverseState.current_gy, body_index, silo_spent, 0.0, func(_ok: bool, _ore: int, _fuel: float) -> void:
				pass
			)
		SynthAudio.play("ui_confirm", -4.0)
		_spawn_fx(astronaut_pos, TerminalUI.ACCENT_VIOLET, 16, "+%d KIT" % int(res.get("qty", 1)))
		_show_toast("⚙ %s — CARRY TO ORBIT TO BUILD YOUR SPACE STATION!" % String(res.get("msg", "CRAFTED")))
		UniverseState.save_profile(true)
		_refresh_ground_fab_panel()
	else:
		SynthAudio.play("ui_error", -6.0)
		_show_toast(String(res.get("msg", "INSUFFICIENT RESOURCES")))
