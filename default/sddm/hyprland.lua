-- Minimal Hyprland config for the SDDM Wayland greeter.
-- SDDM starts the greeter itself after the compositor is ready.

-- The greeter types the account password, so it must use the keyboard layout the
-- machine was installed with. Without this it falls back to US and a password
-- containing keys that differ between layouts (c-cedilla and ";" on ABNT2, for
-- one) is rejected at the greeter although it works on the console.
-- Source: XKBLAYOUT / XKBVARIANT / XKBOPTIONS in /etc/vconsole.conf, else the
-- systemd console-keymap table for KEYMAP (what localectl itself uses). The model
-- column is skipped on purpose: some entries are not valid XKB model names.
local function lines(path)
  local file = io.open(path, "r")
  if not file then
    return function() end
  end
  local text = file:read("*a")
  file:close()
  return text:gmatch("[^\r\n]+")
end

local function installed_layout()
  local conf = {}
  for line in lines("/etc/vconsole.conf") do
    local key, value = line:match("^%s*([%w_]+)=(.-)%s*$")
    if key then
      conf[key] = value:gsub('^"(.*)"$', "%1"):gsub("^'(.*)'$", "%1")
    end
  end

  if conf.XKBLAYOUT and conf.XKBLAYOUT ~= "" then
    return conf.XKBLAYOUT, conf.XKBVARIANT, conf.XKBOPTIONS
  end

  if conf.KEYMAP and conf.KEYMAP ~= "" then
    for line in lines("/usr/share/systemd/kbd-model-map") do
      if not line:match("^%s*#") then
        local keymap, layout, _, variant, options = line:match("^(%S+)%s+(%S+)%s+(%S+)%s+(%S+)%s+(%S+)")
        if keymap == conf.KEYMAP then
          return layout, variant ~= "-" and variant or nil, options ~= "-" and options or nil
        end
      end
    end
  end
end

local layout, variant, options = installed_layout()
local input = {}
if layout and layout ~= "" then
  input.kb_layout = layout
  if variant and variant ~= "" then input.kb_variant = variant end
  if options and options ~= "" then input.kb_options = options end
end

hl.config({
  input = input,
  misc = {
    disable_hyprland_logo = true,
    disable_splash_rendering = true,
    force_default_wallpaper = 0,
  },
  animations = { enabled = false },
  ecosystem = { no_update_news = true },
})
