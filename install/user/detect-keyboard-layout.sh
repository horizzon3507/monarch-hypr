# Mirror the Arch console keyboard layout (XKBLAYOUT / XKBVARIANT) into
# ~/.config/hypr/keyboard.lua, loaded by the Monarch Hyprland config after
# the defaults. Key bindings use keycodes for the number row, so Latin layouts
# such as AZERTY resolve workspace shortcuts without extra rules.
#
# Always (re)write the file so the result is idempotent; when no layout is
# configured it holds only a comment and the file still loads.

vconsole="${MONARCH_VCONSOLE:-/etc/vconsole.conf}"
target="$HOME/.config/hypr/keyboard.lua"
mkdir -p "$(dirname "$target")"

layout=""
variant=""
if [[ -r $vconsole ]]; then
  layout=$(grep '^XKBLAYOUT=' "$vconsole" 2>/dev/null | cut -d= -f2 | tr -d '"')
  variant=$(grep '^XKBVARIANT=' "$vconsole" 2>/dev/null | cut -d= -f2 | tr -d '"')

  # The installer may leave only KEYMAP in vconsole.conf (no XKB* lines), so
  # fall back to systemd's console-keymap table, as localectl does. The model
  # column is skipped: some entries are not valid XKB model names.
  if [[ -z $layout ]]; then
    keymap=$(grep '^KEYMAP=' "$vconsole" 2>/dev/null | head -n1 | cut -d= -f2 | tr -d "\"'")
    map="${MONARCH_KBD_MODEL_MAP:-/usr/share/systemd/kbd-model-map}"
    if [[ -n $keymap && -r $map ]]; then
      read -r layout variant < <(awk -v k="$keymap" '$1 == k { print $2, ($4 == "-" ? "" : $4); exit }' "$map") || true
    fi
  fi
fi

{
  echo "-- Generated from $vconsole by monarch detect-keyboard-layout."
  echo "-- Override in ~/.config/hypr/input.lua."
  if [[ -n $layout ]]; then
    echo "hl.config({ input = {"
    echo "  kb_layout = \"$layout\","
    [[ -n $variant ]] && echo "  kb_variant = \"$variant\","
    echo "} })"
  fi
} >"$target"
