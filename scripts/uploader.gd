extends RefCounted

const OFFICIAL_ENDPOINT := "https://api.blazium.online/api/v1/public/crashes"
const OFFICIAL_APPS := {
	"5372c6e5-68ec-4251-938b-16b21258f34c": "Blazium Editor",
	"3bc330b6-0395-4c1b-a4f1-62559c174ed5": "Blazium Hub",
	"6cc5f730-34ed-4ba2-aaec-77a1197fdb25": "Blazium Games Launcher",
}


const OFFICIAL_UPLOADS := "https://uploader.blazium.online/api/v1/public/crash/"

# FILES_WAITING and FILES_REFUSED mean the report arrived without its files.
enum Result { SENT, FILES_WAITING, FILES_REFUSED, UNKNOWN_BUILD, PAUSED, BUSY, MISSING_FILE, FAILED }


# The app and build IDs are sent as headers, so they may not contain a new line.
static func valid_identity(app_id: String, build_id: String) -> bool:
	for value in [app_id, build_id]:
		if value.is_empty() or value.length() > 64 or value.contains("\r") or value.contains("\n"):
			return false
	return true


# The same ID on every try, so a retry finishes the first report instead of
# adding another. Short IDs can repeat between players, so those are hashed.
static func stable_report_id(app_id: String, report_id: String, metadata: String) -> String:
	if RegEx.create_from_string("^[A-Za-z0-9_-]{16,64}$").search(report_id) != null and not report_id.contains("\n"):
		return report_id
	if metadata.is_empty():
		return ""
	return ("%s|%s|%s" % [app_id, report_id, metadata]).sha256_text()


static func is_blazium_games_endpoint(endpoint: String) -> bool:
	var low := endpoint.strip_edges().to_lower()
	return low.contains("/api/v1/public/crashes")


class Receipt:
	var support_code := ""


static func upload(
	endpoint: String,
	app_id: String,
	build_id: String,
	crash_dir: String,
	report_id: String,
	include_attachments: bool,
	user_message: String,
	anonymous: bool,
	include_preview: bool = false,
	receipt: Receipt = null
) -> Result:
	if receipt != null:
		receipt.support_code = ""
	if not valid_identity(app_id, build_id):
		return Result.FAILED
	if OFFICIAL_APPS.has(app_id) and endpoint != OFFICIAL_ENDPOINT:
		return Result.FAILED
	var dump_path := crash_dir.path_join(report_id + ".dmp")
	var dump := PackedByteArray()
	if include_attachments and not report_id.begins_with("script-"):
		if not FileAccess.file_exists(dump_path):
			return Result.MISSING_FILE
		dump = FileAccess.get_file_as_bytes(dump_path)
	var metadata := "{}"
	var meta_path := crash_dir.path_join(report_id + ".json")
	if FileAccess.file_exists(meta_path):
		metadata = FileAccess.get_file_as_string(meta_path)
	var client_id := stable_report_id(app_id, report_id, metadata if FileAccess.file_exists(meta_path) else "")
	if anonymous and report_id.begins_with("script-"):
		client_id = ("%s|%s" % [app_id, report_id]).sha256_text() # The name of a script report holds the session.
	metadata = _fill_report_fields(metadata, app_id, build_id, user_message, anonymous, include_preview, _file_time(crash_dir, report_id), _player_ids(endpoint, crash_dir, report_id))
	var log_bytes := PackedByteArray()
	if include_attachments:
		log_bytes = _read_log_bytes(crash_dir, report_id)

	if is_blazium_games_endpoint(endpoint):
		return await _upload_two_step(endpoint, app_id, build_id, crash_dir, report_id, client_id, metadata, dump, log_bytes, receipt)

	return await _upload_multipart_legacy(endpoint, app_id, build_id, crash_dir, report_id, include_attachments, metadata, dump, log_bytes)


static func _report_payload(metadata: String, app_id: String, has_dump: bool, has_log: bool) -> Dictionary:
	var parsed: Variant = JSON.parse_string(metadata)
	var payload: Dictionary = parsed if typeof(parsed) == TYPE_DICTIONARY else {}
	payload["has_dump"] = has_dump
	payload["has_log"] = has_log
	if not app_id.is_empty():
		payload["game_id"] = app_id

	# Crash files from older Windows builds can have malformed local paths.
	# Only supply the local target when the original metadata is missing.
	payload.erase("dump_path")
	if not payload.get("os", ""):
		payload["os"] = OS.get_name()
	if not payload.get("arch", ""):
		payload["arch"] = Engine.get_architecture_name()
	if not payload.has("channel"):
		match str(payload.get("build_channel", "")):
			"release", "stable":
				payload["channel"] = "stable"
			"prerelease", "beta":
				payload["channel"] = "beta"
			"nightly":
				payload["channel"] = "nightly"
	return payload


