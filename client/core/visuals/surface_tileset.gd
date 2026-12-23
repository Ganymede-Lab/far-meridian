class_name SurfaceTileset
extends RefCounted
## Procedural 16-bit / 32-bit 3/4 Top-Down Pixel-Art Tileset & Prop Baker.
## Generates crisp nearest-neighbor 22x22 (rendered at 2x = 44x44px) pixel-art tiles
## directly from a planet's `PlanetAppearance` 5-stop orbital ramp:
##   - 4 organic textured ground tiles (no flat checkerboard!)
##   - 3/4 vertical stratified cliff faces (sunlit mesa cap + vertical rock wall + crevice outlines)
##   - Elevated plateau tiles with sunlit cliff rims on exposed edges
##   - Recessed stacked-stone Seismic Cave Archway with twin pillars & cobblestone apron
##   - Biome-specific grounded props with drop shadows (boulders, desert shrubs, cryo pines,
##     volcanic vents, lush canopies, crystal spires & weathered ruin pillars!)

const PX := 22 # 22x22 pixel art drawn at 44x44 world size = crisp 2x chunky pixel scale!


static func _make_img(w: int = PX, h: int = PX) -> Image:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	return img


static func _px(img: Image, x: int, y: int, c: Color) -> void:
	if x >= 0 and y >= 0 and x < img.get_width() and y < img.get_height():
		img.set_pixel(x, y, c)


static func _rect(img: Image, x0: int, y0: int, w: int, h: int, c: Color) -> void:
	for y in range(y0, y0 + h):
		for x in range(x0, x0 + w):
			_px(img, x, y, c)


static func _outline_opaque(img: Image, outline_col: Color) -> void:
	var w := img.get_width()
	var h := img.get_height()
	var mark: Array[Vector2i] = []
	for y in range(h):
		for x in range(w):
			if img.get_pixel(x, y).a > 0.1:
				continue
			var adj := false
			for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				var nx: int = x + d.x
				var ny: int = y + d.y
				if nx >= 0 and ny >= 0 and nx < w and ny < h and img.get_pixel(nx, ny).a > 0.5:
					adj = true
					break
			if adj:
				mark.append(Vector2i(x, y))
	for pt in mark:
		img.set_pixel(pt.x, pt.y, outline_col)


