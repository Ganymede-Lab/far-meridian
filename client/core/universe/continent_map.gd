class_name ContinentMap
extends RefCounted
@warning_ignore_start("integer_division")
## Milestone 9.2+ — Vast Radius-Scaled N/S/E/W Torus-Wrapped Planetary Continents!
## - Moons:          512 x 512 tiles   (32x32 chunks,  4x4 Macro-Sectors)
## - Medium Planets: 1536 x 1536 tiles (96x96 chunks, 12x12 Macro-Sectors)
## - Large Planets:  2560 x 2560 tiles (160x160 chunks, 20x20 Macro-Sectors = 6.55M tiles!)
## - Seamless N/S/E/W wrap via posmod (0 visible seam, constant FPS, flat <180 KB RAM via LRU cache).
## - 100% preserves legacy Safe Colony Compound (0..23 x 0..17) as LZ-01 with ZERO RNG/save drift.
## - Lazy 128x128 Macro-Sectors stream 5 regional terrain archetypes, Regional Caves, Monoliths,
##   Signal Relay Towers (3-ping triangulation -> Hidden Apex Wreck Lair!), and active wild fauna!

const CHUNK_SIZE := 16
const MACRO_SIZE := 128 # 8x8 chunks per Macro-Sector
const MAX_CACHED_CHUNKS := 96

var universe_seed: int = 0
var gx: int = 0
var gy: int = 0
var body_index: int = 1
var biome_key: String = "rocky"
var size_class: String = "medium" # "moon", "medium", "large"
var map_w: int = 1536
var map_h: int = 1536
var chunks_x: int = 96
var chunks_y: int = 96
var macro_cols: int = 12
var macro_rows: int = 12

var safe_rect: Rect2i = Rect2i(0, 0, 24, 18)
var base_safe_tiles: Array = [] # 24x18 preserved from UniverseGenerator.generate_surface
var pad_tile: Vector2i = Vector2i(11, 9)
var pad_tiles: Array[Vector2i] = []
var gate_tiles: Array[Vector2i] = []
var cave_tile: Vector2i = Vector2i(5, 4)
var drop_zone_tile: Vector2i = Vector2i(31, 5)

var landing_zones: Array[Dictionary] = [] # Orbital-known LZs (LZ-01..LZ-05) spread across hemispheres
var apex_wreck_lairs: Array[Dictionary] = [] # 1-3 major hidden Apex Wreck Lairs (Toxic Hulk arenas!)

# Lazy 16x16 LRU Chunk Cache: Vector2i(cx, cy) -> chunk dict
var _chunks: Dictionary = {}
var _chunk_lru: Dictionary = {}
var _lru_tick: int = 0

# Lazy 128x128 Macro-Sector Cache: Vector2i(mx, my) -> sector dict
var _macros: Dictionary = {}

# Sparse runtime state overlays
var _tile_overrides: Dictionary = {} # wrapped Vector2i -> int (drilled tiles)
var _mined_node_ids: Dictionary = {} # node_id -> true
var _claimed_poi_ids: Dictionary = {} # poi_id -> true

const REGION_ARCHETYPES := [
	{"id": "open_plains", "label": "OPEN EXPEDITION FLATS", "ridge_thresh": 0.78, "boulder_rate": 0.014, "ore_bonus": 0, "danger": 1},
	{"id": "canyon_maze", "label": "CANYON MESA LABYRINTH", "ridge_thresh": 0.48, "boulder_rate": 0.026, "ore_bonus": 2, "danger": 2},
	{"id": "crater_basin", "label": "IMPACTOR CRATER BASIN", "ridge_thresh": 0.64, "boulder_rate": 0.022, "ore_bonus": 3, "danger": 2},
	{"id": "ruin_shelf", "label": "ANCIENT RUIN SHELF", "ridge_thresh": 0.68, "boulder_rate": 0.018, "ore_bonus": 2, "danger": 2},
	{"id": "toxic_fault", "label": "FRONTIER FAULT BADLANDS", "ridge_thresh": 0.56, "boulder_rate": 0.030, "ore_bonus": 4, "danger": 3},
]


