extends RefCounted

const OFFICIAL_ENDPOINT := "https://api.blazium.online/api/v1/public/crashes"
const OFFICIAL_APPS := {
	"5372c6e5-68ec-4251-938b-16b21258f34c": "Blazium Editor",
	"3bc330b6-0395-4c1b-a4f1-62559c174ed5": "Blazium Hub",
	"6cc5f730-34ed-4ba2-aaec-77a1197fdb25": "Blazium Games Launcher",
}


static func accepts_report_code(endpoint: String, app_id: String) -> bool:
	if endpoint != OFFICIAL_ENDPOINT:
		return false
	if OFFICIAL_APPS.has(app_id):
		return true
	var pattern := RegEx.create_from_string("^[0-9a-f]{8}-([0-9a-f]{4}-){3}[0-9a-f]{12}$")
	return app_id.length() == 36 and pattern.search(app_id) != null


static func approval_url(endpoint: String, app: String, build: String, metadata: Dictionary) -> String:
	if not accepts_report_code(endpoint, app) or not valid_build(build):
		return ""
	var base := "https://blazium.games/crash-approval?app=%s&build=%s" % [app.uri_encode(), build.uri_encode()]
	if OFFICIAL_APPS.has(app):
		return base
	var payload := _report_payload(JSON.stringify(metadata), app, false, false)
	var url := base + "&purpose=game_report"
	for key in ["os", "arch", "channel"]:
		var field := str(payload.get(key, ""))
		if field.length() > 32 or not valid_build(field):
			return ""
		url += "&%s=%s" % [key, field.uri_encode()]
	return url


static func valid_build(build: String) -> bool:
	var pattern := RegEx.create_from_string("^[A-Za-z0-9][A-Za-z0-9._+-]{0,63}$")
	return pattern.search(build) != null and not build.contains("\n")


static func is_blazium_games_endpoint(endpoint: String) -> bool:
	var low := endpoint.strip_edges().to_lower()
	return low.contains("/api/v1/public/crashes")


