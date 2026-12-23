class_name PixelSprites
extends RefCounted
## Data-driven 32-bit pixel-art & retro-terminal glyph loader (backed by res://data/sprites.json).
## Caches generated ImageTextures so ships, astronauts, and glyph tables never rebuild unnecessarily.

const SPRITES_JSON_PATH := "res://data/sprites.json"

static var _loaded: bool = false
static var _sprites_data: Dictionary = {}
static var _glyphs_data: Dictionary = {}
static var _tex_cache: Dictionary = {}


static func _ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	if not FileAccess.file_exists(SPRITES_JSON_PATH):
		push_warning("[PixelSprites] Missing %s — using fallback sprites" % SPRITES_JSON_PATH)
		return
	var f := FileAccess.open(SPRITES_JSON_PATH, FileAccess.READ)
	if f == null:
		return
	var parsed = JSON.parse_string(f.get_as_text())
	f.close()
	if parsed is Dictionary:
		if parsed.get("sprites") is Dictionary:
			_sprites_data = parsed["sprites"]
		if parsed.get("glyphs") is Dictionary:
			_glyphs_data = parsed["glyphs"]


static func reload_sprites() -> void:
	_loaded = false
	_tex_cache.clear()
	_ensure_loaded()


static func make_ship_texture_for_class(ship_class: String) -> ImageTexture:
	_ensure_loaded()
	var custom := _load_custom_png("res://assets/sprites/ships/%s.png" % ship_class, true)
	if custom != null:
		return custom
	var key := ship_class if _sprites_data.has(ship_class) else "explorer"
	return _get_cached_sprite(key)


static func make_enemy_texture(enemy_key: String) -> ImageTexture:
	_ensure_loaded()
	var try_keys: Array[String] = []
	if enemy_key != "":
		try_keys.append(enemy_key)
	if enemy_key != "drone_raider":
		try_keys.append("drone_raider")
	for k in try_keys:
		var custom := _load_custom_png("res://assets/sprites/enemies/%s.png" % k, true)
		if custom != null:
			return custom
	return null


static func _load_custom_png(res_path: String, trim_margin: bool = true) -> ImageTexture:
	var cache_key := "png::%s" % res_path
	if _tex_cache.has(cache_key):
		return _tex_cache[cache_key]
	var img: Image = null
	if ResourceLoader.exists(res_path):
		var res := ResourceLoader.load(res_path)
		if res is Texture2D:
			img = (res as Texture2D).get_image()
	if img == null and FileAccess.file_exists(res_path):
		var loaded := Image.new()
		if loaded.load(res_path) == OK:
			img = loaded
	if img == null or img.is_empty():
		_tex_cache[cache_key] = null # Cache negative hits so missing custom PNGs never hit disk at 60 Hz!
		return null
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_RGBA8)
	if trim_margin:
		var used := img.get_used_rect()
		if used.size.x > 0 and used.size.y > 0:
			var pad := 1
			var cw := used.size.x + pad * 2
			var ch := used.size.y + pad * 2
			var cropped := Image.create(cw, ch, false, Image.FORMAT_RGBA8)
			cropped.blit_rect(img, used, Vector2i(pad, pad))
			img = cropped
	var tex := ImageTexture.create_from_image(img)
	_tex_cache[cache_key] = tex
	return tex


static func make_ship_texture() -> ImageTexture:
	return make_ship_texture_for_class("explorer")


static func make_miner_texture() -> ImageTexture:
	return make_ship_texture_for_class("miner")


static func make_hauler_texture() -> ImageTexture:
	return make_ship_texture_for_class("hauler")


static func make_carrier_texture() -> ImageTexture:
	return make_ship_texture_for_class("carrier")


static func make_astronaut_texture() -> ImageTexture:
	return _get_cached_sprite("astronaut")


static func make_station_module_texture(module_type: String) -> ImageTexture:
	return _get_cached_sprite("stn_" + module_type)


static func make_courier_texture(sprite_key: String) -> ImageTexture:
	return _get_cached_sprite(sprite_key)


static func get_building_glyph(building_key: String) -> Dictionary:
	_ensure_loaded()
	var bdict: Dictionary = _glyphs_data.get("buildings", {})
	if bdict.has(building_key):
		return bdict[building_key]
	return {"symbol": "■", "short": "MOD", "ring": "square"}


static func get_biome_glyphs(biome_id: String) -> Dictionary:
	_ensure_loaded()
	var biomes: Dictionary = _glyphs_data.get("biomes", {})
	var key := biome_id.to_lower()
	if biomes.has(key):
		return biomes[key]
	for k in biomes.keys():
		if key.contains(String(k)):
			return biomes[k]
	return biomes.get("default", {"floor": ["·", "."], "wall": ["▓", "▒"]})


static func get_cave_glyphs() -> Dictionary:
	_ensure_loaded()
	return _glyphs_data.get("cave", {
		"floor": ["·", ".", ",", "˙"],
		"wall": ["█", "▓", "▒", "░"],
		"ore": "◆",
		"bloom_ore": "✦",
		"exit": "▲",
	})


