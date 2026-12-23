extends Node
## Main scene router seamlessly transitioning between the 4 universe scales:
## GalaxyMap <-> SolarSystem (Verlet) <-> PlanetSurface (Outpost/On-Foot) <-> CaveInterior
## plus the Pilot Callsign Launch / Profile Overlay ([P] anytime, [F2] quick-save).

const SOLAR_SCENE := preload("res://scenes/solar_system/solar_system.tscn")
const GALAXY_SCENE := preload("res://scenes/galaxy_map/galaxy_map.tscn")
const SURFACE_SCENE := preload("res://scenes/planet_surface/planet_surface.tscn")
const CAVE_SCENE := preload("res://scenes/planet_surface/cave_interior.tscn")
const STATION_INTERIOR_SCENE := preload("res://scenes/station_interior/station_interior.tscn")
const CRT_SHADER := preload("res://core/ui/crt_overlay.gdshader")
const WarpTransitScript := preload("res://scenes/warp_transit/warp_transit_overlay.gd")

var active_scene: Node = null
var launched_once: bool = false
var warp_transit_layer: CanvasLayer = null
var warp_transit_overlay: Control = null
var _pending_jump_params: Dictionary = {}

@onready var quick_bar_layer: CanvasLayer = $QuickBarLayer
@onready var btn_quick_help: Button = $QuickBarLayer/QuickBar/BtnQuickHelp
@onready var btn_quick_crt: Button = $QuickBarLayer/QuickBar/BtnQuickCRT
@onready var btn_quick_sfx: Button = $QuickBarLayer/QuickBar/BtnQuickSFX
@onready var btn_quick_bgm: Button = $QuickBarLayer/QuickBar/BtnQuickBGM
@onready var btn_quick_full: Button = $QuickBarLayer/QuickBar/BtnQuickFull
@onready var btn_quick_rename: Button = $QuickBarLayer/QuickBar/BtnQuickRename
@onready var btn_quick_save: Button = $QuickBarLayer/QuickBar/BtnQuickSave
@onready var btn_quick_menu: Button = $QuickBarLayer/QuickBar/BtnQuickMenu
@onready var crt_layer: CanvasLayer = $CRTLayer
@onready var crt_rect: ColorRect = $CRTLayer/CRTRect

@onready var profile_layer: CanvasLayer = $ProfileLayer
@onready var profile_panel: PanelContainer = $ProfileLayer/ProfilePanel
@onready var summary_label: Label = $ProfileLayer/ProfilePanel/Margin/VBox/SummaryLabel
@onready var profile_select: OptionButton = $ProfileLayer/ProfilePanel/Margin/VBox/SlotsRow/ProfileSelect
@onready var btn_load_slot: Button = $ProfileLayer/ProfilePanel/Margin/VBox/SlotsRow/BtnLoadSlot
@onready var callsign_edit: LineEdit = $ProfileLayer/ProfilePanel/Margin/VBox/CallsignRow/CallsignEdit
@onready var server_edit: LineEdit = $ProfileLayer/ProfilePanel/Margin/VBox/ServerRow/ServerEdit
@onready var btn_connect: Button = $ProfileLayer/ProfilePanel/Margin/VBox/ServerRow/BtnConnect
@onready var btn_launch: Button = $ProfileLayer/ProfilePanel/Margin/VBox/BtnLaunch
@onready var btn_mode: Button = $ProfileLayer/ProfilePanel/Margin/VBox/BtnMode
@onready var btn_save: Button = $ProfileLayer/ProfilePanel/Margin/VBox/ActionRow/BtnSave
@onready var btn_reset: Button = $ProfileLayer/ProfilePanel/Margin/VBox/ActionRow/BtnReset
@onready var btn_save_exit: Button = $ProfileLayer/ProfilePanel/Margin/VBox/BtnSaveExit

@onready var rename_layer: CanvasLayer = $RenameLayer
@onready var rename_panel: PanelContainer = $RenameLayer/RenamePanel
@onready var rename_title: Label = $RenameLayer/RenamePanel/Margin/VBox/RenameTitle
@onready var btn_rename_scope: Button = $RenameLayer/RenamePanel/Margin/VBox/BtnRenameScope
@onready var rename_hint: Label = $RenameLayer/RenamePanel/Margin/VBox/RenameHint
@onready var rename_edit: LineEdit = $RenameLayer/RenamePanel/Margin/VBox/RenameEdit
@onready var btn_rename_confirm: Button = $RenameLayer/RenamePanel/Margin/VBox/BtnRow/BtnRenameConfirm
@onready var btn_rename_cancel: Button = $RenameLayer/RenamePanel/Margin/VBox/BtnRow/BtnRenameCancel

@onready var help_layer: CanvasLayer = $HelpLayer
@onready var help_panel: PanelContainer = $HelpLayer/HelpPanel
@onready var help_title: Label = $HelpLayer/HelpPanel/Margin/VBox/HelpTitle
@onready var help_body: Label = $HelpLayer/HelpPanel/Margin/VBox/HelpBody
@onready var btn_help_close: Button = $HelpLayer/HelpPanel/Margin/VBox/BtnHelpClose

var _rename_gx: int = 0
var _rename_gy: int = 0
var _rename_body_index: int = -1
var _rename_alt_body_index: int = -1
var _saved_profiles_cache: Array[Dictionary] = []
var _last_dev_seq: int = -1
@warning_ignore("shadowed_global_identifier")
const VirtualCursorOverlay := preload("res://core/ui/virtual_cursor_overlay.gd")
const CargoCharterModalScript := preload("res://core/ui/cargo_charter_modal.gd")

var _vcursor_overlay = null
var _cargo_charter_modal = null
var btn_quick_cargo: Button = null
var btn_server_preset: Button = null
var _sfx_vol_slider: HSlider = null
var _sfx_vol_label: Label = null
var _bgm_vol_slider: HSlider = null
var _bgm_vol_label: Label = null
var _btn_unfocus_mute: Button = null
var _btn_pad_layout: Button = null
const HANDHELD_SERVER_PRESETS := [
	{ "label": "LAN", "url": "http://192.168.68.55:8787" },
	{ "label": "TAILSCALE", "url": "http://100.110.8.12:8787" },
	{ "label": "LOCAL", "url": "http://127.0.0.1:8787" },
]
var _server_preset_idx: int = 0


