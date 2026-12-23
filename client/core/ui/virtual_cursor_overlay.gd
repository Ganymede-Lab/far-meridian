class_name VirtualCursorOverlay
extends CanvasLayer
## Global Steam Deck / Gamepad Right-Stick Virtual Mouse Cursor overlay (Layer 95).
## Drives native hover & synthetic left-click across menus, modals, stations, and maps
## without reverting InputBindings.using_gamepad back to keyboard mode.

var should_drive_cb: Callable = Callable()
var is_modal_open_cb: Callable = Callable()
var capture_dpad_cb: Callable = Callable()
var is_blocked_cb: Callable = Callable()

var _ctrl: Control = null
var _pos: Vector2 = Vector2(640.0, 360.0)
var _visible_t: float = 0.0
var _dpad_up_held: bool = false
var _dpad_down_held: bool = false


func _ready() -> void:
	layer = 95
	_ctrl = Control.new()
	_ctrl.set_anchors_preset(Control.PRESET_FULL_RECT)
	_ctrl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ctrl.draw.connect(_draw_cursor)
	add_child(_ctrl)
	var vp_init := get_viewport().get_visible_rect().size
	if vp_init.x > 32.0 and vp_init.y > 32.0:
		_pos = vp_init * 0.5
	if InputBindings.is_handheld():
		_visible_t = 4.0


func _input(event: InputEvent) -> void:
	InputBindings.track_input_device(event)
	if not InputBindings.using_gamepad or InputBindings._synthetic_mouse_active:
		return
	if is_blocked_cb.is_valid() and bool(is_blocked_cb.call()):
		return
	var confirm_jb := InputBindings.get_confirm_joy_button()
	var cancel_jb := InputBindings.get_cancel_joy_button()
	var focused := get_viewport().gui_get_focus_owner()
	if focused is LineEdit:
		if event is InputEventJoypadButton and event.pressed:
			var jbi := (event as InputEventJoypadButton).button_index
			if jbi == cancel_jb:
				focused.release_focus()
				get_viewport().set_input_as_handled()
				return
			if jbi == confirm_jb and (not should_drive_cb.is_valid() or bool(should_drive_cb.call())):
				var hov_le := get_viewport().gui_get_hovered_control()
				if hov_le != null and hov_le != focused and _is_control_clickable(hov_le):
					focused.release_focus()
					_emit_virtual_click(_pos)
					get_viewport().set_input_as_handled()
					return
		return
	# When a window/modal captures D-Pad, scroll its ScrollContainer instead of zooming the map behind it!
	var capture_dpad := capture_dpad_cb.is_valid() and bool(capture_dpad_cb.call())
	if event is InputEventJoypadButton:
		var jb_ev := event as InputEventJoypadButton
		if jb_ev.button_index == JOY_BUTTON_DPAD_UP:
			_dpad_up_held = jb_ev.pressed and capture_dpad
			if capture_dpad:
				if jb_ev.pressed:
					_scroll_active_modal(-96.0)
				get_viewport().set_input_as_handled()
				return
		elif jb_ev.button_index == JOY_BUTTON_DPAD_DOWN:
			_dpad_down_held = jb_ev.pressed and capture_dpad
			if capture_dpad:
				if jb_ev.pressed:
					_scroll_active_modal(96.0)
				get_viewport().set_input_as_handled()
				return
		elif capture_dpad and (jb_ev.button_index == JOY_BUTTON_DPAD_LEFT or jb_ev.button_index == JOY_BUTTON_DPAD_RIGHT):
			# Consume stray D-Pad L/R so modals don't cycle world targets behind the window!
			var hov_sl := _find_hovered_slider()
			if hov_sl != null and jb_ev.pressed:
				var dir_s := 1.0 if jb_ev.button_index == JOY_BUTTON_DPAD_RIGHT else -1.0
				hov_sl.value = clampf(hov_sl.value + dir_s * maxf(hov_sl.step, 5.0), hov_sl.min_value, hov_sl.max_value)
			get_viewport().set_input_as_handled()
			return
	if event is InputEventJoypadButton and event.pressed and (event as InputEventJoypadButton).button_index == confirm_jb:
		if should_drive_cb.is_valid() and not bool(should_drive_cb.call()):
			return
		var vp := get_viewport()
		var hov := vp.gui_get_hovered_control()
		var clickable_ui := _is_control_clickable(hov)
		var modal_open := is_modal_open_cb.is_valid() and bool(is_modal_open_cb.call())
		if clickable_ui or (modal_open and _visible_t > 0.0):
			_emit_virtual_click(_pos)
			vp.set_input_as_handled()


