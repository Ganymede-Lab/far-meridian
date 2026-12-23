extends RefCounted
## Modular Lagrange Space Station renderer & physicalized Docking Node geometry helper.
## Draws snap-socket 32-bit pixel-art modules, universal-clock construction scaffolding
## with dancing welding sparks, clickable open '+' sockets, Docking Pier runway chevrons,
## and exterior Citadel Capital Berth umbilical arms.

static var _stats_cache: Dictionary = {} # station_id -> {"sig": String, "stats": Dictionary}
static var _radius_cache: Dictionary = {} # station_id -> {"cnt": int, "r": float}
static var _drydock_cache: Dictionary = {} # station_id -> {"sig": String, "runs": Array[Dictionary]} (station-local offsets)


static func _get_cached_station_stats(station: Dictionary, now_sec: float) -> Dictionary:
	var sid := String(station.get("id", ""))
	if sid == "":
		return UniverseState.get_station_stats(station, now_sec)
	var mods: Array = station.get("modules", [])
	var ic_raw = station.get("interior_components", {})
	var res_raw = station.get("research", {})
	var ic_sz := (ic_raw as Dictionary).size() if ic_raw is Dictionary else 0
	var res_sz := (res_raw as Dictionary).size() if res_raw is Dictionary else 0
	var sig := "%d|%d|%d|%d" % [mods.size(), ic_sz, res_sz, int(now_sec)]
	var ent: Dictionary = _stats_cache.get(sid, {})
	if not ent.is_empty() and String(ent.get("sig", "")) == sig:
		return ent["stats"]
	var stats := UniverseState.get_station_stats(station, now_sec)
	if _stats_cache.size() > 64:
		_stats_cache.clear()
	_stats_cache[sid] = {"sig": sig, "stats": stats}
	return stats


static func cell_world_pos(station_pos: Vector2, cell_x: int, cell_y: int) -> Vector2:
	var cs := GameCatalog.STATION_CELL_PX
	return station_pos + Vector2(float(cell_x) * cs, float(cell_y) * cs)


static func get_station_radius(station: Dictionary) -> float:
	var sid := String(station.get("id", ""))
	var mods: Array = station.get("modules", [])
	if sid != "":
		var ent: Dictionary = _radius_cache.get(sid, {})
		if not ent.is_empty() and int(ent.get("cnt", -1)) == mods.size():
			return float(ent["r"])
	var cs := GameCatalog.STATION_CELL_PX
	var max_r := cs * 1.4
	for m in mods:
		var d := Vector2(float(m.get("cell_x", 0)) * cs, float(m.get("cell_y", 0)) * cs).length() + cs * 0.85
		if d > max_r:
			max_r = d
	if sid != "":
		if _radius_cache.size() > 64:
			_radius_cache.clear()
		_radius_cache[sid] = {"cnt": mods.size(), "r": max_r}
	return max_r