func _ready() -> void:
	InputBindings.ensure_registered()
	InputBindings.set_pad_layout(NetworkClient.pad_layout)
	for dim_path in ["ProfileLayer/Dimmer", "HelpLayer/Dimmer", "RenameLayer/Dimmer"]:
		var dn := get_node_or_null(dim_path)
		if dn is Control:
			(dn as Control).mouse_filter = Control.MOUSE_FILTER_STOP
	# Enforce native ultrawide / arbitrary aspect ratio expansion (e.g. 3440x1440, 2560x1080, 16:10) at runtime!
	var root_win := get_window()
	if root_win != null and DisplayServer.get_name() != "headless":
		root_win.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
		root_win.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
		root_win.gui_embed_subwindows = true
	TerminalUI.style_panel(profile_panel, TerminalUI.BORDER_CYAN, TerminalUI.BG_ELEVATED)
	TerminalUI.style_panel(rename_panel, TerminalUI.ACCENT_AMBER, TerminalUI.BG_ELEVATED)
	TerminalUI.style_panel(help_panel, TerminalUI.BORDER_CYAN, TerminalUI.BG_ELEVATED)
	TerminalUI.style_pill_button(btn_quick_help, TerminalUI.ACCENT_CYAN)
	TerminalUI.style_pill_button(btn_quick_rename, TerminalUI.ACCENT_AMBER)
	TerminalUI.style_pill_button(btn_quick_save, TerminalUI.ACCENT_GREEN)
	TerminalUI.style_pill_button(btn_quick_menu, TerminalUI.ACCENT_CYAN)
	TerminalUI.style_pill_button(btn_help_close, TerminalUI.ACCENT_CYAN, true)
	TerminalUI.style_pill_button(btn_rename_confirm, TerminalUI.ACCENT_GREEN, true)
	TerminalUI.style_pill_button(btn_rename_cancel, TerminalUI.BORDER_MUTED)
	TerminalUI.style_pill_button(btn_launch, TerminalUI.ACCENT_GREEN, true)
	TerminalUI.style_pill_button(btn_connect, TerminalUI.ACCENT_CYAN)
	TerminalUI.style_pill_button(btn_load_slot, TerminalUI.ACCENT_CYAN)
	TerminalUI.style_pill_button(btn_rename_scope, TerminalUI.ACCENT_AMBER)

	btn_quick_help.pressed.connect(_toggle_help_overlay)
	btn_quick_crt.pressed.connect(_toggle_crt_overlay)
	btn_quick_sfx.pressed.connect(_toggle_sfx_muted)
	btn_quick_bgm.pressed.connect(_toggle_bgm_muted)
	btn_quick_full.pressed.connect(_toggle_fullscreen)
	btn_quick_rename.pressed.connect(_open_rename_overlay)
	var crt_mat := ShaderMaterial.new()
	crt_mat.shader = CRT_SHADER
	crt_rect.material = crt_mat
	_apply_crt_visuals()
	_apply_sfx_visuals()
	_apply_bgm_visuals()
	if InputBindings.is_handheld():
		NetworkClient.fullscreen_enabled = true
		btn_quick_full.visible = false
	_apply_fullscreen_state(false)
	btn_quick_save.pressed.connect(_on_quick_save_pressed)
	btn_quick_menu.pressed.connect(_toggle_profile_menu)

	# Milestone 10.1: QuickBar CARGO [J] button & Unified Cargo + Frontier Charter Modal + HUD Objective Pin
	btn_quick_cargo = Button.new()
	btn_quick_cargo.focus_mode = Control.FOCUS_NONE
	btn_quick_cargo.text = "CARGO [J]"
	btn_quick_cargo.tooltip_text = "Open Physicalized Cargo Manifest & Frontier Charter Objectives [J]"
	TerminalUI.style_pill_button(btn_quick_cargo, TerminalUI.ACCENT_AMBER, true)
	btn_quick_cargo.pressed.connect(func() -> void:
		if _cargo_charter_modal != null:
			_cargo_charter_modal.toggle_modal("cargo")
	)
	btn_quick_rename.get_parent().add_child(btn_quick_cargo)
	btn_quick_rename.get_parent().move_child(btn_quick_cargo, btn_quick_rename.get_index())

	_cargo_charter_modal = CargoCharterModalScript.new()
	add_child(_cargo_charter_modal)
	_cargo_charter_modal.set_pin_visible(false)

	# Cinematic Warp Transit & Quantum Gate Loading Overlay (layer 35 — above HUD, below CRT)
	warp_transit_layer = CanvasLayer.new()
	warp_transit_layer.layer = 35
	add_child(warp_transit_layer)
	warp_transit_overlay = WarpTransitScript.new()
	warp_transit_layer.add_child(warp_transit_overlay)
	warp_transit_overlay.midpoint_load_ready.connect(_on_warp_transit_midpoint)
	warp_transit_overlay.transit_finished.connect(_on_warp_transit_finished)

	# Steam Deck / Gamepad Global Right-Stick Virtual Mouse Cursor Overlay (topmost layer)
	_vcursor_overlay = VirtualCursorOverlay.new()
	_vcursor_overlay.should_drive_cb = _should_rstick_drive_mouse
	_vcursor_overlay.is_modal_open_cb = func() -> bool:
		return _is_global_modal_open() or _is_scene_modal_open()
	_vcursor_overlay.capture_dpad_cb = _should_capture_dpad_in_modal
	_vcursor_overlay.is_blocked_cb = func() -> bool:
		return warp_transit_overlay != null and bool(warp_transit_overlay.get("active"))
	add_child(_vcursor_overlay)
	_refresh_quickbar_device_labels()
	btn_help_close.pressed.connect(func() -> void: help_layer.visible = false)
	btn_launch.pressed.connect(_on_launch_pressed)
	btn_mode.pressed.connect(_on_mode_pressed)
	btn_save.pressed.connect(_on_save_pressed)
	btn_reset.pressed.connect(_on_reset_pressed)
	btn_save_exit.pressed.connect(_on_save_and_exit_pressed)
	btn_rename_confirm.pressed.connect(_on_rename_confirm)
	btn_rename_cancel.pressed.connect(_close_rename_overlay)
	btn_rename_scope.pressed.connect(_on_rename_scope_toggled)
	profile_select.item_selected.connect(_on_profile_slot_selected)
	btn_load_slot.pressed.connect(_on_load_slot_pressed)
	rename_edit.text_submitted.connect(func(_t: String) -> void: _on_rename_confirm())
	btn_connect.pressed.connect(_on_connect_server_pressed)
	server_edit.text_submitted.connect(func(_t: String) -> void: _on_connect_server_pressed())
	# Handheld / Gamepad 1-click Server Preset cycler (LAN -> TAILSCALE -> LOCAL) so no keyboard typing is needed!
	btn_server_preset = Button.new()
	btn_server_preset.text = "PRESET"
	btn_server_preset.tooltip_text = "Cycle quick server presets (LAN / Tailscale / Local)"
	TerminalUI.style_pill_button(btn_server_preset, TerminalUI.ACCENT_VIOLET)
	btn_server_preset.pressed.connect(_on_cycle_server_preset)
	btn_connect.get_parent().add_child(btn_server_preset)
	btn_connect.get_parent().move_child(btn_server_preset, btn_connect.get_index())
	callsign_edit.text_submitted.connect(func(_t: String) -> void: _on_launch_pressed())
	callsign_edit.text_changed.connect(func(_t: String) -> void: _refresh_profile_ui())
	NetworkClient.connection_changed.connect(func(_on: bool) -> void: _refresh_profile_ui())
	NetworkClient.ws_connection_changed.connect(func(_ws: bool) -> void: _refresh_profile_ui())

	callsign_edit.text = UniverseState.player_name
	server_edit.text = NetworkClient.server_url
	_build_audio_mixer_controls()
	_populate_saved_profiles()
	_refresh_profile_ui()

	if DisplayServer.get_name() == "headless":
		# Auto-launch directly in headless test runs
		profile_layer.visible = false
		quick_bar_layer.visible = false
		launched_once = true
		_show_solar_system()
	else:
		profile_layer.visible = true
		quick_bar_layer.visible = false
		if InputBindings.is_handheld():
			# Handheld-first: never trap focus inside Callsign LineEdit (which blocks [A] launch & virtual cursor!)
			btn_launch.focus_mode = Control.FOCUS_ALL
			btn_launch.grab_focus()
		else:
			callsign_edit.grab_focus()


func _on_cycle_server_preset() -> void:
	_server_preset_idx = (_server_preset_idx + 1) % HANDHELD_SERVER_PRESETS.size()
	var preset: Dictionary = HANDHELD_SERVER_PRESETS[_server_preset_idx]
	server_edit.text = String(preset.get("url", ClientSettings.DEFAULT_SERVER_URL))
	if btn_server_preset != null:
		btn_server_preset.text = String(preset.get("label", "PRESET"))
	SynthAudio.play("ui_click")
	_on_connect_server_pressed()


func _toggle_profile_menu() -> void:
	if not launched_once:
		return
	profile_layer.visible = not profile_layer.visible
	if profile_layer.visible:
		callsign_edit.text = UniverseState.player_name
		server_edit.text = NetworkClient.server_url
		_populate_saved_profiles()
		_refresh_profile_ui()


func _toggle_crt_overlay() -> void:
	NetworkClient.set_crt_enabled(not NetworkClient.crt_enabled)
	_apply_crt_visuals()
	SynthAudio.play("ui_click")
	UniverseState.notify("RETRO CRT SCANLINES: %s" % ("ON" if NetworkClient.crt_enabled else "OFF"))


func _apply_crt_visuals() -> void:
	var on := NetworkClient.crt_enabled
	crt_layer.visible = on
	btn_quick_crt.text = "CRT:ON" if on else "CRT"
	TerminalUI.style_pill_button(btn_quick_crt, TerminalUI.ACCENT_GREEN if on else TerminalUI.BORDER_MUTED, on)


func _toggle_sfx_muted() -> void:
	var next_muted := not NetworkClient.audio_muted
	NetworkClient.set_audio_muted(next_muted)
	SynthAudio.set_muted(next_muted)
	_apply_sfx_visuals()
	if not next_muted:
		SynthAudio.play("ui_confirm")
	UniverseState.notify("SYNTH AUDIO: %s" % ("MUTED" if next_muted else "ON"))


func _apply_sfx_visuals() -> void:
	var on := not NetworkClient.audio_muted
	btn_quick_sfx.text = "SFX" if on else "MUTE"
	TerminalUI.style_pill_button(btn_quick_sfx, TerminalUI.ACCENT_CYAN if on else TerminalUI.BORDER_MUTED, on)


