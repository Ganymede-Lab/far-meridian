class_name TerminalUI
extends RefCounted
## Shared Hybrid Retro-Terminal styling & compact glanceable HUD components.
## Keeps panels crisp, high-contrast, low-text, and touch-friendly ahead of Milestone 6.

const BG_DARK := Color(0.032, 0.048, 0.088, 0.88)
const BG_ELEVATED := Color(0.055, 0.082, 0.145, 0.94)
const BORDER_CYAN := Color(0.28, 0.74, 0.92, 0.65)
const BORDER_MUTED := Color(0.32, 0.44, 0.60, 0.55)
const ACCENT_GREEN := Color(0.26, 0.96, 0.64)
const ACCENT_CYAN := Color(0.34, 0.88, 1.0)
const ACCENT_AMBER := Color(1.0, 0.78, 0.26)
const ACCENT_RED := Color(1.0, 0.34, 0.28)
const ACCENT_VIOLET := Color(0.82, 0.48, 1.0)

static var _panel_style_cache: Dictionary = {} # key -> StyleBoxFlat
static var _pill_style_cache: Dictionary = {}  # key -> { normal, hover, pressed, focus, font_col }


static func draw_scaled_text(canvas: CanvasItem, font: Font, pos: Vector2, text: String, base_size: int, scale: float, color: Color) -> void:
	# Draws world-space labels at a fixed raster font size scaled via transform to avoid FreeType glyph-atlas thrashing during smooth zoom!
	if font == null or text == "":
		return
	var s := maxf(0.1, scale)
	canvas.draw_set_transform(pos, 0.0, Vector2(s, s))
	canvas.draw_string(font, Vector2.ZERO, text, HORIZONTAL_ALIGNMENT_LEFT, -1, base_size, color)
	canvas.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


static func make_panel_style(border_col: Color = BORDER_CYAN, bg_col: Color = BG_DARK, radius: int = 5) -> StyleBoxFlat:
	var key := "%08x|%08x|%d" % [border_col.to_rgba32(), bg_col.to_rgba32(), radius]
	if _panel_style_cache.has(key):
		return _panel_style_cache[key]
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg_col
	sb.border_color = border_col
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(radius)
	sb.content_margin_left = 10
	sb.content_margin_right = 10
	sb.content_margin_top = 6
	sb.content_margin_bottom = 6
	_panel_style_cache[key] = sb
	return sb


static func style_panel(panel: PanelContainer, border_col: Color = BORDER_CYAN, bg_col: Color = BG_DARK) -> void:
	if panel == null:
		return
	var key := "%08x|%08x" % [border_col.to_rgba32(), bg_col.to_rgba32()]
	if String(panel.get_meta("_fm_panel_sig", "")) == key:
		return
	panel.set_meta("_fm_panel_sig", key)
	panel.add_theme_stylebox_override("panel", make_panel_style(border_col, bg_col))