static func build_for_planet(
	u_seed: int,
	s_gx: int,
	s_gy: int,
	b_idx: int,
	b_key: String = "rocky",
	body_radius: float = 128.0,
	is_moon: bool = false
) -> ContinentMap:
	var cm := ContinentMap.new()
	cm.universe_seed = u_seed
	cm.gx = s_gx
	cm.gy = s_gy
	cm.body_index = b_idx
	cm.biome_key = b_key

	# Radius-scaled world tiers (Moons 512x512, Medium 1536x1536, Large 2560x2560 = 6.55M tiles!)
	if is_moon or body_radius < 90.0:
		cm.size_class = "moon"
		cm.map_w = 512
		cm.map_h = 512
	elif body_radius < 138.0:
		cm.size_class = "medium"
		cm.map_w = 1536
		cm.map_h = 1536
	else:
		cm.size_class = "large"
		cm.map_w = 2560
		cm.map_h = 2560
	cm.chunks_x = cm.map_w / CHUNK_SIZE
	cm.chunks_y = cm.map_h / CHUNK_SIZE
	cm.macro_cols = cm.map_w / MACRO_SIZE
	cm.macro_rows = cm.map_h / MACRO_SIZE

	# 1. Generate exact legacy Safe Colony Compound (0..23 x 0..17) with ZERO RNG drift!
	var legacy := UniverseGenerator.generate_surface(u_seed, s_gx, s_gy, b_idx)
	cm.base_safe_tiles = legacy["tiles"]
	cm.pad_tile = legacy["pad_tile"]
	cm.pad_tiles = legacy["pad_tiles"]
	cm.gate_tiles = legacy["gate_tiles"]
	cm.cave_tile = legacy["cave_tile"]
	cm.drop_zone_tile = cm.wrap_tile(legacy["drop_zone_tile"])

	# 2. Deterministically place 5 Hemispheric Orbital Landing Zones across the vast globe!
	var prng := RandomNumberGenerator.new()
	prng.seed = UniverseGenerator.hash_coords(u_seed, s_gx * 73 + s_gy, b_idx * 193, 9201)

	var lz2_tile := cm.wrap_tile(Vector2i(int(cm.map_w * 0.25) + prng.randi_range(-32, 32), int(cm.map_h * 0.78) + prng.randi_range(-28, 28)))
	var lz3_tile := cm.wrap_tile(Vector2i(int(cm.map_w * 0.50) + prng.randi_range(-36, 36), int(cm.map_h * 0.18) + prng.randi_range(-28, 28)))
	var lz4_tile := cm.wrap_tile(Vector2i(int(cm.map_w * 0.72) + prng.randi_range(-36, 36), int(cm.map_h * 0.56) + prng.randi_range(-32, 32)))
	var lz5_tile := cm.wrap_tile(Vector2i(int(cm.map_w * 0.84) + prng.randi_range(-28, 28), int(cm.map_h * 0.22) + prng.randi_range(-28, 28)))

	cm.landing_zones = [
		{
			"id": "lz_01",
			"code": "LZ-01",
			"name": "Colony Compound",
			"region": "SAFE COLONY",
			"tile": cm.pad_tile,
			"pads": cm.pad_tiles.duplicate(),
			"is_safe": true,
			"disk_uv": cm.tile_to_disk_uv(cm.pad_tile),
		},
		{
			"id": "lz_02",
			"code": "LZ-02",
			"name": "Northern Ridge Basin",
			"region": "NORTHERN HEMISPHERE",
			"tile": lz2_tile,
			"pads": [lz2_tile, cm.wrap_tile(lz2_tile + Vector2i(2, 0))],
			"is_safe": false,
			"disk_uv": cm.tile_to_disk_uv(lz2_tile),
		},
		{
			"id": "lz_03",
			"code": "LZ-03",
			"name": "Far Meridian Steppe",
			"region": "ANTIPODEAN STEPPE",
			"tile": lz3_tile,
			"pads": [lz3_tile, cm.wrap_tile(lz3_tile + Vector2i(2, 0))],
			"is_safe": false,
			"disk_uv": cm.tile_to_disk_uv(lz3_tile),
		},
		{
			"id": "lz_04",
			"code": "LZ-04",
			"name": "Southern Crater Rim",
			"region": "SOUTHERN BASIN",
			"tile": lz4_tile,
			"pads": [lz4_tile, cm.wrap_tile(lz4_tile + Vector2i(2, 0))],
			"is_safe": false,
			"disk_uv": cm.tile_to_disk_uv(lz4_tile),
		},
		{
			"id": "lz_05",
			"code": "LZ-05",
			"name": "Frontier Fault Badlands",
			"region": "WESTERN FAULT",
			"tile": lz5_tile,
			"pads": [lz5_tile, cm.wrap_tile(lz5_tile + Vector2i(2, 0))],
			"is_safe": false,
			"disk_uv": cm.tile_to_disk_uv(lz5_tile),
		},
	]

	# 3. Place 1 Accessible Outlands Toxic Hulk Lair in Macro (0,0) + 1-3 Deep-Continent Apex Wreck Lairs!
	var near_wt := cm.wrap_tile(Vector2i(54 + prng.randi_range(-4, 6), 34 + prng.randi_range(-4, 6)))
	cm.apex_wreck_lairs.append({
		"id": "wreck_%d_%d_%d_outlands" % [s_gx, s_gy, b_idx],
		"name": "OUTLANDS TOXIC HULK LAIR",
		"tile": near_wt,
		"macro": Vector2i(0, 0),
		"credits": prng.randi_range(380, 520),
		"titanium": prng.randi_range(12, 20),
		"crystal": prng.randi_range(6, 10),
		"salvaged": false,
		"is_outlands_lair": true,
	})
	var lair_count := 1 if cm.size_class == "moon" else (2 if cm.size_class == "medium" else 3)
	for li in range(lair_count):
		var mx := clampi(int(roundf(float(cm.macro_cols) * (0.28 + float(li) * 0.28))) % cm.macro_cols, 1, maxi(1, cm.macro_cols - 1))
		var my := clampi(int(roundf(float(cm.macro_rows) * (0.35 + float(li) * 0.24))) % cm.macro_rows, 1, maxi(1, cm.macro_rows - 1))
		var wt := Vector2i(mx * MACRO_SIZE + 64 + prng.randi_range(-20, 20), my * MACRO_SIZE + 64 + prng.randi_range(-20, 20))
		wt = cm.wrap_tile(wt)
		cm.apex_wreck_lairs.append({
			"id": "wreck_%d_%d_%d_%d" % [s_gx, s_gy, b_idx, li],
			"name": "DOWNED CORVETTE LAIR #%d" % (li + 1),
			"tile": wt,
			"macro": Vector2i(wt.x / MACRO_SIZE, wt.y / MACRO_SIZE),
			"credits": prng.randi_range(420, 680) + li * 120,
			"titanium": prng.randi_range(16, 28),
			"crystal": prng.randi_range(8, 14),
			"salvaged": false,
		})

	return cm