static func build_biome_pack(appearance: Dictionary, seed_val: int) -> Dictionary:
	var cols: Array = appearance.get("cols", [
		Color("#deb87c"), Color("#b0864f"), Color("#785732"), Color("#402d1b"), Color("#1a120b"), Color("#f2d39c")
	])
	var c0: Color = cols[0] # sunlit highlight
	var c1: Color = cols[1] # bright warm ground / mesa top
	var c2: Color = cols[2] # mid cliff / dune shadow
	var c3: Color = cols[3] # deep cliff crevice / dark shade
	var c4: Color = cols[4] # crisp 16-bit ink outline & deep umbra
	var acc: Color = cols[5]
	var biome := String(appearance.get("biome", "rocky"))
	var sub_id := String(appearance.get("sub_id", "martian_desert"))

	# Tune ground base slightly warm & readable so astronaut, buildings, and drop shadows pop cleanly!
	var g_base := c1.lerp(c2, 0.34)
	var g_hi := c0.lerp(c1, 0.45)
	var g_sh := c2.lerp(c3, 0.38)
	var g_deep := c3.lerp(c4, 0.42)
	var ink := c4.darkened(0.35)
	ink.a = 1.0

	if biome == "lush":
		g_base = c1.lerp(c2, 0.28)
		g_hi = c0.lerp(c1, 0.55)
		g_sh = c2.lerp(c3, 0.30)
	elif biome == "volcanic":
		g_base = c2.lerp(c3, 0.42)
		g_hi = c1.lerp(c2, 0.30)
		g_sh = c3.lerp(c4, 0.45)
	elif biome == "ice":
		g_base = c0.lerp(c1, 0.42)
		g_hi = Color(0.95, 0.99, 1.0)
		g_sh = c1.lerp(c2, 0.45)

	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val

	# 1. Bake 4 seamless organic Ground Tiles (flat, pebbled, dune/tuft, cracked/cobble)
	var ground_tiles: Array[ImageTexture] = []
	for v in range(4):
		var img := _make_img()
		_rect(img, 0, 0, PX, PX, g_base)
		# Subtle organic ground grain
		for _s in range(14):
			var sx := rng.randi_range(0, PX - 1)
			var sy := rng.randi_range(0, PX - 1)
			_px(img, sx, sy, g_sh if rng.randf() < 0.65 else g_hi)
		if v == 1:
			# Scattered sunlit pebbles with tiny 1px bottom shadow (classic RPG desert/canyon look!)
			for _p in range(4):
				var px := rng.randi_range(2, PX - 4)
				var py := rng.randi_range(2, PX - 4)
				_px(img, px, py, g_hi)
				_px(img, px + 1, py, g_hi)
				_px(img, px, py + 1, g_sh)
				_px(img, px + 1, py + 1, g_deep)
		elif v == 2:
			# Biome micro-texture: dune ripples (rocky/desert), grass tufts (lush), snow drifts (ice), basalt cracks (volcanic)
			if biome == "lush":
				for _t in range(3):
					var tx := rng.randi_range(2, PX - 4)
					var ty := rng.randi_range(3, PX - 3)
					_px(img, tx, ty, g_sh)
					_px(img, tx + 1, ty, g_sh)
					_px(img, tx, ty - 1, g_hi)
					_px(img, tx + 2, ty - 1, g_hi)
			elif biome == "volcanic" or biome == "crystal":
				var cy := rng.randi_range(5, PX - 6)
				for cx in range(4, PX - 4):
					var yy := cy + (1 if (cx % 4 == 0) else 0)
					_px(img, cx, yy, g_deep)
					if (cx + v) % 5 == 0:
						_px(img, cx, yy + 1, acc.lerp(g_sh, 0.55))
			else:
				# Wind-swept sand/snow ripple streaks
				for ry in [5, 13, 18]:
					var rx0 := rng.randi_range(1, 6)
					var rlen := rng.randi_range(5, 11)
					for dx in range(rlen):
						_px(img, (rx0 + dx) % PX, ry, g_hi)
						_px(img, (rx0 + dx) % PX, ry + 1, g_sh)
		elif v == 3:
			# Subtle cobble / flagstone erosion patch
			for _c in range(3):
				var cx := rng.randi_range(3, PX - 6)
				var cy := rng.randi_range(3, PX - 6)
				_rect(img, cx, cy, 3, 2, g_hi.lerp(g_base, 0.35))
				_rect(img, cx, cy + 2, 3, 1, g_sh)
		ground_tiles.append(ImageTexture.create_from_image(img))

	# 2. Bake 4 Organic 3/4 Cliff-Face Wall Tiles (scalloped sunlit rim stones + staggered rocky canyon ledges — zero vertical barcode stripes!)
	var cliff_face_tiles: Array[ImageTexture] = []
	for v in range(4):
		var img := _make_img()
		# Sunlit rocky plateau cap (rows 0..6) with rounded cobble rim stones like handcrafted 16-bit canyons!
		_rect(img, 0, 0, PX, 7, c1.lerp(c0, 0.20))
		for sx in range(0, PX, 4):
			var sw := 3 + ((sx + v) % 2)
			var sh := 2 + ((sx * 3 + v) % 2)
			var sy := 3 + ((sx * 5 + v * 2) % 3)
			_rect(img, sx, sy, sw, sh, c0.lerp(c1, 0.25))
			_rect(img, sx, sy + sh, sw, 1, c2.lerp(c3, 0.35))
		for x in range(PX):
			var jag := int(roundf(sin(float(x + v * 5) * 0.65) * 1.25))
			var rim_y := clampi(6 + jag, 4, 8)
			_px(img, x, rim_y - 1, c0)
			_px(img, x, rim_y, c1)
			_px(img, x, rim_y + 1, c2)
			# Staggered vertical/diagonal rock strata facets below rim (organic warm rock, never harsh straight bars!)
			for y in range(rim_y + 2, PX - 1):
				var bx := (x + floori(float(y) * 0.25) * 3 + v * 5) % 9
				var by := (y + floori(float(x) * 0.2) * 2 + v * 3) % 6
				var col := c2.lerp(c3, 0.38)
				if y == rim_y + 2:
					col = c2.lerp(c1, 0.25) # lip overhang shadow catch
				elif bx == 0 and by >= 2 and by <= 4:
					col = c3.lerp(c4, 0.55) # short broken rock fissure
				elif by == 0 and bx >= 2 and bx <= 6:
					col = c1.lerp(c2, 0.50) # sunlit horizontal rock shelf
				elif bx >= 6 and by >= 3:
					col = c3 # deep undercut rock pocket
				elif ((x * 7 + y * 13 + v * 17) % 19) == 0:
					col = c3.lerp(c4, 0.40)
				_px(img, x, y, col)
			# Grounded scalloped foot edge with tiny rubble pebbles
			_px(img, x, PX - 1, c4.lerp(c3, 0.35))
			if (x + v * 3) % 7 == 0:
				_px(img, x, PX - 2, c1.lerp(c2, 0.35))
				_px(img, x + 1, PX - 1, c3)
		cliff_face_tiles.append(ImageTexture.create_from_image(img))

	# 2b. Bake 2 Chunky 3/4 Multi-Boulder Rock Outcrop Tiles (replaces isolated boxy 1x1 cliff cubes!)
	var rock_outcrop_tiles: Array[ImageTexture] = []
	for ov in range(2):
		rock_outcrop_tiles.append(_bake_rock_outcrop(c0, c1, c2, c3, ink, ov))

	# 3. Bake 2 Elevated Mesa Top Tiles (organic rocky plateau — subtle texture, zero grid artifacts!)
	var mesa_top_tiles: Array[ImageTexture] = []
	for mv in range(2):
		var mt := _make_img()
		_rect(mt, 0, 0, PX, PX, c1.lerp(c2, 0.18))
		for y in range(PX):
			for x in range(PX):
				var n := (x * 19 + y * 37 + mv * 23) % 17
				if n == 0:
					_px(mt, x, y, c0.lerp(c1, 0.35))
				elif n == 1:
					_px(mt, x, y, c2.lerp(c1, 0.45))
		# Scattered flat plateau capstones
		for _st in range(3):
			var stx := rng.randi_range(2, PX - 6)
			var sty := rng.randi_range(2, PX - 5)
			_rect(mt, stx, sty, 4, 2, c0.lerp(c1, 0.45))
			_rect(mt, stx, sty + 2, 4, 1, c2.lerp(c1, 0.35))
		mesa_top_tiles.append(ImageTexture.create_from_image(mt))

	# 4. Bake Recessed Stacked-Stone Cave Archway carved into a 3/4 Rocky Hillside Mound + Cobblestone Apron!
	var cave_arch_tex := _bake_cave_arch(c0, c1, c2, c3, ink, acc, g_base, g_hi, g_sh)

	# 5. Bake Biome-Specific 3/4 Props with crisp warm-dark outlines & ground shadows!
	var props: Array[ImageTexture] = []
	props.append(_bake_boulder_prop(c0, c1, c2, c3, ink, false))
	props.append(_bake_boulder_prop(c0, c1, c2, c3, ink, true))
	if biome == "ice":
		props.append(_bake_pine_prop(Color("#eef9ff"), Color("#2c8c78"), Color("#184f4c"), Color("#4a2e22"), ink))
	elif biome == "lush":
		props.append(_bake_lush_tree_prop(c0, c1, c2, Color("#543224"), ink))
	elif biome == "crystal":
		props.append(_bake_crystal_spire_prop(c0, acc, c1, c3, ink))
	elif biome == "volcanic":
		props.append(_bake_magma_vent_prop(c2, c3, ink, acc, c0))
	else:
		props.append(_bake_desert_shrub_prop(c0, c2, c3, ink))
	props.append(_bake_ruin_pillar_prop(c0, c1, c2, c3, ink))

	return {
		"ground_tiles": ground_tiles,
		"cliff_face_tiles": cliff_face_tiles,
		"rock_outcrop_tiles": rock_outcrop_tiles,
		"mesa_top": mesa_top_tiles[0],
		"mesa_top_tiles": mesa_top_tiles,
		"cave_arch": cave_arch_tex,
		"props": props,
		"ink": c4.lerp(c3, 0.25),
		"shadow_col": Color(c4.r, c4.g, c4.b, 0.34),
		"highlight": c0,
		"rim_mid": c1,
		"accent": acc,
		"sub_id": sub_id,
	}


