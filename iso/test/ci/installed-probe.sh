#!/bin/bash
# Runs INSIDE the installed guest (mounted from a probe CD). Dumps the state of
# the account the real installer created, to the serial console and /tmp.
exec > >(tee /dev/ttyS0) 2>&1
echo "=====PROBE-BEGIN====="
echo "--- whoami/id"; id; echo "HOME=$HOME"
echo "--- sessions"; loginctl list-sessions --no-legend 2>&1
echo "--- wayland-sessions"; ls -la /usr/share/wayland-sessions 2>&1
echo "--- sddm conf"; cat /etc/sddm.conf.d/*.conf 2>&1 | head -30
echo "--- sddm state"; cat /var/lib/sddm/state.conf 2>&1
echo "--- compositor/shell processes"; ps -eo pid,user,args | grep -E 'Hyprland|hyprland|quickshell|uwsm|mako|sddm' | grep -v grep | cut -c1-200
echo "--- ~/.config/hypr"; ls -la "$HOME/.config/hypr" 2>&1
echo "--- hyprland.lua head"; head -25 "$HOME/.config/hypr/hyprland.lua" 2>&1
echo "--- keyboard.lua"; cat "$HOME/.config/hypr/keyboard.lua" 2>&1
echo "--- verify-config"; XDG_RUNTIME_DIR=$(mktemp -d) Hyprland --verify-config --config "$HOME/.config/hypr/hyprland.lua" 2>&1 | tail -15
echo "--- skel"; ls -la /etc/skel/.config 2>&1 | head -40
echo "--- monarch state/done"; ls -la "$HOME/.local/state/monarch" "$HOME/.local/state/monarch/done" 2>&1 | head -30
echo "--- first-run/finalize logs"; for f in "$HOME"/.local/state/monarch/*.log; do echo "## $f"; tail -15 "$f"; done 2>&1 | head -60
echo "--- install logs"; ls -la /var/log/monarch* /var/log/*install* 2>&1 | head; tail -40 /var/log/monarch-install.log 2>&1
echo "--- hyprctl"
sig=$(ls /run/user/$(id -u)/hypr 2>/dev/null | head -1); echo "sig=$sig"
if [[ -n $sig ]]; then export XDG_RUNTIME_DIR=/run/user/$(id -u) HYPRLAND_INSTANCE_SIGNATURE=$sig; hyprctl configerrors 2>&1 | head -20; echo "binds: $(hyprctl binds -j 2>/dev/null | grep -c '"key"')"; hyprctl version 2>&1 | head -3; fi
echo "--- user journal warnings"; journalctl -b -p warning -n 40 --no-pager 2>&1 | cut -c1-220 | tail -40
echo "--- GPU / drm"; lspci 2>/dev/null | grep -iE 'vga|display|3d'; dmesg 2>/dev/null | grep -iE 'drm|gpu|fb0|simpledrm' | head -15
echo "--- sddm journal"; journalctl -b -u sddm --no-pager 2>&1 | tail -25 | cut -c1-220
echo "--- hyprland crash reports"; ls -la "$HOME"/.cache/hyprland 2>&1 | head; head -30 "$HOME"/.cache/hyprland/hyprlandCrashReport*.txt 2>/dev/null
echo "--- user session journal (hyprland/uwsm/quickshell)"; journalctl --user -b --no-pager 2>&1 | grep -iE 'hyprland|uwsm|quickshell|aquamarine|egl|gbm|drm|renderer|fail|error|crash' | tail -30 | cut -c1-200
echo "--- hyprland process / wayland socket"; pgrep -a -u "$USER" 'Hyprland|hyprland|quickshell|uwsm' | cut -c1-150; ls /run/user/$(id -u) 2>&1 | head -20
echo "--- hyprland log"; ls -la "$HOME"/.cache/hyprland 2>&1 | head; tail -25 /run/user/$(id -u)/hypr/*/hyprland.log 2>/dev/null | cut -c1-200
echo "--- keyboard config"; cat /etc/vconsole.conf 2>&1; echo "[hypr keyboard.lua]"; cat "$HOME"/.config/hypr/keyboard.lua 2>&1; grep -n "br-abnt2\|^us" /usr/share/systemd/kbd-model-map 2>&1 | head -3; cat /usr/share/sddm/hyprland.lua 2>&1 | head -20
echo "--- hyprland.lua"; ls -la "$HOME"/.config/hypr 2>&1 | head; ls "$HOME/.local/state/monarch/done" 2>&1
echo "--- coredumps"; coredumpctl list --no-pager 2>&1 | tail -5
echo "--- plymouth"; systemctl is-active plymouth-start plymouth-quit 2>&1; cat /proc/cmdline
echo "--- packages"; pacman -Q monarch hyprland quickshell uwsm sddm 2>&1
echo "=====PROBE-END====="