func wrap_tile(t: Vector2i) -> Vector2i:
	return Vector2i(posmod(t.x, map_w), posmod(t.y, map_h))


func wrap_world_pos(p: Vector2, tile_size: float) -> Vector2:
	var pw := float(map_w) * tile_size
	var ph := float(map_h) * tile_size
	return Vector2(fposmod(p.x, pw), fposmod(p.y, ph))


func wrapped_tile_delta(from_t: Vector2i, to_t: Vector2i) -> Vector2:
	var dx := float(posmod(to_t.x - from_t.x + map_w / 2, map_w) - map_w / 2)
	var dy := float(posmod(to_t.y - from_t.y + map_h / 2, map_h) - map_h / 2)
	return Vector2(dx, dy)


func wrapped_world_delta(from_p: Vector2, to_p: Vector2, tile_size: float) -> Vector2:
	var pw := float(map_w) * tile_size
	var ph := float(map_h) * tile_size
	var dx := fposmod(to_p.x - from_p.x + pw * 0.5, pw) - pw * 0.5
	var dy := fposmod(to_p.y - from_p.y + ph * 0.5, ph) - ph * 0.5
	return Vector2(dx, dy)


func tile_to_disk_uv(tile: Vector2i) -> Vector2:
	var wt := wrap_tile(tile)
	# Center LZ-01 (11,9) near disk center while wrapping the full torus cleanly onto the globe preview
	var d := wrapped_tile_delta(pad_tile, wt)
	var nx := (d.x / (float(map_w) * 0.5)) * 0.76
	var ny := (d.y / (float(map_h) * 0.5)) * 0.76
	var v := Vector2(nx, ny)
	if v.length() > 0.80:
		v = v.normalized() * 0.80
	return v


func macro_coord_for_tile(tile: Vector2i) -> Vector2i:
	var wt := wrap_tile(tile)
	return Vector2i(wt.x / MACRO_SIZE, wt.y / MACRO_SIZE)