static func _bake_rock_outcrop(c0: Color, c1: Color, c2: Color, c3: Color, ink: Color, variant: int) -> ImageTexture:
	var img := _make_img(26, 26)
	var cx := 13
	# Soft oval ground contact shadow beneath rock cluster
	for y in range(15, 25):
		for x in range(2, 24):
			var d := pow(float(x - cx) / 10.2, 2.0) + pow(float(y - 20.0) / 4.2, 2.0)
			if d <= 1.0:
				_px(img, x, y, Color(ink.r, ink.g, ink.b, 0.36))
	# Main craggy 3/4 boulder formation (two overlapping domes so it looks organic, not a cube!)
	var lobes := [[12, 13, 8.2, 7.2], [17, 15, 5.2, 4.6]] if variant == 0 else [[14, 13, 8.0, 7.0], [8, 15, 5.5, 4.8]]
	for lb in lobes:
		var lcx: float = lb[0]
		var lcy: float = lb[1]
		var lrx: float = lb[2]
		var lry: float = lb[3]
		for y in range(3, 22):
			for x in range(2, 24):
				var dx := (float(x) - lcx) / lrx
				var dy := (float(y) - lcy) / lry
				if dx * dx + dy * dy <= 1.0:
					var col := c2
					if dy < -0.32 and dx < 0.30:
						col = c0
					elif dy < 0.15:
						col = c1
					elif dy > 0.52:
						col = c3
					elif ((x * 5 + y * 7 + variant * 3) % 11) == 0:
						col = c3
					_px(img, x, y, col)
	# Companion ground pebbles around base
	_rect(img, 3, 19, 3, 2, c1)
	_px(img, 4, 20, c3)
	_rect(img, 20, 18, 3, 2, c1)
	_px(img, 21, 19, c3)
	_outline_opaque(img, ink.lerp(c3, 0.28))
	return ImageTexture.create_from_image(img)


