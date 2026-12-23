class_name SolarModals
extends RefCounted

## Procedural HUD modal builders & refreshers extracted from SolarSystem:
## - Station Security & Standing Console
## - Sovereign Capital Ship Architect (6 Hardpoints + 6 Walkable Decks)
## - Orbital Landing-Zone Picker (Clickable Planet Globe Disk + Wild FOBs)

const PlanetAppearanceScript := preload("res://core/visuals/planet_appearance.gd")


# ==============================================================================
# STATION SECURITY & STANDING CONSOLE
# ==============================================================================

static func build_security_console_panel(ss: Node) -> void:
	var panel := PanelContainer.new()
	panel.visible = false
	panel.set_anchors_preset(Control.PRESET_CENTER)
	panel.offset_left = -380.0
	panel.offset_top = -230.0
	panel.offset_right = 380.0
	panel.offset_bottom = 230.0
	TerminalUI.style_panel(panel, TerminalUI.ACCENT_CYAN, TerminalUI.BG_ELEVATED)
	ss.get_node("HUD").add_child(panel)
	ss.security_panel = panel

	var mg := MarginContainer.new()
	mg.add_theme_constant_override("margin_left", 16)
	mg.add_theme_constant_override("margin_top", 12)
	mg.add_theme_constant_override("margin_right", 16)
	mg.add_theme_constant_override("margin_bottom", 12)
	panel.add_child(mg)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 8)
	mg.add_child(vb)

	var hdr := HBoxContainer.new()
	vb.add_child(hdr)
	var title := Label.new()
	title.text = "⛨ STATION SECURITY & STANDING CONSOLE"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_font_size_override("font_size", 14)
	title.add_theme_color_override("font_color", TerminalUI.ACCENT_CYAN)
	hdr.add_child(title)
	var btn_close := Button.new()
	btn_close.focus_mode = Control.FOCUS_NONE
	btn_close.text = "✕ CLOSE [ESC]"
	TerminalUI.style_pill_button(btn_close, TerminalUI.BORDER_MUTED)
	btn_close.pressed.connect(func() -> void: ss._set_security_panel_open(false))
	hdr.add_child(btn_close)

	var summary := Label.new()
	summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	summary.add_theme_font_size_override("font_size", 11)
	summary.add_theme_color_override("font_color", Color(0.84, 0.92, 1.0))
	vb.add_child(summary)
	ss.security_summary_label = summary

	var act_row := HBoxContainer.new()
	act_row.add_theme_constant_override("separation", 8)
	vb.add_child(act_row)

	var btn_pay := Button.new()
	btn_pay.focus_mode = Control.FOCUS_NONE
	btn_pay.text = "💳 CLEAR BOUNTY"
	TerminalUI.style_pill_button(btn_pay, TerminalUI.ACCENT_GREEN, true)
	btn_pay.pressed.connect(ss._on_sec_pay_bounty_pressed)
	act_row.add_child(btn_pay)
	ss.btn_sec_pay_bounty = btn_pay

	var btn_donate := Button.new()
	btn_donate.focus_mode = Control.FOCUS_NONE
	var d_cost: int = int(GameCatalog.SECURITY_CFG.get("civic_donation_cost_credits", 150))
	var d_gain: int = int(GameCatalog.SECURITY_CFG.get("civic_donation_standing_gain", 12))
	btn_donate.text = "⛨ CIVIC DONATION (-%d Cr → +%d STANDING)" % [d_cost, d_gain]
	TerminalUI.style_pill_button(btn_donate, TerminalUI.ACCENT_AMBER)
	btn_donate.pressed.connect(ss._on_sec_donate_pressed)
	act_row.add_child(btn_donate)
	ss.btn_sec_donate = btn_donate

	var btn_drill := Button.new()
	btn_drill.focus_mode = Control.FOCUS_NONE
	btn_drill.text = "⚡ TEST SECURITY ALERT"
	btn_drill.tooltip_text = "Log a simulated Security Spire incident to test bounties, logs & patrol lock"
	TerminalUI.style_pill_button(btn_drill, TerminalUI.ACCENT_RED)
	btn_drill.pressed.connect(ss._on_sec_test_drill_pressed)
	act_row.add_child(btn_drill)

	var cols := HBoxContainer.new()
	cols.size_flags_vertical = Control.SIZE_EXPAND_FILL
	cols.add_theme_constant_override("separation", 12)
	vb.add_child(cols)

	var left_v := VBoxContainer.new()
	left_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cols.add_child(left_v)
	var l_hdr := Label.new()
	l_hdr.text = "SECTOR SECURITY INCIDENT FEED"
	l_hdr.add_theme_font_size_override("font_size", 11)
	l_hdr.add_theme_color_override("font_color", TerminalUI.ACCENT_AMBER)
	left_v.add_child(l_hdr)
	var l_scr := ScrollContainer.new()
	l_scr.size_flags_vertical = Control.SIZE_EXPAND_FILL
	left_v.add_child(l_scr)
	var logs_box := VBoxContainer.new()
	logs_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	logs_box.add_theme_constant_override("separation", 4)
	l_scr.add_child(logs_box)
	ss.security_logs_box = logs_box

	var right_v := VBoxContainer.new()
	right_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cols.add_child(right_v)
	var r_hdr := Label.new()
	r_hdr.text = "GALACTIC MOST WANTED / BOUNTIES"
	r_hdr.add_theme_font_size_override("font_size", 11)
	r_hdr.add_theme_color_override("font_color", TerminalUI.ACCENT_RED)
	right_v.add_child(r_hdr)
	var r_scr := ScrollContainer.new()
	r_scr.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right_v.add_child(r_scr)
	var bounties_box := VBoxContainer.new()
	bounties_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bounties_box.add_theme_constant_override("separation", 4)
	r_scr.add_child(bounties_box)
	ss.security_bounties_box = bounties_box


