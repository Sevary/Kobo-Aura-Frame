# How other Kobo apps take over the screen

> This is a working record, not a guide: `README.md` has the current state. The `.adds/landscape` viewer mentioned here was removed later; Git history before the commit "Remove landscape viewer" has it. `Others/` and `ssi-render/` were local folders and are not in this repository.

This page records what KOReader and vlasovsoft (copies taken from the device into `Others/`) do on the Kobo Aura (1st gen, N514, codename *phoenix*). It was written on 2026-10-23, before the ShanShui app; "This project" means the `.adds/landscape` viewer. It covers how they:

- start
- draw on the screen
- build UI controls
- read input
- drive the frontlight
- give the device back to Nickel

Wi-Fi is out of scope. The last section compares both apps with this project's `.adds/landscape` scripts.

Sources:

- KOReader v2026.07.1 (`Others/koreader`, Lua sources and shell scripts, read directly).
- vlasovsoft 2022.5.19 (`Others/vlasovsoft`, compiled Qt binaries). The shell scripts were read directly. The keyboard driver, frontlight code and launcher key filter were disassembled with `arm-none-eabi-objdump`. The KoboKb driver still has debug info. The launcher is stripped, so its key filter was read from raw ARM code and literal pools.
- The FBInk log, and `Others/koreader/crash.log` from the same device.

## Device facts (from the logs)

| Item | Value | Source |
|---|---|---|
| Framebuffer | `mxc_epdc_fb`, 758×1024 visible (768 px stride), native rotation 3, Nickel leaves it at 32 bpp | FBInk log, `crash.log` lines 1–2 |
| Visible area | 758×1014: the bezel hides the bottom 10 px in portrait. FBInk calls this "Kobo viewport insanity" and corrects for it automatically. | FBInk log; KOReader `frontend/device/kobo/device.lua:244` |
| EPDC | Mark 5, no hardware inversion, no explicit EPDC wakeup | FBInk log; KOReader `canHWInvert = no` |
| Buttons | `/dev/input/event0` = `mxckpd`: KEY, POWER_BUTTON, SLEEP_COVER, LIGHT_BUTTON | `crash.log` line 62 |
| Touch | `/dev/input/event1` = `elan-touch` | `crash.log` line 63 |
| Key codes on event0 | 116 = power, 90 = light button, 59 = sleep cover (hall sensor), 102 = home | KOReader event map, vlasovsoft KoboKb |
| Frontlight | No sysfs backlight on the Aura. Brightness is set with `ioctl(fd, 241, level)` on `/dev/ntx_io`, level 0–100. It can't be read back. | Both apps |

## Side by side

| Topic | KOReader | vlasovsoft | This project |
|---|---|---|---|
| Start | `koreader.sh`: SIGTERM Nickel and friends, wait at most ~3.75 s, set fb to 8 bpp portrait with `fbdepth` | `launcher.sh`: `killall nickel sickel hindenburg fmon` with no wait; `echo 0 > /sys/class/graphics/fb0/rotate` | `nickel.sh`: SIGTERM, wait up to 60 s, never SIGKILL (gives up and leaves Nickel running); `fbdepth -d 8 -R <rot>` |
| Drawing | Own Lua renderer into a blitbuffer; `MXCFB_SEND_UPDATE` ioctls via LuaJIT FFI | Qt Embedded 4 (QWS) with a custom `KoboFb` screen driver; `MXCFB_SEND_UPDATE` from `libcommon.so` | `fbink` CLI (PNG and text) |
| UI controls | Lua widget tree (`Button`, `ButtonTable`, `ProgressWidget`, …), gestures from its own detector | Qt widgets styled by `eink.qss`; `QPushButton`, `QProgressBar` | One fbink text row drawn as a bar; hit areas computed by hand |
| Input | `fbink_input_scan` finds event0/event1; no `EVIOCGRAB` by default | Qt plugins `KoboKb` (event0, uses `EVIOCGRAB`) and `KoboTS` (touch) | `dd | od` readers on event0/event1 |
| Light button | Key 90 release → `Light` event → toggle with a ramp | Key 90 → `Qt::Key_BrightnessAdjust`, which nothing handles (see below) | Key 90 release → toggle |
| Brightness UI | `FrontlightWidget` (−/+ buttons, progress bar) | `FrontlightDlg` (`btnFrontlightDec/Inc`, `pbFrontlightLevel`) | −/+ cells and a level cell that toggles |
| Back to Nickel | Restore fb depth and rotation, then `./nickel.sh &` | Start Nickel only if `$ROOT/nickel` exists, otherwise **reboot** | Restore fb, then start Nickel inline and poll; reboot as fallback |

