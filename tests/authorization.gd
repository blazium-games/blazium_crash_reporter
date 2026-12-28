extends SceneTree

const Uploader := preload("res://scripts/uploader.gd")
const ReportText := preload("res://scripts/report_text.gd")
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
	TranslationServer.set_locale("en")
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
	main.get_node("Watch").stop() # It would end the test.
	await process_frame
	await _test_withdrawn()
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
	_check(safe.contains("scene 5") and safe.count("<redacted>") == 4 and safe.contains("<email>"), "Log redaction before upload")
	_check(Uploader._read_log_bytes(folder, "other").is_empty(), "Never substitute unrelated log")
	var raw := JSON.stringify({"metadata":{"kind":"hang", "preview_jpeg":"sample-image", "scene_tree":["Node"]}})
	var excluded := Uploader._fill_report_fields(raw, HUB, "0.1", "", true)
	_check(not excluded.contains("preview_jpeg") and not excluded.contains("scene_tree"), "Exclude visuals by default")
	_check(Uploader._fill_report_fields(raw, HUB, "0.1", "", true, true).contains("sample-image"), "Include selected previews")
	raw = raw.replace("hang", "crash")
	_check(not Uploader._fill_report_fields(raw, HUB, "0.1", "", true, true).contains("sample-image"), "Never include a native crash screenshot")
	var ids := {"install_id": "a".repeat(32), "play_session_id": "b".repeat(32)}
	var beside := FileAccess.open(folder.path_join(REPORT + ".player"), FileAccess.WRITE)
	beside.store_string(JSON.stringify(ids))
	beside.close()
	_check(Uploader._player_ids("https://example.invalid/api/v1/public/crashes", folder, REPORT).is_empty(), "Send the IDs only to Blazium Games")
	_check(Uploader.report_preview(Uploader.OFFICIAL_ENDPOINT, HUB, "0.1.35", folder, REPORT, false, "", false).contains(ids.install_id), "Show the IDs before sending")
	_check(not Uploader.report_preview(Uploader.OFFICIAL_ENDPOINT, HUB, "0.1.35", folder, REPORT, false, "", true).contains(ids.install_id), "Leave the IDs out of an anonymous report")
	ids = Uploader._player_ids(Uploader.OFFICIAL_ENDPOINT, folder, REPORT)
	var run := {"crashed_at": "2026-12-20T10:00:00Z",
		"metadata": {"kind": "crash", "context": {"scene": "Menu", "session_id": "c".repeat(32)}}}
	var named: Dictionary = JSON.parse_string(Uploader._fill_report_fields(JSON.stringify(run), HUB, "0.1", "", false, false, "2026-12-21T10:00:00Z", ids))
	_check(named.install_id == ids.install_id and named.play_session_id == ids.play_session_id, "Send the IDs the engine wrote after the player agreed")
	_check(named.crashed_at == run.crashed_at and named.sent_at.length() == 20 and named.sent_at.ends_with("Z"), "Send the time of the crash and of sending")
	var hidden := Uploader._fill_report_fields(JSON.stringify(run), HUB, "0.1", "", true, false, "", ids)
	_check(not hidden.contains("aaaa") and not hidden.contains("bbbb") and not hidden.contains("cccc"), "An anonymous report has no installation and no session")
	_check(hidden.contains("Menu") and hidden.contains(run.crashed_at), "An anonymous report keeps the scene and the time")
	var older: Dictionary = JSON.parse_string(Uploader._fill_report_fields("{}", HUB, "0.1", "", true, false, Uploader._file_time(folder, REPORT)))
	_check(absf(Time.get_unix_time_from_datetime_string(older.crashed_at.trim_suffix("Z")) - Time.get_unix_time_from_system()) < 120.0, "Use the time of the dump for older games")
	_test_report_format()
	_test_report_text()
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
		_check(_state(folder) == "shown", "Keep the report pending")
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
		while main.get_node("%Refresh").disabled:
			await process_frame
		var expected: bool = response.has("data") or response.has("uploads_refused")
		_check(copy.visible == expected and main.support_code == ("3F9A-01BC" if expected else ""), "Show only a valid service code")
	# The other report goes out of the way, so that this one is the last.
	DirAccess.rename_absolute(folder.path_join(REPORT + ".dmp"), folder.path_join(REPORT + ".away"))
	await _test_window(folder, main, server)
	DirAccess.rename_absolute(folder.path_join(REPORT + ".away"), folder.path_join(REPORT + ".dmp"))
	main.endpoint = ""
	server.stop()

	_check(Uploader.stable_report_id(GAME, "script-1", "") == "", "A short ID without details is not sent")
	var short := Uploader.stable_report_id(GAME, "script-1", "{}")
	_check(short.length() == 64 and short == Uploader.stable_report_id(GAME, "script-1", "{}"), "A short ID becomes a stable one")
	for ext in ["dmp", "json", "state"]:
		DirAccess.remove_absolute(folder.path_join(SENT + "." + ext))
	main.report_id = ""
	main._refresh()
	_test_translations()