static func report_preview(
	endpoint: String, app_id: String, build_id: String,
	crash_dir: String, report_id: String,
	attachments: bool, user_message: String, anonymous: bool, include_preview: bool = false
) -> String:
	var meta_path := crash_dir.path_join(report_id + ".json")
	var metadata := FileAccess.get_file_as_string(meta_path) if FileAccess.file_exists(meta_path) else "{}"
	metadata = _fill_report_fields(metadata, app_id, build_id, user_message, anonymous, include_preview, _file_time(crash_dir, report_id), _player_ids(endpoint, crash_dir, report_id))
	var log_bytes := _read_log_bytes(crash_dir, report_id) if attachments else PackedByteArray()
	var dump_path := crash_dir.path_join(report_id + ".dmp")
	var dump := FileAccess.open(dump_path, FileAccess.READ) if attachments and FileAccess.file_exists(dump_path) else null
	var size := dump.get_length() if dump else 0
	var destination := endpoint.split("?")[0].split("#")[0]
	var result := "Destination: %s\nApp: %s\nBuild: %s\n" % [destination, app_id, build_id]
	result += "Memory dump: %s\nLog: %s\n\n" % [
		("%s.dmp (%d bytes)" % [report_id, size]) if size else "Excluded",
		("%s.log (%d bytes)" % [report_id, log_bytes.size()]) if not log_bytes.is_empty() else "Excluded",
	]
	if include_preview:
		var preview: Dictionary = JSON.parse_string(metadata)
		var details: Variant = preview.get("metadata")
		if typeof(details) == TYPE_DICTIONARY and details.has("preview_jpeg"):
			details["preview_jpeg"] = "Game viewport image shown above"
		metadata = JSON.stringify(preview)
	if is_blazium_games_endpoint(endpoint):
		result += JSON.stringify(_report_payload(metadata, app_id, size > 0, not log_bytes.is_empty()), "  ")
	else:
		result += JSON.stringify(JSON.parse_string(metadata), "  ")
	if not log_bytes.is_empty():
		result += "\n\nLog after redaction:\n" + log_bytes.get_string_from_utf8()
	return result


static func _upload_two_step(
	endpoint: String,
	app_id: String,
	build_id: String,
	crash_dir: String,
	report_id: String,
	client_id: String,
	metadata: String,
	dump: PackedByteArray,
	log_bytes: PackedByteArray,
	receipt: Receipt
) -> Result:
	var payload := _report_payload(metadata, app_id, not dump.is_empty(), not log_bytes.is_empty())
	payload["reads_upload_refusals"] = true
	if client_id.is_empty():
		payload.erase("id")
	else:
		payload["id"] = client_id
	var body_bytes := JSON.stringify(payload).to_utf8_buffer()
	var headers := PackedStringArray([
		"Content-Type: application/json",
		"Accept: application/json",
		"User-Agent: BlaziumCrashReporter/official",
		"X-App-Id: %s" % app_id,
		"X-Build-Id: %s" % build_id,
	])
	var resp := await _http_send(endpoint, headers, HTTPClient.METHOD_POST, body_bytes)
	var code: int = int(resp.get("code", 0))
	var resp_body: PackedByteArray = resp.get("body", PackedByteArray())
	var parsed := JSON.new()
	var resp_json: Variant = parsed.data if parsed.parse(resp_body.get_string_from_utf8()) == OK else null
	if code == 429:
		return Result.BUSY
	if code == 403:
		return Result.PAUSED if _error_code(resp_json) == 4033 else Result.UNKNOWN_BUILD
	if code < 200 or code >= 300:
		return Result.FAILED

	var data: Dictionary = {}
	if typeof(resp_json) == TYPE_DICTIONARY:
		var inner: Variant = resp_json.get("data", resp_json)
		if typeof(inner) == TYPE_DICTIONARY:
			data = inner
	# A proxy may return HTTP 200 with HTML or an error envelope. Never
	# mark the report submitted until the service acknowledges it.
	if data.get("ok") != true or resp_json.get("success", true) != true:
		return Result.FAILED
	if endpoint == OFFICIAL_ENDPOINT and (not data.get("id") is String or data.id.is_empty()):
		return Result.FAILED
	# A report can be found even if an attachment needs a retry.
	var support_code: Variant = data.get("support_code")
	if receipt != null and support_code is String and support_code.length() == 9:
		if RegEx.create_from_string("^[A-Z0-9_]{4}-[A-Z0-9_]{4}$").search(support_code) != null:
			receipt.support_code = support_code
	# The report is safe now. Its files stay on the list until they arrive too.
	var has_files := not dump.is_empty() or not log_bytes.is_empty()
	write_state(crash_dir, report_id, "files not sent" if has_files else "submitted")
	if has_files and not str(data.get("uploads_refused", "")).is_empty():
		return Result.FILES_REFUSED
	var repeated: bool = data.get("repeated") == true and data.get("uploads") is Dictionary
	var uploads: Variant = data.get("uploads", {})
	var complete := true
	for kind in ["dump", "log"]:
		var bytes := dump if kind == "dump" else log_bytes
		if bytes.is_empty():
			continue
		var info: Variant = uploads.get(kind) if typeof(uploads) == TYPE_DICTIONARY else null
		# A repeated report gets no address for a file that arrived the first time.
		if repeated and not uploads.has(kind):
			continue
		var url := str(info.get("url", "")).strip_edges() if typeof(info) == TYPE_DICTIONARY else ""
		if url.is_empty() or (endpoint == OFFICIAL_ENDPOINT and not url.begins_with(OFFICIAL_UPLOADS)):
			complete = false
			continue
		var content_type := "application/octet-stream" if kind == "dump" else "text/plain"
		var put := await _http_send(url, PackedStringArray([
			"Content-Type: " + content_type, "User-Agent: BlaziumCrashReporter/official"
		]), HTTPClient.METHOD_PUT, bytes)
		var put_code := int(put.get("code", 0))
		if put_code < 200 or put_code >= 300:
			complete = false
	if not complete:
		return Result.FILES_WAITING
	write_state(crash_dir, report_id, "submitted")
	return Result.SENT