## KOReader

### Start

`Others/koreader/koreader.sh`:

1. Copies itself to `/tmp/koreader.sh` and re-executes from there, so an update can overwrite the original.
2. If Nickel runs, it imports `DBUS_SESSION_BUS_ADDRESS`, `NICKEL_HOME`, `WIFI_MODULE`, `LANG` and `INTERFACE` from `/proc/$(pidof nickel)/environ` (unless it was started from Nickel and already has them).
3. Runs `sync`, then `killall -q -TERM nickel hindenburg sickel fickel strickel fontickel adobehost foxitpdf iink … fmon nanoclock.lua …`. It polls `pkill -0 nickel` 15 times at 250 ms and **carries on even if Nickel is still alive**. It never sends SIGKILL.
4. Runs `rm -f /tmp/nickel-hardware-status`, so udev and udhcpc scripts don't block opening Nickel's FIFO.
5. Sets `KO_DONT_GRAB_INPUT=true`: KOReader does **not** grab the input devices unless MiniClock is running.
6. Saves `/sys/class/graphics/fb0/rotate` and `bits_per_pixel`, then runs `./fbdepth -d 8 -R UR` (8 bpp, upright). The log shows exactly this: 32 → 8 bpp, rotation stays 3.

### Drawing

Implemented in `ffi/framebuffer_mxcfb.lua`. KOReader writes pixels into the mmapped framebuffer itself, then sends `MXCFB_SEND_UPDATE_V1_NTX` with a region, waveform mode, update mode (full or partial) and a marker. For flashing updates it first waits for the previous marker with `MXCFB_WAIT_FOR_UPDATE_COMPLETE`.

Waveform choice on Kobo before Mark 7 (lines 944–964), with the Aura flagged `isREAGL = yes`:

| Use | Waveform |
|---|---|
| UI | `AUTO` |
| Partial (page turns) on the Aura | `REAGLD`, always sent as a **full** update (line 417: "REAGL … updates (almost) always need to be full") |
| Fast (highlights, button feedback) | `DU` with `EPDC_FLAG_FORCE_MONOCHROME` |
| Full | `GC16` |

FBInk's header gives the same rule for EPDC v1: REAGL and REAGLD expect to always be flashing (`fbink.h:305`).

### UI controls

Widgets are Lua objects (`frontend/ui/widget/`). Each one paints itself into a blitbuffer and asks `UIManager:setDirty(widget, mode, rect)` for a refresh, where mode is `"ui"`, `"partial"`, `"fast"` or `"full"`. UIManager batches the dirty regions and issues one ioctl per region.

Button press feedback (`button.lua:397–447`):

1. Invert the button's own rectangle.
2. Refresh it with `"fast"` (DU).
3. Run the callback.
4. Un-invert and refresh again with `"fast"`.

The user sees the tap at once, without a full-screen flash.

The brightness dialog (`frontlightwidget.lua`) is a `ProgressWidget` with buttons for −1, +1, min, max and toggle. Each button calls `setBrightness`.

### Input

- Devices are found with `fbink_input_scan` from the `libfbink_input` library that ships with KOReader. The FBInk v1.25.0 header doesn't have this function. The fallback is event0 for buttons and event1 for touch.
- Key map (`device.lua:827–850`): `[90] = "LightButton"`, `[116] = "Power"`, `[59] = "SleepCover"`, `[102] = "Home"`. The light button only acts on **release**.
- Touch on the Aura uses the "phoenix" protocol (`input.lua:1207–1266`). Each contact reports `ABS_MT_TRACKING_ID`, `ABS_MT_TOUCH_MAJOR`, `ABS_MT_POSITION_X/Y`, then `SYN_MT_REPORT`. A finger lift is `ABS_MT_TOUCH_MAJOR = 0` (code 48) with the last position.
- Coordinates are converted by swapping x and y, then mirroring x (`touch_switch_xy`, `touch_mirrored_x`). The viewer's `config.sh` uses the same values.

### Frontlight

- `ffi/kobolight.lua`: `open("/dev/ntx_io", O_RDONLY | O_NONBLOCK | O_CLOEXEC)`, then `ioctl(fd, 241, level)` with level 0–100. The descriptor stays open while KOReader runs.
- `frontend/device/kobo/ntx_io.lua` is a small wrapper so shell scripts can send the same ioctl: `luajit ntx_io.lua 241 <level>`.
- The start level (`powerd.lua:23–92`) comes from KOReader's own settings by default. With `KOBO_LIGHT_ON_START = -2` it reads Nickel's `[PowerOptions] FrontLightLevel` and `FrontLightState` from `Kobo eReader.conf`.
- Toggle (`powerd.lua:349–420`): the light ramps down by ×0.75 per step and up by ×1.5 per step, 25 ms apart. A full ramp takes about 0.5–0.9 s and never blocks the UI.
- On exit, with `KOBO_SYNC_BRIGHTNESS_WITH_NICKEL` set, it writes the current level and state back to `Kobo eReader.conf`, so Nickel starts with the same brightness.

