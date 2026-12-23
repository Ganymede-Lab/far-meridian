class_name CargoCharterModal
extends CanvasLayer

## Unified Milestone 10.1 Overlay mounted globally by Main across all 4 game scales:
## 1) Compact Collapsible HUD Objective Pin (top-right under wallet)
## 2) 2-Tab Modal ([J]):
##    - CARGO & MANIFEST: Visual icon-grid for Raw Ores, Rare Components & Crafted Kits
##      with STRICT physical location scoping (no remote off-planet grabbing!)
##    - FRONTIER CHARTER: 5-Tier base-building & gathering objectives with Claim Reward buttons

var modal_open: bool = false
var active_tab: String = "cargo" # "cargo" or "charter"
var pin_collapsed: bool = false

var pin_panel: PanelContainer = null
var pin_title_lbl: Label = null
var pin_step_lbl: Label = null
var pin_collapse_btn: Button = null
var pin_open_btn: Button = null

var modal_backdrop: ColorRect = null
var modal_panel: PanelContainer = null
var btn_tab_cargo: Button = null
var btn_tab_charter: Button = null
var btn_close: Button = null
var body_scroll: ScrollContainer = null
var body_vbox: VBoxContainer = null
var _refresh_timer: float = 0.0


func _ready() -> void:
	layer = 18
	_build_objective_pin()
	_build_modal()
	UniverseState.charter_updated.connect(_on_state_changed)
	UniverseState.system_delta_updated.connect(func(_gx: int, _gy: int) -> void: _on_state_changed())
	refresh_all()


func _process(delta: float) -> void:
	_refresh_timer += delta
	if _refresh_timer >= 0.45:
		_refresh_timer = 0.0
		_refresh_pin()
		if modal_open:
			_refresh_modal_body()


func _on_state_changed() -> void:
	_refresh_pin()
	if modal_open:
		_refresh_modal_body()


func set_pin_visible(vis: bool) -> void:
	if pin_panel != null:
		pin_panel.visible = vis and DisplayServer.get_name() != "headless"


func set_pin_top_offset(top_px: float) -> void:
	if pin_panel != null:
		var h: float = maxf(44.0, pin_panel.offset_bottom - pin_panel.offset_top)
		pin_panel.offset_top = top_px
		pin_panel.offset_bottom = top_px + h


func open_modal(tab: String = "") -> void:
	if tab != "":
		active_tab = tab
	modal_open = true
	if modal_backdrop != null:
		modal_backdrop.visible = true
	if modal_panel != null:
		var vp := get_viewport().get_visible_rect().size if get_viewport() != null else Vector2(1280.0, 720.0)
		TerminalUI.clamp_centered_modal(modal_panel, 840.0, 560.0, vp, 24.0, 72.0)
		modal_panel.visible = true
	UniverseState.evaluate_charter_retroactive()
	_refresh_modal_body()
	SynthAudio.play("ui_click", -7.0)


func close_modal() -> void:
	if not modal_open:
		return
	modal_open = false
	if modal_backdrop != null:
		modal_backdrop.visible = false
	if modal_panel != null:
		modal_panel.visible = false
	SynthAudio.play("ui_click", -8.0)


func toggle_modal(tab: String = "") -> void:
	if modal_open and (tab == "" or tab == active_tab):
		close_modal()
	else:
		open_modal(tab if tab != "" else active_tab)


func _build_objective_pin() -> void:
	pin_panel = PanelContainer.new()
	pin_panel.name = "ObjectivePin"
	pin_panel.anchor_left = 1.0
	pin_panel.anchor_right = 1.0
	pin_panel.anchor_top = 0.0
	pin_panel.anchor_bottom = 0.0
	pin_panel.offset_left = -316.0
	pin_panel.offset_right = -12.0
	pin_panel.offset_top = 86.0
	pin_panel.offset_bottom = 148.0
	TerminalUI.style_panel(pin_panel, TerminalUI.ACCENT_AMBER, Color(0.04, 0.07, 0.12, 0.86))
	add_child(pin_panel)

	var mg := MarginContainer.new()
	mg.add_theme_constant_override("margin_left", 10)
	mg.add_theme_constant_override("margin_right", 10)
	mg.add_theme_constant_override("margin_top", 6)
	mg.add_theme_constant_override("margin_bottom", 6)
	pin_panel.add_child(mg)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 3)
	mg.add_child(vb)

	var hdr := HBoxContainer.new()
	hdr.add_theme_constant_override("separation", 6)
	vb.add_child(hdr)

	pin_title_lbl = Label.new()
	pin_title_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pin_title_lbl.add_theme_font_size_override("font_size", 10)
	pin_title_lbl.add_theme_color_override("font_color", TerminalUI.ACCENT_AMBER)
	hdr.add_child(pin_title_lbl)

	pin_open_btn = Button.new()
	pin_open_btn.focus_mode = Control.FOCUS_NONE
	pin_open_btn.text = "CHARTER [J]"
	TerminalUI.style_pill_button(pin_open_btn, TerminalUI.ACCENT_CYAN)
	pin_open_btn.pressed.connect(func() -> void: open_modal("charter"))
	hdr.add_child(pin_open_btn)

	pin_collapse_btn = Button.new()
	pin_collapse_btn.focus_mode = Control.FOCUS_NONE
	pin_collapse_btn.text = "—"
	pin_collapse_btn.tooltip_text = "Collapse/Expand Objective Tracker"
	TerminalUI.style_pill_button(pin_collapse_btn, TerminalUI.BORDER_MUTED)
	pin_collapse_btn.pressed.connect(func() -> void:
		pin_collapsed = not pin_collapsed
		_refresh_pin()
	)
	hdr.add_child(pin_collapse_btn)

	pin_step_lbl = Label.new()
	pin_step_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	pin_step_lbl.add_theme_font_size_override("font_size", 10)
	pin_step_lbl.add_theme_color_override("font_color", Color(0.86, 0.94, 1.0))
	vb.add_child(pin_step_lbl)


