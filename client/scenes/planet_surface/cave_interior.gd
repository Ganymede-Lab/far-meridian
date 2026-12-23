extends Node2D
## Top-down Procedural Seismic-Cycle Cave Interior.
## Layout and glowing Ore Nodes are deterministically synced to the live server's
## hourly seismic_cycle_id — refreshing across the live universe automatically!

signal exit_cave()

const PlanetAppearanceScript := preload("res://core/visuals/planet_appearance.gd")
const SurfaceTilesetScript := preload("res://core/visuals/surface_tileset.gd")
const CAVE_LIGHTING_SHADER := preload("res://core/visuals/cave_lighting.gdshader")
const FaunaCombatScript := preload("res://core/combat/fauna_combat.gd")
@warning_ignore("shadowed_global_identifier")
const WorldFxHelper := preload("res://core/ui/world_fx_helper.gd")
const UniverseStateScript := preload("res://core/universe/universe_state.gd")
const TILE_SIZE := 40.0

var body_index: int = 1
var body_data: Dictionary = {}
var biome_def: Dictionary = {}
var appearance: Dictionary = {}
var cave_data: Dictionary = {}
var tileset_pack: Dictionary = {}
var light_overlay_mat: ShaderMaterial = null
var combat = null # FaunaCombat instance
var btn_dock_weapon: Button = null
var btn_dock_scan: Button = null
var _last_weapon_sig: String = ""
var cave_key_prefix: String = ""
var active_cave_cycle_id: int = -1
var _rollover_evacuating: bool = false
var _cycle_check_timer: float = 0.0
var bloom_active: bool = false
var bloom_yield_mult: int = 1
var hazard_cooldown: float = 0.0
var nearest_ruin_index: int = -1
var _last_exit_sig: String = ""
var _hud_timer: float = 0.0
var _anim_t: float = 0.0

var astronaut_pos: Vector2 = Vector2.ZERO
var gamepad_aim_dir: Vector2 = Vector2.RIGHT
var astronaut_tex: ImageTexture
var mining_target_index: int = -1
var is_mining: bool = false
var drill_target_tile: Vector2i = Vector2i(-999, -999)
var drill_progress: float = 0.0
var is_drilling_wall: bool = false
var _cave_ambience_timer: float = 3.5
var toast_text: String = ""
var toast_timer: float = 0.0
var shake_strength: float = 0.0
var fx_bursts: Array[Dictionary] = []

@onready var camera: Camera2D = $Camera2D
@onready var top_panel: PanelContainer = $HUD/TopPanel
@onready var bottom_panel: PanelContainer = $HUD/BottomPanel
@onready var action_dock_panel: PanelContainer = $HUD/ActionDockPanel
@onready var info_label: Label = $HUD/TopPanel/Margin/VBox/InfoLabel
@onready var cargo_slot: HBoxContainer = $HUD/TopPanel/Margin/VBox/CargoSlot
@onready var prompt_label: Label = $HUD/BottomPanel/Margin/PromptLabel
@onready var btn_dock_ruin: Button = $HUD/ActionDockPanel/DockRow/BtnScanRuin
@onready var btn_dock_mine: Button = $HUD/ActionDockPanel/DockRow/BtnMine
@onready var btn_dock_exit: Button = $HUD/ActionDockPanel/DockRow/BtnExit
@onready var minimap_ctrl: Control = $HUD/MiniMapControl

var gauge_cargo: Dictionary = {}
var dock_mining_held: bool = false
var _light_positions_buf: PackedVector2Array = PackedVector2Array()
var _light_radii_buf: PackedFloat32Array = PackedFloat32Array()
var _minimap_floor_tex: ImageTexture = null
var _minimap_floor_dirty: bool = true


func sync_location_state_to_universe() -> void:
	UniverseState.saved_scene_mode = "cave"
	UniverseState.landed_body_index = body_index
	UniverseState.saved_orbit_body_index = body_index
	UniverseState.saved_astronaut_valid = true
	UniverseState.saved_astronaut_pos = astronaut_pos
	UniverseState.saved_cave_cycle_id = active_cave_cycle_id if active_cave_cycle_id >= 0 else UniverseState.seismic_cycle_id


func is_modal_open() -> bool:
	return false


func should_rstick_drive_mouse() -> bool:
	return false


func _ready() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	InputBindings.ensure_registered()
	astronaut_tex = PixelSprites.make_astronaut_texture()
	TerminalUI.style_panel(top_panel, TerminalUI.BORDER_CYAN)
	TerminalUI.style_panel(bottom_panel, TerminalUI.ACCENT_AMBER, TerminalUI.BG_ELEVATED)
	TerminalUI.style_panel(action_dock_panel, TerminalUI.BORDER_CYAN)
	TerminalUI.style_pill_button(btn_dock_ruin, TerminalUI.ACCENT_VIOLET, true)
	TerminalUI.style_pill_button(btn_dock_mine, TerminalUI.ACCENT_AMBER, true)
	TerminalUI.style_pill_button(btn_dock_exit, TerminalUI.ACCENT_CYAN)
	info_label.add_theme_font_size_override("font_size", 11)
	prompt_label.add_theme_font_size_override("font_size", 12)

	gauge_cargo = TerminalUI.make_gauge_widget("HOLD", TerminalUI.ACCENT_CYAN)
	cargo_slot.add_child(gauge_cargo["root"])

	btn_dock_ruin.pressed.connect(_try_scan_nearest_ruin)
	btn_dock_mine.button_down.connect(func() -> void: dock_mining_held = true)
	btn_dock_mine.button_up.connect(func() -> void: dock_mining_held = false)
	btn_dock_exit.pressed.connect(func() -> void: exit_cave.emit())
	minimap_ctrl.draw.connect(_draw_minimap)

	var dock_row: HBoxContainer = get_node_or_null("HUD/ActionDockPanel/DockRow")
	if dock_row != null:
		btn_dock_weapon = Button.new()
		btn_dock_weapon.text = "⚡ BLASTER [Q]"
		btn_dock_weapon.tooltip_text = "Click / [Space] to Fire • [Q] to switch Pulse Blaster / Arc Scatter"
		btn_dock_weapon.pressed.connect(_toggle_weapon_mode)
		TerminalUI.style_pill_button(btn_dock_weapon, TerminalUI.ACCENT_CYAN, true)
		dock_row.add_child(btn_dock_weapon)
		dock_row.move_child(btn_dock_weapon, 0)

		btn_dock_scan = Button.new()
		btn_dock_scan.text = "◎ SCAN [R]"
		btn_dock_scan.tooltip_text = "Bio-Scan Sonar Pulse — reveals dark cavern fauna & awards +25 Cr per new species"
		btn_dock_scan.pressed.connect(_trigger_bio_scan)
		TerminalUI.style_pill_button(btn_dock_scan, TerminalUI.ACCENT_GREEN, false)
		dock_row.add_child(btn_dock_scan)
		dock_row.move_child(btn_dock_scan, 1)

	combat = FaunaCombatScript.new()

	# Smooth per-pixel radial headlamp & cavern darkness vignette (layer 1, strictly below HUD on layer 5!)
	var hud_layer: CanvasLayer = get_node_or_null("HUD")
	if hud_layer != null:
		hud_layer.layer = 5
	var light_layer := CanvasLayer.new()
	light_layer.layer = 1
	add_child(light_layer)
	var light_rect := ColorRect.new()
	light_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	light_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	light_overlay_mat = ShaderMaterial.new()
	light_overlay_mat.shader = CAVE_LIGHTING_SHADER
	light_rect.material = light_overlay_mat
	light_layer.add_child(light_rect)

	NetworkClient.room_event_received.connect(_on_room_event_received)
	NetworkClient.room_snapshot_mined.connect(_on_room_snapshot_mined)
	NetworkClient.room_snapshot_drilled.connect(_on_room_snapshot_drilled)
	setup_cave(UniverseState.landed_body_index)


func _exit_tree() -> void:
	SynthAudio.stop_loops()
	if NetworkClient.room_event_received.is_connected(_on_room_event_received):
		NetworkClient.room_event_received.disconnect(_on_room_event_received)
	if NetworkClient.room_snapshot_mined.is_connected(_on_room_snapshot_mined):
		NetworkClient.room_snapshot_mined.disconnect(_on_room_snapshot_mined)
	if NetworkClient.room_snapshot_drilled.is_connected(_on_room_snapshot_drilled):
		NetworkClient.room_snapshot_drilled.disconnect(_on_room_snapshot_drilled)