static func refresh_security_console(ss: Node) -> void:
	if ss.security_panel == null:
		return
	var sec: Dictionary = UniverseState.compute_system_security(UniverseState.current_gx, UniverseState.current_gy)
	ss.sector_security = sec
	var st_tier: Dictionary = UniverseState.get_standing_tier(UniverseState.standing, UniverseState.bounty_cr, UniverseState.is_pilot_criminal())
	var crim_rem: int = int(ceilf(UniverseState.get_criminal_remaining_sec()))
	var crim_txt: String = " • CRIMINAL TIMER: %ds" % crim_rem if crim_rem > 0 else ""
	var zdef: Dictionary = GameCatalog.SECURITY_ZONES.get(String(sec["zone_id"]), {})
	ss.security_summary_label.text = (
		"SECTOR %s (%d,%d): SEC %.2f [%s]  (Base %.2f + Station Spires +%d → +%.2f)\n" % [
			String(ss.system_data.get("name", "")).to_upper(),
			UniverseState.current_gx, UniverseState.current_gy,
			float(sec["rating"]),
			String(sec["label"]),
			float(sec["base_rating"]),
			int(sec["station_security"]),
			float(sec["station_boost"]),
		]
		+ "PILOT STANDING: %+d [%s]  •  ACTIVE BOUNTY: %d Cr%s\n" % [
			UniverseState.standing, String(st_tier.get("label", "NEUTRAL")), UniverseState.bounty_cr, crim_txt
		]
		+ String(zdef.get("desc", ""))
	)
	var need_clear: bool = UniverseState.bounty_cr > 0 or UniverseState.is_pilot_criminal()
	ss.btn_sec_pay_bounty.disabled = (not need_clear) or (UniverseState.credits < UniverseState.bounty_cr)
	ss.btn_sec_pay_bounty.text = "💳 PAY BOUNTY (%d Cr)" % UniverseState.bounty_cr if UniverseState.bounty_cr > 0 else ("💳 CLEAR CRIMINAL STATUS" if need_clear else "✓ RECORD CLEAN")
	var d_cost: int = int(GameCatalog.SECURITY_CFG.get("civic_donation_cost_credits", 150))
	ss.btn_sec_donate.disabled = UniverseState.credits < d_cost or UniverseState.standing >= 100

	for ch in ss.security_logs_box.get_children():
		ch.queue_free()
	var delta_sys: Dictionary = UniverseState.get_system_delta(UniverseState.current_gx, UniverseState.current_gy)
	var logs: Array = delta_sys.get("security_logs", [])
	if logs.is_empty():
		var empty_l := Label.new()
		empty_l.text = "No security violations logged in this sector."
		empty_l.add_theme_font_size_override("font_size", 11)
		empty_l.add_theme_color_override("font_color", Color(0.58, 0.70, 0.82))
		ss.security_logs_box.add_child(empty_l)
	else:
		for entry in logs.slice(0, 14):
			var row := Label.new()
			row.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			row.add_theme_font_size_override("font_size", 10)
			row.add_theme_color_override("font_color", Color(1.0, 0.72, 0.45))
			row.text = "• %s — %s vs %s (%+d ST, +%d Cr)" % [
				String(entry.get("label", "Violation")).to_upper(),
				String(entry.get("aggressor_name", "Pilot")).to_upper(),
				String(entry.get("victim_name", "Target")).to_upper(),
				int(entry.get("standing_delta", 0)),
				int(entry.get("bounty_added", 0)),
			]
			ss.security_logs_box.add_child(row)

	for ch in ss.security_bounties_box.get_children():
		ch.queue_free()
	var blist: Array = UniverseState.galactic_bounties_cache
	if blist.is_empty():
		var empty_b := Label.new()
		empty_b.text = "No active bounties on the Galactic Ledger."
		empty_b.add_theme_font_size_override("font_size", 11)
		empty_b.add_theme_color_override("font_color", Color(0.58, 0.70, 0.82))
		ss.security_bounties_box.add_child(empty_b)
	else:
		for b_entry in blist.slice(0, 14):
			var brow := Label.new()
			brow.add_theme_font_size_override("font_size", 10)
			brow.add_theme_color_override("font_color", Color(1.0, 0.46, 0.48))
			brow.text = "⚠ %s  |  BOUNTY: %d Cr  |  ST: %+d" % [
				String(b_entry.get("player_name", "Pilot")).to_upper(),
				int(b_entry.get("bounty_cr", 0)),
				int(b_entry.get("standing", 0)),
			]
			ss.security_bounties_box.add_child(brow)


