# klipper-e5p-screen

Stock Ender 5 Plus touchscreen (DWIN T5UID1, DGUS Reloaded) support for **unmodified upstream Klipper**.

The screen code used to live on a patched Klipper branch (`fix_main`). That blocked Moonraker/Fluidd
updates, because Moonraker only updates a clean branch that tracks `origin`. Here the screen code lives
in its own repo instead, and Klipper stays on a clean `master`:

| Part | Where it goes | How |
|---|---|---|
| `klippy/extras/t5uid1/` (host module) | `~/klipper/klippy/extras/t5uid1` | symlink, listed in `.git/info/exclude` so the Klipper tree stays clean |
| `src/avr/t5uid1/`, `src/generic/t5uid1/` (mainboard serial driver) | only in a temporary build copy | `flash-e5p.sh` |
| `config/firmware-screen.config` | ATmega2560 build config (screen on UART2) | `flash-e5p.sh` |
| `config/adxl-rp2040.config` | BTT ADXL345 V2.0 USB accelerometer (RP2040, GENERIC_03H/CLKDIV 4, USB) | `flash-e5p.sh`, when the board is plugged in |

Based on the T5UID1 work by Desuuuu (GPLv3), carried over from
[klipper-v0.13.0-t5uid1-E5P](https://github.com/doood81-arch/klipper-v0.13.0-t5uid1-E5P).

## Setup

```sh
cd ~ && git clone https://github.com/doood81-arch/klipper-e5p-screen.git
~/klipper-e5p-screen/install.sh          # as the Klipper user
```

`printer.cfg` keeps its `[t5uid1]` section (`firmware: dgus_reloaded`).

Moonraker can keep this repo updated too (`moonraker.conf`):

```ini
[update_manager klipper-e5p-screen]
type: git_repo
path: ~/klipper-e5p-screen
origin: https://github.com/doood81-arch/klipper-e5p-screen.git
primary_branch: main
managed_services: klipper
```

## Updating Klipper

Update Klipper from Fluidd as usual. The symlink survives. Klipper's host and MCU versions should
match, so after a Klipper update that changes the MCU protocol (Klipper will say so), or whenever you
want both MCUs on the new version, reflash:

```sh
sudo ~/klipper-e5p-screen/flash-e5p.sh            # build + flash mainboard and Linux host MCU
sudo ~/klipper-e5p-screen/flash-e5p.sh --build-only
sudo ~/klipper-e5p-screen/flash-e5p.sh --avr-only # or --host-only, --adxl-only

# brand-new ADXL board: hold BOOT while plugging it in, then
sudo ADXL_DEV=2e8a:0003 ~/klipper-e5p-screen/flash-e5p.sh --adxl-only
```

The script refuses to run while printing, builds in a temp copy (the checkout is never modified), stops
Klipper, flashes the ATmega2560 over `/dev/serial/by-id/usb-FTDI_FT232R_USB_UART_AD0JMU4B-if00-port0`,
installs `/usr/local/bin/klipper_mcu`, and starts everything again. It does not home or move the printer.
Override paths with `KLIPPER=`, `AVR_DEV=`, `MOONRAKER=`.