### Return to Nickel

1. Back in `koreader.sh`, after `reader.lua` exits, `./fbdepth -d $ORIG_FB_BPP -r $ORIG_FB_ROTA` restores depth and rotation. The CPU governor is restored too.
2. `./nickel.sh &` runs in the background and the script exits. `nickel.sh` does this:
   1. Resets `PATH` and `LD_LIBRARY_PATH=/usr/local/Kobo`, sets the two `QT_GSTREAMER_*` variables, runs `cd /`, and unsets KOReader's own variables.
   2. Starts `/etc/init.d/on-animator.sh` after 400 ms on freescale, mx50 or mx6sl boards.
   3. Unmounts `/mnt/sd` if a card is present.
   4. Recreates the `/tmp/nickel-hardware-status` FIFO, runs `sync`, then starts `hindenburg &` and `nickel -platform kobo -skipFontLoad &`, plus `udevadm trigger` on non-freescale platforms.
3. If KOReader was started by KFMon it reboots instead, unless `reboot_on_exit=false`.

KOReader does not touch the frontlight on exit. Nickel applies its own saved level when it starts.

## vlasovsoft

### Start

`Others/vlasovsoft/launcher.sh`:

1. Detects the device with `kobo_config.sh` (*phoenix* → `DEVICE=AURA`, `QWS_MOUSE_PROTO=KoboTS`).
2. Sets the Qt Embedded environment: `QWS_DISPLAY=Transformed:KoboFB`, `QWS_KEYBOARD=KoboKb`, `QT_PLUGIN_PATH`, `LD_LIBRARY_PATH=$ROOT/Qt/lib`.
3. Runs `killall nickel; killall sickel; killall hindenburg; killall fmon` with no wait and no `sync`.
4. Runs `echo 0 > /sys/class/graphics/fb0/rotate`, then `$ROOT/launcher -qws -stylesheet eink.qss`. Every app (`cr3.sh`, `chess.sh`, …) is a separate Qt executable started from the launcher.

### Drawing

Qt Embedded 4 paints into `/dev/fb0` through the `libKoboFb.so` screen driver. After each paint, `libcommon.so` (class `Mxcfb`) sends `MXCFB_SEND_UPDATE`. It has the same family of helpers as KOReader: `refreshUI`, `refreshPartial`, `refreshFull`, `refreshFast`, plus REAGL and night-mode checks. Rotation is done in software by Qt's `Transformed` driver; the hardware stays at rotation 0.

### UI controls

UI controls are ordinary Qt widgets (`QPushButton`, `QProgressBar`, `QDialog`, menus), styled for e-ink by `eink.qss`: white background, black borders, a thick underline for the selected item. The brightness dialog `FrontlightDlg` lives in the launcher. It has `btnFrontlightDec`/`btnFrontlightInc` and the progress bar `pbFrontlightLevel`. The level is saved in `launcher.ini` (`frontlight_level=16`) and the step size in `frontlight_step`.

### Input

`Qt/plugins/kbddrivers/libKoboKb.so` reads `/dev/input/event0`. `KoboKb::activity` maps Linux key codes to Qt keys:

| Linux code | Qt key |
|---|---|
| 116 (power) | `Key_PowerDown` |
| 90 (light) | `Key_BrightnessAdjust` |
| 59 (sleep cover) | `Key_PowerOff` |
| 102 (home) | `Key_Home` |
| 193 / 194 | `Key_PageUp` / `Key_PageDown` |

`KoboKb::captureInput` calls `ioctl(fd, EVIOCGRAB, 1)`, so vlasovsoft takes the buttons exclusively while it runs.

The launcher installs a `QWSServer::KeyboardFilter`. Disassembled at `launcher` 0x186dc, it does this:

- `Key_PowerDown` (power) on release → `SuspendManager::event(evPowerBtn)`, which suspends the device.
- `Key_PowerOff` (sleep cover) → sleep-cover pressed or released events.
- **Any other key → `SuspendManager::activity()` (resets the sleep timer), and the key is passed to the foreground app.**