static func find_capship_drydocks(
	station: Dictionary,
	station_pos: Vector2,
	now_sec: float
) -> Array[Dictionary]:
	# Cache station-local drydock slipways per station_id + module count + second to avoid 60 Hz 39-module scans!
	var sid := String(station.get("id", ""))
	var mods: Array = station.get("modules", [])
	var sig := "%d|%d" % [mods.size(), int(now_sec)]
	if sid != "":
		var cached: Dictionary = _drydock_cache.get(sid, {})
		if not cached.is_empty() and String(cached.get("sig", "")) == sig:
			var local_runs: Array = cached["runs"]
			if local_runs.is_empty():
				return []
			var shifted: Array[Dictionary] = []
			for lr in local_runs:
				var d: Dictionary = lr.duplicate()
				d["p0"] = (lr["p0"] as Vector2) + station_pos
				d["p1"] = (lr["p1"] as Vector2) + station_pos
				d["center_pos"] = (lr["center_pos"] as Vector2) + station_pos
				d["bay_pos"] = (lr["bay_pos"] as Vector2) + station_pos
				d["approach_pos"] = (lr["approach_pos"] as Vector2) + station_pos
				shifted.append(d)
			return shifted

	# Detect every maximal straight horizontal or vertical run of capship_drydock modules in station-local space!
	var cs := GameCatalog.STATION_CELL_PX
	var dry_by_cell: Dictionary = {} # Vector2i -> Dictionary (module)
	for m in mods:
		if String(m.get("type", "")) == "capship_drydock":
			var c := Vector2i(int(m.get("cell_x", 0)), int(m.get("cell_y", 0)))
			dry_by_cell[c] = m
	if dry_by_cell.is_empty():
		if sid != "":
			if _drydock_cache.size() > 64:
				_drydock_cache.clear()
			_drydock_cache[sid] = {"sig": sig, "runs": []}
		return []

	# Build occupied-cell set so drydock mooring always chooses the clear open-space side deterministically!
	var occupied_cells: Dictionary = {}
	for m in mods:
		occupied_cells[Vector2i(int(m.get("cell_x", 0)), int(m.get("cell_y", 0)))] = true

	var local_out: Array[Dictionary] = []
	var used_runs: Dictionary = {}
	var multi_cells: Dictionary = {} # Cells belonging to any length >= 2 horizontal or vertical line

	var _append_run := func(segs: Array[Dictionary], built_cnt: int, axis_i: Vector2i) -> void:
		var first_c := Vector2i(int(segs[0].get("cell_x", 0)), int(segs[0].get("cell_y", 0)))
		var last_c := Vector2i(int(segs[segs.size() - 1].get("cell_x", 0)), int(segs[segs.size() - 1].get("cell_y", 0)))
		var rkey := "%d,%d->%d,%d" % [first_c.x, first_c.y, last_c.x, last_c.y]
		if used_runs.has(rkey):
			return
		used_runs[rkey] = true

		var p0 := cell_world_pos(Vector2.ZERO, first_c.x, first_c.y)
		var p1 := cell_world_pos(Vector2.ZERO, last_c.x, last_c.y)
		var mid_p := (p0 + p1) * 0.5
		var axis_v := Vector2(float(axis_i.x), float(axis_i.y))
		var perp_ia := Vector2i(-axis_i.y, axis_i.x)
		var perp_ib := -perp_ia
		var perp_a := Vector2(float(perp_ia.x), float(perp_ia.y))
		var perp_b := -perp_a
		# 1. Count nearby occupied station cells within 2 cells on each flank (prefer clear open space!)
		var occ_a := 0
		var occ_b := 0
		for seg in segs:
			var sc := Vector2i(int(seg.get("cell_x", 0)), int(seg.get("cell_y", 0)))
			for dist_k in [1, 2]:
				if occupied_cells.has(sc + perp_ia * dist_k):
					occ_a += 1
				if occupied_cells.has(sc + perp_ib * dist_k):
					occ_b += 1
		var moor_side := perp_a
		if occ_a < occ_b:
			moor_side = perp_a
		elif occ_b < occ_a:
			moor_side = perp_b
		else:
			# 2. Exact integer-coordinate outward distance from Core Hub (0,0) — zero float rounding jitter!
			var sum_x := first_c.x + last_c.x
			var sum_y := first_c.y + last_c.y
			var da_x := sum_x + perp_ia.x * 2
			var da_y := sum_y + perp_ia.y * 2
			var db_x := sum_x + perp_ib.x * 2
			var db_y := sum_y + perp_ib.y * 2
			var d2_a := da_x * da_x + da_y * da_y
			var d2_b := db_x * db_x + db_y * db_y
			moor_side = perp_a if d2_a >= d2_b else perp_b
		var mid_mod: Dictionary = segs[floori(float(segs.size()) * 0.5)]
		local_out.append({
			"module_id": String(mid_mod.get("id", "")),
			"length": segs.size(),
			"built_count": built_cnt,
			"ready": built_cnt >= 3,
			"p0": p0,
			"p1": p1,
			"center_pos": mid_p,
			"axis": axis_v,
			"moor_side": moor_side,
			"bay_pos": mid_p + moor_side * (cs * 0.5 + 48.0),
			"approach_pos": mid_p + moor_side * (cs * 0.5 + 128.0),
			"angle": axis_v.angle(),
			"is_capital_berth": false,
			"is_capship_drydock": true,
			"is_pier": false,
			"span_px": maxf(cs, p0.distance_to(p1) + cs),
		})

	# Pass 1: Maximal multi-segment lines (length >= 2) across both horizontal and vertical axes.
	for axis_i in [Vector2i(1, 0), Vector2i(0, 1)]:
		for cell_v in dry_by_cell.keys():
			var cell: Vector2i = cell_v
			if dry_by_cell.has(cell - axis_i):
				continue
			var segs: Array[Dictionary] = []
			var cells_in_run: Array[Vector2i] = []
			var built_cnt := 0
			var cur := cell
			while dry_by_cell.has(cur):
				var mod: Dictionary = dry_by_cell[cur]
				segs.append(mod)
				cells_in_run.append(cur)
				if UniverseState.get_station_module_progress(mod, now_sec) >= 1.0:
					built_cnt += 1
				cur += axis_i
			if segs.size() >= 2:
				for rc in cells_in_run:
					multi_cells[rc] = true
				_append_run.call(segs, built_cnt, axis_i)

	# Pass 2: Truly isolated 1-segment drydock pieces (not part of any horizontal or vertical line).
	for cell_v in dry_by_cell.keys():
		var cell: Vector2i = cell_v
		if multi_cells.has(cell):
			continue
		var mod: Dictionary = dry_by_cell[cell]
		var built_cnt := 1 if UniverseState.get_station_module_progress(mod, now_sec) >= 1.0 else 0
		var single_segs: Array[Dictionary] = [mod]
		_append_run.call(single_segs, built_cnt, Vector2i(1, 0))

	if sid != "":
		if _drydock_cache.size() > 64:
			_drydock_cache.clear()
		_drydock_cache[sid] = {"sig": sig, "runs": local_out}

	var runs: Array[Dictionary] = []
	for lr in local_out:
		var d: Dictionary = lr.duplicate()
		d["p0"] = (lr["p0"] as Vector2) + station_pos
		d["p1"] = (lr["p1"] as Vector2) + station_pos
		d["center_pos"] = (lr["center_pos"] as Vector2) + station_pos
		d["bay_pos"] = (lr["bay_pos"] as Vector2) + station_pos
		d["approach_pos"] = (lr["approach_pos"] as Vector2) + station_pos
		runs.append(d)
	return runs


