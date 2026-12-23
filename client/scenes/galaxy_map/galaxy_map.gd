extends Node2D
## Seeded Infinite Galaxy Map with live server discoveries,
## warp beacons, outposts, and Hyper-Warp jumping across infinite sectors.

signal close_map()
signal jump_to_system(gx: int, gy: int)

const CELL_SIZE := 96.0
const MIN_ZOOM := 0.45
const MAX_ZOOM := 2.20

var pan_center: Vector2 = Vector2.ZERO # In sector coordinates (float)
var pan_target: Vector2 = Vector2.ZERO
var pan_lerping: bool = false
var map_zoom: float = 1.0
var target_zoom: float = 1.0
var dragging: bool = false
var drag_last_mouse: Vector2 = Vector2.ZERO
var selected_gx: int = 0
var selected_gy: int = 0
var has_selection: bool = true
var toast_text: String = ""
var toast_timer: float = 0.0
var legend_open: bool = false

var nav_toolbar: PanelContainer = null
var btn_home: Button = null
var btn_ship: Button = null
var btn_citadel: Button = null
var btn_zoom_out: Button = null
var btn_zoom_reset: Button = null
var btn_zoom_in: Button = null
var btn_legend: Button = null
var legend_panel: PanelContainer = null

var _star_sprites: Dictionary = {} # "class:variant" -> ImageTexture (Bayer-dithered pixel-art star matching pixel_star.gdshader)
var _star_class_scale: Dictionary = {} # star_class -> visual radius multiplier

@onready var ui_layer: CanvasLayer = $UI
@onready var header_panel: PanelContainer = $UI/HeaderPanel
@onready var network_panel: PanelContainer = $UI/NetworkPanel
@onready var network_title: Label = $UI/NetworkPanel/Margin/VBox/NetTitle
@onready var network_list: VBoxContainer = $UI/NetworkPanel/Margin/VBox/NetScroll/NodesList
@onready var info_panel: PanelContainer = $UI/InfoPanel
@onready var info_label: Label = $UI/InfoPanel/Margin/VBox/InfoLabel
@onready var jump_button: Button = $UI/InfoPanel/Margin/VBox/JumpButton
@onready var bookmark_button: Button = $UI/InfoPanel/Margin/VBox/BookmarkButton
@onready var close_button: Button = $UI/InfoPanel/Margin/VBox/CloseButton
@onready var header_label: Label = $UI/HeaderPanel/Margin/HeaderLabel


func _ready() -> void:
	InputBindings.ensure_registered()
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	TerminalUI.style_panel(header_panel, TerminalUI.BORDER_CYAN)
	TerminalUI.style_panel(network_panel, TerminalUI.ACCENT_VIOLET, TerminalUI.BG_ELEVATED)
	TerminalUI.style_panel(info_panel, TerminalUI.BORDER_CYAN, TerminalUI.BG_ELEVATED)
	TerminalUI.style_pill_button(jump_button, TerminalUI.ACCENT_GREEN, true)
	TerminalUI.style_pill_button(bookmark_button, TerminalUI.ACCENT_AMBER)
	TerminalUI.style_pill_button(close_button, TerminalUI.BORDER_MUTED)
	header_label.add_theme_font_size_override("font_size", 11)
	network_title.add_theme_font_size_override("font_size", 11)
	network_title.add_theme_color_override("font_color", TerminalUI.ACCENT_VIOLET)
	info_label.add_theme_font_size_override("font_size", 12)

	_build_star_sprites()
	_build_nav_toolbar_and_legend()

	pan_center = Vector2(float(UniverseState.current_gx), float(UniverseState.current_gy))
	pan_target = pan_center
	selected_gx = UniverseState.current_gx
	selected_gy = UniverseState.current_gy
	jump_button.pressed.connect(_on_jump_pressed)
	bookmark_button.pressed.connect(_on_toggle_bookmark_pressed)
	close_button.pressed.connect(_on_close_pressed)
	UniverseState.universe_summary_updated.connect(_on_universe_summary_updated)
	UniverseState.status_message.connect(_on_status_message)
	NetworkClient.leave_room()
	NetworkClient.send_presence(UniverseState.current_gx, UniverseState.current_gy, "galaxy")
	NetworkClient.fetch_universe_summary()
	_update_info()
	_refresh_network_list()


func _eff_cell() -> float:
	return CELL_SIZE * map_zoom


static func _bayer4_val(px: int, py: int) -> float:
	const B4 := [
		0.0, 8.0, 2.0, 10.0,
		12.0, 4.0, 14.0, 6.0,
		3.0, 11.0, 1.0, 9.0,
		15.0, 7.0, 13.0, 5.0,
	]
	var idx: int = ((py & 3) << 2) | (px & 3)
	return (float(B4[idx]) + 0.5) / 16.0


static func _star_hash21(x: float, y: float, seed_v: float) -> float:
	var px: float = fposmod(x * 127.1 + seed_v * 0.23, 1.0)
	var py: float = fposmod(y * 311.7 + seed_v * 0.23, 1.0)
	var dp: float = px * (px + 39.17) + py * (py + 39.17)
	px += dp
	py += dp
	return fposmod(px * py, 1.0)


static func _star_noise2d(x: float, y: float, seed_v: float) -> float:
	var ix: float = floorf(x)
	var iy: float = floorf(y)
	var fx: float = x - ix
	var fy: float = y - iy
	var ux: float = fx * fx * (3.0 - 2.0 * fx)
	var uy: float = fy * fy * (3.0 - 2.0 * fy)
	var a: float = _star_hash21(ix, iy, seed_v)
	var b: float = _star_hash21(ix + 1.0, iy, seed_v)
	var c: float = _star_hash21(ix, iy + 1.0, seed_v)
	var d: float = _star_hash21(ix + 1.0, iy + 1.0, seed_v)
	return lerpf(lerpf(a, b, ux), lerpf(c, d, ux), uy)


static func _star_fbm(x: float, y: float, seed_v: float) -> float:
	var v: float = 0.0
	var a: float = 0.5
	var px: float = x
	var py: float = y
	for _i in range(3):
		v += a * _star_noise2d(px, py, seed_v)
		px = px * 2.04 + 11.3
		py = py * 2.04 + 27.9
		a *= 0.5
	return v