static func _bake_cave_arch(c0: Color, c1: Color, c2: Color, c3: Color, ink: Color, acc: Color, g_base: Color, g_hi: Color, g_sh: Color) -> ImageTexture:
	var w := 48
	var h := 44
	var img := _make_img(w, h)
	# 1. Soft ground shadow apron beneath the rocky hillside mound
	for y in range(26, 42):
		for x in range(2, w - 2):
			var d := pow(float(x - 24) / 21.5, 2.0) + pow(float(y - 32.0) / 8.0, 2.0)
			if d <= 1.0:
				_px(img, x, y, Color(ink.r, ink.g, ink.b, 0.30))
	# 2. Sculpted 3/4 rocky cliff-hillside mound backing the cave (grounds doorway even on open savanna/plains!)
	for y in range(4, 34):
		for x in range(3, w - 3):
			var nx := (float(x) - 24.0) / 20.5
			var ny := (float(y) - 22.0) / 15.5
			var dome := nx * nx + (ny * ny if ny < 0.0 else ny * ny * 1.45)
			if dome <= 1.0:
				var col := c2.lerp(c3, 0.30)
				if y < 11:
					col = g_base.lerp(c1, 0.55) # grassy/sandy top crest blending into terrain!
				elif y < 14:
					col = c0.lerp(c1, 0.35) # sunlit rocky cliff brow
				elif ((x + floori(float(y) * 0.25) * 3) % 7) == 0 and y > 15:
					col = c3 # staggered stone ledge crease
				elif y > 28:
					col = c3.lerp(c2, 0.35)
				_px(img, x, y, col)
	# Scalloped rim cobbles across the brow of the hillside
	for rx in range(7, 40, 5):
		_rect(img, rx, 10, 4, 3, c0.lerp(c1, 0.25))
		_rect(img, rx, 13, 4, 1, c2)
	# 3. Stacked-stone carved outer doorway lintel & twin jamb pillars
	_rect(img, 12, 10, 24, 24, c2)
	for bx in [12, 18, 24, 30]:
		_rect(img, bx, 10, 5, 4, c1)
		_rect(img, bx, 10, 5, 1, c0)
		_px(img, bx, 13, c3)
	for by in [15, 20, 25, 29]:
		_rect(img, 12, by, 5, 4, c1.lerp(c2, 0.30))
		_rect(img, 12, by, 5, 1, c0)
		_rect(img, 31, by, 5, 4, c1.lerp(c2, 0.30))
		_rect(img, 31, by, 5, 1, c0)
	# 4. Deep shadowed cave opening & descending floor rubble
	_rect(img, 17, 14, 14, 20, ink)
	_rect(img, 18, 15, 12, 16, Color(ink.r * 0.55, ink.g * 0.55, ink.b * 0.55, 1.0))
	for sy in [27, 30, 33]:
		_rect(img, 19, sy, 4, 2, c3)
		_rect(img, 25, sy - 1, 4, 2, c3)
	# 5. Cobblestone stepping-stone threshold spilling forward between the twin ruin pillars!
	for cs in [[19, 35, 3, 2], [24, 36, 4, 2], [21, 39, 3, 2], [26, 39, 3, 2], [17, 38, 2, 2]]:
		_rect(img, cs[0], cs[1], cs[2], cs[3], g_hi.lerp(c1, 0.5))
		_rect(img, cs[0], cs[1] + cs[3], cs[2], 1, g_sh)
	# Subtle luminous rune/torch sconces on the doorway jambs
	_rect(img, 14, 18, 2, 2, acc)
	_rect(img, 32, 18, 2, 2, acc)
	# Scattered base rocks flanking the hillside foot
	_rect(img, 5, 31, 4, 3, c1)
	_rect(img, 6, 33, 3, 1, c3)
	_rect(img, 39, 30, 4, 3, c1)
	_rect(img, 40, 32, 3, 1, c3)
	_outline_opaque(img, ink.lerp(c3, 0.25))
	return ImageTexture.create_from_image(img)


