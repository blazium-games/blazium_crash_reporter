extends RefCounted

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
	anonymous: bool
) -> Error:
	var dump_path := crash_dir.path_join(report_id + ".dmp")
	var dump := PackedByteArray()
	if include_attachments:
		if not FileAccess.file_exists(dump_path):
			return ERR_FILE_NOT_FOUND
		dump = FileAccess.get_file_as_bytes(dump_path)
	var metadata := "{}"
	var meta_path := crash_dir.path_join(report_id + ".json")
	if FileAccess.file_exists(meta_path):
		metadata = FileAccess.get_file_as_string(meta_path)
	metadata = _fill_report_fields(metadata, app_id, build_id, user_message, anonymous)
	var log_bytes := PackedByteArray()
	if include_attachments:
		log_bytes = _read_log_bytes(crash_dir)

	if is_blazium_games_endpoint(endpoint):
		return await _upload_two_step(endpoint, app_id, build_id, crash_dir, report_id, metadata, dump, log_bytes)

	return await _upload_multipart_legacy(endpoint, app_id, build_id, crash_dir, report_id, include_attachments, metadata, dump, log_bytes)


static func _upload_two_step(
	endpoint: String,
	app_id: String,
	build_id: String,
	crash_dir: String,
	report_id: String,
	metadata: String,
	dump: PackedByteArray,
	log_bytes: PackedByteArray
) -> Error:
	var parsed: Variant = JSON.parse_string(metadata)
	var payload: Dictionary = parsed if typeof(parsed) == TYPE_DICTIONARY else {}
	payload["has_dump"] = not dump.is_empty()
	payload["has_log"] = not log_bytes.is_empty()
	if not app_id.is_empty() and not payload.has("game_id"):
		payload["game_id"] = app_id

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
	if code < 200 or code >= 300:
		return FAILED

	var resp_body: PackedByteArray = resp.get("body", PackedByteArray())
	var resp_json: Variant = JSON.parse_string(resp_body.get_string_from_utf8())
	var data: Dictionary = {}
	if typeof(resp_json) == TYPE_DICTIONARY:
		var inner: Variant = resp_json.get("data", resp_json)
		if typeof(inner) == TYPE_DICTIONARY:
			data = inner
	var uploads: Variant = data.get("uploads", {})
	if typeof(uploads) == TYPE_DICTIONARY:
		if not dump.is_empty() and uploads.has("dump"):
			var dump_info: Variant = uploads["dump"]
			if typeof(dump_info) == TYPE_DICTIONARY:
				var dump_url := str(dump_info.get("url", "")).strip_edges()
				if not dump_url.is_empty():
					var put_res := await _http_send(
						dump_url,
						PackedStringArray(["Content-Type: application/octet-stream", "User-Agent: BlaziumCrashReporter/official"]),
						HTTPClient.METHOD_PUT,
						dump
					)
					if int(put_res.get("code", 0)) < 200 or int(put_res.get("code", 0)) >= 300:
						return FAILED
		if not log_bytes.is_empty() and uploads.has("log"):
			var log_info: Variant = uploads["log"]
			if typeof(log_info) == TYPE_DICTIONARY:
				var log_url := str(log_info.get("url", "")).strip_edges()
				if not log_url.is_empty():
					await _http_send(
						log_url,
						PackedStringArray(["Content-Type: text/plain", "User-Agent: BlaziumCrashReporter/official"]),
						HTTPClient.METHOD_PUT,
						log_bytes
					)

	var state := FileAccess.open(crash_dir.path_join(report_id + ".state"), FileAccess.WRITE)
	if state:
		state.store_string("submitted")
		state.close()
	return OK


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


static func _fill_report_fields(metadata: String, app_id: String, build_id: String, user_message: String, anonymous: bool) -> String:
	var parsed: Variant = JSON.parse_string(metadata)
	var meta: Dictionary = parsed if typeof(parsed) == TYPE_DICTIONARY else {}
	if String(meta.get("app_id", "")).is_empty() and not app_id.is_empty():
		meta["app_id"] = app_id
	if String(meta.get("build_id", "")).is_empty() and not build_id.is_empty():
		meta["build_id"] = build_id
	meta["user_message"] = user_message
	meta["anonymous"] = anonymous
	return JSON.stringify(meta)


static func _read_log_bytes(crash_dir: String) -> PackedByteArray:
	var names := PackedStringArray(["godot.log", "blazium.log"])
	var dirs := PackedStringArray([
		crash_dir.get_base_dir().path_join("logs"),
		OS.get_user_data_dir().path_join("logs"),
	])
	for dir_path in dirs:
		for name in names:
			var log_path: String = dir_path.path_join(name)
			if FileAccess.file_exists(log_path):
				return FileAccess.get_file_as_bytes(log_path)
	return PackedByteArray()


static func _part_text(boundary: String, name: String, content_type: String, text: String) -> PackedByteArray:
	var header := "--%s\r\nContent-Disposition: form-data; name=\"%s\"\r\nContent-Type: %s\r\n\r\n" % [boundary, name, content_type]
	return header.to_utf8_buffer() + text.to_utf8_buffer() + "\r\n".to_utf8_buffer()


static func _part_file(boundary: String, name: String, filename: String, content_type: String, data: PackedByteArray) -> PackedByteArray:
	var header := "--%s\r\nContent-Disposition: form-data; name=\"%s\"; filename=\"%s\"\r\nContent-Type: %s\r\n\r\n" % [boundary, name, filename, content_type]
	return header.to_utf8_buffer() + data + "\r\n".to_utf8_buffer()