func _on_room_snapshot_mined(_mined_ast_ids: Array, mined_cave_ids: Array) -> void:
	if cave_data.is_empty():
		return
	for nid in mined_cave_ids:
		_mark_cave_node_mined(String(nid))


func _on_room_snapshot_drilled(drilled_tiles: Array) -> void:
	if cave_data.is_empty():
		return
	for raw_k in drilled_tiles:
		var parts := String(raw_k).split(",")
		if parts.size() == 2:
			_apply_drilled_tile(Vector2i(int(parts[0]), int(parts[1])), false)


func _on_room_event_received(event_type: String, data: Dictionary) -> void:
	if event_type == "mine_cave_node":
		_mark_cave_node_mined(String(data.get("node_id", "")))
	elif event_type == "drill_tile":
		_apply_drilled_tile(Vector2i(int(data.get("tx", -999)), int(data.get("ty", -999))), false)
	elif combat != null and event_type == "blaster_shot":
		combat.spawn_remote_blaster_fx(data, astronaut_pos, _spawn_cave_fx)
	elif combat != null and event_type == "fauna_hit":
		combat.apply_remote_fauna_hit(data, _spawn_cave_fx, func(cr: Dictionary, loot_txt: String) -> void:
			_show_toast("DEFEATED %s — %s" % [String(cr["name"]).to_upper(), loot_txt])
			minimap_ctrl.queue_redraw()
		)
	elif combat != null and event_type == "fauna_kill":
		combat.apply_remote_fauna_kill(data, _spawn_cave_fx)
		minimap_ctrl.queue_redraw()
	elif combat != null and event_type == "fauna_shot":
		combat.spawn_remote_fauna_shot(data, _spawn_cave_fx)
	elif combat != null and event_type == "fauna_sync":
		combat.apply_remote_fauna_sync(data)


func _mark_cave_node_mined(node_id: String) -> void:
	if node_id == "" or cave_data.is_empty():
		return
	UniverseState.mined_cave_nodes[cave_key_prefix + node_id] = true
	for n in cave_data.get("ore_nodes", []):
		if String(n["id"]) == node_id:
			n["mined"] = true
			break


func setup_cave(p_body_index: int) -> void:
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
	var cycle_id := UniverseState.seismic_cycle_id
	active_cave_cycle_id = cycle_id
	_rollover_evacuating = false
	var dungeon_id := UniverseState.active_cave_dungeon_id

	cave_data = UniverseGenerator.generate_cave(
		UniverseState.universe_seed,
		UniverseState.current_gx,
		UniverseState.current_gy,
		body_index,
		cycle_id,
		biome_key,
		dungeon_id
	)
	var ts_seed := UniverseGenerator.hash_coords(
		UniverseState.universe_seed,
		UniverseState.current_gx,
		UniverseState.current_gy,
		92000 + body_index * 83 + cycle_id + dungeon_id * 197
	)
	tileset_pack = SurfaceTilesetScript.build_biome_pack(appearance, ts_seed)
	if combat != null:
		combat.reset_suit()
		combat.fauna_sprites = SurfaceTilesetScript.build_fauna_sprites(appearance)
		combat.spawn_cave_fauna(cave_data, biome_key, TILE_SIZE, ts_seed)
	cave_key_prefix = "%d_%d_%d_%d_%d_" % [UniverseState.current_gx, UniverseState.current_gy, body_index, cycle_id, dungeon_id]

	# Milestone 4.2: Seismic Crystal Bloom — spawn bonus Warp Crystal veins via independent sub-seed salt (never shifts base cave RNG!)
	var bloom := UniverseState.get_bloom_info(UniverseState.current_gx, UniverseState.current_gy)
	bloom_active = bool(bloom.get("active", false))
	bloom_yield_mult = int(bloom.get("yield_mult", 1))
	if bloom_active:
		_inject_bloom_crystals(int(bloom.get("window_id", 0)), int(bloom.get("bonus_crystals", 4)))

	# Restore already-mined nodes, claimed ruin caches & drilled walls for this cycle
	for node in cave_data["ore_nodes"]:
		if UniverseState.mined_cave_nodes.has(cave_key_prefix + String(node["id"])):
			node["mined"] = true
	for rc in cave_data.get("ruin_caches", []):
		if UniverseState.mined_cave_nodes.has(cave_key_prefix + String(rc["id"])):
			rc["claimed"] = true
	var cave_drill_key := cave_key_prefix
	var saved_drills = UniverseState.drilled_cave_tiles.get(cave_drill_key, [])
	if saved_drills is Array:
		var w_c: int = int(cave_data["width"])
		var h_c: int = int(cave_data["height"])
		for tk_s in saved_drills:
			var parts := String(tk_s).split(",")
			if parts.size() >= 2:
				var dtx := int(parts[0])
				var dty := int(parts[1])
				if dtx > 1 and dty > 1 and dtx < w_c - 2 and dty < h_c - 2:
					cave_data["tiles"][dty][dtx] = 0

	var exit_t: Vector2i = cave_data["exit_tile"]
	var restore_saved := UniverseState.restore_cave_saved_pos
	UniverseState.restore_cave_saved_pos = false
	astronaut_pos = _tile_center(exit_t)
	if restore_saved and UniverseState.saved_astronaut_valid and UniverseState.saved_cave_cycle_id == cycle_id:
		var cand := UniverseState.saved_astronaut_pos
		var ct := _world_to_tile(cand)
		var tiles_arr: Array = cave_data["tiles"]
		if ct.y >= 0 and ct.y < int(cave_data["height"]) and ct.x >= 0 and ct.x < int(cave_data["width"]) and int(tiles_arr[ct.y][ct.x]) != 1:
			astronaut_pos = cand
	camera.position = astronaut_pos
	sync_location_state_to_universe()
	NetworkClient.send_presence(UniverseState.current_gx, UniverseState.current_gy, "cave")
	var room_id := "cave:%d,%d:%d:%d" % [UniverseState.current_gx, UniverseState.current_gy, body_index, cycle_id]
	if dungeon_id > 0:
		room_id = "cave:%d,%d:%d:%d:%d" % [UniverseState.current_gx, UniverseState.current_gy, body_index, cycle_id, dungeon_id]
	NetworkClient.join_room(room_id, {
		"x": astronaut_pos.x,
		"y": astronaut_pos.y,
		"vx": 0.0,
		"vy": 0.0,
		"ship_class": UniverseState.active_ship_class,
	})
	var d_name := UniverseState.active_cave_name.to_upper() if UniverseState.active_cave_name != "" else "SEISMIC CAVERN #%d" % cycle_id
	if bloom_active:
		_show_toast("SEISMIC CRYSTAL BLOOM ACTIVE IN %s! 2x ORE + BONUS CRYSTALS!" % d_name)
	else:
		_show_toast("ENTERED %s — MINE GLOWING VEINS WITH [F] OR [LMB]" % d_name)


func _inject_bloom_crystals(window_id: int, count: int) -> void:
	var tiles: Array = cave_data["tiles"]
	var exit_t: Vector2i = cave_data["exit_tile"]
	var w: int = cave_data["width"]
	var h: int = cave_data["height"]
	var occupied: Dictionary = {}
	for n in cave_data["ore_nodes"]:
		occupied[n["tile"]] = true

	var candidates: Array[Vector2i] = []
	for y in range(2, h - 2):
		for x in range(2, w - 2):
			var t := Vector2i(x, y)
			if int(tiles[y][x]) == 0 and not occupied.has(t) and t.distance_to(exit_t) > 3.0:
				candidates.append(t)

	if candidates.is_empty():
		return
	var brng := RandomNumberGenerator.new()
	brng.seed = UniverseStateScript.event_hash_int(UniverseState.universe_seed, UniverseState.current_gx * 31 + UniverseState.current_gy, body_index, window_id, 88421)
	var added := 0
	var attempts := 0
	while added < count and attempts < 40 and not candidates.is_empty():
		attempts += 1
		var idx := brng.randi() % candidates.size()
		var t: Vector2i = candidates[idx]
		candidates.remove_at(idx)
		cave_data["ore_nodes"].append({
			"id": "bloom_%d_%d" % [t.x, t.y],
			"tile": t,
			"ore_type": "crystal",
			"hp": 1.15,
			"yield_amount": brng.randi_range(3, 5),
			"mined": false,
			"is_bloom": true,
		})
		added += 1