static func _bake_boulder_prop(c0: Color, c1: Color, c2: Color, c3: Color, ink: Color, large: bool) -> ImageTexture:
	var img := _make_img(24, 24)
	var cx := 12
	var cy := 13
	var rx := 8.5 if large else 6.0
	var ry := 6.5 if large else 4.8
	# Ground contact shadow beneath boulder
	for y in range(cy + 1, 23):
		for x in range(3, 21):
			var d := pow(float(x - cx) / (rx + 1.2), 2.0) + pow(float(y - (cy + 3.5)) / (ry * 0.65), 2.0)
			if d <= 1.0:
				_px(img, x, y, Color(ink.r, ink.g, ink.b, 0.42))
	# Chunky shaded boulder dome
	for y in range(4, 20):
		for x in range(3, 21):
			var dx := float(x - cx) / rx
			var dy := float(y - cy) / ry
			if dx * dx + dy * dy <= 1.0:
				var col := c2
				if dy < -0.25 and dx < 0.35:
					col = c0
				elif dy < 0.25:
					col = c1
				elif dy > 0.55:
					col = c3
				_px(img, x, y, col)
	# Add tiny companion pebbles beside large boulder
	if large:
		_rect(img, 3, 18, 3, 2, c1)
		_px(img, 4, 19, c3)
		_rect(img, 19, 17, 2, 2, c1)
	_outline_opaque(img, ink)
	return ImageTexture.create_from_image(img)