# ==============================================================================
# SOVEREIGN CAPITAL SHIP ARCHITECT PANEL
# ==============================================================================

static func build_capship_architect_panel(ss: Node) -> void:
	var panel := PanelContainer.new()
	panel.name = "CapshipArchitectPanel"
	panel.visible = false
	panel.anchor_left = 0.5
	panel.anchor_right = 0.5
	panel.anchor_top = 0.5
	panel.anchor_bottom = 0.5
	panel.offset_left = -385.0
	panel.offset_right = 385.0
	panel.offset_top = -265.0
	panel.offset_bottom = 265.0
	TerminalUI.style_panel(panel, TerminalUI.ACCENT_VIOLET, TerminalUI.BG_ELEVATED)
	ss.capship_panel = panel

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 16)
	margin.add_theme_constant_override("margin_right", 16)
	margin.add_theme_constant_override("margin_top", 14)
	margin.add_theme_constant_override("margin_bottom", 14)
	panel.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 10)
	margin.add_child(vbox)

	var hdr := HBoxContainer.new()
	hdr.add_theme_constant_override("separation", 8)
	vbox.add_child(hdr)
	var ttl := Label.new()
	ttl.text = "❖ SOVEREIGN CAPITAL SHIP ARCHITECT  —  6 HARDPOINTS + 6 WALKABLE DECKS"
	ttl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ttl.add_theme_font_size_override("font_size", 13)
	ttl.add_theme_color_override("font_color", TerminalUI.ACCENT_VIOLET)
	hdr.add_child(ttl)

	var btn_helm := Button.new()
	btn_helm.focus_mode = Control.FOCUS_NONE
	btn_helm.text = "🚀 TAKE HELM"
	TerminalUI.style_pill_button(btn_helm, TerminalUI.ACCENT_GREEN, true)
	btn_helm.pressed.connect(ss._take_capship_helm)
	hdr.add_child(btn_helm)
	ss.btn_capship_helm = btn_helm

	var btn_decks := Button.new()
	btn_decks.focus_mode = Control.FOCUS_NONE
	btn_decks.text = "🚶 BOARD DECKS"
	TerminalUI.style_pill_button(btn_decks, TerminalUI.ACCENT_CYAN, true)
	btn_decks.pressed.connect(func() -> void:
		if UniverseState.active_ship_class != "capship" and UniverseState.capship_owned:
			ss._take_capship_helm()
		ss._board_capital_ship_decks()
	)
	hdr.add_child(btn_decks)
	ss.btn_capship_board_decks = btn_decks

	var btn_close := Button.new()
	btn_close.focus_mode = Control.FOCUS_NONE
	btn_close.text = "← BACK"
	TerminalUI.style_pill_button(btn_close, TerminalUI.BORDER_MUTED)
	btn_close.pressed.connect(func() -> void: ss._set_capship_panel_open(false))
	hdr.add_child(btn_close)

	var sum_lbl := Label.new()
	sum_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sum_lbl.add_theme_font_size_override("font_size", 11)
	sum_lbl.add_theme_color_override("font_color", Color(0.84, 0.92, 1.0))
	vbox.add_child(sum_lbl)
	ss.capship_summary_label = sum_lbl

	var body_scroll := ScrollContainer.new()
	body_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vbox.add_child(body_scroll)

	var body_vb := VBoxContainer.new()
	body_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body_vb.add_theme_constant_override("separation", 8)
	body_scroll.add_child(body_vb)

	var mod_lbl := Label.new()
	mod_lbl.text = "1. SELECT MODULE TO BOLT ONTO YOUR SOVEREIGN CAPITAL SHIP:"
	mod_lbl.add_theme_font_size_override("font_size", 10)
	mod_lbl.add_theme_color_override("font_color", TerminalUI.ACCENT_CYAN)
	body_vb.add_child(mod_lbl)

	var mod_grid := GridContainer.new()
	mod_grid.columns = 3
	mod_grid.add_theme_constant_override("h_separation", 8)
	mod_grid.add_theme_constant_override("v_separation", 6)
	body_vb.add_child(mod_grid)

	ss.capship_mod_buttons.clear()
	for mk in GameCatalog.CAPSHIP_MODULE_ORDER:
		var sp: Dictionary = GameCatalog.CAPSHIP_MODULES.get(mk, {})
		var mb := Button.new()
		mb.focus_mode = Control.FOCUS_NONE
		mb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		mb.text = "%s (Fe:%d Ti:%d Cry:%d)" % [
			String(sp.get("short", String(mk).to_upper())),
			int(sp.get("cost_iron", 0)),
			int(sp.get("cost_titanium", 0)),
			int(sp.get("cost_crystal", 0)),
		]
		mb.tooltip_text = "%s — %s" % [String(sp.get("name", mk)), String(sp.get("desc", ""))]
		mb.pressed.connect(ss._on_capship_mod_selected.bind(String(mk)))
		mod_grid.add_child(mb)
		ss.capship_mod_buttons[mk] = mb

	var slot_lbl := Label.new()
	slot_lbl.text = "2. INSTALL OR SALVAGE ON SOVEREIGN CAPSHIP HARDPOINT SLOTS:"
	slot_lbl.add_theme_font_size_override("font_size", 10)
	slot_lbl.add_theme_color_override("font_color", TerminalUI.ACCENT_AMBER)
	body_vb.add_child(slot_lbl)

	var slots_box := VBoxContainer.new()
	slots_box.add_theme_constant_override("separation", 6)
	body_vb.add_child(slots_box)
	ss.capship_slots_box = slots_box

	ss.get_node("HUD").add_child(panel)


