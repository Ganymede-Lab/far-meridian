class_name ClientSettings
extends RefCounted
## Local client display, audio, and server URL settings stored atomically in user://client_config.json.
## Decoupled from NetworkClient so graphics/audio toggles do not live inside networking code.

const CLIENT_CONFIG_PATH := "user://client_config.json"
const DEFAULT_SERVER_URL := "http://127.0.0.1:8787"

var server_url: String = DEFAULT_SERVER_URL
var crt_enabled: bool = false
var audio_muted: bool = false
var bgm_muted: bool = false
var sfx_volume: float = 0.85
var bgm_volume: float = 0.75
var mute_on_unfocus: bool = true
var fullscreen_enabled: bool = false
var pad_layout: String = "" # "" = auto (Nintendo on Retroid/ROCKNIX, Xbox on PC/Deck), or "nintendo" / "xbox"


static func normalize_server_url(raw: String) -> String:
	var cleaned := raw.strip_edges()
	while cleaned.ends_with("/"):
		cleaned = cleaned.substr(0, cleaned.length() - 1)
	if cleaned == "":
		return DEFAULT_SERVER_URL
	if not cleaned.begins_with("http://") and not cleaned.begins_with("https://"):
		cleaned = "http://" + cleaned
	return cleaned


func load_config() -> void:
	var env_srv := OS.get_environment("FAR_MERIDIAN_DEFAULT_SERVER").strip_edges()
	if not FileAccess.file_exists(CLIENT_CONFIG_PATH):
		if env_srv != "":
			server_url = normalize_server_url(env_srv)
		if InputBindings.is_handheld():
			fullscreen_enabled = true
		return
	var f := FileAccess.open(CLIENT_CONFIG_PATH, FileAccess.READ)
	if f == null:
		return
	var parsed = JSON.parse_string(f.get_as_text())
	f.close()
	if parsed is Dictionary:
		if parsed.has("server_url"):
			server_url = normalize_server_url(String(parsed["server_url"]))
		elif env_srv != "":
			server_url = normalize_server_url(env_srv)
		if parsed.has("crt_enabled"):
			crt_enabled = bool(parsed["crt_enabled"])
		if parsed.has("audio_muted"):
			audio_muted = bool(parsed["audio_muted"])
		if parsed.has("bgm_muted"):
			bgm_muted = bool(parsed["bgm_muted"])
		if parsed.has("sfx_volume"):
			sfx_volume = clampf(float(parsed["sfx_volume"]), 0.0, 1.0)
		if parsed.has("bgm_volume"):
			bgm_volume = clampf(float(parsed["bgm_volume"]), 0.0, 1.0)
		if parsed.has("mute_on_unfocus"):
			mute_on_unfocus = bool(parsed["mute_on_unfocus"])
		if parsed.has("fullscreen_enabled"):
			fullscreen_enabled = bool(parsed["fullscreen_enabled"])
		elif InputBindings.is_handheld():
			fullscreen_enabled = true
		if parsed.has("pad_layout"):
			var pl := String(parsed["pad_layout"]).strip_edges().to_lower()
			if pl == "nintendo" or pl == "xbox" or pl == "":
				pad_layout = pl


func save_config() -> void:
	var text := JSON.stringify({
		"server_url": server_url,
		"crt_enabled": crt_enabled,
		"audio_muted": audio_muted,
		"bgm_muted": bgm_muted,
		"sfx_volume": sfx_volume,
		"bgm_volume": bgm_volume,
		"mute_on_unfocus": mute_on_unfocus,
		"fullscreen_enabled": fullscreen_enabled,
		"pad_layout": pad_layout,
	}, "\t")
	var tmp_path := CLIENT_CONFIG_PATH + ".tmp"
	var f := FileAccess.open(tmp_path, FileAccess.WRITE)
	if f != null:
		f.store_string(text)
		f.flush()
		f.close()
		var abs_tmp := ProjectSettings.globalize_path(tmp_path)
		var abs_dst := ProjectSettings.globalize_path(CLIENT_CONFIG_PATH)
		if DirAccess.rename_absolute(abs_tmp, abs_dst) == OK:
			return
		if FileAccess.file_exists(CLIENT_CONFIG_PATH):
			DirAccess.remove_absolute(abs_dst)
			if DirAccess.rename_absolute(abs_tmp, abs_dst) == OK:
				return
	var fb := FileAccess.open(CLIENT_CONFIG_PATH, FileAccess.WRITE)
	if fb != null:
		fb.store_string(text)
		fb.close()