func _toggle_bgm_muted() -> void:
	var next_muted := not NetworkClient.bgm_muted
	NetworkClient.set_bgm_muted(next_muted)
	SynthAudio.set_bgm_muted(next_muted)
	_apply_bgm_visuals()
	if not NetworkClient.audio_muted:
		SynthAudio.play("ui_click")
	UniverseState.notify("AMBIENT MUSIC (VOID GLIDER): %s" % ("OFF" if next_muted else "ON"))


func _apply_bgm_visuals() -> void:
	var on := not NetworkClient.bgm_muted
	btn_quick_bgm.text = "BGM" if on else "BGM:OFF"
	TerminalUI.style_pill_button(btn_quick_bgm, TerminalUI.ACCENT_VIOLET if on else TerminalUI.BORDER_MUTED, on)


func _build_audio_mixer_controls() -> void:
	if _sfx_vol_slider != null or btn_launch == null:
		return
	var vbox := btn_launch.get_parent()
	if vbox == null:
		return
	var box := VBoxContainer.new()
	box.name = "AudioMixerBox"
	box.add_theme_constant_override("separation", 4)

	var sfx_row := HBoxContainer.new()
	sfx_row.add_theme_constant_override("separation", 8)
	var sfx_t := Label.new()
	sfx_t.text = "SFX VOL"
	sfx_t.custom_minimum_size = Vector2(72.0, 0.0)
	sfx_t.add_theme_font_size_override("font_size", 11)
	sfx_t.add_theme_color_override("font_color", TerminalUI.ACCENT_CYAN)
	sfx_row.add_child(sfx_t)
	_sfx_vol_slider = HSlider.new()
	_sfx_vol_slider.min_value = 0.0
	_sfx_vol_slider.max_value = 100.0
	_sfx_vol_slider.step = 5.0
	_sfx_vol_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_sfx_vol_slider.value = roundf(NetworkClient.sfx_volume * 100.0)
	sfx_row.add_child(_sfx_vol_slider)
	_sfx_vol_label = Label.new()
	_sfx_vol_label.custom_minimum_size = Vector2(38.0, 0.0)
	_sfx_vol_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_sfx_vol_label.add_theme_font_size_override("font_size", 11)
	_sfx_vol_label.text = "%d%%" % int(roundf(_sfx_vol_slider.value))
	sfx_row.add_child(_sfx_vol_label)
	_sfx_vol_slider.value_changed.connect(func(v: float) -> void:
		var f := clampf(v / 100.0, 0.0, 1.0)
		NetworkClient.set_sfx_volume(f)
		SynthAudio.set_sfx_volume(f)
		if _sfx_vol_label != null:
			_sfx_vol_label.text = "%d%%" % int(roundf(v))
		SynthAudio.play("ui_click", -8.0)
	)
	box.add_child(sfx_row)

	var bgm_row := HBoxContainer.new()
	bgm_row.add_theme_constant_override("separation", 8)
	var bgm_t := Label.new()
	bgm_t.text = "BGM VOL"
	bgm_t.custom_minimum_size = Vector2(72.0, 0.0)
	bgm_t.add_theme_font_size_override("font_size", 11)
	bgm_t.add_theme_color_override("font_color", TerminalUI.ACCENT_VIOLET)
	bgm_row.add_child(bgm_t)
	_bgm_vol_slider = HSlider.new()
	_bgm_vol_slider.min_value = 0.0
	_bgm_vol_slider.max_value = 100.0
	_bgm_vol_slider.step = 5.0
	_bgm_vol_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_bgm_vol_slider.value = roundf(NetworkClient.bgm_volume * 100.0)
	bgm_row.add_child(_bgm_vol_slider)
	_bgm_vol_label = Label.new()
	_bgm_vol_label.custom_minimum_size = Vector2(38.0, 0.0)
	_bgm_vol_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_bgm_vol_label.add_theme_font_size_override("font_size", 11)
	_bgm_vol_label.text = "%d%%" % int(roundf(_bgm_vol_slider.value))
	bgm_row.add_child(_bgm_vol_label)
	_bgm_vol_slider.value_changed.connect(func(v: float) -> void:
		var f := clampf(v / 100.0, 0.0, 1.0)
		NetworkClient.set_bgm_volume(f)
		SynthAudio.set_bgm_volume(f)
		if _bgm_vol_label != null:
			_bgm_vol_label.text = "%d%%" % int(roundf(v))
	)
	box.add_child(bgm_row)

	var toggles_row := HBoxContainer.new()
	toggles_row.add_theme_constant_override("separation", 6)

	_btn_unfocus_mute = Button.new()
	_btn_unfocus_mute.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_btn_unfocus_mute.pressed.connect(func() -> void:
		var nxt := not NetworkClient.mute_on_unfocus
		NetworkClient.set_mute_on_unfocus(nxt)
		SynthAudio.set_mute_on_unfocus(nxt)
		_refresh_audio_mixer_ui()
		SynthAudio.play("ui_click")
	)
	toggles_row.add_child(_btn_unfocus_mute)

	_btn_pad_layout = Button.new()
	_btn_pad_layout.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_btn_pad_layout.tooltip_text = "Switch Face Button Layout: Nintendo/Retroid (A=East, B=South) vs Xbox/Steam Deck (A=South, B=East)"
	_btn_pad_layout.pressed.connect(func() -> void:
		var nxt := "xbox" if InputBindings.pad_layout == "nintendo" else "nintendo"
		InputBindings.set_pad_layout(nxt)
		NetworkClient.set_pad_layout(nxt)
		_refresh_audio_mixer_ui()
		SynthAudio.play("ui_click")
		UniverseState.notify("GAMEPAD LAYOUT: %s" % ("NINTENDO / RETROID (A=EAST, B=SOUTH)" if nxt == "nintendo" else "XBOX / STEAM DECK (A=SOUTH, B=EAST)"))
	)
	toggles_row.add_child(_btn_pad_layout)
	box.add_child(toggles_row)

	vbox.add_child(box)
	vbox.move_child(box, btn_launch.get_index())
	_refresh_audio_mixer_ui()


func _refresh_audio_mixer_ui() -> void:
	if _btn_unfocus_mute != null:
		var on := NetworkClient.mute_on_unfocus
		_btn_unfocus_mute.text = "UNFOCUS MUTE: %s" % ("ON" if on else "OFF")
		TerminalUI.style_pill_button(_btn_unfocus_mute, TerminalUI.ACCENT_GREEN if on else TerminalUI.BORDER_MUTED, on)
	if _btn_pad_layout != null:
		var is_nin := InputBindings.pad_layout == "nintendo"
		_btn_pad_layout.text = "PAD: NINTENDO (A=E)" if is_nin else "PAD: XBOX / DECK"
		TerminalUI.style_pill_button(_btn_pad_layout, TerminalUI.ACCENT_AMBER if is_nin else TerminalUI.ACCENT_CYAN, is_nin)


func _toggle_fullscreen() -> void:
	if DisplayServer.get_name() == "headless":
		return
	var win := get_window()
	var is_full: bool = false
	if win != null:
		is_full = (win.mode == Window.MODE_FULLSCREEN or win.mode == Window.MODE_EXCLUSIVE_FULLSCREEN)
	else:
		var ds_mode := DisplayServer.window_get_mode()
		is_full = (ds_mode == DisplayServer.WINDOW_MODE_FULLSCREEN or ds_mode == DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN)
	NetworkClient.set_fullscreen_enabled(not is_full)
	_apply_fullscreen_state(true)
	if not NetworkClient.audio_muted:
		SynthAudio.play("ui_click")


func _apply_fullscreen_state(announce: bool) -> void:
	var on := NetworkClient.fullscreen_enabled
	var blocked_by_embed := false
	if DisplayServer.get_name() != "headless":
		var win := get_window()
		if win != null:
			win.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
			win.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
			var target_mode := Window.MODE_FULLSCREEN if on else Window.MODE_WINDOWED
			if win.mode != target_mode:
				win.mode = target_mode
			if on and win.mode != Window.MODE_FULLSCREEN and win.mode != Window.MODE_EXCLUSIVE_FULLSCREEN:
				DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
				if DisplayServer.window_get_mode() != DisplayServer.WINDOW_MODE_FULLSCREEN:
					blocked_by_embed = true
	btn_quick_full.text = "WIN" if (on and not blocked_by_embed) else "FULL"
	btn_quick_full.tooltip_text = "Toggle Fullscreen [F11 / Alt+Enter]"
	TerminalUI.style_pill_button(btn_quick_full, TerminalUI.ACCENT_GREEN if (on and not blocked_by_embed) else TerminalUI.BORDER_MUTED, on and not blocked_by_embed)
	if announce:
		if blocked_by_embed:
			UniverseState.notify("GODOT EMBEDDED GAME TAB BLOCKS FULLSCREEN — CLICK 'MAKE FLOATING' IN GAME TAB MENU!")
		else:
			var scr_sz := DisplayServer.window_get_size()
			UniverseState.notify("DISPLAY: %s (%dx%d) [F11]" % ["FULLSCREEN" if on else "WINDOWED", scr_sz.x, scr_sz.y])


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST and launched_once and UniverseState.profile_configured:
		_sync_active_scene_before_save()
		UniverseState.save_profile(false)


