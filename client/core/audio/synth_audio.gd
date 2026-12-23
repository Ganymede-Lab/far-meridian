extends Node
## Zero-asset procedural Retro-Terminal Synth Audio Engine (Autoload: SynthAudio).
## Generates crisp 16-bit PCM AudioStreamWAV buffers at startup — zero external files,
## zero buffer-underrun clicks, with smooth continuous loop channels (thruster, mining, scoop)
## and a persisted mute toggle.

const SAMPLE_RATE := 22050
const POOL_SIZE := 8
const BGM_PATH := "res://assets/audio/void-glider.mp3"
const BGM_TARGET_DB := -14.0

var muted: bool = false
var bgm_muted: bool = false
var sfx_volume: float = 0.85
var bgm_volume: float = 0.75
var mute_on_unfocus: bool = true
var _window_unfocused: bool = false
var _streams: Dictionary = {} # sfx_name -> AudioStreamWAV
var _pool: Array[AudioStreamPlayer] = []
var _pool_idx: int = 0

var _bgm_player: AudioStreamPlayer = null
var _bgm_stream: AudioStream = null
var _loop_combat_bgm: AudioStreamPlayer = null
var _combat_intensity: float = 0.0
var _combat_is_boss: bool = false

var _loop_thruster: AudioStreamPlayer
var _loop_mining: AudioStreamPlayer
var _loop_scoop: AudioStreamPlayer
var _loop_flare: AudioStreamPlayer
var _target_thruster: float = 0.0
var _target_thruster_pitch: float = 1.0
var _target_mining: float = 0.0
var _target_scoop: float = 0.0
var _target_flare: float = 0.0


func _ready() -> void:
	_build_sfx_bank()
	for _i in range(POOL_SIZE):
		var p := AudioStreamPlayer.new()
		p.bus = "Master"
		add_child(p)
		_pool.append(p)

	_loop_thruster = _make_loop_player(_make_thruster_loop())
	_loop_mining = _make_loop_player(_make_mining_loop())
	_loop_scoop = _make_loop_player(_make_scoop_loop())
	_loop_flare = _make_loop_player(_make_flare_ambient_loop())
	_loop_combat_bgm = _make_loop_player(_make_combat_tension_loop())

	if NetworkClient != null:
		muted = NetworkClient.audio_muted
		bgm_muted = NetworkClient.bgm_muted
		sfx_volume = NetworkClient.sfx_volume
		bgm_volume = NetworkClient.bgm_volume
		mute_on_unfocus = NetworkClient.mute_on_unfocus

	call_deferred("_setup_bgm_player")


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_window_unfocused = true
		_apply_master_focus_mute()
	elif what == NOTIFICATION_APPLICATION_FOCUS_IN:
		_window_unfocused = false
		_apply_master_focus_mute()


func _apply_master_focus_mute() -> void:
	if DisplayServer.get_name() == "headless":
		return
	var master_idx := AudioServer.get_bus_index("Master")
	if master_idx >= 0:
		AudioServer.set_bus_mute(master_idx, _window_unfocused and mute_on_unfocus)


func set_sfx_volume(vol: float) -> void:
	sfx_volume = clampf(vol, 0.0, 1.0)


func set_bgm_volume(vol: float) -> void:
	bgm_volume = clampf(vol, 0.0, 1.0)


func set_mute_on_unfocus(enabled: bool) -> void:
	mute_on_unfocus = enabled
	_apply_master_focus_mute()


func set_combat_intensity(level: float, is_boss: bool = false) -> void:
	_combat_intensity = clampf(level, 0.0, 1.0)
	_combat_is_boss = is_boss


func _sfx_vol_offset_db() -> float:
	if sfx_volume <= 0.005:
		return -80.0
	return clampf(linear_to_db(sfx_volume), -40.0, 2.0)


func _bgm_vol_offset_db() -> float:
	if bgm_volume <= 0.005:
		return -80.0
	return clampf(linear_to_db(bgm_volume), -40.0, 2.0)


func _load_bgm_stream(path: String) -> AudioStream:
	var stream: AudioStream = null
	if ResourceLoader.exists(path):
		var res := load(path)
		if res is AudioStream:
			stream = res
	if stream == null and FileAccess.file_exists(path):
		var bytes := FileAccess.get_file_as_bytes(path)
		if not bytes.is_empty():
			var mp3 := AudioStreamMP3.new()
			mp3.data = bytes
			mp3.loop = true
			stream = mp3
	if stream is AudioStreamMP3:
		(stream as AudioStreamMP3).loop = true
	return stream


