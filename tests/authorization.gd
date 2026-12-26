extends SceneTree

const Uploader := preload("res://scripts/uploader.gd")
const HUB := "3bc330b6-0395-4c1b-a4f1-62559c174ed5"
const REPORT := "consent-test"
const GAME := "11111111-1111-4111-8111-111111111111"
const SENT := "0b9c2c5e-7a5e-4f0e-9d53-1f2a3b4c5d6e"
var failures := 0


func _initialize() -> void:
	call_deferred("_test")


func _check(ok: bool, description: String) -> void:
	if not ok:
		failures += 1
		printerr(description)


func _test() -> void:
	var folder := OS.get_user_data_dir().path_join("test-%s" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(folder)
	for ext in ["dmp", "log", "json"]:
		var f := FileAccess.open(folder.path_join(REPORT + "." + ext), FileAccess.WRITE)
		if ext == "json":
			f.store_string(JSON.stringify({"app_id": HUB, "build_id": "0.1.35"}))
		elif ext == "log":
			f.store_string('scene 5: account@example.com "discord_id": "12345" api_key=hidden\nBearer secret-string\nsession=private')
		f.close()
	var main = load("res://scenes/main.tscn").instantiate()
	main.crash_dir = folder
	main.build_id = "0.1.36"
	main.app_id = HUB
	root.add_child(main)
	await process_frame
	_check(main.get_node_or_null("%Code") == null, "Sending needs no code")
	_check(main._resolved_identity().build_id == "0.1.35", "Expected the crash's original release")
	_check(not main.include_attachments.button_pressed, "Attachments require explicit consent")
	var preview := Uploader.report_preview(Uploader.OFFICIAL_ENDPOINT, HUB, "0.1.35", folder, REPORT, false, "", true)
	_check(preview.contains("Log: Excluded") and not preview.contains("scene 5"), "Consent applies to preview")
	preview = Uploader.report_preview(Uploader.OFFICIAL_ENDPOINT, HUB, "0.1.35", folder, REPORT, true, "", true)
	_check(preview.contains("scene 5") and not preview.contains("hidden"), "Preview the redacted log only")
	var result := await Uploader.upload("https://example.invalid/api/v1/public/crashes", HUB, "0.1", folder, REPORT, false, "", true)
	_check(result == Uploader.Result.FAILED, "Official reports go only to Blazium")
	_check(not Uploader.valid_identity(HUB, "broken\nheader") and not Uploader.valid_identity("", "1"), "Refuse an invalid header")
	_check(Uploader.valid_identity(GAME, "2026.12 rc 1"), "Accept a game's own version")
	await _test_sending(folder, main)
	main.app_id = HUB
	main.app_id = "other"
	_check(main._resolved_identity().app_id.is_empty(), "Reject relabelled reports")
	var safe := Uploader._read_log_bytes(folder, REPORT).get_string_from_utf8()
	_check(safe.contains("scene 5") and safe.count("<redacted>") == 5, "Log redaction before upload")
	_check(Uploader._read_log_bytes(folder, "other").is_empty(), "Never substitute unrelated log")
	var raw := JSON.stringify({"metadata":{"kind":"hang", "preview_jpeg":"sample-image", "scene_tree":["Node"]}})
	var excluded := Uploader._fill_report_fields(raw, HUB, "0.1", "", true)
	_check(not excluded.contains("preview_jpeg") and not excluded.contains("scene_tree"), "Exclude visuals by default")
	_check(Uploader._fill_report_fields(raw, HUB, "0.1", "", true, true).contains("sample-image"), "Include selected previews")
	raw = raw.replace("hang", "crash")
	_check(not Uploader._fill_report_fields(raw, HUB, "0.1", "", true, true).contains("sample-image"), "Never include a native crash screenshot")
	main._on_discard()
	main.app_id = HUB
	var script_id := "script-fixture"
	var marker := FileAccess.open(folder.path_join(script_id + ".script"), FileAccess.WRITE)
	marker.close()
	var sidecar := FileAccess.open(folder.path_join(script_id + ".json"), FileAccess.WRITE)
	sidecar.store_string(JSON.stringify({"app_id": HUB, "build_id": "0.1.35", "metadata": {"kind": "script_error", "scene_tree": [{"name": "Warehouse"}], "preview_jpeg": "a".repeat(4001)}}))
	sidecar.close()
	main._refresh()
	var include: CheckBox = main.get_node("%IncludePreview")
	_check(main._selected_id() == script_id and main.include_attachments.disabled, "Script errors have no dump")
	_check(include.visible and not include.button_pressed, "Visuals require separate approval")
	include.button_pressed = true
	main._on_preview()
	_check(not include.button_pressed and main.get_node("%Details").visible, "Keep details available after an oversized preview")
	_check(not main.get_node("%Contents").text.contains("Warehouse"), "Exclude invalid previews and their outlines")
	main.get_node("%Details").hide()
	var image := Image.create(8, 8, false, Image.FORMAT_RGB8)
	image.fill(Color.BLUE)
	var jpeg := Marshalls.raw_to_base64(image.save_jpg_to_buffer())
	main.reports[0].metadata.metadata.preview_jpeg = jpeg
	include.button_pressed = true
	main._on_preview()
	_check(main.get_node("%ImagePreview").visible and include.button_pressed, "Show a valid JPEG after consent")
	main.get_node("%Details").hide()
	main._on_discard()
	_check(not include.visible, "Reset preview visibility")
	_check(main.reports.is_empty(), "Empty the list on discard")
	_check(DirAccess.get_files_at(folder).is_empty(), "Clear only the fixture's attachments")
	DirAccess.remove_absolute(folder)
	print("Crash report failures: ", failures)
	quit(1 if failures else 0)


# Answers one request on this computer, then returns what was sent.
func _answer(server: TCPServer, status: int, body: String) -> Dictionary:
	while not server.is_connection_available():
		await process_frame
	var peer := server.take_connection()
	var got := PackedByteArray()
	var head := -1
	var length := 0
	while head < 0 or got.size() < head + 4 + length:
		peer.poll()
		if peer.get_available_bytes() > 0:
			got.append_array(peer.get_data(peer.get_available_bytes())[1])
		if head < 0:
			head = got.get_string_from_ascii().find("\r\n\r\n")
			if head >= 0:
				for line in got.slice(0, head).get_string_from_ascii().split("\r\n"):
					if line.to_lower().begins_with("content-length:"):
						length = int(line.split(":")[1])
		await process_frame
	var answer := "HTTP/1.1 %d X\r\nContent-Type: application/json\r\nContent-Length: %d\r\nConnection: close\r\n\r\n%s" % [status, body.length(), body]
	peer.put_data(answer.to_utf8_buffer())
	for i in 5:
		await process_frame
	peer.disconnect_from_host()
	return {"head": got.slice(0, head).get_string_from_ascii(), "body": got.slice(head + 4).get_string_from_utf8()}


func _send(url: String, folder: String, files: bool, out: Array) -> void:
	out.append(await Uploader.upload(url, GAME, "0.1.0", folder, SENT, files, "", true))


func _state(folder: String) -> String:
	return FileAccess.get_file_as_string(folder.path_join(SENT + ".state"))


func _test_sending(folder: String, main: Control) -> void:
	for ext in ["dmp", "json"]:
		var f := FileAccess.open(folder.path_join(SENT + "." + ext), FileAccess.WRITE)
		f.store_string("dump" if ext == "dmp" else JSON.stringify({"app_id": GAME, "build_id": "0.1.0", "os": "Windows", "arch": "x86_64", "build_channel": "release"}))
		f.close()
	main.app_id = ""
	main.build_id = ""
	main.report_id = SENT
	main._refresh()
	_check(main._resolved_identity() == {"app_id": GAME, "build_id": "0.1.0", "endpoint": Uploader.OFFICIAL_ENDPOINT}, "Any game may use the Blazium address")

	var server := TCPServer.new()
	_check(server.listen(0, "127.0.0.1") == OK, "Could not start the test server")
	var host := "http://127.0.0.1:%d" % server.get_local_port()
	var url := host + "/api/v1/public/crashes"
	var waiting := JSON.stringify({"ok": true, "uploads": {"dump": {"url": host + "/file"}}})

	var out := []
	# A successful HTTP status alone cannot remove a report without files.
	for answer in ["<html>unavailable</html>", "{}", "null", '{"ok":false}', '{"success":false,"data":{"ok":true}}']:
		out.clear()
		_send(url, folder, false, out)
		await _answer(server, 200, answer)
		while out.is_empty():
			await process_frame
		_check(out[0] == Uploader.Result.FAILED, "Reject an unconfirmed receipt")
		_check(not FileAccess.file_exists(folder.path_join(SENT + ".state")), "Keep the report pending")
	out.clear()
	_send(url, folder, true, out)
	var first := await _answer(server, 201, waiting)
	var sent: Dictionary = JSON.parse_string(first.body)
	_check(first.head.contains("X-App-Id: " + GAME) and first.head.contains("X-Build-Id: 0.1.0"), "Send both IDs")
	_check(not first.head.to_lower().contains("authorization"), "Send no code")
	_check(sent.id == SENT and sent.channel == "stable" and sent.reads_upload_refusals and sent.has_dump, "Describe the report")
	await _answer(server, 500, "")
	while out.is_empty():
		await process_frame
	_check(out[0] == Uploader.Result.FILES_WAITING and _state(folder) == "files not sent", "Keep files that did not arrive")
	main._refresh()
	_check(main._selected_id() == SENT, "A report with waiting files stays on the list")

	out.clear()
	_send(url, folder, true, out)
	var again := await _answer(server, 200, JSON.stringify({"ok": true, "repeated": true, "uploads": {"dump": {"url": host + "/file"}}}))
	_check(JSON.parse_string(again.body).id == SENT, "A retry repeats the ID")
	var file := await _answer(server, 200, "{}")
	while out.is_empty():
		await process_frame
	_check(file.body == "dump" and out[0] == Uploader.Result.SENT and _state(folder) == "submitted", "Finish the first report")

	for row in [
		[200, {"ok": true, "repeated": true}, Uploader.Result.FILES_WAITING],
		[200, {"ok": true, "repeated": true, "uploads": {"dump": null}}, Uploader.Result.FILES_WAITING],
		[200, {"ok": true, "repeated": true, "uploads": {}}, Uploader.Result.SENT],
		[201, {"ok": true, "uploads": {}, "uploads_refused": "daily_file_limit"}, Uploader.Result.FILES_REFUSED],
		[201, {"ok": true, "uploads": {}}, Uploader.Result.FILES_WAITING],
		[403, {"error": {"code": 4030}}, Uploader.Result.UNKNOWN_BUILD],
		[403, {"error": {"code": 4033}}, Uploader.Result.PAUSED],
		[429, {}, Uploader.Result.BUSY],
		[500, {}, Uploader.Result.FAILED],
	]:
		out.clear()
		_send(url, folder, true, out)
		await _answer(server, row[0], JSON.stringify(row[1]))
		while out.is_empty():
			await process_frame
		_check(out[0] == row[2], "Answer %s gave %s" % [row, out[0]])
	# Exercise the window with a retry, an older service and a successful send.
	main.endpoint = url
	var copy: Button = main.get_node("%CopySupportCode")
	for response in [
		{"ok": true, "support_code": "3F9A-01BC", "uploads_refused": "daily_file_limit"},
		{"ok": true, "support_code": "bad\nvalue", "uploads": {}},
		{"ok": true, "uploads": {}},
		{"data": {"ok": true, "support_code": "3F9A-01BC", "repeated": true, "uploads": {}}},
	]:
		main._refresh()
		main.include_attachments.button_pressed = true
		main._on_send()
		_check(not copy.visible, "Hide the previous receipt while sending")
		await _answer(server, 201, JSON.stringify(response))
		while main.get_node("%Send").disabled:
			await process_frame
		var expected: bool = response.has("data") or response.has("uploads_refused")
		_check(copy.visible == expected and main.support_code == ("3F9A-01BC" if expected else ""), "Show only a valid service code")
	main.endpoint = ""
	server.stop()

	_check(Uploader.stable_report_id(GAME, "script-1", "") == "", "A short ID without details is not sent")
	var short := Uploader.stable_report_id(GAME, "script-1", "{}")
	_check(short.length() == 64 and short == Uploader.stable_report_id(GAME, "script-1", "{}"), "A short ID becomes a stable one")
	for ext in ["dmp", "json", "state"]:
		DirAccess.remove_absolute(folder.path_join(SENT + "." + ext))
	main.report_id = ""
	main._refresh()
