extends Node2D
## Real-Time PixelPlanets-Style Celestial Visual Layer for SolarSystem.
## Reads every body's exact 5-stop color ramp & sub-biome traits from `PlanetAppearance`
## so what you see from orbit matches 1:1 when you land on the Surface or descend into Caves!

const PLANET_SHADER := preload("res://core/visuals/pixel_planet.gdshader")
const RING_SHADER := preload("res://core/visuals/pixel_ring.gdshader")
const STAR_SHADER := preload("res://core/visuals/pixel_star.gdshader")
const PlanetAppearanceScript := preload("res://core/visuals/planet_appearance.gd")

const BIOME_TO_MODE: Dictionary = {
	"rocky": 0,
	"ice": 1,
	"volcanic": 2,
	"lush": 3,
	"crystal": 4,
	"gas_giant": 5,
}

static var _shared_white_tex: ImageTexture = null
var _white_tex: ImageTexture = null
var _body_nodes: Array[Dictionary] = []
var locked_body_index: int = -1


func _ready() -> void:
	z_index = -10
	_ensure_white_texture()


func _ensure_white_texture() -> void:
	if _shared_white_tex == null:
		var img := Image.create(1, 1, false, Image.FORMAT_RGBA8)
		img.set_pixel(0, 0, Color.WHITE)
		_shared_white_tex = ImageTexture.create_from_image(img)
	_white_tex = _shared_white_tex


func clear_bodies() -> void:
	for entry in _body_nodes:
		var root_n: Node2D = entry.get("root")
		if root_n != null and is_instance_valid(root_n):
			root_n.queue_free()
	_body_nodes.clear()