func _setup_bgm_player() -> void:
	_bgm_stream = _load_bgm_stream(BGM_PATH)
	if _bgm_stream == null:
		return
	_bgm_player = AudioStreamPlayer.new()
	_bgm_player.stream = _bgm_stream
	_bgm_player.volume_db = -50.0
	_bgm_player.bus = "Master"
	add_child(_bgm_player)
	if DisplayServer.get_name() != "headless" and not bgm_muted:
		_bgm_player.play()


func set_bgm_muted(is_muted: bool) -> void:
	bgm_muted = is_muted
	if _bgm_player == null or DisplayServer.get_name() == "headless":
		return
	if not bgm_muted and not _bgm_player.playing:
		_bgm_player.volume_db = -42.0
		_bgm_player.play()


func _make_loop_player(wav: AudioStreamWAV) -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	p.stream = wav
	p.volume_db = -80.0
	p.bus = "Master"
	add_child(p)
	return p


func set_muted(is_muted: bool) -> void:
	muted = is_muted
	if muted:
		stop_loops()


func stop_loops() -> void:
	_target_thruster = 0.0
	_target_mining = 0.0
	_target_scoop = 0.0
	_target_flare = 0.0
	_combat_intensity = 0.0
	_combat_is_boss = false
	for p in [_loop_thruster, _loop_mining, _loop_scoop, _loop_flare, _loop_combat_bgm]:
		if p != null and p.playing:
			p.stop()


func set_continuous_loops(thruster_amt: float, thruster_pitch: float, mining_amt: float, scoop_amt: float, flare_amt: float = 0.0) -> void:
	_target_thruster = clampf(thruster_amt, 0.0, 1.0)
	_target_thruster_pitch = clampf(thruster_pitch, 0.55, 1.55)
	_target_mining = clampf(mining_amt, 0.0, 1.0)
	_target_scoop = clampf(scoop_amt, 0.0, 1.0)
	_target_flare = clampf(flare_amt, 0.0, 1.0)


func _process(delta: float) -> void:
	if DisplayServer.get_name() == "headless":
		return
	_update_bgm(delta)
	if muted or sfx_volume <= 0.005:
		for lp in [_loop_thruster, _loop_mining, _loop_scoop, _loop_flare]:
			if lp != null and lp.playing:
				lp.stop()
		return
	var sfx_off := _sfx_vol_offset_db()
	_update_loop(_loop_thruster, _target_thruster, -13.0 + sfx_off, _target_thruster_pitch, delta * 9.0)
	_update_loop(_loop_mining, _target_mining, -15.5 + sfx_off, 1.0, delta * 11.0)
	_update_loop(_loop_scoop, _target_scoop, -14.5 + sfx_off, 1.0, delta * 7.0)
	_update_loop(_loop_flare, _target_flare, -20.5 + sfx_off, 1.0, delta * 3.5)


func _update_bgm(delta: float) -> void:
	if DisplayServer.get_name() == "headless":
		return
	var bgm_off := _bgm_vol_offset_db()
	var silent_bgm := bgm_muted or bgm_volume <= 0.005
	if _bgm_player != null:
		if silent_bgm:
			if _bgm_player.playing:
				_bgm_player.volume_db = lerpf(_bgm_player.volume_db, -55.0, clampf(delta * 4.5, 0.0, 1.0))
				if _bgm_player.volume_db < -48.0:
					_bgm_player.stop()
		else:
			if not _bgm_player.playing:
				_bgm_player.volume_db = -44.0
				_bgm_player.play()
			# Gentle ducking during active solar flares & intense combat so synth tension stays crisp
			var duck_db := -3.5 * _target_flare - 4.2 * _combat_intensity
			var goal_db := BGM_TARGET_DB + bgm_off + duck_db
			_bgm_player.volume_db = lerpf(_bgm_player.volume_db, goal_db, clampf(delta * 2.2, 0.0, 1.0))
	# Dynamic Combat / Boss Tension Pulse Layer
	if _loop_combat_bgm != null:
		if silent_bgm or _combat_intensity <= 0.04:
			if _loop_combat_bgm.playing:
				_loop_combat_bgm.volume_db = lerpf(_loop_combat_bgm.volume_db, -56.0, clampf(delta * 2.5, 0.0, 1.0))
				if _loop_combat_bgm.volume_db < -48.0:
					_loop_combat_bgm.stop()
		else:
			var c_max := (-14.5 if _combat_is_boss else -17.5) + bgm_off
			var c_pitch := 1.08 if _combat_is_boss else 1.0
			_update_loop(_loop_combat_bgm, _combat_intensity, c_max, c_pitch, delta * 2.8)