func _build_star_sprites() -> void:
	_star_sprites.clear()
	_star_class_scale.clear()
	var star_types: Array = GameCatalog.STARS.get("star_types", [])
	var sz: int = 36
	var inv_sz: float = 1.0 / float(sz)
	for st in star_types:
		var cls: String = String(st.get("class", "G"))
		var c_mid: Color = st.get("color", Color(1.0, 0.88, 0.52))
		var c_flare: Color = st.get("glow", Color(1.0, 0.62, 0.22))
		var c_core: Color = Color(1.0, 0.98, 0.90).lerp(c_mid.lightened(0.45), 0.35)
		var c_edge: Color = c_flare.darkened(0.32)
		var s_rad: float = float(st.get("radius", 120.0))
		_star_class_scale[cls] = clampf(s_rad / 120.0, 0.80, 1.32)

		for variant in range(2):
			var seed_v: float = float(absi(cls.hash()) % 97) * 0.73 + float(variant) * 19.37 + 2.1
			var img := Image.create(sz, sz, false, Image.FORMAT_RGBA8)
			for py in range(sz):
				var v_uv: float = (float(py) + 0.5) * inv_sz
				var ny: float = (v_uv - 0.5) * 2.55
				for px in range(sz):
					var u_uv: float = (float(px) + 0.5) * inv_sz
					var nx: float = (u_uv - 0.5) * 2.55
					var r: float = sqrt(nx * nx + ny * ny)
					var dither: float = _bayer4_val(px, py)
					if r > 1.0:
						var ang: float = atan2(ny, nx)
						var flare_n: float = _star_fbm(ang * 3.6 + seed_v * 0.17, r * 3.0, seed_v)
						var reach: float = 1.0 + 0.27 * flare_n
						if r < reach:
							var a: float = clampf(1.0 - (r - 1.0) / maxf(0.001, reach - 1.0), 0.0, 1.0)
							if a + (dither - 0.5) * 0.36 >= 0.36:
								var fc: Color = c_flare if (a + (dither - 0.5) * 0.25 >= 0.5) else c_edge
								img.set_pixel(px, py, Color(fc.r, fc.g, fc.b, 0.92))
					else:
						var z: float = sqrt(maxf(0.0, 1.0 - r * r))
						var inv_z1: float = 1.0 / (z + 1.0)
						var sx: float = nx * inv_z1
						var sy: float = ny * inv_z1
						var n1: float = _star_fbm(sx * 4.8, sy * 4.8, seed_v)
						var n2: float = _star_fbm(sx * 7.8 + n1 * 1.35, sy * 7.8 - n1 * 0.8, seed_v + 4.2)
						var heat: float = clampf(z * 0.58 + n2 * 0.62 - 0.10, 0.0, 1.0)
						var q: float = clampf(heat + (dither - 0.5) * 0.22, 0.0, 0.999)
						var rgb: Color = c_edge
						if q > 0.72:
							rgb = c_core
						elif q > 0.44:
							rgb = c_mid
						elif q > 0.22:
							rgb = c_flare
						img.set_pixel(px, py, Color(rgb.r, rgb.g, rgb.b, 1.0))
			_star_sprites["%s:%d" % [cls, variant]] = ImageTexture.create_from_image(img)