func rebuild_for_system(bodies: Array, universe_seed: int, gx: int, gy: int) -> void:
	_ensure_white_texture()
	clear_bodies()
	for i in range(bodies.size()):
		var b: Dictionary = bodies[i]
		var r := float(b.get("radius", 60.0))
		var is_star := bool(b.get("is_star", false))
		var biome := String(b.get("biome", "rocky"))
		var has_rings := bool(b.get("has_rings", false))

		var root_n := Node2D.new()
		add_child(root_n)

		if is_star:
			var star_rng := RandomNumberGenerator.new()
			star_rng.seed = UniverseGenerator.hash_coords(universe_seed, gx, gy, 73000 + i * 197)
			var star_sp := Sprite2D.new()
			star_sp.texture = _white_tex
			var star_sz := r * 4.40
			star_sp.scale = Vector2(star_sz, star_sz)
			var smat := ShaderMaterial.new()
			smat.shader = STAR_SHADER
			var c_prim: Color = b.get("primary_color", Color(1.0, 0.92, 0.72))
			var c_sec: Color = b.get("secondary_color", Color(1.0, 0.62, 0.22))
			var c_acc: Color = b.get("accent_color", Color(1.0, 0.98, 0.88))
			# Preserve exact pixel density on the star disk while accommodating the wider 4.4x prominence canvas
			smat.set_shader_parameter("pixels", clampf(r * 0.86, 220.0, 396.0))
			smat.set_shader_parameter("seed", star_rng.randf_range(1.0, 99.0))
			smat.set_shader_parameter("flare_intensity", 0.0)
			smat.set_shader_parameter("col_core", c_acc.lightened(0.28))
			smat.set_shader_parameter("col_mid", c_prim)
			smat.set_shader_parameter("col_flare", c_sec)
			smat.set_shader_parameter("col_edge", c_sec.darkened(0.32))
			star_sp.material = smat
			root_n.add_child(star_sp)
			_body_nodes.append({
				"index": i,
				"is_star": true,
				"root": root_n,
				"star_mat": smat,
				"planet_mat": null,
				"ring_back_mat": null,
				"ring_front_mat": null,
			})
			continue

		# Pull exact shared orbital + surface sub-biome appearance!
		var app: Dictionary = PlanetAppearanceScript.get_body_appearance(universe_seed, gx, gy, i, biome)
		var cols: Array = app["cols"]
		var rng := RandomNumberGenerator.new()
		rng.seed = UniverseGenerator.hash_coords(universe_seed, gx, gy, 79000 + i * 313)

		var px_res := clampf(r * 0.95, 64.0, 196.0)
		var b_seed := float(app["shader_seed"])
		var rot_ang := float(app["rot_angle"])
		var spin_spd := float(app["spin_dir"]) * float(app["spin_speed_abs"])
		var detail_sc := float(app["detail_scale"])
		var cloud_cov := 0.0
		if biome == "lush":
			cloud_cov = rng.randf_range(0.32, 0.62)
		elif biome == "ice":
			cloud_cov = rng.randf_range(0.10, 0.34)
		elif String(app["weather"]) == "smog":
			cloud_cov = rng.randf_range(0.24, 0.45)
		elif biome == "crystal" and rng.randf() < 0.35:
			cloud_cov = rng.randf_range(0.12, 0.28)

		var show_rings := has_rings or (biome == "gas_giant" and rng.randf() < 0.45) or ((biome == "ice" or biome == "crystal") and r >= 120.0 and rng.randf() < 0.16)
		var ring_back_mat: ShaderMaterial = null
		var ring_front_mat: ShaderMaterial = null

		if show_rings:
			var r_tilt := rng.randf_range(0.24, 0.42)
			var r_rot := rng.randf_range(-0.72, 0.72)
			var r_in := rng.randf_range(0.54, 0.62)
			var r_out := rng.randf_range(0.88, 0.98)
			var ring_sz := r * 3.85
			var ring_px := clampf(px_res * 1.45, 96.0, 240.0)
			var ring_seed := rng.randf_range(1.0, 180.0)

			var back_sp := Sprite2D.new()
			back_sp.texture = _white_tex
			back_sp.scale = Vector2(ring_sz, ring_sz)
			back_sp.z_index = 0
			ring_back_mat = _make_ring_material(ring_px, ring_seed, r_tilt, r_rot, r_in, r_out, 0.0, cols)
			back_sp.material = ring_back_mat
			root_n.add_child(back_sp)

			var front_sp := Sprite2D.new()
			front_sp.texture = _white_tex
			front_sp.scale = Vector2(ring_sz, ring_sz)
			front_sp.z_index = 2
			ring_front_mat = _make_ring_material(ring_px, ring_seed, r_tilt, r_rot, r_in, r_out, 1.0, cols)
			front_sp.material = ring_front_mat
			root_n.add_child(front_sp)

		var pl_sp := Sprite2D.new()
		pl_sp.texture = _white_tex
		var pl_sz := r * 2.08
		pl_sp.scale = Vector2(pl_sz, pl_sz)
		pl_sp.z_index = 1
		var pmat := ShaderMaterial.new()
		pmat.shader = PLANET_SHADER
		pmat.set_shader_parameter("pixels", px_res)
		pmat.set_shader_parameter("seed", b_seed)
		pmat.set_shader_parameter("rot_angle", rot_ang)
		pmat.set_shader_parameter("spin_speed", spin_spd)
		pmat.set_shader_parameter("cloud_cover", cloud_cov)
		pmat.set_shader_parameter("cloud_speed", spin_spd * 1.55)
		pmat.set_shader_parameter("detail_scale", detail_sc)
		pmat.set_shader_parameter("dither_strength", 1.0)
		pmat.set_shader_parameter("biome_mode", int(BIOME_TO_MODE.get(biome, 0)))
		pmat.set_shader_parameter("light_dir", Vector2(-0.707, -0.707))
		pmat.set_shader_parameter("col_0", cols[0])
		pmat.set_shader_parameter("col_1", cols[1])
		pmat.set_shader_parameter("col_2", cols[2])
		pmat.set_shader_parameter("col_3", cols[3])
		pmat.set_shader_parameter("col_4", cols[4])
		pmat.set_shader_parameter("accent_col", cols[5])
		pl_sp.material = pmat
		root_n.add_child(pl_sp)

		_body_nodes.append({
			"index": i,
			"is_star": false,
			"root": root_n,
			"planet_mat": pmat,
			"ring_back_mat": ring_back_mat,
			"ring_front_mat": ring_front_mat,
		})