func _tile_center(t: Vector2i) -> Vector2:
	return Vector2((float(t.x) + 0.5) * TILE_SIZE, (float(t.y) + 0.5) * TILE_SIZE)


func _world_to_tile(p: Vector2) -> Vector2i:
	return Vector2i(int(floor(p.x / TILE_SIZE)), int(floor(p.y / TILE_SIZE)))


func _show_toast(msg: String) -> void:
	toast_text = msg
	toast_timer = 3.2


func _toggle_weapon_mode() -> void:
	if combat == null:
		return
	combat.toggle_weapon()
	var wd: Dictionary = combat.get_weapon_def()
	SynthAudio.play("ui_click", -7.0)
	_show_toast("EQUIPPED %s — [LMB / SPACE] FIRE" % String(wd["name"]).to_upper())


func _trigger_bio_scan() -> void:
	if combat == null:
		return
	var res: Dictionary = combat.trigger_bio_scan(astronaut_pos, _spawn_cave_fx)
	if not bool(res.get("ok", false)):
		return
	var bonus := int(res.get("bonus_credits", 0))
	var det := int(res.get("detected", 0))
	var new_sp: Array = res.get("new_species", [])
	if bonus > 0:
		_show_toast("◎ BIO-SCAN: CATALOGED %s (+%d Cr!)" % [", ".join(new_sp).to_upper(), bonus])
	else:
		_show_toast("◎ BIO-SCAN PULSE: %d CAVERN FAUNA SIGNATURES DETECTED" % det)
	minimap_ctrl.queue_redraw()


func _unhandled_input(event: InputEvent) -> void:
	InputBindings.track_input_device(event)
	if InputBindings.global_modal_open or get_viewport().gui_get_focus_owner() is LineEdit:
		return
	if event.is_action_pressed("ui_back"):
		exit_cave.emit()
	elif event.is_action_pressed("retro_sas") and not (InputBindings.using_gamepad and event.is_action_pressed("ui_back")):
		_trigger_bio_scan()
	elif InputBindings.using_gamepad and event.is_action_pressed("toggle_supercruise"):
		_trigger_bio_scan()
	elif event.is_action_pressed("weapon_switch"):
		_toggle_weapon_mode()
	elif event.is_action_pressed("blink_warp"):
		if combat != null:
			var aim_pt := (astronaut_pos + gamepad_aim_dir * 140.0) if InputBindings.using_gamepad else get_global_mouse_position()
			combat.fire_player_weapon(astronaut_pos, aim_pt, _spawn_cave_fx)
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed and combat != null:
			var mpos := get_global_mouse_position()
			var clicking_ore := false
			if mining_target_index >= 0:
				var tn: Dictionary = cave_data["ore_nodes"][mining_target_index]
				if mpos.distance_to(_tile_center(tn["tile"])) < TILE_SIZE * 1.1:
					clicking_ore = true
			if not clicking_ore:
				combat.fire_player_weapon(astronaut_pos, mpos, _spawn_cave_fx)
	elif event.is_action_pressed("interact"):
		if nearest_ruin_index >= 0:
			_try_scan_nearest_ruin()
			return
		var exit_pos := _tile_center(cave_data["exit_tile"])
		if astronaut_pos.distance_to(exit_pos) < TILE_SIZE * 1.8:
			exit_cave.emit()
		else:
			_show_toast("RETURN TO ENTRY SHAFT TO EXIT — OR EXPLORE DEEPER FOR ANCIENT RUIN CACHES!")


func _try_scan_nearest_ruin() -> void:
	var ruins: Array = cave_data.get("ruin_caches", [])
	if nearest_ruin_index < 0 or nearest_ruin_index >= ruins.size():
		return
	var rc: Dictionary = ruins[nearest_ruin_index]
	if bool(rc.get("claimed", false)):
		return
	rc["claimed"] = true
	UniverseState.mined_cave_nodes[cave_key_prefix + String(rc["id"])] = true
	var cr := int(rc.get("credits", 240))
	var cry := int(rc.get("crystal", 5))
	UniverseState.credits += cr
	UniverseState.add_ore("crystal", cry)
	var got_ruin_qcore := CharterDomain.roll_drop(UniverseState, "cave_ruins_quantum_core", 0.0, true)
	if got_ruin_qcore:
		UniverseState.add_ship_item("quantum_core", 1)
	var bp := UniverseState.try_discover_frontier_blueprint(UniverseState.current_gx, UniverseState.current_gy)
	UniverseState.mark_dirty()
	UniverseState.save_profile(true)
	SynthAudio.play("ui_confirm", -3.0)
	shake_strength = minf(6.5, shake_strength + 3.2)
	var fx_tag := ("+1 ◈ Q-CORE  +%d Cr" % cr) if got_ruin_qcore else ("+%d Cr +%d Cry" % [cr, cry])
	_spawn_cave_fx(_tile_center(rc["tile"]), Color(0.84, 0.48, 1.0), 22, fx_tag)
	var q_txt := "+1 QUANTUM CORE, " if got_ruin_qcore else ""
	if bp != "":
		var bp_name := String(GameCatalog.BLUEPRINTS.get(bp, {}).get("name", bp)).to_upper()
		_show_toast("★ %s DECODED: %s+%d Cr, +%d Cry & BLUEPRINT [%s]!" % [String(rc["name"]), q_txt, cr, cry, bp_name])
	else:
		_show_toast("★ %s LOOTED: %s+%d Cr & +%d WARP CRYSTAL!" % [String(rc["name"]), q_txt, cr, cry])
	minimap_ctrl.queue_redraw()


