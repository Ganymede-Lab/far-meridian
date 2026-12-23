class_name InputBindings
extends RefCounted
## Unified InputMap bootstrapper for Keyboard + Gamepad (and future user://keybindings.json).
## Replaces scattered KEY_* checks so Keyboard, Clickable Contextual Dock, Gamepad,
## and Milestone 6 Touch controls all route through one clean action layer.

const KEYBINDINGS_PATH := "user://keybindings.json"

static var _initialized: bool = false
static var using_gamepad: bool = false
static var device_change_seq: int = 0
static var _synthetic_mouse_active: bool = false
static var global_modal_open: bool = false
static var pad_layout: String = "xbox" # "xbox" (A=South, B=East) or "nintendo" (A=East, B=South — Retroid Pocket 6 / Switch!)

const DEFAULT_KEYS := {
	"move_up": [KEY_W, KEY_UP],
	"move_down": [KEY_S, KEY_DOWN],
	"move_left": [KEY_A, KEY_LEFT],
	"move_right": [KEY_D, KEY_RIGHT],
	"rotate_left": [KEY_Q],
	"rotate_right": [KEY_E],
	"fine_control": [KEY_SHIFT],
	"interact": [KEY_E],
	"mine": [KEY_F],
	"retro_sas": [KEY_R],
	"blink_warp": [KEY_SPACE],
	"toggle_supercruise": [KEY_V],
	"hangar": [KEY_H],
	"orbit_lock": [KEY_O],
	"autopilot": [KEY_G],
	"galaxy_map": [KEY_M],
	"deploy_beacon": [KEY_B],
	"recenter_cam": [KEY_C],
	"toggle_auto_zoom": [KEY_Z],
	"toggle_lagrange": [KEY_L],
	"collect_outpost": [KEY_C],
	"salvage_mode": [KEY_X],
	"rename_discovery": [KEY_N],
	"quick_save": [KEY_F2],
	"profile_menu": [KEY_P],
	"toggle_help": [KEY_F1, KEY_SLASH],
	"zoom_out": [KEY_BRACKETLEFT],
	"zoom_in": [KEY_BRACKETRIGHT],
	"ui_back": [KEY_ESCAPE],
	"weapon_switch": [KEY_Q],
	"cycle_target_prev": [KEY_COMMA],
	"cycle_target_next": [KEY_PERIOD],
	"fire_weapon": [KEY_X],
	"cycle_weapon": [KEY_TAB],
	"tow_cable": [KEY_T],
	"toggle_lightbar": [KEY_K],
	"board_interior": [KEY_I],
	"toggle_charter": [KEY_J],
}

# Zero RB-locked actions! Every RB action has a primary non-RB Steam Deck binding (R3 / D-Pad / LB)
# while keeping RB as an optional secondary alias for controllers with a working right shoulder button.
const DEFAULT_JOY_BUTTONS := {
	"interact": [JOY_BUTTON_A],
	"ui_back": [JOY_BUTTON_B],
	"retro_sas": [JOY_BUTTON_B],
	"mine": [JOY_BUTTON_X],
	"hangar": [JOY_BUTTON_Y],
	"toggle_supercruise": [JOY_BUTTON_LEFT_SHOULDER],
	"orbit_lock": [JOY_BUTTON_RIGHT_STICK, JOY_BUTTON_RIGHT_SHOULDER],
	"weapon_switch": [JOY_BUTTON_DPAD_RIGHT, JOY_BUTTON_RIGHT_SHOULDER],
	"autopilot": [JOY_BUTTON_LEFT_STICK],
	"recenter_cam": [JOY_BUTTON_LEFT_STICK],
	"salvage_mode": [JOY_BUTTON_RIGHT_STICK],
	"galaxy_map": [JOY_BUTTON_BACK],
	"profile_menu": [JOY_BUTTON_START],
	"zoom_in": [JOY_BUTTON_DPAD_UP],
	"zoom_out": [JOY_BUTTON_DPAD_DOWN],
	"cycle_target_prev": [JOY_BUTTON_DPAD_LEFT],
	"cycle_target_next": [JOY_BUTTON_DPAD_RIGHT],
}