The constant for `Key_BrightnessAdjust` (0x010000C2) appears in none of the vlasovsoft binaries, so no code turns the light button into a brightness change. This is why brightness only changes through the settings dialog. The button press resets the sleep timer and goes to the current app, which ignores it or reacts to it as an unknown key.

### Frontlight

`KoboPlatform::frontlightSetLevel` in `libcommon.so` (0x22ec0) runs `open("/dev/ntx_io", O_RDWR)`, `ioctl(fd, 241, level)` and `close(fd)` on every change, with a range of 0–100. Devices with a colour-temperature light use the `/sys/class/backlight/lm3630a_*` and `tlc5947_bl` paths instead; the Aura doesn't have those.

### Return to Nickel

When the launcher exits, `launcher.sh` checks whether `$ROOT/nickel` exists:

- **If it exists**: `run_nickel.sh` sets `PLATFORM`, `PRODUCT`, `NICKEL_HOME`, `LD_LIBRARY_PATH=/usr/local/Kobo` and `LANG`. It starts a new D-Bus session daemon, then runs `hindenburg &` and `nickel -platform kobo -skipFontLoad` in the **foreground**.
- **Otherwise**: `/sbin/reboot`. The examined copy has no `nickel` file, so leaving vlasovsoft reboots the Kobo.

vlasovsoft never restores the framebuffer depth or rotation, because Nickel or the reboot resets it.

## FBInk versions

| Copy | Version | Build | Depends on |
|---|---|---|---|
| This project (`.adds/landscape/bin/fbink`, `fbdepth`, `lib/libfbink.so.1`) | **v1.25.0** release, 2022-12-05 | GCC 11.2 (NiLuJe crosstool-NG 1.24) | `fbink` needs `libfbink.so.1` (shipped in `lib/`); `fbdepth` is self-contained |
| KOReader (`Others/koreader/fbink`, `fbdepth`, `libs/libfbink_input.so.1`) | **Git commit `92e1270`** (2025-10-25), 520 commits after v1.25.0 | GCC 14.2 (crosstool-NG 1.26) | `fbink`: only `libc` and `libm` (FBInk built in statically, 1 MB); `fbdepth`: only `libc` |
| vlasovsoft | Doesn't use FBInk (Qt does the drawing) | – | – |

v1.25.0 is still the newest tagged FBInk release; KOReader builds FBInk from Git instead. The newer commits are mostly library work: RGB pixel-order handling, image-drawing refactoring, new public get/put wrappers, new device IDs and the separate `libfbink_input` library. Both `fbink` and both `fbdepth` binaries accept exactly the same command-line options (compared from the help text). So the shell scripts gain nothing from the newer build.

KOReader's `fbink` and `fbdepth` are proven on this exact Aura (`crash.log`). **Tested later on the device: KOReader's `fbink` is not a drop-in replacement.** It is built without image support ("Image support is disabled in this FBInk build!"), so it can't show the frames, and it has the same wrong landscape origin in CW (`view 1014x758 at 246,3`) as v1.25.0. The viewer stays on v1.25.0 and works around the origin with `-V` (see `README.md`, "Gotchas").

Only `lib/libfbink.so.1` is kept: the `fbink` binary loads just that one.

## Binaries in `Others/` that help development

Most useful first:

| Binary | From | What it gives you | Needs |
|---|---|---|---|
| `luajit` + `frontend/device/kobo/ntx_io.lua` | KOReader | A real scripting language with C FFI on the device. `./luajit frontend/device/kobo/ntx_io.lua 241 50` sets the light to 50 (any ntx_io ioctl). LuaJIT could also parse `input_event` structs directly instead of `dd \| od` plus shell arithmetic. | System libs only (`libc`, `libm`, `libdl`, `libgcc_s`) |
| Terminal plugin (`plugins/terminal.koplugin`) | KOReader | A shell on the device's screen with an on-screen keyboard. Run `run.sh probe`, `cat log.txt` or `ls /dev/input` without editing NickelMenu entries. | KOReader running |
| `dropbear`, `sftp-server`, `scp` | KOReader (also older copies in vlasovsoft) | SSH and SFTP into the Kobo: copy scripts and read logs without plugging in as mass storage. KOReader's SSH plugin starts it with generated host keys. | A network link: Wi-Fi, or USB networking (next row) |
| `usbnet_on.sh` / `usbnet_off.sh` | vlasovsoft | Ethernet over the USB cable: loads the firmware's `arcotg_udc.ko` and `g_ether.ko` and sets `usb0` to 192.168.2.101, then starts dropbear. SSH over USB, with no Wi-Fi. | Nickel stopped (Nickel reacts to USB itself); the gadget modules under `/drivers/$PLATFORM/usb/gadget` |
| `fbdepth` | KOReader | Newer, self-contained FBInk `fbdepth` (previous section). KOReader's `fbink` is not useful here: no image support. | `libc` |
| `tar` (GNU) | KOReader | Unpack `.tar`/`.tgz` packages on the device (BusyBox `tar` is limited). | `librt`, `libc` |
| `tools/kobo_touch_probe.lua` | KOReader | Interactive touch orientation probe. The viewer's `config.sh` already has the measured values, so this is only a cross-check. | KOReader's Lua frontend |