func _build_nav_toolbar_and_legend() -> void:
	nav_toolbar = PanelContainer.new()
	nav_toolbar.name = "NavToolbar"
	nav_toolbar.offset_left = 14.0
	nav_toolbar.offset_top = 58.0
	nav_toolbar.offset_right = 492.0
	nav_toolbar.offset_bottom = 96.0
	TerminalUI.style_panel(nav_toolbar, TerminalUI.BORDER_CYAN, Color(0.03, 0.06, 0.11, 0.92))
	ui_layer.add_child(nav_toolbar)

	var mg := MarginContainer.new()
	mg.add_theme_constant_override("margin_left", 6)
	mg.add_theme_constant_override("margin_right", 6)
	mg.add_theme_constant_override("margin_top", 4)
	mg.add_theme_constant_override("margin_bottom", 4)
	nav_toolbar.add_child(mg)

	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 5)
	mg.add_child(hb)

	btn_home = Button.new()
	btn_home.focus_mode = Control.FOCUS_NONE
	btn_home.text = "⌖ HOME"
	btn_home.tooltip_text = "Recenter on Core Origin (0, 0)"
	TerminalUI.style_pill_button(btn_home, TerminalUI.ACCENT_GREEN)
	btn_home.pressed.connect(func() -> void: _focus_sector(0, 0, "CORE ORIGIN (0,0)"))
	hb.add_child(btn_home)

	btn_ship = Button.new()
	btn_ship.focus_mode = Control.FOCUS_NONE
	btn_ship.text = "🚀 SHIP"
	btn_ship.tooltip_text = "Recenter on Your Current Star System"
	TerminalUI.style_pill_button(btn_ship, TerminalUI.ACCENT_CYAN, true)
	btn_ship.pressed.connect(func() -> void: _focus_sector(UniverseState.current_gx, UniverseState.current_gy, "CURRENT SHIP SYSTEM"))
	hb.add_child(btn_ship)

	btn_citadel = Button.new()
	btn_citadel.focus_mode = Control.FOCUS_NONE
	btn_citadel.text = "❖ CITADEL"
	btn_citadel.tooltip_text = "Recenter on Your Citadel Carrier"
	TerminalUI.style_pill_button(btn_citadel, TerminalUI.ACCENT_VIOLET)
	btn_citadel.pressed.connect(func() -> void:
		_focus_sector(UniverseState.carrier_gx, UniverseState.carrier_gy, "CITADEL CARRIER (%d,%d)" % [UniverseState.carrier_gx, UniverseState.carrier_gy])
	)
	hb.add_child(btn_citadel)

	var sep := VSeparator.new()
	hb.add_child(sep)

	btn_zoom_out = Button.new()
	btn_zoom_out.focus_mode = Control.FOCUS_NONE
	btn_zoom_out.text = " − "
	btn_zoom_out.tooltip_text = "Zoom Out [-]"
	TerminalUI.style_pill_button(btn_zoom_out, TerminalUI.BORDER_MUTED)
	btn_zoom_out.pressed.connect(func() -> void: _zoom_at_screen_pos(get_viewport_rect().size * 0.5, 0.80))
	hb.add_child(btn_zoom_out)

	btn_zoom_reset = Button.new()
	btn_zoom_reset.focus_mode = Control.FOCUS_NONE
	btn_zoom_reset.text = "100%"
	btn_zoom_reset.tooltip_text = "Reset Galaxy Zoom to 100%"
	TerminalUI.style_pill_button(btn_zoom_reset, TerminalUI.BORDER_CYAN)
	btn_zoom_reset.pressed.connect(func() -> void:
		target_zoom = 1.0
		SynthAudio.play("ui_click", -9.0)
	)
	hb.add_child(btn_zoom_reset)

	btn_zoom_in = Button.new()
	btn_zoom_in.focus_mode = Control.FOCUS_NONE
	btn_zoom_in.text = " + "
	btn_zoom_in.tooltip_text = "Zoom In [+]"
	TerminalUI.style_pill_button(btn_zoom_in, TerminalUI.BORDER_MUTED)
	btn_zoom_in.pressed.connect(func() -> void: _zoom_at_screen_pos(get_viewport_rect().size * 0.5, 1.25))
	hb.add_child(btn_zoom_in)

	var sep2 := VSeparator.new()
	hb.add_child(sep2)

	btn_legend = Button.new()
	btn_legend.focus_mode = Control.FOCUS_NONE
	btn_legend.text = "? LEGEND"
	btn_legend.tooltip_text = "Toggle Galaxy Symbol Legend [?]"
	TerminalUI.style_pill_button(btn_legend, TerminalUI.ACCENT_AMBER)
	btn_legend.pressed.connect(_toggle_legend)
	hb.add_child(btn_legend)

	# Toggleable [?] Symbol Legend Popover (anchored cleanly bottom-left)
	legend_panel = PanelContainer.new()
	legend_panel.name = "LegendPanel"
	legend_panel.visible = false
	legend_panel.anchor_left = 0.0
	legend_panel.anchor_right = 0.0
	legend_panel.anchor_top = 1.0
	legend_panel.anchor_bottom = 1.0
	legend_panel.offset_left = 14.0
	legend_panel.offset_right = 376.0
	legend_panel.offset_top = -278.0
	legend_panel.offset_bottom = -24.0
	TerminalUI.style_panel(legend_panel, TerminalUI.ACCENT_AMBER, Color(0.03, 0.06, 0.11, 0.95))
	ui_layer.add_child(legend_panel)

	var lmg := MarginContainer.new()
	lmg.add_theme_constant_override("margin_left", 12)
	lmg.add_theme_constant_override("margin_right", 12)
	lmg.add_theme_constant_override("margin_top", 10)
	lmg.add_theme_constant_override("margin_bottom", 10)
	legend_panel.add_child(lmg)

	var lvb := VBoxContainer.new()
	lvb.add_theme_constant_override("separation", 4)
	lmg.add_child(lvb)

	var lhdr := HBoxContainer.new()
	lvb.add_child(lhdr)
	var ltitle := Label.new()
	ltitle.text = "◈ GALAXY CHART SYMBOL LEGEND"
	ltitle.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ltitle.add_theme_font_size_override("font_size", 11)
	ltitle.add_theme_color_override("font_color", TerminalUI.ACCENT_AMBER)
	lhdr.add_child(ltitle)
	var lclose := Button.new()
	lclose.focus_mode = Control.FOCUS_NONE
	lclose.text = "✕"
	TerminalUI.style_pill_button(lclose, TerminalUI.BORDER_MUTED)
	lclose.pressed.connect(_toggle_legend)
	lhdr.add_child(lclose)

	var rows := [
		["◯  Cyan Ring", "Your Current Star System", Color(0.34, 0.88, 1.0)],
		["◆  Cyan Diamond (Top)", "Your Parked Citadel Carrier", Color(0.56, 0.86, 1.0)],
		["◯  Emerald Inner Ring", "Charted / Discovered System & Core Sec Zone", Color(0.32, 0.92, 0.64)],
		["◯  Fuel Range Arc", "Max Hyper-Warp Reach on Current Fuel (8F/LY)", Color(0.28, 0.94, 0.72)],
		["⬡  Cyan/Gold Hex", "Orbital Space Station Present", Color(0.35, 0.92, 1.0)],
		["◈  Double Violet Ring", "Quantum Jump Gate (0-Fuel Network Link)", Color(0.68, 0.42, 1.0)],
		["■  Amber / Green Dot", "Planetary Outpost (Green = Ore Ready)", Color(0.98, 0.72, 0.22)],
		["✦  Pulsing Magenta Ring", "Seismic Crystal Bloom (2x Cave Ore)", Color(1.0, 0.36, 0.95)],
		["◇  Faction Diamond", "Living NPC Faction Sector (⚑ S1–S3)", Color(0.22, 0.96, 0.72)],
		["⬡  Red/Gold/Violet Hex", "Hostile Alien Empire Territory", Color(1.0, 0.42, 0.42)],
		["★  Gold Star", "Bookmarked Sector ([B] to Toggle)", Color(1.0, 0.86, 0.28)],
	]
	for r in rows:
		var rh := HBoxContainer.new()
		rh.add_theme_constant_override("separation", 8)
		lvb.add_child(rh)
		var k_lbl := Label.new()
		k_lbl.custom_minimum_size = Vector2(142.0, 0.0)
		k_lbl.text = String(r[0])
		k_lbl.add_theme_font_size_override("font_size", 10)
		k_lbl.add_theme_color_override("font_color", r[2])
		rh.add_child(k_lbl)
		var v_lbl := Label.new()
		v_lbl.text = String(r[1])
		v_lbl.add_theme_font_size_override("font_size", 10)
		v_lbl.add_theme_color_override("font_color", Color(0.82, 0.88, 0.96))
		rh.add_child(v_lbl)


func _toggle_legend() -> void:
	legend_open = not legend_open
	if legend_panel != null:
		legend_panel.visible = legend_open
	if btn_legend != null:
		TerminalUI.style_pill_button(btn_legend, TerminalUI.ACCENT_AMBER, legend_open)
	SynthAudio.play("ui_click", -8.0)


func _focus_sector(gx: int, gy: int, label_hint: String) -> void:
	selected_gx = gx
	selected_gy = gy
	has_selection = true
	pan_target = Vector2(float(gx), float(gy))
	pan_lerping = true
	SynthAudio.play("ui_click", -8.0)
	_on_status_message("CENTERED ON %s" % label_hint)
	_update_info()
	queue_redraw()


func _zoom_at_screen_pos(screen_pos: Vector2, factor: float) -> void:
	var old_zoom := target_zoom
	var new_zoom := clampf(target_zoom * factor, MIN_ZOOM, MAX_ZOOM)
	if absf(new_zoom - old_zoom) < 0.001:
		return
	var vp := get_viewport_rect().size
	var offset_px := screen_pos - vp * 0.5
	var sector_under_mouse := pan_center + offset_px / (CELL_SIZE * map_zoom)
	target_zoom = new_zoom
	# Shift pan target slightly so zooming anchors smoothly near the hovered sector
	pan_target = sector_under_mouse - offset_px / (CELL_SIZE * new_zoom)
	pan_lerping = true
	queue_redraw()


func _exit_tree() -> void:
	if UniverseState.universe_summary_updated.is_connected(_on_universe_summary_updated):
		UniverseState.universe_summary_updated.disconnect(_on_universe_summary_updated)
	if UniverseState.status_message.is_connected(_on_status_message):
		UniverseState.status_message.disconnect(_on_status_message)


func _on_status_message(msg: String) -> void:
	toast_text = msg
	toast_timer = 4.0
	header_label.text = msg


func _on_close_pressed() -> void:
	close_map.emit()


func _on_universe_summary_updated() -> void:
	queue_redraw()
	_update_info()
	_refresh_network_list()


