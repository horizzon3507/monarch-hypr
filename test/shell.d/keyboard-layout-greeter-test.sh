#!/bin/bash
# The installer writes only KEYMAP to /etc/vconsole.conf. The SDDM greeter and the
# user session must still type with that layout: a password with keys that differ
# between layouts (c-cedilla and ";" on ABNT2) is otherwise rejected at the greeter.

source "${BASH_SOURCE[0]%/*}/base-test.sh"

lua_bin=$(command -v lua5.4 || command -v lua || command -v luajit) || fail "no Lua interpreter (apt: lua5.4)"
test_tmp=$(mktemp -d)
trap 'rm -rf "$test_tmp"' EXIT

# Real systemd table lines, so the fixture cannot drift from the real column layout.
map="$test_tmp/kbd-model-map"
printf '%s\n' '# keymap xlayout xmodel xvariant xoptions' \
  $'us\t\t\tus\tpc105+inet\t-\t\tterminate:ctrl_alt_bksp' \
  $'br-abnt2\t\tbr\tabnt2\t\t-\t\tterminate:ctrl_alt_bksp' \
  $'fr-latin1\t\tfr\tpc105\t\tlatin9\t-' \
  $'dvorak\t\t\tus\tpc105+inet\tdvorak\tterminate:ctrl_alt_bksp' >"$map"

greeter_layout() { # vconsole contents -> "layout|variant|options" as the greeter config sets them
  local vconsole="$test_tmp/vconsole.conf"
  if [[ -n $1 ]]; then printf '%b' "$1" >"$vconsole"; else rm -f "$vconsole"; fi
  "$lua_bin" - "$vconsole" "$map" "$ROOT/default/sddm/hyprland.lua" <<'LUA'
local vconsole, map, script = arg[1], arg[2], arg[3]
local real_open = io.open
io.open = function(path, mode)
  if path == "/etc/vconsole.conf" then return real_open(vconsole, mode) end
  if path == "/usr/share/systemd/kbd-model-map" then return real_open(map, mode) end
  return real_open(path, mode)
end
local captured
hl = { config = function(t) captured = t end }
dofile(script)
local i = captured.input or {}
print((i.kb_layout or "") .. "|" .. (i.kb_variant or "") .. "|" .. (i.kb_options or ""))
assert(captured.misc.disable_hyprland_logo == true, "greeter misc settings were lost")
LUA
}

session_layout() {
  local vconsole="$test_tmp/vconsole.conf" home="$test_tmp/home"
  if [[ -n $1 ]]; then printf '%b' "$1" >"$vconsole"; else rm -f "$vconsole"; fi
  rm -rf "$home"
  HOME="$home" MONARCH_VCONSOLE="$vconsole" MONARCH_KBD_MODEL_MAP="$map" bash "$ROOT/install/user/detect-keyboard-layout.sh"
  tr -d '\n' <"$home/.config/hypr/keyboard.lua" | sed -n 's/.*kb_layout = "\([^"]*\)",\( *kb_variant = "\([^"]*\)",\)\?.*/\1|\3/p'
}

expect() { [[ $2 == "$3" ]] || fail "$1: got '$2', want '$3'"; }

# What the wizard writes for a Brazilian install (the user's case): KEYMAP only.
expect "greeter, KEYMAP only (br-abnt2)" "$(greeter_layout 'KEYMAP=br-abnt2\nFONT=default8x16\n')" "br||terminate:ctrl_alt_bksp"
expect "session, KEYMAP only (br-abnt2)" "$(session_layout 'KEYMAP=br-abnt2\nFONT=default8x16\n')" "br|"
# A layout with a variant.
expect "greeter, variant from the table" "$(greeter_layout 'KEYMAP=dvorak\n')" "us|dvorak|terminate:ctrl_alt_bksp"
expect "session, variant from the table" "$(session_layout 'KEYMAP=dvorak\n')" "us|dvorak"
# Explicit XKB settings still win over the table.
expect "greeter, explicit XKB wins" "$(greeter_layout 'KEYMAP=fr\nXKBLAYOUT="de"\nXKBVARIANT=nodeadkeys\n')" "de|nodeadkeys|"
expect "session, explicit XKB wins" "$(session_layout 'KEYMAP=fr\nXKBLAYOUT="de"\nXKBVARIANT=nodeadkeys\n')" "de|nodeadkeys"
# Nothing configured or unknown: leave the compositor default alone, never break the greeter.
expect "greeter, no vconsole" "$(greeter_layout '')" "||"
expect "greeter, unknown keymap" "$(greeter_layout 'KEYMAP=nope\n')" "||"
expect "session, unknown keymap" "$(session_layout 'KEYMAP=nope\n')" ""

echo "PASS: greeter and session use the installed keyboard layout"
