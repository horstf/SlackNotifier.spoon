#!/bin/zsh
# Update the SlackNotifier tokens for one workspace in ~/.hammerspoon/init.lua.
#
# Usage:
#   ./update-slack-tokens.sh [workspace-name]
#       Prompts for both tokens (input hidden, so they stay out of shell history).
#   ./update-slack-tokens.sh <workspace-name> <xoxd-cookie> <xoxc-token>
#       Non-interactive.
#
# URL escapes (%2B, %2F, ...) are decoded automatically, so you can paste the
# cookie value straight from devtools. Hammerspoon reloads on its own when
# init.lua changes.

set -euo pipefail

CONFIG="${HAMMERSPOON_CONFIG:-$HOME/.hammerspoon/init.lua}"

die() { print -u2 -- "error: $*"; exit 1; }

urldecode() {
	local s=$1 i
	# Decode up to 3 times to also handle double-encoded values like %252B.
	for i in 1 2 3; do
		[[ $s =~ '%[0-9A-Fa-f]{2}' ]] || break
		# Turn every %XX into \xXX and let printf expand it.
		s=$(printf '%b' "${s//\%/\\x}")
	done
	print -r -- "$s"
}

# Clean up a pasted value, then URL-decode it. Handles what browsers put on the
# clipboard, e.g. 'xoxd-ABC', "xoxd-ABC", d=xoxd-ABC, and Firefox's
# d:"xoxd-ABC" and xoxd-ABC:"" (likewise token:"xoxc-..." from the payload view).
clean_token() {
	local s=${1//[[:space:]]/}
	s=${s%:\"\"}; s=${s%:\'\'}
	s=${s#(d|token)[:=]}
	s=${s#[\'\"]}; s=${s%[\'\"]}
	urldecode "$s"
}

# Return an error message for a bad token, or nothing if it is fine.
token_error() {
	local label=$1 prefix=$2 value=$3 bad
	[[ -n $value ]] || { print "$label is empty"; return; }
	[[ $value == ${prefix}* ]] || { print "$label must start with $prefix (got '${value[1,5]}...')"; return; }
	# Only characters Slack uses; this also keeps quotes and backslashes out of the Lua file.
	bad=${value//[A-Za-z0-9+\/=_.-]/}
	if [[ -n $bad ]]; then
		local c shown=()
		for c in ${(u)${(s::)bad}}; do shown+=("$(printf '%q' "$c")"); done
		print "$label contains unexpected characters: ${shown[*]}"
	fi
}

# Read a token. Ask again until it is valid when interactive; exit when it came
# from an argument.
read_token() {
	local var=$1 label=$2 prefix=$3 given=$4 value err
	while true; do
		if [[ -n $given ]]; then
			value=$given
		else
			read -rs "value?$label ($prefix...): "; print
		fi
		value=$(clean_token "$value")
		err=$(token_error "$label" "$prefix" "$value")
		[[ -z $err ]] && break
		[[ -n $given ]] && die "$err"
		print -u2 -- "error: $err, please paste it again."
	done
	typeset -g "$var=$value"
}

[[ -f $CONFIG ]] || die "$CONFIG not found"

# Workspace: from argument, or the only one configured, or ask.
workspace=${1:-}
if [[ -z $workspace ]]; then
	names=(${(f)"$(grep -oE "name = '[^']+'.*cookieToken" "$CONFIG" | sed -E "s/name = '([^']+)'.*/\1/")"})
	if (( ${#names} == 1 )); then
		workspace=$names[1]
	else
		print "Configured workspaces: ${names[*]}"
		read "workspace?Workspace: "
	fi
fi

matches=$(grep -cE "name = '${workspace}'.*cookieToken" "$CONFIG" || true)
[[ $matches == 1 ]] || die "expected exactly one config line for workspace '$workspace', found $matches"

read_token cookie "cookieToken (d cookie)" xoxd- "${2:-}"
read_token token workspaceToken xoxc- "${3:-}"

tmp=$(mktemp "${CONFIG:h}/.init.lua.XXXXXX")
trap 'rm -f "$tmp"' EXIT

# Replace the two quoted values on the workspace's line. Done with index/substr
# rather than sub() so characters in the tokens are never treated specially.
COOKIE="$cookie" TOKEN="$token" WS="$workspace" awk '
	function setval(line, key, val,    start, rest, end) {
		start = index(line, key " = '\''")
		if (!start) return line
		start += length(key) + 4
		rest = substr(line, start)
		end = index(rest, "'\''")
		return substr(line, 1, start - 1) val substr(rest, end)
	}
	index($0, "name = '\''" ENVIRON["WS"] "'\''") && index($0, "cookieToken") {
		$0 = setval($0, "cookieToken", ENVIRON["COOKIE"])
		$0 = setval($0, "workspaceToken", ENVIRON["TOKEN"])
	}
	{ print }
' "$CONFIG" > "$tmp"

changed=$(diff "$CONFIG" "$tmp" | grep -c '^>' || true)
if [[ $changed == 0 ]]; then
	print "Tokens for '$workspace' are already up to date."
	exit 0
fi
[[ $changed == 1 ]] || die "refusing to write: $changed lines would change (expected 1)"

chmod "$(stat -f '%Lp' "$CONFIG")" "$tmp"
mv "$tmp" "$CONFIG"
trap - EXIT
print "Updated tokens for '$workspace' in $CONFIG (Hammerspoon will reload)."
