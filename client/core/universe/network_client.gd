extends Node
## Autoload singleton communicating with the Live Universe Server over HTTP REST
## and real-time WebSocket co-op rooms (/ws). Gracefully degrades to offline mode.

signal connection_changed(is_online: bool)
signal ws_connection_changed(is_connected: bool)
signal room_peers_changed()
signal room_event_received(event_type: String, data: Dictionary)
signal room_snapshot_mined(mined_asteroids: Array, mined_cave_nodes: Array)
signal room_snapshot_drilled(drilled_tiles: Array)

@export var server_url: String = "http://127.0.0.1:8787"

const CLIENT_CONFIG_PATH := "user://client_config.json"
const DEFAULT_SERVER_URL := "http://127.0.0.1:8787"
const WS_STATE_SEND_INTERVAL_SEC := 0.055 # ~18 Hz real-time telemetry
const WS_RECONNECT_INTERVAL_SEC := 4.0
const WS_PING_INTERVAL_SEC := 12.0

var is_online: bool = false
var ws_connected: bool = false
var crt_enabled: bool = false
var audio_muted: bool = false
var bgm_muted: bool = false
var sfx_volume: float = 0.85
var bgm_volume: float = 0.75
var mute_on_unfocus: bool = true
var fullscreen_enabled: bool = false
var pad_layout: String = ""
var current_scene_state: String = "space"
var current_room_id: String = ""
var self_host_seq: int = 0
var current_room_meta: Dictionary = {}
var room_peers: Dictionary = {} # player_id -> Dictionary (includes smoothed render_pos & render_angle)

var _ws: WebSocketPeer = null
var _ws_reconnect_timer: float = 0.0
var _ws_ping_timer: float = 0.0
var _ws_state_send_timer: float = 0.0
var _last_discrete_sig: String = ""
var _heartbeat_timer: float = 0.0
var _active_requests: int = 0
var _last_carrier_sync_ms: int = 0
var _auth_in_flight: bool = false
var _auth_ready_for_pid: String = ""
var _catalog_mismatch_notified: bool = false


func get_active_session_token() -> String:
	return String(UniverseState.session_tokens.get(server_url, ""))


func ensure_auth_session(on_done: Callable = Callable()) -> void:
	if UniverseState.player_id == "" or UniverseState.player_name.strip_edges() == "":
		if on_done.is_valid():
			on_done.call(false)
		return
	var auth_key := "%s|%s" % [server_url, UniverseState.player_id]
	var cur_tok := get_active_session_token()
	if _auth_ready_for_pid == auth_key and cur_tok != "":
		if on_done.is_valid():
			on_done.call(true)
		return
	if _auth_in_flight:
		if on_done.is_valid():
			on_done.call(false)
		return
	_auth_in_flight = true
	var payload := {
		"player_id": UniverseState.player_id,
		"player_name": UniverseState.player_name,
	}
	if cur_tok != "":
		payload["session_token"] = cur_tok
	_make_request(HTTPClient.METHOD_POST, "/api/auth/session", payload, func(ok: bool, data: Dictionary) -> void:
		_auth_in_flight = false
		if ok and String(data.get("session_token", "")) != "":
			var minted_tok := String(data["session_token"])
			UniverseState.session_tokens[server_url] = minted_tok
			_auth_ready_for_pid = auth_key
			UniverseState.save_profile(false)
			if ws_connected and current_room_id != "":
				_send_ws_join()
			if on_done.is_valid():
				on_done.call(true)
		else:
			if on_done.is_valid():
				on_done.call(false)
	)


@warning_ignore("shadowed_global_identifier")
const ClientSettings := preload("res://core/ui/client_settings.gd")

var _settings = ClientSettings.new()


func _is_headless_net_blocked() -> bool:
	return DisplayServer.get_name() == "headless" and OS.get_environment("VERLET_ALLOW_HEADLESS_NET") != "1"


func _ready() -> void:
	load_client_config()
	if not _is_headless_net_blocked():
		check_health()


func normalize_server_url(raw: String) -> String:
	return ClientSettings.normalize_server_url(raw)


func load_client_config() -> void:
	_settings.load_config()
	server_url = _settings.server_url
	crt_enabled = _settings.crt_enabled
	audio_muted = _settings.audio_muted
	bgm_muted = _settings.bgm_muted
	sfx_volume = _settings.sfx_volume
	bgm_volume = _settings.bgm_volume
	mute_on_unfocus = _settings.mute_on_unfocus
	fullscreen_enabled = _settings.fullscreen_enabled
	pad_layout = _settings.pad_layout


func save_client_config() -> void:
	_settings.server_url = server_url
	_settings.crt_enabled = crt_enabled
	_settings.audio_muted = audio_muted
	_settings.bgm_muted = bgm_muted
	_settings.sfx_volume = sfx_volume
	_settings.bgm_volume = bgm_volume
	_settings.mute_on_unfocus = mute_on_unfocus
	_settings.fullscreen_enabled = fullscreen_enabled
	_settings.pad_layout = pad_layout
	_settings.save_config()


func set_crt_enabled(enabled: bool) -> void:
	crt_enabled = enabled
	save_client_config()


func set_audio_muted(muted_val: bool) -> void:
	audio_muted = muted_val
	save_client_config()


func set_bgm_muted(muted_val: bool) -> void:
	bgm_muted = muted_val
	save_client_config()


func set_sfx_volume(vol: float) -> void:
	sfx_volume = clampf(vol, 0.0, 1.0)
	save_client_config()


func set_bgm_volume(vol: float) -> void:
	bgm_volume = clampf(vol, 0.0, 1.0)
	save_client_config()


func set_mute_on_unfocus(enabled: bool) -> void:
	mute_on_unfocus = enabled
	save_client_config()


func set_fullscreen_enabled(enabled: bool) -> void:
	fullscreen_enabled = enabled
	save_client_config()


func set_pad_layout(layout: String) -> void:
	pad_layout = layout
	save_client_config()


func set_server_url(new_url: String, persist: bool = true) -> String:
	var norm := normalize_server_url(new_url)
	var changed := (norm != server_url)
	server_url = norm
	if persist:
		save_client_config()
	if changed or not ws_connected:
		if _ws != null:
			_ws.close(1000, "switch_server")
			_ws = null
		ws_connected = false
		if not room_peers.is_empty():
			room_peers.clear()
			room_peers_changed.emit()
		ws_connection_changed.emit(false)
		_set_online(false)
		check_health()
	return server_url


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_PREDELETE:
		if _ws != null and _ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
			_ws.close(1000, "client_exit")


func _process(delta: float) -> void:
	_heartbeat_timer += delta
	if _heartbeat_timer >= 8.0:
		_heartbeat_timer = 0.0
		send_presence(UniverseState.current_gx, UniverseState.current_gy, current_scene_state)

	_poll_websocket(delta)
	_step_remote_peer_smoothing(delta)


func get_ws_url() -> String:
	var base := server_url.strip_edges().trim_suffix("/")
	if base.begins_with("https://"):
		return "wss://" + base.substr(8) + "/ws"
	if base.begins_with("http://"):
		return "ws://" + base.substr(7) + "/ws"
	return "ws://" + base + "/ws"


