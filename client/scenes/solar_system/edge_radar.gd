class_name EdgeRadarOverlay
extends Control
## Tactical retro-terminal off-screen directional radar markers along the viewport edge.
## Shows parked Citadel Carrier, active Nav Targets, SOS Salvage Wrecks, Outpost Planets,
## and nearest celestial bodies whenever they lie outside the visible camera frame.

var _markers: Array[Dictionary] = []


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)


func set_markers(markers: Array[Dictionary]) -> void:
	_markers = markers
	queue_redraw()


static func _fmt_dist(d: float) -> String:
	if d >= 1000.0:
		return "%.1fk" % (d / 1000.0)
	return "%.0fm" % d


func _draw() -> void:
	if _markers.is_empty():
		return
	var vp := size
	if vp.x < 200.0 or vp.y < 200.0:
		return
	var font := ThemeDB.fallback_font
	var center := vp * 0.5
	# Safe margins avoiding top HUD/QuickBar and bottom Action Dock
	var pad_left := 28.0
	var pad_right := 28.0
	var pad_top := 124.0
	var pad_bottom := 108.0
	var min_x := pad_left
	var max_x := vp.x - pad_right
	var min_y := pad_top
	var max_y := vp.y - pad_bottom
	var placed_pts: Array[Vector2] = []

	for m in _markers:
		var dir: Vector2 = m.get("dir", Vector2.RIGHT)
		if dir.length_squared() < 0.0001:
			continue
		dir = dir.normalized()

		# Intersect ray from screen center along dir with the safe inner rectangle
		var tx := INF
		var ty := INF
		if absf(dir.x) > 0.001:
			tx = ((max_x - center.x) if dir.x > 0.0 else (min_x - center.x)) / dir.x
		if absf(dir.y) > 0.001:
			ty = ((max_y - center.y) if dir.y > 0.0 else (min_y - center.y)) / dir.y
		var t_hit := minf(tx, ty)
		if t_hit <= 0.0 or is_inf(t_hit):
			continue
		var pos := center + dir * t_hit
		pos.x = clampf(pos.x, min_x, max_x)
		pos.y = clampf(pos.y, min_y, max_y)

		# Gentle nudge if another edge marker already sits on top of this spot
		for prev in placed_pts:
			if pos.distance_to(prev) < 26.0:
				var tangent := Vector2(-dir.y, dir.x)
				pos = (pos + tangent * 28.0).clamp(Vector2(min_x, min_y), Vector2(max_x, max_y))
		placed_pts.append(pos)

		var col: Color = m.get("color", Color(0.32, 0.90, 1.0))
		var ang := dir.angle()
		var tip := pos + dir * 8.0
		var wing_l := pos + Vector2(-7.0, -5.5).rotated(ang)
		var wing_r := pos + Vector2(-7.0, 5.5).rotated(ang)
		draw_colored_polygon(PackedVector2Array([tip, wing_l, pos - dir * 2.0, wing_r]), col)
		draw_polyline(PackedVector2Array([tip, wing_l, wing_r, tip]), col.lightened(0.35), 1.2, true)

		if font != null:
			var icon := String(m.get("icon", "•"))
			var lbl := String(m.get("label", ""))
			var dist_s := _fmt_dist(float(m.get("dist", 0.0)))
			var text := "%s %s %s" % [icon, lbl, dist_s]
			var tw := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 10).x
			# Pull label inward from the screen edge so it never clips!
			var inward := pos - dir * 18.0
			var tx_pos := clampf(inward.x - tw * 0.5, min_x + 6.0, max_x - tw - 6.0)
			var ty_pos := clampf(inward.y + 4.0, min_y + 12.0, max_y - 4.0)
			var bg_rect := Rect2(Vector2(tx_pos - 4.0, ty_pos - 10.0), Vector2(tw + 8.0, 14.0))
			draw_rect(bg_rect, Color(0.03, 0.05, 0.09, 0.78))
			draw_rect(bg_rect, Color(col.r, col.g, col.b, 0.45), false, 1.0)
			draw_string(font, Vector2(tx_pos, ty_pos), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, col.lightened(0.20))