static func find_best_dock_node(
	station: Dictionary,
	station_pos: Vector2,
	is_carrier: bool,
	now_sec: float,
	ship_pos: Vector2 = Vector2.INF,
	preferred_module_id: String = "",
	is_capship: bool = false,
	occupied_module_ids: Dictionary = {}
) -> Dictionary:
	var cs := GameCatalog.STATION_CELL_PX
	var has_ship_pos := ship_pos.is_finite()
	if is_capship:
		# Sovereign Capital Ships ONLY moor at a completed 3+ segment Capital Drydock Slipway!
		var best_dry: Dictionary = {}
		var best_dry_d2 := INF
		for dd in find_capship_drydocks(station, station_pos, now_sec):
			if not bool(dd["ready"]):
				continue
			if preferred_module_id != "" and String(dd.get("module_id", "")) == preferred_module_id:
				return dd
			var d2 := (dd["bay_pos"] as Vector2).distance_squared_to(ship_pos) if has_ship_pos else 0.0
			if best_dry.is_empty() or (has_ship_pos and d2 < best_dry_d2):
				best_dry = dd
				best_dry_d2 = d2
		return best_dry

	var best_pier: Dictionary = {}
	var best_pier_d2 := INF
	var best_free_berth: Dictionary = {}
	var best_free_berth_d2 := INF
	var best_berth: Dictionary = {}
	var best_berth_d2 := INF
	var core_node: Dictionary = {}

	for m in station.get("modules", []):
		if UniverseState.get_station_module_progress(m, now_sec) < 1.0:
			continue
		var mtype := String(m.get("type", ""))
		var sp: Dictionary = GameCatalog.STATION_MODULES.get(mtype, {})
		if not bool(sp.get("is_dock", false)):
			continue
		var mid := String(m.get("id", ""))
		var cx := int(m.get("cell_x", 0))
		var cy := int(m.get("cell_y", 0))
		var rot := ((int(m.get("rot", 0)) % 4) + 4) % 4
		var ang := float(rot) * PI * 0.5
		var fwd := Vector2.RIGHT.rotated(ang)
		var cpos := cell_world_pos(station_pos, cx, cy)

		if bool(sp.get("is_capital_berth", false)):
			var occ_cnt := int(occupied_module_ids.get(mid, 0))
			var tandem_shift := fwd * (76.0 * float(occ_cnt)) if (is_carrier and occ_cnt > 0) else Vector2.ZERO
			var node := {
				"module_id": mid,
				"bay_pos": cpos + fwd * (cs * 0.55 + 34.0) + tandem_shift, # Exterior umbilical clamp position for Citadel hull!
				"approach_pos": cpos + fwd * (cs * 0.55 + 88.0) + tandem_shift,
				"angle": ang,
				"is_capital_berth": true,
				"is_pier": false,
				"tandem_slot": occ_cnt,
			}
			if is_carrier and preferred_module_id != "" and mid == preferred_module_id:
				return node
			var d2 := (node["bay_pos"] as Vector2).distance_squared_to(ship_pos) if has_ship_pos else 0.0
			if occ_cnt == 0 and (best_free_berth.is_empty() or (has_ship_pos and d2 < best_free_berth_d2)):
				best_free_berth = node
				best_free_berth_d2 = d2
			if best_berth.is_empty() or (has_ship_pos and d2 < best_berth_d2):
				best_berth = node
				best_berth_d2 = d2
		elif mtype == "docking_pier":
			var node := {
				"module_id": mid,
				"bay_pos": cpos + fwd * 4.0,
				"approach_pos": cpos + fwd * (cs * 0.5 + 44.0),
				"angle": ang,
				"is_capital_berth": false,
				"is_pier": true,
			}
			if not is_carrier and preferred_module_id != "" and mid == preferred_module_id:
				return node
			var d2 := (node["bay_pos"] as Vector2).distance_squared_to(ship_pos) if has_ship_pos else 0.0
			if best_pier.is_empty() or (has_ship_pos and d2 < best_pier_d2):
				best_pier = node
				best_pier_d2 = d2
		elif mtype == "core_hub":
			core_node = {
				"module_id": mid,
				"bay_pos": cpos,
				"approach_pos": cpos + Vector2(56.0, 0.0),
				"angle": 0.0,
				"is_capital_berth": false,
				"is_pier": false,
			}

	if is_carrier:
		if not best_free_berth.is_empty():
			return best_free_berth
		if not best_berth.is_empty():
			return best_berth
		# Citadel can still moor near Core Hub even before a Capital Berth is built!
		if not core_node.is_empty():
			var fallback := core_node.duplicate()
			var moor_dir := Vector2.RIGHT
			if has_ship_pos and ship_pos.distance_squared_to(station_pos) > 4.0:
				moor_dir = (ship_pos - station_pos).normalized()
			fallback["bay_pos"] = station_pos + moor_dir * (get_station_radius(station) + 48.0)
			fallback["approach_pos"] = station_pos + moor_dir * (get_station_radius(station) + 96.0)
			fallback["angle"] = moor_dir.angle()
			fallback["is_capital_berth"] = true
			return fallback
		return {}

	if not best_pier.is_empty():
		return best_pier
	return core_node


