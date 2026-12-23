class_name SolarStarfield
extends Node2D
## Static cached deep-space starfield + subtle retro-terminal orbital grid.
## Built ONCE per star system (0 per-frame redraw cost in RenderingServer!).

var _stars: Array[Dictionary] = []
var _dust_motes: Array[Dictionary] = []
var _system_seed: int = 0


func rebuild(seed_val: int, star_tint: Color) -> void:
	_system_seed = seed_val
	_stars.clear()
	_dust_motes.clear()
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val

	# Subtle galactic star-dust band spanning the grand solar system + parallax depth!
	var band_angle := rng.randf_range(0.0, PI)
	var band_dir := Vector2.RIGHT.rotated(band_angle)
	var band_perp := Vector2(-band_dir.y, band_dir.x)
	for _d in range(440):
		var along := rng.randf_range(-28000.0, 28000.0)
		var across := (rng.randf() + rng.randf() + rng.randf() - 1.5) * 6500.0
		var dpos := band_dir * along + band_perp * across
		var col := star_tint.lerp(Color(0.42, 0.64, 0.92), rng.randf_range(0.35, 0.85))
		col.a = rng.randf_range(0.08, 0.22)
		_dust_motes.append({
			"pos": dpos,
			"size": rng.randf_range(1.2, 2.8),
			"color": col,
		})

	# Multi-tier 32-bit starfield: tiny pinpoints + bright spectral stars with retro cross glints
	for _i in range(1200):
		var tier := rng.randf()
		var sz := rng.randf_range(1.4, 2.8) if tier < 0.78 else (rng.randf_range(3.0, 5.2) if tier < 0.96 else rng.randf_range(5.4, 7.2))
		var tint := Color(0.96, 0.97, 1.0)
		var cpick := rng.randf()
		if cpick < 0.28:
			tint = Color(0.68, 0.86, 1.0)
		elif cpick < 0.45:
			tint = Color(1.0, 0.90, 0.72)
		elif cpick < 0.52:
			tint = Color(1.0, 0.72, 0.66)
		_stars.append({
			"pos": Vector2(rng.randf_range(-29000.0, 29000.0), rng.randf_range(-29000.0, 29000.0)),
			"size": sz,
			"alpha": rng.randf_range(0.22, 0.92),
			"tint": tint,
			"sparkle": tier >= 0.94,
		})

	queue_redraw()


func _draw() -> void:
	# 1. Subtle retro-terminal tactical coordinate grid & fiducial '+' ticks
	var grid_step := 2400.0
	var extent := 26400.0
	var grid_col := Color(0.22, 0.48, 0.68, 0.065)
	var tick_col := Color(0.32, 0.72, 0.88, 0.14)
	var g := -extent
	while g <= extent + 1.0:
		draw_line(Vector2(g, -extent), Vector2(g, extent), grid_col, 1.0)
		draw_line(Vector2(-extent, g), Vector2(extent, g), grid_col, 1.0)
		g += grid_step

	var gx := -extent
	while gx <= extent + 1.0:
		var gy := -extent
		while gy <= extent + 1.0:
			draw_line(Vector2(gx - 18.0, gy), Vector2(gx + 18.0, gy), tick_col, 1.5)
			draw_line(Vector2(gx, gy - 18.0), Vector2(gx, gy + 18.0), tick_col, 1.5)
			gy += grid_step
		gx += grid_step

	# 2. Faint galactic micro-dust star band
	for dm in _dust_motes:
		draw_circle(dm["pos"], float(dm["size"]), dm["color"])

	# 3. Cached starfield with crisp retro crosshair sparkles on bright stars
	for st in _stars:
		var pos: Vector2 = st["pos"]
		var sz: float = float(st["size"])
		var col: Color = st["tint"]
		col.a = float(st["alpha"])
		draw_circle(pos, sz, col)
		if bool(st["sparkle"]):
			var gcol := Color(col.r, col.g, col.b, col.a * 0.45)
			var arm := sz * 3.4
			draw_line(pos + Vector2(-arm, 0.0), pos + Vector2(arm, 0.0), gcol, 1.4)
			draw_line(pos + Vector2(0.0, -arm), pos + Vector2(0.0, arm), gcol, 1.4)