func _connect_websocket() -> void:
	if _is_headless_net_blocked():
		return
	if _ws != null:
		var st := _ws.get_ready_state()
		if st == WebSocketPeer.STATE_OPEN or st == WebSocketPeer.STATE_CONNECTING:
			return
	var peer := WebSocketPeer.new()
	var err := peer.connect_to_url(get_ws_url())
	if err == OK:
		_ws = peer
	else:
		_ws = null


func _poll_websocket(delta: float) -> void:
	_ws_state_send_timer += delta

	if _ws == null:
		if is_online or current_room_id != "":
			_ws_reconnect_timer += delta
			if _ws_reconnect_timer >= WS_RECONNECT_INTERVAL_SEC:
				_ws_reconnect_timer = 0.0
				if is_online:
					_connect_websocket()
		return

	_ws.poll()
	var state := _ws.get_ready_state()

	if state == WebSocketPeer.STATE_OPEN:
		if not ws_connected:
			ws_connected = true
			_ws_reconnect_timer = 0.0
			_ws_ping_timer = 0.0
			ws_connection_changed.emit(true)
			if current_room_id != "":
				_send_ws_join()
			fetch_system(UniverseState.current_gx, UniverseState.current_gy)

		while _ws.get_available_packet_count() > 0:
			var pkt := _ws.get_packet()
			if _ws.was_string_packet():
				_handle_ws_message(pkt.get_string_from_utf8())

		_ws_ping_timer += delta
		if _ws_ping_timer >= WS_PING_INTERVAL_SEC:
			_ws_ping_timer = 0.0
			_send_ws_json({"type": "ping"})
	elif state == WebSocketPeer.STATE_CLOSED:
		var was_conn := ws_connected
		ws_connected = false
		_ws = null
		if not room_peers.is_empty():
			room_peers.clear()
			room_peers_changed.emit()
		if was_conn:
			ws_connection_changed.emit(false)
		_ws_reconnect_timer = 0.0


func _send_ws_json(payload: Dictionary) -> bool:
	if _ws == null or _ws.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return false
	return _ws.send_text(JSON.stringify(payload)) == OK


func _send_ws_join() -> void:
	if current_room_id == "":
		return
	var msg := current_room_meta.duplicate()
	msg["type"] = "join"
	msg["room"] = current_room_id
	msg["player_id"] = UniverseState.session_id
	msg["player_name"] = UniverseState.player_name
	msg["gx"] = UniverseState.current_gx
	msg["gy"] = UniverseState.current_gy
	msg["state"] = current_scene_state
	msg["ship_class"] = UniverseState.active_ship_class
	msg["catalog_digest"] = GameCatalog.CATALOG_DIGEST
	var tok := get_active_session_token()
	if tok != "":
		msg["token"] = tok
	_send_ws_json(msg)


func join_room(room_id: String, meta: Dictionary = {}) -> void:
	var changed := current_room_id != room_id
	current_room_id = room_id
	current_room_meta = meta.duplicate()
	if changed:
		room_peers.clear()
		_last_discrete_sig = ""
		room_peers_changed.emit()

	if ws_connected:
		_send_ws_join()
	elif is_online:
		_connect_websocket()


func ws_join_station(gx: int, gy: int, station_id: String) -> void:
	current_scene_state = "station"
	join_room("station:%d,%d:%s" % [gx, gy, station_id], {"state": "station"})


func ws_send_station_emote(pos: Vector2, text: String) -> void:
	if ws_connected and current_room_id != "":
		_send_ws_json({
			"type": "event",
			"event_type": "station_emote",
			"x": pos.x,
			"y": pos.y,
			"text": text.left(40),
		})


func leave_room() -> void:
	if current_room_id == "" and room_peers.is_empty():
		return
	current_room_id = ""
	current_room_meta.clear()
	_last_discrete_sig = ""
	if not room_peers.is_empty():
		room_peers.clear()
		room_peers_changed.emit()
	if ws_connected:
		_send_ws_json({"type": "leave"})


func send_realtime_state(payload: Dictionary, force: bool = false) -> void:
	if payload.has("x"):
		current_room_meta["x"] = payload["x"]
	if payload.has("y"):
		current_room_meta["y"] = payload["y"]
	if payload.has("angle"):
		current_room_meta["angle"] = payload["angle"]
	if not ws_connected or current_room_id == "":
		return
	var disc_sig := "%s|%s|%s|%s|%s|%s|%s|%s|%s" % [
		String(payload.get("ship_class", "")),
		str(bool(payload.get("thrusting", false))),
		str(bool(payload.get("reversing", false))),
		str(bool(payload.get("mining", false))),
		str(bool(payload.get("mining_blocked", false))),
		str(bool(payload.get("scooping", false))),
		str(bool(payload.get("supercruise", false))),
		str(bool(payload.get("in_skiff", false))),
		str(bool(payload.get("lightbar", false))),
	]
	if not force and disc_sig == _last_discrete_sig and _ws_state_send_timer < WS_STATE_SEND_INTERVAL_SEC:
		return
	_ws_state_send_timer = 0.0
	_last_discrete_sig = disc_sig
	var msg := payload.duplicate()
	msg["type"] = "state"
	msg["player_name"] = UniverseState.player_name
	msg["standing"] = UniverseState.standing
	msg["bounty_cr"] = UniverseState.bounty_cr
	msg["criminal"] = UniverseState.is_pilot_criminal()
	_send_ws_json(msg)


func send_room_event(event_type: String, payload: Dictionary = {}) -> void:
	if not ws_connected or current_room_id == "":
		return
	var msg := payload.duplicate()
	msg["type"] = "event"
	msg["event_type"] = event_type
	_send_ws_json(msg)


func get_room_peer_count() -> int:
	return room_peers.size()