func _sync_active_scene_before_save() -> void:
	if active_scene != null and is_instance_valid(active_scene):
		if active_scene.has_method("sync_orbital_state_to_universe"):
			UniverseState.saved_scene_mode = "solar"
			UniverseState.saved_astronaut_valid = false
			active_scene.call("sync_orbital_state_to_universe")
		elif active_scene.has_method("sync_location_state_to_universe"):
			active_scene.call("sync_location_state_to_universe")


func _on_quick_save_pressed() -> void:
	_sync_active_scene_before_save()
	_apply_callsign_from_input()
	UniverseState.profile_configured = true
	UniverseState.save_profile(true)
	SynthAudio.play("ui_confirm")
	UniverseState.notify("PROFILE SAVED FOR %s" % UniverseState.player_name.to_upper())


func _on_save_and_exit_pressed() -> void:
	_sync_active_scene_before_save()
	_apply_callsign_from_input()
	UniverseState.profile_configured = true
	UniverseState.save_profile(true)
	get_tree().quit()


func _is_global_modal_open() -> bool:
	return (
		profile_layer.visible
		or help_layer.visible
		or rename_layer.visible
		or (_cargo_charter_modal != null and bool(_cargo_charter_modal.modal_open))
	)


func _should_capture_dpad_in_modal() -> bool:
	if _is_global_modal_open():
		return true
	if active_scene == null or not is_instance_valid(active_scene):
		return false
	var sname := String(active_scene.name)
	if sname == "SolarSystem":
		# Centered modals capture D-Pad for scrolling; landing_picker & bare station_panel keep D-Pad for LZ cycle / station zoom
		return (
			bool(active_scene.get("hangar_open"))
			or bool(active_scene.get("trade_panel_open"))
			or bool(active_scene.get("logistics_panel_open"))
			or bool(active_scene.get("ship_selector_open"))
			or bool(active_scene.get("capship_panel_open"))
			or bool(active_scene.get("security_panel_open"))
		)
	if sname == "PlanetSurface":
		return bool(active_scene.get("ground_fab_panel_open"))
	if sname == "StationInterior":
		return bool(active_scene.get("room_modal_open"))
	return false


func _process(_delta: float) -> void:
	InputBindings.global_modal_open = _is_global_modal_open()
	if InputBindings.device_change_seq != _last_dev_seq:
		_last_dev_seq = InputBindings.device_change_seq
		_refresh_quickbar_device_labels()
		_refresh_profile_ui()
		_refresh_audio_mixer_ui()


func _should_rstick_drive_mouse() -> bool:
	if profile_layer.visible or help_layer.visible or rename_layer.visible or (_cargo_charter_modal != null and bool(_cargo_charter_modal.modal_open)):
		return true
	if active_scene == null or not is_instance_valid(active_scene):
		return true
	if active_scene.has_method("should_rstick_drive_mouse"):
		return bool(active_scene.call("should_rstick_drive_mouse"))
	var sname := String(active_scene.name)
	if sname == "PlanetSurface":
		return bool(active_scene.get("continent_map_open")) or bool(active_scene.get("surface_build_mode"))
	if sname == "CaveInterior":
		return false
	if sname == "SolarSystem":
		return not (bool(active_scene.get("station_panel_open")) and Input.is_action_pressed("fine_control"))
	return true


func _is_scene_modal_open() -> bool:
	if active_scene == null or not is_instance_valid(active_scene):
		return false
	if active_scene.has_method("is_modal_open"):
		return bool(active_scene.call("is_modal_open"))
	var sname := String(active_scene.name)
	if sname == "SolarSystem":
		return (
			bool(active_scene.get("hangar_open"))
			or bool(active_scene.get("trade_panel_open"))
			or bool(active_scene.get("logistics_panel_open"))
			or bool(active_scene.get("ship_selector_open"))
			or bool(active_scene.get("landing_picker_open"))
			or bool(active_scene.get("capship_panel_open"))
			or bool(active_scene.get("security_panel_open"))
			or bool(active_scene.get("station_panel_open"))
		)
	if sname == "PlanetSurface":
		return bool(active_scene.get("continent_map_open"))
	if sname == "StationInterior":
		return bool(active_scene.get("room_modal_open"))
	return false


func _refresh_quickbar_device_labels() -> void:
	if btn_quick_cargo != null:
		btn_quick_cargo.text = InputBindings.btn("CARGO", "J", "LT+Y")
	if btn_quick_rename != null:
		btn_quick_rename.text = InputBindings.btn("NAME", "N", "")
	if btn_quick_menu != null:
		btn_quick_menu.text = "MENU [≡]" if InputBindings.using_gamepad else "MENU"


func _unhandled_input(event: InputEvent) -> void:
	InputBindings.track_input_device(event)
	if event is InputEventKey and event.pressed and not event.echo:
		var fke := event as InputEventKey
		if fke.keycode == KEY_F11 or ((fke.keycode == KEY_ENTER or fke.keycode == KEY_KP_ENTER) and fke.alt_pressed):
			_toggle_fullscreen()
			get_viewport().set_input_as_handled()
			return
	var ui_typing := get_viewport().gui_get_focus_owner() is LineEdit
	if warp_transit_overlay != null and bool(warp_transit_overlay.get("active")):
		get_viewport().set_input_as_handled()
		return
	if rename_layer.visible:
		if event.is_action_pressed("ui_back"):
			_close_rename_overlay()
		elif event is InputEventKey and event.pressed and not event.echo and (event.keycode == KEY_ENTER or event.keycode == KEY_KP_ENTER):
			_on_rename_confirm()
		get_viewport().set_input_as_handled()
		return
	if help_layer.visible:
		if event.is_action_pressed("ui_back") or event.is_action_pressed("toggle_help"):
			help_layer.visible = false
		get_viewport().set_input_as_handled()
		return
	if _cargo_charter_modal != null and bool(_cargo_charter_modal.modal_open):
		if event.is_action_pressed("ui_back") or event.is_action_pressed("toggle_charter"):
			_cargo_charter_modal.close_modal()
		get_viewport().set_input_as_handled()
		return
	if profile_layer.visible:
		if event.is_action_pressed("profile_menu") and launched_once and not ui_typing:
			_toggle_profile_menu()
		elif event.is_action_pressed("ui_back") and launched_once:
			profile_layer.visible = false
		elif InputBindings.using_gamepad and event.is_action_pressed("interact") and not launched_once and not ui_typing:
			_on_launch_pressed()
		elif event is InputEventKey and event.pressed and not event.echo:
			var pke := event as InputEventKey
			if (pke.keycode == KEY_ENTER or pke.keycode == KEY_KP_ENTER) and not launched_once and not server_edit.has_focus():
				_on_launch_pressed()
		get_viewport().set_input_as_handled()
		return
	if launched_once and not profile_layer.visible and not ui_typing:
		var lt_held := Input.is_action_pressed("fine_control") or Input.get_joy_axis(0, JOY_AXIS_TRIGGER_LEFT) > 0.45
		if event.is_action_pressed("toggle_charter") or (InputBindings.using_gamepad and lt_held and event.is_action_pressed("hangar")):
			if _cargo_charter_modal != null:
				_cargo_charter_modal.toggle_modal("cargo")
				get_viewport().set_input_as_handled()
				return

	if event.is_action_pressed("quick_save") or (event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_S and event.ctrl_pressed and launched_once and not ui_typing):
		_on_quick_save_pressed()
	elif event.is_action_pressed("toggle_help") and launched_once and not profile_layer.visible and not ui_typing:
		_toggle_help_overlay()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("rename_discovery") and launched_once and not profile_layer.visible and not ui_typing:
		_open_rename_overlay()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("profile_menu") and launched_once and not ui_typing:
		_toggle_profile_menu()
	elif event.is_action_pressed("ui_back") and profile_layer.visible and launched_once:
		profile_layer.visible = false
	elif InputBindings.using_gamepad and event.is_action_pressed("interact") and profile_layer.visible and not launched_once and not ui_typing:
		_on_launch_pressed()
		get_viewport().set_input_as_handled()
	elif event is InputEventKey and event.pressed and not event.echo:
		var ke := event as InputEventKey
		if (ke.keycode == KEY_ENTER or ke.keycode == KEY_KP_ENTER) and profile_layer.visible and not launched_once and not server_edit.has_focus():
			_on_launch_pressed()