func macro_key(mc: Vector2i) -> String:
	return "%d,%d" % [posmod(mc.x, macro_cols), posmod(mc.y, macro_rows)]


func get_macro_sector(mc: Vector2i) -> Dictionary:
	var wmc := Vector2i(posmod(mc.x, macro_cols), posmod(mc.y, macro_rows))
	if _macros.has(wmc):
		return _macros[wmc]
	var sec := _generate_macro_sector(wmc)
	_macros[wmc] = sec
	return sec


func get_region_name(tile: Vector2i) -> String:
	var wt := wrap_tile(tile)
	if safe_rect.has_point(wt):
		return "SAFE COLONY (LZ-01)"
	for wl in apex_wreck_lairs:
		if wrapped_tile_delta(wt, wl["tile"]).length() < 18.0:
			return "☠ APEX WRECK LAIR — EXTREME THREAT"
	var sec := get_macro_sector(macro_coord_for_tile(wt))
	return "%s  [SEC %d,%d]" % [String(sec["label"]), int(sec["mx"]), int(sec["my"])]


func get_size_summary() -> String:
	var label := "MOON" if size_class == "moon" else ("MEDIUM WORLD" if size_class == "medium" else "LARGE CONTINENT")
	return "%s (%d×%d • N/S/E/W WRAP)" % [label, map_w, map_h]


func chunk_coord_for_tile(tile: Vector2i) -> Vector2i:
	var wt := wrap_tile(tile)
	return Vector2i(wt.x / CHUNK_SIZE, wt.y / CHUNK_SIZE)


func get_chunk(cc: Vector2i) -> Dictionary:
	var wcc := Vector2i(posmod(cc.x, chunks_x), posmod(cc.y, chunks_y))
	_lru_tick += 1
	if _chunks.has(wcc):
		_chunk_lru[wcc] = _lru_tick
		return _chunks[wcc]
	var ch := _generate_chunk(wcc)
	_chunks[wcc] = ch
	_chunk_lru[wcc] = _lru_tick
	_evict_lru_chunks()
	return ch


func _evict_lru_chunks() -> void:
	while _chunks.size() > MAX_CACHED_CHUNKS:
		var oldest_k: Vector2i = Vector2i(-1, -1)
		var oldest_tick := 2147483647
		for k in _chunk_lru.keys():
			var t := int(_chunk_lru[k])
			if t < oldest_tick:
				oldest_tick = t
				oldest_k = k
		if oldest_k.x < 0:
			break
		_chunks.erase(oldest_k)
		_chunk_lru.erase(oldest_k)


func ensure_chunks_for_rect(min_tx: int, max_tx: int, min_ty: int, max_ty: int) -> Array[Dictionary]:
	var c0x := floori(float(min_tx) / float(CHUNK_SIZE))
	var c1x := floori(float(max_tx) / float(CHUNK_SIZE))
	var c0y := floori(float(min_ty) / float(CHUNK_SIZE))
	var c1y := floori(float(max_ty) / float(CHUNK_SIZE))
	var out: Array[Dictionary] = []
	var seen: Dictionary = {}
	for cy in range(c0y, c1y + 1):
		for cx in range(c0x, c1x + 1):
			var wcc := Vector2i(posmod(cx, chunks_x), posmod(cy, chunks_y))
			if seen.has(wcc):
				continue
			seen[wcc] = true
			out.append(get_chunk(wcc))
	return out


func get_tile(tile: Vector2i) -> int:
	var wt := wrap_tile(tile)
	if _tile_overrides.has(wt):
		return int(_tile_overrides[wt])
	var cc := Vector2i(wt.x / CHUNK_SIZE, wt.y / CHUNK_SIZE)
	var ch := get_chunk(cc)
	var lx := wt.x - cc.x * CHUNK_SIZE
	var ly := wt.y - cc.y * CHUNK_SIZE
	var arr: PackedInt32Array = ch["tiles"]
	return arr[ly * CHUNK_SIZE + lx]


