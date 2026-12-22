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


func _refresh() -> void:
	reports.clear()
	reports_list.clear()
	%Approval.hide()
	%IncludePreview.hide()
	%IncludePreview.button_pressed = false
	%Code.clear()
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
	%Code.clear()
	include_attachments.button_pressed = false
	include_attachments.disabled = _selected_id().begins_with("script-")
	var details := _preview_fields()
	%IncludePreview.button_pressed = false
	%IncludePreview.visible = details.has("scene_tree") or details.has("preview_jpeg")
	user_message.clear()
	var identity := _resolved_identity()
	var app: String = identity.app_id
	var build: String = identity.build_id
	var approval := Uploader.approval_url(identity.endpoint, app, build, _selected_row().get("metadata", {}))
	%Approval.visible = not approval.is_empty()
	%Authorize.uri = approval
	if not approval.is_empty():
		var recipient := str(Uploader.OFFICIAL_APPS.get(app, "Game " + app))
		%Release.text = "%s  ·  Build %s" % [recipient, build]
		%Release.tooltip_text = %Release.text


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
	if send_endpoint.is_empty() and Uploader.OFFICIAL_APPS.has(send_app):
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
	var id := _selected_id()
	if id.is_empty():
		status.text = "Select a report first."
		return
	var identity := _resolved_identity()
	var url: String = identity["endpoint"]
	var send_app: String = identity["app_id"]
	var send_build: String = identity["build_id"]
	if url.is_empty() or send_app.is_empty() or send_build.is_empty() or (Uploader.accepts_report_code(url, send_app) and not Uploader.valid_build(send_build)):
		status.text = "This report cannot be sent. The application identity is missing."
		return
	if Uploader.OFFICIAL_APPS.has(send_app) and not Uploader.accepts_report_code(url, send_app):
		status.text = "This destination cannot accept official reports. Check your application configuration."
		return
	var report_code := ""
	if Uploader.accepts_report_code(url, send_app):
		if %Authorize.uri.is_empty():
			status.text = "The platform or release channel is missing. Check the registered game build."
			return
		report_code = %Code.text.strip_edges()
		if report_code.is_empty():
			status.text = "Select Get report code, authorize in your browser, then paste the code here."
			%Code.grab_focus()
			return
	%Send.disabled = true
	%Discard.disabled = true
	%Refresh.disabled = true
	status.text = "Uploading report..."
	var err := await Uploader.upload(
		url,
		send_app,
		send_build,
		crash_dir,
		id,
		include_attachments.button_pressed,
		user_message.text.strip_edges(),
		send_anonymous.button_pressed,
		report_code,
		%IncludePreview.button_pressed
	)
	%Send.disabled = false
	%Discard.disabled = false
	%Refresh.disabled = false
	if err == OK or err == ERR_FILE_CANT_WRITE or err == ERR_UNAUTHORIZED or err == ERR_UNAVAILABLE:
		%Code.clear()
	if err == OK or err == ERR_FILE_CANT_WRITE:
		user_message.clear()
		_refresh()
		status.text = "Thank you. Your report has been sent."
		if err == ERR_FILE_CANT_WRITE:
			status.text = "Report received. Some attachments could not be uploaded. Local copies are still available."
	else:
		if err == ERR_UNAUTHORIZED and Uploader.accepts_report_code(url, send_app):
			status.text = "This code is invalid, expired or already used. Get a new report code and try again."
		elif err == ERR_UNAVAILABLE:
			status.text = "Check that player reporting is enabled for this build, then get a new code."
		elif err == ERR_BUSY:
			status.text = "Too many reports. Your report is saved. Please try again later."
		else:
			status.text = "Upload failed. Your report is saved. Check your connection and try again."