func _toggle_help_overlay() -> void:
	if not launched_once:
		return
	help_layer.visible = not help_layer.visible
	if not help_layer.visible:
		return
	var pad := InputBindings.using_gamepad
	var scene_name: String = String(active_scene.name) if (active_scene != null and is_instance_valid(active_scene)) else "SolarSystem"
	match scene_name:
		"PlanetSurface":
			help_title.text = "PLANET SURFACE — STEAM DECK CONTROLS" if pad else "PLANET SURFACE — QUICK REFERENCE  [?]"
			if pad:
				help_body.text = (
					"STEAM DECK / CONTROLLER — ON FOOT & SKIFF (ZERO RB REQUIRED!)\n"
					+ "  [L-Stick]         Walk or pilot Surface Hover-Skiff across Continent\n"
					+ "  [R-Stick]         Twin-Stick Aim (or Mouse Cursor in Menus / Map / Build)\n"
					+ "  [RT]              Fire Pulse Blaster / Arc Scatter\n"
					+ "  [D-Pad Right]     Switch Weapon (Pulse Blaster ↔ Arc Scatter)\n"
					+ "  [L3]              Deploy / Stow Surface Hover-Skiff (2.7× speed!)\n"
					+ "  [LB]              Bio-Scan Sonar Pulse (+25 Cr new species)\n"
					+ "  [X]               Mine Outcrop or Drill Through Rock Walls!\n"
					+ "  [A]               Launch / Enter Cave / Collect / Salvage Wreck / Click UI\n"
					+ "  [View]            Open Full Planetary Fog-of-War Map\n\n"
					+ "OUTPOST & WILD FOB BUILD MODE\n"
					+ "  [Y]               Toggle Colony & Wild FOB Build Mode\n"
					+ "  [D-Pad L/R]       Pick Module (incl. Wild FOB & Survey Beacon!)\n"
					+ "  [A] Place  •  [R3] Salvage  •  [B] Back  •  [Menu] Profile / Save"
				)
			else:
				help_body.text = (
					"MOVEMENT & COMBAT\n"
					+ "  [W/A/S/D]               Walk or pilot Surface Hover-Skiff across Continent\n"
					+ "  [V]                     Deploy / Stow Surface Hover-Skiff (2.7× speed)\n"
					+ "  [M]                     Open Full Planetary Fog-of-War Map\n"
					+ "  [LMB] / [Space]         Fire Pulse Blaster / Arc Scatter\n"
					+ "  [Q]                     Switch Weapon  •  [R] Bio-Scan Sonar (+25 Cr)\n"
					+ "  [F]                     Mine Outcrop or Drill Through Rock Walls!\n"
					+ "  [E]                     Launch / Enter Cave / Collect / Scan Relic or Wreck Lair\n\n"
					+ "OUTPOST & WILD FOB BUILD MODE\n"
					+ "  [B]                     Toggle Colony & Wild FOB Build Mode\n"
					+ "  [1-9]                   Pick Module ([8] Wild FOB • [9] Survey Beacon) • [X] Salvage\n"
					+ "  [F2] Save  •  [P] Pilot Profile & Server"
				)
		"CaveInterior":
			help_title.text = "SEISMIC CAVERN — STEAM DECK CONTROLS" if pad else "SEISMIC CAVERN — QUICK REFERENCE  [?]"
			if pad:
				help_body.text = (
					"STEAM DECK / CONTROLLER — CAVERN EXPLORATION\n"
					+ "  [L-Stick]         Explore multi-chamber tunnels\n"
					+ "  [R-Stick]         Twin-Stick Aim Blaster / Scatter\n"
					+ "  [RT]              Fire Weapon  •  [D-Pad Right] Switch Weapon\n"
					+ "  [X]               Mine glowing ore veins or Drill Through Rock Walls!\n"
					+ "  [LB]              Bio-Scan Sonar  •  [A] Scan Ruin Cache / Exit Shaft\n"
					+ "  [B]               Exit Cave when near shaft  •  [Menu] Profile / Save"
				)
			else:
				help_body.text = (
					"CAVERN EXPLORATION & COMBAT\n"
					+ "  [W/A/S/D]               Explore multi-chamber tunnels\n"
					+ "  [F]                     Mine glowing ore veins or Drill Through Rock Walls!\n"
					+ "  [LMB] / [Space]         Fire Blaster / Arc Scatter\n"
					+ "  [Q]                     Switch Weapon  •  [R] Bio-Scan Sonar\n"
					+ "  [E]                     Scan Ancient Ruin Cache / Exit at Entry Shaft\n\n"
					+ "TIPS\n"
					+ "  • Suit Shield auto-recharges out of combat; zero item loss on Med-Evac!\n"
					+ "  • Caves regenerate across the live universe every Seismic Cycle."
				)
		"GalaxyMap":
			help_title.text = "GALAXY CHART — STEAM DECK CONTROLS" if pad else "GALAXY CHART — QUICK REFERENCE  [?]"
			if pad:
				help_body.text = (
					"STEAM DECK / CONTROLLER — GALAXY NAVIGATION\n"
					+ "  [L-Stick]         Pan infinite starfield (auto-snaps center star)\n"
					+ "  [R-Stick]         Move Virtual Mouse Cursor ([A] clicks stars & panels!)\n"
					+ "  [A]               Hyper-Warp / Jump Gate to selected system\n"
					+ "  [Y]               Toggle Sector Bookmark\n"
					+ "  [View] / [B]      Return to current solar system\n\n"
					+ "MAP SYMBOLS\n"
					+ "  Green Ring = Discovered   •   Violet Ring = Warp Relay / Jump Gate\n"
					+ "  Magenta Pulse = Crystal Bloom (2x Cave Ore)   •   Cyan Diamond = Carrier"
				)
			else:
				help_body.text = (
					"NAVIGATION\n"
					+ "  [W/A/S/D] / Drag        Pan infinite starfield\n"
					+ "  [Enter] / [Space]       Hyper-Warp / Jump Gate to selected system\n"
					+ "  [B]                     Toggle Sector Bookmark  •  [N] Rename System\n"
					+ "  [M] / [ESC]             Return to current system\n\n"
					+ "MAP SYMBOLS\n"
					+ "  Green Ring = Discovered   •   Violet Ring = Warp Relay / Jump Gate\n"
					+ "  Magenta Pulse = Crystal Bloom (2x Cave Ore)   •   Cyan Diamond = Carrier"
				)
		_:
			help_title.text = "ORBITAL FLIGHT — STEAM DECK CONTROLS" if pad else "ORBITAL FLIGHT — QUICK REFERENCE  [?]"
			if pad:
				help_body.text = (
					"STEAM DECK / CONTROLLER FLIGHT (ZERO RB REQUIRED!)\n"
					+ "  [L-Stick]              Thrust Up/Down • Rotate Left/Right\n"
					+ "  [Hold LT + L-Stick]    Precision RCS Mode + LATERAL STRAFE Left/Right!\n"
					+ "  [R-Stick]              Virtual Mouse Cursor (point & [A] click any UI / Planet!)\n"
					+ "  [Hold LT + R-Stick]    Pan Station Map while Docked\n"
					+ "  [D-Pad U/D] Zoom  •  [D-Pad L/R] Cycle Nav Target / Build Module\n"
					+ "  [A] Dock/Land/Click  •  [B] Retro SAS / Undock / Back\n"
					+ "  [X] Mine Asteroid (or Fire Ship Weapon!)  •  [Y] Hangar / Build Mode\n"
					+ "  [RT] Blink Warp  •  [LB] Supercruise  •  [L3] Auto-Path / Recenter\n"
					+ "  [R3] Orbit/Lagrange Lock (or Salvage in Build Mode!)\n"
					+ "  [View] Galaxy Map  •  [Menu] Pilot Profile & Server"
				)
			else:
				help_body.text = (
					"KEYBOARD & MOUSE\n"
					+ "  [W/S] Thrust/Rev • [A/D] Strafe L/R • [Q/E] Rotate L/R • [Shift] Fine\n"
					+ "  [R] Retrograde SAS  •  [RMB/Space] Blink Warp  •  [V] Supercruise\n"
					+ "  [Click + G] Auto-Path  •  [O] Orbit/Lagrange  •  [F] Dock/Land/Mine\n"
					+ "  [TAB] Switch Weapon (Laser/Railgun/Missile) • [X] Fire • [T] Tow-Cable\n"
					+ "  [H] Hangar  •  [M] Galaxy  •  [B] Beacon  •  [L] Lagrange  •  [N] Rename\n"
					+ "  [F2] Save  •  [P] Pilot Profile & Server  •  [F11] Fullscreen"
				)