static func style_pill_button(btn: Button, accent: Color = ACCENT_CYAN, emphasized: bool = false) -> void:
	if btn == null:
		return
	var key := "%08x|%d" % [accent.to_rgba32(), 1 if emphasized else 0]
	if String(btn.get_meta("_fm_pill_sig", "")) == key:
		return
	btn.set_meta("_fm_pill_sig", key)

	var bundle: Dictionary
	if _pill_style_cache.has(key):
		bundle = _pill_style_cache[key]
	else:
		var normal := StyleBoxFlat.new()
		normal.bg_color = Color(accent.r * 0.24, accent.g * 0.24, accent.b * 0.24, 0.92) if emphasized else Color(0.055, 0.085, 0.145, 0.90)
		normal.border_color = accent if emphasized else Color(accent.r, accent.g, accent.b, 0.55)
		normal.set_border_width_all(2 if emphasized else 1)
		normal.set_corner_radius_all(5)
		normal.content_margin_left = 10
		normal.content_margin_right = 10
		normal.content_margin_top = 5
		normal.content_margin_bottom = 5

		var hover := normal.duplicate()
		hover.bg_color = Color(accent.r * 0.36, accent.g * 0.36, accent.b * 0.36, 0.96)
		hover.border_color = accent

		var pressed := normal.duplicate()
		pressed.bg_color = Color(accent.r * 0.48, accent.g * 0.48, accent.b * 0.48, 1.0)
		pressed.border_color = Color.WHITE

		var focus_sb := hover.duplicate()
		focus_sb.border_color = Color(0.95, 0.99, 1.0, 0.98)
		focus_sb.set_border_width_all(2)

		bundle = {
			"normal": normal,
			"hover": hover,
			"pressed": pressed,
			"focus": focus_sb,
			"font_col": Color(0.95, 0.98, 1.0) if emphasized else Color(0.84, 0.92, 1.0),
		}
		_pill_style_cache[key] = bundle

	# Coalesce all 7 theme overrides into ONE single NOTIFICATION_THEME_CHANGED & text reshape!
	btn.begin_bulk_theme_override()
	btn.add_theme_stylebox_override("normal", bundle["normal"])
	btn.add_theme_stylebox_override("hover", bundle["hover"])
	btn.add_theme_stylebox_override("pressed", bundle["pressed"])
	btn.add_theme_stylebox_override("focus", bundle["focus"])
	btn.add_theme_color_override("font_color", bundle["font_col"])
	btn.add_theme_color_override("font_hover_color", Color.WHITE)
	btn.add_theme_font_size_override("font_size", 12)
	btn.end_bulk_theme_override()
	btn.focus_mode = Control.FOCUS_NONE


static func clamp_centered_modal(panel: Control, max_w: float, max_h: float, vp_size: Vector2, pad_x: float = 28.0, pad_y: float = 96.0) -> void:
	## Clamps any PRESET_CENTER modal cleanly inside the viewport across 720p/800p handhelds, 1080p, and ultrawide!
	if panel == null:
		return
	var w := minf(max_w, maxf(320.0, vp_size.x - pad_x * 2.0))
	var h := minf(max_h, maxf(240.0, vp_size.y - pad_y))
	panel.offset_left = -w * 0.5
	panel.offset_right = w * 0.5
	panel.offset_top = -h * 0.5 + 10.0
	panel.offset_bottom = h * 0.5 + 10.0


static func make_gauge_widget(tag: String, fill_col: Color) -> Dictionary:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var lbl := Label.new()
	lbl.text = tag
	lbl.custom_minimum_size = Vector2(38, 0)
	lbl.add_theme_font_size_override("font_size", 11)
	lbl.add_theme_color_override("font_color", Color(0.70, 0.82, 0.95))
	row.add_child(lbl)

	var bar := ProgressBar.new()
	bar.min_value = 0.0
	bar.max_value = 100.0
	bar.value = 100.0
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(88, 12)
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER

	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.08, 0.11, 0.18, 0.95)
	bg.set_corner_radius_all(3)
	bar.add_theme_stylebox_override("background", bg)

	var fill := StyleBoxFlat.new()
	fill.bg_color = fill_col
	fill.set_corner_radius_all(3)
	bar.add_theme_stylebox_override("fill", fill)
	row.add_child(bar)

	var val_lbl := Label.new()
	val_lbl.text = "100%"
	val_lbl.custom_minimum_size = Vector2(54, 0)
	val_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	val_lbl.add_theme_font_size_override("font_size", 11)
	val_lbl.add_theme_color_override("font_color", Color(0.88, 0.95, 1.0))
	row.add_child(val_lbl)

	return {"root": row, "bar": bar, "fill": fill, "val": val_lbl}


static func update_gauge(g: Dictionary, current: float, maximum: float, text_override: String = "", color_override: Color = Color(-1, -1, -1)) -> void:
	var bar: ProgressBar = g["bar"]
	var fill: StyleBoxFlat = g["fill"]
	var val_lbl: Label = g["val"]
	bar.max_value = maxf(maximum, 1.0)
	bar.value = clampf(current, 0.0, bar.max_value)
	val_lbl.text = text_override if text_override != "" else ("%.0f/%.0f" % [current, maximum])
	if color_override.r >= 0.0:
		fill.bg_color = color_override