# What the player sees when a report fails, arrives without files, and is saved.
func _test_window(folder: String, main: Control, server: TCPServer) -> void:
	var meta := {"app_id": GAME, "build_id": "0.1.0", "app_name": "Kart\nRacer", "contact_url": "javascript:alert(1)"}
	var write := func() -> void:
		var f := FileAccess.open(folder.path_join(SENT + ".json"), FileAccess.WRITE)
		f.store_string(JSON.stringify(meta))
		f.close()
		DirAccess.remove_absolute(folder.path_join(SENT + ".state"))
		main.seen.clear() # As in a new window.
		main.report_id = SENT
		main._refresh()
	write.call()
	var send: Button = main.get_node("%Send")
	var save: Button = main.get_node("%SaveCopy")
	var contact: LinkButton = main.get_node("%ContactLink")
	_check(_state(folder) == "shown", "Remember that the player has seen the report")
	Uploader.write_state(folder, SENT, "failed\nNo network")
	main.seen.clear() # As in a new window.
	main._refresh()
	_check(_state(folder) == "shown", "Seeing it counts also after the engine could not send it")
	_check(main.get_node("%Title").text == "Crash report: Kart Racer", "Name the game on one line")
	_check(not contact.visible and contact.uri.is_empty(), "Open web and mail links only")
	_check(not save.visible and send.text == "Send Report", "Offer a retry only after a failure")
	meta.contact_url = "https://example.com/help"
	write.call()
	_check(contact.visible and contact.uri == meta.contact_url, "Show the developer's contact")
	await _test_gamepad_press(main)

	main.user_message.text = "I opened the map"
	main.include_attachments.button_pressed = true
	main._on_send()
	await _answer(server, 500, "")
	while main.get_node("%Refresh").disabled:
		await process_frame
	_check(send.text == "Try again" and save.visible, "Offer a retry and a copy")
	_check(_state(folder) == "failed", "Let the engine offer a failed report once more")
	main._refresh()
	_check(_state(folder) == "failed", "A refresh keeps that")
	main.include_attachments.button_pressed = true
	main.user_message.text = "I opened the map"
	main._offer_retry(true)
	_check(main.user_message.text == "I opened the map" and main.include_attachments.button_pressed, "Keep the player's choices for the retry")
	var tab := InputEventKey.new()
	tab.keycode = KEY_TAB
	await _test_reach(main, tab, "Tab")
	var shoulder := InputEventJoypadButton.new()
	shoulder.button_index = JOY_BUTTON_RIGHT_SHOULDER
	await _test_reach(main, shoulder, "The gamepad")

	var copy := folder.path_join("copy.txt")
	main._save_copy(copy)
	var text := FileAccess.get_file_as_string(copy)
	_check(text.contains("I opened the map") and FileAccess.get_file_as_string(folder.path_join("copy.dmp")) == "dump", "Save what the player chose")
	DirAccess.remove_absolute(copy)
	DirAccess.remove_absolute(folder.path_join("copy.dmp"))
	main.include_attachments.button_pressed = false
	main._save_copy(copy)
	_check(not FileAccess.file_exists(folder.path_join("copy.dmp")), "Save no dump without consent")
	DirAccess.remove_absolute(copy)

	main.include_attachments.button_pressed = true
	main._on_send()
	await _answer(server, 201, JSON.stringify({"ok": true, "support_code": "3F9A-01BC", "uploads": {}}))
	while main.get_node("%Refresh").disabled:
		await process_frame
	_check(send.text == "Try again" and main.include_attachments.button_pressed, "One press sends the missing files")
	_check(main.reports_list.get_item_text(0).ends_with("files not sent"), "Say which report misses files")
	main.include_attachments.button_pressed = false
	main._on_send()
	_check(not main.get_node("%Refresh").disabled and _state(folder) == "files not sent", "Never call a report complete without its files")
	main.include_attachments.button_pressed = true
	main._on_send()
	await _answer(server, 200, JSON.stringify({"ok": true, "support_code": "3F9A-01BC", "repeated": true, "uploads": {}}))
	while main.get_node("%Refresh").disabled:
		await process_frame
	_check(main.reports.is_empty() and send.disabled and not save.visible, "Nothing is left to send")
	_check(contact.visible and main.support_code == "3F9A-01BC", "Keep the code and the contact after sending")
	contact.hide()