func _update_loop(p: AudioStreamPlayer, amt: float, max_db: float, pitch: float, rate: float) -> void:
	if p == null:
		return
	if amt > 0.02:
		if not p.playing:
			p.volume_db = -42.0
			p.play()
		var goal_db := lerpf(-34.0, max_db, amt)
		p.volume_db = lerpf(p.volume_db, goal_db, clampf(rate, 0.0, 1.0))
		p.pitch_scale = lerpf(p.pitch_scale, pitch, clampf(rate, 0.0, 1.0))
	elif p.playing:
		p.volume_db = lerpf(p.volume_db, -55.0, clampf(rate * 1.4, 0.0, 1.0))
		if p.volume_db < -48.0:
			p.stop()


func _exit_tree() -> void:
	for p in _pool:
		if p != null:
			p.stop()
			p.stream = null
	for lp in [_loop_thruster, _loop_mining, _loop_scoop, _loop_flare, _loop_combat_bgm, _bgm_player]:
		if lp != null:
			lp.stop()
			lp.stream = null
	_streams.clear()


func play(sfx_name: String, volume_db: float = -6.0, pitch_scale: float = 1.0) -> void:
	if DisplayServer.get_name() == "headless":
		return
	if muted or sfx_volume <= 0.005 or not _streams.has(sfx_name) or _pool.is_empty():
		return
	var p: AudioStreamPlayer = _pool[_pool_idx]
	_pool_idx = (_pool_idx + 1) % _pool.size()
	p.stream = _streams[sfx_name]
	p.volume_db = volume_db + _sfx_vol_offset_db()
	p.pitch_scale = pitch_scale
	p.play()


func _build_sfx_bank() -> void:
	_streams["ui_click"] = _synth_tone(0.055, 760.0, 920.0, 0.28, "tri")
	_streams["ui_confirm"] = _synth_chord(0.18, [523.25, 659.25, 783.99], 0.26, 0.03)
	_streams["ui_error"] = _synth_tone(0.22, 230.0, 145.0, 0.34, "saw")
	_streams["blink_warp"] = _synth_warp_snap()
	_streams["hyper_warp"] = _synth_hyper_warp()
	_streams["dock_lock"] = _synth_dock_clunk(true)
	_streams["undock_launch"] = _synth_dock_clunk(false)
	_streams["mine_pop"] = _synth_chord(0.20, [620.0, 930.0, 1240.0], 0.28, 0.025)
	_streams["refuel_chime"] = _synth_chord(0.28, [440.0, 554.37, 659.25, 880.0], 0.25, 0.04)
	_streams["build_place"] = _synth_build(true)
	_streams["build_salvage"] = _synth_build(false)
	_streams["impact_thud"] = _synth_impact()
	_streams["flare_alarm"] = _synth_alarm()
	_streams["salvage_claim"] = _synth_chord(0.32, [392.0, 523.25, 659.25, 1046.5], 0.28, 0.045)
	_streams["planet_land"] = _synth_planet_land(true)
	_streams["planet_liftoff"] = _synth_planet_land(false)
	_streams["supercruise_engage"] = _synth_supercruise(true)
	_streams["supercruise_drop"] = _synth_supercruise(false)
	_streams["blaster_shot"] = _synth_tone(0.085, 1180.0, 310.0, 0.26, "saw")
	_streams["scatter_shot"] = _synth_tone(0.13, 640.0, 145.0, 0.34, "saw")
	_streams["turret_shot"] = _synth_tone(0.095, 860.0, 260.0, 0.24, "tri")
	_streams["fauna_hit"] = _synth_tone(0.075, 290.0, 130.0, 0.30, "tri")
	_streams["fauna_defeat"] = _synth_chord(0.24, [330.0, 440.0, 660.0], 0.25, 0.03)
	_streams["shield_hit"] = _synth_tone(0.14, 520.0, 190.0, 0.30, "sine")
	_streams["scanner_ping"] = _synth_chord(0.38, [680.0, 1020.0, 1360.0], 0.24, 0.055)
	_streams["railgun_shot"] = _synth_tone(0.18, 420.0, 68.0, 0.42, "saw")
	_streams["missile_launch"] = _synth_tone(0.26, 280.0, 740.0, 0.30, "tri")
	_streams["hulk_roar"] = _synth_hulk_roar()
	_streams["acid_whip"] = _synth_acid_whip()
	_streams["pdi_ignition"] = _synth_chord(0.36, [220.0, 330.0, 440.0, 659.25], 0.32, 0.04)
	_streams["contact_light"] = _synth_chord(0.42, [523.25, 659.25, 783.99, 1046.5], 0.30, 0.055)
	_streams["reentry_alarm"] = _synth_tone(0.16, 880.0, 620.0, 0.24, "saw")
	_streams["rock_fracture"] = _synth_tone(0.24, 175.0, 48.0, 0.42, "noise")
	_streams["cavern_drip"] = _synth_chord(0.48, [587.33, 880.0, 1174.66], 0.16, 0.11)