static func _bake_desert_shrub_prop(c0: Color, c2: Color, c3: Color, ink: Color) -> ImageTexture:
	var img := _make_img(24, 24)
	# Dappled cast shadow rays below shrub (just like Desert Land.png!)
	for x in range(5, 19):
		if x % 2 == 0:
			_rect(img, x, 17, 1, 4, Color(ink.r, ink.g, ink.b, 0.38))
	# Spiky dry desert agave blades radiating upward
	var blades := [
		[12, 16, 6, 8], [12, 16, 9, 6], [12, 16, 12, 5],
		[12, 16, 15, 6], [12, 16, 18, 8], [12, 16, 5, 12], [12, 16, 19, 12],
	]
	for bl in blades:
		var p0 := Vector2(bl[0], bl[1])
		var p1 := Vector2(bl[2], bl[3])
		for st in range(10):
			var pt := p0.lerp(p1, float(st) / 9.0)
			var col := c0 if st > 6 else (c2 if st > 3 else c3)
			_px(img, int(roundf(pt.x)), int(roundf(pt.y)), col)
			_px(img, int(roundf(pt.x)) + 1, int(roundf(pt.y)), c3)
	_outline_opaque(img, ink)
	return ImageTexture.create_from_image(img)


static func _bake_pine_prop(snow: Color, leaf_hi: Color, leaf_dk: Color, trunk: Color, ink: Color) -> ImageTexture:
	var img := _make_img(24, 28)
	# Cool cast shadow
	_rect(img, 5, 22, 15, 4, Color(ink.r, ink.g, ink.b, 0.34))
	_rect(img, 10, 20, 4, 5, trunk)
	# Tiered snow-capped pine branches (inspired by Snow Land.png!)
	for tier in range(3):
		var top_y := 3 + tier * 5
		var half_w := 3 + tier * 2
		for dy in range(6):
			var hw := mini(9, int(roundf(float(half_w) * (0.45 + float(dy) * 0.16))))
			for dx in range(-hw, hw + 1):
				var col := snow if (dy <= 1 and tier < 2) or (dy == 0) else (leaf_hi if dx < 1 else leaf_dk)
				_px(img, 12 + dx, top_y + dy, col)
	_outline_opaque(img, ink)
	return ImageTexture.create_from_image(img)


static func _bake_lush_tree_prop(c0: Color, c1: Color, c2: Color, trunk: Color, ink: Color) -> ImageTexture:
	var img := _make_img(24, 26)
	_rect(img, 5, 20, 14, 4, Color(ink.r, ink.g, ink.b, 0.35))
	_rect(img, 10, 16, 4, 6, trunk)
	for y in range(3, 18):
		for x in range(3, 21):
			var dx := float(x - 12) / 8.2
			var dy := float(y - 10) / 7.0
			if dx * dx + dy * dy <= 1.0:
				var col := c0 if (dy < -0.25 and dx < 0.2) else (c1 if dy < 0.3 else c2)
				_px(img, x, y, col)
	_outline_opaque(img, ink)
	return ImageTexture.create_from_image(img)


static func _bake_crystal_spire_prop(c0: Color, acc: Color, c1: Color, c3: Color, ink: Color) -> ImageTexture:
	var img := _make_img(24, 26)
	_rect(img, 6, 20, 12, 3, Color(acc.r, acc.g, acc.b, 0.28))
	# Three faceted crystal shards
	for sp in [[12, 3, 4], [7, 9, 3], [17, 10, 3]]:
		var cx: int = sp[0]
		var top: int = sp[1]
		var hw: int = sp[2]
		for y in range(top, 21):
			var w_cur := clampi(int(roundf(float(hw) * clampf(float(y - top) / 5.0, 0.25, 1.0))), 1, hw)
			for dx in range(-w_cur, w_cur + 1):
				var col := c0 if dx < 0 else (acc if dx == 0 else c1.lerp(c3, 0.35))
				_px(img, cx + dx, y, col)
	_outline_opaque(img, ink)
	return ImageTexture.create_from_image(img)