func _process(delta: float) -> void:
	if cave_data.is_empty():
		return
	_anim_t += delta
	# Detect live hourly Seismic Cycle rollover so players are safely evacuated instead of trapped in a ghost cycle!
	_cycle_check_timer += delta
	if _cycle_check_timer >= 0.15 or UniverseState.seismic_cycle_id != active_cave_cycle_id:
		_cycle_check_timer = 0.0
		UniverseState.get_seismic_remaining_sec()
		if active_cave_cycle_id >= 0 and UniverseState.seismic_cycle_id != active_cave_cycle_id and not _rollover_evacuating:
			_rollover_evacuating = true
			SynthAudio.play("ui_error", -3.0, 0.72)
			UniverseState.notify("⚠ SEISMIC CYCLE SHIFTED — EMERGENCY EVACUATION TO SURFACE!")
			exit_cave.emit()
			return
	if hazard_cooldown > 0.0:
		hazard_cooldown = maxf(0.0, hazard_cooldown - delta)

	var ui_typing := (get_viewport().gui_get_focus_owner() is LineEdit) or InputBindings.global_modal_open
	var move := Vector2.ZERO if ui_typing else Input.get_vector("move_left", "move_right", "move_up", "move_down")

	var prev_pos := astronaut_pos
	if move != Vector2.ZERO:
		var candidate := astronaut_pos + move.normalized() * 175.0 * delta
		if _can_walk_to(candidate):
			astronaut_pos = candidate
		elif _can_walk_to(Vector2(candidate.x, astronaut_pos.y)):
			astronaut_pos.x = candidate.x
		elif _can_walk_to(Vector2(astronaut_pos.x, candidate.y)):
			astronaut_pos.y = candidate.y
	var vel := (astronaut_pos - prev_pos) / maxf(delta, 0.001)
	var rstick := InputBindings.get_right_stick()
	if rstick != Vector2.ZERO:
		gamepad_aim_dir = rstick.normalized()
	elif move != Vector2.ZERO and InputBindings.using_gamepad:
		gamepad_aim_dir = move.normalized()
	if InputBindings.using_gamepad and not ui_typing and combat != null and Input.is_action_pressed("blink_warp"):
		combat.fire_player_weapon(astronaut_pos, astronaut_pos + gamepad_aim_dir * 140.0, _spawn_cave_fx)

	camera.position = camera.position.lerp(astronaut_pos, clampf(delta * 10.0, 0.0, 1.0))

	# Find nearest unmined ore node within laser reach
	mining_target_index = -1
	# Subtle subterranean cavern echo ambience pings
	if DisplayServer.get_name() != "headless":
		_cave_ambience_timer -= delta
		if _cave_ambience_timer <= 0.0:
			_cave_ambience_timer = randf_range(4.5, 9.5)
			SynthAudio.play("cavern_drip", randf_range(-19.0, -14.0), randf_range(0.82, 1.24))

	var best_dist := TILE_SIZE * 2.3
	var nodes: Array = cave_data["ore_nodes"]
	for i in range(nodes.size()):
		var n: Dictionary = nodes[i]
		if bool(n["mined"]):
			continue
		var d := astronaut_pos.distance_to(_tile_center(n["tile"]))
		if d < best_dist:
			best_dist = d
			mining_target_index = i

	var lmb_mining := false
	if mining_target_index >= 0 and Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		var tn: Dictionary = nodes[mining_target_index]
		if get_global_mouse_position().distance_to(_tile_center(tn["tile"])) < TILE_SIZE * 1.15:
			lmb_mining = true
	is_mining = mining_target_index >= 0 and (dock_mining_held or Input.is_action_pressed("mine") or lmb_mining)
	is_drilling_wall = false
	if is_mining:
		drill_target_tile = Vector2i(-999, -999)
		drill_progress = 0.0
		var target: Dictionary = nodes[mining_target_index]
		target["hp"] = float(target["hp"]) - delta * 1.35 * UniverseState.get_bp_mining_mult()
		if float(target["hp"]) <= 0.0:
			target["mined"] = true
			UniverseState.mined_cave_nodes[cave_key_prefix + String(target["id"])] = true
			NetworkClient.send_room_event("mine_cave_node", {"node_id": String(target["id"])})
			var otype := String(target["ore_type"])
			var frontier_mult := UniverseState.get_frontier_richness_mult(UniverseState.current_gx, UniverseState.current_gy)
			var sub_cave_mult := float(appearance.get("cave_yield_mult", 1.0))
			var amt := maxi(1, int(roundf(float(target["yield_amount"]) * float(bloom_yield_mult) * frontier_mult * sub_cave_mult * UniverseState.get_bp_mining_mult() * UniverseState.get_station_yield_mult())))
			var added := UniverseState.add_ore(otype, amt)
			var oname := String(GameCatalog.ORES[otype]["name"]).to_upper()
			var got_qcore := false
			if otype == "crystal":
				if CharterDomain.roll_drop(UniverseState, "cave_crystal_vein_quantum_core", 0.0, true):
					UniverseState.add_ship_item("quantum_core", 1)
					got_qcore = true
			if added > 0:
				var ocol: Color = GameCatalog.ORES[otype]["color"]
				SynthAudio.play("mine_pop", -5.5, randf_range(0.92, 1.14))
				shake_strength = minf(6.0, shake_strength + 2.8)
				if got_qcore:
					_spawn_cave_fx(_tile_center(target["tile"]), Color(0.76, 0.48, 1.0), 18, "+%d %s +1 ◈ Q-CORE!" % [added, oname.left(3)])
					_show_toast("★ DEEP VEIN RECOVERY: +%d %s & +1 QUANTUM CORE!" % [added, oname])
				else:
					_spawn_cave_fx(_tile_center(target["tile"]), ocol, 12, "+%d %s" % [added, oname.left(3)])
					_show_toast("EXTRACTED +%d %s (%d/%d CARGO)" % [added, oname, UniverseState.get_cargo_used(), UniverseState.get_cargo_cap()])
			elif got_qcore:
				SynthAudio.play("ui_confirm", -4.5)
				_spawn_cave_fx(_tile_center(target["tile"]), Color(0.76, 0.48, 1.0), 18, "+1 ◈ Q-CORE!")
				_show_toast("★ RECOVERED +1 QUANTUM CORE! (ORE CARGO FULL)")
			else:
				SynthAudio.play("ui_error", -7.0)
				_show_toast("SHIP CARGO FULL (%d/%d) — RETURN TO ORBIT & DOCK AT CARRIER!" % [UniverseState.get_cargo_used(), UniverseState.get_cargo_cap()])
	elif mining_target_index < 0:
		var cand_drill := _find_drill_target()
		if cand_drill != drill_target_tile:
			drill_target_tile = cand_drill
			drill_progress = 0.0
		var want_drill := (not ui_typing) and (dock_mining_held or Input.is_action_pressed("mine"))
		if want_drill and drill_target_tile != Vector2i(-999, -999):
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

	SynthAudio.set_continuous_loops(0.0, 1.0, 1.0 if (is_mining or is_drilling_wall) else 0.0, 0.0)
	if shake_strength > 0.05:
		shake_strength = lerpf(shake_strength, 0.0, clampf(delta * 11.0, 0.0, 1.0))
		camera.offset = Vector2(randf_range(-1.0, 1.0), randf_range(-1.0, 1.0)) * shake_strength
	else:
		shake_strength = 0.0
		camera.offset = Vector2.ZERO
	for fi in range(fx_bursts.size() - 1, -1, -1):
		var p: Dictionary = fx_bursts[fi]
		p["life"] = float(p["life"]) - delta
		if float(p["life"]) <= 0.0:
			fx_bursts.remove_at(fi)
			continue
		p["pos"] = (p["pos"] as Vector2) + (p["vel"] as Vector2) * delta
		if String(p["glyph"]) == "":
			p["vel"] = (p["vel"] as Vector2) * pow(0.15, delta)

	if toast_timer > 0.0:
		toast_timer = maxf(0.0, toast_timer - delta)

	var m_tx := 0.0
	var m_ty := 0.0
	if is_mining and mining_target_index >= 0 and mining_target_index < nodes.size():
		var tc := _tile_center(nodes[mining_target_index]["tile"])
		m_tx = tc.x
		m_ty = tc.y
	NetworkClient.send_realtime_state({
		"x": astronaut_pos.x,
		"y": astronaut_pos.y,
		"vx": vel.x,
		"vy": vel.y,
		"angle": 0.0,
		"ship_class": UniverseState.active_ship_class,
		"mining": is_mining and mining_target_index >= 0,
		"mining_tx": m_tx,
		"mining_ty": m_ty,
	})

	# Check nearest Ancient Ruin Cache & active Sub-Biome Hazards
	nearest_ruin_index = -1
	var ruins: Array = cave_data.get("ruin_caches", [])
	for ri in range(ruins.size()):
		var rc: Dictionary = ruins[ri]
		if bool(rc.get("claimed", false)):
			continue
		if astronaut_pos.distance_to(_tile_center(rc["tile"])) < TILE_SIZE * 1.85:
			nearest_ruin_index = ri
			break

	if hazard_cooldown <= 0.0:
		for hz in cave_data.get("hazards", []):
			var h_wave := sin(_anim_t * 2.6 + float(hz.get("phase", 0.0)))
			if h_wave > 0.55:
				var hpos := _tile_center(hz["tile"])
				if astronaut_pos.distance_to(hpos) < TILE_SIZE * 0.62:
					hazard_cooldown = 1.15
					var push_dir := (astronaut_pos - hpos).normalized()
					if push_dir.length_squared() < 0.01:
						push_dir = Vector2.LEFT
					var knocked := astronaut_pos + push_dir * 32.0
					if _can_walk_to(knocked):
						astronaut_pos = knocked
					shake_strength = minf(6.5, shake_strength + 3.6)
					if combat != null:
						combat.apply_hazard_damage(
							14.0,
							push_dir,
							_spawn_cave_fx,
							Callable(),
							func() -> void:
								astronaut_pos = _tile_center(cave_data["exit_tile"])
								camera.position = astronaut_pos
								shake_strength = 6.5
								_spawn_cave_fx(astronaut_pos, Color(0.32, 0.96, 0.85), 18, "MED-EVAC!")
								_show_toast("SUIT BREACHED BY THERMAL VENT — RECALLED TO CAVERN EXIT!"),
							astronaut_pos
						)
					else:
						SynthAudio.play("ui_error", -5.0, 0.72)
						_spawn_cave_fx(hpos, appearance.get("accent", Color(1.0, 0.45, 0.2)), 10, "⚠ HAZARD!")
					_show_toast("⚠ SUBTERRANEAN VENT ERUPTION (-14 SHD) — TIME YOUR CROSSING!")
					break

	if combat != null:
		var empty_domes: Array[Dictionary] = []
		var empty_turrets: Array[Dictionary] = []
		combat.step(
			delta,
			astronaut_pos,
			_can_walk_to,
			empty_domes,
			empty_turrets,
			Rect2(),
			_spawn_cave_fx,
			func(_dmg: float, push_dir: Vector2) -> void:
				shake_strength = minf(6.0, shake_strength + 2.8)
				var knocked := astronaut_pos + push_dir * 16.0
				if _can_walk_to(knocked):
					astronaut_pos = knocked,
			func(cr: Dictionary, loot_txt: String) -> void:
				_show_toast("DEFEATED %s — %s" % [String(cr["name"]).to_upper(), loot_txt])
				minimap_ctrl.queue_redraw(),
			func() -> void:
				astronaut_pos = _tile_center(cave_data["exit_tile"])
				camera.position = astronaut_pos
				shake_strength = 6.5
				_spawn_cave_fx(astronaut_pos, Color(0.32, 0.96, 0.85), 18, "MED-EVAC!")
				_show_toast("SUIT BREACHED — EMERGENCY BEACON RECALLED YOU TO CAVERN EXIT!")
		)

	_hud_timer += delta
	if _hud_timer >= 0.10:
		_hud_timer = 0.0
		_update_hud()
		minimap_ctrl.queue_redraw()
	_update_cave_lighting_uniforms()
	queue_redraw()