func fill_tile_window(x0: int, y0: int, win_w: int, win_h: int, out_buf: PackedInt32Array) -> PackedInt32Array:
	# Bulk-copy a wrapped tile rectangle into a flat PackedInt32Array using 1 get_chunk() per chunk (~12 calls vs 8,000/frame!).
	var total := win_w * win_h
	if out_buf.size() != total:
		out_buf.resize(total)
	var x1 := x0 + win_w - 1
	var y1 := y0 + win_h - 1
	var c0x := floori(float(x0) / float(CHUNK_SIZE))
	var c1x := floori(float(x1) / float(CHUNK_SIZE))
	var c0y := floori(float(y0) / float(CHUNK_SIZE))
	var c1y := floori(float(y1) / float(CHUNK_SIZE))
	var has_ov := not _tile_overrides.is_empty()
	for cy in range(c0y, c1y + 1):
		var wy_base := cy * CHUNK_SIZE
		var ry0 := maxi(y0, wy_base)
		var ry1 := mini(y1, wy_base + CHUNK_SIZE - 1)
		var wcy := posmod(cy, chunks_y)
		for cx in range(c0x, c1x + 1):
			var wx_base := cx * CHUNK_SIZE
			var rx0 := maxi(x0, wx_base)
			var rx1 := mini(x1, wx_base + CHUNK_SIZE - 1)
			var wcx := posmod(cx, chunks_x)
			var ch := get_chunk(Vector2i(wcx, wcy))
			var arr: PackedInt32Array = ch["tiles"]
			for y in range(ry0, ry1 + 1):
				var ly := y - wy_base
				var src_row := ly * CHUNK_SIZE
				var dst_row := (y - y0) * win_w - x0
				var wy_wrap := posmod(y, map_h)
				for x in range(rx0, rx1 + 1):
					var lx := x - wx_base
					var tv := arr[src_row + lx]
					if has_ov:
						var wt := Vector2i(posmod(x, map_w), wy_wrap)
						if _tile_overrides.has(wt):
							tv = int(_tile_overrides[wt])
					out_buf[dst_row + x] = tv
	return out_buf


func set_tile(tile: Vector2i, val: int) -> void:
	var wt := wrap_tile(tile)
	_tile_overrides[wt] = val
	var cc := Vector2i(wt.x / CHUNK_SIZE, wt.y / CHUNK_SIZE)
	if _chunks.has(cc):
		var lx := wt.x - cc.x * CHUNK_SIZE
		var ly := wt.y - cc.y * CHUNK_SIZE
		var arr: PackedInt32Array = _chunks[cc]["tiles"]
		arr[ly * CHUNK_SIZE + lx] = val
		_chunks[cc]["tiles"] = arr


func mark_node_mined(node_id: String) -> void:
	_mined_node_ids[node_id] = true
	for cc in _chunks.keys():
		for nd in _chunks[cc]["nodes"]:
			if String(nd["id"]) == node_id:
				nd["mined"] = true
				return


func mark_poi_claimed(poi_id: String) -> void:
	_claimed_poi_ids[poi_id] = true
	for wl in apex_wreck_lairs:
		if String(wl["id"]) == poi_id:
			wl["salvaged"] = true
	for mc in _macros.keys():
		var sec: Dictionary = _macros[mc]
		for rl in sec["relics"]:
			if String(rl["id"]) == poi_id:
				rl["scanned"] = true
		for st in sec["signal_towers"]:
			if String(st["id"]) == poi_id:
				st["scanned"] = true


func get_active_nodes_near(center_tile: Vector2i, radius_chunks: int = 1) -> Array[Dictionary]:
	var c0 := chunk_coord_for_tile(center_tile)
	var out: Array[Dictionary] = []
	for dy in range(-radius_chunks, radius_chunks + 1):
		for dx in range(-radius_chunks, radius_chunks + 1):
			var ch := get_chunk(c0 + Vector2i(dx, dy))
			for nd in ch["nodes"]:
				out.append(nd)
	return out


func get_nearby_macro_sectors(center_tile: Vector2i, radius_macros: int = 1) -> Array[Dictionary]:
	var m0 := macro_coord_for_tile(center_tile)
	var out: Array[Dictionary] = []
	var seen: Dictionary = {}
	for dy in range(-radius_macros, radius_macros + 1):
		for dx in range(-radius_macros, radius_macros + 1):
			var wmc := Vector2i(posmod(m0.x + dx, macro_cols), posmod(m0.y + dy, macro_rows))
			if seen.has(wmc):
				continue
			seen[wmc] = true
			out.append(get_macro_sector(wmc))
	return out