static func set_using_gamepad(flag: bool) -> void:
	if using_gamepad != flag:
		using_gamepad = flag
		device_change_seq += 1


static func hint(kb_label: String, pad_label: String) -> String:
	return pad_label if using_gamepad else kb_label


static func btn(prefix: String, kb_key: String, pad_key: String) -> String:
	var k := pad_key if using_gamepad else kb_key
	if k == "":
		return prefix
	return "%s [%s]" % [prefix, k]


static func track_input_device(event: InputEvent) -> void:
	if _synthetic_mouse_active:
		return
	if event is InputEventJoypadButton and event.pressed:
		set_using_gamepad(true)
	elif event is InputEventJoypadMotion and absf((event as InputEventJoypadMotion).axis_value) > 0.25:
		set_using_gamepad(true)
	elif event is InputEventKey and event.pressed:
		set_using_gamepad(false)
	elif event is InputEventMouseButton and event.pressed:
		# On handhelds (Steam Deck / ROCKNIX / Retroid), touching the screen or trackpad must NOT revert prompts to keyboard!
		if not is_handheld():
			set_using_gamepad(false)


static func get_right_stick(deadzone: float = 0.20) -> Vector2:
	var v := Vector2(
		Input.get_action_strength("aim_right") - Input.get_action_strength("aim_left"),
		Input.get_action_strength("aim_down") - Input.get_action_strength("aim_up")
	)
	if v.length() < deadzone:
		return Vector2.ZERO
	return v


static func is_steam_deck() -> bool:
	return (
		OS.get_environment("SteamDeck") == "1"
		or OS.get_environment("STEAM_GAMEPADUI") == "1"
		or OS.get_environment("SteamGamepadUI") == "1"
	)


static func is_nintendo_default() -> bool:
	if OS.has_feature("rocknix") or OS.get_environment("ROCKNIX") != "" or OS.get_environment("OS_NAME").to_upper() == "ROCKNIX":
		return true
	if OS.get_name() == "Linux" and (OS.has_feature("arm64") or OS.has_feature("aarch64")):
		return true
	for jid in Input.get_connected_joypads():
		var jn := Input.get_joy_name(jid).to_lower()
		if jn.contains("nintendo") or jn.contains("switch") or jn.contains("retroid") or jn.contains("joy-con") or jn.contains("pro controller"):
			return true
	return false


static func get_confirm_joy_button() -> JoyButton:
	return JOY_BUTTON_B if pad_layout == "nintendo" else JOY_BUTTON_A


static func get_cancel_joy_button() -> JoyButton:
	return JOY_BUTTON_A if pad_layout == "nintendo" else JOY_BUTTON_B


static func set_pad_layout(layout: String) -> void:
	var norm := layout.strip_edges().to_lower()
	if norm != "nintendo" and norm != "xbox":
		norm = "nintendo" if is_nintendo_default() else "xbox"
	pad_layout = norm
	_apply_face_button_layout()
	device_change_seq += 1


static func _apply_face_button_layout() -> void:
	if not _initialized:
		return
	var btn_confirm := JOY_BUTTON_B if pad_layout == "nintendo" else JOY_BUTTON_A
	var btn_cancel := JOY_BUTTON_A if pad_layout == "nintendo" else JOY_BUTTON_B
	var btn_mine := JOY_BUTTON_Y if pad_layout == "nintendo" else JOY_BUTTON_X
	var btn_hangar := JOY_BUTTON_X if pad_layout == "nintendo" else JOY_BUTTON_Y
	var face_map := {
		"interact": btn_confirm,
		"ui_accept": btn_confirm,
		"ui_back": btn_cancel,
		"ui_cancel": btn_cancel,
		"retro_sas": btn_cancel,
		"mine": btn_mine,
		"hangar": btn_hangar,
	}
	var all_faces := [JOY_BUTTON_A, JOY_BUTTON_B, JOY_BUTTON_X, JOY_BUTTON_Y]
	for act_name in face_map.keys():
		if not InputMap.has_action(act_name):
			continue
		var existing := InputMap.action_get_events(act_name)
		for ev in existing:
			if ev is InputEventJoypadButton and all_faces.has((ev as InputEventJoypadButton).button_index):
				InputMap.action_erase_event(act_name, ev)
		var jev := InputEventJoypadButton.new()
		jev.button_index = int(face_map[act_name]) as JoyButton
		InputMap.action_add_event(act_name, jev)