# Moving focus alone does not test the lower button. Use Refresh so no report is sent.
func _test_gamepad_press(main: Control) -> void:
	var refresh: Button = main.get_node("%Refresh")
	refresh.grab_focus()
	if root.gui_get_focus_owner() != refresh:
		_check(false, "Focus Refresh before pressing it")
		return
	var presses := []
	var record := func() -> void: presses.append(true)
	refresh.pressed.connect(record)
	for down in [true, false]:
		var button := InputEventJoypadButton.new()
		button.button_index = JOY_BUTTON_A
		button.pressed = down
		root.push_input(button)
		await process_frame
	refresh.pressed.disconnect(record)
	_check(presses.size() == 1, "The lower gamepad button presses the focused control once")


# Every control that is visible and enabled can be reached without a mouse.
func _test_reach(main: Control, step: InputEvent, what: String) -> void:
	main.reports_list.grab_focus()
	var reached := {}
	for i in 30:
		reached[root.gui_get_focus_owner()] = true
		var event := step.duplicate()
		event.pressed = true
		root.push_input(event)
		await process_frame
	for control: Control in [
		main.reports_list, main.user_message, main.send_anonymous, main.include_attachments,
		main.get_node("%SaveCopy"), main.get_node("%ContactLink"), main.get_node("%Close"), main.get_node("%Send"),
		main.get_node("%Preview"), main.get_node("%Discard"), main.get_node("%Refresh"),
	]:
		_check(reached.has(control), "%s does not reach %s" % [what, control.name])


# The engine, the Unity package and the service test against the same file.
# It is published at https://docs.blazium.games/schemas/report-format-v1.json
func _test_report_format() -> void:
	var file: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://tests/report-format-v1.json"))
	var bodies := {}
	for report: Dictionary in file.reports:
		bodies[report.id] = report.body
	for id in ["window_crash", "window_crash_anonymous"]:
		var want: Dictionary = bodies[id]
		var written := JSON.stringify(bodies.engine_crash)
		var filled := Uploader._fill_report_fields(written, file.defaults.app_id, file.defaults.build_id, want.user_message, want.anonymous, false, want.crashed_at)
		var got := Uploader._report_payload(filled, file.defaults.app_id, want.has_dump, want.has_log)
		_check(String(got.sent_at).length() == String(want.sent_at).length(), "%s: the time of sending" % id)
		got.sent_at = want.sent_at
		got.reads_upload_refusals = true # upload() adds it.
		for key: String in want.keys() + got.keys():
			_check(got.has(key) and want.has(key) and got[key] == want[key], "%s: %s differs from the shared report format" % [id, key])