static func refresh_capship_architect_panel(ss: Node) -> void:
	if ss.capship_panel == null:
		return
	var bon: Dictionary = UniverseState.get_capship_module_bonuses()
	var bp_list: String = "NONE (Defeat Frontier Alien Command Frigates!)" if UniverseState.alien_blueprints.is_empty() else ", ".join(UniverseState.alien_blueprints).to_upper()
	ss.capship_summary_label.text = (
		"MODULES INSTALLED: %d / %d   |   BONUS: SHD +%.0f  •  WPN %.2fx  •  THRUST %.2fx  •  VAULT %d  •  FUEL SYNTH +%.1f/s\n" % [
			int(bon["count"]),
			GameCatalog.CAPSHIP_SLOTS.size(),
			float(bon["shield_bonus"]),
			float(bon["weapon_mult"]),
			float(bon["thrust_mult"]),
			UniverseState.get_capship_vault_cap(),
			float(bon["fuel_regen_per_sec"]),
		]
		+ "CAPSHIP BP FRAGMENTS: %d/3  •  WALKABLE DECKS: 6 CO-OP ROOMS  •  ALIEN TECH: %s" % [mini(UniverseState.capship_blueprint_fragments, 3), bp_list]
	)
	for mk in ss.capship_mod_buttons.keys():
		var mb: Button = ss.capship_mod_buttons[mk]
		var sp: Dictionary = GameCatalog.CAPSHIP_MODULES.get(mk, {})
		var col: Color = sp.get("color", TerminalUI.ACCENT_CYAN)
		TerminalUI.style_pill_button(mb, col, mk == ss.capship_selected_mod)

	for ch in ss.capship_slots_box.get_children():
		ch.queue_free()
	var sel_sp: Dictionary = GameCatalog.CAPSHIP_MODULES.get(ss.capship_selected_mod, {})
	var sel_short: String = String(sel_sp.get("short", String(ss.capship_selected_mod).to_upper()))
	for sl in GameCatalog.CAPSHIP_SLOTS:
		var sid: String = String(sl.get("id", ""))
		var slbl: String = String(sl.get("label", sid.to_upper()))
		var cur_mk: String = String(UniverseState.capship_modules.get(sid, ""))
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		var lbl := Label.new()
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lbl.add_theme_font_size_override("font_size", 11)
		if cur_mk == "":
			lbl.text = "%-16s  •  [OPEN HARDPOINT]" % slbl
			lbl.add_theme_color_override("font_color", Color(0.62, 0.72, 0.84))
		else:
			var csp: Dictionary = GameCatalog.CAPSHIP_MODULES.get(cur_mk, {})
			lbl.text = "%-16s  •  %s  (%s)" % [slbl, String(csp.get("name", cur_mk)).to_upper(), String(csp.get("desc", ""))]
			lbl.add_theme_color_override("font_color", csp.get("color", TerminalUI.ACCENT_GREEN))
		row.add_child(lbl)

		var btn_act := Button.new()
		btn_act.focus_mode = Control.FOCUS_NONE
		if cur_mk == "":
			btn_act.text = "+ BOLT %s" % sel_short
			TerminalUI.style_pill_button(btn_act, TerminalUI.ACCENT_GREEN, true)
			btn_act.pressed.connect(ss._on_capship_slot_install.bind(sid))
		else:
			btn_act.text = "✕ SALVAGE"
			TerminalUI.style_pill_button(btn_act, TerminalUI.ACCENT_RED)
			btn_act.pressed.connect(ss._on_capship_slot_salvage.bind(sid))
		row.add_child(btn_act)
		ss.capship_slots_box.add_child(row)


# ==============================================================================
# ORBITAL LANDING-ZONE PICKER PANEL + PLANET GLOBE DISK
# ==============================================================================

