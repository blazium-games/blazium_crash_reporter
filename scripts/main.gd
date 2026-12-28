extends Control

const Uploader := preload("res://scripts/uploader.gd")

var crash_dir := ""
var report_id := ""
var endpoint := ""
var contact_url := ""
var privacy_url := ""
var app_id := ""
var build_id := ""
var reports: Array = []
var seen := {}
var support_code := ""
var restart_path := ""

@onready var reports_list: ItemList = %Reports
@onready var user_message: TextEdit = %UserMessage
@onready var include_attachments: CheckBox = %IncludeAttachments
@onready var send_anonymous: CheckBox = %SendAnonymous
@onready var status: Label = %Status
@onready var privacy_link: LinkButton = %PrivacyLink


func _ready() -> void:
	if AppVersion != null and AppVersion.active:
		return
	DisplayServer.window_set_min_size(Vector2i(640, 620))
	_parse_args()
	privacy_link.visible = not privacy_url.is_empty()
	privacy_link.uri = privacy_url
	%Restart.visible = FileAccess.file_exists(restart_path)
	%Restart.pressed.connect(_on_restart)
	%Close.pressed.connect(get_tree().quit)
	%SaveCopy.pressed.connect(_on_save_copy)
	%SaveDialog.file_selected.connect(_save_copy)
	%CopySupportCode.pressed.connect(_copy_support_code)
	%Send.pressed.connect(_on_send)
	%Preview.pressed.connect(_on_preview)
	%Discard.pressed.connect(_on_discard)
	%Refresh.pressed.connect(_refresh)
	reports_list.item_selected.connect(_on_selected)
	_add_gamepad_controls()
	_refresh()
	reports_list.grab_focus()
	var timer := Timer.new()
	timer.name = "Watch"
	timer.timeout.connect(_close_without_reports)
	add_child(timer)
	timer.start(2)


# The app deletes its waiting reports when the player may not send any, for example with a
# restricted school account. The engine has opened this window by then, so it closes itself.
func _close_without_reports() -> void:
	if _reports_withdrawn():
		get_tree().quit()


func _reports_withdrawn() -> bool:
	if %Refresh.disabled: # A report is being sent.
		return false
	if seen.is_empty():
		# An app starts the window only for a waiting report. Opened by hand, it stays.
		if app_id.is_empty():
			return false
		_refresh()
		return seen.is_empty()
	for row: Dictionary in reports:
		if not _is_gone(row):
			return false
	return not reports.is_empty() # Empty after the player sent or discarded the last one.


# A report without its dump can still be sent.
func _is_gone(row: Dictionary) -> bool:
	return not FileAccess.file_exists(row.dump_path) and not FileAccess.file_exists(crash_dir.path_join(row.id + ".json"))


# The cross stays inside a list, so the shoulder buttons move like Tab.
# The lower button presses the focused control like Enter.
func _add_gamepad_controls() -> void:
	var buttons := {
		"ui_focus_prev": JOY_BUTTON_LEFT_SHOULDER,
		"ui_focus_next": JOY_BUTTON_RIGHT_SHOULDER,
		"ui_accept": JOY_BUTTON_A,
	}
	for action: String in buttons:
		var button := InputEventJoypadButton.new()
		button.device = -1
		button.button_index = buttons[action]
		InputMap.action_add_event(action, button)


func _parse_args() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		args = OS.get_cmdline_args()
	var i := 0
	while i < args.size():
		var a: String = args[i]
		var value := ""
		if i + 1 < args.size():
			value = args[i + 1]
		match a:
			"--crash-dir":
				crash_dir = value
				i += 1
			"--report-id":
				report_id = value
				i += 1
			"--endpoint":
				endpoint = value
				i += 1
			"--app-id":
				app_id = value
				i += 1
			"--build-id":
				build_id = value
				i += 1
			"--contact-url":
				contact_url = value
				i += 1
			"--privacy-url":
				privacy_url = value
				i += 1
			"--restart":
				restart_path = value
				i += 1
		i += 1
	if crash_dir.is_empty():
		crash_dir = OS.get_user_data_dir().path_join("crashes")


func _set_support_code(code: String) -> void:
	support_code = code
	%CopySupportCode.visible = not code.is_empty()
	%CopySupportCode.text = tr("Copy support code  %s") % code