func _build_modal() -> void:
	modal_backdrop = ColorRect.new()
	modal_backdrop.visible = false
	modal_backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	modal_backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	modal_backdrop.color = Color(0.01, 0.02, 0.05, 0.62)
	add_child(modal_backdrop)

	modal_panel = PanelContainer.new()
	modal_panel.name = "CargoCharterPanel"
	modal_panel.visible = false
	modal_panel.set_anchors_preset(Control.PRESET_CENTER)
	modal_panel.offset_left = -420.0
	modal_panel.offset_right = 420.0
	modal_panel.offset_top = -280.0
	modal_panel.offset_bottom = 280.0
	TerminalUI.style_panel(modal_panel, TerminalUI.ACCENT_CYAN, TerminalUI.BG_ELEVATED)
	add_child(modal_panel)

	var mg := MarginContainer.new()
	mg.add_theme_constant_override("margin_left", 16)
	mg.add_theme_constant_override("margin_right", 16)
	mg.add_theme_constant_override("margin_top", 14)
	mg.add_theme_constant_override("margin_bottom", 14)
	modal_panel.add_child(mg)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 10)
	mg.add_child(vb)

	var hdr := HBoxContainer.new()
	hdr.add_theme_constant_override("separation", 8)
	vb.add_child(hdr)

	btn_tab_cargo = Button.new()
	btn_tab_cargo.focus_mode = Control.FOCUS_NONE
	btn_tab_cargo.text = "📦 CARGO & MANIFEST"
	btn_tab_cargo.pressed.connect(func() -> void:
		active_tab = "cargo"
		SynthAudio.play("ui_click", -8.0)
		_refresh_modal_body()
	)
	hdr.add_child(btn_tab_cargo)

	btn_tab_charter = Button.new()
	btn_tab_charter.focus_mode = Control.FOCUS_NONE
	btn_tab_charter.text = "★ FRONTIER CHARTER"
	btn_tab_charter.pressed.connect(func() -> void:
		active_tab = "charter"
		SynthAudio.play("ui_click", -8.0)
		_refresh_modal_body()
	)
	hdr.add_child(btn_tab_charter)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr.add_child(spacer)

	btn_close = Button.new()
	btn_close.focus_mode = Control.FOCUS_NONE
	btn_close.text = "✕ CLOSE [ESC]"
	TerminalUI.style_pill_button(btn_close, TerminalUI.BORDER_MUTED)
	btn_close.pressed.connect(close_modal)
	hdr.add_child(btn_close)

	body_scroll = ScrollContainer.new()
	body_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vb.add_child(body_scroll)

	body_vbox = VBoxContainer.new()
	body_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body_vbox.add_theme_constant_override("separation", 10)
	body_scroll.add_child(body_vbox)


func refresh_all() -> void:
	_refresh_pin()
	if modal_open:
		_refresh_modal_body()


func _refresh_pin() -> void:
	if pin_panel == null:
		return
	var summary: Dictionary = UniverseState.get_active_charter_objective()
	var is_ready: bool = bool(summary.get("ready_to_claim", false))
	var all_done: bool = bool(summary.get("all_done", false))
	if all_done:
		pin_title_lbl.text = "★ FRONTIER CHARTER COMPLETE"
		pin_title_lbl.add_theme_color_override("font_color", TerminalUI.ACCENT_GREEN)
	elif is_ready:
		pin_title_lbl.text = "★ TIER %d READY — CLAIM REWARD!" % int(summary.get("tier_num", 1))
		pin_title_lbl.add_theme_color_override("font_color", TerminalUI.ACCENT_GREEN)
	else:
		pin_title_lbl.text = "◎ TIER %d (%d/%d)" % [int(summary.get("tier_num", 1)), int(summary.get("done_count", 0)), int(summary.get("total_count", 2))]
		pin_title_lbl.add_theme_color_override("font_color", TerminalUI.ACCENT_AMBER)

	pin_step_lbl.visible = not pin_collapsed
	pin_step_lbl.text = String(summary.get("next_step", ""))
	pin_collapse_btn.text = "+" if pin_collapsed else "—"
	pin_panel.offset_bottom = pin_panel.offset_top + (34.0 if pin_collapsed else 68.0)
	pin_open_btn.text = ("CLAIM [%s]" if is_ready else "CHARTER [%s]") % InputBindings.hint("J", "LT+Y")
	TerminalUI.style_pill_button(pin_open_btn, TerminalUI.ACCENT_GREEN if is_ready else TerminalUI.ACCENT_CYAN, is_ready)