func _process(delta: float) -> void:
	var ui_typing := (get_viewport().gui_get_focus_owner() is LineEdit) or InputBindings.global_modal_open
	var pan_vec := Vector2.ZERO if ui_typing else Input.get_vector("move_left", "move_right", "move_up", "move_down")
	if pan_vec != Vector2.ZERO:
		pan_lerping = false
		pan_center += pan_vec * (7.5 / maxf(map_zoom, 0.45)) * delta
		if InputBindings.using_gamepad:
			_try_select_star_at(get_viewport_rect().size * 0.5, 56.0)
	if not ui_typing:
		if Input.is_action_pressed("zoom_in"):
			target_zoom = clampf(target_zoom * (1.0 + 1.35 * delta), MIN_ZOOM, MAX_ZOOM)
		elif Input.is_action_pressed("zoom_out"):
			target_zoom = clampf(target_zoom / (1.0 + 1.35 * delta), MIN_ZOOM, MAX_ZOOM)
	if absf(map_zoom - target_zoom) > 0.002:
		map_zoom = lerpf(map_zoom, target_zoom, minf(1.0, delta * 12.0))
	else:
		map_zoom = target_zoom
	if pan_lerping:
		pan_center = pan_center.lerp(pan_target, minf(1.0, delta * 10.0))
		if pan_center.distance_to(pan_target) < 0.01:
			pan_center = pan_target
			pan_lerping = false
	if btn_zoom_reset != null:
		btn_zoom_reset.text = "%d%%" % int(roundf(map_zoom * 100.0))
	if toast_timer > 0.0:
		toast_timer = maxf(0.0, toast_timer - delta)
		if toast_timer <= 0.0:
			header_label.text = (
				"GALAXY CHART  •  [L-STICK] Pan  •  [D-PAD U/D] Zoom  •  [A] Warp  •  [Y] Bookmark  •  [VIEW/B] Back"
				if InputBindings.using_gamepad
				else "GALAXY CHART  •  [WASD/DRAG] Pan  •  [SCROLL] Zoom  •  [ENTER] Warp  •  [?] Legend  •  [M/ESC] Back"
			)
	queue_redraw()


func _unhandled_input(event: InputEvent) -> void:
	InputBindings.track_input_device(event)
	if InputBindings.global_modal_open or get_viewport().gui_get_focus_owner() is LineEdit:
		return
	if event.is_action_pressed("galaxy_map") or event.is_action_pressed("ui_back"):
		if legend_open:
			_toggle_legend()
		else:
			close_map.emit()
	elif event is InputEventKey and event.pressed and not event.echo and (event.keycode == KEY_SLASH or event.keycode == KEY_QUESTION):
		_toggle_legend()
	elif event is InputEventKey and event.pressed and not event.echo and (event.keycode == KEY_EQUAL or event.keycode == KEY_KP_ADD):
		_zoom_at_screen_pos(get_viewport_rect().size * 0.5, 1.22)
	elif event is InputEventKey and event.pressed and not event.echo and (event.keycode == KEY_MINUS or event.keycode == KEY_KP_SUBTRACT):
		_zoom_at_screen_pos(get_viewport_rect().size * 0.5, 0.82)
	elif event.is_action_pressed("deploy_beacon") or (InputBindings.using_gamepad and event.is_action_pressed("hangar")):
		_on_toggle_bookmark_pressed()
	elif event.is_action_pressed("blink_warp") or (InputBindings.using_gamepad and event.is_action_pressed("interact")) or (event is InputEventKey and event.pressed and not event.echo and (event.keycode == KEY_ENTER or event.keycode == KEY_KP_ENTER)):
		_on_jump_pressed()
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_zoom_at_screen_pos(mb.position, 1.16)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_zoom_at_screen_pos(mb.position, 1.0 / 1.16)
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				pan_lerping = false
				if not _try_select_star_at(mb.position):
					dragging = true
					drag_last_mouse = mb.position
			else:
				dragging = false
		elif mb.button_index == MOUSE_BUTTON_RIGHT:
			pan_lerping = false
			dragging = mb.pressed
			drag_last_mouse = mb.position
	elif event is InputEventMouseMotion and dragging:
		var mm := event as InputEventMouseMotion
		var delta_px := mm.position - drag_last_mouse
		drag_last_mouse = mm.position
		pan_lerping = false
		pan_center -= delta_px / _eff_cell()
		queue_redraw()


func _sector_to_screen(gx: int, gy: int, offset: Vector2 = Vector2.ZERO) -> Vector2:
	var vp := get_viewport_rect().size
	var rel := (Vector2(float(gx), float(gy)) + offset) - pan_center
	return vp * 0.5 + rel * _eff_cell()


func _try_select_star_at(screen_pos: Vector2, pick_radius: float = 24.0) -> bool:
	var vp := get_viewport_rect().size
	var cell := _eff_cell()
	var half_cols := int(ceil(vp.x / cell * 0.5)) + 2
	var half_rows := int(ceil(vp.y / cell * 0.5)) + 2
	var cx := int(roundf(pan_center.x))
	var cy := int(roundf(pan_center.y))
	var best_d := maxf(pick_radius, 22.0 * map_zoom)
	var found := false

	for gy in range(cy - half_rows, cy + half_rows + 1):
		for gx in range(cx - half_cols, cx + half_cols + 1):
			if not UniverseGenerator.has_star(UniverseState.universe_seed, gx, gy):
				continue
			var summary := UniverseGenerator.get_star_summary(UniverseState.universe_seed, gx, gy)
			var pos := _sector_to_screen(gx, gy, summary["map_offset"])
			var d := pos.distance_to(screen_pos)
			if d <= best_d:
				best_d = d
				selected_gx = gx
				selected_gy = gy
				has_selection = true
				found = true
	if found:
		if not InputBindings.using_gamepad:
			SynthAudio.play("ui_click", -8.0)
		_update_info()
		queue_redraw()
	return found


func _on_jump_pressed() -> void:
	if not has_selection:
		return
	if selected_gx == UniverseState.current_gx and selected_gy == UniverseState.current_gy:
		close_map.emit()
		return
	if not UniverseGenerator.has_star(UniverseState.universe_seed, selected_gx, selected_gy):
		_on_status_message("NO STAR SYSTEM AT (%d, %d) — SELECT A CHARTED STAR!" % [selected_gx, selected_gy])
		SynthAudio.play("error", -6.0)
		return
	jump_to_system.emit(selected_gx, selected_gy)