func _upsert_peer(peer_dict: Dictionary) -> void:
	var pid := String(peer_dict.get("player_id", ""))
	if pid == "" or pid == UniverseState.session_id:
		return
	var target_pos := Vector2(float(peer_dict.get("x", 0.0)), float(peer_dict.get("y", 0.0)))
	var target_vel := Vector2(float(peer_dict.get("vx", 0.0)), float(peer_dict.get("vy", 0.0)))
	var target_angle := float(peer_dict.get("angle", 0.0))

	if room_peers.has(pid):
		var existing: Dictionary = room_peers[pid]
		var prev_pos: Vector2 = existing.get("render_pos", target_pos)
		existing["player_name"] = String(peer_dict.get("player_name", existing.get("player_name", "Pilot")))
		existing["ship_class"] = String(peer_dict.get("ship_class", existing.get("ship_class", "explorer")))
		existing["state"] = String(peer_dict.get("state", existing.get("state", "space")))
		existing["target_pos"] = target_pos
		existing["target_vel"] = target_vel
		existing["target_angle"] = target_angle
		existing["thrusting"] = bool(peer_dict.get("thrusting", false))
		existing["reversing"] = bool(peer_dict.get("reversing", false))
		existing["mining"] = bool(peer_dict.get("mining", false))
		existing["mining_tx"] = float(peer_dict.get("mining_tx", 0.0))
		existing["mining_ty"] = float(peer_dict.get("mining_ty", 0.0))
		existing["mining_blocked"] = bool(peer_dict.get("mining_blocked", false))
		existing["scooping"] = bool(peer_dict.get("scooping", false))
		existing["scoop_body"] = int(peer_dict.get("scoop_body", -1))
		existing["supercruise"] = bool(peer_dict.get("supercruise", false))
		existing["in_skiff"] = bool(peer_dict.get("in_skiff", existing.get("in_skiff", false)))
		existing["on_skiff_deck"] = bool(peer_dict.get("on_skiff_deck", existing.get("on_skiff_deck", false)))
		existing["skiff_x"] = float(peer_dict.get("skiff_x", existing.get("skiff_x", target_pos.x)))
		existing["skiff_y"] = float(peer_dict.get("skiff_y", existing.get("skiff_y", target_pos.y)))
		existing["lightbar"] = bool(peer_dict.get("lightbar", existing.get("lightbar", false)))
		existing["descent_mode"] = String(peer_dict.get("descent_mode", existing.get("descent_mode", "")))
		existing["reentry_hot"] = bool(peer_dict.get("reentry_hot", existing.get("reentry_hot", false)))
		existing["standing"] = int(peer_dict.get("standing", existing.get("standing", 0)))
		existing["bounty_cr"] = int(peer_dict.get("bounty_cr", existing.get("bounty_cr", 0)))
		existing["criminal"] = bool(peer_dict.get("criminal", existing.get("criminal", false)))
		existing["rx_msec"] = Time.get_ticks_msec()
		# Snap immediately on long jumps (e.g. Blink Warp) so ship doesn't streak across screen
		if prev_pos.distance_to(target_pos) > 850.0:
			existing["render_pos"] = target_pos
			existing["render_vel"] = target_vel
			existing["render_angle"] = target_angle
	else:
		room_peers[pid] = {
			"player_id": pid,
			"player_name": String(peer_dict.get("player_name", "Pilot")),
			"ship_class": String(peer_dict.get("ship_class", "explorer")),
			"state": String(peer_dict.get("state", "space")),
			"target_pos": target_pos,
			"target_vel": target_vel,
			"target_angle": target_angle,
			"render_pos": target_pos,
			"render_vel": target_vel,
			"render_angle": target_angle,
			"thrusting": bool(peer_dict.get("thrusting", false)),
			"reversing": bool(peer_dict.get("reversing", false)),
			"mining": bool(peer_dict.get("mining", false)),
			"mining_tx": float(peer_dict.get("mining_tx", 0.0)),
			"mining_ty": float(peer_dict.get("mining_ty", 0.0)),
			"mining_blocked": bool(peer_dict.get("mining_blocked", false)),
			"scooping": bool(peer_dict.get("scooping", false)),
			"scoop_body": int(peer_dict.get("scoop_body", -1)),
			"supercruise": bool(peer_dict.get("supercruise", false)),
			"in_skiff": bool(peer_dict.get("in_skiff", false)),
			"on_skiff_deck": bool(peer_dict.get("on_skiff_deck", false)),
			"skiff_x": float(peer_dict.get("skiff_x", target_pos.x)),
			"skiff_y": float(peer_dict.get("skiff_y", target_pos.y)),
			"lightbar": bool(peer_dict.get("lightbar", false)),
			"descent_mode": String(peer_dict.get("descent_mode", "")),
			"reentry_hot": bool(peer_dict.get("reentry_hot", false)),
			"standing": int(peer_dict.get("standing", 0)),
			"bounty_cr": int(peer_dict.get("bounty_cr", 0)),
			"criminal": bool(peer_dict.get("criminal", false)),
			"host_seq": int(peer_dict.get("host_seq", 0)),
			"rx_msec": Time.get_ticks_msec(),
		}


func _step_remote_peer_smoothing(delta: float) -> void:
	if room_peers.is_empty():
		return
	var now_ms := Time.get_ticks_msec()
	# Continuous kinematic dead-reckoning + gentle exponential error correction (silky smooth over Tailscale/WAN!)
	var pos_corr := 1.0 - exp(-9.5 * delta)
	var vel_corr := 1.0 - exp(-12.0 * delta)
	var ang_corr := 1.0 - exp(-12.5 * delta)
	var stale_ids: Array[String] = []
	for pid in room_peers.keys():
		var p: Dictionary = room_peers[pid]
		var age_sec := float(now_ms - int(p.get("rx_msec", now_ms))) * 0.001
		if age_sec > 25.0:
			stale_ids.append(pid)
			continue
		var rvel: Vector2 = p.get("render_vel", p["target_vel"])
		rvel = rvel.lerp(p["target_vel"], vel_corr)
		p["render_vel"] = rvel
		var predicted_pos: Vector2 = p["render_pos"] + rvel * delta
		var lead := minf(age_sec, 0.16)
		var auth_pos: Vector2 = p["target_pos"] + p["target_vel"] * lead
		p["render_pos"] = predicted_pos.lerp(auth_pos, pos_corr)
		p["render_angle"] = lerp_angle(float(p["render_angle"]), float(p["target_angle"]), ang_corr)
	if not stale_ids.is_empty():
		for pid in stale_ids:
			room_peers.erase(pid)
		room_peers_changed.emit()


func _handle_ws_message(text: String) -> void:
	if text.strip_edges().is_empty():
		return
	var parsed = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return
	var msg: Dictionary = parsed
	UniverseState.apply_server_clock(msg)
	var msg_type := String(msg.get("type", ""))

	match msg_type:
		"room_snapshot":
			if String(msg.get("room", "")) != current_room_id:
				return
			self_host_seq = int(msg.get("self_host_seq", 0))
			room_peers.clear()
			for p in msg.get("peers", []):
				if p is Dictionary:
					_upsert_peer(p)
			room_peers_changed.emit()
			var ma: Array = msg.get("mined_asteroids", [])
			var mc: Array = msg.get("mined_cave_nodes", [])
			if not ma.is_empty() or not mc.is_empty():
				room_snapshot_mined.emit(ma, mc)
			var dt: Array = msg.get("drilled_tiles", [])
			if not dt.is_empty():
				room_snapshot_drilled.emit(dt)
		"peer_joined":
			if String(msg.get("room", "")) != current_room_id:
				return
			var p = msg.get("peer", {})
			if p is Dictionary:
				_upsert_peer(p)
				room_peers_changed.emit()
				var pname := String(p.get("player_name", "Pilot")).to_upper()
				UniverseState.notify("CO-OP PILOT JOINED: %s" % pname)
		"peer_state":
			if String(msg.get("room", "")) != current_room_id:
				return
			var p = msg.get("peer", {})
			if p is Dictionary:
				_upsert_peer(p)
		"peer_left":
			if String(msg.get("room", "")) != current_room_id:
				return
			var pid := String(msg.get("player_id", ""))
			if room_peers.has(pid):
				var pname := String(msg.get("player_name", room_peers[pid].get("player_name", "Pilot"))).to_upper()
				room_peers.erase(pid)
				room_peers_changed.emit()
				UniverseState.notify("CO-OP PILOT LEFT: %s" % pname)
		"room_event":
			if String(msg.get("room", "")) != current_room_id:
				return
			var etype := String(msg.get("event_type", ""))
			if etype != "":
				room_event_received.emit(etype, msg)
		"system_dirty":
			var dgx := int(msg.get("gx", UniverseState.current_gx))
			var dgy := int(msg.get("gy", UniverseState.current_gy))
			if dgx == UniverseState.current_gx and dgy == UniverseState.current_gy:
				fetch_system(dgx, dgy)
		"error":
			var err_code := int(msg.get("code", 0))
			if err_code == 426 and not _catalog_mismatch_notified:
				_catalog_mismatch_notified = true
				UniverseState.notify("⚠ DATA MISMATCH (426): UPDATE CLIENT TO MATCH LIVE SERVER CATALOG!")
			elif err_code == 401:
				_auth_ready_for_pid = ""
				ensure_auth_session()