func _make_ring_material(px: float, r_seed: float, tilt: float, rot: float, r_in: float, r_out: float, front_flag: float, cols: Array) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = RING_SHADER
	m.set_shader_parameter("pixels", px)
	m.set_shader_parameter("seed", r_seed)
	m.set_shader_parameter("ring_tilt", tilt)
	m.set_shader_parameter("ring_rot", rot)
	m.set_shader_parameter("inner_radius", r_in)
	m.set_shader_parameter("outer_radius", r_out)
	m.set_shader_parameter("is_front", front_flag)
	m.set_shader_parameter("light_dir", Vector2(-0.707, -0.707))
	m.set_shader_parameter("col_0", cols[0])
	m.set_shader_parameter("col_1", cols[1])
	m.set_shader_parameter("col_2", cols[2])
	m.set_shader_parameter("col_3", cols[3])
	m.set_shader_parameter("col_4", cols[4])
	return m


static func compute_parallax_offset(body: Dictionary, body_pos: Vector2, cam_pos: Vector2, cam_zoom: float) -> Vector2:
	# Celestial depth plane beneath the orbital ship/station layer:
	# Stars remain locked 1:1 to their true thermal/corona physics origin, while planets & moons
	# gently parallax beneath stations & ships in close flight view and snap back onto orbital rings at map zoom!
	if bool(body.get("is_star", false)):
		return Vector2.ZERO
	var zoom_w := clampf((cam_zoom - 0.045) / 0.18, 0.0, 1.0)
	if zoom_w <= 0.001:
		return Vector2.ZERO
	var is_moon := int(body.get("parent_index", 0)) > 0
	var depth := 0.032 if is_moon else 0.048
	var r := float(body.get("radius", 100.0))
	var raw_off := (cam_pos - body_pos) * (depth * zoom_w)
	return raw_off.limit_length(r * (0.40 if is_moon else 0.45))


func update_positions(bodies: Array, sim_time: float, cam_pos: Vector2 = Vector2.ZERO, cam_zoom: float = 0.02) -> void:
	if _body_nodes.is_empty():
		return
	var star_pos := UniverseGenerator.get_body_position(bodies, 0, sim_time) if not bodies.is_empty() else Vector2.ZERO
	var vp_half := (get_viewport_rect().size / maxf(cam_zoom, 0.01)) * 0.62
	var can_cull := vp_half.x > 64.0 and vp_half.y > 64.0
	for entry in _body_nodes:
		var idx: int = int(entry["index"])
		if idx < 0 or idx >= bodies.size():
			continue
		var b: Dictionary = bodies[idx]
		var pos := UniverseGenerator.get_body_position(bodies, idx, sim_time)
		var vpos := pos if (idx == locked_body_index) else (pos + compute_parallax_offset(b, pos, cam_pos, cam_zoom))
		var root_n: Node2D = entry["root"]
		var vis_r := float(b.get("radius", 60.0)) * (2.5 if bool(entry["is_star"]) else (2.2 if entry.get("ring_front_mat") != null else 1.45))
		var in_view := true
		if can_cull:
			in_view = absf(vpos.x - cam_pos.x) <= (vp_half.x + vis_r) and absf(vpos.y - cam_pos.y) <= (vp_half.y + vis_r)
		if root_n != null and is_instance_valid(root_n):
			root_n.visible = in_view
			if not in_view:
				continue
			root_n.position = vpos
		if not bool(entry["is_star"]):
			var to_star := star_pos - pos
			var ldir := to_star.normalized() if to_star.length_squared() > 1.0 else Vector2(-0.707, -0.707)
			var pmat: ShaderMaterial = entry["planet_mat"]
			if pmat != null:
				pmat.set_shader_parameter("light_dir", ldir)
			var rb: ShaderMaterial = entry["ring_back_mat"]
			if rb != null:
				rb.set_shader_parameter("light_dir", ldir)
			var rf: ShaderMaterial = entry["ring_front_mat"]
			if rf != null:
				rf.set_shader_parameter("light_dir", ldir)


func set_star_flare_intensity(val: float) -> void:
	for entry in _body_nodes:
		if bool(entry.get("is_star", false)):
			var smat: ShaderMaterial = entry.get("star_mat")
			if smat != null:
				smat.set_shader_parameter("flare_intensity", clampf(val, 0.0, 1.0))