func _on_toggle_bookmark_pressed() -> void:
	if not has_selection:
		return
	var summary := UniverseGenerator.get_star_summary(UniverseState.universe_seed, selected_gx, selected_gy)
	var disp := UniverseState.get_system_display_name(selected_gx, selected_gy, String(summary["name"]))
	var added := UniverseState.toggle_bookmark(selected_gx, selected_gy, disp)
	UniverseState.save_profile(false)
	SynthAudio.play("ui_confirm" if added else "ui_click", -7.0)
	_on_status_message("★ BOOKMARKED %s (%d, %d)" % [disp.to_upper(), selected_gx, selected_gy] if added else "REMOVED BOOKMARK FOR %s" % disp.to_upper())
	_update_info()
	_refresh_network_list()


func _refresh_network_list() -> void:
	for ch in network_list.get_children():
		ch.queue_free()
	var nodes := UniverseState.get_jump_network_nodes()
	if nodes.is_empty():
		var hint := Label.new()
		hint.text = "No Jump Gates, Bookmarks, or Beacons yet.\nBuild a Quantum Jump Gate on a station or press [B] to bookmark a frontier pocket!"
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		hint.add_theme_font_size_override("font_size", 10)
		hint.add_theme_color_override("font_color", Color(0.64, 0.76, 0.90))
		network_list.add_child(hint)
		return

	for n in nodes:
		var ngx := int(n["gx"])
		var ngy := int(n["gy"])
		var kind := String(n["kind"])
		var lbl := String(n["label"]).to_upper()
		var prefix := "◈ GATE" if kind == "gate" else ("★ BKM" if kind == "bookmark" else "◎ BCN")
		var col := TerminalUI.ACCENT_VIOLET if kind == "gate" else (TerminalUI.ACCENT_AMBER if kind == "bookmark" else TerminalUI.ACCENT_GREEN)
		var is_here := (ngx == UniverseState.current_gx and ngy == UniverseState.current_gy)
		var free_link := UniverseState.can_free_gate_jump(UniverseState.current_gx, UniverseState.current_gy, ngx, ngy)
		var btn := Button.new()
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.text = "%s  %s (%d,%d)%s" % [prefix, lbl.left(12), ngx, ngy, " • HERE" if is_here else (" • 0F" if free_link else "")]
		TerminalUI.style_pill_button(btn, col, free_link or is_here)
		var tx := ngx
		var ty := ngy
		btn.pressed.connect(func() -> void:
			selected_gx = tx
			selected_gy = ty
			has_selection = true
			pan_target = Vector2(float(tx), float(ty))
			pan_lerping = true
			SynthAudio.play("ui_click", -8.0)
			_update_info()
			queue_redraw()
		)
		network_list.add_child(btn)


func _update_info() -> void:
	header_label.text = (
		"GALAXY CHART  •  SEED %d  •  ONLINE: %d  •  [?] LEGEND"
		% [UniverseState.universe_seed, UniverseState.online_players_list.size()]
	)

	var summary := UniverseGenerator.get_star_summary(UniverseState.universe_seed, selected_gx, selected_gy)
	var key := UniverseState.sector_key(selected_gx, selected_gy)
	var srv: Dictionary = UniverseState.universe_summary.get(key, {})
	var disc = srv.get("discovered_by", null)
	var disc_text := String(disc) if disc != null else "Uncharted"
	var beacons := int(srv.get("beacon_count", 0))
	var outposts := int(srv.get("outpost_count", 0))
	var stn_cnt := int(srv.get("station_count", 0))
	if stn_cnt == 0:
		stn_cnt = UniverseState.get_system_stations(selected_gx, selected_gy).size()
	var pending_ore := int(srv.get("pending_ore_total", 0))
	var relay_body := UniverseState.find_warp_relay_body(selected_gx, selected_gy)
	var dist := Vector2(float(selected_gx - UniverseState.current_gx), float(selected_gy - UniverseState.current_gy)).length()
	var carrier_here := (selected_gx == UniverseState.carrier_gx and selected_gy == UniverseState.carrier_gy)
	var stock_str := "  (Ready: +%d Ore)" % pending_ore if pending_ore > 0 else ""
	var relay_str := "\n[WARP RELAY ONLINE — DIRECT PLANET JUMP]" if relay_body > 0 else ""
	var bloom := UniverseState.get_bloom_info(selected_gx, selected_gy)
	var bloom_str := "\n[SEISMIC CRYSTAL BLOOM: 2x CAVE ORE — %dm LEFT]" % maxi(1, floori(float(bloom["remaining_sec"]) / 60.0)) if bool(bloom["active"]) else ""

	var sys_disp := UniverseState.get_system_display_name(selected_gx, selected_gy, String(summary["name"]))
	var has_gate := UniverseState.system_has_jump_gate(selected_gx, selected_gy)
	var is_bkm := UniverseState.is_bookmarked(selected_gx, selected_gy)
	var free_gate_jump := UniverseState.can_free_gate_jump(UniverseState.current_gx, UniverseState.current_gy, selected_gx, selected_gy)
	var gate_str := "\n[◈ QUANTUM JUMP GATE ONLINE — 0 FUEL LINK]" if has_gate else ""
	var f_zone := UniverseState.get_frontier_risk_label(selected_gx, selected_gy)
	var f_rich := UniverseState.get_frontier_richness_mult(selected_gx, selected_gy)
	var sec_info := UniverseState.compute_system_security(selected_gx, selected_gy)
	var sec_line := "Security: SEC %.2f  [%s]%s\n" % [
		float(sec_info["rating"]),
		String(sec_info["label"]),
		(" (+%d Spire Sec)" % int(sec_info["station_security"])) if int(sec_info["station_security"]) > 0 else "",
	]
	var fac_info := UniverseState.get_sector_faction(selected_gx, selected_gy)
	var fac_line := ""
	if bool(fac_info.get("present", false)):
		fac_line = "☠ Faction: %s (Threat %d/5)\n" % [String(fac_info.get("name", "Alien Empire")), int(fac_info.get("danger_level", 1))]
	var npc_info := UniverseState.get_sector_npc_faction(selected_gx, selected_gy)
	var npc_line := ""
	if not npc_info.is_empty():
		var n_stage := int(npc_info.get("stage", 1))
		var n_disp := String(npc_info.get("disposition", "neutral")).to_upper()
		var n_spec := String(npc_info.get("specialty", ""))
		npc_line = "⚑ NPC Faction: %s [S%d • %s]\n   %s\n" % [String(npc_info.get("name", "NPC")), n_stage, n_disp, n_spec]
	var scan_str := ""
	if UniverseState.has_deep_scanner_bp():
		var mp := UniverseState.get_sector_market_prices(selected_gx, selected_gy)
		scan_str = "\n[SCAN] Market: Fe:%dCr  Ti:%dCr  Cry:%dCr" % [
			int(mp.get("iron", {}).get("sell", 4)),
			int(mp.get("titanium", {}).get("sell", 11)),
			int(mp.get("crystal", {}).get("sell", 28)),
		]
	info_label.text = (
		"%s%s\n" % [sys_disp.to_upper(), "  ★" if is_bkm else ""]
		+ "Sector: (%d, %d)   Dist: %.1f ly\n" % [selected_gx, selected_gy, dist]
		+ sec_line
		+ fac_line
		+ npc_line
		+ "Zone: %s  •  Yield: %.2fx ORE\n" % [f_zone, f_rich]
		+ "Star: Class %s (%s)  •  Planets: %d\n" % [String(summary["star_class"]), String(summary["star_label"]), int(summary["planet_count"])]
		+ "Discovered By: %s\n" % disc_text
		+ "Beacons: %d  Outposts: %d  Stations: %d%s%s%s%s%s%s" % [beacons, outposts, stn_cnt, stock_str, gate_str, bloom_str, relay_str, scan_str, "\n[YOUR CITADEL CARRIER IS HERE]" if carrier_here else ""]
	)

	var bkm_k := InputBindings.hint("B", "Y")
	bookmark_button.text = ("★ REMOVE BOOKMARK [%s]" % bkm_k) if is_bkm else ("★ BOOKMARK SECTOR [%s]" % bkm_k)
	TerminalUI.style_pill_button(bookmark_button, TerminalUI.ACCENT_AMBER, is_bkm)

	var fuel_cost := UniverseState.compute_hyper_warp_fuel_cost(UniverseState.current_gx, UniverseState.current_gy, selected_gx, selected_gy)
	if selected_gx == UniverseState.current_gx and selected_gy == UniverseState.current_gy:
		jump_button.text = "CURRENT SYSTEM (RETURN)"
		jump_button.disabled = false
		TerminalUI.style_pill_button(jump_button, TerminalUI.BORDER_MUTED)
	elif free_gate_jump:
		jump_button.text = "◈ QUANTUM GATE JUMP → %s (0 FUEL)" % sys_disp.to_upper()
		jump_button.disabled = false
		TerminalUI.style_pill_button(jump_button, TerminalUI.ACCENT_VIOLET, true)
	elif fuel_cost > 0.0 and UniverseState.fuel + 0.05 < fuel_cost:
		jump_button.text = "✕ NEED %.0f FUEL (HAVE %.0f)" % [fuel_cost, UniverseState.fuel]
		jump_button.disabled = true
		TerminalUI.style_pill_button(jump_button, TerminalUI.ACCENT_RED)
	else:
		jump_button.text = ("HYPER-WARP → %s (%.0f FUEL)" % [sys_disp.to_upper(), fuel_cost]) if fuel_cost > 0.0 else ("HYPER-WARP → %s (SANDBOX)" % sys_disp.to_upper())
		jump_button.disabled = false
		TerminalUI.style_pill_button(jump_button, TerminalUI.ACCENT_GREEN, true)