static func _pack_pcm16(samples: PackedFloat32Array, loop: bool = false) -> AudioStreamWAV:
	var n := samples.size()
	var bytes := PackedByteArray()
	bytes.resize(n * 2)
	for i in range(n):
		var v := clampi(int(roundf(clampf(samples[i], -1.0, 1.0) * 32767.0)), -32768, 32767)
		bytes[i * 2] = v & 0xFF
		bytes[i * 2 + 1] = (v >> 8) & 0xFF
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = SAMPLE_RATE
	wav.stereo = false
	wav.data = bytes
	if loop:
		wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
		wav.loop_begin = 0
		wav.loop_end = n
	return wav


static func _osc(phase: float, shape: String) -> float:
	match shape:
		"tri":
			return 2.0 * absf(2.0 * (phase / TAU - floor(phase / TAU + 0.5))) - 1.0
		"saw":
			return 2.0 * (phase / TAU - floor(phase / TAU + 0.5)) * 0.65
		_:
			return sin(phase)


static func _synth_tone(dur: float, f0: float, f1: float, amp: float, shape: String = "sine") -> AudioStreamWAV:
	var n := maxi(64, int(dur * SAMPLE_RATE))
	var out := PackedFloat32Array()
	out.resize(n)
	var ph := 0.0
	for i in range(n):
		var u := float(i) / float(n)
		var freq := lerpf(f0, f1, u)
		ph += TAU * freq / float(SAMPLE_RATE)
		var env := minf(u * 20.0, 1.0) * pow(1.0 - u, 1.6)
		out[i] = _osc(ph, shape) * amp * env
	return _pack_pcm16(out)


static func _synth_chord(dur: float, freqs: Array, amp: float, stagger_sec: float = 0.03) -> AudioStreamWAV:
	var n := maxi(128, int((dur + stagger_sec * freqs.size()) * SAMPLE_RATE))
	var out := PackedFloat32Array()
	out.resize(n)
	for fi in range(freqs.size()):
		var start_i := int(float(fi) * stagger_sec * SAMPLE_RATE)
		var freq := float(freqs[fi])
		var note_n := maxi(64, int(dur * SAMPLE_RATE))
		var ph := 0.0
		for j in range(note_n):
			var idx := start_i + j
			if idx >= n:
				break
			var u := float(j) / float(note_n)
			ph += TAU * freq / float(SAMPLE_RATE)
			var env := minf(u * 26.0, 1.0) * pow(1.0 - u, 1.9)
			out[idx] += (sin(ph) * 0.72 + _osc(ph * 2.0, "tri") * 0.28) * (amp / maxf(1.0, float(freqs.size()) * 0.55)) * env
	return _pack_pcm16(out)


