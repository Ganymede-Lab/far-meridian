class_name WorldFxHelper
extends RefCounted
## Shared world-space particle & floating glyph burst helper for SolarSystem, PlanetSurface, CaveInterior & StationInterior.


static func spawn_burst(
	fx_list: Array[Dictionary],
	pos: Vector2,
	col: Color,
	count: int = 10,
	speed: float = 90.0,
	glyph: String = "",
	max_particles: int = 160
) -> void:
	for _i in range(count):
		var ang := randf_range(0.0, TAU)
		var spd := randf_range(speed * 0.30, speed)
		var life := randf_range(0.28, 0.62)
		fx_list.append({
			"pos": pos,
			"vel": Vector2(cos(ang), sin(ang)) * spd,
			"life": life,
			"max_life": life,
			"color": col,
			"size": randf_range(2.0, 4.2),
			"glyph": "",
		})
	if glyph != "":
		fx_list.append({
			"pos": pos + Vector2(0.0, -10.0),
			"vel": Vector2(0.0, -34.0),
			"life": 0.95,
			"max_life": 0.95,
			"color": col.lightened(0.32),
			"size": 12.0,
			"glyph": glyph,
		})
	while fx_list.size() > max_particles:
		fx_list.remove_at(0)


static func step_bursts(fx_list: Array[Dictionary], delta: float, drag_pow: float = 0.15) -> void:
	for i in range(fx_list.size() - 1, -1, -1):
		var p: Dictionary = fx_list[i]
		var next_life := float(p["life"]) - delta
		if next_life <= 0.0:
			fx_list.remove_at(i)
			continue
		p["life"] = next_life
		p["pos"] = (p["pos"] as Vector2) + (p["vel"] as Vector2) * delta
		if String(p.get("glyph", "")) == "":
			p["vel"] = (p["vel"] as Vector2) * pow(drag_pow, delta)


static func draw_bursts(canvas: CanvasItem, fx_list: Array[Dictionary], font: Font, label_scale: float = 1.0) -> void:
	for p in fx_list:
		var a := clampf(float(p["life"]) / maxf(0.01, float(p["max_life"])), 0.0, 1.0)
		var c: Color = p["color"]
		var draw_c := Color(c.r, c.g, c.b, a)
		var g := String(p.get("glyph", ""))
		if g != "":
			if font != null:
				var sc := clampf(label_scale, 0.9, 3.2)
				if absf(sc - 1.0) < 0.05:
					canvas.draw_string(font, p["pos"], g, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, draw_c)
				else:
					TerminalUI.draw_scaled_text(canvas, font, p["pos"], g, 11, sc, draw_c)
		else:
			var r := maxf(1.0, float(p["size"]) * a)
			canvas.draw_circle(p["pos"], r, draw_c)