static func _bake_magma_vent_prop(c2: Color, c3: Color, ink: Color, acc: Color, c0: Color) -> ImageTexture:
	var img := _make_img(24, 24)
	for y in range(8, 21):
		for x in range(4, 20):
			var d := pow(float(x - 12) / 7.5, 2.0) + pow(float(y - 15) / 5.2, 2.0)
			if d <= 1.0:
				_px(img, x, y, c3 if d > 0.55 else c2)
	# Glowing molten vent mouth
	for y in range(11, 16):
		for x in range(8, 16):
			var d := pow(float(x - 12) / 3.5, 2.0) + pow(float(y - 13) / 2.2, 2.0)
			if d <= 1.0:
				_px(img, x, y, c0 if d < 0.35 else acc)
	_outline_opaque(img, ink)
	return ImageTexture.create_from_image(img)


static func _bake_ruin_pillar_prop(c0: Color, c1: Color, c2: Color, c3: Color, ink: Color) -> ImageTexture:
	var img := _make_img(24, 28)
	# Crisp angled ground shadow (just like the reference image's twin sandstone pillars!)
	_rect(img, 7, 21, 12, 5, Color(ink.r, ink.g, ink.b, 0.36))
	# Weathered 3/4 carved monolith pillar
	_rect(img, 8, 5, 8, 18, c2)
	_rect(img, 8, 5, 5, 18, c1)
	_rect(img, 8, 5, 8, 3, c0)
	_rect(img, 8, 13, 8, 1, c3)
	_px(img, 11, 10, c3)
	_px(img, 12, 16, c3)
	_outline_opaque(img, ink)
	return ImageTexture.create_from_image(img)


static func build_fauna_sprites(appearance: Dictionary) -> Dictionary:
	# Bakes crisp 20x20 3/4 pixel-art animated (2-frame) fauna sprites matched to each planet's palette!
	var cols: Array = appearance.get("cols", [
		Color("#deb87c"), Color("#b0864f"), Color("#785732"), Color("#402d1b"), Color("#1a120b"), Color("#ff5c5c")
	])
	var ink: Color = (cols[4] as Color).darkened(0.35)
	ink.a = 1.0
	var acc: Color = cols[5]
	var out: Dictionary = {}
	for arch in ["skitter", "charger", "spitter", "guardian"]:
		var frames: Array[ImageTexture] = []
		for f in range(2):
			frames.append(_bake_fauna_frame(String(arch), f, ink, acc))
		out[String(arch)] = frames
	return out