func _update_cave_lighting_uniforms() -> void:
	if light_overlay_mat == null or cave_data.is_empty():
		return
	var vp_sz := get_viewport_rect().size
	if vp_sz.x <= 1.0 or vp_sz.y <= 1.0:
		return
	var xform := get_canvas_transform()
	if _light_positions_buf.size() != 8:
		_light_positions_buf.resize(8)
		_light_radii_buf.resize(8)
	var zoom_scale := maxf(0.4, camera.zoom.y)
	var cnt := 0
	# 1. Local astronaut primary headlamp (generous soft radial cone!)
	var astro_scr := xform * astronaut_pos
	_light_positions_buf[cnt] = Vector2(astro_scr.x / vp_sz.x, astro_scr.y / vp_sz.y)
	_light_radii_buf[cnt] = (340.0 * zoom_scale) / vp_sz.y
	cnt += 1
	# 2. Entry / Exit shaft beacon light
	var exit_scr := xform * _tile_center(cave_data["exit_tile"])
	_light_positions_buf[cnt] = Vector2(exit_scr.x / vp_sz.x, exit_scr.y / vp_sz.y)
	_light_radii_buf[cnt] = (210.0 * zoom_scale) / vp_sz.y
	cnt += 1
	# 3. Unclaimed Ancient Ruin Caches & Co-op explorers (up to 8 total lights)
	for rc in cave_data.get("ruin_caches", []):
		if cnt >= 8:
			break
		if not bool(rc.get("claimed", false)):
			var rscr := xform * _tile_center(rc["tile"])
			_light_positions_buf[cnt] = Vector2(rscr.x / vp_sz.x, rscr.y / vp_sz.y)
			_light_radii_buf[cnt] = (190.0 * zoom_scale) / vp_sz.y
			cnt += 1
	for pid in NetworkClient.room_peers.keys():
		if cnt >= 8:
			break
		var pscr := xform * Vector2(NetworkClient.room_peers[pid].get("render_pos", Vector2.ZERO))
		_light_positions_buf[cnt] = Vector2(pscr.x / vp_sz.x, pscr.y / vp_sz.y)
		_light_radii_buf[cnt] = (280.0 * zoom_scale) / vp_sz.y
		cnt += 1
	for i in range(cnt, 8):
		_light_positions_buf[i] = Vector2(-2.0, -2.0)
		_light_radii_buf[i] = 0.05
	light_overlay_mat.set_shader_parameter("light_count", cnt)
	light_overlay_mat.set_shader_parameter("light_positions", _light_positions_buf)
	light_overlay_mat.set_shader_parameter("light_radii", _light_radii_buf)
	light_overlay_mat.set_shader_parameter("aspect", vp_sz.x / vp_sz.y)


func _can_walk_to(p: Vector2) -> bool:
	var t := _world_to_tile(p)
	var w: int = cave_data["width"]
	var h: int = cave_data["height"]
	if t.x < 0 or t.y < 0 or t.x >= w or t.y >= h:
		return false
	var tiles: Array = cave_data["tiles"]
	return int(tiles[t.y][t.x]) != 1


func _is_tile_drillable(tc: Vector2i) -> bool:
	if cave_data.is_empty():
		return false
	var w: int = int(cave_data["width"])
	var h: int = int(cave_data["height"])
	if tc.x <= 1 or tc.y <= 1 or tc.x >= w - 2 or tc.y >= h - 2:
		return false
	var tiles: Array = cave_data["tiles"]
	return int(tiles[tc.y][tc.x]) == 1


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
	cave_data["tiles"][tc.y][tc.x] = 0
	var cave_drill_key := cave_key_prefix
	var cur_drills: Array = UniverseState.drilled_cave_tiles.get(cave_drill_key, [])
	var drill_s := "%d,%d" % [tc.x, tc.y]
	if not cur_drills.has(drill_s):
		cur_drills.append(drill_s)
		UniverseState.drilled_cave_tiles[cave_drill_key] = cur_drills
		UniverseState.mark_dirty()
	_minimap_floor_dirty = true
	var wp := _tile_center(tc)
	var rubble_col: Color = appearance.get("wall", biome_def.get("wall", Color(0.50, 0.46, 0.42)))
	_spawn_cave_fx(wp, rubble_col.lightened(0.22), 14, "BREACHED!" if is_local else "")
	if is_local:
		var ore_k := "titanium" if (String(body_data.get("biome", "")) == "volcanic" or String(body_data.get("biome", "")) == "crystal") else "iron"
		var added := UniverseState.add_ore(ore_k, 1)
		SynthAudio.play("rock_fracture", -3.5, randf_range(0.90, 1.08))
		shake_strength = minf(6.5, shake_strength + 3.2)
		NetworkClient.send_room_event("drill_tile", {"tx": tc.x, "ty": tc.y})
		if added > 0:
			_show_toast("⛏ DRILLED CAVERN WALL (+1 %s)" % String(GameCatalog.ORES[ore_k]["name"]).to_upper())
		else:
			_show_toast("⛏ DRILLED CAVERN WALL!")
	minimap_ctrl.queue_redraw()
	queue_redraw()


func _get_current_chamber_name() -> String:
	var best_name := "CONNECTING TUNNEL"
	var best_d := 9999.0
	var my_t := _world_to_tile(astronaut_pos)
	for ch in cave_data.get("chambers", []):
		var cc: Vector2i = ch["center"]
		var d := Vector2(my_t).distance_to(Vector2(cc))
		var lim := maxf(float(ch.get("rx", 4)), float(ch.get("ry", 4))) + 1.5
		if d <= lim and d < best_d:
			best_d = d
			best_name = String(ch.get("name", "CAVERN"))
	return best_name