func _refresh_modal_body() -> void:
	if body_vbox == null:
		return
	for ch in body_vbox.get_children():
		ch.queue_free()

	var summary: Dictionary = UniverseState.get_active_charter_objective()
	var has_claim: bool = bool(summary.get("ready_to_claim", false))
	TerminalUI.style_pill_button(btn_tab_cargo, TerminalUI.ACCENT_CYAN, active_tab == "cargo")
	btn_tab_charter.text = "★ FRONTIER CHARTER (!)" if has_claim else "★ FRONTIER CHARTER"
	TerminalUI.style_pill_button(btn_tab_charter, TerminalUI.ACCENT_GREEN if has_claim else TerminalUI.ACCENT_AMBER, active_tab == "charter")
	btn_close.text = "✕ CLOSE [%s]" % InputBindings.hint("ESC", "B")

	if active_tab == "cargo":
		_build_cargo_tab()
	else:
		_build_charter_tab()


func _make_section_box(title_text: String, accent: Color, sub_text: String = "") -> VBoxContainer:
	var card := PanelContainer.new()
	TerminalUI.style_panel(card, accent, Color(0.05, 0.08, 0.13, 0.94))
	body_vbox.add_child(card)
	var mg := MarginContainer.new()
	mg.add_theme_constant_override("margin_left", 12)
	mg.add_theme_constant_override("margin_right", 12)
	mg.add_theme_constant_override("margin_top", 10)
	mg.add_theme_constant_override("margin_bottom", 10)
	card.add_child(mg)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 8)
	mg.add_child(vb)
	var tl := Label.new()
	tl.text = title_text
	tl.add_theme_font_size_override("font_size", 12)
	tl.add_theme_color_override("font_color", accent)
	vb.add_child(tl)
	if sub_text != "":
		var sl := Label.new()
		sl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		sl.text = sub_text
		sl.add_theme_font_size_override("font_size", 10)
		sl.add_theme_color_override("font_color", Color(0.72, 0.82, 0.94))
		vb.add_child(sl)
	return vb


func _make_item_tile(glyph: String, title: String, qty_text: String, col: Color, tip: String = "") -> PanelContainer:
	var p := PanelContainer.new()
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p.tooltip_text = tip
	TerminalUI.style_panel(p, Color(col.r, col.g, col.b, 0.65), Color(0.07, 0.11, 0.18, 0.92))
	var mg := MarginContainer.new()
	mg.add_theme_constant_override("margin_left", 8)
	mg.add_theme_constant_override("margin_right", 8)
	mg.add_theme_constant_override("margin_top", 6)
	mg.add_theme_constant_override("margin_bottom", 6)
	p.add_child(mg)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 2)
	mg.add_child(vb)
	var top := Label.new()
	top.text = "%s  %s" % [glyph, title]
	top.add_theme_font_size_override("font_size", 11)
	top.add_theme_color_override("font_color", col)
	vb.add_child(top)
	var bot := Label.new()
	bot.text = qty_text
	bot.add_theme_font_size_override("font_size", 14)
	bot.add_theme_color_override("font_color", Color.WHITE)
	vb.add_child(bot)
	return p