func _on_connect_server_pressed() -> void:
	var applied := NetworkClient.set_server_url(server_edit.text, true)
	server_edit.text = applied
	_refresh_profile_ui()
	UniverseState.notify("CONNECTING TO SERVER: %s" % applied)


func _open_rename_overlay() -> void:
	_rename_gx = UniverseState.current_gx
	_rename_gy = UniverseState.current_gy
	_rename_body_index = -1
	_rename_alt_body_index = -1

	if active_scene != null and is_instance_valid(active_scene):
		if active_scene.name == "SolarSystem":
			if String(active_scene.get("nav_target_type")) == "body":
				var bi := int(active_scene.get("nav_target_index"))
				var bodies_arr: Array = UniverseState.current_system_data.get("bodies", [])
				if bi >= 0 and bi < bodies_arr.size():
					_rename_body_index = bi
					_rename_alt_body_index = bi
		elif active_scene.name == "PlanetSurface" or active_scene.name == "CaveInterior":
			var bi := UniverseState.landed_body_index
			var bodies_arr: Array = UniverseState.current_system_data.get("bodies", [])
			if bi > 0 and bi < bodies_arr.size():
				_rename_body_index = bi
				_rename_alt_body_index = bi
		elif active_scene.name == "GalaxyMap":
			_rename_gx = int(active_scene.get("selected_gx"))
			_rename_gy = int(active_scene.get("selected_gy"))
			_rename_body_index = -1

	_refresh_rename_dialog_ui()
	rename_layer.visible = true
	rename_edit.grab_focus()
	rename_edit.select_all()


func _on_rename_scope_toggled() -> void:
	if _rename_alt_body_index < 0:
		return
	if _rename_body_index < 0:
		_rename_body_index = _rename_alt_body_index
	else:
		_rename_body_index = -1
	_refresh_rename_dialog_ui()
	rename_edit.grab_focus()
	rename_edit.select_all()


func _refresh_rename_dialog_ui() -> void:
	var bodies_arr: Array = UniverseState.current_system_data.get("bodies", [])
	var sum := UniverseGenerator.get_star_summary(UniverseState.universe_seed, _rename_gx, _rename_gy)
	var sys_name := UniverseState.get_system_display_name(_rename_gx, _rename_gy, String(sum["name"]))
	var current_name := sys_name
	var target_kind := "STAR SYSTEM (%d, %d)" % [_rename_gx, _rename_gy]
	if _rename_body_index >= 0 and _rename_body_index < bodies_arr.size():
		current_name = String(bodies_arr[_rename_body_index]["name"])
		target_kind = "STAR" if _rename_body_index == 0 else ("MOON" if int(bodies_arr[_rename_body_index].get("parent_index", 0)) > 0 else "PLANET")

	if _rename_alt_body_index >= 0 and _rename_alt_body_index < bodies_arr.size():
		btn_rename_scope.visible = true
		if _rename_body_index >= 0:
			btn_rename_scope.text = "SWITCH TO RENAME STAR SYSTEM (%s)" % sys_name.to_upper()
		else:
			btn_rename_scope.text = "SWITCH TO RENAME BODY (%s)" % String(bodies_arr[_rename_alt_body_index]["name"]).to_upper()
	else:
		btn_rename_scope.visible = false

	# Check discoverer ownership clearly upfront so blocked renames are never mysterious!
	var key := UniverseState.sector_key(_rename_gx, _rename_gy)
	var disc_by = null
	if UniverseState.universe_summary.has(key) and UniverseState.universe_summary[key].get("discovered_by", null) != null:
		disc_by = UniverseState.universe_summary[key]["discovered_by"]
	elif UniverseState.system_deltas.has(key):
		disc_by = UniverseState.system_deltas[key].get("discovered_by", null)

	var owner_note := "Leave blank to restore procedural name."
	var blocked := false
	if disc_by != null and String(disc_by) != "" and String(disc_by).to_lower() != UniverseState.player_name.to_lower():
		owner_note = "LOCKED TO DISCOVERER %s (switch to that pilot in [P] to rename)" % String(disc_by).to_upper()
		blocked = true
	elif disc_by != null and String(disc_by) != "":
		owner_note = "Discovered by %s • Leave blank to restore procedural name" % String(disc_by)
	else:
		owner_note = "Unclaimed sector — renaming also claims First Discovery!"

	rename_title.text = "RENAME %s" % target_kind
	rename_hint.text = "Current: %s\n%s" % [current_name, owner_note]
	rename_hint.add_theme_color_override("font_color", Color(1.0, 0.72, 0.28) if blocked else Color(0.76, 0.88, 0.98))
	btn_rename_confirm.disabled = blocked
	rename_edit.text = current_name


func _close_rename_overlay() -> void:
	rename_layer.visible = false


func _on_rename_confirm() -> void:
	var entered := rename_edit.text.strip_edges().left(28)
	rename_layer.visible = false
	NetworkClient.rename_discovery(_rename_gx, _rename_gy, _rename_body_index, entered, func(ok: bool, err_msg: String) -> void:
		if ok:
			SynthAudio.play("ui_confirm")
			if entered == "":
				UniverseState.notify("RESTORED PROCEDURAL NAME!")
			else:
				UniverseState.notify("RENAMED TO: %s (SYNCED TO LIVE UNIVERSE!)" % entered.to_upper())
		else:
			SynthAudio.play("ui_error")
			UniverseState.notify("RENAME BLOCKED: %s" % err_msg.to_upper())
	)


func _populate_saved_profiles() -> void:
	_saved_profiles_cache = UniverseState.list_saved_profiles()
	profile_select.clear()
	var active_slug := UniverseState.callsign_to_slug(UniverseState.player_name)
	var select_idx := 0
	for i in range(_saved_profiles_cache.size()):
		var p: Dictionary = _saved_profiles_cache[i]
		var tag := " [ACTIVE]" if String(p["slug"]) == active_slug else ""
		var lbl := "%s%s  •  (%d,%d)  •  %d Ore" % [String(p["callsign"]), tag, int(p["gx"]), int(p["gy"]), int(p["ore"])]
		profile_select.add_item(lbl, i)
		if String(p["slug"]) == active_slug:
			select_idx = i
	if _saved_profiles_cache.is_empty():
		profile_select.add_item("(No saved profiles yet)", 0)
		btn_load_slot.disabled = true
	else:
		profile_select.select(select_idx)
		btn_load_slot.disabled = false


func _on_profile_slot_selected(idx: int) -> void:
	if idx < 0 or idx >= _saved_profiles_cache.size():
		return
	var chosen := String(_saved_profiles_cache[idx]["callsign"])
	callsign_edit.text = chosen
	_refresh_profile_ui()


func _on_load_slot_pressed() -> void:
	var entered := callsign_edit.text.strip_edges().left(24)
	if entered == "" and profile_select.selected >= 0 and profile_select.selected < _saved_profiles_cache.size():
		entered = String(_saved_profiles_cache[profile_select.selected]["callsign"])
	if entered == "":
		return
	_sync_active_scene_before_save()
	var loaded_existing := UniverseState.switch_or_create_profile(entered)
	UniverseState.profile_configured = true
	UniverseState.pending_session_spawn = true
	UniverseState.pending_hyper_warp = false
	UniverseState.save_profile(true)
	_populate_saved_profiles()
	_refresh_profile_ui()
	profile_layer.visible = false
	quick_bar_layer.visible = true
	launched_once = true
	_launch_to_saved_scene()
	if loaded_existing:
		UniverseState.notify("SWITCHED TO SAVED PILOT: %s" % UniverseState.player_name.to_upper())
	else:
		UniverseState.notify("CREATED NEW PILOT SLOT: %s" % UniverseState.player_name.to_upper())


func _apply_callsign_from_input() -> void:
	var cleaned := callsign_edit.text.strip_edges().left(24)
	if cleaned != "":
		UniverseState.player_name = cleaned