func _process(delta: float) -> void:
	if DisplayServer.get_name() == "headless":
		return
	var capture_dpad := InputBindings.using_gamepad and capture_dpad_cb.is_valid() and bool(capture_dpad_cb.call())
	if capture_dpad:
		if _dpad_up_held:
			_scroll_active_modal(-420.0 * delta)
		elif _dpad_down_held:
			_scroll_active_modal(420.0 * delta)
	else:
		_dpad_up_held = false
		_dpad_down_held = false
	var can_drive := InputBindings.using_gamepad and (not should_drive_cb.is_valid() or bool(should_drive_cb.call()))
	if can_drive:
		var rs := InputBindings.get_right_stick(0.16)
		var vp := get_viewport()
		var vrect := vp.get_visible_rect()
		if rs != Vector2.ZERO and vrect.size.x > 32.0:
			var spd := 310.0 if Input.is_action_pressed("fine_control") else 740.0
			_pos = Vector2(
				clampf(_pos.x + rs.x * spd * delta, 4.0, vrect.size.x - 4.0),
				clampf(_pos.y + rs.y * spd * delta, 4.0, vrect.size.y - 4.0)
			)
			InputBindings._synthetic_mouse_active = true
			vp.warp_mouse(_pos)
			InputBindings._synthetic_mouse_active = false
			_visible_t = 5.0
			if _ctrl != null:
				_ctrl.queue_redraw()
		elif _visible_t > 0.0:
			_visible_t = maxf(0.0, _visible_t - delta)
			if _ctrl != null:
				_ctrl.queue_redraw()
	elif _visible_t > 0.0:
		_visible_t = 0.0
		if _ctrl != null:
			_ctrl.queue_redraw()


func _find_hovered_slider() -> Range:
	var vp := get_viewport()
	if vp == null:
		return null
	var cur: Node = vp.gui_get_hovered_control()
	for _depth in range(4):
		if cur == null:
			break
		if cur is HSlider or cur is VSlider:
			return cur as Range
		cur = cur.get_parent()
	return null


func _scroll_active_modal(delta_px: float) -> void:
	var vp := get_viewport()
	if vp == null:
		return
	# 1. Prefer any ScrollContainer directly under the virtual cursor
	var cur: Node = vp.gui_get_hovered_control()
	while cur != null:
		if cur is ScrollContainer and (cur as ScrollContainer).is_visible_in_tree():
			var sc := cur as ScrollContainer
			sc.scroll_vertical = maxi(0, sc.scroll_vertical + int(roundf(delta_px)))
			return
		cur = cur.get_parent()
	# 2. Fallback: find the highest-layer visible ScrollContainer on screen (e.g. open Cargo/Trade/Hangar/Station modal)
	var best_sc: ScrollContainer = null
	var best_layer := -999
	var stack: Array[Node] = [get_tree().root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is ScrollContainer:
			var sc2 := n as ScrollContainer
			if sc2.is_visible_in_tree() and sc2.size.y > 40.0:
				var lay := _canvas_layer_of(sc2)
				if lay >= best_layer:
					best_layer = lay
					best_sc = sc2
		for ch in n.get_children():
			stack.append(ch)
	if best_sc != null:
		best_sc.scroll_vertical = maxi(0, best_sc.scroll_vertical + int(roundf(delta_px)))


func _canvas_layer_of(n: Node) -> int:
	var cur := n
	while cur != null:
		if cur is CanvasLayer:
			return (cur as CanvasLayer).layer
		cur = cur.get_parent()
	return 0


func _is_control_clickable(c: Control) -> bool:
	var cur: Node = c
	for _depth in range(6):
		if cur == null:
			return false
		if cur is BaseButton or cur is LineEdit or cur is OptionButton or cur is ItemList or cur is HSlider or cur is VSlider:
			return true
		cur = cur.get_parent()
	return false


func _emit_virtual_click(pos: Vector2) -> void:
	var vp := get_viewport()
	InputBindings._synthetic_mouse_active = true
	var down := InputEventMouseButton.new()
	down.button_index = MOUSE_BUTTON_LEFT
	down.pressed = true
	down.position = pos
	down.global_position = pos
	vp.push_input(down)
	var up := InputEventMouseButton.new()
	up.button_index = MOUSE_BUTTON_LEFT
	up.pressed = false
	up.position = pos
	up.global_position = pos
	vp.push_input(up)
	InputBindings._synthetic_mouse_active = false


func _draw_cursor() -> void:
	if _ctrl == null or not InputBindings.using_gamepad or _visible_t <= 0.0:
		return
	var a := clampf(_visible_t * 0.8, 0.0, 0.95)
	var p := _pos
	_ctrl.draw_arc(p, 11.0, 0.0, TAU, 24, Color(0.28, 0.94, 1.0, a * 0.9), 2.0, true)
	_ctrl.draw_circle(p, 2.6, Color(1.0, 1.0, 1.0, a))
	_ctrl.draw_line(p + Vector2(-15.0, 0.0), p + Vector2(-7.0, 0.0), Color(0.28, 0.94, 1.0, a * 0.75), 1.6)
	_ctrl.draw_line(p + Vector2(7.0, 0.0), p + Vector2(15.0, 0.0), Color(0.28, 0.94, 1.0, a * 0.75), 1.6)
	_ctrl.draw_line(p + Vector2(0.0, -15.0), p + Vector2(0.0, -7.0), Color(0.28, 0.94, 1.0, a * 0.75), 1.6)
	_ctrl.draw_line(p + Vector2(0.0, 7.0), p + Vector2(0.0, 15.0), Color(0.28, 0.94, 1.0, a * 0.75), 1.6)