Not useful here:

- `sdcv`, `zsync2`, `dbclient` (KOReader).
- All vlasovsoft apps, including `showpic`, `msgbox` and `konsole`. Each needs the whole Qt Embedded stack and the launcher's environment.
- `vlasovsoft/dropbear/arcotg_udc.ko`: a bundled kernel module; `usbnet_on.sh` loads the firmware's own copy instead.

This project's own `bin/button_scan` and `bin/doom` come from the FBInk v1.25.0 release and are FBInk sample tools. `button_scan` finds and taps Nickel's "Connect" button for USB mass storage, so it only works while Nickel runs. `doom` is a fire-effect demo. The viewer uses neither.

## What this means for this project

### Frontlight: same mechanism, no change needed

`bin/frontlight` does exactly what KOReader does:

- the same `open` flags (`O_RDONLY | O_NONBLOCK`)
- ioctl 241
- level 0–100

Acting on the **release** of key 90 also matches KOReader. Key events come from event0 (`mxckpd`). `find_input_devices` should pick it, because it is the only device with KEY and no ABS. The probe entry in NickelMenu (`run.sh probe`) logs `touch=… keys=…` to confirm.

If the light button does nothing in the viewer, check these in `log.txt`, in this order:

1. The `frontlight: mode=…` line must say `mode=ioctl`.
2. The `frontlight helper: level N, exit status S` lines must show S = 0.
3. `keys=/dev/input/event0`.

### Brightness control in the bar (done)

Both apps offer a −/+ brightness control, not just on/off. The bar now has "−" and "+" cells too, in steps of `LIGHT_STEP` (default 10), clamped to 0–100. A ramp like KOReader's (a few `usleep 25000` steps) would be cosmetic.

### Keeping the light level after exit (optional)

`cleanup` restores `FL_START` before Nickel starts, and Nickel sets its own `FrontLightLevel` at start-up anyway. Writing the viewer's level to `Kobo eReader.conf`, as KOReader does with `KOBO_SYNC_BRIGHTNESS_WITH_NICKEL`, is not wanted: the viewer stays out of `.kobo`.

### Tap detection

The Aura's touch driver marks a finger lift with `ABS_MT_TOUCH_MAJOR` (type 3, code 48) = 0. `input.sh` uses this (`TAP_ON=lift`), so taps don't depend on timing; `TAP_ON=down` keeps the older time-gap detection.

### Waveforms

`GC16` for the images and `DU` for the bar are the same choices KOReader makes for full and fast updates. Two cautions:

- Avoid non-flashing `REAGL` and `REAGLD` on this EPDC; they expect to flash.
- `GL16` is fine on the Aura (Mark 5). FBInk only warns about it on Mark 4 and older.

### Stopping Nickel

KOReader waits about 3.75 s, never sends SIGKILL, and carries on even if Nickel is still alive. It gets away with that because it runs `fbdepth` afterwards and redraws everything itself.

Since the commit "Fix return to nickel (again)", `nickel.sh` waits up to 60 s and never sends SIGKILL either. If Nickel is still alive after that, or `/mnt/onboard` disappears (USB storage mode), `nickel_stop` returns 1 and `run.sh` stops without starting the viewer. This is stricter than KOReader, for the reason in the script's comment: a live Nickel keeps drawing over the viewer.

### Starting Nickel again

`nickel_start` follows KOReader's `nickel.sh` almost line for line. The only difference is that KOReader starts it in the background and exits, while `run.sh` starts it from `cleanup` and waits for the process. Both work. Don't copy vlasovsoft's approach: by default it reboots.

### Keys this project ignores

Code 59 (sleep cover) also arrives on event0. KOReader and vlasovsoft both treat it as suspend and resume. The viewer ignores it today, which is fine. Closing a cover only produces an event the viewer drops.

### Screen edge

The bottom 10 px in portrait (one long edge in landscape) are under the bezel. FBInk already excludes them (`viewHeight` 1014), so frames rendered at 758×1024 lose those 10 px at that edge.