func _update_hud() -> void:
	var rem := UniverseState.get_seismic_remaining_sec()
	var remaining_nodes := 0
	for n in cave_data["ore_nodes"]:
		if not bool(n["mined"]):
			remaining_nodes += 1

	var coop_cnt := NetworkClient.get_room_peer_count()
	var coop_txt := " • CO-OP:%d" % (coop_cnt + 1) if coop_cnt > 0 else ""
	var bloom_txt := " ✦ 2x BLOOM" if bloom_active else ""
	var chamber_txt := _get_current_chamber_name()
	var suit_txt := ""
	if combat != null:
		suit_txt = "  •  SUIT HP:%d SHD:%d  •  FAUNA:%d" % [int(roundf(combat.suit_hp)), int(roundf(combat.suit_shield)), combat.count_alive()]
	info_label.text = (
		"%s  •  %s  •  [%s]%s%s\n" % [String(body_data["name"]).to_upper(), String(appearance.get("sub_name", "CAVERN")).to_upper(), chamber_txt, bloom_txt, coop_txt]
		+ "CYCLE #%d (%dm %02ds)  •  VEINS:%d%s" % [
			UniverseState.seismic_cycle_id, floori(float(rem) / 60.0), rem % 60,
			remaining_nodes, suit_txt,
		]
	)
	var c_used := UniverseState.get_cargo_used()
	var c_cap := UniverseState.get_cargo_cap()
	var c_col := TerminalUI.ACCENT_RED if c_used >= c_cap else (TerminalUI.ACCENT_AMBER if float(c_used) / maxf(float(c_cap), 1.0) > 0.8 else TerminalUI.ACCENT_CYAN)
	TerminalUI.update_gauge(gauge_cargo, float(c_used), float(c_cap), "%d/%d" % [c_used, c_cap], c_col)

	var exit_pos := _tile_center(cave_data["exit_tile"])
	var near_exit := astronaut_pos.distance_to(exit_pos) < TILE_SIZE * 1.8
	btn_dock_ruin.visible = (nearest_ruin_index >= 0)
	btn_dock_mine.visible = (mining_target_index >= 0 or drill_target_tile != Vector2i(-999, -999))
	if not btn_dock_mine.visible:
		dock_mining_held = false
	var mine_k := InputBindings.hint("F", "X")
	var wpn_k := InputBindings.hint("Q", "D→")
	var scan_k := InputBindings.hint("R", "LB")
	var act_k := InputBindings.hint("E", "A")
	var back_k := InputBindings.hint("ESC", "B")
	if mining_target_index >= 0:
		btn_dock_mine.text = "◈ MINING..." if is_mining else ("◈ MINE [%s]" % mine_k)
	elif drill_target_tile != Vector2i(-999, -999):
		btn_dock_mine.text = "⛏ DRILLING..." if is_drilling_wall else ("⛏ DRILL WALL [%s]" % mine_k)
	if combat != null and btn_dock_weapon != null:
		var wd: Dictionary = combat.get_weapon_def()
		var wsig := "%s|%d" % [String(combat.active_weapon), InputBindings.device_change_seq]
		if wsig != _last_weapon_sig:
			_last_weapon_sig = wsig
			btn_dock_weapon.text = "⚡ %s [%s]" % [String(wd.get("short", "BLASTER")), wpn_k]
			TerminalUI.style_pill_button(btn_dock_weapon, wd.get("color", TerminalUI.ACCENT_CYAN), true)
		btn_dock_scan.text = ("◎ SCAN [%s]" % scan_k) if combat.scan_cooldown <= 0.0 else "◎ %.0fs" % ceilf(combat.scan_cooldown)
	btn_dock_exit.text = ("▲ EXIT TO SURFACE [%s]" % act_k) if near_exit else ("▲ EXIT CAVE [%s]" % back_k)
	var esig := "1" if near_exit else "0"
	if esig != _last_exit_sig:
		_last_exit_sig = esig
		TerminalUI.style_pill_button(btn_dock_exit, TerminalUI.ACCENT_GREEN if near_exit else TerminalUI.BORDER_MUTED, near_exit)

	bottom_panel.visible = (toast_timer > 0.0)
	if bottom_panel.visible:
		prompt_label.text = toast_text