static func find_jump_gate_exit_node(station: Dictionary, station_pos: Vector2, now_sec: float) -> Dictionary:
	var cs := GameCatalog.STATION_CELL_PX
	for m in station.get("modules", []):
		if String(m.get("type", "")) != "jump_gate":
			continue
		if UniverseState.get_station_module_progress(m, now_sec) < 1.0:
			continue
		var cx := int(m.get("cell_x", 0))
		var cy := int(m.get("cell_y", 0))
		var rot := ((int(m.get("rot", 0)) % 4) + 4) % 4
		var ang := float(rot) * PI * 0.5
		var fwd := Vector2.RIGHT.rotated(ang)
		var gpos := cell_world_pos(station_pos, cx, cy) + fwd * 3.0
		return {
			"valid": true,
			"gate_pos": gpos,
			"exit_pos": gpos + fwd * (cs * 0.5 + 128.0),
			"angle": ang,
			"fwd": fwd,
		}
	var st_r := get_station_radius(station)
	return {
		"valid": true,
		"gate_pos": station_pos,
		"exit_pos": station_pos + Vector2(st_r + 110.0, 0.0),
		"angle": 0.0,
		"fwd": Vector2.RIGHT,
	}


static func draw_station(
	canvas: CanvasItem,
	station: Dictionary,
	station_pos: Vector2,
	now_sec: float,
	camera_zoom: float,
	label_scale: float,
	line_w: float,
	is_near_dock: bool,
	dock_ready: bool,
	active_dock_phase: String,
	architect_active: bool,
	selected_build_type: String,
	hover_world_pos: Vector2,
	salvage_mode: bool
) -> void:
	var cs := GameCatalog.STATION_CELL_PX
	var half := cs * 0.5
	var font := ThemeDB.fallback_font
	var t_ms := float(Time.get_ticks_msec()) * 0.005
	var pulse := 0.5 + 0.5 * sin(t_ms)
	var stn_r := get_station_radius(station)
	var dock_ring_r := stn_r + 22.0

	# 1. Outer docking approach zone ring
	var ring_col := Color(0.32, 1.0, 0.68, 0.65) if (is_near_dock and dock_ready) else (Color(1.0, 0.78, 0.24, 0.55) if is_near_dock else Color(0.32, 0.84, 1.0, 0.22))
	canvas.draw_arc(station_pos, dock_ring_r, 0.0, TAU, 48, ring_col, 1.8, true)

	# 2. Draw all modules (completed 32-bit art + animated scaffolding for under-construction sections!)
	var modules: Array = station.get("modules", [])
	for m in modules:
		var mtype := String(m.get("type", "corridor"))
		var cx := int(m.get("cell_x", 0))
		var cy := int(m.get("cell_y", 0))
		var rot := ((int(m.get("rot", 0)) % 4) + 4) % 4
		var ang := float(rot) * PI * 0.5
		var mpos := cell_world_pos(station_pos, cx, cy)
		var prog := UniverseState.get_station_module_progress(m, now_sec)
		var tex := PixelSprites.make_station_module_texture(mtype)

		canvas.draw_set_transform(mpos, ang, Vector2.ONE)
		if prog >= 1.0:
			canvas.draw_texture_rect(tex, Rect2(-half, -half, cs, cs), false)
			# Module-specific live retro-terminal details
			if mtype == "security_spire":
				var sweep_a := t_ms * 0.9
				canvas.draw_arc(Vector2.ZERO, cs * 0.72, sweep_a, sweep_a + 1.1, 12, Color(0.32, 0.94, 1.0, 0.55), 1.8, true)
				canvas.draw_line(Vector2.ZERO, Vector2.RIGHT.rotated(sweep_a + 1.1) * (cs * 0.72), Color(0.32, 0.94, 1.0, 0.42), 1.4)
			elif mtype == "docking_pier":
				var launching := (active_dock_phase == "exiting")
				var ch_col := Color(0.32, 1.0, 0.64) if launching else Color(0.32, 0.92, 1.0)
				# Illuminated bay throat + animated approach chevrons
				canvas.draw_line(Vector2(half - 2.0, -7.0), Vector2(half - 2.0, 7.0), Color(ch_col.r, ch_col.g, ch_col.b, 0.75 + pulse * 0.20), 2.8)
				if is_near_dock or active_dock_phase != "":
					for ci in range(3):
						var ph := fmod(t_ms * 1.1 + float(ci) * 0.33, 1.0)
						var rx := lerpf(half + 6.0, half + 40.0, ph if launching else (1.0 - ph))
						var ca := sin(ph * PI) * 0.85
						var ds := 4.5 if launching else -4.5
						canvas.draw_polyline(PackedVector2Array([
							Vector2(rx - ds, -6.0), Vector2(rx + ds, 0.0), Vector2(rx - ds, 6.0)
						]), Color(ch_col.r, ch_col.g, ch_col.b, ca), 1.8, true)
					var ap := half + 44.0
					canvas.draw_polyline(PackedVector2Array([
						Vector2(ap, -5.0), Vector2(ap + 5.0, 0.0), Vector2(ap, 5.0), Vector2(ap - 5.0, 0.0), Vector2(ap, -5.0)
					]), Color(ch_col.r, ch_col.g, ch_col.b, 0.75), 1.5, true)
			elif mtype == "citadel_berth":
				# Exterior Capital Umbilical clamp guide beams
				var bcol := Color(0.35, 0.92, 1.0, 0.45 + pulse * 0.30)
				canvas.draw_line(Vector2(half, -13.0), Vector2(half + 26.0, -16.0), bcol, 2.0)
				canvas.draw_line(Vector2(half, 13.0), Vector2(half + 26.0, 16.0), bcol, 2.0)
				canvas.draw_circle(Vector2(half + 26.0, -16.0), 2.5, Color(1.0, 0.82, 0.28, 0.85))
				canvas.draw_circle(Vector2(half + 26.0, 16.0), 2.5, Color(1.0, 0.82, 0.28, 0.85))
			elif mtype == "trade_concourse":
				# Glowing emerald-gold holo-ticker market beacon on Trade Concourse dome
				canvas.draw_arc(Vector2.ZERO, 9.5 + pulse * 2.0, 0.0, TAU, 16, Color(1.0, 0.84, 0.28, 0.55 + pulse * 0.25), 1.6, true)
				canvas.draw_circle(Vector2.ZERO, 3.2, Color(0.28, 0.96, 0.64, 0.78 + pulse * 0.20))
			elif mtype == "jump_gate":
				# Rotating Quantum Jump Gate aperture ring & shimmering event horizon!
				var ga := t_ms * 1.15
				var center_g := Vector2(3.0, 0.0)
				canvas.draw_circle(center_g, 8.5 + pulse * 2.0, Color(0.58, 0.34, 1.0, 0.24 + pulse * 0.14))
				canvas.draw_circle(center_g, 4.5 + pulse * 1.2, Color(0.32, 0.94, 1.0, 0.45 + pulse * 0.20))
				canvas.draw_arc(center_g, 13.5, ga, ga + 1.85, 14, Color(0.66, 0.42, 1.0, 0.85), 2.2, true)
				canvas.draw_arc(center_g, 13.5, ga + PI, ga + PI + 1.85, 14, Color(0.32, 0.94, 1.0, 0.85), 2.2, true)
			elif mtype == "core_hub":
				canvas.draw_circle(Vector2.ZERO, 3.0 + pulse * 1.5, Color(0.32, 0.94, 1.0, 0.55))

			# Salvage hover highlight
			if architect_active and salvage_mode and mtype != "core_hub" and hover_world_pos.distance_to(mpos) < half:
				canvas.draw_rect(Rect2(-half, -half, cs, cs), Color(1.0, 0.24, 0.20, 0.34))
				canvas.draw_rect(Rect2(-half, -half, cs, cs), Color(1.0, 0.36, 0.28, 0.95), false, 2.2)
		else:
			# --- Animated Universal-Clock Construction Scaffolding! ---
			var vis_w := maxf(2.0, cs * prog)
			# Partially assembled holographic/materializing pixel module from left socket outward
			canvas.draw_texture_rect_region(
				tex,
				Rect2(-half, -half, vis_w, cs),
				Rect2(0.0, 0.0, float(tex.get_width()) * prog, float(tex.get_height())),
				Color(0.75, 0.95, 1.0, 0.78)
			)
			# Retro-terminal steel truss wireframe scaffold box + cross-bracing
			var sc_col := Color(1.0, 0.76, 0.24, 0.65)
			canvas.draw_rect(Rect2(-half, -half, cs, cs), Color(0.06, 0.09, 0.14, 0.32))
			canvas.draw_rect(Rect2(-half, -half, cs, cs), sc_col, false, 1.5)
			canvas.draw_line(Vector2(-half, -half), Vector2(half, half), Color(sc_col.r, sc_col.g, sc_col.b, 0.28), 1.0)
			canvas.draw_line(Vector2(-half, half), Vector2(half, -half), Color(sc_col.r, sc_col.g, sc_col.b, 0.28), 1.0)
			# Pulsing amber corner construction beacons
			var b_alpha := 0.45 + 0.55 * pulse
			for corner in [Vector2(-half, -half), Vector2(half, -half), Vector2(-half, half), Vector2(half, half)]:
				canvas.draw_circle(corner, 2.4, Color(1.0, 0.78, 0.22, b_alpha))
			# Dancing cyan/white welding arc sparks along the active assembly seam!
			var seam_x := -half + vis_w
			var weld_y := sin(t_ms * 4.5 + float(cx * 3 + cy * 5)) * (half * 0.65)
			canvas.draw_circle(Vector2(seam_x, weld_y), 3.6, Color(0.45, 0.94, 1.0, 0.85))
			canvas.draw_circle(Vector2(seam_x, weld_y), 1.8, Color(1.0, 1.0, 0.95, 0.95))
			for _sp in range(2):
				var sa := randf_range(0.0, TAU)
				var sp_end := Vector2(seam_x, weld_y) + Vector2(cos(sa), sin(sa)) * randf_range(4.0, 11.0)
				canvas.draw_line(Vector2(seam_x, weld_y), sp_end, Color(1.0, 0.88, 0.45, 0.85), 1.2)
		canvas.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

		if prog < 1.0 and font != null:
			var rem_s := maxi(1, int(ceil((1.0 - prog) * float(m.get("build_duration_sec", 15.0)))))
			var pct := int(roundf(prog * 100.0))
			canvas.draw_string(font, mpos + Vector2(-18.0, -half - 5.0), "%d%% %ds" % [pct, rem_s], HORIZONTAL_ALIGNMENT_LEFT, -1, 9, Color(1.0, 0.85, 0.35))

	# 2.5 Fused Multi-Segment Sovereign Capital Drydock Slipways (3+ contiguous drydock gantries!)
	var drydocks := find_capship_drydocks(station, station_pos, now_sec)
	for dd in drydocks:
		var p0: Vector2 = dd["p0"]
		var p1: Vector2 = dd["p1"]
		var mid_p: Vector2 = dd["center_pos"]
		var axis_v: Vector2 = dd["axis"]
		var moor_s: Vector2 = dd["moor_side"]
		var bay_p: Vector2 = dd["bay_pos"]
		var span_px: float = float(dd["span_px"])
		var ready: bool = bool(dd["ready"])
		var bcnt: int = int(dd["built_count"])
		var dlen: int = int(dd["length"])
		var col := Color(0.76, 0.48, 1.0, 0.72 + pulse * 0.22) if ready else Color(1.0, 0.76, 0.28, 0.58 + pulse * 0.20)
		canvas.draw_line(p0 - axis_v * (half * 0.6), p1 + axis_v * (half * 0.6), col, 3.0, true)
		if ready:
			var h_span := span_px * 0.48
			var slip_a := bay_p - axis_v * h_span
			var slip_b := bay_p + axis_v * h_span
			for frac in [-0.75, 0.0, 0.75]:
				var f: float = float(frac)
				var gp: Vector2 = mid_p + axis_v * (h_span * f)
				var bp: Vector2 = bay_p + axis_v * (h_span * f)
				canvas.draw_line(gp + moor_s * half, bp - moor_s * 16.0, Color(0.35, 0.92, 1.0, 0.45 + pulse * 0.28), 2.2, true)
				canvas.draw_circle(bp - moor_s * 16.0, 3.0, Color(0.82, 0.56, 1.0, 0.90))
			canvas.draw_line(slip_a - moor_s * 26.0, slip_b - moor_s * 26.0, Color(0.76, 0.48, 1.0, 0.38), 1.6, true)
			canvas.draw_line(slip_a + moor_s * 26.0, slip_b + moor_s * 26.0, Color(0.76, 0.48, 1.0, 0.38), 1.6, true)
			if font != null and camera_zoom > 0.20:
				var lbl := "❖ CAPITAL DRYDOCK (%d-SEG READY)" % bcnt
				var tw := font.get_string_size(lbl, HORIZONTAL_ALIGNMENT_LEFT, -1, 10).x
				var lpos := bay_p + moor_s * 36.0
				if moor_s.x < -0.5:
					lpos = Vector2(bay_p.x + moor_s.x * 34.0 - tw, bay_p.y + 4.0)
				elif moor_s.x > 0.5:
					lpos = Vector2(bay_p.x + moor_s.x * 34.0, bay_p.y + 4.0)
				else:
					lpos = Vector2(bay_p.x - tw * 0.5, bay_p.y + moor_s.y * 38.0)
				canvas.draw_string(font, lpos, lbl, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0.84, 0.64, 1.0, 0.92))
		elif font != null and camera_zoom > 0.22:
			var need_more := maxi(0, 3 - dlen)
			var status_s := ("DRYDOCK %d/3 — SNAP %d MORE IN LINE" % [dlen, need_more]) if need_more > 0 else ("DRYDOCK ASSEMBLING (%d/3)..." % bcnt)
			var sw := font.get_string_size(status_s, HORIZONTAL_ALIGNMENT_LEFT, -1, 9).x
			var spos_l := mid_p + moor_s * 30.0
			if moor_s.x < -0.5:
				spos_l = Vector2(mid_p.x + moor_s.x * 26.0 - sw, mid_p.y + 4.0)
			elif moor_s.x > 0.5:
				spos_l = Vector2(mid_p.x + moor_s.x * 26.0, mid_p.y + 4.0)
			else:
				spos_l = Vector2(mid_p.x - sw * 0.5, mid_p.y + moor_s.y * 30.0)
			canvas.draw_string(font, spos_l, status_s, HORIZONTAL_ALIGNMENT_LEFT, -1, 9, Color(1.0, 0.82, 0.36, 0.90))

	# 3. Clickable Open Snap-Socket '+' Nodes & Reserved Ship Clearance Zones when Architect Build Mode is open!
	if architect_active and not salvage_mode:
		# Draw subtle hatched exterior keep-out zones reserved for Citadel Berths, Docking Piers, Jump Gates & Drydocks!
		var reserved_clr := UniverseState.get_station_reserved_clearance(station)
		for rc_cell in reserved_clr.keys():
			var rpos := cell_world_pos(station_pos, int((rc_cell as Vector2i).x), int((rc_cell as Vector2i).y))
			var zcol := Color(1.0, 0.62, 0.24, 0.20)
			canvas.draw_rect(Rect2(rpos - Vector2(half - 3.0, half - 3.0), Vector2(cs - 6.0, cs - 6.0)), Color(1.0, 0.56, 0.18, 0.06))
			canvas.draw_rect(Rect2(rpos - Vector2(half - 3.0, half - 3.0), Vector2(cs - 6.0, cs - 6.0)), zcol, false, 1.0)
			canvas.draw_line(rpos + Vector2(-half + 5.0, -half + 5.0), rpos + Vector2(half - 5.0, half - 5.0), zcol, 1.0)

		var open_sockets := UniverseState.get_station_open_sockets(station, now_sec, selected_build_type)
		var can_aff := selected_build_type != "" and UniverseState.can_afford_station_module(selected_build_type, String(station.get("id", "")))
		for sk in open_sockets:
			var spos := cell_world_pos(station_pos, int(sk["cell_x"]), int(sk["cell_y"]))
			var srot := float(int(sk["rot"])) * PI * 0.5
			var is_hov := hover_world_pos.distance_to(spos) < half
			var col := Color(0.32, 1.0, 0.64, 0.90) if (is_hov and can_aff) else (Color(1.0, 0.35, 0.28, 0.85) if (is_hov and selected_build_type != "") else Color(0.35, 0.90, 1.0, 0.48 + pulse * 0.32))
			canvas.draw_set_transform(spos, srot, Vector2.ONE)
			if is_hov and selected_build_type != "":
				var gtex := PixelSprites.make_station_module_texture(selected_build_type)
				canvas.draw_texture_rect(gtex, Rect2(-half, -half, cs, cs), false, Color(col.r, col.g, col.b, 0.55))
			canvas.draw_rect(Rect2(-half + 2.0, -half + 2.0, cs - 4.0, cs - 4.0), Color(col.r, col.g, col.b, 0.12 if not is_hov else 0.24))
			canvas.draw_rect(Rect2(-half + 2.0, -half + 2.0, cs - 4.0, cs - 4.0), col, false, 2.0 if is_hov else 1.4)
			# Crisp '+' center crosshair
			canvas.draw_line(Vector2(-6.0, 0.0), Vector2(6.0, 0.0), col, 1.8)
			canvas.draw_line(Vector2(0.0, -6.0), Vector2(0.0, 6.0), col, 1.8)
			canvas.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
			# Preview new module's own required exterior clearance zone on hover!
			if is_hov and selected_build_type != "":
				var req_clr := StationDomain.get_module_clearance_cells(selected_build_type, int(sk["cell_x"]), int(sk["cell_y"]), int(sk["rot"]))
				for qcell in req_clr:
					var qpos := cell_world_pos(station_pos, qcell.x, qcell.y)
					canvas.draw_rect(Rect2(qpos - Vector2(half - 3.0, half - 3.0), Vector2(cs - 6.0, cs - 6.0)), Color(0.32, 0.96, 0.85, 0.14))
					canvas.draw_rect(Rect2(qpos - Vector2(half - 3.0, half - 3.0), Vector2(cs - 6.0, cs - 6.0)), Color(0.32, 0.96, 0.85, 0.60), false, 1.2)

	# 3.5 Milestone 8.2 — 8-Hour Station Reinforcement Protection Dome!
	var reinf_rem := UniverseState.get_station_reinforcement_remaining(station, now_sec)
	if reinf_rem > 0.0:
		var dome_r := stn_r + 22.0
		canvas.draw_circle(station_pos, dome_r, Color(0.28, 0.90, 1.0, 0.09 + pulse * 0.05))
		canvas.draw_arc(station_pos, dome_r, 0.0, TAU, 48, Color(0.98, 0.84, 0.32, 0.72 + pulse * 0.22), 2.6, true)

	# 4. Zoomed-out tactical hexagon marker + Station Name & Status Tag
	if camera_zoom < 0.28:
		var hr := clampf(15.0 / maxf(camera_zoom, 0.055), 42.0, 260.0)
		var hex_pts := PackedVector2Array()
		for hi in range(7):
			var ha := float(hi) * TAU / 6.0
			hex_pts.append(station_pos + Vector2(cos(ha), sin(ha)) * hr)
		canvas.draw_polyline(hex_pts, Color(0.35, 0.92, 1.0, 0.90), line_w, true)

	if font != null:
		var sc := clampf(label_scale, 0.9, 4.2)
		var stats := _get_cached_station_stats(station, now_sec)
		var title := "❖ %s" % String(station.get("name", "STATION")).to_upper()
		if is_near_dock:
			title += " [%s]" % InputBindings.hint("F", "A")
		TerminalUI.draw_scaled_text(canvas, font, station_pos + Vector2(-46.0 * sc, stn_r + 18.0 * sc), title, 11, sc, Color(0.55, 0.95, 1.0))
		var b_cnt := int(stats["building_count"])
		var sub := ""
		var sub_col := Color(0.76, 0.88, 0.98, 0.78)
		if reinf_rem > 0.0:
			var rh := floori(reinf_rem / 3600.0)
			var rm := floori(fmod(reinf_rem, 3600.0) / 60.0)
			sub = "⛨ REINFORCED %dh %02dm (INVULNERABLE)" % [rh, rm]
			sub_col = Color(0.98, 0.86, 0.34, 0.96)
		elif b_cnt > 0:
			sub = "BUILDING %d SECTION(S)..." % b_cnt
			sub_col = Color(1.0, 0.84, 0.30, 0.92)
		else:
			sub = "PWR %+d • SEC %d • %d MODS" % [int(stats["net_power"]), int(stats["security"]), int(stats["completed_count"])]
		TerminalUI.draw_scaled_text(canvas, font, station_pos + Vector2(-46.0 * sc, stn_r + 31.0 * sc), sub, 9, sc, sub_col)