static func is_handheld() -> bool:
	if is_steam_deck():
		return true
	if OS.has_feature("handheld") or OS.has_feature("rocknix"):
		return true
	if OS.get_environment("FAR_MERIDIAN_HANDHELD") == "1":
		return true
	if OS.get_environment("ROCKNIX") != "" or OS.get_environment("OS_NAME").to_upper() == "ROCKNIX":
		return true
	if OS.get_name() == "Linux" and (OS.has_feature("arm64") or OS.has_feature("aarch64")):
		return true
	return false


static func ensure_registered() -> void:
	if _initialized:
		return
	_initialized = true
	if is_handheld():
		set_using_gamepad(true)

	var overrides: Dictionary = {}
	if FileAccess.file_exists(KEYBINDINGS_PATH):
		var f := FileAccess.open(KEYBINDINGS_PATH, FileAccess.READ)
		if f != null:
			var parsed = JSON.parse_string(f.get_as_text())
			f.close()
			if parsed is Dictionary:
				overrides = parsed

	for action_name in DEFAULT_KEYS.keys():
		if not InputMap.has_action(action_name):
			InputMap.add_action(action_name, 0.2)
		var keys: Array = overrides.get(action_name, DEFAULT_KEYS[action_name])
		for kc in keys:
			var ev := InputEventKey.new()
			ev.keycode = int(kc) as Key
			if not InputMap.action_has_event(action_name, ev):
				InputMap.action_add_event(action_name, ev)

	for action_name in DEFAULT_JOY_BUTTONS.keys():
		if not InputMap.has_action(action_name):
			InputMap.add_action(action_name, 0.2)
		for jb in DEFAULT_JOY_BUTTONS[action_name]:
			var jev := InputEventJoypadButton.new()
			jev.button_index = int(jb) as JoyButton
			if not InputMap.action_has_event(action_name, jev):
				InputMap.action_add_event(action_name, jev)

	# Ensure Right-Stick twin-stick aim / camera pan actions exist
	for aim_act in ["aim_left", "aim_right", "aim_up", "aim_down"]:
		if not InputMap.has_action(aim_act):
			InputMap.add_action(aim_act, 0.18)

	# Left-stick flight/movement, Right-stick aim/pan, & L/R Triggers for Steam Deck / Gamepad!
	_add_joy_axis("move_left", JOY_AXIS_LEFT_X, -1.0)
	_add_joy_axis("move_right", JOY_AXIS_LEFT_X, 1.0)
	_add_joy_axis("move_up", JOY_AXIS_LEFT_Y, -1.0)
	_add_joy_axis("move_down", JOY_AXIS_LEFT_Y, 1.0)
	_add_joy_axis("aim_left", JOY_AXIS_RIGHT_X, -1.0)
	_add_joy_axis("aim_right", JOY_AXIS_RIGHT_X, 1.0)
	_add_joy_axis("aim_up", JOY_AXIS_RIGHT_Y, -1.0)
	_add_joy_axis("aim_down", JOY_AXIS_RIGHT_Y, 1.0)
	_add_joy_axis("fine_control", JOY_AXIS_TRIGGER_LEFT, 1.0)
	_add_joy_axis("blink_warp", JOY_AXIS_TRIGGER_RIGHT, 1.0)
	set_pad_layout("nintendo" if is_nintendo_default() else "xbox")


static func _add_joy_axis(action_name: String, axis: int, axis_value: float) -> void:
	if not InputMap.has_action(action_name):
		return
	var ev := InputEventJoypadMotion.new()
	ev.axis = axis as JoyAxis
	ev.axis_value = axis_value
	if not InputMap.action_has_event(action_name, ev):
		InputMap.action_add_event(action_name, ev)
