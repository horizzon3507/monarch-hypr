#!/bin/bash
# Real wizard install (unencrypted, one virtio disk) -> reboot -> sddm login ->
# probe the installed account. Reproduces what a user who installs the ISO sees.
# usage: qemu-full-install-probe.sh <iso> <outdir>
set -uo pipefail
ISO=$1 OUT=$(realpath -m "$2"); mkdir -p "$OUT"
LAYOUT=${PROBE_LAYOUT:-}  # br-abnt2 = pick "Portuguese (Brazil)" like the user did
ENCRYPT=${PROBE_ENCRYPT:-0}  # 1 = the wizard default (LUKS), what a user gets by pressing Return
sudo apt-get update -qq
sudo apt-get install -y -qq qemu-system-x86 qemu-system-gui qemu-system-modules-opengl libegl1 libgl1-mesa-dri libvirglrenderer1 ovmf imagemagick tesseract-ocr socat genisoimage >/dev/null
ACCEL=tcg
if [[ -e /dev/kvm ]]; then
  echo 'KERNEL=="kvm", GROUP="kvm", MODE="0666", OPTIONS+="static_node=kvm"' | sudo tee /etc/udev/rules.d/99-kvm4all.rules >/dev/null
  sudo udevadm control --reload-rules; sudo udevadm trigger --name-match=kvm
  [[ -w /dev/kvm ]] || sudo chmod 666 /dev/kvm; [[ -w /dev/kvm ]] && ACCEL=kvm