func _build_cargo_tab() -> void:
	var ctx: Dictionary = UniverseState.get_inventory_context()
	var can_cit: bool = bool(ctx["can_access_citadel"])
	var can_stn: bool = bool(ctx["can_access_station"])
	var stn_id: String = String(ctx["docked_station_id"])
	var surf_bi: int = int(ctx["surface_body_index"])

	# 1. Location & Pilot Summary Strip
	var buffs: Dictionary = UniverseState.get_fleet_station_buffs()
	var mode_tag: String = "SANDBOX" if UniverseState.sandbox_mode else "PROGRESSION"
	var _loc_vb := _make_section_box(
		"📍 CURRENT LOCATION: %s" % String(ctx["location_label"]),
		TerminalUI.ACCENT_CYAN,
		"CREDITS: %d Cr   •   FUEL: %.0f / %.0f   •   MINING T%d   •   RAMSCOOP T%d   •   MODE: %s   •   STATION BUFFS: YIELD +%d%% / TRADE +%d%%" % [
			UniverseState.credits,
			UniverseState.fuel, UniverseState.max_fuel,
			UniverseState.get_effective_mining_tier(),
			UniverseState.get_effective_ramscoop_tier(),
			mode_tag,
			int(roundf((float(buffs.get("yield_mult", 1.0)) - 1.0) * 100.0)),
			int(roundf((float(buffs.get("trade_mult", 1.0)) - 1.0) * 100.0)),
		]
	)

	# 2. Local Active Ship Hold / Suit Pack (ALWAYS physically accessible!)
	var ship_vb := _make_section_box(
		"🚀 ACTIVE SHIP HOLD / SUIT PACK  (%d / %d ORE CAPACITY)" % [UniverseState.get_cargo_used(), UniverseState.get_cargo_cap()],
		TerminalUI.ACCENT_GREEN,
		"Items and ore physically on your person / active vessel right now."
	)
	var ore_grid := GridContainer.new()
	ore_grid.columns = 3
	ore_grid.add_theme_constant_override("h_separation", 8)
	ore_grid.add_theme_constant_override("v_separation", 8)
	ship_vb.add_child(ore_grid)
	for ore_k in ["iron", "titanium", "crystal"]:
		var od: Dictionary = GameCatalog.ORES.get(ore_k, {})
		var sym: String = "Fe" if ore_k == "iron" else ("Ti" if ore_k == "titanium" else "Cry")
		var ocol: Color = od.get("color", TerminalUI.ACCENT_CYAN)
		ore_grid.add_child(_make_item_tile(
			"◆",
			"%s (%s)" % [String(od.get("name", ore_k)).to_upper(), sym],
			"%d" % int(UniverseState.inventory.get(ore_k, 0)),
			ocol,
			"Raw %s stored in your active ship hold." % String(od.get("name", ore_k))
		))

	var item_grid := GridContainer.new()
	item_grid.columns = 3
	item_grid.add_theme_constant_override("h_separation", 8)
	item_grid.add_theme_constant_override("v_separation", 8)
	ship_vb.add_child(item_grid)
	for ik in GameCatalog.ITEM_ORDER:
		var idf: Dictionary = GameCatalog.ITEMS.get(ik, {})
		var qty: int = UniverseState.get_ship_item(ik)
		item_grid.add_child(_make_item_tile(
			String(idf.get("glyph", "◈")),
			String(idf.get("name", ik)).to_upper(),
			"%d" % qty,
			idf.get("color", TerminalUI.ACCENT_VIOLET),
			String(idf.get("desc", ""))
		))

	# Blueprints & Capship Fragments strip inside Local Manifest
	var bp_line := Label.new()
	bp_line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	bp_line.add_theme_font_size_override("font_size", 10)
	bp_line.add_theme_color_override("font_color", Color(0.84, 0.76, 1.0))
	var bp_names: Array[String] = []
	for bp_id in UniverseState.unlocked_blueprints:
		bp_names.append(String(GameCatalog.BLUEPRINTS.get(bp_id, {}).get("tag", bp_id)))
	bp_line.text = "★ CAPSHIP BP FRAGMENTS: %d/3   •   EXOTIC BLUEPRINTS: %s   •   ALIEN TECH: %d" % [
		mini(UniverseState.capship_blueprint_fragments, 3),
		(", ".join(bp_names) if not bp_names.is_empty() else "NONE"),
		UniverseState.alien_blueprints.size(),
	]
	ship_vb.add_child(bp_line)

	# 2.5 Physicalized Hover-Skiff Saddlebag Cargo Hold (separate from Ship Hold!)
	var sk_used: int = UniverseState.get_skiff_cargo_used()
	var sk_cap: int = UniverseState.get_skiff_cargo_cap()
	if surf_bi > 0 or sk_used > 0:
		var sk_can_touch: bool = (surf_bi <= 0) or UniverseState.skiff_accessible_now or not UniverseState.skiff_deployed_surface
		var sk_sub: String = (
			"STOWED ABOARD LANDER RAMP — DIRECT TRANSFER ENABLED" if (surf_bi <= 0 or not UniverseState.skiff_deployed_surface)
			else ("AT HOVER-SKIFF — DIRECT SADDLEBAG TRANSFER ENABLED" if UniverseState.skiff_accessible_now else "🔒 REMOTE TELEMETRY: SKIFF PARKED AWAY ON TERRAIN — RETURN TO SKIFF OR RECALL AT SHIP / FOB PAD")
		)
		var sk_vb := _make_section_box(
			"⚡ HOVER-SKIFF SADDLEBAG  (%d / %d ORE)" % [sk_used, sk_cap],
			TerminalUI.ACCENT_CYAN if sk_can_touch else TerminalUI.BORDER_MUTED,
			sk_sub
		)
		var sk_lbl := Label.new()
		sk_lbl.add_theme_font_size_override("font_size", 11)
		sk_lbl.add_theme_color_override("font_color", Color(0.84, 0.96, 1.0) if sk_can_touch else Color(0.55, 0.62, 0.72))
		sk_lbl.text = "SADDLEBAG ORE:  Fe:%d  •  Ti:%d  •  Cry:%d" % [
			int(UniverseState.skiff_cargo.get("iron", 0)),
			int(UniverseState.skiff_cargo.get("titanium", 0)),
			int(UniverseState.skiff_cargo.get("crystal", 0)),
		]
		sk_vb.add_child(sk_lbl)
		if sk_can_touch:
			var sk_row := HBoxContainer.new()
			sk_row.add_theme_constant_override("separation", 8)
			sk_vb.add_child(sk_row)
			var b_sk_unload := Button.new()
			b_sk_unload.focus_mode = Control.FOCUS_NONE
			b_sk_unload.text = "↑ UNLOAD SADDLEBAG → SHIP HOLD"
			TerminalUI.style_pill_button(b_sk_unload, TerminalUI.ACCENT_GREEN, sk_used > 0)
			b_sk_unload.pressed.connect(func() -> void:
				var mv := UniverseState.unload_skiff_to_ship()
				UniverseState.save_profile(true)
				SynthAudio.play("ui_confirm" if mv > 0 else "ui_click", -6.0)
				_refresh_modal_body()
			)
			sk_row.add_child(b_sk_unload)

			var b_sk_load := Button.new()
			b_sk_load.focus_mode = Control.FOCUS_NONE
			b_sk_load.text = "↓ STOW HOLD ORE → SADDLEBAG"
			TerminalUI.style_pill_button(b_sk_load, TerminalUI.ACCENT_CYAN)
			b_sk_load.pressed.connect(func() -> void:
				var mv2 := 0
				for ok_k in ["crystal", "titanium", "iron"]:
					var have_o := int(UniverseState.inventory.get(ok_k, 0))
					if have_o <= 0:
						continue
					var add_s := UniverseState.add_skiff_ore(ok_k, have_o)
					if add_s > 0:
						UniverseState.inventory[ok_k] = have_o - add_s
						mv2 += add_s
				UniverseState.save_profile(true)
				SynthAudio.play("ui_confirm" if mv2 > 0 else "ui_click", -6.0)
				_refresh_modal_body()
			)
			sk_row.add_child(b_sk_load)

	# 3. Local Planetary Outpost Silo (only if currently on a planet surface with an outpost!)
	if surf_bi > 0 and UniverseState.body_has_outpost(UniverseState.current_gx, UniverseState.current_gy, surf_bi):
		var oy: Dictionary = UniverseState.compute_outpost_yield(UniverseState.current_gx, UniverseState.current_gy, surf_bi)
		var out_vb := _make_section_box(
			"🏭 LOCAL PLANET OUTPOST SILO (ON THIS PLANET)",
			TerminalUI.ACCENT_AMBER,
			"PWR %+d  •  PENDING ORE: %d / %d (+%.1f/m)  •  PENDING FUEL: %.0f / %d (+%.1f/m) — Collect at the Colony Terminal [C]" % [
				int(oy.get("net_power", 0)),
				int(floor(float(oy.get("pending_ore", 0.0)))), int(oy.get("ore_cap", 80)), float(oy.get("ore_per_min", 0.0)),
				float(oy.get("pending_fuel", 0.0)), int(oy.get("fuel_cap", 200)), float(oy.get("fuel_per_min", 0.0)),
			]
		)
		out_vb.visible = true

	# 4. Citadel Carrier Vault — Physicalized Access vs. Remote Read-Only Telemetry!
	var cit_title := "❖ CITADEL CARRIER VAULT  (%d / %d)" % [UniverseState.get_vault_used(), UniverseState.get_carrier_vault_cap()]
	var cit_sub := "CO-LOCATED IN ORBIT — DIRECT TRANSFER ENABLED" if can_cit else ("🔒 REMOTE TELEMETRY (READ-ONLY): " + String(ctx["citadel_lock_reason"]))
	var cit_vb := _make_section_box(cit_title, TerminalUI.ACCENT_CYAN if can_cit else TerminalUI.BORDER_MUTED, cit_sub)
	var cit_summary := Label.new()
	cit_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	cit_summary.add_theme_font_size_override("font_size", 11)
	cit_summary.add_theme_color_override("font_color", Color(0.84, 0.94, 1.0) if can_cit else Color(0.55, 0.62, 0.72))
	cit_summary.text = "VAULT ORE:  Fe:%d  •  Ti:%d  •  Cry:%d   |   FUEL: %.0f/%.0f   |   ITEMS:  ◈ Q-Cores:%d  •  ❖ Core Kits:%d  •  ⊞ Frame Kits:%d" % [
		int(UniverseState.carrier_vault.get("iron", 0)),
		int(UniverseState.carrier_vault.get("titanium", 0)),
		int(UniverseState.carrier_vault.get("crystal", 0)),
		UniverseState.carrier_fuel, UniverseState.carrier_max_fuel,
		UniverseState.get_carrier_item("quantum_core"),
		UniverseState.get_carrier_item("station_core_kit"),
		UniverseState.get_carrier_item("station_module_kit"),
	]
	cit_vb.add_child(cit_summary)

	if can_cit and UniverseState.active_ship_class != "carrier":
		var xfer_row := HBoxContainer.new()
		xfer_row.add_theme_constant_override("separation", 6)
		cit_vb.add_child(xfer_row)
		var b_dep := Button.new()
		b_dep.focus_mode = Control.FOCUS_NONE
		b_dep.text = "↓ TRANSFER ALL → CITADEL"
		b_dep.tooltip_text = "Stow all Ship Hold ore + Rare Kits & Cores into Citadel Vault"
		TerminalUI.style_pill_button(b_dep, TerminalUI.ACCENT_GREEN, true)
		b_dep.pressed.connect(func() -> void:
			var moved: int = UniverseState.deposit_cargo_to_carrier()
			for ik in GameCatalog.ITEM_ORDER:
				moved += UniverseState.transfer_item_ship_carrier(ik, true, 99)
			UniverseState.save_profile(true)
			SynthAudio.play("ui_confirm" if moved > 0 else "ui_click", -6.0)
			_refresh_modal_body()
		)
		xfer_row.add_child(b_dep)

		var b_kits_in := Button.new()
		b_kits_in.focus_mode = Control.FOCUS_NONE
		b_kits_in.text = "↓ KITS → CITADEL"
		b_kits_in.tooltip_text = "Transfer only Rare Cores & Station Kits into Citadel Vault"
		TerminalUI.style_pill_button(b_kits_in, TerminalUI.ACCENT_VIOLET)
		b_kits_in.pressed.connect(func() -> void:
			var moved_k: int = 0
			for ik in GameCatalog.ITEM_ORDER:
				moved_k += UniverseState.transfer_item_ship_carrier(ik, true, 99)
			UniverseState.save_profile(true)
			SynthAudio.play("ui_confirm" if moved_k > 0 else "ui_click", -6.0)
			_refresh_modal_body()
		)
		xfer_row.add_child(b_kits_in)

		var b_pull := Button.new()
		b_pull.focus_mode = Control.FOCUS_NONE
		b_pull.text = "↑ PULL KITS → SHIP"
		b_pull.tooltip_text = "Pull all Rare Cores & Station Kits from Citadel into Ship Hold"
		TerminalUI.style_pill_button(b_pull, TerminalUI.ACCENT_CYAN)
		b_pull.pressed.connect(func() -> void:
			var pulled_k: int = 0
			for ik in GameCatalog.ITEM_ORDER:
				pulled_k += UniverseState.transfer_item_ship_carrier(ik, false, 99)
			UniverseState.save_profile(true)
			SynthAudio.play("ui_confirm" if pulled_k > 0 else "ui_click", -6.0)
			_refresh_modal_body()
		)
		xfer_row.add_child(b_pull)

		var b_fill_ore := Button.new()
		b_fill_ore.focus_mode = Control.FOCUS_NONE
		b_fill_ore.text = "↑ FILL HOLD ← CITADEL"
		b_fill_ore.tooltip_text = "Top off Ship Hold ore from Citadel Vault up to your cargo cap"
		TerminalUI.style_pill_button(b_fill_ore, TerminalUI.ACCENT_AMBER)
		b_fill_ore.pressed.connect(func() -> void:
			var free_c: int = maxi(0, UniverseState.get_cargo_cap() - UniverseState.get_cargo_used())
			var moved_o: int = 0
			for ore_k in ["crystal", "titanium", "iron"]:
				var take: int = mini(int(UniverseState.carrier_vault.get(ore_k, 0)), free_c)
				if take > 0:
					UniverseState.carrier_vault[ore_k] = int(UniverseState.carrier_vault.get(ore_k, 0)) - take
					UniverseState.inventory[ore_k] = int(UniverseState.inventory.get(ore_k, 0)) + take
					free_c -= take
					moved_o += take
			UniverseState.save_profile(true)
			SynthAudio.play("ui_confirm" if moved_o > 0 else "ui_click", -6.0)
			_refresh_modal_body()
		)
		xfer_row.add_child(b_fill_ore)

	# 5. Docked Space Station Vault — Physicalized Access Only While Docked/Aboard!
	if can_stn and stn_id != "":
		var st := UniverseState.get_station_by_id(UniverseState.current_gx, UniverseState.current_gy, stn_id)
		if not st.is_empty():
			var stats := UniverseState.get_station_stats(st)
			var sv: Dictionary = st.get("vault", {})
			var stn_vb := _make_section_box(
				"🛰 DOCKED STATION VAULT: %s  (%d / %d)" % [String(st.get("name", "STATION")).to_upper(), int(stats.get("vault_used", 0)), int(stats.get("vault_cap", 600))],
				TerminalUI.ACCENT_VIOLET,
				"DOCKED — DIRECT STATION TRANSFER ENABLED  •  ORBITAL FAB BAY: %s" % ("ONLINE" if bool(stats.get("has_fabricator", false)) else "NOT BUILT YET")
			)
			var sv_lbl := Label.new()
			sv_lbl.add_theme_font_size_override("font_size", 11)
			sv_lbl.add_theme_color_override("font_color", Color(0.88, 0.86, 1.0))
			sv_lbl.text = "STATION VAULT:  Fe:%d  •  Ti:%d  •  Cry:%d   |   FUEL: %.0f / %d" % [
				int(sv.get("iron", 0)), int(sv.get("titanium", 0)), int(sv.get("crystal", 0)),
				float(stats.get("live_fuel", 0.0)), int(stats.get("fuel_cap", 300)),
			]
			stn_vb.add_child(sv_lbl)

			var st_row := HBoxContainer.new()
			st_row.add_theme_constant_override("separation", 8)
			stn_vb.add_child(st_row)
			var b_st_in := Button.new()
			b_st_in.focus_mode = Control.FOCUS_NONE
			b_st_in.text = "↓ TRANSFER ALL → STATION"
			TerminalUI.style_pill_button(b_st_in, TerminalUI.ACCENT_GREEN, true)
			b_st_in.pressed.connect(func() -> void:
				var d_fe: int = int(UniverseState.inventory.get("iron", 0))
				var d_ti: int = int(UniverseState.inventory.get("titanium", 0))
				var d_cry: int = int(UniverseState.inventory.get("crystal", 0))
				if d_fe + d_ti + d_cry <= 0:
					return
				var cap_left: int = maxi(0, int(stats.get("vault_cap", 600)) - int(stats.get("vault_used", 0)))
				var m_fe: int = mini(d_fe, cap_left)
				cap_left -= m_fe
				var m_ti: int = mini(d_ti, cap_left)
				cap_left -= m_ti
				var m_cry: int = mini(d_cry, cap_left)
				if m_fe + m_ti + m_cry <= 0:
					return
				b_st_in.disabled = true
				NetworkClient.transfer_station_resources(UniverseState.current_gx, UniverseState.current_gy, stn_id, m_fe, m_ti, m_cry, 0.0, func(ok: bool, applied: Dictionary) -> void:
					if ok:
						var a_fe := maxi(0, int(applied.get("iron", m_fe)))
						var a_ti := maxi(0, int(applied.get("titanium", m_ti)))
						var a_cry := maxi(0, int(applied.get("crystal", m_cry)))
						UniverseState.inventory["iron"] = maxi(0, int(UniverseState.inventory.get("iron", 0)) - a_fe)
						UniverseState.inventory["titanium"] = maxi(0, int(UniverseState.inventory.get("titanium", 0)) - a_ti)
						UniverseState.inventory["crystal"] = maxi(0, int(UniverseState.inventory.get("crystal", 0)) - a_cry)
						UniverseState.save_profile(true)
						SynthAudio.play("ui_confirm", -6.0)
					else:
						SynthAudio.play("ui_error", -6.0)
					if modal_open:
						_refresh_modal_body()
				, "inventory")
			)
			st_row.add_child(b_st_in)

			var b_st_out := Button.new()
			b_st_out.focus_mode = Control.FOCUS_NONE
			b_st_out.text = "↑ WITHDRAW ALL → SHIP"
			TerminalUI.style_pill_button(b_st_out, TerminalUI.ACCENT_CYAN)
			b_st_out.pressed.connect(func() -> void:
				var free_c: int = maxi(0, UniverseState.get_cargo_cap() - UniverseState.get_cargo_used())
				var w_fe: int = mini(int(sv.get("iron", 0)), free_c)
				free_c -= w_fe
				var w_ti: int = mini(int(sv.get("titanium", 0)), free_c)
				free_c -= w_ti
				var w_cry: int = mini(int(sv.get("crystal", 0)), free_c)
				if w_fe + w_ti + w_cry <= 0:
					return
				b_st_out.disabled = true
				NetworkClient.transfer_station_resources(UniverseState.current_gx, UniverseState.current_gy, stn_id, -w_fe, -w_ti, -w_cry, 0.0, func(ok: bool, applied: Dictionary) -> void:
					if ok:
						var a_fe := maxi(0, -int(applied.get("iron", -w_fe)))
						var a_ti := maxi(0, -int(applied.get("titanium", -w_ti)))
						var a_cry := maxi(0, -int(applied.get("crystal", -w_cry)))
						UniverseState.inventory["iron"] = int(UniverseState.inventory.get("iron", 0)) + a_fe
						UniverseState.inventory["titanium"] = int(UniverseState.inventory.get("titanium", 0)) + a_ti
						UniverseState.inventory["crystal"] = int(UniverseState.inventory.get("crystal", 0)) + a_cry
						UniverseState.save_profile(true)
						SynthAudio.play("ui_confirm", -6.0)
					else:
						SynthAudio.play("ui_error", -6.0)
					if modal_open:
						_refresh_modal_body()
				, "inventory")
			)
			st_row.add_child(b_st_out)

			if can_cit:
				var b_cit_stn := Button.new()
				b_cit_stn.focus_mode = Control.FOCUS_NONE
				b_cit_stn.text = "↓ CITADEL VAULT → STATION"
				b_cit_stn.tooltip_text = "Bulk unload Citadel Carrier Vault ore straight into this docked Station Vault"
				TerminalUI.style_pill_button(b_cit_stn, TerminalUI.ACCENT_VIOLET, true)
				b_cit_stn.pressed.connect(func() -> void:
					var c_fe: int = int(UniverseState.carrier_vault.get("iron", 0))
					var c_ti: int = int(UniverseState.carrier_vault.get("titanium", 0))
					var c_cry: int = int(UniverseState.carrier_vault.get("crystal", 0))
					if c_fe + c_ti + c_cry <= 0:
						return
					var cap_left: int = maxi(0, int(stats.get("vault_cap", 600)) - int(stats.get("vault_used", 0)))
					var m_fe: int = mini(c_fe, cap_left)
					cap_left -= m_fe
					var m_ti: int = mini(c_ti, cap_left)
					cap_left -= m_ti
					var m_cry: int = mini(c_cry, cap_left)
					if m_fe + m_ti + m_cry <= 0:
						return
					b_cit_stn.disabled = true
					NetworkClient.transfer_station_resources(UniverseState.current_gx, UniverseState.current_gy, stn_id, m_fe, m_ti, m_cry, 0.0, func(ok: bool, applied: Dictionary) -> void:
						if ok:
							var a_fe := maxi(0, int(applied.get("iron", m_fe)))
							var a_ti := maxi(0, int(applied.get("titanium", m_ti)))
							var a_cry := maxi(0, int(applied.get("crystal", m_cry)))
							UniverseState.carrier_vault["iron"] = maxi(0, int(UniverseState.carrier_vault.get("iron", 0)) - a_fe)
							UniverseState.carrier_vault["titanium"] = maxi(0, int(UniverseState.carrier_vault.get("titanium", 0)) - a_ti)
							UniverseState.carrier_vault["crystal"] = maxi(0, int(UniverseState.carrier_vault.get("crystal", 0)) - a_cry)
							UniverseState.save_profile(true)
							SynthAudio.play("ui_confirm", -6.0)
						else:
							SynthAudio.play("ui_error", -6.0)
						if modal_open:
							_refresh_modal_body()
					, "carrier_vault")
				)
				st_row.add_child(b_cit_stn)
	else:
		var lock_vb := _make_section_box(
			"🛰 ORBITAL SPACE STATION VAULTS",
			TerminalUI.BORDER_MUTED,
			"🔒 %s" % (String(ctx["station_lock_reason"]) if String(ctx["station_lock_reason"]) != "" else "DOCK AT A SPACE STATION TO ACCESS ITS VAULT")
		)
		lock_vb.visible = true