static func _error_code(answer: Variant) -> int:
	if typeof(answer) != TYPE_DICTIONARY:
		return 0
	var inner: Variant = answer.get("error")
	return int(inner.get("code", 0)) if typeof(inner) == TYPE_DICTIONARY else int(answer.get("code", 0))


static func write_state(crash_dir: String, report_id: String, value: String) -> void:
	var state := FileAccess.open(crash_dir.path_join(report_id + ".state"), FileAccess.WRITE)
	if state:
		state.store_string(value)
		state.close()


static func _upload_multipart_legacy(
	endpoint: String,
	app_id: String,
	build_id: String,
	crash_dir: String,
	report_id: String,
	include_attachments: bool,
	metadata: String,
	dump: PackedByteArray,
	log_bytes: PackedByteArray
) -> Result:
	var boundary := "----BlaziumCrashBoundary"
	var body := PackedByteArray()
	body.append_array(_part_text(boundary, "metadata", "application/json", metadata))
	if include_attachments and not dump.is_empty():
		body.append_array(_part_file(boundary, "dump", report_id + ".dmp", "application/octet-stream", dump))
	if include_attachments and not log_bytes.is_empty():
		body.append_array(_part_file(boundary, "log", report_id + ".log", "text/plain", log_bytes))
	body.append_array(("--%s--\r\n" % boundary).to_utf8_buffer())

	var headers := PackedStringArray([
		"Content-Type: multipart/form-data; boundary=%s" % boundary,
		"User-Agent: BlaziumCrashReporter/official",
		"X-App-Id: %s" % app_id,
		"X-Build-Id: %s" % build_id,
	])
	var resp := await _http_send(endpoint, headers, HTTPClient.METHOD_POST, body)
	var response_code: int = int(resp.get("code", 0))
	if response_code >= 200 and response_code < 300:
		write_state(crash_dir, report_id, "submitted")
		return Result.SENT
	return Result.BUSY if response_code == 429 else Result.FAILED


static func _http_send(url: String, headers: PackedStringArray, method: HTTPClient.Method, body: PackedByteArray) -> Dictionary:
	var http := HTTPRequest.new()
	http.max_redirects = 0
	http.timeout = 30.0
	var tree: SceneTree = Engine.get_main_loop()
	tree.root.add_child.call_deferred(http)
	while not http.is_inside_tree():
		await tree.process_frame
	var err := http.request_raw(url, headers, method, body)
	if err != OK:
		http.queue_free()
		return {"code": 0, "body": PackedByteArray()}
	var result: Array = await http.request_completed
	http.queue_free()
	if result[0] != HTTPRequest.RESULT_SUCCESS:
		return {"code": 0, "body": PackedByteArray()}
	return {"code": int(result[1]), "body": result[3]}


static func _utc(unix: int) -> String:
	return Time.get_datetime_string_from_unix_time(unix) + "Z"