func _make_request(method: int, path: String, body: Dictionary, on_done: Callable) -> void:
	if _is_headless_net_blocked():
		if on_done.is_valid():
			on_done.call(false, {})
		return
	var http := HTTPRequest.new()
	http.timeout = 3.5
	http.use_threads = true
	add_child(http)
	_active_requests += 1

	http.request_completed.connect(func(result: int, response_code: int, _headers: PackedStringArray, raw_body: PackedByteArray) -> void:
		_active_requests -= 1
		http.queue_free()
		if result != HTTPRequest.RESULT_SUCCESS or response_code < 200 or response_code >= 300:
			var err_text := raw_body.get_string_from_utf8().strip_edges()
			var err_parsed = JSON.parse_string(err_text) if not err_text.is_empty() else null
			var err_dict: Dictionary = err_parsed if err_parsed is Dictionary else {}
			if result == HTTPRequest.RESULT_SUCCESS and response_code >= 400 and response_code < 500:
				_set_online(true)
				if response_code == 426 and not _catalog_mismatch_notified:
					_catalog_mismatch_notified = true
					UniverseState.notify("⚠ DATA MISMATCH (426): UPDATE CLIENT TO MATCH LIVE SERVER CATALOG!")
			else:
				_set_online(false)
			if on_done.is_valid():
				on_done.call(false, err_dict)
			return
		_set_online(true)
		var text := raw_body.get_string_from_utf8().strip_edges()
		var parsed = JSON.parse_string(text) if not text.is_empty() else null
		var dict: Dictionary = parsed if parsed is Dictionary else {}
		UniverseState.apply_server_clock(dict)
		if on_done.is_valid():
			on_done.call(true, dict)
	)

	var headers := PackedStringArray([
		"Content-Type: application/json",
		"X-Catalog-Digest: %s" % GameCatalog.CATALOG_DIGEST,
	])
	var bearer_tok := get_active_session_token()
	if bearer_tok != "":
		headers.append("Authorization: Bearer %s" % bearer_tok)
	var url := server_url + path
	var err: int
	if method == HTTPClient.METHOD_GET:
		err = http.request(url, headers, HTTPClient.METHOD_GET)
	else:
		err = http.request(url, headers, method, JSON.stringify(body))

	if err != OK:
		_active_requests -= 1
		http.queue_free()
		_set_online(false)
		if on_done.is_valid():
			on_done.call(false, {})


func _set_online(online: bool) -> void:
	if is_online != online:
		is_online = online
		connection_changed.emit(is_online)
		if is_online:
			_connect_websocket()
		elif _ws != null and not ws_connected:
			_ws.close(1000, "offline")


func check_health() -> void:
	_make_request(HTTPClient.METHOD_GET, "/health", {}, func(ok: bool, _data: Dictionary) -> void:
		if ok:
			ensure_auth_session(func(_auth_ok: bool) -> void:
				_connect_websocket()
				fetch_universe_summary()
				fetch_system(UniverseState.current_gx, UniverseState.current_gy)
				claim_discovery(UniverseState.current_gx, UniverseState.current_gy)
			)
	)


func fetch_universe_summary() -> void:
	_make_request(HTTPClient.METHOD_GET, "/api/universe", {}, func(ok: bool, data: Dictionary) -> void:
		if ok:
			UniverseState.universe_summary = data.get("systems", {})
			UniverseState.online_players_list = data.get("active_players", [])
			if data.has("bloom_schedule") and data["bloom_schedule"] is Dictionary:
				UniverseState.apply_bloom_schedule(data["bloom_schedule"])
			UniverseState.universe_summary_updated.emit()
	)


var _pushed_local_ids: Dictionary = {}


func fetch_system(gx: int, gy: int) -> void:
	_make_request(HTTPClient.METHOD_GET, "/api/system/%d/%d" % [gx, gy], {}, func(ok: bool, data: Dictionary) -> void:
		if ok and data.has("system"):
			if data.has("events") and data["events"] is Dictionary:
				UniverseState.apply_sector_events(gx, gy, data["events"])
			var merge_res: Dictionary = UniverseState.apply_system_delta(gx, gy, data["system"])
			# Automatically push any offline-built outposts/beacons up to the live server once
			for lo in merge_res.get("unsynced_outposts", []):
				var lid := String(lo.get("id", ""))
				if lid != "" and not _pushed_local_ids.has(lid):
					_pushed_local_ids[lid] = true
					_make_request(HTTPClient.METHOD_POST, "/api/system/%d/%d/outposts" % [gx, gy], {
						"player_name": String(lo.get("owner", UniverseState.player_name)),
						"body_index": int(lo.get("body_index", 1)),
						"tile_x": int(lo.get("tile_x", 0)),
						"tile_y": int(lo.get("tile_y", 0)),
						"type": String(lo.get("type", "solar_array")),
					}, Callable())
			for lb in merge_res.get("unsynced_beacons", []):
				var bid := String(lb.get("id", ""))
				if bid != "" and not _pushed_local_ids.has(bid):
					_pushed_local_ids[bid] = true
					_make_request(HTTPClient.METHOD_POST, "/api/system/%d/%d/beacons" % [gx, gy], {
						"player_name": String(lb.get("owner", UniverseState.player_name)),
						"name": String(lb.get("name", "Beacon")),
						"x": float(lb.get("x", 0.0)),
						"y": float(lb.get("y", 0.0)),
						"vx": float(lb.get("vx", 0.0)),
						"vy": float(lb.get("vy", 0.0)),
					}, Callable())
	)


func claim_discovery(gx: int, gy: int) -> void:
	var payload := {"player_name": UniverseState.player_name}
	_make_request(HTTPClient.METHOD_POST, "/api/system/%d/%d/discover" % [gx, gy], payload, func(ok: bool, data: Dictionary) -> void:
		if ok and data.has("system"):
			UniverseState.apply_system_delta(gx, gy, data["system"])
			if bool(data.get("newly_discovered", false)):
				UniverseState.notify("FIRST DISCOVERY CLAIMED: %s!" % UniverseState.current_system_data.get("name", "Sector"))
	)


func rename_discovery(gx: int, gy: int, body_index: int, new_name: String, on_done: Callable = Callable()) -> void:
	var cleaned := new_name.strip_edges().left(28)
	if not is_online:
		UniverseState.apply_local_rename(gx, gy, body_index, cleaned)
		UniverseState.save_profile(false)
		if on_done.is_valid():
			on_done.call(true, "")
		return

	var payload := {
		"player_name": UniverseState.player_name,
		"body_index": body_index,
		"new_name": cleaned,
	}
	_make_request(HTTPClient.METHOD_POST, "/api/system/%d/%d/rename" % [gx, gy], payload, func(ok: bool, data: Dictionary) -> void:
		if ok and data.has("system"):
			UniverseState.apply_system_delta(gx, gy, data["system"], true)
			UniverseState.save_profile(false)
			fetch_universe_summary()
			if on_done.is_valid():
				on_done.call(true, "")
		else:
			var err_msg := String(data.get("error", "Rename failed"))
			if on_done.is_valid():
				on_done.call(false, err_msg)
	)