static func build_landing_picker_panel(ss: Node) -> void:
	var panel := PanelContainer.new()
	panel.name = "LandingZonePickerPanel"
	panel.visible = false
	panel.anchor_left = 0.5
	panel.anchor_right = 0.5
	panel.anchor_top = 0.5
	panel.anchor_bottom = 0.5
	panel.offset_left = -360.0
	panel.offset_right = 360.0
	panel.offset_top = -225.0
	panel.offset_bottom = 225.0
	TerminalUI.style_panel(panel, TerminalUI.ACCENT_GREEN, TerminalUI.BG_ELEVATED)
	ss.landing_picker_panel = panel

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 16)
	margin.add_theme_constant_override("margin_right", 16)
	margin.add_theme_constant_override("margin_top", 14)
	margin.add_theme_constant_override("margin_bottom", 14)
	panel.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 10)
	margin.add_child(vbox)

	var hdr := HBoxContainer.new()
	vbox.add_child(hdr)
	var title := Label.new()
	title.text = "▼ ORBITAL DESCENT — SELECT CONTINENTAL LANDING ZONE"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_font_size_override("font_size", 14)
	title.add_theme_color_override("font_color", TerminalUI.ACCENT_GREEN)
	hdr.add_child(title)
	ss.landing_picker_title = title

	var btn_cancel := Button.new()
	btn_cancel.focus_mode = Control.FOCUS_NONE
	btn_cancel.text = "✕ CANCEL [ESC]"
	TerminalUI.style_pill_button(btn_cancel, TerminalUI.BORDER_MUTED)
	btn_cancel.pressed.connect(func() -> void: ss._set_landing_picker_open(false))
	hdr.add_child(btn_cancel)

	var body_row := HBoxContainer.new()
	body_row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body_row.add_theme_constant_override("separation", 14)
	vbox.add_child(body_row)

	var disk := Control.new()
	disk.custom_minimum_size = Vector2(260.0, 260.0)
	disk.draw.connect(ss._draw_landing_picker_disk)
	disk.gui_input.connect(ss._on_landing_picker_disk_input)
	body_row.add_child(disk)
	ss.landing_picker_disk = disk

	var right_col := VBoxContainer.new()
	right_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right_col.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right_col.add_theme_constant_override("separation", 8)
	body_row.add_child(right_col)

	var sub := Label.new()
	sub.text = "CLICK ANY GLOWING PIN ON THE PLANET OR CHOOSE BELOW ([1-9] QUICK DROP):"
	sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sub.add_theme_font_size_override("font_size", 10)
	sub.add_theme_color_override("font_color", Color(0.75, 0.86, 0.96))
	right_col.add_child(sub)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	right_col.add_child(scroll)

	var lz_list := VBoxContainer.new()
	lz_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lz_list.add_theme_constant_override("separation", 6)
	scroll.add_child(lz_list)
	ss.landing_picker_list = lz_list

	var btn_desc := Button.new()
	btn_desc.focus_mode = Control.FOCUS_NONE
	btn_desc.text = "▼ BEGIN ATMOSPHERIC DESCENT [ENTER]"
	TerminalUI.style_pill_button(btn_desc, TerminalUI.ACCENT_GREEN, true)
	btn_desc.pressed.connect(func() -> void: ss._confirm_land_at_zone(ss.landing_picker_selected_id))
	right_col.add_child(btn_desc)
	ss.btn_landing_descend = btn_desc

	ss.get_node("HUD").add_child(panel)


static func refresh_landing_picker_ui(ss: Node) -> void:
	if ss.landing_picker_list == null:
		return
	for ch in ss.landing_picker_list.get_children():
		ch.queue_free()
	var sel_name: String = "LZ-01"
	for i in range(ss.landing_picker_zones.size()):
		var lz: Dictionary = ss.landing_picker_zones[i]
		var lz_id: String = String(lz["id"])
		var is_sel: bool = (lz_id == String(ss.landing_picker_selected_id))
		var is_safe: bool = bool(lz.get("is_safe", false))
		var is_fob: bool = bool(lz.get("is_fob", false))
		if is_sel:
			sel_name = "%s %s" % [String(lz["code"]), String(lz["name"]).to_upper()]
		var btn := Button.new()
		btn.focus_mode = Control.FOCUS_NONE
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		var badge: String = "[SAFE COLONY]" if is_safe else ("[★ PLAYER FOB]" if is_fob else "[WILD ZONE]")
		btn.text = "[%d] %s  •  %s  %s" % [i + 1, String(lz["code"]), String(lz["name"]), badge]
		var col: Color = TerminalUI.ACCENT_GREEN if is_safe else (Color(0.32, 0.98, 0.80) if is_fob else TerminalUI.ACCENT_CYAN)
		TerminalUI.style_pill_button(btn, col, is_sel)
		btn.pressed.connect(func(zid: String = lz_id) -> void:
			if String(ss.landing_picker_selected_id) == zid:
				ss._confirm_land_at_zone(zid)
			else:
				ss.landing_picker_selected_id = zid
				SynthAudio.play("ui_click", -8.0)
				ss._refresh_landing_picker_ui()
		)
		ss.landing_picker_list.add_child(btn)
	if ss.btn_landing_descend != null:
		ss.btn_landing_descend.text = "▼ DESCEND TO %s [ENTER]" % sel_name
	if ss.landing_picker_disk != null:
		ss.landing_picker_disk.queue_redraw()