func _copy_support_code() -> void:
	if not support_code.is_empty():
		DisplayServer.clipboard_set(support_code)
		%CopySupportCode.text = tr("Copied support code  %s") % support_code


func _refresh() -> void:
	_set_support_code("")
	reports.clear()
	reports_list.clear()
	%IncludePreview.hide()
	%IncludePreview.button_pressed = false
	include_attachments.button_pressed = false
	user_message.clear()
	var dir := DirAccess.open(crash_dir)
	if dir == null:
		status.text = tr("Crash directory not found: %s") % crash_dir
		_on_selected(-1)
		return
	dir.list_dir_begin()
	var fname := dir.get_next()
	while fname != "":
		var script_report := fname.begins_with("script-") and fname.get_extension() == "script"
		if not dir.current_is_dir() and (fname.get_extension().to_lower() == "dmp" or script_report):
			var id := fname.get_basename()
			var dump_path := crash_dir.path_join(fname)
			var meta := {}
			var meta_path := crash_dir.path_join(id + ".json")
			if FileAccess.file_exists(meta_path):
				var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(meta_path))
				if typeof(parsed) == TYPE_DICTIONARY:
					meta = parsed
			var state := "pending"
			var state_path := crash_dir.path_join(id + ".state")
			if FileAccess.file_exists(state_path):
				state = FileAccess.get_file_as_string(state_path).strip_edges()
			# Tells the engine that the player has seen this report, so it does not
			# open the window for it at every start. A failed try of the engine to
			# send it is not enough: the player has not seen that.
			# Once for each window, so a refresh keeps the "failed" of a report that
			# the player tried to send.
			if state not in ["shown", "files not sent", "submitted"] and not seen.has(id):
				Uploader.write_state(crash_dir, id, "shown")
			seen[id] = true
			if state != "submitted":
				reports.append({"id": id, "dump_path": dump_path, "metadata": meta, "state": state, "time": FileAccess.get_modified_time(dump_path)})
		fname = dir.get_next()
	dir.list_dir_end()
	reports.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.time > b.time)
	for row: Dictionary in reports:
		reports_list.add_item(_label(row))
	if reports.is_empty():
		status.text = "No pending crash reports."
		_on_selected(-1)
		return
	var select := 0
	if not report_id.is_empty():
		for idx in reports.size():
			if reports[idx]["id"] == report_id:
				select = idx
				break
	reports_list.select(select)
	_on_selected(select)
	status.text = tr("Reports waiting: %d") % reports.size()


func _label(row: Dictionary) -> String:
	var kind := "Crash"
	var details: Variant = row.metadata.get("metadata")
	if row.id.begins_with("script-"):
		kind = "Script error"
	elif typeof(details) == TYPE_DICTIONARY and details.get("kind") == "hang":
		kind = "Freeze"
	var bias: int = Time.get_time_zone_from_system().bias
	var when := Time.get_datetime_string_from_unix_time(row.time + bias * 60, true).left(16)
	var text := "%s · %s" % [tr(kind), when]
	if row.state == "files not sent":
		text += " · " + tr("files not sent")
	return text


func _on_selected(_index: int) -> void:
	_set_support_code("")
	_offer_retry(false)
	var id := _selected_id()
	var meta: Dictionary = _selected_row().get("metadata", {})
	for button: Button in [%Send, %Preview, %Discard]:
		button.disabled = id.is_empty()
	# After the last report was sent, its game and contact stay on screen.
	if not id.is_empty():
		var app_name := _clean(str(meta.get("app_name", "")))
		%Title.text = "Blazium Crash Reporter" if app_name.is_empty() else tr("Crash report: %s") % app_name
		var contact := contact_url if not contact_url.is_empty() else str(meta.get("contact_url", ""))
		%ContactLink.visible = _is_link(contact)
		%ContactLink.uri = contact if _is_link(contact) else ""
	include_attachments.button_pressed = false
	include_attachments.disabled = id.is_empty() or id.begins_with("script-")
	var details := _preview_fields()
	%IncludePreview.button_pressed = false
	%IncludePreview.visible = details.has("scene_tree") or details.has("preview_jpeg")
	user_message.clear()


static func _clean(text: String) -> String:
	return text.replace("\r", " ").replace("\n", " ").strip_edges().left(60)


static func _is_link(url: String) -> bool:
	return url.begins_with("https://") or url.begins_with("http://") or url.begins_with("mailto:")