func deploy_beacon(gx: int, gy: int, beacon_name: String, pos: Vector2, vel: Vector2) -> void:
	var local_id := "local_%d" % Time.get_ticks_msec()
	var local_b := {
		"id": local_id,
		"name": beacon_name,
		"owner": UniverseState.player_name,
		"x": pos.x,
		"y": pos.y,
		"vx": vel.x,
		"vy": vel.y,
		"deployed_at_sec": UniverseState.get_universal_time(),
	}
	UniverseState.add_local_beacon(gx, gy, local_b)
	var payload := {
		"player_name": UniverseState.player_name,
		"name": beacon_name,
		"x": pos.x,
		"y": pos.y,
		"vx": vel.x,
		"vy": vel.y,
	}
	_make_request(HTTPClient.METHOD_POST, "/api/system/%d/%d/beacons" % [gx, gy], payload, func(ok: bool, _data: Dictionary) -> void:
		if ok:
			# Remove optimistic local beacon now that server has persisted the authoritative beacon
			var delta := UniverseState.get_system_delta(gx, gy)
			var b_arr: Array = delta.get("beacons", [])
			for i in range(b_arr.size() - 1, -1, -1):
				if String(b_arr[i].get("id", "")) == local_id:
					b_arr.remove_at(i)
			fetch_system(gx, gy)
	)


func place_outpost(gx: int, gy: int, body_index: int, tile_x: int, tile_y: int, building_type: String) -> void:
	var local_o := {
		"id": "local_out_%d" % Time.get_ticks_msec(),
		"body_index": body_index,
		"tile_x": tile_x,
		"tile_y": tile_y,
		"type": building_type,
		"owner": UniverseState.player_name,
		"built_at_sec": UniverseState.get_universal_time(),
	}
	UniverseState.add_local_outpost(gx, gy, local_o)
	var payload := {
		"player_name": UniverseState.player_name,
		"body_index": body_index,
		"tile_x": tile_x,
		"tile_y": tile_y,
		"type": building_type,
	}
	_make_request(HTTPClient.METHOD_POST, "/api/system/%d/%d/outposts" % [gx, gy], payload, func(ok: bool, data: Dictionary) -> void:
		if ok and data.has("system"):
			UniverseState.apply_system_delta(gx, gy, data["system"])
		elif ok:
			fetch_system(gx, gy)
	)


func remove_outpost(gx: int, gy: int, body_index: int, tile_x: int, tile_y: int) -> Dictionary:
	var removed := UniverseState.remove_local_outpost(gx, gy, body_index, tile_x, tile_y)
	if removed.is_empty():
		return {}
	var payload := {
		"body_index": body_index,
		"tile_x": tile_x,
		"tile_y": tile_y,
		"player_name": UniverseState.player_name,
	}
	_make_request(HTTPClient.METHOD_POST, "/api/system/%d/%d/outposts/remove" % [gx, gy], payload, func(ok: bool, data: Dictionary) -> void:
		if ok and data.has("system"):
			UniverseState.apply_system_delta(gx, gy, data["system"])
		elif not ok:
			fetch_system(gx, gy)
	)
	return removed


func collect_outpost(gx: int, gy: int, body_index: int, max_ore: int, max_fuel: float, on_done: Callable) -> void:
	if not is_online:
		var local_res := UniverseState.collect_local_outpost(gx, gy, body_index, max_ore, max_fuel)
		if on_done.is_valid():
			on_done.call(int(local_res["collected_ore"]), float(local_res["collected_fuel"]))
		return

	var tx_id := "col_%s_%d_%d" % [UniverseState.player_id, Time.get_ticks_msec(), randi() % 100000]
	var payload := {
		"player_name": UniverseState.player_name,
		"body_index": body_index,
		"max_ore": max_ore,
		"max_fuel": max_fuel,
		"tx_id": tx_id,
	}
	var endpoint := "/api/system/%d/%d/outposts/collect" % [gx, gy]
	_make_request(HTTPClient.METHOD_POST, endpoint, payload, func(ok: bool, data: Dictionary) -> void:
		if ok:
			if data.has("system"):
				UniverseState.apply_system_delta(gx, gy, data["system"])
			if on_done.is_valid():
				on_done.call(int(data.get("collected_ore", 0)), float(data.get("collected_fuel", 0.0)))
		else:
			# Transient mid-response drop recovery: retry once with identical idempotent tx_id (never fake-collect offline!)
			_make_request(HTTPClient.METHOD_POST, endpoint, payload, func(ok2: bool, data2: Dictionary) -> void:
				if ok2:
					if data2.has("system"):
						UniverseState.apply_system_delta(gx, gy, data2["system"])
					if on_done.is_valid():
						on_done.call(int(data2.get("collected_ore", 0)), float(data2.get("collected_fuel", 0.0)))
				else:
					if on_done.is_valid():
						on_done.call(0, 0.0)
			)
	)


func sync_carrier_orbit(gx: int, gy: int, pos: Vector2, vel: Vector2, angle: float, force: bool = true) -> void:
	var now_ms := Time.get_ticks_msec()
	if not force and (now_ms - _last_carrier_sync_ms) < 15000:
		return
	_last_carrier_sync_ms = now_ms
	var payload := {
		"player_name": UniverseState.player_name,
		"name": "%s's Citadel" % UniverseState.player_name,
		"x": pos.x,
		"y": pos.y,
		"vx": vel.x,
		"vy": vel.y,
		"angle": angle,
		"berthed_station_id": UniverseState.carrier_berthed_station_id,
		"berthed_module_id": UniverseState.carrier_berthed_module_id,
		"lagrange_id": UniverseState.carrier_lagrange_id,
	}
	_make_request(HTTPClient.METHOD_POST, "/api/system/%d/%d/carrier" % [gx, gy], payload, func(ok: bool, _data: Dictionary) -> void:
		if ok:
			fetch_system(gx, gy)
	)


func found_station(gx: int, gy: int, lagrange_id: String, stn_name: String, on_done: Callable = Callable()) -> void:
	if not is_online:
		var st := UniverseState.found_local_station(gx, gy, lagrange_id, stn_name)
		UniverseState.save_profile(false)
		if on_done.is_valid():
			on_done.call(not st.is_empty(), st, "" if not st.is_empty() else "Station already exists here")
		return
	var payload := {
		"player_name": UniverseState.player_name,
		"lagrange_id": lagrange_id,
		"name": stn_name,
	}
	_make_request(HTTPClient.METHOD_POST, "/api/system/%d/%d/stations/found" % [gx, gy], payload, func(ok: bool, data: Dictionary) -> void:
		if ok and data.has("system"):
			UniverseState.apply_system_delta(gx, gy, data["system"])
			UniverseState.save_profile(false)
			fetch_universe_summary()
			if on_done.is_valid():
				on_done.call(true, data.get("station", {}), "")
		else:
			if on_done.is_valid():
				on_done.call(false, {}, String(data.get("error", "Could not found station")))
	)