static func draw_landing_picker_disk(ss: Node) -> void:
	var disk: Control = ss.landing_picker_disk
	var bi: int = int(ss.landing_picker_body_index)
	if disk == null or bi <= 0 or bi >= ss.bodies.size():
		return
	var sz: Vector2 = disk.size
	var center: Vector2 = sz * 0.5
	var r: float = minf(sz.x, sz.y) * 0.44
	var b: Dictionary = ss.bodies[bi]
	var app: Dictionary = PlanetAppearanceScript.get_body_appearance(UniverseState.universe_seed, UniverseState.current_gx, UniverseState.current_gy, bi, String(b.get("biome", "desert")))
	var pal: Array = app.get("palette", [Color(0.7, 0.6, 0.4), Color(0.55, 0.45, 0.3), Color(0.35, 0.28, 0.2)])
	var col_mid: Color = pal[1] if pal.size() > 1 else Color(0.45, 0.55, 0.65)
	var col_hi: Color = pal[0] if pal.size() > 0 else col_mid.lightened(0.25)
	var col_dk: Color = pal[2] if pal.size() > 2 else col_mid.darkened(0.3)

	disk.draw_circle(center, r + 5.0, Color(col_hi.r, col_hi.g, col_hi.b, 0.16))
	disk.draw_circle(center, r, col_dk)
	disk.draw_circle(center + Vector2(-r * 0.12, -r * 0.10), r * 0.84, col_mid)
	disk.draw_arc(center, r, 0.0, TAU, 48, Color(col_hi.r, col_hi.g, col_hi.b, 0.72), 2.0, true)
	disk.draw_line(center + Vector2(-r, 0.0), center + Vector2(r, 0.0), Color(0.4, 0.85, 1.0, 0.18), 1.0)
	disk.draw_line(center + Vector2(0.0, -r), center + Vector2(0.0, r), Color(0.4, 0.85, 1.0, 0.18), 1.0)
	disk.draw_arc(center, r * 0.52, 0.0, TAU, 36, Color(0.4, 0.85, 1.0, 0.14), 1.0, true)

	var font: Font = ThemeDB.fallback_font
	if ss.landing_picker_cm != null:
		var tri_ok: bool = UniverseState.is_apex_lair_triangulated(UniverseState.current_gx, UniverseState.current_gy, bi)
		for wl in ss.landing_picker_cm.apex_wreck_lairs:
			var wmk: String = ss.landing_picker_cm.macro_key(wl["macro"])
			if tri_ok or UniverseState.is_planet_sector_charted(UniverseState.current_gx, UniverseState.current_gy, bi, wmk):
				var wp: Vector2 = center + ss.landing_picker_cm.tile_to_disk_uv(wl["tile"]) * r
				disk.draw_circle(wp, 5.0, Color(1.0, 0.36, 0.28, 0.85))
				if font != null:
					disk.draw_string(font, wp + Vector2(-14.0, -7.0), "☠ LAIR", HORIZONTAL_ALIGNMENT_LEFT, -1, 8, Color(1.0, 0.56, 0.44))

	for lz in ss.landing_picker_zones:
		var uv: Vector2 = lz["disk_uv"]
		var pp: Vector2 = center + uv * r
		var is_sel: bool = (String(lz["id"]) == String(ss.landing_picker_selected_id))
		var is_safe: bool = bool(lz.get("is_safe", false))
		var is_fob: bool = bool(lz.get("is_fob", false))
		var pcol: Color = TerminalUI.ACCENT_GREEN if is_safe else (Color(0.32, 0.98, 0.80) if is_fob else TerminalUI.ACCENT_CYAN)
		if is_sel:
			disk.draw_arc(pp, 12.0, 0.0, TAU, 24, Color.WHITE, 2.0, true)
			disk.draw_circle(pp, 8.0, Color(pcol.r, pcol.g, pcol.b, 0.35))
		disk.draw_circle(pp, 5.2, pcol)
		disk.draw_circle(pp, 2.2, Color.WHITE)
		if font != null:
			disk.draw_string(font, pp + Vector2(7.0, 4.0), String(lz["code"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 9, Color.WHITE if is_sel else pcol)


static func handle_landing_picker_disk_input(ss: Node, event: InputEvent) -> void:
	if not (event is InputEventMouseButton):
		return
	var mb: InputEventMouseButton = event as InputEventMouseButton
	if mb.button_index != MOUSE_BUTTON_LEFT or not mb.pressed:
		return
	var sz: Vector2 = ss.landing_picker_disk.size
	var center: Vector2 = sz * 0.5
	var r: float = minf(sz.x, sz.y) * 0.44
	var best_id: String = ""
	var best_d: float = 22.0
	for lz in ss.landing_picker_zones:
		var pp: Vector2 = center + (lz["disk_uv"] as Vector2) * r
		var d: float = mb.position.distance_to(pp)
		if d < best_d:
			best_d = d
			best_id = String(lz["id"])
	if best_id != "":
		if mb.double_click or best_id == String(ss.landing_picker_selected_id):
			ss._confirm_land_at_zone(best_id)
		else:
			ss.landing_picker_selected_id = best_id
			SynthAudio.play("ui_click", -8.0)
			ss._refresh_landing_picker_ui()


static func build_descent_dsky_panel(ss: Node) -> void:
	## Compact Apollo 11 "BURN_BABY_BURN" DSKY orbital descent console docked at the bottom edge
	## so the planet, rim LZ pins, and live Verlet orbit stay 100% unobstructed in the center!
	var panel := PanelContainer.new()
	panel.name = "DescentDSKYPanel"
	panel.visible = false
	panel.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	panel.offset_left = -490.0
	panel.offset_right = 490.0
	panel.offset_top = -126.0
	panel.offset_bottom = -10.0
	panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	TerminalUI.style_panel(panel, TerminalUI.ACCENT_AMBER, TerminalUI.BG_ELEVATED)
	ss.get_node("HUD").add_child(panel)
	ss.descent_dsky_panel = panel

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 12)
	margin.add_theme_constant_override("margin_right", 12)
	margin.add_theme_constant_override("margin_top", 7)
	margin.add_theme_constant_override("margin_bottom", 7)
	panel.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 5)
	margin.add_child(vbox)

	var telem := Label.new()
	telem.text = "AGC DSKY // ORBITAL DESCENT"
	telem.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	telem.add_theme_font_size_override("font_size", 13)
	telem.add_theme_color_override("font_color", TerminalUI.ACCENT_AMBER)
	vbox.add_child(telem)
	ss.descent_dsky_telem = telem

	var sub := Label.new()
	sub.text = "MANUAL: [R] RETROGRADE + [W] PRECISION PDI BURN  •  CLICK ANY RIM LZ OR ARM AGC BURN_BABY_BURN"
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sub.add_theme_font_size_override("font_size", 11)
	sub.add_theme_color_override("font_color", Color(0.66, 0.78, 0.90))
	vbox.add_child(sub)
	ss.descent_dsky_sub = sub

	var btn_row := HFlowContainer.new()
	btn_row.alignment = FlowContainer.ALIGNMENT_CENTER
	btn_row.add_theme_constant_override("h_separation", 6)
	btn_row.add_theme_constant_override("v_separation", 4)
	vbox.add_child(btn_row)
	ss.descent_dsky_lz_row = btn_row

	var ctrl_row := HBoxContainer.new()
	ctrl_row.alignment = BoxContainer.ALIGNMENT_CENTER
	ctrl_row.add_theme_constant_override("separation", 8)
	vbox.add_child(ctrl_row)

	var btn_pdi := Button.new()
	btn_pdi.focus_mode = Control.FOCUS_NONE
	btn_pdi.text = "🔥 BURN_BABY_BURN [G]"
	TerminalUI.style_pill_button(btn_pdi, TerminalUI.ACCENT_AMBER, true)
	btn_pdi.pressed.connect(func() -> void: ss._toggle_agc_pdi_burn())
	ctrl_row.add_child(btn_pdi)
	ss.btn_descent_pdi = btn_pdi

	var btn_circ := Button.new()
	btn_circ.focus_mode = Control.FOCUS_NONE
	btn_circ.text = "↺ CIRCULARIZE [O]"
	TerminalUI.style_pill_button(btn_circ, TerminalUI.ACCENT_CYAN)
	btn_circ.pressed.connect(func() -> void: ss._circularize_descent_orbit())
	ctrl_row.add_child(btn_circ)
	ss.btn_descent_circ = btn_circ

	var btn_instant := Button.new()
	btn_instant.focus_mode = Control.FOCUS_NONE
	btn_instant.text = "⚡ INSTANT LAND"
	TerminalUI.style_pill_button(btn_instant, TerminalUI.ACCENT_GREEN)
	btn_instant.pressed.connect(func() -> void: ss._instant_land_from_descent())
	ctrl_row.add_child(btn_instant)

	var btn_abort := Button.new()
	btn_abort.focus_mode = Control.FOCUS_NONE
	btn_abort.text = "✕ ABORT ORBIT [ESC]"
	TerminalUI.style_pill_button(btn_abort, TerminalUI.ACCENT_RED)
	btn_abort.pressed.connect(func() -> void: ss._exit_orbital_descent("ORBITAL DESCENT ABORTED — FREE FLIGHT"))
	ctrl_row.add_child(btn_abort)
	ss.btn_descent_abort = btn_abort