func _draw() -> void:
	var vp := get_viewport_rect().size
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.018, 0.024, 0.052, 1.0))

	var cell := _eff_cell()
	var z_sc := clampf(map_zoom, 0.55, 1.65)
	var half_cols := int(ceil(vp.x / cell * 0.5)) + 2
	var half_rows := int(ceil(vp.y / cell * 0.5)) + 2
	var cx := int(roundf(pan_center.x))
	var cy := int(roundf(pan_center.y))
	var font := ThemeDB.fallback_font
	var ruler_step := 2 if map_zoom < 0.65 else 1

	# Retro-terminal sector grid + fiducial '+' ticks & coordinate axis rulers
	for gx in range(cx - half_cols, cx + half_cols + 1):
		var sx := _sector_to_screen(gx, 0).x - cell * 0.5
		draw_line(Vector2(sx, 0.0), Vector2(sx, vp.y), Color(0.16, 0.28, 0.44, 0.18), 1.0)
		if font != null and (gx % ruler_step == 0) and sx > 20.0 and sx < vp.x - 20.0:
			draw_string(font, Vector2(sx + cell * 0.5 - 8.0, vp.y - 8.0), str(gx), HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0.42, 0.68, 0.86, 0.45))
	for gy in range(cy - half_rows, cy + half_rows + 1):
		var sy := _sector_to_screen(0, gy).y - cell * 0.5
		draw_line(Vector2(0.0, sy), Vector2(vp.x, sy), Color(0.16, 0.28, 0.44, 0.18), 1.0)
		if font != null and (gy % ruler_step == 0) and sy > 64.0 and sy < vp.y - 22.0:
			draw_string(font, Vector2(6.0, sy + cell * 0.5 + 4.0), str(gy), HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0.42, 0.68, 0.86, 0.45))
	if map_zoom >= 0.65:
		for gy in range(cy - half_rows, cy + half_rows + 1):
			var sy := _sector_to_screen(0, gy).y - cell * 0.5
			for gx in range(cx - half_cols, cx + half_cols + 1):
				var sx := _sector_to_screen(gx, 0).x - cell * 0.5
				draw_line(Vector2(sx - 3.5, sy), Vector2(sx + 3.5, sy), Color(0.34, 0.72, 0.90, 0.24), 1.2)
				draw_line(Vector2(sx, sy - 3.5), Vector2(sx, sy + 3.5), Color(0.34, 0.72, 0.90, 0.24), 1.2)

	# Milestone 8.1: EVE-style Security Zone Perimeter Rings around Core Origin (0,0)
	var origin_scr := _sector_to_screen(0, 0)
	var z_radii: Dictionary = GameCatalog.SECURITY_CFG.get("zone_radii", {})
	var core_r := float(z_radii.get("core_max_ly", 2.5)) * cell
	var low_r := float(z_radii.get("low_sec_max_ly", 5.5)) * cell
	draw_arc(origin_scr, core_r, 0.0, TAU, 72, Color(0.30, 0.92, 0.70, 0.32), 1.8, true)
	draw_arc(origin_scr, low_r, 0.0, TAU, 96, Color(0.96, 0.72, 0.26, 0.24), 1.6, true)
	if font != null:
		draw_string(font, origin_scr + Vector2(-56.0, -core_r - 6.0), "CORE MONITORED (SEC 0.8-1.0)", HORIZONTAL_ALIGNMENT_LEFT, -1, 9, Color(0.30, 0.92, 0.70, 0.65))
		draw_string(font, origin_scr + Vector2(-62.0, -low_r - 6.0), "LOW-SEC PATROLLED (SEC 0.4-0.7)", HORIZONTAL_ALIGNMENT_LEFT, -1, 9, Color(0.96, 0.72, 0.26, 0.55))

	# Draw Nested Frontier Jump Network web lines connecting Jump Gates to Gates, Bookmarks & Beacons!
	var net_nodes := UniverseState.get_jump_network_nodes()
	var gate_pts: Array[Vector2] = []
	var frontier_pts: Array[Vector2] = []
	for nn in net_nodes:
		var ngx := int(nn["gx"])
		var ngy := int(nn["gy"])
		var nsum := UniverseGenerator.get_star_summary(UniverseState.universe_seed, ngx, ngy)
		var npos := _sector_to_screen(ngx, ngy, nsum["map_offset"])
		if String(nn["kind"]) == "gate":
			gate_pts.append(npos)
		else:
			frontier_pts.append(npos)
	for gi in range(gate_pts.size()):
		for gj in range(gi + 1, gate_pts.size()):
			draw_line(gate_pts[gi], gate_pts[gj], Color(0.68, 0.42, 1.0, 0.48), 2.2, true)
		for fp in frontier_pts:
			draw_line(gate_pts[gi], fp, Color(0.32, 0.88, 1.0, 0.24), 1.4, true)

	# Draw animated Hyper-Warp vector plot line from current system to selected system
	var cur_summary := UniverseGenerator.get_star_summary(UniverseState.universe_seed, UniverseState.current_gx, UniverseState.current_gy)
	var cur_screen := _sector_to_screen(UniverseState.current_gx, UniverseState.current_gy, cur_summary["map_offset"])
	if not UniverseState.sandbox_mode and UniverseState.fuel >= 6.0:
		var max_ly := UniverseState.fuel / 8.0
		var fuel_r := max_ly * cell
		draw_arc(cur_screen, fuel_r, 0.0, TAU, 72, Color(0.28, 0.94, 0.72, 0.28), 1.6, true)
		if font != null:
			draw_string(font, cur_screen + Vector2(-42.0, fuel_r + 12.0), "FUEL RANGE (%.1f LY)" % max_ly, HORIZONTAL_ALIGNMENT_LEFT, -1, 9, Color(0.28, 0.94, 0.72, 0.58))
	var sel_summary := UniverseGenerator.get_star_summary(UniverseState.universe_seed, selected_gx, selected_gy)
	var sel_screen := _sector_to_screen(selected_gx, selected_gy, sel_summary["map_offset"])
	if selected_gx != UniverseState.current_gx or selected_gy != UniverseState.current_gy:
		var is_gate_vec := UniverseState.can_free_gate_jump(UniverseState.current_gx, UniverseState.current_gy, selected_gx, selected_gy)
		var v_col := Color(0.36, 0.96, 1.0, 0.78) if is_gate_vec else Color(0.68, 0.46, 1.0, 0.48)
		draw_line(cur_screen, sel_screen, v_col, 2.8 if is_gate_vec else 2.0, true)
		var rt_ms := float(Time.get_ticks_msec()) * (0.0022 if is_gate_vec else 0.0012)
		for bi in range(4):
			var prog := fmod(rt_ms + float(bi) * 0.25, 1.0)
			var bpt := cur_screen.lerp(sel_screen, prog)
			draw_circle(bpt, 3.2 if is_gate_vec else 2.8, Color(0.75, 0.98, 1.0, 0.95) if is_gate_vec else Color(0.84, 0.72, 1.0, 0.90))
		if font != null:
			var jump_d := Vector2(selected_gx - UniverseState.current_gx, selected_gy - UniverseState.current_gy).length()
			var mid_pt := cur_screen.lerp(sel_screen, 0.5)
			var vec_lbl := "◈ GATE LINK (%.1f LY • 0F)" % jump_d if is_gate_vec else "%.1f LY" % jump_d
			draw_string(font, mid_pt + Vector2(6.0, -6.0), vec_lbl, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0.45, 0.96, 1.0, 0.95) if is_gate_vec else Color(0.84, 0.72, 1.0, 0.88))

	# Draw visible seeded stars using Bayer-dithered pixel-art boiling star textures matching pixel_star.gdshader!
	var pulse_t := float(Time.get_ticks_msec()) * 0.0022
	for gy in range(cy - half_rows, cy + half_rows + 1):
		for gx in range(cx - half_cols, cx + half_cols + 1):
			if not UniverseGenerator.has_star(UniverseState.universe_seed, gx, gy):
				continue
			var summary := UniverseGenerator.get_star_summary(UniverseState.universe_seed, gx, gy)
			var pos := _sector_to_screen(gx, gy, summary["map_offset"])
			if pos.x < -48.0 or pos.x > vp.x + 48.0 or pos.y < -48.0 or pos.y > vp.y + 48.0:
				continue
			var col: Color = summary["star_color"]
			var glow: Color = summary["star_glow"]
			var s_cls: String = String(summary.get("star_class", "G"))
			var s_mul: float = float(_star_class_scale.get(s_cls, 1.0))
			var key := UniverseState.sector_key(gx, gy)
			var srv: Dictionary = UniverseState.universe_summary.get(key, {})

			var breathe := 1.0 + 0.06 * sin(pulse_t + float(gx * 7 + gy * 13))
			draw_circle(pos, 18.0 * s_mul * z_sc * breathe, Color(glow.r, glow.g, glow.b, 0.11))
			draw_circle(pos, 11.5 * s_mul * z_sc * breathe, Color(glow.r, glow.g, glow.b, 0.20))

			var fac_s := UniverseState.get_sector_faction(gx, gy)
			if bool(fac_s.get("present", false)):
				var fc: Color = fac_s.get("color", Color(1.0, 0.36, 0.36))
				draw_circle(pos, 26.0 * z_sc, Color(fc.r, fc.g, fc.b, 0.08))
				draw_arc(pos, 24.0 * z_sc, 0.0, TAU, 6, Color(fc.r, fc.g, fc.b, 0.42), 1.4, true)
				if font != null and map_zoom >= 0.62:
					draw_string(font, pos + Vector2(-22.0, -24.0 * z_sc), String(fac_s.get("short", "ALIEN")), HORIZONTAL_ALIGNMENT_LEFT, -1, 8, Color(fc.r, fc.g, fc.b, 0.78))
			var npc_s := UniverseState.get_sector_npc_faction(gx, gy)
			if not npc_s.is_empty():
				var nc_raw = npc_s.get("color", Color(0.22, 0.96, 0.72))
				var nc: Color = nc_raw if nc_raw is Color else Color.from_string(String(nc_raw), Color(0.22, 0.96, 0.72))
				var dr := 22.0 * z_sc
				var dpts := PackedVector2Array([
					pos + Vector2(0.0, -dr),
					pos + Vector2(dr, 0.0),
					pos + Vector2(0.0, dr),
					pos + Vector2(-dr, 0.0),
					pos + Vector2(0.0, -dr),
				])
				draw_polyline(dpts, Color(nc.r, nc.g, nc.b, 0.72), 1.6, true)
				if font != null and map_zoom >= 0.55:
					var ntag := "⚑ %s S%d" % [String(npc_s.get("short_name", "NPC")), int(npc_s.get("stage", 1))]
					draw_string(font, pos + Vector2(-26.0, -dr - 3.0), ntag, HORIZONTAL_ALIGNMENT_LEFT, -1, 8, Color(nc.r, nc.g, nc.b, 0.92))

			# Crisp 4-point optical diffraction spikes + Bayer-dithered boiling pixel star sprite
			var spk := 13.5 * s_mul * z_sc * breathe
			draw_line(pos + Vector2(-spk, 0.0), pos + Vector2(spk, 0.0), Color(glow.r, glow.g, glow.b, 0.34), 1.2)
			draw_line(pos + Vector2(0.0, -spk), pos + Vector2(0.0, spk), Color(glow.r, glow.g, glow.b, 0.34), 1.2)
			var var_idx: int = absi(gx * 31 + gy * 17) & 1
			var star_tex: ImageTexture = _star_sprites.get("%s:%d" % [s_cls, var_idx], null)
			if star_tex != null:
				var star_px := 22.0 * s_mul * z_sc
				var star_rot := fmod(float(absi(gx * 19 + gy * 37)) * 0.85, TAU) + pulse_t * 0.08
				draw_set_transform(pos, star_rot, Vector2.ONE)
				draw_texture_rect(star_tex, Rect2(-star_px * 0.5, -star_px * 0.5, star_px, star_px), false)
				draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
			else:
				draw_circle(pos, 6.5 * z_sc, col)
				draw_circle(pos, 2.8 * z_sc, col.lightened(0.45))

			var has_disc := srv.get("discovered_by", null) != null
			var has_stn := int(srv.get("station_count", 0)) > 0 or not UniverseState.get_system_stations(gx, gy).is_empty()
			var has_gate := UniverseState.system_has_jump_gate(gx, gy)
			var is_bkm := UniverseState.is_bookmarked(gx, gy)
			var is_carrier := (gx == UniverseState.carrier_gx and gy == UniverseState.carrier_gy)
			var is_curr := (gx == UniverseState.current_gx and gy == UniverseState.current_gy)
			var is_sel := (has_selection and gx == selected_gx and gy == selected_gy)

			if has_disc:
				draw_arc(pos, 13.5 * z_sc, 0.0, TAU, 24, Color(0.32, 0.92, 0.64, 0.72), 1.5)
			if int(srv.get("outpost_count", 0)) > 0:
				var ready_stock := int(srv.get("pending_ore_total", 0)) > 0
				draw_rect(Rect2(pos + Vector2(10.0, -14.0) * z_sc, Vector2(7.0, 7.0)), Color(0.32, 1.0, 0.62) if ready_stock else Color(0.98, 0.72, 0.22))
			if UniverseState.find_warp_relay_body(gx, gy) > 0:
				draw_arc(pos, 16.0 * z_sc, 0.0, TAU, 24, Color(0.80, 0.46, 1.0, 0.90), 2.0)
			if bool(UniverseState.get_bloom_info(gx, gy).get("active", false)):
				var bp := 0.5 + 0.5 * sin(float(Time.get_ticks_msec()) * 0.006 + float(gx + gy))
				draw_arc(pos, (14.5 + bp * 5.0) * z_sc, 0.0, TAU, 24, Color(1.0, 0.36, 0.95, 0.85 - bp * 0.40), 1.8)
				draw_circle(pos + Vector2(-13.0, 10.0) * z_sc, 3.2, Color(1.0, 0.45, 1.0))
			if int(srv.get("beacon_count", 0)) > 0:
				draw_circle(pos + Vector2(-12.0, -10.0) * z_sc, 3.0, Color(0.32, 1.0, 0.78))
			if has_stn:
				var st_c := pos + Vector2(14.0, 10.0) * z_sc
				var hp := PackedVector2Array()
				for hi in range(7):
					var ha := float(hi) * TAU / 6.0
					hp.append(st_c + Vector2(cos(ha), sin(ha)) * 5.2)
				draw_colored_polygon(hp, Color(0.35, 0.92, 1.0, 0.92))
				draw_polyline(hp, Color(1.0, 0.86, 0.35, 0.95), 1.2, true)
			if has_gate:
				draw_arc(pos, 20.5 * z_sc, 0.0, TAU, 28, Color(0.68, 0.42, 1.0, 0.92), 2.0, true)
				draw_arc(pos, 17.0 * z_sc, 0.0, TAU, 24, Color(0.34, 0.94, 1.0, 0.65), 1.3, true)
			if is_bkm and font != null:
				draw_string(font, pos + Vector2(10.0, -16.0) * z_sc, "★", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(1.0, 0.86, 0.28, 0.98))
			if is_carrier:
				var d_pts := PackedVector2Array([
					pos + Vector2(0.0, -23.0 * z_sc),
					pos + Vector2(6.0, -17.0 * z_sc),
					pos + Vector2(0.0, -11.0 * z_sc),
					pos + Vector2(-6.0, -17.0 * z_sc),
				])
				draw_colored_polygon(d_pts, Color(0.56, 0.86, 1.0))

			if is_curr:
				draw_arc(pos, 18.5 * z_sc, 0.0, TAU, 32, Color(0.34, 0.88, 1.0, 0.95), 2.2)

			if is_sel:
				var br := 24.5 * z_sc
				var bl := 7.0
				var sc := Color(0.76, 0.56, 1.0, 0.95)
				draw_arc(pos, 22.0 * z_sc, 0.0, TAU, 32, Color(sc.r, sc.g, sc.b, 0.45), 1.4)
				draw_line(pos + Vector2(-br, -br), pos + Vector2(-br + bl, -br), sc, 2.0)
				draw_line(pos + Vector2(-br, -br), pos + Vector2(-br, -br + bl), sc, 2.0)
				draw_line(pos + Vector2(br, -br), pos + Vector2(br - bl, -br), sc, 2.0)
				draw_line(pos + Vector2(br, -br), pos + Vector2(br, -br + bl), sc, 2.0)
				draw_line(pos + Vector2(-br, br), pos + Vector2(-br + bl, br), sc, 2.0)
				draw_line(pos + Vector2(-br, br), pos + Vector2(-br, br - bl), sc, 2.0)
				draw_line(pos + Vector2(br, br), pos + Vector2(br - bl, br), sc, 2.0)
				draw_line(pos + Vector2(br, br), pos + Vector2(br, br - bl), sc, 2.0)

			var important_lbl := is_curr or is_sel or is_bkm or is_carrier or has_stn or has_gate or has_disc or not npc_s.is_empty() or (gx == 0 and gy == 0)
			if font != null and (map_zoom >= 0.68 or important_lbl):
				var star_disp := UniverseState.get_system_display_name(gx, gy, String(summary["name"]))
				var lbl_alpha := 0.96 if important_lbl else clampf((map_zoom - 0.58) * 3.0, 0.25, 0.82)
				draw_string(font, pos + Vector2(-28.0, 24.0 * z_sc), star_disp, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.86, 0.92, 1.0, lbl_alpha))