func build_station_module(gx: int, gy: int, station_id: String, mod_type: String, cell_x: int, cell_y: int, rot: int, on_done: Callable = Callable(), paid_with_kit: bool = false, vault_spend: Dictionary = {}) -> void:
	if not is_online:
		var m := UniverseState.build_local_station_module(gx, gy, station_id, mod_type, cell_x, cell_y, rot, paid_with_kit)
		UniverseState.save_profile(false)
		if on_done.is_valid():
			on_done.call(not m.is_empty(), m, "" if not m.is_empty() else "Socket occupied")
		return
	var payload := {
		"player_name": UniverseState.player_name,
		"station_id": station_id,
		"type": mod_type,
		"cell_x": cell_x,
		"cell_y": cell_y,
		"rot": rot,
		"paid_with_kit": paid_with_kit,
	}
	if not vault_spend.is_empty():
		payload["vault_spend"] = vault_spend
	_make_request(HTTPClient.METHOD_POST, "/api/system/%d/%d/stations/build" % [gx, gy], payload, func(ok: bool, data: Dictionary) -> void:
		if ok and data.has("system"):
			UniverseState.apply_system_delta(gx, gy, data["system"])
			UniverseState.save_profile(false)
			if on_done.is_valid():
				on_done.call(true, data.get("module", {}), "")
		else:
			if on_done.is_valid():
				on_done.call(false, {}, String(data.get("error", "Could not attach module")))
	)


func remove_station_module(gx: int, gy: int, station_id: String, module_id: String, on_done: Callable = Callable()) -> void:
	if not is_online:
		var rem := UniverseState.remove_local_station_module(gx, gy, station_id, module_id)
		UniverseState.save_profile(false)
		if on_done.is_valid():
			on_done.call(not rem.is_empty(), rem, "")
		return
	var payload := {
		"station_id": station_id,
		"module_id": module_id,
		"player_name": UniverseState.player_name,
	}
	_make_request(HTTPClient.METHOD_POST, "/api/system/%d/%d/stations/remove" % [gx, gy], payload, func(ok: bool, data: Dictionary) -> void:
		if ok and data.has("system"):
			UniverseState.apply_system_delta(gx, gy, data["system"])
			UniverseState.save_profile(false)
			if on_done.is_valid():
				on_done.call(true, data.get("removed", {}), "")
		else:
			if on_done.is_valid():
				on_done.call(false, {}, String(data.get("error", "Could not salvage module")))
	)


func transfer_station_resources(gx: int, gy: int, station_id: String, d_iron: int, d_ti: int, d_cry: int, d_fuel: float, on_done: Callable = Callable(), source_hold_override: String = "") -> void:
	if not is_online:
		var app := UniverseState.transfer_local_station(gx, gy, station_id, d_iron, d_ti, d_cry, d_fuel)
		UniverseState.save_profile(false)
		if on_done.is_valid():
			on_done.call(true, app)
		return
	var tx_id := "tx_%s_%d_%d" % [UniverseState.player_id, Time.get_ticks_msec(), randi() % 100000]
	var effective_hold := source_hold_override if source_hold_override != "" else ("carrier_vault" if UniverseState.active_ship_class == "carrier" else "inventory")
	var payload := {
		"station_id": station_id,
		"player_id": UniverseState.player_id,
		"player_name": UniverseState.player_name,
		"source_hold": effective_hold,
		"tx_id": tx_id,
		"delta_iron": d_iron,
		"delta_titanium": d_ti,
		"delta_crystal": d_cry,
		"delta_fuel": d_fuel,
	}
	var endpoint := "/api/system/%d/%d/stations/transfer" % [gx, gy]
	_make_request(HTTPClient.METHOD_POST, endpoint, payload, func(ok: bool, data: Dictionary) -> void:
		if ok and data.has("system"):
			UniverseState.apply_system_delta(gx, gy, data["system"])
			UniverseState.save_profile(false)
			if on_done.is_valid():
				on_done.call(true, data.get("applied", {}))
		else:
			# Transient mid-flight disconnect recovery: retry once with identical idempotent tx_id!
			_make_request(HTTPClient.METHOD_POST, endpoint, payload, func(ok2: bool, data2: Dictionary) -> void:
				if ok2 and data2.has("system"):
					UniverseState.apply_system_delta(gx, gy, data2["system"])
					UniverseState.save_profile(false)
					if on_done.is_valid():
						on_done.call(true, data2.get("applied", {}))
				else:
					if on_done.is_valid():
						on_done.call(false, {})
			)
	)


func install_station_component(gx: int, gy: int, station_id: String, module_id: String, slot_index: int, component_type: String, on_done: Callable = Callable(), vault_spend: Dictionary = {}) -> void:
	if not is_online or station_id.begins_with("local_"):
		var entry := UniverseState.install_local_station_component(gx, gy, station_id, module_id, slot_index, component_type)
		UniverseState.save_profile(false)
		if on_done.is_valid():
			on_done.call(not entry.is_empty(), entry, "")
		return
	var tx_id := "inst_%s_%d_%d" % [UniverseState.player_id, Time.get_ticks_msec(), randi() % 100000]
	var payload := {
		"station_id": station_id,
		"module_id": module_id,
		"slot_index": slot_index,
		"component_type": component_type,
		"player_name": UniverseState.player_name,
		"tx_id": tx_id,
	}
	if not vault_spend.is_empty():
		payload["vault_spend"] = vault_spend
	_make_request(HTTPClient.METHOD_POST, "/api/system/%d/%d/stations/interior-install" % [gx, gy], payload, func(ok: bool, data: Dictionary) -> void:
		if ok and data.has("system"):
			UniverseState.apply_system_delta(gx, gy, data["system"])
			UniverseState.save_profile(false)
			if on_done.is_valid():
				on_done.call(true, data.get("component", {}), "")
		else:
			if on_done.is_valid():
				on_done.call(false, {}, String(data.get("error", "Install failed")))
	)


func remove_station_component(gx: int, gy: int, station_id: String, module_id: String, slot_index: int, on_done: Callable = Callable()) -> void:
	if not is_online or station_id.begins_with("local_"):
		var rem := UniverseState.remove_local_station_component(gx, gy, station_id, module_id, slot_index)
		UniverseState.save_profile(false)
		if on_done.is_valid():
			on_done.call(not rem.is_empty(), rem, "")
		return
	var payload := {
		"station_id": station_id,
		"module_id": module_id,
		"slot_index": slot_index,
		"player_name": UniverseState.player_name,
	}
	_make_request(HTTPClient.METHOD_POST, "/api/system/%d/%d/stations/interior-remove" % [gx, gy], payload, func(ok: bool, data: Dictionary) -> void:
		if ok and data.has("system"):
			UniverseState.apply_system_delta(gx, gy, data["system"])
			UniverseState.save_profile(false)
			if on_done.is_valid():
				on_done.call(true, data.get("removed", {}), "")
		else:
			if on_done.is_valid():
				on_done.call(false, {}, String(data.get("error", "Remove failed")))
	)