func _refresh_profile_ui() -> void:
	var entered := callsign_edit.text.strip_edges().left(24)
	var display_name := entered if entered != "" else UniverseState.player_name
	var slug_matches_current := UniverseState.callsign_to_slug(display_name) == UniverseState.callsign_to_slug(UniverseState.player_name)

	var srv_status := "ONLINE (WS)" if NetworkClient.ws_connected else ("ONLINE (HTTP)" if NetworkClient.is_online else "OFFLINE")
	var launch_k := InputBindings.hint("ENTER", "A")
	if not slug_matches_current:
		var slot_exists := UniverseState.has_profile_for_callsign(display_name)
		var slot_msg := "EXISTING PILOT SLOT FOUND — CLICK LOAD/SWITCH TO BOARD %s" % display_name.to_upper() if slot_exists else "NEW CALLSIGN — CREATES A SEPARATE SAVE SLOT (KEEPS %s SAFE!)" % UniverseState.player_name.to_upper()
		summary_label.text = (
			"%s\n" % slot_msg
			+ "SAVE FILE: user://profiles/%s.json  |  SERVER: %s\n" % [UniverseState.callsign_to_slug(display_name), srv_status]
			+ "Each callsign keeps its own Citadel, vault, fuel, and upgrades so multiple pilots never overwrite each other.\n"
			+ "Pick any saved pilot above or press [%s] to switch cleanly." % launch_k
		)
		btn_launch.text = ("SWITCH TO %s [%s]" if slot_exists else "CREATE NEW PILOT %s [%s]") % [display_name.to_upper(), launch_k]
		btn_mode.text = "MODE: SANDBOX (ALL SHIPS UNLOCKED)" if UniverseState.sandbox_mode else "MODE: PROGRESSION (CRAFT TO UNLOCK)"
		return

	var spec := UniverseState.get_ship_spec()
	var sys_name := String(UniverseState.current_system_data.get("name", "Origin Sector"))
	var save_txt := "SAVED PROFILE LOADED" if UniverseState.has_existing_save else "NEW PILOT PROFILE"
	var footer_hint := "[MENU] Profile | [R-Stick + A] Click UI" if InputBindings.using_gamepad else "[P] Profile | [F2] Quick-Save"
	summary_label.text = (
		"%s  |  ID: %s  |  SERVER: %s\n" % [save_txt, UniverseState.player_id, srv_status]
		+ "SECTOR (%d, %d) — %s\n" % [UniverseState.current_gx, UniverseState.current_gy, sys_name]
		+ "SHIP: %s  |  HEAD T%d  |  RAMSCOOP T%d\n" % [String(spec["name"]).to_upper(), UniverseState.mining_head_tier, UniverseState.ramscoop_tier]
		+ "HOLD+VAULT: Fe:%d  Ti:%d  Cry:%d\n" % [
			UniverseState.get_combined_ore("iron"),
			UniverseState.get_combined_ore("titanium"),
			UniverseState.get_combined_ore("crystal"),
		]
		+ "Each callsign saves to its own slot | %s" % footer_hint
	)
	btn_launch.text = ("RESUME FLIGHT [%s]" % launch_k) if launched_once else ("LAUNCH AS %s [%s]" % [display_name.to_upper(), launch_k])
	btn_mode.text = "MODE: SANDBOX (ALL SHIPS UNLOCKED)" if UniverseState.sandbox_mode else "MODE: PROGRESSION (CRAFT TO UNLOCK)"


func _on_launch_pressed() -> void:
	var entered_srv := NetworkClient.normalize_server_url(server_edit.text)
	if entered_srv != NetworkClient.server_url:
		NetworkClient.set_server_url(entered_srv, true)
	var entered := callsign_edit.text.strip_edges().left(24)
	if not launched_once:
		if entered != "":
			UniverseState.switch_or_create_profile(entered)
		UniverseState.profile_configured = true
		UniverseState.pending_session_spawn = true
		UniverseState.pending_hyper_warp = false
		UniverseState.save_profile(true)
		profile_layer.visible = false
		quick_bar_layer.visible = true
		if _cargo_charter_modal != null:
			_cargo_charter_modal.set_pin_visible(true)
			_cargo_charter_modal.refresh_all()
		launched_once = true
		_launch_to_saved_scene()
	else:
		var slug_diff := entered != "" and UniverseState.callsign_to_slug(entered) != UniverseState.callsign_to_slug(UniverseState.player_name)
		if slug_diff:
			_on_load_slot_pressed()
			return
		_sync_active_scene_before_save()
		_apply_callsign_from_input()
		UniverseState.profile_configured = true
		UniverseState.save_profile(true)
		_populate_saved_profiles()
		profile_layer.visible = false
		quick_bar_layer.visible = true
		NetworkClient.send_presence(UniverseState.current_gx, UniverseState.current_gy, NetworkClient.current_scene_state)
		UniverseState.notify("PROFILE SAVED: %s" % UniverseState.player_name.to_upper())


func _on_mode_pressed() -> void:
	if not UniverseState.sandbox_mode and UniverseState.profile_configured:
		SynthAudio.play("ui_error", -6.0)
		UniverseState.notify("PROGRESSION PROFILE LOCKED — USE RESET OR A NEW CALLSIGN FOR SANDBOX MODE!")
		return
	UniverseState.sandbox_mode = not UniverseState.sandbox_mode
	UniverseState.save_profile(true)
	_populate_saved_profiles()
	_refresh_profile_ui()


func _on_save_pressed() -> void:
	_sync_active_scene_before_save()
	_apply_callsign_from_input()
	UniverseState.profile_configured = true
	UniverseState.save_profile(true)
	_populate_saved_profiles()
	_refresh_profile_ui()
	UniverseState.notify("PROFILE SAVED FOR %s" % UniverseState.player_name.to_upper())


func _on_reset_pressed() -> void:
	_apply_callsign_from_input()
	UniverseState.reset_profile(UniverseState.player_name)
	_populate_saved_profiles()
	_refresh_profile_ui()
	if launched_once:
		profile_layer.visible = false
		UniverseState.pending_session_spawn = true
		UniverseState.pending_hyper_warp = false
		_show_solar_system()
	UniverseState.notify("FRESH PILOT STARTED: %s" % UniverseState.player_name.to_upper())


func _swap_scene(new_scene: Node, next_mode: String = "") -> void:
	SynthAudio.stop_loops()
	_sync_active_scene_before_save()
	if next_mode != "" and next_mode != "galaxy":
		UniverseState.saved_scene_mode = next_mode
	if UniverseState.profile_configured:
		UniverseState.save_profile(true)
	if active_scene != null and is_instance_valid(active_scene):
		active_scene.queue_free()
	active_scene = new_scene
	add_child(active_scene)
	if _cargo_charter_modal != null:
		var in_warp: bool = warp_transit_overlay != null and bool(warp_transit_overlay.get("active"))
		if next_mode == "galaxy":
			_cargo_charter_modal.set_pin_visible(false)
		elif next_mode == "surface" or next_mode == "cave" or next_mode == "station_interior":
			_cargo_charter_modal.set_pin_top_offset(186.0)
			if launched_once and not in_warp and not profile_layer.visible:
				_cargo_charter_modal.set_pin_visible(true)
		elif next_mode == "solar":
			_cargo_charter_modal.set_pin_top_offset(86.0)
			if launched_once and not in_warp and not profile_layer.visible:
				_cargo_charter_modal.set_pin_visible(true)


func _launch_to_saved_scene() -> void:
	var mode := UniverseState.saved_scene_mode
	var bodies: Array = UniverseState.current_system_data.get("bodies", [])
	var bi := UniverseState.landed_body_index
	if mode == "surface" and bi > 0 and bi < bodies.size():
		UniverseState.pending_session_spawn = false
		UniverseState.restore_surface_saved_pos = UniverseState.saved_astronaut_valid
		_show_planet_surface(bi, false)
		return
	if mode == "cave" and bi > 0 and bi < bodies.size():
		UniverseState.pending_session_spawn = false
		UniverseState.restore_cave_saved_pos = UniverseState.saved_astronaut_valid
		_show_cave(bi)
		return
	if mode == "station_interior" and UniverseState.saved_station_id != "":
		var stn := UniverseState.get_station_by_id(UniverseState.current_gx, UniverseState.current_gy, UniverseState.saved_station_id)
		if not stn.is_empty():
			UniverseState.pending_session_spawn = false
			_show_station_interior(UniverseState.saved_station_id, UniverseState.saved_station_module_id)
			return
	UniverseState.saved_scene_mode = "solar"
	_show_solar_system()


func _show_solar_system() -> void:
	var solar := SOLAR_SCENE.instantiate()
	solar.open_galaxy_map.connect(_show_galaxy_map)
	solar.land_on_body.connect(_show_planet_surface)
	solar.enter_station_interior.connect(_show_station_interior)
	_swap_scene(solar, "solar")