static func _get_cached_sprite(sprite_key: String) -> ImageTexture:
	_ensure_loaded()
	if _tex_cache.has(sprite_key):
		return _tex_cache[sprite_key]
	if _sprites_data.has(sprite_key):
		var sdef: Dictionary = _sprites_data[sprite_key]
		var rows: Array = sdef.get("rows", [])
		var pal_raw: Dictionary = sdef.get("palette", {})
		var pal: Dictionary = {}
		for ch in pal_raw.keys():
			pal[String(ch)] = Color(String(pal_raw[ch]))
		if not rows.is_empty():
			var tex := _from_ascii(rows, pal)
			_tex_cache[sprite_key] = tex
			return tex
	# Emergency 8x8 cyan chevron fallback if JSON missing
	var fb := _from_ascii([
		"........",
		"..bb....",
		"..bbbb..",
		".abbbbb.",
		".abbbbb.",
		"..bbbb..",
		"..bb....",
		"........",
	], {".": Color(0, 0, 0, 0), "a": Color(0.4, 0.5, 0.6), "b": Color(0.4, 0.9, 1.0)})
	_tex_cache[sprite_key] = fb
	return fb


static func make_planet_texture(size_px: int, primary: Color, secondary: Color, accent: Color, is_gas: bool, seed_val: int, is_star: bool = false) -> ImageTexture:
	var img := Image.create(size_px, size_px, false, Image.FORMAT_RGBA8)
	var center := Vector2(size_px * 0.5, size_px * 0.5)
	var radius := size_px * 0.46
	var light_dir := Vector2(-0.62, -0.58).normalized()
	var s_f := float(seed_val % 97) * 0.37

	for y in range(size_px):
		for x in range(size_px):
			var p := Vector2(x + 0.5, y + 0.5) - center
			var dist := p.length()
			if dist > radius:
				img.set_pixel(x, y, Color(0, 0, 0, 0))
				continue

			var nx := p.x / radius
			var ny := p.y / radius
			var nz := sqrt(maxf(0.0, 1.0 - nx * nx - ny * ny))

			if is_star:
				# Granulated 32-bit solar photosphere with bright core & limb darkening
				var gran := sin(nx * 11.0 + s_f) * cos(ny * 11.0 - s_f * 0.7) + 0.5 * sin((nx + ny) * 18.0 + s_f)
				var star_col := primary
				if gran > 0.45:
					star_col = primary.lightened(0.28)
				elif gran < -0.35:
					star_col = secondary
				var limb := clampf(0.55 + nz * 0.55, 0.45, 1.12)
				var q_limb := roundf(limb * 6.0) / 6.0
				var star_c := Color(
					clampf(star_col.r * q_limb, 0.0, 1.0),
					clampf(star_col.g * q_limb, 0.0, 1.0),
					clampf(star_col.b * q_limb, 0.0, 1.0),
					1.0
				)
				img.set_pixel(x, y, star_c)
				continue

			var normal := Vector3(nx, ny, nz)
			var lvec := Vector3(light_dir.x, light_dir.y, 0.50).normalized()
			var ndotl := normal.dot(lvec)
			var shade := clampf(ndotl * 0.78 + 0.38, 0.16, 1.16)

			var col := primary
			if is_gas:
				var swirl := sin(nx * 3.8 + ny * 2.2 + s_f) * 0.45
				var band := sin((ny * 9.2) + float(seed_val % 17) * 0.4 + swirl)
				var fine := sin(ny * 20.0 + swirl * 1.5) * 0.22
				var bval := band + fine
				if bval > 0.42:
					col = accent
				elif bval < -0.28:
					col = secondary
				# Storm oval eye
				var eye_d := Vector2((nx - 0.18) * 1.1, (ny + 0.24) * 2.2).length()
				if eye_d < 0.22:
					col = accent.lightened(0.22)
			else:
				var n1 := sin(nx * 5.2 + float(seed_val % 31)) * cos(ny * 5.7 - float(seed_val % 19))
				var n2 := sin((nx * 11.4 - ny * 8.6) + s_f) * 0.35
				var n_val := n1 + n2
				if n_val > 0.38:
					col = accent
				elif n_val < -0.18:
					col = secondary
				# Polar ice cap hint on non-volcanic worlds
				if absf(ny) > 0.80 and (seed_val % 3) == 0:
					col = col.lerp(Color(0.88, 0.94, 1.0), 0.55)

			# Crisp 32-bit quantized shading + sunlit atmospheric Fresnel rim glow
			var q_shade := roundf(shade * 6.0) / 6.0
			var final_col := Color(
				clampf(col.r * q_shade, 0.0, 1.0),
				clampf(col.g * q_shade, 0.0, 1.0),
				clampf(col.b * q_shade, 0.0, 1.0),
				1.0
			)
			# Lit atmospheric rim highlight
			var fresnel := pow(1.0 - nz, 2.6)
			if fresnel > 0.32 and ndotl > 0.05:
				final_col = final_col.lerp(accent.lightened(0.35), clampf(fresnel * 0.45, 0.0, 0.45))
			# Crisp pixel-art dark rim border on shadow edge
			if dist > radius - 1.35:
				final_col = final_col.darkened(0.38)
			img.set_pixel(x, y, final_col)

	return ImageTexture.create_from_image(img)


static func _from_ascii(rows: Array, palette: Dictionary) -> ImageTexture:
	var h := rows.size()
	var w := String(rows[0]).length()
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	for y in range(h):
		var line: String = rows[y]
		for x in range(w):
			var ch := line.substr(x, 1) if x < line.length() else "."
			img.set_pixel(x, y, palette.get(ch, Color(0, 0, 0, 0)))
	return ImageTexture.create_from_image(img)