static func upload(
	endpoint: String,
	app_id: String,
	build_id: String,
	crash_dir: String,
	report_id: String,
	include_attachments: bool,
	user_message: String,
	anonymous: bool,
	report_code: String = "",
	include_preview: bool = false
) -> Error:
	if app_id.contains("\r") or app_id.contains("\n") or build_id.contains("\r") or build_id.contains("\n"):
		return ERR_INVALID_PARAMETER
	if OFFICIAL_APPS.has(app_id) and not accepts_report_code(endpoint, app_id):
		return ERR_UNAUTHORIZED
	# Credentials must never be forwarded to a custom URL or a redirect.
	if not report_code.is_empty():
		if not accepts_report_code(endpoint, app_id) or not valid_build(build_id) or report_code.length() > 1024:
			return ERR_UNAUTHORIZED
		var pattern := RegEx.create_from_string("^[A-Za-z0-9_-]+[.][A-Za-z0-9_-]+[.][A-Za-z0-9_-]+$")
		if pattern.search(report_code) == null or report_code.contains("\n"):
			return ERR_UNAUTHORIZED
	elif accepts_report_code(endpoint, app_id):
		return ERR_UNAUTHORIZED
	var dump_path := crash_dir.path_join(report_id + ".dmp")
	var dump := PackedByteArray()
	if include_attachments and not report_id.begins_with("script-"):
		if not FileAccess.file_exists(dump_path):
			return ERR_FILE_NOT_FOUND
		dump = FileAccess.get_file_as_bytes(dump_path)
	var metadata := "{}"
	var meta_path := crash_dir.path_join(report_id + ".json")
	if FileAccess.file_exists(meta_path):
		metadata = FileAccess.get_file_as_string(meta_path)
	metadata = _fill_report_fields(metadata, app_id, build_id, user_message, anonymous, include_preview)
	var log_bytes := PackedByteArray()
	if include_attachments:
		log_bytes = _read_log_bytes(crash_dir, report_id)

	if is_blazium_games_endpoint(endpoint):
		return await _upload_two_step(endpoint, app_id, build_id, crash_dir, report_id, metadata, dump, log_bytes, report_code)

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
	if not payload.has("channel") and accepts_report_code(OFFICIAL_ENDPOINT, app_id):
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
	metadata = _fill_report_fields(metadata, app_id, build_id, user_message, anonymous, include_preview)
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
	metadata: String,
	dump: PackedByteArray,
	log_bytes: PackedByteArray,
	report_code: String
) -> Error:
	var payload := _report_payload(metadata, app_id, not dump.is_empty(), not log_bytes.is_empty())
	var body_bytes := JSON.stringify(payload).to_utf8_buffer()
	var headers := PackedStringArray([
		"Content-Type: application/json",
		"Accept: application/json",
		"User-Agent: BlaziumCrashReporter/official",
		"X-App-Id: %s" % app_id,
		"X-Build-Id: %s" % build_id,
	])
	if not report_code.is_empty():
		headers.append("X-Crash-Authorization: %s" % report_code)
	var resp := await _http_send(endpoint, headers, HTTPClient.METHOD_POST, body_bytes)
	var code: int = int(resp.get("code", 0))
	if code == 403 and not report_code.is_empty():
		return ERR_UNAVAILABLE
	if code == 401 or code == 409:
		return ERR_UNAUTHORIZED
	if code == 429:
		return ERR_BUSY
	if code < 200 or code >= 300:
		return FAILED

	var resp_body: PackedByteArray = resp.get("body", PackedByteArray())
	var resp_json: Variant = JSON.parse_string(resp_body.get_string_from_utf8())
	var data: Dictionary = {}
	if typeof(resp_json) == TYPE_DICTIONARY:
		var inner: Variant = resp_json.get("data", resp_json)
		if typeof(inner) == TYPE_DICTIONARY:
			data = inner
	# A successful POST has consumed the one-time grant, even when the
	# attachment quota was reached. Do not create a duplicate report.
	var state := FileAccess.open(crash_dir.path_join(report_id + ".state"), FileAccess.WRITE)
	if state:
		state.store_string("submitted")
		state.close()
	var uploads: Variant = data.get("uploads", {})
	var complete := true
	for kind in ["dump", "log"]:
		var bytes := dump if kind == "dump" else log_bytes
		if bytes.is_empty():
			continue
		var info: Variant = uploads.get(kind) if typeof(uploads) == TYPE_DICTIONARY else null
		var url := str(info.get("url", "")).strip_edges() if typeof(info) == TYPE_DICTIONARY else ""
		if url.is_empty() or (accepts_report_code(endpoint, app_id) and not url.begins_with("https://uploader.blazium.online/api/v1/public/crash/")):
			complete = false
			continue
		var content_type := "application/octet-stream" if kind == "dump" else "text/plain"
		var put := await _http_send(url, PackedStringArray([
			"Content-Type: " + content_type, "User-Agent: BlaziumCrashReporter/official"
		]), HTTPClient.METHOD_PUT, bytes)
		var put_code := int(put.get("code", 0))
		if put_code < 200 or put_code >= 300:
			complete = false
	return OK if complete else ERR_FILE_CANT_WRITE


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
) -> Error:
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
		var state := FileAccess.open(crash_dir.path_join(report_id + ".state"), FileAccess.WRITE)
		if state:
			state.store_string("submitted")
			state.close()
		return OK
	return FAILED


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
	return {"code": int(result[1]), "body": result[3]}


static func _fill_report_fields(metadata: String, app_id: String, build_id: String, user_message: String, anonymous: bool, include_preview: bool = false) -> String:
	var parsed: Variant = JSON.parse_string(metadata)
	var meta: Dictionary = parsed if typeof(parsed) == TYPE_DICTIONARY else {}
	if String(meta.get("app_id", "")).is_empty() and not app_id.is_empty():
		meta["app_id"] = app_id
	if String(meta.get("build_id", "")).is_empty() and not build_id.is_empty():
		meta["build_id"] = build_id
	meta["user_message"] = user_message
	meta["anonymous"] = anonymous
	var details: Variant = meta.get("metadata")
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
