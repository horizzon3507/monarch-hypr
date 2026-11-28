#!/bin/bash
# Drive the REAL installer wizard in a QEMU VM on a CI runner and screenshot the
# prompt/button screens, then check their colors by pixel. This is the visual
# gate for installer styling: it runs the shipped configurator from the ISO,
# not a mock. Stops before anything is written to the disk.
# usage: qemu-wizard-shots.sh <iso> <outdir>
set -uo pipefail
ISO=$1 OUT=$2
mkdir -p "$OUT"
sudo apt-get update -qq
sudo apt-get install -y -qq qemu-system-x86 ovmf imagemagick tesseract-ocr socat >/dev/null

ACCEL=tcg
if [[ -e /dev/kvm ]]; then
  echo 'KERNEL=="kvm", GROUP="kvm", MODE="0666", OPTIONS+="static_node=kvm"' | sudo tee /etc/udev/rules.d/99-kvm4all.rules >/dev/null
  sudo udevadm control --reload-rules; sudo udevadm trigger --name-match=kvm
  [[ -w /dev/kvm ]] || sudo chmod 666 /dev/kvm
  [[ -w /dev/kvm ]] && ACCEL=kvm
fi
echo "accel=$ACCEL" | tee "$OUT/info.txt"

cp /usr/share/OVMF/OVMF_VARS_4M.fd "$OUT/vars.fd" 2>/dev/null || cp /usr/share/OVMF/OVMF_VARS.fd "$OUT/vars.fd"
code=/usr/share/OVMF/OVMF_CODE_4M.fd; [[ -f $code ]] || code=/usr/share/OVMF/OVMF_CODE.fd
qemu-img create -f qcow2 "$OUT/disk.qcow2" 40G >/dev/null
SOCK=$(mktemp -u /tmp/qmp.XXXX)
qemu-system-x86_64 -machine q35,accel=$ACCEL -cpu max -smp 4 -m 4096 \
  -drive if=pflash,format=raw,readonly=on,file="$code" -drive if=pflash,format=raw,file="$OUT/vars.fd" \
  -drive file="$OUT/disk.qcow2",if=virtio,format=qcow2 \
  -cdrom "$ISO" -boot d -vga std -display none \
  -nic user,model=virtio-net-pci -serial file:"$OUT/serial.log" \
  -qmp unix:"$SOCK",server,nowait -daemonize -pidfile "$OUT/qemu.pid" || { echo "qemu failed to start"; exit 2; }
trap 'kill "$(cat "$OUT/qemu.pid")" 2>/dev/null || true' EXIT

qmp() { printf '{"execute":"qmp_capabilities"}\n{"execute":"%s","arguments":%s}\n' "$1" "$2" | socat - UNIX-CONNECT:"$SOCK" >/dev/null 2>&1; }
shot() { # name -> $OUT/name.png
  rm -f "$OUT/$1.ppm"
  qmp screendump "{\"filename\":\"$PWD/$OUT/$1.ppm\"}"; sleep 1
  [[ -s $OUT/$1.ppm ]] && convert "$OUT/$1.ppm" "$OUT/$1.png" && rm -f "$OUT/$1.ppm"
}
press() { qmp send-key "{\"keys\":[{\"type\":\"qcode\",\"data\":\"$1\"}]}"; }
type_text() { local i; for ((i=0;i<${#1};i++)); do press "${1:i:1}"; sleep 0.15; done; }
ocr() { shot .cur; [[ -f $OUT/.cur.png ]] || return 0; convert "$OUT/.cur.png" -colorspace gray -negate -resize 150% "$OUT/.cur-ocr.png"; tesseract "$OUT/.cur-ocr.png" - --psm 6 2>/dev/null; }
wait_for() { # text timeout
  local t=0; until ocr | grep -qi "$1"; do (( t >= $2 )) && { echo "TIMEOUT waiting for: $1"; shot "failure-$(echo "$1" | tr -c 'a-z0-9' -)"; return 1; }; sleep 3; t=$((t+3)); done; sleep 1
}
fail=0
step() { # waitText timeout shotName [keys...]
  wait_for "$1" "$2" || { fail=1; return 1; }
  shot "$3"; echo "captured $3 ($1)"
}

step opinionated 480 01-greeter || exit 1
press ret
step "keyboard layout" 300 02-keyboard-layout || exit 1
press home; sleep 1; press ret
step Username 120 03-username || exit 1; type_text hory; press ret
step Password 60 04-password || exit 1; type_text monarch; press ret
step "Must match" 60 05-password-confirm || exit 1; type_text monarch; press ret
step "Full name" 60 06-full-name || exit 1; press ret
step "Email address" 60 07-email || exit 1; press ret
step Hostname 60 08-hostname || exit 1; press ret
step Timezone 180 09-timezone || exit 1; press ret
step "look right" 60 10-review-confirm || exit 1
# Other button state: toggle to the negative button and capture it, then back.
press right; sleep 2; shot 10b-review-confirm-no-selected
press left; sleep 2; shot 10c-review-confirm-yes-again
press ret
step "software profile" 60 11-software-profile || exit 1; press ret
step "install disk" 60 12-install-disk || exit 1; press ret
step "recovery possible" 60 13-disk-warning-confirm || exit 1
press right; sleep 2; shot 13b-disk-warning-other-button-selected
echo "stopped before install (disk untouched)"

# Pixel gate: controls must be purple (#bb9af7), never the old green (#9ece6a)
# or cyan (#7dcfff) prompt color, on every confirm screen.
# Count one color below the animated logo (its accents drift through cyan).
count() { convert "$1" -gravity south -crop 100%x75%+0+0 +repage txt:- 2>/dev/null | grep -ci "$2"; }
for s in 10-review-confirm 10b-review-confirm-no-selected 10c-review-confirm-yes-again 13-disk-warning-confirm 13b-disk-warning-other-button-selected; do
  g=$(count "$OUT/$s.png" '#9ECE6A'); p=$(count "$OUT/$s.png" '#BB9AF7'); c=$(count "$OUT/$s.png" '#7DCFFF')
  echo "COLORS $s green=$g purple=$p cyan=$c"
  if (( g > 0 )); then echo "FAIL $s: green pixels in a confirm screen"; fail=1; fi
  if (( c > 0 )); then echo "FAIL $s: cyan prompt pixels in a confirm screen"; fail=1; fi
  if [[ $s == 10b* || $s == 13b* ]]; then :; elif (( p < 400 )); then echo "FAIL $s: expected purple button/prompt pixels, found $p"; fail=1; fi
done
for s in 02-keyboard-layout 03-username 08-hostname 09-timezone 11-software-profile 12-install-disk; do
  g=$(count "$OUT/$s.png" '#9ECE6A'); echo "COLORS $s green=$g"
  if (( g > 0 )); then echo "FAIL $s: green pixels"; fail=1; fi
done
(( fail == 0 )) && echo "INSTALLER-STYLE RESULT: GREEN" || echo "INSTALLER-STYLE RESULT: RED"
exit $fail