static func _bake_fauna_frame(arch: String, frame: int, ink: Color, acc: Color) -> ImageTexture:
	# Uses neutral white/silver luminance tones so draw_texture_rect(..., tint) cleanly hues each species!
	var img := _make_img(20, 20)
	var hi := Color(0.98, 0.98, 1.0)
	var mid := Color(0.76, 0.78, 0.82)
	var dk := Color(0.45, 0.48, 0.54)
	var eye := Color(1.0, 0.25, 0.22) if arch != "guardian" else acc.lightened(0.35)
	var step := 1 if frame == 0 else -1

	# Soft oval contact shadow beneath creature
	for y in range(14, 19):
		for x in range(4, 16):
			var d := pow(float(x - 10) / 5.8, 2.0) + pow(float(y - 16.5) / 2.2, 2.0)
			if d <= 1.0:
				_px(img, x, y, Color(ink.r, ink.g, ink.b, 0.36))

	if arch == "skitter":
		# Agile 6-legged alien stalker with snapping mandibles
		for ly in [8, 11, 14]:
			var off := step if (ly == 11) else -step
			_rect(img, 3, ly + off, 3, 1, dk)
			_rect(img, 14, ly - off, 3, 1, dk)
		_rect(img, 6, 7, 8, 7, mid)
		_rect(img, 7, 6, 6, 3, hi)
		_rect(img, 6, 12, 8, 2, dk)
		# Mandibles & glowing eyes
		_rect(img, 7, 4 + (0 if frame == 0 else 1), 2, 2, hi)
		_rect(img, 11, 4 + (1 if frame == 0 else 0), 2, 2, hi)
		_px(img, 8, 8, eye)
		_px(img, 11, 8, eye)
	elif arch == "charger":
		# Heavy armored horned goliath/beetle with ridged shell & tusks
		for lx in [4, 14]:
			_rect(img, lx, 12 + (step if lx == 4 else -step), 2, 3, dk)
		_rect(img, 4, 6, 12, 9, dk)
		_rect(img, 5, 5, 10, 7, mid)
		_rect(img, 6, 5, 8, 3, hi)
		_rect(img, 6, 9, 8, 1, dk)
		# Curved ivory charge horns
		_rect(img, 5, 2 + (0 if frame == 0 else 1), 2, 3, hi)
		_rect(img, 13, 2 + (0 if frame == 0 else 1), 2, 3, hi)
		_rect(img, 7, 8, 2, 2, eye)
		_rect(img, 11, 8, 2, 2, eye)
	elif arch == "spitter":
		# Bulbous bio-luminescent sac creature with glowing plasma/spore maw
		_rect(img, 4, 13 + step, 2, 2, dk)
		_rect(img, 14, 13 - step, 2, 2, dk)
		_rect(img, 5, 6, 10, 8, mid)
		_rect(img, 6, 5, 8, 4, hi)
		# Pulsing glowing bio-sac crest
		var sac_c := acc.lightened(0.25 if frame == 0 else 0.05)
		_rect(img, 8, 4, 4, 3, sac_c)
		_rect(img, 8, 10, 4, 2, sac_c)
		_px(img, 7, 8, eye)
		_px(img, 12, 8, eye)
	else:
		# Hovering crystalline Resonance Sentinel guardian
		var bob := 0 if frame == 0 else 1
		_rect(img, 8, 3 + bob, 4, 12, mid)
		_rect(img, 9, 2 + bob, 2, 13, hi)
		# Floating crystal wing shards
		_rect(img, 3, 6 - bob, 3, 6, mid)
		_rect(img, 4, 5 - bob, 2, 3, hi)
		_rect(img, 14, 6 - bob, 3, 6, mid)
		_rect(img, 14, 5 - bob, 2, 3, hi)
		# Glowing sentinel energy core
		_rect(img, 8, 7 + bob, 4, 3, eye)

	_outline_opaque(img, ink)
	return ImageTexture.create_from_image(img)


static func build_hover_skiff_texture() -> ImageTexture:
	# Sleek 28x18 pixel-art Surface Hover-Skiff facing RIGHT (+X) with cyan headlights & amber cargo rack
	var img := _make_img(28, 18)
	var ink := Color(0.08, 0.11, 0.16)
	var hull_dk := Color(0.24, 0.32, 0.44)
	var hull_mid := Color(0.56, 0.68, 0.82)
	var hull_hi := Color(0.86, 0.93, 1.0)
	var accent := Color(0.98, 0.68, 0.22)
	var glass := Color(0.22, 0.86, 1.0)
	var glass_hi := Color(0.75, 0.98, 1.0)
	var glow := Color(0.32, 0.98, 0.84)
	# Twin outrigger hover pontoons (top & bottom)
	_rect(img, 5, 2, 16, 3, hull_dk)
	_rect(img, 6, 3, 14, 1, accent)
	_rect(img, 5, 13, 16, 3, hull_dk)
	_rect(img, 6, 14, 14, 1, accent)
	# Main central chassis
	_rect(img, 3, 5, 20, 8, hull_mid)
	_rect(img, 5, 6, 16, 6, hull_hi)
	_rect(img, 22, 6, 4, 6, hull_mid)
	_rect(img, 24, 7, 2, 4, hull_hi)
	# Armored rear cargo trunk & thruster vents
	_rect(img, 4, 6, 5, 6, hull_dk)
	_rect(img, 5, 7, 3, 4, accent)
	_rect(img, 2, 6, 2, 2, glow)
	_rect(img, 2, 10, 2, 2, glow)
	# Forward cockpit visor
	_rect(img, 14, 6, 6, 6, glass)
	_rect(img, 16, 7, 3, 2, glass_hi)
	# Front dual headlights
	_px(img, 25, 6, glass_hi)
	_px(img, 25, 11, glass_hi)
	_outline_opaque(img, ink)
	return ImageTexture.create_from_image(img)