func _offer_retry(offer: bool) -> void:
	%Send.text = "Try again" if offer else "Send Report"
	%SaveCopy.visible = offer


func _on_restart() -> void:
	if OS.create_process(restart_path, []) > 0:
		get_tree().quit()
	else:
		status.text = "The game could not be started. Please start it yourself."


func _on_save_copy() -> void:
	%SaveDialog.current_file = "crash-report-%s.txt" % _selected_id().validate_filename().left(48)
	%SaveDialog.popup_centered_ratio(0.8)


# Saves what the player chose to send, so they can pass it on another way.
func _save_copy(path: String) -> void:
	var id := _selected_id()
	var file := FileAccess.open(path, FileAccess.WRITE)
	if id.is_empty() or file == null:
		status.text = "The copy could not be saved."
		return
	file.store_string(_report_text(id))
	file.close()
	var dump_path := crash_dir.path_join(id + ".dmp")
	if include_attachments.button_pressed and FileAccess.file_exists(dump_path):
		if DirAccess.copy_absolute(dump_path, path.get_basename() + ".dmp") != OK:
			DirAccess.remove_absolute(path)
			status.text = "The copy could not be saved."
			return
		status.text = "Copy saved, with the dump as a second file. You can send both to the developer yourself."
		return
	status.text = "Copy saved. You can send it to the developer yourself."


func _report_text(id: String) -> String:
	var identity := _resolved_identity()
	return Uploader.report_preview(
		identity.endpoint, identity.app_id, identity.build_id, crash_dir, id,
		include_attachments.button_pressed, user_message.text.strip_edges(), send_anonymous.button_pressed, %IncludePreview.button_pressed
	)


func _selected_row() -> Dictionary:
	var selected := reports_list.get_selected_items()
	if selected.is_empty() or selected[0] >= reports.size():
		return {}
	return reports[selected[0]]


func _selected_id() -> String:
	var row := _selected_row()
	return String(row.get("id", ""))


func _resolved_identity() -> Dictionary:
	var row := _selected_row()
	var meta: Dictionary = row.get("metadata", {})
	var send_app := app_id.strip_edges()
	var send_build := build_id.strip_edges()
	var send_endpoint := endpoint.strip_edges()
	var original_app := str(meta.get("app_id", "")).strip_edges()
	if send_app.is_empty():
		send_app = original_app
	elif not original_app.is_empty() and original_app != send_app:
		return {"app_id": "", "build_id": "", "endpoint": ""}
	# Prefer the selected crash's original build over the current installation.
	if original_app == send_app and not str(meta.get("build_id", "")).strip_edges().is_empty():
		send_build = str(meta.build_id).strip_edges()
	if send_build.is_empty():
		send_build = String(meta.get("build_id", "")).strip_edges()
	if send_endpoint.is_empty():
		send_endpoint = String(meta.get("endpoint", "")).strip_edges()
	# Windows starts the reporter directly from Breakpad without --endpoint.
	# A project that sets no address of its own reports to Blazium Games.
	if send_endpoint.is_empty() and not send_app.is_empty():
		send_endpoint = Uploader.OFFICIAL_ENDPOINT
	return {"app_id": send_app, "build_id": send_build, "endpoint": send_endpoint}


func _preview_fields() -> Dictionary:
	var meta: Dictionary = _selected_row().get("metadata", {})
	var details: Variant = meta.get("metadata")
	if typeof(details) == TYPE_DICTIONARY and details.get("kind") in ["script_error", "hang"]:
		return details
	return {}


func _on_preview() -> void:
	var id := _selected_id()
	if id.is_empty():
		status.text = "Select a report first."
		return
	%ImagePreview.hide()
	%ImagePreview.texture = null
	var fields := _preview_fields()
	var jpeg := str(fields.get("preview_jpeg", ""))
	if %IncludePreview.button_pressed and not jpeg.is_empty():
		var image := Image.new()
		if jpeg.length() > 4000 or image.load_jpg_from_buffer(Marshalls.base64_to_raw(jpeg)) != OK:
			%IncludePreview.button_pressed = false
			status.text = "Could not preview the image. The image and scene outline are excluded."
		else:
			%ImagePreview.texture = ImageTexture.create_from_image(image)
			%ImagePreview.show()
	%Contents.text = _report_text(id)
	%Contents.scroll_vertical = 0
	%Details.popup_centered_ratio(0.86)