# When the dump was written, for games whose engine does not say when it crashed.
static func _file_time(crash_dir: String, report_id: String) -> String:
	for ending in [".dmp", ".script"]:
		var path := crash_dir.path_join(report_id + ending)
		if FileAccess.file_exists(path):
			var time := FileAccess.get_modified_time(path)
			return _utc(time) if time > 0 else ""
	return ""


# The engine keeps the IDs that the player agreed to beside the report. They go
# only to Blazium Games.
static func _player_ids(endpoint: String, crash_dir: String, report_id: String) -> Dictionary:
	var path := crash_dir.path_join(report_id + ".player")
	if endpoint != OFFICIAL_ENDPOINT or not FileAccess.file_exists(path):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if typeof(parsed) == TYPE_DICTIONARY else {}


static func _fill_report_fields(metadata: String, app_id: String, build_id: String, user_message: String, anonymous: bool, include_preview: bool = false, file_time: String = "", player_ids: Dictionary = {}) -> String:
	var parsed: Variant = JSON.parse_string(metadata)
	var meta: Dictionary = parsed if typeof(parsed) == TYPE_DICTIONARY else {}
	if String(meta.get("app_id", "")).is_empty() and not app_id.is_empty():
		meta["app_id"] = app_id
	if String(meta.get("build_id", "")).is_empty() and not build_id.is_empty():
		meta["build_id"] = build_id
	meta["user_message"] = user_message
	meta["anonymous"] = anonymous
	if not meta.has("crashed_at") and not file_time.is_empty():
		meta["crashed_at"] = file_time
	# The same clock as the crash, so the service can tell how long ago it was.
	meta["sent_at"] = _utc(int(Time.get_unix_time_from_system()))
	var details: Variant = meta.get("metadata")
	for key in ["install_id", "play_session_id"]:
		meta.erase(key)
		if not anonymous and player_ids.has(key):
			meta[key] = player_ids[key]
	if anonymous:
		meta.erase("country_agreed")
		if typeof(details) == TYPE_DICTIONARY and typeof(details.get("context")) == TYPE_DICTIONARY:
			details.context.erase("session_id")
	if typeof(details) == TYPE_DICTIONARY:
		if not include_preview or details.get("kind") not in ["script_error", "hang"]:
			details.erase("preview_jpeg")
			details.erase("scene_tree")
	return JSON.stringify(meta)


static func _read_log_bytes(crash_dir: String, report_id: String) -> PackedByteArray:
	# Never send the reporter's own log or a new session's log.
	var path := crash_dir.path_join(report_id + ".log")
	if not FileAccess.file_exists(path):
		return PackedByteArray()
	var file := FileAccess.open(path, FileAccess.READ)
	if not file:
		return PackedByteArray()
	file.seek(maxi(0, file.get_length() - 65536))
	var text := file.get_buffer(65536).get_string_from_utf8()
	# Match the service's bug-log redactions before any network request.
	for pattern in [
		r"eyJ[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}(?:\.[A-Za-z0-9_\-]*)?",
		r"\bbgames_[A-Za-z0-9_\-]+",
		r"(?i)[?&](?:t|s|token)=[^&\s]+",
		r"\b7656119\d{10}\b",
		r'(?i)"?discord_id"?\s*[:=]\s*"?[^"\s,&]+',
		r"(?i)bearer\s+[A-Za-z0-9._\-+/=]{8,}",
		r"(?i)(?:api[_-]?key|x-api-key|x-crash-authorization|x-ingest-secret)\s*[:=]\s*\S+",
		r"(?i)(?:session|connect\.sid|auth_token|jwt)=[^;\s]+",
		r"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}",
	]:
		text = RegEx.create_from_string(pattern).sub(text, "<redacted>", true)
	return text.to_utf8_buffer()


static func _part_text(boundary: String, name: String, content_type: String, text: String) -> PackedByteArray:
	var header := "--%s\r\nContent-Disposition: form-data; name=\"%s\"\r\nContent-Type: %s\r\n\r\n" % [boundary, name, content_type]
	return header.to_utf8_buffer() + text.to_utf8_buffer() + "\r\n".to_utf8_buffer()


static func _part_file(boundary: String, name: String, filename: String, content_type: String, data: PackedByteArray) -> PackedByteArray:
	var header := "--%s\r\nContent-Disposition: form-data; name=\"%s\"; filename=\"%s\"\r\nContent-Type: %s\r\n\r\n" % [boundary, name, filename, content_type]
	return header.to_utf8_buffer() + data + "\r\n".to_utf8_buffer()
