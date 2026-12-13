#!/bin/bash
# Build and flash both MCUs of the Ender 5 Plus:
#   - the ATmega2560 mainboard: stock Klipper + T5UID1 screen serial (config/firmware-screen.config)
#   - the Linux host MCU (/usr/local/bin/klipper_mcu), using the Klipper checkout's own .config
#   - the BTT ADXL345 V2.0 USB accelerometer (RP2040, config/adxl-rp2040.config), if it is plugged in
# Builds happen in temporary copies, so the Klipper checkout is never modified.
# Usage: sudo ./flash-e5p.sh [--avr-only | --host-only | --adxl-only | --build-only]
# First flash of a new ADXL board (no Klipper on it yet): hold its BOOT button while plugging it in, then
#   sudo ADXL_DEV=2e8a:0003 ./flash-e5p.sh --adxl-only
set -euo pipefail
[ "$(id -u)" = 0 ] || exec sudo "$0" "$@"

HERE=$(cd "$(dirname "$0")" && pwd)
KLIPPER=${KLIPPER:-$(cd "$HERE/../klipper" && pwd)}
AVR_DEV=${AVR_DEV:-/dev/serial/by-id/usb-FTDI_FT232R_USB_UART_AD0JMU4B-if00-port0}
MOONRAKER=${MOONRAKER:-http://localhost:7125}
ADXL_DEV=${ADXL_DEV:-$(ls /dev/serial/by-id/usb-Klipper_rp2040_* 2>/dev/null | head -1 || true)}
OWNER=$(stat -c %U "$KLIPPER")
DO_AVR=1; DO_HOST=1; DO_ADXL=1; FLASH=1
case "${1:-}" in
    --avr-only) DO_HOST=0; DO_ADXL=0 ;;
    --host-only) DO_AVR=0; DO_ADXL=0 ;;
    --adxl-only) DO_AVR=0; DO_HOST=0 ;;
    --build-only) FLASH=0 ;;
    "") ;;
    *) echo "usage: $0 [--avr-only|--host-only|--adxl-only|--build-only]" >&2; exit 2 ;;
esac
if [ "$DO_ADXL" = 1 ] && [ -z "$ADXL_DEV" ] && [ "$FLASH" = 1 ]; then
    if [ "${1:-}" = --adxl-only ]; then echo "No ADXL board found (/dev/serial/by-id/usb-Klipper_rp2040_*). For a new board see the header of this script." >&2; exit 1; fi
    echo "No ADXL board plugged in: skipping it."; DO_ADXL=0
fi

state=$(curl -s -m 5 "$MOONRAKER/printer/objects/query?print_stats=state" |
        python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["status"]["print_stats"]["state"])' 2>/dev/null || echo unknown)
case "$state" in
    printing|paused) echo "Printer is $state. Not flashing during a print." >&2; exit 1 ;;
esac

as_owner() { runuser -u "$OWNER" -- "$@"; }
VERSION=$(as_owner git -C "$KLIPPER" describe --always --tags --long --dirty)
# Build on disk, not in /tmp (often a small tmpfs; two Klipper copies do not fit on a Pi 3).
WORK=$(mktemp -d /var/tmp/flash-e5p.XXXXXX); chown "$OWNER" "$WORK"
trap 'rm -rf "$WORK"' EXIT
cd "$WORK"   # make runs as the Klipper user, who may not be able to enter the caller's cwd (e.g. /root)
echo "Klipper $VERSION ($KLIPPER), building in $WORK"

# Copy the checkout without .git/out, and stamp the version so the MCU reports the same version as the host.
copy_tree() {
    as_owner rsync -a --exclude=.git --exclude=out --exclude=.config --exclude=docs --exclude=test --exclude=klippy/extras/t5uid1 "$KLIPPER/" "$1/"
    echo "$VERSION" | as_owner tee "$1/klippy/.version" >/dev/null
}

if [ "$DO_AVR" = 1 ]; then
    A=$WORK/avr; copy_tree "$A"
    as_owner cp -r "$HERE/src/avr/t5uid1" "$A/src/avr/"
    as_owner cp -r "$HERE/src/generic/t5uid1" "$A/src/generic/"
    # Hook the screen Kconfig in before the final "endif" of src/avr/Kconfig, and its Makefile at the end.
    as_owner python3 - "$A/src/avr/Kconfig" <<'PY'
import sys
p = sys.argv[1]; s = open(p).read()
i = s.rstrip().rfind("endif")
assert i > 0, "no endif in src/avr/Kconfig"
open(p, "w").write(s[:i] + 'source "src/avr/t5uid1/Kconfig"\n\n' + s[i:])
PY
    echo 'include src/avr/t5uid1/Makefile' | as_owner tee -a "$A/src/avr/Makefile" >/dev/null
    as_owner cp "$HERE/config/firmware-screen.config" "$A/.config"
    as_owner make -C "$A" olddefconfig >/dev/null
    grep -q '^CONFIG_T5UID1_SERIAL=y' "$A/.config" || { echo "T5UID1 option missing after olddefconfig" >&2; exit 1; }
    echo "== building mainboard firmware"
    as_owner make -C "$A" -j"$(nproc)" -s
fi

if [ "$DO_HOST" = 1 ]; then
    H=$WORK/host; copy_tree "$H"
    as_owner cp "$KLIPPER/.config" "$H/.config"
    grep -q '^CONFIG_MACH_LINUX=y' "$H/.config" || { echo "$KLIPPER/.config is not a Linux MCU config" >&2; exit 1; }
    as_owner make -C "$H" olddefconfig >/dev/null
    echo "== building Linux host MCU"
    as_owner make -C "$H" -j"$(nproc)" -s
fi

if [ "$DO_ADXL" = 1 ]; then
    X=$WORK/adxl; copy_tree "$X"
    as_owner cp "$HERE/config/adxl-rp2040.config" "$X/.config"
    as_owner make -C "$X" olddefconfig >/dev/null
    grep -q '^CONFIG_RP2040_FLASH_GENERIC_03=y' "$X/.config" || { echo "ADXL config did not resolve to RP2040 GENERIC_03H" >&2; exit 1; }
    echo "== building ADXL345 (RP2040) firmware"
    as_owner make -C "$X" -j"$(nproc)" -s
fi

[ "$FLASH" = 1 ] || { echo "Build only: outputs left in $WORK"; trap - EXIT; exit 0; }

systemctl stop klipper
if [ "$DO_AVR" = 1 ]; then
    echo "== flashing mainboard on $AVR_DEV"
    make -C "$A" flash FLASH_DEVICE="$AVR_DEV"
fi
if [ "$DO_HOST" = 1 ]; then
    echo "== installing Linux host MCU"
    systemctl stop klipper-mcu
    install -m 755 "$H/out/klipper.elf" /usr/local/bin/klipper_mcu
    systemctl start klipper-mcu
fi
if [ "$DO_ADXL" = 1 ]; then
    echo "== flashing ADXL345 board on $ADXL_DEV"
    make -C "$X" flash FLASH_DEVICE="$ADXL_DEV"
    sleep 3; ls /dev/serial/by-id/ | grep -i rp2040 || echo "warning: ADXL board not back on USB yet" >&2
fi
systemctl start klipper
echo "Done: $VERSION flashed. Check Fluidd for 'Printer is ready'."
