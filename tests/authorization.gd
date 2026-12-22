extends SceneTree

const Uploader := preload("res://scripts/uploader.gd")
const HUB := "3bc330b6-0395-4c1b-a4f1-62559c174ed5"
const REPORT := "consent-test"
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
	var auth: LinkButton = main.get_node("%Authorize")
	var code: LineEdit = main.get_node("%Code")
	_check(main.get_node("%Approval").visible, "Official authorization missing")
	_check(auth.uri == "https://blazium.games/crash-approval?app=" + HUB + "&build=0.1.35", "Expected the crash's original release")
	_check(code.secret and code.text.is_empty(), "Mask codes and start empty")
	_check(not main.include_attachments.button_pressed, "Attachments require explicit consent")
	await main._on_send()
	_check(main.status.text.contains("Get report code"), "Blank code should not send")
	code.text = "malformed"
	await main._on_send()
	_check(code.text.is_empty() and main.status.text.contains("new report code"), "Clear rejected code and suggest recovery")
	var preview := Uploader.report_preview(Uploader.OFFICIAL_ENDPOINT, HUB, "0.1.35", folder, REPORT, false, "", true)
	_check(preview.contains("Log: Excluded") and not preview.contains("scene 5"), "Consent applies to preview")
	preview = Uploader.report_preview(Uploader.OFFICIAL_ENDPOINT, HUB, "0.1.35", folder, REPORT, true, "", true)
	_check(preview.contains("scene 5") and not preview.contains("hidden"), "Preview the redacted log only")
	var result := await Uploader.upload("https://example.invalid/api/v1/public/crashes", HUB, "0.1", folder, REPORT, false, "", true, "abc.def.ghi")
	_check(result == ERR_UNAUTHORIZED, "A custom endpoint may never receive a code")
	_check(not Uploader.valid_build("broken\nheader"), "Refuse invalid build header")
	_check(not Uploader.accepts_report_code(Uploader.OFFICIAL_ENDPOINT, "other"), "No arbitrary project slug")
	var game := "11111111-1111-4111-8111-111111111111"
	var platform := {"os": "Windows", "arch": "x86_64", "build_channel": "release", "note": "private-contents"}
	var link := Uploader.approval_url(Uploader.OFFICIAL_ENDPOINT, game, "0.1.0", platform)
	_check(link == "https://blazium.games/crash-approval?app=" + game + "&build=0.1.0&purpose=game_report&os=Windows&arch=x86_64&channel=stable", "Only the target enters a game approval link")
	_check(Uploader.approval_url(Uploader.OFFICIAL_ENDPOINT, game, "0.1.0", {}).is_empty(), "Require the game channel")
	_check(Uploader.approval_url("https://example.invalid", game, "0.1.0", platform).is_empty(), "No browser delegation for a custom endpoint")
	platform["channel"] = "stable&scope=editor_test"
	_check(Uploader.approval_url(Uploader.OFFICIAL_ENDPOINT, game, "0.1.0", platform).is_empty(), "Reject invalid platform fields")
	result = await Uploader.upload("https://example.invalid/api/v1/public/crashes", game, "0.1.0", folder, REPORT, false, "", true, "abc.def.ghi")
	_check(result == ERR_UNAUTHORIZED, "A game approval cannot leave the platform")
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
	main._on_discard()
	_check(not include.visible, "Reset preview visibility")
	_check(main.reports.is_empty() and not main.get_node("%Approval").visible, "Clear code on discard")
	_check(DirAccess.get_files_at(folder).is_empty(), "Clear only the fixture's attachments")
	DirAccess.remove_absolute(folder)
	print("Crash authorization failures: ", failures)
	quit(1 if failures else 0)