func _show_station_interior(station_id: String, module_id: String) -> void:
	UniverseState.boarded_station_id = station_id
	UniverseState.boarded_station_module_id = module_id
	UniverseState.saved_station_id = station_id
	UniverseState.saved_station_module_id = module_id
	if station_id.begins_with("capship_") and station_id != UniverseState.get_capship_station_id():
		NetworkClient.fetch_capship_state(station_id.substr(8))
	var stn_int := STATION_INTERIOR_SCENE.instantiate()
	stn_int.return_to_ship.connect(func(ret_sid: String, ret_mid: String, boarded_cls: String = "", is_flyout: bool = false) -> void:
		if ret_sid.begins_with("capship_"):
			UniverseState.return_docked_station_id = ""
			UniverseState.return_docked_module_id = ""
			UniverseState.return_hangar_flyout = false
		else:
			var prev_cls := UniverseState.active_ship_class
			var target_cls := boarded_cls if (boarded_cls != "" and GameCatalog.SHIPS.has(boarded_cls)) else prev_cls
			if target_cls != prev_cls:
				var st_obj := UniverseState.get_station_by_id(UniverseState.current_gx, UniverseState.current_gy, ret_sid)
				var st_name := String(st_obj.get("name", "Space Station"))
				if prev_cls == "carrier":
					# Leave Citadel physically moored at its Berth while launching a Station-bay ship!
					UniverseState.carrier_deployed = true
					UniverseState.carrier_gx = UniverseState.current_gx
					UniverseState.carrier_gy = UniverseState.current_gy
					UniverseState.carrier_berthed_station_id = ret_sid
					UniverseState.carrier_berthed_module_id = module_id
					UniverseState.carrier_initialized = true
				elif prev_cls != "capship":
					# Auto-stow previous shuttle into Station Sub-Deck Storage!
					UniverseState.park_ship_at_station(prev_cls, ret_sid, st_name, UniverseState.current_gx, UniverseState.current_gy, module_id)
				if target_cls == "carrier":
					UniverseState.carrier_deployed = false
					UniverseState.carrier_berthed_station_id = ""
					UniverseState.carrier_berthed_module_id = ""
				UniverseState.set_active_ship_class(target_cls)
				UniverseState.save_profile(true)
			UniverseState.return_docked_station_id = ret_sid
			UniverseState.return_docked_module_id = ret_mid
			UniverseState.return_hangar_flyout = is_flyout
		UniverseState.pending_session_spawn = false
		UniverseState.pending_hyper_warp = false
		_show_solar_system()
	)
	_swap_scene(stn_int, "station_interior")


func _show_galaxy_map() -> void:
	NetworkClient.leave_room()
	var gmap := GALAXY_SCENE.instantiate()
	gmap.close_map.connect(_show_solar_system)
	gmap.jump_to_system.connect(_on_hyper_warp_jump)
	_swap_scene(gmap, "galaxy")


func _on_hyper_warp_jump(gx: int, gy: int) -> void:
	if warp_transit_overlay != null and bool(warp_transit_overlay.get("active")):
		return
	var old_gx := UniverseState.current_gx
	var old_gy := UniverseState.current_gy
	var is_gate_jump := UniverseState.can_free_gate_jump(old_gx, old_gy, gx, gy)
	var dist := Vector2(float(gx - old_gx), float(gy - old_gy)).length()
	var fuel_cost := UniverseState.compute_hyper_warp_fuel_cost(old_gx, old_gy, gx, gy)
	if fuel_cost > 0.0:
		if UniverseState.fuel + 0.05 < fuel_cost:
			SynthAudio.play("ui_error", -6.0)
			UniverseState.notify("INSUFFICIENT FUEL FOR HYPER-WARP (NEED %.0f / HAVE %.0f) — REFUEL OR USE A QUANTUM JUMP GATE!" % [fuel_cost, UniverseState.fuel])
			return
		UniverseState.fuel = maxf(0.0, UniverseState.fuel - fuel_cost)
		UniverseState.save_active_ship_vitals()

	var from_sum := UniverseGenerator.get_star_summary(UniverseState.universe_seed, old_gx, old_gy)
	var to_sum := UniverseGenerator.get_star_summary(UniverseState.universe_seed, gx, gy)
	var from_lbl := UniverseState.get_system_display_name(old_gx, old_gy, String(from_sum.get("name", "Origin")))
	var to_lbl := UniverseState.get_system_display_name(gx, gy, String(to_sum.get("name", "Destination")))
	var dst_gate := UniverseState.find_jump_gate_station(gx, gy)
	if is_gate_jump and not dst_gate.is_empty():
		to_lbl = String(dst_gate.get("name", to_lbl))

	_pending_jump_params = {
		"gx": gx,
		"gy": gy,
		"is_gate_jump": is_gate_jump,
		"gate_station_id": String(dst_gate.get("id", "")) if (is_gate_jump and not dst_gate.is_empty()) else "",
	}
	if quick_bar_layer != null:
		quick_bar_layer.visible = false
	if _cargo_charter_modal != null:
		_cargo_charter_modal.close_modal()
		_cargo_charter_modal.set_pin_visible(false)
	SynthAudio.play("hyper_warp", -5.0)
	if warp_transit_overlay != null:
		if warp_transit_layer != null:
			warp_transit_layer.visible = true
		warp_transit_overlay.call("start_transit", UniverseState.active_ship_class, from_lbl, to_lbl, is_gate_jump, dist)
	else:
		_on_warp_transit_midpoint()
		_on_warp_transit_finished()


func _on_warp_transit_midpoint() -> void:
	if _pending_jump_params.is_empty():
		return
	var gx := int(_pending_jump_params["gx"])
	var gy := int(_pending_jump_params["gy"])
	var gate_sid := String(_pending_jump_params.get("gate_station_id", ""))
	_pending_jump_params.clear()
	UniverseState.load_system(gx, gy)
	UniverseState.pending_gate_arrival_station_id = gate_sid
	UniverseState.saved_orbit_body_index = -1
	UniverseState.saved_ship_valid = false
	UniverseState.pending_hyper_warp = true
	UniverseState.pending_session_spawn = false
	if UniverseState.active_ship_class == "carrier":
		UniverseState.carrier_orbit_body_index = -1
		UniverseState.carrier_orbit_radius = 0.0
		UniverseState.carrier_lagrange_id = ""
		UniverseState.carrier_berthed_station_id = ""
		UniverseState.carrier_berthed_module_id = ""
	elif UniverseState.active_ship_class == "capship":
		UniverseState.capship_gx = gx
		UniverseState.capship_gy = gy
		UniverseState.capship_moored_station_id = ""
		NetworkClient.sync_capship_state()
	_show_solar_system()
	if active_scene != null and active_scene.has_method("hold_warp_arrival_reveal"):
		active_scene.call("hold_warp_arrival_reveal")


func _on_warp_transit_finished() -> void:
	if active_scene != null and is_instance_valid(active_scene) and active_scene.has_method("release_warp_arrival_reveal"):
		active_scene.call("release_warp_arrival_reveal")
	if quick_bar_layer != null and DisplayServer.get_name() != "headless":
		quick_bar_layer.visible = true
		if _cargo_charter_modal != null:
			_cargo_charter_modal.set_pin_visible(true)
			_cargo_charter_modal.refresh_all()
		var qb: Control = quick_bar_layer.get_node_or_null("QuickBar")
		if qb != null:
			qb.modulate.a = 0.0
			var tw := create_tween()
			tw.tween_property(qb, "modulate:a", 1.0, 0.55).set_delay(0.45)


func _show_planet_surface(body_index: int, from_cave: bool = false) -> void:
	UniverseState.landed_body_index = body_index
	UniverseState.saved_orbit_body_index = body_index
	UniverseState.saved_scene_mode = "surface"
	UniverseState.surface_spawn_from_cave = from_cave
	var surf := SURFACE_SCENE.instantiate()
	surf.launch_to_orbit.connect(func() -> void:
		UniverseState.pending_session_spawn = false
		UniverseState.saved_orbit_body_index = body_index
		UniverseState.saved_scene_mode = "solar"
		UniverseState.saved_astronaut_valid = false
		_show_solar_system()
	)
	surf.enter_cave.connect(_show_cave)
	_swap_scene(surf, "surface")


func _show_cave(body_index: int) -> void:
	UniverseState.landed_body_index = body_index
	UniverseState.saved_orbit_body_index = body_index
	UniverseState.saved_scene_mode = "cave"
	var cave := CAVE_SCENE.instantiate()
	cave.exit_cave.connect(func() -> void: _show_planet_surface(body_index, true))
	_swap_scene(cave, "cave")