# The same cases as the test of our service in games_common/logging/report_text_test.go.
func _test_report_text() -> void:
	var folder := OS.get_user_data_dir().path_join("texts-%s" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(folder)
	var file: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://tests/report-text-v1.json"))
	for case: Dictionary in file.cleaned:
		_check(ReportText.clean(case.in) == case.out, "%s became %s, not %s" % [case.in, ReportText.clean(case.in), case.out])
	for text: String in file.unchanged:
		_check(ReportText.clean(text) == text, "%s became %s" % [text, ReportText.clean(text)])
	_check(ReportText.clean_value({"scene": "res://main.tscn", "ms": 4.0, "password": "hunter2", "tokens": 3.0, "crumbs": ["ok", {"note": "a@b.com"}]})
		== {"scene": "res://main.tscn", "ms": 4.0, "password": "<redacted>", "tokens": 3.0, "crumbs": ["ok", {"note": "<email>"}]}, "Clean every value of a report")
	_check(ReportText.hide_names("Tess on pc-7 plays tessellate", {"tess": "<user>", "PC-7": "<computer>"}) == "<user> on <computer> plays tessellate", "Hide the names of the user and the computer")
	var line := "mail tess.miller@example.com ip 203.0.113.77 file C:\\Users\\tessmiller\\save.dat or /home/tessmiller/x password=hunter2 --password hunter2\n"
	FileAccess.open(folder.path_join("private.log"), FileAccess.WRITE).store_string("filler\n".repeat(12000) + line + "scene 5")
	FileAccess.open(folder.path_join("private.json"), FileAccess.WRITE).store_string(JSON.stringify({"metadata": {"kind": "crash", "context": {"scene": "Menu", "breadcrumbs": [{"message": line}], "tags": {"password": "hunter2"}}}}))
	FileAccess.open(folder.path_join("private.dmp"), FileAccess.WRITE).store_string("x")
	var shown := Uploader.report_preview(Uploader.OFFICIAL_ENDPOINT, HUB, "0.1.35", folder, "private", true, line, false)
	var sent := Uploader._fill_report_fields(FileAccess.get_file_as_string(folder.path_join("private.json")), HUB, "0.1.35", line, false) + Uploader._read_log_bytes(folder, "private").get_string_from_utf8()
	for secret: String in ["203.0.113.77", "hunter2", "tessmiller", "tess.miller@example.com"]:
		_check(not shown.contains(secret), "The window shows %s" % secret)
		_check(not sent.contains(secret), "The window sends %s" % secret)
	_check(shown.contains("scene 5") and shown.contains("Menu") and shown.contains("<ip>"), "Keep what helps to find the fault")


# The app can delete its waiting reports while the window is open.
func _test_withdrawn() -> void:
	var folder := OS.get_user_data_dir().path_join("withdrawn-%s" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(folder)
	var main = load("res://scenes/main.tscn").instantiate()
	main.crash_dir = folder
	root.add_child(main)
	main.get_node("Watch").stop()
	await process_frame
	_check(not main._reports_withdrawn(), "Opened by hand, the empty window stays")
	main.app_id = HUB
	_check(main._reports_withdrawn(), "Close when the app deleted the report before the window opened")
	for ext in ["dmp", "json"]:
		FileAccess.open(folder.path_join("gone." + ext), FileAccess.WRITE).store_string("{}")
	_check(not main._reports_withdrawn() and main.reports.size() == 1, "Show a report that came late")
	DirAccess.remove_absolute(folder.path_join("gone.dmp"))
	_check(not main._reports_withdrawn(), "A report without its dump can still be sent")
	DirAccess.remove_absolute(folder.path_join("gone.json"))
	_check(main._reports_withdrawn(), "Close when the app deleted the open report")
	var before: String = main.status.text
	main._on_send()
	_check(main.status.text == before and not main.get_node("%Refresh").disabled, "Send does nothing for a deleted report")
	FileAccess.open(folder.path_join("other.json"), FileAccess.WRITE).store_string("{}")
	FileAccess.open(folder.path_join("other.dmp"), FileAccess.WRITE).store_string("x")
	main._refresh()
	FileAccess.open(folder.path_join("gone.dmp"), FileAccess.WRITE).store_string("x")
	main._refresh()
	main.reports_list.select(0 if main.reports[0].id == "gone" else 1)
	DirAccess.remove_absolute(folder.path_join("gone.dmp"))
	main._on_send()
	_check(main.reports.size() == 1 and main.reports[0].id == "other", "Send removes only the deleted report from the list")
	for ext in ["dmp", "json"]:
		DirAccess.remove_absolute(folder.path_join("other." + ext))
	main.get_node("%Refresh").disabled = true
	_check(not main._reports_withdrawn(), "Do not close while sending")
	main.get_node("%Refresh").disabled = false
	main._refresh()
	_check(not main._reports_withdrawn(), "Stay open after the player sent or discarded the last report")
	main.free()
	for file in DirAccess.get_files_at(folder):
		DirAccess.remove_absolute(folder.path_join(file))
	DirAccess.remove_absolute(folder)


# Every translation has every text, with the same placeholders.
func _test_translations() -> void:
	var paths: PackedStringArray = ProjectSettings.get_setting("internationalization/locale/translations")
	_check(paths.size() == 8, "Expected eight translations")
	var texts := {}
	var scene := FileAccess.get_file_as_string("res://scenes/main.tscn")
	for found in RegEx.create_from_string('(?m)^(?:placeholder_)?(?:text|title|ok_button_text) = "(.+)"$').search_all(scene):
		texts[found.get_string(1)] = true
	var code := FileAccess.get_file_as_string("res://scripts/main.gd")
	for found in RegEx.create_from_string('(?:tr\\(|status\\.text = |%Send\\.text = |kind = |kind := | else )"([^"]+)"').search_all(code):
		texts[found.get_string(1)] = true
	texts.erase("Blazium Crash Reporter")
	_check(texts.size() > 35, "Expected to find the texts of the window")
	for path in paths:
		var translation: Translation = load(path)
		for text: String in texts:
			var translated := String(translation.get_message(text))
			_check(not translated.is_empty(), "%s misses: %s" % [path, text])
			for mark in ["%s", "%d"]:
				_check(translated.count(mark) == text.count(mark), "%s breaks a placeholder: %s" % [path, text])
