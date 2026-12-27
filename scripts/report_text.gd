extends RefCounted
# Removes what identifies a person or opens an account from the texts of a report.
# The same rules, in the same order, as logging/report_text.go of our service.
# tests/report-text-v1.json holds the shared test cases.

const RULES := [
	[r'eyJ[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}(?:\.[A-Za-z0-9_\-]*)?', "<token>"],
	[r'\b(?:bgames|bgs|upl)_[A-Za-z0-9_\-]{8,}', "<key>"],
	[r'([a-zA-Z][a-zA-Z0-9+.\-]*://)[^/\s:@]+:[^/\s@]+@', "${1}<redacted>@"],
	[r"""(?i)([?&](?:t|s|token|key|code)=)[^&\s"'#]+""", "${1}<redacted>"],
	[r'\b7656119\d{10}\b', "<steam_id>"],
	[r'(?i)(discord_id=)[^\s,&"]+', "${1}<redacted>"],
	[r'(?i)("discord_id"\s*:\s*")[^"]*"', '${1}<redacted>"'],
	[r'(?i)(authorization\s*:\s*(?:basic|digest)\s+)\S+', "${1}<redacted>"],
	[r'(?i)(bearer\s+)[A-Za-z0-9._\-+/=]{8,}', "${1}<redacted>"],
	[r'(?i)((?:api[_-]?key|x-server-key|x-ingest-secret|x-crash-authorization)"?\s*[:=]\s*"?)[^\s"]+', "${1}<redacted>"],
	[r'(?i)((?:session|connect\.sid|jwt)=)[^;\s]+', "${1}<redacted>"],
	[r"""(?i)((?:^|[^\w\-])--?(?:[a-z0-9]+[_\-])*(?:password|passwd|passphrase|pwd|secret|token|key|credentials?|cookie|otp)["']?(?:[ \t]*[=,][ \t]*|[ \t]+))(?:"[^"\r\n]*"|'[^'\r\n]*'|-?[^\s"',\-][^\s"',]*)""", "${1}<redacted>"],
	[r'(?i)((?:password|passwd|secret)"?\s*[=:]\s*"?)[^\s"]+', "${1}<redacted>"],
	[r'(?i)(token\s*=\s*"?)[^\s"&;]+', "${1}<redacted>"],
	[r'(?i)([a-z0-9]+[_-]token"?\s*:\s*"?)[^\s"]+', "${1}<redacted>"],
	[r'(?i)("token"\s*:\s*")[^"]*', "${1}<redacted>"],
	[r'(?i)((?:user|lobby|join)[_-]?code"?\s*[=:]\s*"?)[a-z0-9]{4}(?:[-+ ]|%20|%2d)?[a-z0-9]{4}\b', "${1}<redacted>"],
	[r'[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}', "<email>"],
	[r"""(?i)([a-z]:[\\/]+users[\\/]+)[^\\/\r\n"'<>|:*?]+""", "${1}<user>"],
	[r"""(/(?:home|Users)/)[^/\s"':<>]+(?: [^/\s"':<>]+){1,3}/""", "${1}<user>/"],
	[r"""(/(?:home|Users)/)[^/\s"':]+""", "${1}<user>"],
	[r'\b(?:(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\.){3}(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\b', "<ip>"],
]
const SECRET_NAMES := ["password", "passwd", "secret", "token", "authorization", "cookie", "webhook", "apikey", "accesskey", "privatekey", "credential", "otp", "usercode", "lobbycode", "joincode"]

static var _rules: Array[RegEx] = []
static var _words := RegEx.create_from_string(r"[\w-]+")
static var _code := RegEx.create_from_string(r"(?i)^[BCDFGHJKMNPQRSTVWXZ2-9]{4}-[BCDFGHJKMNPQRSTVWXZ2-9]{4}$")
static var _colons := RegEx.create_from_string(r"[\w.]*:[\w.:]*:[\w.:]*")
static var _digit := RegEx.create_from_string("[0-9]")
static var _names := {}


static func clean(text: String) -> String:
	if text.is_empty():
		return text
	if _rules.is_empty():
		for rule: Array in RULES:
			_rules.append(RegEx.create_from_string(rule[0]))
		_names = own_names()
	for i in _rules.size():
		if _rules[i] == null or not _rules[i].is_valid():
			return "<redacted>" # Never show or send a text that was not cleaned.
		text = _rules[i].sub(text, RULES[i][1], true)
	text = _replace(text, _words, func(word: String) -> String: return "<code>" if _code.search(word) else word)
	text = _replace(text, _colons, _mask_ipv6)
	return hide_names(text, _names)


# Only this computer knows these names, so the service cannot remove them.
static func own_names() -> Dictionary:
	var names := {}
	for key: String in ["USERPROFILE", "HOME", "USERNAME", "USER", "LOGNAME", "COMPUTERNAME", "HOSTNAME", "USERDOMAIN"]:
		var name := OS.get_environment(key).strip_edges().replace("\\", "/").trim_suffix("/").get_file()
		# A very short name is part of too many words. The others name nobody.
		if name.length() >= 3 and name.to_lower() not in ["root", "user", "localhost"] and not names.has(name):
			names[name] = "<computer>" if key in ["COMPUTERNAME", "HOSTNAME", "USERDOMAIN"] else "<user>"
	return names


static func hide_names(text: String, names: Dictionary) -> String:
	var longest_first := names.keys()
	longest_first.sort_custom(func(a: String, b: String) -> bool: return a.length() > b.length())
	for name: String in longest_first:
		# Only the whole word: "sam" stays in "sample".
		var word := RegEx.create_from_string(r"(?i)(?<![\p{L}\p{N}])\Q" + name.replace("\\E", "") + r"\E(?![\p{L}\p{N}])")
		text = word.sub(text, names[name], true)
	return text


# A value under a name such as "password" is removed whole.
static func clean_value(value: Variant, depth := 0) -> Variant:
	if depth > 32:
		return null
	if value is String:
		return clean(value)
	if value is Array:
		return value.map(func(item: Variant) -> Variant: return clean_value(item, depth + 1))
	if value is Dictionary:
		var out := {}
		for key: Variant in value:
			var item: Variant = value[key]
			if str(key) == "preview_jpeg":
				out[key] = item # A picture, not a text.
			elif item is String and not item.is_empty() and _is_secret(str(key)):
				out[key] = "<redacted>"
			else:
				out[clean(str(key))] = clean_value(item, depth + 1)
		return out
	return value


static func _is_secret(name: String) -> bool:
	var flat := name.to_lower().replace("_", "").replace("-", "")
	return SECRET_NAMES.any(func(secret: String) -> bool: return flat.contains(secret))


static func _replace(text: String, pattern: RegEx, change: Callable) -> String:
	var out := ""
	var copied := 0
	for found in pattern.search_all(text):
		out += text.substr(copied, found.get_start() - copied) + String(change.call(found.get_string()))
		copied = found.get_end()
	return out + text.substr(copied)


# Class names such as Node::add_child look alike, so each match is parsed first.
static func _mask_ipv6(text: String) -> String:
	var start := 0
	while true:
		var rest := text.substr(start)
		var tail := rest.rstrip(".:")
		if rest.ends_with("::"):
			tail += "::"
		if tail.contains(":") and tail.is_valid_ip_address() and _digit.search(tail):
			return text.left(start) + "<ip>" + text.substr(start + tail.length())
		var next := text.find(":", start)
		if next < 0:
			return text
		start = next + 1
	return text