func _draw() -> void:
	if cave_data.is_empty():
		return

	var w: int = cave_data["width"]
	var h: int = cave_data["height"]
	var tiles: Array = cave_data["tiles"]
	var floor_col: Color = appearance.get("ground_b", biome_def["ground_b"]).darkened(0.32)
	var wall_col: Color = appearance.get("wall", biome_def["wall"]).darkened(0.36)
	var font := ThemeDB.fallback_font
	var cglyphs := PixelSprites.get_cave_glyphs()
	var ore_sym := String(cglyphs.get("ore", "◆"))
	var bloom_sym := String(cglyphs.get("bloom_ore", "✦"))
	var exit_sym := String(cglyphs.get("exit", "▲"))
	var pulse := 0.5 + 0.5 * sin(_anim_t * 5.0)
	var ground_tiles: Array = tileset_pack.get("ground_tiles", [])
	var cliff_face_tiles: Array = tileset_pack.get("cliff_face_tiles", [])
	var rock_outcrop_tiles: Array = tileset_pack.get("rock_outcrop_tiles", [])
	var mesa_top_tiles: Array = tileset_pack.get("mesa_top_tiles", [])
	var mesa_top_tex: Texture2D = tileset_pack.get("mesa_top", null)
	var ink_col: Color = tileset_pack.get("ink", Color(0.10, 0.08, 0.08))
	var shadow_col: Color = tileset_pack.get("shadow_col", Color(0.05, 0.04, 0.05, 0.42))
	var hi_col: Color = tileset_pack.get("highlight", Color(0.85, 0.78, 0.65))

	# Viewport culling on the 44x32 Multi-Chamber Dungeon!
	var vp_half := (get_viewport_rect().size / maxf(0.25, camera.zoom.x)) * 0.5 + Vector2(TILE_SIZE * 2.5, TILE_SIZE * 2.5)
	var vx0 := clampi(int(floor((camera.position.x - vp_half.x) / TILE_SIZE)), 0, w - 1)
	var vx1 := clampi(int(ceil((camera.position.x + vp_half.x) / TILE_SIZE)), 0, w - 1)
	var vy0 := clampi(int(floor((camera.position.y - vp_half.y) / TILE_SIZE)), 0, h - 1)
	var vy1 := clampi(int(ceil((camera.position.y + vp_half.y) / TILE_SIZE)), 0, h - 1)

	var floor_mod := Color(0.84, 0.84, 0.88, 1.0)
	var wall_exposed_mod := Color(0.88, 0.88, 0.92, 1.0)
	var wall_deep_mod := Color(0.48, 0.48, 0.54, 1.0)

	for y in range(vy0, vy1 + 1):
		for x in range(vx0, vx1 + 1):
			var rect := Rect2(x * TILE_SIZE, y * TILE_SIZE, TILE_SIZE, TILE_SIZE)
			var c := rect.get_center()
			var tval: int = int(tiles[y][x])
			var thash := absi(x * 89 + y * 137 + body_index * 19)

			if tval == 1:
				var south_open := (y + 1 < h and int(tiles[y + 1][x]) != 1)
				var north_open := (y > 0 and int(tiles[y - 1][x]) != 1)
				var west_open := (x > 0 and int(tiles[y][x - 1]) != 1)
				var east_open := (x + 1 < w and int(tiles[y][x + 1]) != 1)
				var exposed := south_open or north_open or west_open or east_open
				var is_isolated := south_open and north_open and west_open and east_open
				var mod_c := wall_exposed_mod if exposed else wall_deep_mod
				if is_isolated and not rock_outcrop_tiles.is_empty():
					if not ground_tiles.is_empty():
						draw_texture_rect(ground_tiles[thash % ground_tiles.size()], rect, false, floor_mod)
					draw_texture_rect(rock_outcrop_tiles[thash % rock_outcrop_tiles.size()], Rect2(rect.position - Vector2(3.0, 4.0), Vector2(TILE_SIZE + 6.0, TILE_SIZE + 6.0)), false, mod_c)
				else:
					if south_open and not cliff_face_tiles.is_empty():
						var ctex: Texture2D = cliff_face_tiles[thash % cliff_face_tiles.size()]
						draw_texture_rect(ctex, rect, false, mod_c)
					elif not mesa_top_tiles.is_empty():
						var mtex: Texture2D = mesa_top_tiles[thash % mesa_top_tiles.size()]
						draw_texture_rect(mtex, rect, false, mod_c)
					elif mesa_top_tex != null:
						draw_texture_rect(mesa_top_tex, rect, false, mod_c)
					else:
						draw_rect(rect, wall_col)
					var edge_dark := Color(ink_col.r, ink_col.g, ink_col.b, 0.72)
					if north_open:
						draw_rect(Rect2(rect.position, Vector2(TILE_SIZE, 2.0)), edge_dark)
						draw_rect(Rect2(rect.position + Vector2(2.0, 2.0), Vector2(TILE_SIZE - 4.0, 2.0)), Color(hi_col.r * 0.78, hi_col.g * 0.78, hi_col.b * 0.80, 0.55))
					if west_open:
						draw_rect(Rect2(rect.position, Vector2(2.0, TILE_SIZE)), edge_dark)
					if east_open:
						draw_rect(Rect2(rect.position + Vector2(TILE_SIZE - 2.0, 0.0), Vector2(2.0, TILE_SIZE)), edge_dark)
			else:
				if not ground_tiles.is_empty():
					var gtex: Texture2D = ground_tiles[thash % ground_tiles.size()]
					draw_texture_rect(gtex, rect, false, floor_mod)
				else:
					var fc_base := floor_col if ((x + y) % 2 == 0) else floor_col.darkened(0.08)
					draw_rect(rect, fc_base)
				# Cast cliff shadow onto cavern floor directly South of a rock wall!
				if y > 0 and int(tiles[y - 1][x]) == 1:
					draw_rect(Rect2(rect.position, Vector2(TILE_SIZE, 9.0)), Color(shadow_col.r, shadow_col.g, shadow_col.b, 0.50))
					draw_rect(Rect2(rect.position, Vector2(TILE_SIZE, 3.0)), Color(ink_col.r, ink_col.g, ink_col.b, 0.62))

			if tval == 2:
				# Glowing terminal exit shaft + upward pulse beacon
				draw_circle(c, 22.0, Color(0.28, 0.88, 1.0, 0.14 + pulse * 0.08))
				draw_circle(c, 15.0, Color(0.10, 0.18, 0.28))
				draw_arc(c, 15.0, 0.0, TAU, 24, Color(0.45, 0.94, 1.0, 0.92), 2.2)
				draw_arc(c, 16.0 + pulse * 8.0, 0.0, TAU, 24, Color(0.45, 0.94, 1.0, 0.55 - pulse * 0.42), 1.5)
				if font != null:
					draw_string(font, c + Vector2(-6.0, 5.0), exit_sym, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(0.62, 0.98, 1.0))
					draw_string(font, c + Vector2(-24.0, -22.0), "EXIT [%s]" % InputBindings.hint("E", "A"), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.55, 0.95, 1.0))

	# Draw Sub-Biome Environmental Hazards (Magma Cracks / Cryo Vents / Crystal Arcs / Gas Vents!)
	for hz in cave_data.get("hazards", []):
		var hc := _tile_center(hz["tile"])
		var htype := String(hz.get("type", "gas_vent"))
		var h_wave := sin(_anim_t * 2.6 + float(hz.get("phase", 0.0)))
		var active_h := (h_wave > 0.55)
		var hcol := Color(1.0, 0.36, 0.14) if htype == "magma_crack" else (Color(0.42, 0.90, 1.0) if htype == "cryo_vent" else (Color(0.84, 0.44, 1.0) if htype == "crystal_arc" else Color(0.88, 0.78, 0.28)))
		var r_h := 17.0 if active_h else 10.0
		draw_circle(hc, r_h + 6.0, Color(hcol.r, hcol.g, hcol.b, 0.28 if active_h else 0.08))
		draw_arc(hc, r_h, 0.0, TAU, 16, Color(hcol.r, hcol.g, hcol.b, 0.92 if active_h else 0.42), 2.2 if active_h else 1.2, true)
		if active_h:
			draw_circle(hc, 7.0, hcol.lightened(0.35))

	# Draw Ancient Seismic Ruin Vault Caches!
	for ri in range(cave_data.get("ruin_caches", []).size()):
		var rc: Dictionary = cave_data["ruin_caches"][ri]
		var rpos := _tile_center(rc["tile"])
		var claimed := bool(rc.get("claimed", false))
		var rcol := Color(0.45, 0.55, 0.65, 0.50) if claimed else Color(0.95, 0.78, 0.30, 0.95)
		draw_circle(rpos, 26.0, Color(rcol.r, rcol.g, rcol.b, 0.16 if not claimed else 0.04))
		draw_rect(Rect2(rpos - Vector2(13.0, 13.0), Vector2(26.0, 26.0)), Color(0.10, 0.08, 0.18))
		draw_rect(Rect2(rpos - Vector2(13.0, 13.0), Vector2(26.0, 26.0)), rcol, false, 2.4 if ri == nearest_ruin_index else 1.8)
		if font != null:
			draw_string(font, rpos + Vector2(-6.0, 5.0), "★", HORIZONTAL_ALIGNMENT_LEFT, -1, 15, rcol)
			draw_string(font, rpos + Vector2(-42.0, -20.0), "CACHE [LOOTED]" if claimed else ("★ RUIN CACHE [%s]" % InputBindings.hint("E", "A")), HORIZONTAL_ALIGNMENT_LEFT, -1, 9, rcol)

	# Draw glowing Ore Veins (pierce cave shadows so rich deposits beckon across tunnels!)
	for i in range(cave_data["ore_nodes"].size()):
		var n: Dictionary = cave_data["ore_nodes"][i]
		if bool(n["mined"]):
			continue
		var c := _tile_center(n["tile"])
		var odef: Dictionary = GameCatalog.ORES[String(n["ore_type"])]
		var col: Color = odef["color"]
		var is_bl := bool(n.get("is_bloom", false))
		if is_bl:
			draw_circle(c, 26.0 + pulse * 6.0, Color(0.95, 0.36, 1.0, 0.18))
			draw_arc(c, 14.0 + pulse * 5.0, 0.0, TAU, 24, Color(1.0, 0.52, 1.0, 0.88), 1.8)
		draw_circle(c, 22.0, Color(col.r, col.g, col.b, 0.14))
		draw_circle(c, 12.5, Color(col.r, col.g, col.b, 0.32))
		draw_arc(c, 11.5, 0.0, TAU, 16, col, 1.8)
		if font != null:
			draw_string(font, c + Vector2(-6.0, 5.0), bloom_sym if is_bl else ore_sym, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, col.lightened(0.32))
		if i == mining_target_index:
			draw_arc(c, 17.0, 0.0, TAU, 24, Color(1.0, 1.0, 1.0, 0.85), 1.6)
		if float(n["hp"]) < 1.0:
			var frac := clampf(float(n["hp"]), 0.0, 1.0)
			draw_arc(c, 16.5, -PI * 0.5, -PI * 0.5 + TAU * frac, 24, col.lightened(0.25), 2.8, true)

	# Mining laser beam + PixelJunk-style glowing ore shards streaming to astronaut!
	if is_mining and mining_target_index >= 0:
		var target_node: Dictionary = cave_data["ore_nodes"][mining_target_index]
		var target_c := _tile_center(target_node["tile"])
		var shard_col: Color = GameCatalog.ORES[String(target_node["ore_type"])]["color"]
		draw_line(astronaut_pos, target_c, Color(1.0, 0.72, 0.25, 0.9), 3.0)
		draw_line(astronaut_pos, target_c, Color(1.0, 0.96, 0.85, 0.95), 1.2)
		var ct_ms := float(Time.get_ticks_msec()) * 0.0035
		for si in range(3):
			var sp := fmod(ct_ms + float(si) * 0.33, 1.0)
			var pt := target_c.lerp(astronaut_pos, sp)
			draw_circle(pt, 3.0 * (1.0 - sp * 0.3), shard_col)
			draw_circle(pt, 1.3, Color.WHITE)
	elif drill_target_tile != Vector2i(-999, -999):
		var dp := _tile_center(drill_target_tile)
		var drect := Rect2(drill_target_tile.x * TILE_SIZE + 2.0, drill_target_tile.y * TILE_SIZE + 2.0, TILE_SIZE - 4.0, TILE_SIZE - 4.0)
		draw_rect(drect, Color(1.0, 0.68, 0.22, 0.24 if is_drilling_wall else 0.12))
		draw_rect(drect, Color(1.0, 0.76, 0.28, 0.85 if is_drilling_wall else 0.45), false, 2.0 if is_drilling_wall else 1.4)
		if is_drilling_wall:
			draw_line(astronaut_pos, dp, Color(1.0, 0.62, 0.18, 0.92), 3.4, true)
			draw_line(astronaut_pos, dp, Color(1.0, 0.96, 0.78, 0.98), 1.4, true)
			draw_circle(dp, 5.0 + 3.0 * sin(_anim_t * 36.0), Color(1.0, 0.84, 0.34, 0.85))
		if drill_progress > 0.01:
			draw_arc(dp, 14.0, -PI * 0.5, -PI * 0.5 + TAU * clampf(drill_progress, 0.0, 1.0), 24, Color(1.0, 0.82, 0.28, 0.95), 3.0, true)
		elif font != null:
			draw_string(font, dp + Vector2(-22.0, -22.0), "DRILL [%s]" % InputBindings.hint("F", "X"), HORIZONTAL_ALIGNMENT_LEFT, -1, 9, Color(1.0, 0.82, 0.36, 0.88))

	# Remote Co-op Miners: headlamp glow, mining lasers, and 32-bit astronauts
	for pid in NetworkClient.room_peers.keys():
		var peer: Dictionary = NetworkClient.room_peers[pid]
		var rpos: Vector2 = peer.get("render_pos", Vector2.ZERO)
		draw_circle(rpos, 95.0, Color(1.0, 0.88, 0.54, 0.07))
		if bool(peer.get("mining", false)):
			var mt := Vector2(float(peer.get("mining_tx", rpos.x)), float(peer.get("mining_ty", rpos.y)))
			draw_line(rpos, mt, Color(0.42, 0.92, 1.0, 0.88), 3.0)
			draw_line(rpos, mt, Color(0.92, 0.98, 1.0, 0.95), 1.2)
			draw_circle(mt, randf_range(3.5, 7.5), Color(0.55, 0.96, 1.0, 0.65))
		draw_arc(rpos, 16.0, 0.0, TAU, 24, Color(1.0, 0.85, 0.32, 0.72), 1.6, true)
		draw_texture_rect(astronaut_tex, Rect2(rpos - Vector2(14.0, 14.0), Vector2(28.0, 28.0)), false)
		if font != null:
			var rname := String(peer.get("player_name", "Pilot")).to_upper()
			draw_string(font, rpos + Vector2(-24.0, -20.0), rname, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(1.0, 0.88, 0.42))

	# Explorer soft dual-ring headlamp glow + Suit Shield Halo + 32-bit astronaut
	draw_circle(astronaut_pos, 145.0, Color(0.58, 0.84, 1.0, 0.045))
	draw_circle(astronaut_pos, 72.0, Color(0.75, 0.92, 1.0, 0.075))
	if combat != null:
		if combat.suit_hit_flash > 0.0:
			draw_circle(astronaut_pos, 18.0, Color(1.0, 0.34, 0.28, 0.35))
		elif float(combat.suit_shield) > 1.0:
			var sa: float = 0.22 + 0.25 * (float(combat.suit_shield) / maxf(1.0, float(combat.suit_max_shield)))
			draw_arc(astronaut_pos, 16.5, 0.0, TAU, 24, Color(0.32, 0.90, 1.0, sa), 1.5, true)
	draw_texture_rect(astronaut_tex, Rect2(astronaut_pos - Vector2(14.0, 14.0), Vector2(28.0, 28.0)), false)
	if InputBindings.using_gamepad:
		var aim_p := astronaut_pos + gamepad_aim_dir * 46.0
		var wcol: Color = combat.get_weapon_def().get("color", TerminalUI.ACCENT_CYAN) if combat != null else TerminalUI.ACCENT_CYAN
		draw_arc(aim_p, 7.0, 0.0, TAU, 16, Color(wcol.r, wcol.g, wcol.b, 0.85), 1.6, true)
		draw_circle(aim_p, 2.0, Color(1.0, 1.0, 1.0, 0.9))

	# Subterranean Fauna, Bio-Scan Sonar Ring & Blaster Bolts!
	if combat != null:
		var combat_cull := Rect2(
			Vector2(vx0 * TILE_SIZE - TILE_SIZE * 2.0, vy0 * TILE_SIZE - TILE_SIZE * 2.0),
			Vector2((vx1 - vx0 + 5) * TILE_SIZE, (vy1 - vy0 + 5) * TILE_SIZE)
		)
		combat.draw_combat(self, combat_cull, font, _anim_t)

	WorldFxHelper.draw_bursts(self, fx_bursts, font, 1.0)