fi
echo "accel=$ACCEL" | tee "$OUT/info.txt"
mkdir -p "$OUT/probe-src" && cp "$(dirname "$0")/installed-probe.sh" "$OUT/probe-src/p.sh"
genisoimage -quiet -V PROBE -o "$OUT/probe.iso" "$OUT/probe-src"
cp /usr/share/OVMF/OVMF_VARS_4M.fd "$OUT/vars.fd" 2>/dev/null || cp /usr/share/OVMF/OVMF_VARS.fd "$OUT/vars.fd"
code=/usr/share/OVMF/OVMF_CODE_4M.fd; [[ -f $code ]] || code=/usr/share/OVMF/OVMF_CODE.fd
qemu-img create -f qcow2 "$OUT/disk.qcow2" 60G >/dev/null
SOCK=$(mktemp -u /tmp/qmp.XXXX)
launch() { # extra args
  qemu-system-x86_64 -machine q35,accel=$ACCEL -cpu max -smp 4 -m 6144 \
    -drive if=pflash,format=raw,readonly=on,file="$code" -drive if=pflash,format=raw,file="$OUT/vars.fd" \
    -drive file="$OUT/disk.qcow2",if=virtio,format=qcow2 "$@" \
    -device virtio-vga-gl -display egl-headless -nic user,model=virtio-net-pci -serial file:"$OUT/serial.log" \
    -qmp unix:"$SOCK",server,nowait -daemonize -pidfile "$OUT/qemu.pid" || { echo "qemu failed"; exit 2; }
}
stopvm() { kill "$(cat "$OUT/qemu.pid")" 2>/dev/null; sleep 3; }
trap 'stopvm' EXIT
qmp() { printf '{"execute":"qmp_capabilities"}\n{"execute":"%s","arguments":%s}\n' "$1" "$2" | socat - UNIX-CONNECT:"$SOCK" >/dev/null 2>&1; }
shot() { rm -f "$OUT/$1.ppm"; qmp screendump "{\"filename\":\"$OUT/$1.ppm\"}"; sleep 1; [[ -s $OUT/$1.ppm ]] && convert "$OUT/$1.ppm" "$OUT/$1.png" && rm -f "$OUT/$1.ppm"; }
press() { qmp send-key "{\"keys\":[{\"type\":\"qcode\",\"data\":\"$1\"}]}"; }
chord() { qmp send-key "{\"keys\":[$(printf '{"type":"qcode","data":"%s"},' "$@" | sed 's/,$//')]}"; }
# Password as physical KEYS, so the layout decides the characters. With br-abnt2 the
# semicolon key is c-cedilla and the slash key is ";" - a US-vs-BR mismatch between the
# installer console, the initramfs prompt and sddm shows up as a failed unlock/login.
pw() { if [[ -n $LAYOUT ]]; then local k; for k in ${PROBE_PWKEYS:-m o n a r c h semicolon slash}; do press $k; sleep 0.12; done; else type_text monarch; fi; }
type_text() { local i c; for ((i=0;i<${#1};i++)); do c=${1:i:1}; case $c in " ") c=spc;; .) c=dot;; /) c=slash;; -) c=minus;; esac; press "$c"; sleep 0.12; done; }
ocr() { shot .cur; [[ -f $OUT/.cur.png ]] || return 0; convert "$OUT/.cur.png" -colorspace gray -negate -resize 150% "$OUT/.cur-ocr.png"; tesseract "$OUT/.cur-ocr.png" - --psm 6 2>/dev/null; }
wait_for() { local t=0; until ocr | grep -qi "$1"; do (( t >= $2 )) && { echo "TIMEOUT: $1"; shot "failure-$(echo "$1" | tr -c 'a-z0-9' -)"; return 1; }; sleep 5; t=$((t+5)); done; sleep 1; }
step() { wait_for "$1" "$2" || exit 1; shot "$3"; echo "captured $3"; }

launch -cdrom "$ISO" -boot d
step opinionated 480 01-greeter; press ret
step "keyboard layout" 300 02-keyboard; if [[ -n $LAYOUT ]]; then for _ in $(seq 22); do press down; sleep 0.15; done; sleep 1; shot 02b-layout-selected; else press home; sleep 1; fi; press ret
step Username 120 03-user; type_text hory; press ret
step Password 60 04-pass; pw; press ret
step "Must match" 60 05-pass2; pw; press ret
step "Full name" 60 06-name; press ret
step "Email address" 60 07-email; press ret
step Hostname 60 08-host; press ret
step Timezone 180 09-tz; press ret
step "look right" 60 10-review; press ret
step "software profile" 60 11-profile; press ret
step "install disk" 60 12-disk; press ret
wait_for "installation mode\|recovery possible" 60 || exit 1
if ocr | grep -qi "installation mode"; then press ret; fi
step "recovery possible" 60 13-warning
if [[ $ENCRYPT == 1 ]]; then press ret; else chord ctrl c; step "DISABLED" 30 14-unencrypted; press ret; fi
echo "install started $(date +%T)"
t=0
while true; do
  txt=$(ocr)
  if grep -qi "Reboot Now" <<<"$txt"; then shot 15-reboot-prompt; echo "install finished after ${t}s"; press ret; break; fi
  if grep -qi "installation stopped" <<<"$txt"; then shot failure-install-stopped; echo "INSTALL STOPPED"; exit 1; fi
  (( t % 120 == 0 )) && shot "progress-$(printf %05d $t)"
  (( t >= 5400 )) && { shot failure-install-timeout; echo "INSTALL TIMEOUT"; exit 1; }
  sleep 10; t=$((t+10))
done
sleep 20; stopvm
# Boot the installed disk (ISO detached) with the probe CD attached.
launch -cdrom "$OUT/probe.iso" -boot c
# What the user sees right after reboot, BEFORE typing anything.
for t in 10 25 45 70; do sleep $((t==10?10:t==25?15:t==45?20:25)); shot "19-first-boot-${t}s"; done
if [[ $ENCRYPT == 1 ]]; then
  # Encrypted boots stop at the LUKS prompt (passphrase = the account password).
  # Type it blind, like the repo's own harness: the prompt is not reliably visible.
  pw; sleep 1; shot 19b-luks-typed; press ret
fi
sleep 100; shot 20-after-reboot
ocr > "$OUT/after-reboot-ocr.txt"
# Unencrypted installs stop at the sddm greeter (password only); encrypted
# installs autologin. Typing the password at a desktop is harmless.
[[ $ENCRYPT == 1 ]] || { pw; press ret; }
sleep 90; shot 22-after-login-90s
sleep 60; shot 23-after-login-150s
# Console probe on tty3.
chord ctrl alt f3; sleep 8; shot 24-tty3
type_text hory; press ret; sleep 3; pw; press ret; sleep 6
shot 25-tty3-logged-in
type_text "sudo mount /dev/sr0 /mnt"; press ret; sleep 3; pw; press ret; sleep 3
type_text "sudo chmod 666 /dev/ttyS0"; press ret; sleep 2
type_text "bash /mnt/p.sh"; press ret
sleep 45; shot 26-probe-done
sleep 15
echo "=== serial probe output ==="
sed -n '/=====PROBE-BEGIN=====/,/=====PROBE-END=====/p' "$OUT/serial.log" | tr -d '\r' | tee "$OUT/probe-output.txt" | head -300
grep -q PROBE-END "$OUT/probe-output.txt" && echo "PROBE: captured" || echo "PROBE: NOT captured"