func upgrade_station_research(gx: int, gy: int, station_id: String, research_id: String, on_done: Callable = Callable(), vault_spend: Dictionary = {}) -> void:
	if not is_online or station_id.begins_with("local_"):
		var nr := UniverseState.upgrade_local_station_research(gx, gy, station_id, research_id)
		UniverseState.save_profile(false)
		if on_done.is_valid():
			on_done.call(nr > 0, nr, "")
		return
	var tx_id := "res_%s_%d_%d" % [UniverseState.player_id, Time.get_ticks_msec(), randi() % 100000]
	var payload := {
		"station_id": station_id,
		"research_id": research_id,
		"player_name": UniverseState.player_name,
		"tx_id": tx_id,
	}
	if not vault_spend.is_empty():
		payload["vault_spend"] = vault_spend
	var endpoint := "/api/system/%d/%d/stations/research" % [gx, gy]
	_make_request(HTTPClient.METHOD_POST, endpoint, payload, func(ok: bool, data: Dictionary) -> void:
		if ok and data.has("system"):
			UniverseState.apply_system_delta(gx, gy, data["system"])
			UniverseState.save_profile(false)
			if on_done.is_valid():
				on_done.call(true, int(data.get("rank", 1)), "")
		elif not ok and data.is_empty():
			# Transient mid-response drop: retry once with identical idempotent tx_id!
			_make_request(HTTPClient.METHOD_POST, endpoint, payload, func(ok2: bool, data2: Dictionary) -> void:
				if ok2 and data2.has("system"):
					UniverseState.apply_system_delta(gx, gy, data2["system"])
					UniverseState.save_profile(false)
					if on_done.is_valid():
						on_done.call(true, int(data2.get("rank", 1)), "")
				else:
					if on_done.is_valid():
						on_done.call(false, 0, String(data2.get("error", "Research failed")))
			)
		else:
			if on_done.is_valid():
				on_done.call(false, 0, String(data.get("error", "Research failed")))
	)


func assign_logistics_route(gx: int, gy: int, ship_type: String, source_body_index: int, dest_type: String, dest_station_id: String = "", on_done: Callable = Callable()) -> void:
	if not is_online:
		var r := UniverseState.assign_local_logistics_route(gx, gy, ship_type, source_body_index, dest_type, dest_station_id)
		UniverseState.save_profile(false)
		if on_done.is_valid():
			on_done.call(not r.is_empty(), r, "" if not r.is_empty() else "Fleet cap reached")
		return
	var payload := {
		"player_name": UniverseState.player_name,
		"ship_type": ship_type,
		"source_body_index": source_body_index,
		"dest_type": dest_type,
		"dest_station_id": dest_station_id,
	}
	_make_request(HTTPClient.METHOD_POST, "/api/system/%d/%d/logistics/assign" % [gx, gy], payload, func(ok: bool, data: Dictionary) -> void:
		if ok and data.has("system"):
			UniverseState.apply_system_delta(gx, gy, data["system"])
			UniverseState.save_profile(false)
			if on_done.is_valid():
				on_done.call(true, data.get("route", {}), "")
		else:
			if on_done.is_valid():
				on_done.call(false, {}, String(data.get("error", "Assign failed")))
	)


func remove_logistics_route(gx: int, gy: int, route_id: String, on_done: Callable = Callable()) -> void:
	if not is_online or route_id.begins_with("local_"):
		var rem := UniverseState.remove_local_logistics_route(gx, gy, route_id)
		UniverseState.save_profile(false)
		if on_done.is_valid():
			on_done.call(not rem.is_empty(), rem)
		return
	_make_request(HTTPClient.METHOD_POST, "/api/system/%d/%d/logistics/remove" % [gx, gy], {
		"route_id": route_id,
		"player_name": UniverseState.player_name,
	}, func(ok: bool, data: Dictionary) -> void:
		if ok and data.has("system"):
			UniverseState.apply_system_delta(gx, gy, data["system"])
			UniverseState.save_profile(false)
			if on_done.is_valid():
				on_done.call(true, data.get("removed", {}))
		else:
			if on_done.is_valid():
				on_done.call(false, {})
	)


func claim_salvage_wreck(gx: int, gy: int, wreck: Dictionary, on_done: Callable) -> void:
	var wreck_id := String(wreck.get("id", ""))
	if wreck_id == "":
		return
	var local_reward := {
		"iron": int(wreck.get("reward_iron", 10)),
		"titanium": int(wreck.get("reward_titanium", 5)),
		"crystal": int(wreck.get("reward_crystal", 2)),
		"fuel": float(wreck.get("reward_fuel", 30)),
		"credits": int(wreck.get("reward_credits", 80)),
	}
	if not is_online:
		UniverseState.mark_wreck_claimed(gx, gy, wreck_id, UniverseState.player_name)
		if on_done.is_valid():
			on_done.call(true, false, "", local_reward)
		return

	var payload := {
		"wreck_id": wreck_id,
		"player_name": UniverseState.player_name,
	}
	_make_request(HTTPClient.METHOD_POST, "/api/system/%d/%d/events/claim-wreck" % [gx, gy], payload, func(ok: bool, data: Dictionary) -> void:
		if ok:
			if data.has("events") and data["events"] is Dictionary:
				UniverseState.apply_sector_events(gx, gy, data["events"])
			var claimed := bool(data.get("claimed", false))
			var already := bool(data.get("already_claimed", false))
			var by := String(data.get("claimed_by", ""))
			if claimed:
				UniverseState.mark_wreck_claimed(gx, gy, wreck_id, UniverseState.player_name)
			elif already:
				UniverseState.mark_wreck_claimed(gx, gy, wreck_id, by)
			var rew: Dictionary = data.get("reward", local_reward) if data.get("reward") is Dictionary else local_reward
			if on_done.is_valid():
				on_done.call(claimed, already, by, rew)
		else:
			UniverseState.mark_wreck_claimed(gx, gy, wreck_id, UniverseState.player_name)
			if on_done.is_valid():
				on_done.call(true, false, "", local_reward)
	)


func sync_player_profile(profile_data: Dictionary) -> void:
	if UniverseState.player_id == "":
		return
	var clean_prof := profile_data.duplicate(false)
	clean_prof.erase("session_tokens")
	_make_request(HTTPClient.METHOD_POST, "/api/player/%s" % UniverseState.player_id, clean_prof, Callable())


func sync_capship_state() -> void:
	if not UniverseState.capship_owned or not is_online:
		return
	var slug := UniverseState.callsign_to_slug(UniverseState.player_name)
	if slug == "":
		return
	var payload := {
		"owner": UniverseState.player_name,
		"name": "%s's Sovereign" % UniverseState.player_name,
		"gx": UniverseState.capship_gx,
		"gy": UniverseState.capship_gy,
		"moored_station_id": UniverseState.capship_moored_station_id,
		"modules": UniverseState.capship_modules,
		"interior_components": UniverseState.capship_interior_components,
		"research": UniverseState.capship_research,
		"vault": UniverseState.carrier_vault,
	}
	_make_request(HTTPClient.METHOD_POST, "/api/capship/%s" % slug, payload, Callable())


func fetch_capship_state(owner_slug: String, on_done: Callable = Callable()) -> void:
	if owner_slug == "" or not is_online:
		if on_done.is_valid():
			on_done.call(false, {})
		return
	_make_request(HTTPClient.METHOD_GET, "/api/capship/%s" % owner_slug.to_lower(), {}, func(ok: bool, data: Dictionary) -> void:
		if ok and bool(data.get("found", false)) and data.get("capship") is Dictionary:
			UniverseState.apply_remote_capship_dict(owner_slug, data["capship"])
			if on_done.is_valid():
				on_done.call(true, data["capship"])
		elif on_done.is_valid():
			on_done.call(false, {})
	)