func _spawn_cave_fx(world_pos: Vector2, col: Color, count: int = 12, glyph: String = "") -> void:
	WorldFxHelper.spawn_burst(fx_bursts, world_pos, col, count, 86.0, glyph)


func _draw_minimap() -> void:
	if cave_data.is_empty():
		return
	var sz := minimap_ctrl.size
	minimap_ctrl.draw_rect(Rect2(Vector2.ZERO, sz), Color(0.03, 0.05, 0.09, 0.90))
	minimap_ctrl.draw_rect(Rect2(Vector2.ZERO, sz), TerminalUI.BORDER_CYAN, false, 1.4)
	var font := ThemeDB.fallback_font
	if font != null:
		minimap_ctrl.draw_string(font, Vector2(8.0, 14.0), "CAVERN MAP", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, TerminalUI.ACCENT_VIOLET)

	var w: int = cave_data["width"]
	var h: int = cave_data["height"]
	var tiles: Array = cave_data["tiles"]
	var area := Rect2(8.0, 20.0, sz.x - 16.0, sz.y - 28.0)
	var cw := area.size.x / float(maxi(1, w))
	var ch := area.size.y / float(maxi(1, h))
	if _minimap_floor_dirty or _minimap_floor_tex == null or _minimap_floor_tex.get_width() != w or _minimap_floor_tex.get_height() != h:
		var fl_c: Color = appearance.get("highlight", Color(0.45, 0.72, 0.95))
		fl_c.a = 0.28
		var img := Image.create(maxi(1, w), maxi(1, h), false, Image.FORMAT_RGBA8)
		img.fill(Color(0.0, 0.0, 0.0, 0.0))
		for y in range(h):
			var row: Array = tiles[y]
			for x in range(w):
				if int(row[x]) != 1:
					img.set_pixel(x, y, fl_c)
		_minimap_floor_tex = ImageTexture.create_from_image(img)
		_minimap_floor_dirty = false
	minimap_ctrl.draw_texture_rect(_minimap_floor_tex, area, false)

	for n in cave_data.get("ore_nodes", []):
		if not bool(n.get("mined", false)):
			var t: Vector2i = n["tile"]
			minimap_ctrl.draw_circle(Vector2(area.position.x + (float(t.x) + 0.5) * cw, area.position.y + (float(t.y) + 0.5) * ch), 1.5, Color(0.55, 0.90, 1.0, 0.75))
	for rc in cave_data.get("ruin_caches", []):
		if not bool(rc.get("claimed", false)):
			var rt: Vector2i = rc["tile"]
			minimap_ctrl.draw_circle(Vector2(area.position.x + (float(rt.x) + 0.5) * cw, area.position.y + (float(rt.y) + 0.5) * ch), 3.2, Color(1.0, 0.82, 0.28))
	var et: Vector2i = cave_data["exit_tile"]
	minimap_ctrl.draw_circle(Vector2(area.position.x + (float(et.x) + 0.5) * cw, area.position.y + (float(et.y) + 0.5) * ch), 3.0, TerminalUI.ACCENT_CYAN)
	var my_t := astronaut_pos / TILE_SIZE
	minimap_ctrl.draw_circle(Vector2(area.position.x + my_t.x * cw, area.position.y + my_t.y * ch), 3.2, TerminalUI.ACCENT_GREEN)
	if combat != null:
		for cr in combat.creatures:
			if not bool(cr["alive"]):
				continue
			var cpos: Vector2 = cr["pos"]
			if combat.scan_reveal_timer > 0.0 or cpos.distance_to(astronaut_pos) < 340.0:
				var ct := cpos / TILE_SIZE
				minimap_ctrl.draw_circle(Vector2(area.position.x + ct.x * cw, area.position.y + ct.y * ch), 2.2 if bool(cr.get("elite", false)) else 1.7, Color(1.0, 0.42, 0.22, 0.92))
	for pid in NetworkClient.room_peers.keys():
		var rt_p: Vector2 = NetworkClient.room_peers[pid].get("render_pos", Vector2.ZERO) / TILE_SIZE
		minimap_ctrl.draw_circle(Vector2(area.position.x + rt_p.x * cw, area.position.y + rt_p.y * ch), 2.6, TerminalUI.ACCENT_AMBER)