func get_nearest_unclaimed_wreck_lair(from_tile: Vector2i) -> Dictionary:
	var best: Dictionary = {}
	var best_d := 999999.0
	for wl in apex_wreck_lairs:
		if bool(wl.get("salvaged", false)):
			continue
		var d := wrapped_tile_delta(from_tile, wl["tile"]).length()
		if d < best_d:
			best_d = d
			best = wl
	return best


func get_all_landing_zones_with_fobs(outposts: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for lz in landing_zones:
		out.append(lz)
	var fob_idx := 1
	for op in outposts:
		if String(op.get("type", "")) == "fob_pad":
			var ft := wrap_tile(Vector2i(int(op.get("tile_x", 0)), int(op.get("tile_y", 0))))
			var owner := String(op.get("owner", "Pilot"))
			out.append({
				"id": "fob_%d_%d" % [ft.x, ft.y],
				"code": "FOB-%d" % fob_idx,
				"name": "%s Forward Pad" % owner,
				"region": "PLAYER FOB",
				"tile": ft,
				"pads": [ft],
				"is_safe": false,
				"is_fob": true,
				"disk_uv": tile_to_disk_uv(ft),
			})
			fob_idx += 1
	return out


func get_loaded_chunk_count() -> int:
	return _chunks.size()


func _generate_macro_sector(wmc: Vector2i) -> Dictionary:
	var mrng := RandomNumberGenerator.new()
	mrng.seed = UniverseGenerator.hash_coords(universe_seed, gx * 97 + gy + wmc.x * 313, body_index * 239 + wmc.y * 197, 9401)
	var arch_idx := 0 if (wmc == Vector2i(0, 0)) else (mrng.randi() % REGION_ARCHETYPES.size())
	var arch: Dictionary = REGION_ARCHETYPES[arch_idx]
	var base_x := wmc.x * MACRO_SIZE
	var base_y := wmc.y * MACRO_SIZE

	var caves: Array[Dictionary] = []
	var relics: Array[Dictionary] = []
	var towers: Array[Dictionary] = []
	var clear_rects: Array[Rect2i] = []
	var special_tiles: Dictionary = {}

	# Preserve LZ-01 Colony Cave & Colony Gates inside Macro (0,0)
	if wmc == Vector2i(0, 0):
		caves.append({
			"dungeon_id": 0,
			"id": "cave_0_0",
			"name": "Colony Seismic Cavern",
			"tile": cave_tile,
		})
		clear_rects.append(Rect2i(24, 5, 8, 10))
		clear_rects.append(Rect2i(drop_zone_tile.x - 3, drop_zone_tile.y - 3, 7, 7))
		special_tiles[drop_zone_tile] = 7
		# Second deeper cave in outer edge of Macro (0,0)
		var c0b := Vector2i(mrng.randi_range(58, 108), mrng.randi_range(54, 106))
		caves.append({
			"dungeon_id": 100 + wmc.x * 31 + wmc.y,
			"id": "cave_0_0_b",
			"name": "Outlands Fault Cavern",
			"tile": c0b,
		})
		clear_rects.append(Rect2i(c0b.x - 3, c0b.y - 2, 7, 7))
		special_tiles[c0b] = 3
		# Nearby Signal Relay Tower so players immediately discover the triangulation loop!
		var st0 := Vector2i(mrng.randi_range(44, 92), mrng.randi_range(16, 48))
		var st0_id := "sig_%d_%d_%d_0_0" % [gx, gy, body_index]
		towers.append({
			"id": st0_id,
			"name": "ORBITAL SIGNAL RELAY",
			"tile": st0,
			"scanned": _claimed_poi_ids.has(st0_id),
		})
		clear_rects.append(Rect2i(st0.x - 3, st0.y - 3, 7, 7))
	else:
		# Every outer 128x128 Macro-Sector has 1 unique Regional Seismic Cave Dungeon
		var ct := Vector2i(base_x + mrng.randi_range(18, 110), base_y + mrng.randi_range(18, 110))
		var did := absi(UniverseGenerator.hash_coords(universe_seed, wmc.x * 53 + gx, wmc.y * 71 + gy + body_index, 7717)) % 90000 + 1
		caves.append({
			"dungeon_id": did,
			"id": "cave_%d_%d" % [wmc.x, wmc.y],
			"name": "%s Cavern" % String(arch["label"]).split(" ")[0].capitalize(),
			"tile": ct,
		})
		clear_rects.append(Rect2i(ct.x - 3, ct.y - 2, 7, 7))
		special_tiles[ct] = 3

		# Each outer Macro-Sector has either an Ancient Monolith Relic OR a Signal Relay Tower!
		var pt := Vector2i(base_x + mrng.randi_range(16, 112), base_y + mrng.randi_range(16, 112))
		if pt.distance_to(ct) < 16.0:
			pt = Vector2i(base_x + ((pt.x - base_x + 48) % 96) + 16, base_y + ((pt.y - base_y + 48) % 96) + 16)
		if (wmc.x + wmc.y) % 2 == 0:
			var st_id := "sig_%d_%d_%d_%d_%d" % [gx, gy, body_index, wmc.x, wmc.y]
			towers.append({
				"id": st_id,
				"name": "SIGNAL RELAY TOWER",
				"tile": pt,
				"scanned": _claimed_poi_ids.has(st_id),
			})
		else:
			var rl_id := "relic_%d_%d_%d_%d_%d" % [gx, gy, body_index, wmc.x, wmc.y]
			relics.append({
				"id": rl_id,
				"tile": pt,
				"credits": mrng.randi_range(220, 440) + int(arch["danger"]) * 60,
				"crystal": mrng.randi_range(4, 9) + int(arch["ore_bonus"]),
				"scanned": _claimed_poi_ids.has(rl_id),
			})
		clear_rects.append(Rect2i(pt.x - 3, pt.y - 3, 7, 7))

	# Also clear any Hemispheric Landing Zones & Apex Wreck Lairs landing inside this Macro-Sector
	for li in range(1, landing_zones.size()):
		var lt: Vector2i = landing_zones[li]["tile"]
		if lt.x >= base_x and lt.x < base_x + MACRO_SIZE and lt.y >= base_y and lt.y < base_y + MACRO_SIZE:
			clear_rects.append(Rect2i(lt.x - 4, lt.y - 3, 10, 7))
			for lpt in landing_zones[li]["pads"]:
				special_tiles[wrap_tile(lpt)] = 2
	for wl in apex_wreck_lairs:
		var wt: Vector2i = wl["tile"]
		if wt.x >= base_x and wt.x < base_x + MACRO_SIZE and wt.y >= base_y and wt.y < base_y + MACRO_SIZE:
			clear_rects.append(Rect2i(wt.x - 6, wt.y - 6, 13, 13))

	# Clear immediately north of LZ-01 North Gate across the North wrap meridian!
	if wmc.x == 0 and wmc.y == macro_rows - 1:
		clear_rects.append(Rect2i(7, map_h - 6, 9, 6))

	return {
		"mx": wmc.x,
		"my": wmc.y,
		"archetype": String(arch["id"]),
		"label": String(arch["label"]),
		"ridge_thresh": float(arch["ridge_thresh"]),
		"boulder_rate": float(arch["boulder_rate"]),
		"ore_bonus": int(arch["ore_bonus"]),
		"danger": int(arch["danger"]),
		"caves": caves,
		"relics": relics,
		"signal_towers": towers,
		"clear_rects": clear_rects,
		"special_tiles": special_tiles,
	}


func _generate_chunk(wcc: Vector2i) -> Dictionary:
	var tiles := PackedInt32Array()
	tiles.resize(CHUNK_SIZE * CHUNK_SIZE)
	var nodes: Array[Dictionary] = []
	var props: Array[Dictionary] = []

	var base_x := wcc.x * CHUNK_SIZE
	var base_y := wcc.y * CHUNK_SIZE
	var mc := Vector2i(base_x / MACRO_SIZE, base_y / MACRO_SIZE)
	var sec := get_macro_sector(mc)
	var clear_rects: Array = sec["clear_rects"]
	var special_tiles: Dictionary = sec["special_tiles"]
	var r_thresh: float = float(sec["ridge_thresh"])
	var b_rate: float = float(sec["boulder_rate"])
	var ore_b: int = int(sec["ore_bonus"])
	var arch_id: String = String(sec["archetype"])

	var crng := RandomNumberGenerator.new()
	crng.seed = UniverseGenerator.hash_coords(universe_seed, gx * 67 + gy + wcc.x * 131, body_index * 211 + wcc.y * 97, 9277)

	# Seamless periodic frequencies (multiples of TAU/map_w) so terrain ridges wrap smoothly across N/S/E/W!
	var fx1 := TAU * float(macro_cols) * 1.0 / float(map_w)
	var fy1 := TAU * float(macro_rows) * 1.0 / float(map_h)
	var fx2 := TAU * float(macro_cols) * 2.0 / float(map_w)
	var fy2 := TAU * float(macro_rows) * 2.0 / float(map_h)
	var safe_w := safe_rect.size.x
	var safe_h := safe_rect.size.y

	for ly in range(CHUNK_SIZE):
		var wy := base_y + ly
		for lx in range(CHUNK_SIZE):
			var wx := base_x + lx
			var c := Vector2i(wx, wy)
			var t := 6
			if wx < safe_w and wy < safe_h:
				t = int(base_safe_tiles[wy][wx])
			elif special_tiles.has(c):
				t = int(special_tiles[c])
			else:
				var cleared := false
				for cr in clear_rects:
					if (cr as Rect2i).has_point(c):
						cleared = true
						break
				if cleared:
					t = 6
				else:
					# Periodic N/S/E/W wrapped terrain ridges shaped by the Macro-Sector's regional archetype!
					var p1 := sin(float(wx) * fx1 * 2.0 + float(body_index) * 1.3) * cos(float(wy) * fy1 * 2.0 - float(gx) * 0.7)
					var p2 := cos(float(wx) * fx2 + float(wy) * fy2 + float(gy) * 0.9) * 0.42
					var highway := (posmod(wx, MACRO_SIZE) >= 60 and posmod(wx, MACRO_SIZE) <= 66) or (posmod(wy, MACRO_SIZE) >= 60 and posmod(wy, MACRO_SIZE) <= 66)
					var is_mesa := false
					if not highway:
						if arch_id == "crater_basin":
							var cd := Vector2(float(posmod(wx, MACRO_SIZE) - 64), float(posmod(wy, MACRO_SIZE) - 64)).length()
							is_mesa = (cd > 40.0 and cd < 49.0 and (p1 + p2) > -0.15) or ((p1 + p2) > r_thresh + 0.08)
						else:
							is_mesa = (p1 + p2) > r_thresh
					var is_boulder := (not is_mesa) and (not highway) and (crng.randf() < b_rate)
					t = 1 if (is_mesa or is_boulder) else 6
			if _tile_overrides.has(c):
				t = int(_tile_overrides[c])
			tiles[ly * CHUNK_SIZE + lx] = t

	# Spawn 2 deterministic wild mineral outcrops per wild chunk (richer in deep & fault archetypes!)
	for _ni in range(2):
		for _try in range(8):
			var lx := crng.randi_range(1, CHUNK_SIZE - 2)
			var ly := crng.randi_range(1, CHUNK_SIZE - 2)
			var wx := base_x + lx
			var wy := base_y + ly
			var wc := Vector2i(wx, wy)
			if safe_rect.has_point(wc) or tiles[ly * CHUNK_SIZE + lx] != 6:
				continue
			var nid := "ow_%d_%d" % [wx, wy]
			var roll := crng.randf()
			var otype := "iron" if roll < (0.28 if ore_b >= 3 else 0.46) else ("titanium" if roll < 0.76 else "crystal")
			nodes.append({
				"id": nid,
				"tile": wc,
				"ore_type": otype,
				"hp": 1.0,
				"yield_amount": crng.randi_range(3, 6) + ore_b,
				"mined": _mined_node_ids.has(nid),
			})
			break

	# Spawn 6-10 regional biome props (Ruin Shelf spawns extra weathered pillars!)
	var prop_count := crng.randi_range(7, 11) if arch_id == "ruin_shelf" else crng.randi_range(5, 9)
	for _pi in range(prop_count):
		var lx := crng.randi_range(0, CHUNK_SIZE - 1)
		var ly := crng.randi_range(0, CHUNK_SIZE - 1)
		var wx := base_x + lx
		var wy := base_y + ly
		var wc := Vector2i(wx, wy)
		if tiles[ly * CHUNK_SIZE + lx] != 6 or safe_rect.has_point(wc):
			continue
		var pkind := 3 if (arch_id == "ruin_shelf" and crng.randf() < 0.42) else crng.randi_range(0, 2)
		props.append({
			"tile": wc,
			"kind": pkind,
		})

	return {
		"coord": wcc,
		"tiles": tiles,
		"nodes": nodes,
		"props": props,
	}