func report_security_incident(gx: int, gy: int, incident_type: String, victim_name: String, station_name: String = "", on_done: Callable = Callable()) -> void:
	if not is_online:
		var local_res := UniverseState.record_local_security_incident(gx, gy, incident_type, victim_name, station_name)
		UniverseState.save_profile(false)
		if on_done.is_valid():
			on_done.call(bool(local_res.get("enforced", false)), local_res)
		return
	var payload := {
		"incident_type": incident_type,
		"aggressor_id": UniverseState.player_id,
		"aggressor_name": UniverseState.player_name,
		"victim_name": victim_name,
		"station_name": station_name,
	}
	_make_request(HTTPClient.METHOD_POST, "/api/system/%d/%d/security/report" % [gx, gy], payload, func(ok: bool, data: Dictionary) -> void:
		if ok and bool(data.get("enforced", false)):
			UniverseState.standing = clampi(int(data.get("aggressor_standing", UniverseState.standing)), -100, 100)
			UniverseState.bounty_cr = maxi(0, int(data.get("aggressor_bounty", UniverseState.bounty_cr)))
			UniverseState.criminal_until_sec = float(data.get("criminal_until_sec", UniverseState.criminal_until_sec))
			UniverseState.sec_offenses += 1
			if data.has("system") and data["system"] is Dictionary:
				UniverseState.apply_system_delta(gx, gy, data["system"])
			UniverseState.save_profile(false)
			if on_done.is_valid():
				on_done.call(true, data)
		elif not ok:
			var fallback := UniverseState.record_local_security_incident(gx, gy, incident_type, victim_name, station_name)
			if on_done.is_valid():
				on_done.call(bool(fallback.get("enforced", false)), fallback)
		else:
			if on_done.is_valid():
				on_done.call(false, data)
	)


func clear_player_bounty(on_done: Callable = Callable()) -> void:
	var paid := UniverseState.apply_local_clear_bounty()
	UniverseState.save_profile(false)
	if not is_online or UniverseState.player_id == "":
		if on_done.is_valid():
			on_done.call(true, paid)
		return
	_make_request(HTTPClient.METHOD_POST, "/api/player/%s/security/clear-bounty" % UniverseState.player_id, {
		"player_name": UniverseState.player_name,
		"sandbox": UniverseState.sandbox_mode,
	}, func(ok: bool, data: Dictionary) -> void:
		if ok:
			UniverseState.standing = clampi(int(data.get("standing", UniverseState.standing)), -100, 100)
			UniverseState.bounty_cr = 0
			UniverseState.criminal_until_sec = 0.0
			UniverseState.save_profile(false)
		if on_done.is_valid():
			on_done.call(ok, paid)
	)


func commend_player_standing(delta_st: int, on_done: Callable = Callable()) -> void:
	var new_st := UniverseState.apply_local_standing_gain(delta_st)
	UniverseState.save_profile(false)
	if not is_online or UniverseState.player_id == "":
		if on_done.is_valid():
			on_done.call(true, new_st)
		return
	_make_request(HTTPClient.METHOD_POST, "/api/player/%s/security/commend" % UniverseState.player_id, {
		"player_name": UniverseState.player_name,
		"delta": delta_st,
	}, func(ok: bool, data: Dictionary) -> void:
		if ok:
			UniverseState.standing = clampi(int(data.get("standing", new_st)), -100, 100)
			UniverseState.save_profile(false)
		if on_done.is_valid():
			on_done.call(ok, UniverseState.standing)
	)


func fetch_galactic_bounties(on_done: Callable = Callable()) -> void:
	if not is_online:
		var local_b: Array = []
		if UniverseState.bounty_cr > 0 or UniverseState.standing <= -20:
			local_b.append({
				"player_id": UniverseState.player_id,
				"player_name": UniverseState.player_name,
				"standing": UniverseState.standing,
				"bounty_cr": UniverseState.bounty_cr,
				"criminal_remaining_sec": int(ceilf(UniverseState.get_criminal_remaining_sec())),
			})
		UniverseState.galactic_bounties_cache = local_b
		if on_done.is_valid():
			on_done.call(local_b)
		return
	_make_request(HTTPClient.METHOD_GET, "/api/security/bounties", {}, func(ok: bool, data: Dictionary) -> void:
		if ok and data.get("bounties") is Array:
			UniverseState.galactic_bounties_cache = data["bounties"]
		if on_done.is_valid():
			on_done.call(UniverseState.galactic_bounties_cache)
	)


func damage_station(gx: int, gy: int, station_id: String, dmg: float, on_done: Callable = Callable()) -> void:
	if not is_online or station_id.begins_with("local_"):
		var res := UniverseState.apply_local_station_damage(gx, gy, station_id, dmg)
		UniverseState.save_profile(false)
		if on_done.is_valid():
			on_done.call(bool(res.get("ok", false)), res)
		return
	_make_request(HTTPClient.METHOD_POST, "/api/system/%d/%d/stations/damage" % [gx, gy], {
		"station_id": station_id,
		"damage": dmg,
		"aggressor_id": UniverseState.player_id,
		"aggressor_name": UniverseState.player_name,
	}, func(ok: bool, data: Dictionary) -> void:
		if ok and data.has("system") and data["system"] is Dictionary:
			UniverseState.apply_system_delta(gx, gy, data["system"])
		if on_done.is_valid():
			on_done.call(ok, data)
	)


func repair_station(gx: int, gy: int, station_id: String, use_vault: bool = true, on_done: Callable = Callable()) -> void:
	if not is_online or station_id.begins_with("local_"):
		var res := UniverseState.apply_local_station_repair(gx, gy, station_id, use_vault)
		UniverseState.save_profile(false)
		if on_done.is_valid():
			on_done.call(bool(res.get("ok", false)), res)
		return
	_make_request(HTTPClient.METHOD_POST, "/api/system/%d/%d/stations/repair" % [gx, gy], {
		"station_id": station_id,
		"player_id": UniverseState.player_id,
		"player_name": UniverseState.player_name,
		"use_vault": use_vault,
		"sandbox": UniverseState.sandbox_mode,
	}, func(ok: bool, data: Dictionary) -> void:
		if ok and data.has("system") and data["system"] is Dictionary:
			var h_fe := int(data.get("hold_iron_spent", 0))
			var h_ti := int(data.get("hold_ti_spent", 0))
			if h_fe > 0:
				UniverseState.inventory["iron"] = maxi(0, int(UniverseState.inventory.get("iron", 0)) - h_fe)
			if h_ti > 0:
				UniverseState.inventory["titanium"] = maxi(0, int(UniverseState.inventory.get("titanium", 0)) - h_ti)
			UniverseState.apply_system_delta(gx, gy, data["system"])
			UniverseState.save_profile(true)
		if on_done.is_valid():
			on_done.call(ok, data)
	)


func send_presence(gx: int, gy: int, scene_state: String) -> void:
	current_scene_state = scene_state
	var payload := {
		"player_id": UniverseState.session_id,
		"player_name": UniverseState.player_name,
		"gx": gx,
		"gy": gy,
		"state": scene_state,
	}
	_make_request(HTTPClient.METHOD_POST, "/api/presence", payload, Callable())