static func rebuild_descent_lz_buttons(ss: Node) -> void:
	if ss.descent_dsky_lz_row == null:
		return
	for ch in ss.descent_dsky_lz_row.get_children():
		ch.queue_free()
	for m in ss.descent_lz_markers:
		var mid: String = String(m["id"])
		var is_sel: bool = (mid == String(ss.descent_target_lz_id))
		var b := Button.new()
		b.focus_mode = Control.FOCUS_NONE
		b.text = "%s (%d°)" % [String(m["code"]), int(m["lon_deg"])]
		b.tooltip_text = "%s — Select Target Landing Zone" % String(m["name"])
		TerminalUI.style_pill_button(b, TerminalUI.ACCENT_GREEN if is_sel else TerminalUI.ACCENT_CYAN, is_sel)
		var cap_id := mid
		b.pressed.connect(func() -> void:
			ss.descent_target_lz_id = cap_id
			if String(ss.descent_agc_phase) != "":
				ss.descent_agc_phase = "coast"
			SynthAudio.play("ui_click", -8.0)
			SolarModals.rebuild_descent_lz_buttons(ss)
			SolarModals.refresh_descent_dsky_ui(ss)
		)
		ss.descent_dsky_lz_row.add_child(b)


static func refresh_descent_dsky_ui(ss: Node) -> void:
	if ss.descent_dsky_telem == null:
		return
	var pred: Dictionary = ss.descent_pred
	var alt: float = float(pred.get("current_alt", 0.0))
	var vel: float = float(pred.get("rel_speed", 0.0))
	var vrad: float = float(pred.get("radial_speed", 0.0))
	var pe: float = float(pred.get("periapsis_alt", 0.0))
	var ap: float = float(pred.get("apoapsis_alt", 0.0))
	var will_hit: bool = bool(pred.get("will_impact", false))
	var is_hot: bool = bool(pred.get("entry_hot", false))
	var locked_lz: Dictionary = pred.get("locked_lz", {})
	var agc_ph: String = String(ss.descent_agc_phase)

	var status_str: String = "ORBITING"
	if agc_ph == "coast":
		status_str = "AGC COAST (PDI T-%.1fs)" % float(ss.descent_pdi_eta)
	elif agc_ph == "pdi_burn":
		status_str = "🔥 MASTER IGNITION: BURN_BABY_BURN!"
	elif agc_ph == "glide":
		status_str = "AGC BALLISTIC GLIDE -> %s" % String(ss.descent_target_lz_id).to_upper()
	elif agc_ph == "terminal":
		status_str = "AGC TERMINAL BRAKING"
	elif will_hit:
		if not locked_lz.is_empty():
			status_str = "LOCKED: %s (%.1fs)" % [String(locked_lz["code"]), float(pred.get("impact_eta", 0.0))]
		else:
			status_str = "WILD DROP %d° (%.1fs)" % [int(pred.get("impact_lon_deg", 0)), float(pred.get("impact_eta", 0.0))]
	elif int(ss.descent_body_index) > 0 and int(ss.descent_body_index) < ss.bodies.size() and ss.ship_particle != null:
		var db_p: Vector2 = UniverseGenerator.get_body_position(ss.bodies, int(ss.descent_body_index), float(ss._sim_time))
		var db_v: Vector2 = UniverseGenerator.get_body_velocity(ss.bodies, int(ss.descent_body_index), float(ss._sim_time))
		var tgt_m: Dictionary = OrbitalDescent.find_marker_by_id(ss.descent_lz_markers, String(ss.descent_target_lz_id))
		if not tgt_m.is_empty():
			var mcue: Dictionary = OrbitalDescent.compute_manual_pdi_cue(db_p, db_v, ss.ship_particle.position, ss.ship_particle.velocity, float(ss.ship_angle), tgt_m, float(ss.descent_orbit_dir))
			if bool(mcue.get("in_window", false)):
				status_str = "🔥 MANUAL: BURN RETRO NOW!"
			else:
				status_str = "MANUAL: PDI T-%.1fs" % float(mcue.get("eta_sec", 0.0))

	var low_fuel_tag: String = " ⚠LOW FUEL" if (not UniverseState.sandbox_mode and UniverseState.fuel < 15.0) else ""
	var entry_str: String = "HOT! BRAKE!" if is_hot else ("SAFE" if will_hit else "CLEAR")
	ss.descent_dsky_telem.text = "DSKY  •  ALT %.0fm  •  VEL %.0f (SINK %.0f)  •  PE %.0f / AP %.0f  •  FUEL %.0f%s  •  %s  •  %s" % [
		alt, vel, maxf(0.0, vrad), pe, ap, UniverseState.fuel, low_fuel_tag, entry_str, status_str
	]
	var col: Color = TerminalUI.ACCENT_RED if (is_hot or low_fuel_tag != "") else (TerminalUI.ACCENT_AMBER if (agc_ph == "pdi_burn" or status_str.begins_with("🔥")) else (TerminalUI.ACCENT_GREEN if (will_hit and not locked_lz.is_empty()) else TerminalUI.ACCENT_CYAN))
	ss.descent_dsky_telem.add_theme_color_override("font_color", col)

	if ss.descent_dsky_sub != null:
		ss.descent_dsky_sub.text = "MANUAL: %s RETRO + %s PDI BURN  •  %s CYCLE LZ  •  %s BURN_BABY_BURN  •  %s ABORT" % [
			InputBindings.hint("[R]", "[B]"),
			InputBindings.hint("[W]", "[L-STICK]"),
			InputBindings.hint("[CLICK]", "[D←/D→]"),
			InputBindings.hint("[G]", "[A / L3]"),
			InputBindings.hint("[ESC]", "[LT+B / VIEW]"),
		]
	if ss.btn_descent_pdi != null:
		var armed: bool = (agc_ph != "")
		ss.btn_descent_pdi.text = ("■ DISARM AGC [%s]" if armed else "🔥 BURN_BABY_BURN [%s]") % InputBindings.hint("G", "A/L3")
		TerminalUI.style_pill_button(ss.btn_descent_pdi, TerminalUI.ACCENT_RED if armed else TerminalUI.ACCENT_AMBER, true)
	if ss.btn_descent_circ != null:
		ss.btn_descent_circ.text = "↺ CIRCULARIZE [%s]" % InputBindings.hint("O", "R3")
	if ss.btn_descent_abort != null:
		ss.btn_descent_abort.text = "✕ ABORT ORBIT [%s]" % InputBindings.hint("ESC", "LT+B")