func _build_charter_tab() -> void:
	var intro := Label.new()
	intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	intro.add_theme_font_size_override("font_size", 11)
	intro.add_theme_color_override("font_color", Color(0.80, 0.90, 1.0))
	intro.text = "FRONTIER CHARTER — Complete base-building & resource-gathering milestones to earn Credits, Ore drops & orbital construction kits. (Sovereign Capital Ship Alliance path coming in Milestone 10.2!)"
	body_vbox.add_child(intro)

	for t in GameCatalog.CHARTER_TIERS:
		var tid: String = String(t.get("id", ""))
		var claimed: bool = bool(UniverseState.charter_claimed.get(tid, false))
		var steps: Array = t.get("steps", [])
		var done_cnt: int = 0
		for st in steps:
			if bool(UniverseState.charter_progress.get(String(st.get("id", "")), false)):
				done_cnt += 1
		var complete: bool = (steps.size() > 0 and done_cnt >= steps.size())
		var accent: Color = TerminalUI.ACCENT_GREEN if (complete and not claimed) else (TerminalUI.BORDER_MUTED if claimed else TerminalUI.ACCENT_AMBER)

		var vb := _make_section_box(String(t.get("title", tid)), accent, String(t.get("summary", "")))
		for st in steps:
			var sid: String = String(st.get("id", ""))
			var is_done: bool = bool(UniverseState.charter_progress.get(sid, false))
			var sl := Label.new()
			sl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			sl.text = "%s  %s" % ["[✓]" if is_done else "[○]", String(st.get("label", sid))]
			sl.add_theme_font_size_override("font_size", 11)
			sl.add_theme_color_override("font_color", TerminalUI.ACCENT_GREEN if is_done else Color(0.85, 0.92, 1.0))
			vb.add_child(sl)

		var foot := HBoxContainer.new()
		foot.add_theme_constant_override("separation", 10)
		vb.add_child(foot)
		var rew_lbl := Label.new()
		rew_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		rew_lbl.text = "REWARD: %s" % String(t.get("reward_text", ""))
		rew_lbl.add_theme_font_size_override("font_size", 11)
		rew_lbl.add_theme_color_override("font_color", TerminalUI.ACCENT_CYAN)
		foot.add_child(rew_lbl)

		var btn := Button.new()
		btn.focus_mode = Control.FOCUS_NONE
		if claimed:
			btn.text = "✓ CLAIMED"
			btn.disabled = true
			TerminalUI.style_pill_button(btn, TerminalUI.BORDER_MUTED)
		elif complete:
			btn.text = "★ CLAIM REWARD"
			TerminalUI.style_pill_button(btn, TerminalUI.ACCENT_GREEN, true)
			btn.pressed.connect(func(tier_key: String = tid) -> void:
				var res := UniverseState.claim_charter_tier(tier_key)
				if bool(res.get("ok", false)):
					SynthAudio.play("ui_confirm", -3.0)
					UniverseState.notify(String(res.get("msg", "REWARD CLAIMED!")))
					_refresh_pin()
					_refresh_modal_body()
			)
		else:
			btn.text = "IN PROGRESS (%d/%d)" % [done_cnt, steps.size()]
			btn.disabled = true
			TerminalUI.style_pill_button(btn, TerminalUI.BORDER_MUTED)
		foot.add_child(btn)