func _on_discard() -> void:
	var id := _selected_id()
	if id.is_empty():
		return
	var deleted := true
	for ext in [".dmp", ".script", ".json", ".state", ".log", ".player"]:
		var path := crash_dir.path_join(id + ext)
		if FileAccess.file_exists(path):
			deleted = DirAccess.remove_absolute(path) == OK and deleted
	_refresh()
	if not deleted:
		status.text = "The report could not be deleted completely."
	elif reports.is_empty():
		status.text = "Report discarded."


func _on_send() -> void:
	_set_support_code("")
	var id := _selected_id()
	if id.is_empty():
		status.text = "Select a report first."
		return
	if _is_gone(_selected_row()):
		if not _reports_withdrawn(): # Otherwise the window closes in a moment.
			_refresh()
		return
	# Sent without its files, the report would count as complete and leave the list.
	if _selected_row().state == "files not sent" and not include_attachments.button_pressed:
		status.text = "This report has arrived, only its files are missing. To send them, turn on the dump and log first."
		return
	var identity := _resolved_identity()
	var url: String = identity["endpoint"]
	var send_app: String = identity["app_id"]
	var send_build: String = identity["build_id"]
	if url.is_empty() or not Uploader.valid_identity(send_app, send_build):
		_offer_retry(true)
		status.text = "This report cannot be sent. Its app ID or build ID is missing, not valid, or belongs to another app."
		return
	if Uploader.OFFICIAL_APPS.has(send_app) and url != Uploader.OFFICIAL_ENDPOINT:
		status.text = "This destination cannot accept official reports. Check your application configuration."
		return
	%Send.disabled = true
	%Discard.disabled = true
	%Refresh.disabled = true
	%Restart.disabled = true
	_offer_retry(false)
	# The answer belongs to the report that was sent, so the choice stays put.
	reports_list.mouse_filter = Control.MOUSE_FILTER_IGNORE
	reports_list.focus_mode = Control.FOCUS_NONE
	status.text = "Uploading report..."
	var receipt := Uploader.Receipt.new()
	var result := await Uploader.upload(
		url,
		send_app,
		send_build,
		crash_dir,
		id,
		include_attachments.button_pressed,
		user_message.text.strip_edges(),
		send_anonymous.button_pressed,
		%IncludePreview.button_pressed,
		receipt
	)
	%Send.disabled = false
	%Discard.disabled = false
	%Refresh.disabled = false
	%Restart.disabled = false
	reports_list.mouse_filter = Control.MOUSE_FILTER_STOP
	reports_list.focus_mode = Control.FOCUS_ALL
	var files_missing := result in [Uploader.Result.FILES_WAITING, Uploader.Result.FILES_REFUSED]
	if result == Uploader.Result.SENT:
		report_id = ""
		_refresh()
	elif files_missing:
		var row := _selected_row()
		row.state = "files not sent"
		reports_list.set_item_text(reports_list.get_selected_items()[0], _label(row))
	if result == Uploader.Result.SENT or files_missing:
		_set_support_code(receipt.support_code)
	_offer_retry(result != Uploader.Result.SENT)
	if result in [Uploader.Result.FAILED, Uploader.Result.BUSY] and _selected_row().state != "files not sent":
		# The player wanted to send it: the engine offers it once more at the next start.
		Uploader.write_state(crash_dir, id, "failed")
	match result:
		Uploader.Result.SENT:
			status.text = "Thank you. Your report has been sent."
		Uploader.Result.FILES_WAITING:
			status.text = "Your report arrived, but not all of its files. They are still saved on this device. Select Try again to send what is missing."
		Uploader.Result.FILES_REFUSED:
			status.text = "Your report arrived. This game cannot take more files right now. They are still saved on this device. Try again in 24 hours."
		Uploader.Result.UNKNOWN_BUILD:
			status.text = "This app ID or build is not registered, so the report was not accepted. It is still saved here."
		Uploader.Result.PAUSED:
			status.text = "This project is not taking crash reports right now. Your report is still saved here."
		Uploader.Result.BUSY:
			status.text = "Too many reports. Yours is still saved on this device. Please try again later."
		Uploader.Result.MISSING_FILE:
			status.text = "The crash dump could not be found. To send the report without it, turn off the dump and log."
			if _selected_row().state == "files not sent":
				status.text = "This report has arrived, but its dump is no longer on this device."
		_:
			status.text = "Upload failed. Your report is still saved on this device. Check your connection and try again."