static func _synth_warp_snap() -> AudioStreamWAV:
	var dur := 0.34
	var n := int(dur * SAMPLE_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var ph1 := 0.0
	var ph2 := 0.0
	var rng := RandomNumberGenerator.new()
	rng.seed = 404
	for i in range(n):
		var u := float(i) / float(n)
		var f1 := lerpf(980.0, 110.0, pow(u, 0.55))
		var f2 := lerpf(420.0, 1480.0, pow(u, 0.4))
		ph1 += TAU * f1 / float(SAMPLE_RATE)
		ph2 += TAU * f2 / float(SAMPLE_RATE)
		var snap := (rng.randf_range(-1.0, 1.0) * pow(maxf(0.0, 1.0 - u * 4.5), 2.0)) * 0.25
		var env := minf(u * 40.0, 1.0) * pow(1.0 - u, 1.5)
		out[i] = (sin(ph1) * 0.45 + _osc(ph2, "tri") * 0.22 + snap) * env
	return _pack_pcm16(out)


static func _synth_hyper_warp() -> AudioStreamWAV:
	var dur := 0.55
	var n := int(dur * SAMPLE_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var ph_a := 0.0
	var ph_b := 0.0
	var ph_c := 0.0
	for i in range(n):
		var u := float(i) / float(n)
		var rise := lerpf(1.0, 2.2, pow(u, 0.65))
		ph_a += TAU * (130.8 * rise) / float(SAMPLE_RATE)
		ph_b += TAU * (196.0 * rise) / float(SAMPLE_RATE)
		ph_c += TAU * (261.6 * rise) / float(SAMPLE_RATE)
		var env := minf(u * 14.0, 1.0) * pow(1.0 - u, 1.3)
		out[i] = (sin(ph_a) * 0.34 + _osc(ph_b, "tri") * 0.24 + sin(ph_c) * 0.20) * env
	return _pack_pcm16(out)


static func _synth_dock_clunk(is_dock: bool) -> AudioStreamWAV:
	var dur := 0.42 if is_dock else 0.62
	var n := int(dur * SAMPLE_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = 612 if is_dock else 713
	var lp := 0.0
	var prev_noise := 0.0
	var ph_sub := 0.0
	var ph_rail := 0.0
	var ph_chime := 0.0

	if is_dock:
		# 3-stage magnetic dock: tractor hum -> heavy clamp clunk -> pneumatic seal + confirm chime
		for i in range(n):
			var t := float(i) / float(SAMPLE_RATE)
			var raw_n := rng.randf_range(-1.0, 1.0)
			lp = lerpf(lp, raw_n, 0.14)
			var hp := raw_n - prev_noise
			prev_noise = raw_n

			var s := 0.0
			# 0.00..0.18s: heavy magnetic clamp thud
			if t < 0.20:
				var u := t / 0.20
				ph_sub += TAU * lerpf(130.0, 48.0, pow(u, 0.5)) / float(SAMPLE_RATE)
				var env := minf(u * 40.0, 1.0) * pow(1.0 - u, 1.9)
				s += (sin(ph_sub) * 0.48 + lp * 0.22) * env
			# 0.14..0.32s: brief pneumatic airlock seal hiss
			if t >= 0.14 and t < 0.34:
				var u := (t - 0.14) / 0.20
				var env := sin(u * PI)
				s += hp * 0.10 * env
			# 0.22..0.42s: clean cyan lock-confirm ping
			if t >= 0.22:
				var u := (t - 0.22) / 0.20
				ph_chime += TAU * 587.33 / float(SAMPLE_RATE)
				var env := minf(u * 30.0, 1.0) * pow(1.0 - u, 2.0)
				s += (sin(ph_chime) * 0.18 + sin(ph_chime * 1.5) * 0.09) * env
			out[i] = clampf(s, -0.9, 0.9)
	else:
		# 3-stage coherent flight-deck launch: clamp release + bay hiss -> clearance chime -> launch-rail thrust swell
		for i in range(n):
			var t := float(i) / float(SAMPLE_RATE)
			var raw_n := rng.randf_range(-1.0, 1.0)
			lp = lerpf(lp, raw_n, 0.12)
			var hp := raw_n - prev_noise
			prev_noise = raw_n

			var s := 0.0
			# 0.00..0.14s: mechanical clamp unlatch click + pneumatic bay-door hiss
			if t < 0.16:
				var u := t / 0.16
				ph_sub += TAU * lerpf(190.0, 88.0, u) / float(SAMPLE_RATE)
				var cl_env := minf(u * 50.0, 1.0) * pow(1.0 - u, 2.4)
				var hiss_env := sin(u * PI)
				s += sin(ph_sub) * 0.28 * cl_env + hp * 0.12 * hiss_env
			# 0.08..0.28s: crisp green-light runway clearance harmonic fifth
			if t >= 0.08 and t < 0.30:
				var u := (t - 0.08) / 0.22
				ph_chime += TAU * (440.0 if u < 0.45 else 659.25) / float(SAMPLE_RATE)
				var env := minf(u * 25.0, 1.0) * pow(1.0 - u, 1.8)
				s += (sin(ph_chime) * 0.16 + _osc(ph_chime * 2.0, "tri") * 0.06) * env
			# 0.16..0.62s: smooth launch-rail magnetic whoosh & thruster spool-up
			if t >= 0.16:
				var u := (t - 0.16) / 0.46
				var rail_f := lerpf(96.0, 240.0, pow(u, 0.75))
				ph_rail += TAU * rail_f / float(SAMPLE_RATE)
				var env := sin(pow(u, 0.7) * PI)
				s += (sin(ph_rail) * 0.26 + _osc(ph_rail * 1.5, "tri") * 0.08 + lp * 0.28) * env
			out[i] = clampf(s, -0.9, 0.9)

	return _pack_pcm16(out)


static func _synth_build(is_place: bool) -> AudioStreamWAV:
	var dur := 0.19
	var n := int(dur * SAMPLE_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var ph := 0.0
	for i in range(n):
		var u := float(i) / float(n)
		var f := lerpf(210.0, 480.0, u) if is_place else lerpf(460.0, 160.0, u)
		ph += TAU * f / float(SAMPLE_RATE)
		var env := minf(u * 36.0, 1.0) * pow(1.0 - u, 1.7)
		out[i] = (_osc(ph, "tri") * 0.34 + sin(ph * 0.5) * 0.24) * env
	return _pack_pcm16(out)


static func _synth_impact() -> AudioStreamWAV:
	var dur := 0.30
	var n := int(dur * SAMPLE_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var ph := 0.0
	var rng := RandomNumberGenerator.new()
	rng.seed = 909
	var lp := 0.0
	for i in range(n):
		var u := float(i) / float(n)
		var f := lerpf(135.0, 42.0, pow(u, 0.5))
		ph += TAU * f / float(SAMPLE_RATE)
		lp = lerpf(lp, rng.randf_range(-1.0, 1.0), 0.16)
		var env := minf(u * 45.0, 1.0) * pow(1.0 - u, 1.9)
		out[i] = (sin(ph) * 0.52 + lp * 0.35) * env
	return _pack_pcm16(out)


static func _synth_alarm() -> AudioStreamWAV:
	# Deep ominous low-pitch rumbled solar-flare danger horn (1.15s, two heavy sub-bass swells)
	var dur := 1.15
	var n := int(dur * SAMPLE_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = 944
	var lp := 0.0
	var ph_sub := 0.0
	var ph_horn := 0.0
	var ph_fifth := 0.0
	for i in range(n):
		var t := float(i) / float(SAMPLE_RATE)
		var u := t / dur
		lp = lerpf(lp, rng.randf_range(-1.0, 1.0), 0.045)
		# Two heavy ominous pulses: 0.00..0.52s and 0.58..1.15s
		var p_env := 0.0
		var base_f := 66.0
		if t < 0.52:
			var pu := t / 0.52
			p_env = sin(pow(pu, 0.65) * PI)
			base_f = lerpf(68.0, 56.0, pu)
		elif t >= 0.58:
			var pu := (t - 0.58) / 0.57
			p_env = sin(pow(pu, 0.65) * PI)
			base_f = lerpf(62.0, 48.0, pu)
		var tremor := 0.86 + 0.14 * sin(TAU * 9.5 * t)
		ph_sub += TAU * (base_f * 0.5) / float(SAMPLE_RATE)
		ph_horn += TAU * base_f / float(SAMPLE_RATE)
		ph_fifth += TAU * (base_f * 1.498) / float(SAMPLE_RATE)
		var horn := sin(ph_sub) * 0.42 + _osc(ph_horn, "saw") * 0.28 + _osc(ph_fifth, "tri") * 0.14
		var rumble := lp * 0.42
		out[i] = clampf((horn + rumble) * p_env * tremor * (1.0 - u * 0.15), -0.92, 0.92)
	return _pack_pcm16(out)


static func _synth_planet_land(is_landing: bool) -> AudioStreamWAV:
	var dur := 0.68 if is_landing else 0.62
	var n := int(dur * SAMPLE_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = 815 if is_landing else 816
	var lp := 0.0
	var prev_n := 0.0
	var ph_eng := 0.0
	var ph_thud := 0.0
	for i in range(n):
		var t := float(i) / float(SAMPLE_RATE)
		var raw_n := rng.randf_range(-1.0, 1.0)
		lp = lerpf(lp, raw_n, 0.10)
		var hp := raw_n - prev_n
		prev_n = raw_n
		var s := 0.0
		if is_landing:
			# 0.00..0.46s: retro-thruster atmospheric deceleration hiss & descending engine hum
			if t < 0.48:
				var u := t / 0.48
				ph_eng += TAU * lerpf(210.0, 68.0, pow(u, 0.7)) / float(SAMPLE_RATE)
				var env := sin(pow(u, 0.55) * PI)
				s += (sin(ph_eng) * 0.24 + lp * 0.34 + hp * 0.06) * env
			# 0.42..0.68s: heavy landing-gear strut touchdown thud + pneumatic settle
			if t >= 0.42:
				var u := (t - 0.42) / 0.26
				ph_thud += TAU * lerpf(115.0, 42.0, pow(u, 0.45)) / float(SAMPLE_RATE)
				var env := minf(u * 45.0, 1.0) * pow(1.0 - u, 2.0)
				s += (sin(ph_thud) * 0.50 + lp * 0.24) * env
		else:
			# 0.00..0.62s: ignition thump + rising orbital climb thruster roar
			var u := t / dur
			ph_eng += TAU * lerpf(72.0, 260.0, pow(u, 0.75)) / float(SAMPLE_RATE)
			var env := minf(u * 18.0, 1.0) * pow(1.0 - u, 0.85)
			s += (sin(ph_eng) * 0.26 + _osc(ph_eng * 1.5, "tri") * 0.10 + lp * 0.42) * env
		out[i] = clampf(s, -0.92, 0.92)
	return _pack_pcm16(out)


static func _make_seamless_noise(n: int, seed_val: int, lp_alpha: float, xfade_ratio: float = 0.22) -> PackedFloat32Array:
	# Generates filtered noise with equal-power overlap-add wrap so the loop boundary is 100% seamless!
	var xfade := clampi(int(float(n) * xfade_ratio), 64, floori(float(n) * 0.5))
	var total := n + xfade
	var raw := PackedFloat32Array()
	raw.resize(total)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val
	var lp := 0.0
	# Warm up filter briefly so sample 0 starts settled
	for _w in range(64):
		lp = lerpf(lp, rng.randf_range(-1.0, 1.0), lp_alpha)
	for i in range(total):
		lp = lerpf(lp, rng.randf_range(-1.0, 1.0), lp_alpha)
		raw[i] = lp
	var out := PackedFloat32Array()
	out.resize(n)
	for i in range(n):
		if i < xfade:
			var u := float(i) / float(xfade)
			var w_head := sin(u * PI * 0.5)
			var w_tail := cos(u * PI * 0.5)
			out[i] = raw[i] * w_head + raw[n + i] * w_tail
		else:
			out[i] = raw[i]
	return out


static func _make_thruster_loop() -> AudioStreamWAV:
	var dur := 2.0
	var n := int(dur * SAMPLE_RATE)
	var noise := _make_seamless_noise(n, 101, 0.075, 0.25)
	var out := PackedFloat32Array()
	out.resize(n)
	# Exact integer cycles over 2.0s (58 Hz = 116 cycles, 92 Hz = 184 cycles) -> zero phase discontinuity!
	var f1 := roundf(58.0 * dur) / dur
	var f2 := roundf(92.0 * dur) / dur
	for i in range(n):
		var t := float(i) / float(SAMPLE_RATE)
		var sub := sin(TAU * f1 * t) * 0.22 + sin(TAU * f2 * t) * 0.11
		out[i] = clampf(noise[i] * 0.62 + sub, -0.82, 0.82)
	return _pack_pcm16(out, true)


static func _make_mining_loop() -> AudioStreamWAV:
	var dur := 1.5
	var n := int(dur * SAMPLE_RATE)
	var noise := _make_seamless_noise(n, 202, 0.24, 0.24)
	var out := PackedFloat32Array()
	out.resize(n)
	var f_mod := roundf(18.0 * dur) / dur
	var f_beam := roundf(280.0 * dur) / dur
	for i in range(n):
		var t := float(i) / float(SAMPLE_RATE)
		var mod := 0.68 + 0.32 * sin(TAU * f_mod * t)
		var beam := _osc(TAU * f_beam * t, "tri") * 0.20 + sin(TAU * (f_beam * 2.0) * t) * 0.09
		out[i] = clampf((beam + noise[i] * 0.24) * mod, -0.75, 0.75)
	return _pack_pcm16(out, true)


static func _make_scoop_loop() -> AudioStreamWAV:
	var dur := 2.0
	var n := int(dur * SAMPLE_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var f_sh := roundf(4.5 * dur) / dur
	var f1 := roundf(146.5 * dur) / dur
	var f2 := roundf(220.0 * dur) / dur
	var f3 := roundf(330.0 * dur) / dur
	for i in range(n):
		var t := float(i) / float(SAMPLE_RATE)
		var shimmer := 0.78 + 0.22 * sin(TAU * f_sh * t)
		var hum := sin(TAU * f1 * t) * 0.24 + sin(TAU * f2 * t) * 0.15 + sin(TAU * f3 * t) * 0.08
		out[i] = hum * shimmer
	return _pack_pcm16(out, true)


static func _make_flare_ambient_loop() -> AudioStreamWAV:
	# Quiet, non-fatiguing deep geomagnetic rumble while a Solar Flare surge is active (no siren!)
	var dur := 2.5
	var n := int(dur * SAMPLE_RATE)
	var noise := _make_seamless_noise(n, 777, 0.035, 0.28)
	var out := PackedFloat32Array()
	out.resize(n)
	var f_swell := roundf(0.8 * dur) / dur
	var f_sub := roundf(44.0 * dur) / dur
	var f_warm := roundf(66.0 * dur) / dur
	for i in range(n):
		var t := float(i) / float(SAMPLE_RATE)
		var swell := 0.80 + 0.20 * sin(TAU * f_swell * t)
		var bed := sin(TAU * f_sub * t) * 0.26 + sin(TAU * f_warm * t) * 0.12
		out[i] = clampf((noise[i] * 0.65 + bed) * swell, -0.82, 0.82)
	return _pack_pcm16(out, true)


static func _synth_supercruise(engaging: bool) -> AudioStreamWAV:
	# Smooth harmonic slipstream sweep for Live Supercruise Overdrive
	var dur := 0.56 if engaging else 0.38
	var n := int(dur * SAMPLE_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var ph1 := 0.0
	var ph2 := 0.0
	for i in range(n):
		var u := float(i) / float(maxi(1, n - 1))
		var f1 := lerpf(110.0, 440.0, u * u) if engaging else lerpf(380.0, 92.0, sqrt(u))
		var f2 := f1 * 1.5
		ph1 += TAU * f1 / float(SAMPLE_RATE)
		ph2 += TAU * f2 / float(SAMPLE_RATE)
		var env := sin(PI * clampf(u, 0.0, 1.0)) * (1.0 - 0.15 * u)
		var sig := (sin(ph1) * 0.55 + _osc(ph2, "tri") * 0.32 + sin(ph1 * 0.5) * 0.25) * env * 0.42
		out[i] = clampf(sig, -0.88, 0.88)
	return _pack_pcm16(out, false)


static func _synth_hulk_roar() -> AudioStreamWAV:
	# Guttural armored-plate bristle + low sub-bass beast roar before Toxic Hulk charges
	var dur := 0.72
	var n := int(dur * SAMPLE_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = 9191
	var ph_growl := 0.0
	var ph_sub := 0.0
	var lp := 0.0
	for i in range(n):
		var u := float(i) / float(maxi(1, n - 1))
		var f_growl := lerpf(118.0, 46.0, pow(u, 0.65)) + sin(u * TAU * 14.0) * 14.0
		ph_growl += TAU * f_growl / float(SAMPLE_RATE)
		ph_sub += TAU * (f_growl * 0.5) / float(SAMPLE_RATE)
		var raw := rng.randf_range(-1.0, 1.0)
		lp = lerpf(lp, raw, 0.16)
		var bristle := (raw - lp) * 0.28 * pow(maxf(0.0, 1.0 - u * 2.2), 1.4)
		var env := minf(u * 16.0, 1.0) * pow(1.0 - u, 1.15)
		var sig := (_osc(ph_growl, "saw") * 0.44 + sin(ph_sub) * 0.38 + lp * 0.32 + bristle) * env
		out[i] = clampf(sig * 1.15, -0.92, 0.92)
	return _pack_pcm16(out, false)


static func _synth_acid_whip() -> AudioStreamWAV:
	# Venomous scorpion tail whip-crack + pressurized acid hiss
	var dur := 0.28
	var n := int(dur * SAMPLE_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = 9192
	var ph := 0.0
	var prev_n := 0.0
	for i in range(n):
		var u := float(i) / float(maxi(1, n - 1))
		var freq := lerpf(880.0, 190.0, pow(u, 0.45))
		ph += TAU * freq / float(SAMPLE_RATE)
		var rn := rng.randf_range(-1.0, 1.0)
		var hp := rn - prev_n
		prev_n = rn
		var env := minf(u * 35.0, 1.0) * pow(1.0 - u, 1.6)
		var crack := _osc(ph, "saw") * 0.38 * pow(maxf(0.0, 1.0 - u * 3.0), 1.5)
		var hiss := hp * 0.32 * env
		out[i] = clampf(crack + hiss, -0.9, 0.9)
	return _pack_pcm16(out, false)


static func _make_combat_tension_loop() -> AudioStreamWAV:
	# Seamless 120 BPM D-minor retro-terminal combat bass pulse + subtle tense arpeggio (4.0s exact loop)
	var dur := 4.0
	var n := int(dur * SAMPLE_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var bass_notes := [73.42, 73.42, 87.31, 82.41, 73.42, 73.42, 65.41, 69.30] # D2, F2, E2, C2, C#2
	var arp_notes := [293.66, 349.23, 440.00, 349.23, 293.66, 329.63, 440.00, 523.25] # Dm tension arp
	var ph_b := 0.0
	var ph_a := 0.0
	for i in range(n):
		var t := float(i) / float(SAMPLE_RATE)
		var step_16 := int(floor(t * 8.0)) # 8 eighth-notes per second = 16th pulses at 120 BPM
		var step_pos := fposmod(t * 8.0, 1.0)
		var b_freq: float = bass_notes[(step_16 >> 2) % bass_notes.size()]
		var a_freq: float = arp_notes[step_16 % arp_notes.size()]
		ph_b += TAU * b_freq / float(SAMPLE_RATE)
		ph_a += TAU * a_freq / float(SAMPLE_RATE)
		var b_env := pow(1.0 - step_pos, 1.65)
		var a_env := pow(1.0 - step_pos, 2.4) * (0.65 if (step_16 % 2 == 0) else 0.42)
		var kick := sin(TAU * lerpf(92.0, 36.0, minf(1.0, step_pos * 2.5)) * step_pos * 0.12) * pow(1.0 - step_pos, 4.0) * 0.34 if (step_16 % 4 == 0) else 0.0
		var bass := (sin(ph_b) * 0.42 + _osc(ph_b, "saw") * 0.14) * b_env
		var arp := _osc(ph_a, "tri") * 0.16 * a_env
		out[i] = clampf((bass + arp + kick) * 0.78, -0.88, 0.88)
	return _pack_pcm16(out, true)
