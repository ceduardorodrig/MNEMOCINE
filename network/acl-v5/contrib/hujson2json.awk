# hujson2json.awk — strip HuJSON comments and trailing commas, leaving strict JSON.
#
# HuJSON (https://github.com/tailscale/hujson) is JSON plus `//` line comments,
# `/* */` block comments and trailing commas. jq parses strict JSON only, so the
# committed port-list check needs this one deterministic pre-pass (no Python:
# the vault gate rejects .py, ARCH-NO-PYTHON).
#
# Usage: awk -f hujson2json.awk policy.hujson | jq .
# The awk is string-aware: `//` inside a quoted string is NOT a comment.
{
	line = $0
	n = length(line)
	out = ""
	for (i = 1; i <= n; i++) {
		c = substr(line, i, 1)
		if (in_str) {
			out = out c
			if (esc) { esc = 0 }
			else if (c == "\\") { esc = 1 }
			else if (c == "\"") { in_str = 0 }
			continue
		}
		if (in_block) {
			if (c == "*" && substr(line, i + 1, 1) == "/") { in_block = 0; i++ }
			continue
		}
		if (c == "\"") {
			if (pending) { out = out ","; pending = 0 }
			in_str = 1; out = out c; continue
		}
		if (c == "/" && substr(line, i + 1, 1) == "/") { break }          # line comment
		if (c == "/" && substr(line, i + 1, 1) == "*") { in_block = 1; i++; continue }
		if (c == ",") { pending = 1; continue }
		if (c == " " || c == "\t" || c == "\r") {
			if (pending) { continue }                                      # hold the comma
			out = out c; continue
		}
		if (pending) {
			pending = 0
			if (c != "]" && c != "}") { out = out "," }                    # else: trailing comma, dropped
		}
		out = out c
	}
	# `pending` is deliberately global: a trailing comma at end of line is
	# resolved against the first token of a LATER line (`]`/`}` drops it,
	# anything else emits it). Never flush it here.
	print out
}
