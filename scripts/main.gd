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
var support_code := ""

@onready var reports_list: ItemList = %Reports
@onready var user_message: TextEdit = %UserMessage
@onready var include_attachments: CheckBox = %IncludeAttachments
@onready var send_anonymous: CheckBox = %SendAnonymous
@onready var status: Label = %Status
@onready var privacy_link: LinkButton = %PrivacyLink


func _ready() -> void:
	if AppVersion != null and AppVersion.active:
		return
	DisplayServer.window_set_min_size(Vector2i(640, 590))
	_parse_args()
	privacy_link.visible = not privacy_url.is_empty()
	privacy_link.uri = privacy_url
	%CopySupportCode.pressed.connect(_copy_support_code)
	%Send.pressed.connect(_on_send)
	%Preview.pressed.connect(_on_preview)
	%Discard.pressed.connect(_on_discard)
	%Refresh.pressed.connect(_refresh)
	reports_list.item_selected.connect(_on_selected)
	_refresh()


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
		i += 1
	if crash_dir.is_empty():
		crash_dir = OS.get_user_data_dir().path_join("crashes")


func _set_support_code(code: String) -> void:
	support_code = code
	%CopySupportCode.visible = not code.is_empty()
	%CopySupportCode.text = "Copy support code  %s" % code


func _copy_support_code() -> void:
	if not support_code.is_empty():
		DisplayServer.clipboard_set(support_code)
		%CopySupportCode.text = "Copied support code  %s" % support_code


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
		status.text = "Crash directory not found: %s" % crash_dir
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
			if state != "submitted":
				reports.append({"id": id, "dump_path": dump_path, "metadata": meta, "state": state})
				var details: Variant = meta.get("metadata")
				var label := "Script error" if script_report else "Crash"
				if typeof(details) == TYPE_DICTIONARY and details.get("kind") == "hang":
					label = "Freeze"
				reports_list.add_item("%s · %s (%s)" % [label, id, state])
		fname = dir.get_next()
	dir.list_dir_end()
	if reports.is_empty():
		status.text = "No pending crash reports."
		return
	var select := 0
	if not report_id.is_empty():
		for idx in reports.size():
			if reports[idx]["id"] == report_id:
				select = idx
				break
	reports_list.select(select)
	_on_selected(select)
	status.text = "Found %d pending report(s)." % reports.size()


func _on_selected(_index: int) -> void:
	_set_support_code("")
	include_attachments.button_pressed = false
	include_attachments.disabled = _selected_id().begins_with("script-")
	var details := _preview_fields()
	%IncludePreview.button_pressed = false
	%IncludePreview.visible = details.has("scene_tree") or details.has("preview_jpeg")
	user_message.clear()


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
	var identity := _resolved_identity()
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
	%Contents.text = Uploader.report_preview(
		identity.endpoint, identity.app_id, identity.build_id, crash_dir, id,
		include_attachments.button_pressed, user_message.text.strip_edges(), send_anonymous.button_pressed, %IncludePreview.button_pressed
	)
	%Contents.scroll_vertical = 0
	%Details.popup_centered_ratio(0.86)


func _on_discard() -> void:
	var id := _selected_id()
	if id.is_empty():
		return
	for ext in [".dmp", ".script", ".json", ".state", ".log"]:
		var path := crash_dir.path_join(id + ext)
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
	status.text = "Discarded report."
	_refresh()


func _on_send() -> void:
	_set_support_code("")
	var id := _selected_id()
	if id.is_empty():
		status.text = "Select a report first."
		return
	var identity := _resolved_identity()
	var url: String = identity["endpoint"]
	var send_app: String = identity["app_id"]
	var send_build: String = identity["build_id"]
	if url.is_empty() or not Uploader.valid_identity(send_app, send_build):
		status.text = "This report cannot be sent. Its app ID or build ID is missing or not valid."
		return
	if Uploader.OFFICIAL_APPS.has(send_app) and url != Uploader.OFFICIAL_ENDPOINT:
		status.text = "This destination cannot accept official reports. Check your application configuration."
		return
	%Send.disabled = true
	%Discard.disabled = true
	%Refresh.disabled = true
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
	# The list is read again, so a report whose files are still waiting stays on it.
	if result in [Uploader.Result.SENT, Uploader.Result.FILES_WAITING, Uploader.Result.FILES_REFUSED]:
		report_id = id
		_refresh()
		_set_support_code(receipt.support_code)
	match result:
		Uploader.Result.SENT:
			status.text = "Thank you. Your report has been sent."
		Uploader.Result.FILES_WAITING:
			status.text = "Your report arrived, but its files did not. They are still saved here. To try again, include them and send the report again."
		Uploader.Result.FILES_REFUSED:
			status.text = "Your report arrived. This game cannot take more files today. They are still saved here, so you can send them tomorrow."
		Uploader.Result.UNKNOWN_BUILD:
			status.text = "This app ID or build is not registered, so the report was not accepted. It is still saved here."
		Uploader.Result.PAUSED:
			status.text = "This project is not taking crash reports right now. Your report is still saved here."
		Uploader.Result.BUSY:
			status.text = "Too many reports. Your report is saved. Please try again later."
		Uploader.Result.MISSING_FILE:
			status.text = "The crash dump could not be found. To send the report without it, turn off the dump and log."
		_:
			status.text = "Upload failed. Your report is saved. Check your connection and try again."
