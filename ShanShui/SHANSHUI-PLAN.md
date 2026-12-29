# Plan: Shan Shui generated on the Kobo (`.adds/ShanShui`)

> This is a working record, not a guide: `README.md` has the current state. The `.adds/landscape` viewer mentioned here was removed later; Git history before the commit "Remove landscape viewer" has it. `Others/` and `ssi-render/` were local folders and are not in this repository.

## Context

`.adds/landscape` works: it shows pre-rendered PNGs, with flipping and the two-row bar. The frames come from `ssi-render/render.mjs`, which runs LingDong's generator (`shan-shui-inf-LingDong/index.html`) in Node, renders the SVG with resvg and writes PNGs. The next step is a second app, **ShanShui**, that paints the landscape on the Kobo itself: an endless, never-repeating scroll with no PC render step.

The existing viewer (Nickel handling, input, bar, light, battery, flip) stays as it is. Only the frame source changes, from a folder of PNGs to a generator process.

**Finding that changes the handoff notes:** the PC *does* have an ARM compiler. STM32CubeCLT ships `arm-none-eabi-gcc` 14.3.1 (`C:\ST\STM32CubeCLT_1.22.0\GNU-tools-for-STM32\bin`) with a newlib multilib for `thumb/v7-a+fp/hard` and `thumb/v7-a+simd/hard` (Cortex-A8). Add our own `_start`, a small set of Linux syscalls (`svc #0`) and a linker script, and it builds **static Linux ARM binaries**. Newlib provides `printf`, `malloc` and `libm`. There is no host C compiler, Node or WSL on this PC, so reference checks run in the in-app browser.

Decision: **port the generator to C.**

## Phase 0: scaffold the new app (done)

1. Create `.adds/ShanShui/` as a copy of the working viewer:
   - `run.sh`, `config.sh`, `input.sh`, `nickel.sh`
   - `bin/fbink`, `bin/fbdepth`, `bin/frontlight`, `lib/libfbink.so.1`
   - Leave out `doom`, `button_scan` and `include/`.
2. In the copy, rename everything that would collide with the old app:
   - `BASE=/mnt/onboard/.adds/ShanShui`.
   - `/tmp/landscape.*` → `/tmp/shanshui.*` (`run.sh`: `FIFO`, `PIDFILE`, `CLEANUP_MARK`, `DONE_MARK`, `FRAME_LIST`; `input.sh`: `TMP`).
   - User-visible texts "Landscape" → "Shan Shui" ("Starting Shan Shui...", the battery messages).
   - Until Phase 4 it still shows PNGs from its own `frames/` folder, so it runs on day one. `frames` is already git-ignored.
3. Create `.adds/nm/ShanShui.ini` with `Shan Shui` and `Shan Shui (log)`, in the same format as `.adds/nm/landscape.ini` but pointing to `/mnt/onboard/.adds/ShanShui/run.sh`. Test entries are added per phase.
4. Fix `.gitattributes`. Since the rename, the `.adds/nm/landscape` rule matches nothing, so the menu files may be checked out with CRLF. Replace it with `.adds/nm/*.ini text eol=lf`.
5. Update `README.md`: there is an ARM compiler, and the new app exists.

## Phase 1: toolchain and a "hello" binary on the device (done: all checks passed on the Kobo, 2026-10-23)

As built: `selftest` checks the device's libm (15 values) and the PRNG (`prng.c`, already the real Phase 2 module) bit for bit against values taken from Chrome. It also allocates and fills 16 MB (not 64 MB: Nickel keeps running during the test), times `sin`/`cos` and the PRNG, and writes `test.pgm`. The PRNG port reproduces the browser's values in Python. Menu entries: `Shan Shui selftest` (`cmd_output`, under 10 s; writes `selftest.txt` and `test.pgm` to `.adds/ShanShui`, then shows everything except the passed checks) and `Shan Shui test image` (shows `test.pgm` with fbink).

Original plan:

New tracked source tree `src/shanshui/`, built by `tools/build-shanshui.sh` (bash, like `tools/make-frontlight.sh`) into `.adds/ShanShui/bin/shanshui`:

- Flags: `-mthumb -march=armv7-a+fp -mfloat-abi=hard -O2 -ffp-contract=off -static -nostartfiles -T kobo.ld`. Start with VFPv3 only; try `+simd` (NEON) later for speed. `-ffp-contract=off` keeps the PRNG bit-exact (no FMA).
- `sys/start.S`: `_start` reads argc/argv/envp from the stack, then calls newlib init and `main`.
- `sys/syscalls.c`: newlib stubs over EABI syscalls (`r7` = number):
  - files: `_read`, `_write`, `_open`, `_close`, `_lseek`, `_fstat`, `_isatty`
  - memory: `_sbrk` via `brk`
  - process: `_exit`, `_kill`, `_getpid`
  - time: `_gettimeofday`
  - extras: `rename`, `unlink`, `nanosleep`
- `sys/kobo.ld`: a single static ELF loaded at `0x10000`.
- `shanshui selftest` prints `sin`/`atan2`/`pow` values, timing and malloc of 64 MB, and writes a gradient `/tmp/shanshui-test.pgm`. FBInk's stb_image reads PNM, so PGM (P5) is the output format throughout: no PNG encoder needed.
- NickelMenu test entry `Shan Shui selftest` (`cmd_output`): runs it, then `fbink -g file=...`.

## Status of phases 2-4 (2026-10-23)

- Phase 2 done. `shanshui trace` matches the browser byte for byte (every chunk's SVG text, by length and FNV-1a hash) for seed 1 (3 frames: 53 chunks; 40 frames: 218 chunks) and seed 1729688000000 (20 frames at step 400: 219 chunks). The only differences are 2 chunks with the "Pizza Hut" text, whose rotation angle JS prints at full precision: newlib's `atan2` (also `sin`, `cos`, `pow`, `log`) differs from V8's by 1 ulp for rare inputs (`shanshui mathcheck` against the same loop in the browser). Coordinates are written with 1 decimal, so this never showed in a polyline. Porting V8's fdlibm functions would make it exact.
- Phase 3 done. Compared with Chrome drawing the same SVG: mean difference 0.4-0.6 grey levels, under 1 % of pixels more than 8 levels apart (anti-aliased edges).
- Phase 4 done (`serve` paces by `want`, keeps `KEEP`, stops on the viewer's exit or `DIR/stop`). First run on the Kobo 2026-10-23 with `run.sh log`: Nickel stopped in 1 s, first frame on screen 28 s after the start (time seed, 99 chunks: generate 21.5 s, draw 7.0 s at nice 10), then frames drawn in 4.5-7 s with 2-4 s of new terrain now and then, one frame ahead as intended; 10-12 MB of chunks, 77 MB free. Remote test with kobo.ps1: right and left taps (also back into the kept frames), bar, FLIP to portrait and X all work with the generator running. The first exit over SSH hung on "Returning to Kobo..." (ShanShui's scripts predated landscape's fix for Nickel's environment); after porting it, an exit over SSH brought Nickel back to its home screen within 5 s and Wi-Fi within 40 s. Not yet re-tested: a run started from the NickelMenu entry.
- On the Kobo (2026-10-23, over SSH with Nickel running): `shanshui frame --seed 1` generates the first frame in 8.5 s and draws it in 2.1 s, about three times faster than the emulator, and its PGM is byte-identical to the emulator's (same MD5).
- Speed in the emulator: first frame 23-25 s (53 chunks at once), then 3-5 s to draw a frame plus about 6.5 s of new terrain every ~2.5 frames. Memory: about 5 MB of chunks.

## Incremental, live, portrait (2026-10-23, version 0.3)

- `painter.c`: the canvas is the view plus `MARGIN` (20 %) on each side, on one global pixel grid (x units times `s = height / 700`). For the next frame it shifts and draws only the uncovered strip, plus the columns a newly generated chunk reaches into; columns are always redrawn with every chunk in drawing order. Incremental frames equal full redraws (6 frames compared: mean difference 0.00, 119 of 768,000 pixels more than 2 levels apart, at strip seams).
- Chunks are still loaded as `render.mjs` loads them (`chunkloader(x, x + 946 + 700)`), so the landscape for a seed is the browser's, whatever the screen.
- Live drawing: during a full redraw (the first frame, a new size after FLIP) a new chunk that lies in front of everything in its columns is drawn over the view at once; one that goes behind something (every water chunk does) marks its columns, which are redrawn with all chunks no sooner than 3 times the last such redraw took (at least 1 s). Redrawing for every chunk cost the square of their number: 272 s for a first frame of 133 chunks (seed 1792779869), now 50.4 s (about 9 % more than without live drawing, same picture). `/tmp/shanshui/live.pgm` (with `live.seq`) is updated at most every 0.5 s. `run.sh` shows it with a non-flashing GL16 update while it waits; the first frame gets no flashing refresh.
- Screen: `ROTATION=UR` (portrait) by default. The generator paints for the size in `/tmp/shanshui/view` (`run.sh` writes `FB_W FB_H` after `fb_setup` and on FLIP); frames are `NNNNNN-WxH.pgm`. In portrait the landscape fills the height (758x1014, 523 units wide) and is cut at the sides. FLIP works like a fresh start: the screen is cleared, the generator deletes the frames of the old size and paints the frame on screen again for the new size (shown live), and the history for left taps starts again from there (frames of the other orientation are never shown).
- Darker: `INK` (default 0: the usual grey ink becomes black) and `INK_ALPHA` (default 1.5, opacity factor), `--ink` / `--alpha` for the generator.
- `STEP` default 25 (1/8 of 200): 36 px per frame in portrait.
- On the Kobo (over SSH, 2026-10-23): first frame drawn live in 19.8 s (the picture grows from 4 s on), then 0.1 s per frame; FLIP to landscape and back repainted in 2.2 s and 2.0 s; X brought Nickel back, the generator exited and `/tmp/shanshui` was removed.

## Positions, hold scrolling, new landscape (2026-10-23, version 0.4)

- Generator protocol: frames are named by position, `/tmp/shanshui/XXXXXXX-WxH.pgm` (landscape x, whole units). `run.sh` writes the positions it wants on hand to `/tmp/shanshui/frames`, most urgent first (`write_list`): the frame on screen after a FLIP, the next hold step while a finger rests on the right, the next `AHEAD` timer steps, then the kept history. `serve` paints the first missing one, deletes its frames that are no longer listed, and throws all frames away on a new size. `--step`, `--keep`, `--ahead` are gone from `serve`.
- `run.sh` keeps `X` (position on screen), `HIST` (positions shown, at most `KEEP`) and `TOP` (the newest). Timer and right taps move `STEP` on (through `HIST` first if the user went back), left taps go back through `HIST`.
- Hold: `input.sh` also writes `D x y ...` when a finger touches. A finger resting on the left or right quarter moves, from 1 s on, once per second: `HOLD_STEP` (default 5, independent of `STEP`) to the right, one kept frame to the left; never with a flashing refresh. The lift after a hold is not a tap. `kobo.ps1 hold X Y SECONDS` simulates it.
- New landscape: the bar is now `- 39 + N F X` (13 cells, font one step smaller in portrait). N restarts the generator with a new seed (the time), clears the screen and the history, and draws the new landscape live as at the start.
- Bug found on the Kobo and fixed: `show_x` returned `show_frame`'s status, which is false unless `CLOCK_UPDATE=minute`; every shown frame counted as "not ready", so the viewer scrolled continuously.
- On the Kobo: 20 s pacing again; a 4.5 s hold on the right moved x 30 -> 50 in steps of 5, a 3.5 s hold on the left went back 50 -> 35; N painted a new landscape live in 28.5 s. Once, about 15 s after N, a screenshot showed the whole screen black; it was gone in the next one and could not be reproduced by clearing the screen.

## Power: sleeping between frames (findings, 2026-10-23; built in version 0.5, see below)

Goal: a desk picture frame (one frame every `INTERVAL`, now 60 s) that runs for weeks on the battery.

What drains the battery now (the e-ink panel itself only uses power while it updates):
- Frontlight, when on: the largest single consumer.
- Wi-Fi: it stays connected while the viewer runs (the exit log shows `wifi_teardown` only at cleanup). Only needed for SSH.
- The CPU never sleeps: `run.sh` wakes every second (`read -t 1`, plus `date` and file tests), `serve` polls `/tmp/shanshui/frames` every 0.2 s, and the CPU governor is probably at full speed (not checked yet).
- Screen updates once a minute: small.
- Measured today: 89 % at 20:07, 68 % at 21:07, about 20 % per hour, but during heavy testing (Wi-Fi and SSH all the time, a 272 s first frame, screenshots, deploys, Nickel restarts). Not representative; needs a quiet measurement.

Options, easiest first:
1. Light off (light button or the bar's level cell).
2. Wi-Fi off while the viewer runs, with a setting to keep it on for SSH testing.
3. Fewer wake-ups and a slow CPU: `run.sh` waits for the next event or timer instead of every second; `serve` waits 1-2 s; a low-power CPU governor (a frame then takes 1-2 s instead of 0.3 s, irrelevant at 60 s). The governor knob is `/sys/devices/system/cpu/cpu0/cpufreq/scaling_governor` (or `.../cpufreq/policy0/...`; KOReader `frontend/device/kobo/device.lua`, around line 770).
4. Suspend to RAM between frames, woken by the RTC alarm: the big saving. Awake about 1-2 s per minute instead of always; weeks instead of days, to be measured.
5. Stay on USB power. Simplest; with Nickel stopped there is no USB dialog; the battery sits at 100 % (ages somewhat faster).

How Kobo suspend works (from KOReader v2026.07.1, `Others/koreader/frontend/device/kobo/device.lua` lines ~1380-1500, `frontend/device/wakeupmgr.lua`):
- Write `1` to `/sys/power/state-extended` (sets the kernel's `gSleep_Mode_Suspend`, which puts subsystems to sleep), wait 2 s ("things go awry" without the pause), `sync`, then write `mem` to `/sys/power/state`. The write returns after wake-up.
- If the `mem` write fails (usually `-EBUSY`, from the EPDC or the touch panel), write `0` to `state-extended` again, as Nickel does, and retry later. After wake-up `state-extended` goes back to `0` too.
- Wi-Fi must be off before suspending (KOReader kills it).
- `/sys/power/wakeup_count` is broken on older Kobos (wakes up at once); KOReader doesn't use it.
- Wake-up sources: the RTC alarm, the power button, a sleep cover. Taps don't wake the device.
- RTC alarm: `/sys/class/rtc/rtc0/wakealarm` (or the `/dev/rtc0` ioctl; the Aura H2O only takes the ioctl). On i.MX5 Kobos with `pmic_rtc` (`/sys/class/rtc/rtc0/name`, the Aura's case), alarms more than 65535 s (about 18 h) ahead don't work; no problem for one frame.
- A lighter alternative: the `standby` state, if `/sys/power/state` lists it (KOReader's `checkStandby`): CPU asleep, less saving, faster wake.
- KOReader's Aura entry (`KoboPhoenix`) has no special suspend flags.

Plan for the viewer (option 4):
- After a frame is shown and the generator has painted the next one: wait for the screen update to finish (the EPDC must be idle), set the alarm to the next frame time, then do the suspend sequence above.
- On wake-up: show the next frame, and sleep again.
- The power button wakes it into an interactive mode for about 30 s (taps, holds, the bar), then it sleeps again. X in the bar still leaves the viewer.
- The battery guard and the clock need checking after each wake-up (the clock should still be right: the RTC keeps time).
- No SSH while it sleeps: a setting to turn the sleeping off for testing.
- To check on the Kobo first (over SSH): `/sys/power/state` (which states), `/sys/power/state-extended`, `/sys/class/rtc/rtc0/name` and `wakealarm`, cpufreq governors and frequencies, and the battery's `current_now` / `voltage_now` if they exist (for measuring).
- Measure: log the battery level every 10 minutes over a few hours with the light and Wi-Fi off, once without and once with suspend.

## Menu, settings, power-saving (2026-10-24, version 0.5)

- Bar: `- 47+  M  X` (portrait, 11 cells at font 8) or `- 47+  MENU   X` (landscape): the light control is compressed into five cells (`-`, level, `+`) so there are two empty cells before M and before X. Taps there do nothing; +, M and X take taps up to half a cell past their glyphs. M opens a black panel below the bar (font `MENU_SIZE` 4, each item two lines high); M again or a tap below it closes it; it closes with the bar `MENU_SECONDS` (30) after the last tap.
- Items: `New`, `Flip`, then the settings, each `Label:   < value >` with the field on the right; no `<` at the first value, no `>` at the last. A tap on the left half of the field (or two columns before it) picks the previous value, the right half the next.

  | Setting | Values | Default |
  |---|---|---|
  | `UPDATE` | 1min 2min 5min 10min 15min 30min 1h 8h 12h 24h, on the clock (15min: 13:00, 13:15 ...; 8h: 00:00, 08:00, 16:00) | 1min |
  | `TIMEOUT` | 1h 2h 4h 12h 24h 7d 30d inf, back to Nickel this long after the start | 24h |
  | `ANIMATION` | Scroll (`STEP` per update), Redraw (a new landscape per update, drawn live) | Scroll |
  | `OPACITY` | 0 ... 100: `INK_ALPHA = 1 + OPACITY/100` | 20 |
  | `CLOCK` | Off On: the time in black at the info row's place while the bar is hidden | Off |
  | `POWER_SAVE` | Off On | Off |
  | `ORIENTATION` | Portrait Landscape, set by Flip | from `ROTATION` |

- `settings.ini` in `.adds/ShanShui` is written on each change (`[ShanShui]`, `KEY=value`). `config.sh` keeps the defaults: a missing key, an unknown key or a value not in the list keeps `config.sh`'s value and is logged. The file is parsed, never sourced. A setting from the environment wins over both (`UPDATE`/`TIMEOUT` from the environment may be any `Nmin`/`Nh`/`Nd`, for tests). `kobo.ps1 deploy` doesn't copy it.
- Replaced: `INTERVAL` (now from `UPDATE`), `INK_ALPHA` (from `OPACITY`), `CLOCK_UPDATE` (the clock). `MAX_FRAMES` defaults to 0 and only caps test runs. Taps and holds no longer restart the timer: updates stay on the clock.
- Opacity: `run.sh` writes `/tmp/shanshui/look`; `serve` reads it each loop and, on a change, repaints like after a new size (same chunks, frames of the old look dropped, the frame on screen drawn live). Emulator: 240x180 view, alpha 1.2 -> 2.0 repainted in 4.8 s, other frames removed. It only notices between frames: stepping 20 -> 50 quickly painted one frame at 30 first (7 s on the Kobo).
- The clock is not drawn while a landscape is being drawn (first frame, New, Redraw, after Flip or an opacity change); it comes with the finished frame.
- Clock with power-saving: greyed out in the menu unless `UPDATE` is 1min, 5min, 10min, 15min, 30min or 1h; refreshed only when the Kobo is awake (on the minute) or wakes for an update.
- Power button: `input.sh` writes `P <ms held>` on release. Held `POWER_HOLD_MS` (2000) or longer leaves; a short press shows the bar. `kobo.ps1 key power 2500` holds it.
- Power-saving (`run.sh`, `go_sleep` / `suspend_until`): when nothing is shown or drawn, the next Scroll frame is painted, at least 5 s are left and `AWAKE_UNTIL` has passed: light off (the level is kept in `FL_ACTIVE`), clock redrawn in `CLOCK_DIM` (GRAY6, about 60 % black), Wi-Fi off once (`wifi_teardown`; `KEEP_WIFI=1` keeps it), RTC alarm at the next update (capped at the timeout and 65000 s) through `bin/shanshui alarm EPOCH` (the `/dev/rtc0` `RTC_WKALM_SET` ioctl, as KOReader does: the Aura's `pmic_rtc` has no sysfs `wakealarm`), `state-extended` 1, 2 s, `sync`, `mem`. A refused suspend is retried after 10 s. Woken before the alarm: a button; the bar is shown at once and the button's own event sets the light when it arrives (light button: on even if it was off; power: the user's level; nothing within 3 s: the user's level). Reading only the first event was unreliable: on the Kobo a touch right after the power press arrived before the key event. Woken by the alarm: the update is shown with the light off and the clock grey, then it sleeps again. While the user is active, any tap, button, the bar or menu being open, or a drawing in progress pushes `AWAKE_UNTIL` to `AWAKE_SECONDS` (20) ahead, so the 20 s run from whichever ends last.
- `run.sh probe` logs `/sys/power/*`, the RTC, cpufreq and the Wi-Fi module. On the Aura (firmware 4.38): `/sys/power/state` = `standby mem`, `state-extended` 0, RTC `pmic_rtc` without `wakealarm`, governor `userspace` at 1 GHz (also `conservative powersave performance`). `shanshui alarm` sets and reads the alarm; clearing it (`alarm off`, also with `RTC_AIE_OFF`) still reads back as on, which is harmless: a past alarm doesn't fire, and every sleep sets a new one.
- On the Kobo (2026-10-24): menu in both orientations; New and Flip from the menu; Show clock (black, top left); Opacity 20 -> 50 repainted; Update 2min with Redraw drew a new landscape at 19:50:00 and 19:52:00; `settings.ini` written. Later the same day: settings read back after a restart; the new bar spacing; no clock during the live drawing, clock on the finished frame; a short power press shows the bar, holding it (2830 ms) left the viewer and Nickel was back after 5 s.
- Power-saving run on the Kobo (2026-10-24, 20:15-20:25, `POWER_SAVE=On TIMEOUT=10min` from the environment, used by hand meanwhile): suspend and alarm wake-ups worked every minute (`sleeping 12 s` ... `woke up by the alarm` on the minute), the light was off on alarm wake-ups and back at the user's level after a power press, Redraw drew a new landscape on each alarm wake-up and went back to sleep as soon as it was done, a capped last sleep woke for the timeout at 20:25:35 and Nickel was back at 20:25:38. Holding the power button left the viewer; waking with the power button worked.
- The light button does not wake the Kobo from suspend: `/sys/devices/platform/mxckpd/power/wakeup` is enabled, but the Aura's keypad driver only wakes on the power key (KOReader lists the RTC alarm, the power button and the sleep cover as the wake-up sources). While awake it works, and during an alarm wake-up it also turns the light on.
- Starting in landscape left Nickel's last screen in the 10 columns past the 1014 px the drawing covers (CW is drawn with `-V`). The start now clears the whole screen to white with a fast DU update first (no flash).
- The first frame in landscape was drawn at portrait width (white on the right until it was painted again): the generator was started while Nickel shut down, before `run.sh` knew the screen's size, and painted the default 758x1014. It now starts after `fb_setup`, and `start_generator` writes the view before `serve` runs (this also closes the same race for New and Redraw). Checked on the Kobo: `x 0 1014x758` straight away. The head start during Nickel's shutdown (about 1-2 s) is gone.
- The clock while the Kobo sleeps: `CLOCK_DIM` GRAY6 (about 60 % black) instead of GRAY3.
- The grey clock (power-save) was drawn with DU, which only knows black and white: grey came out white. After a Redraw the clock was missing; when scrolling, the new digits showed as white over the old black ones. A black clock was fine, which is why the first update after the user was active looked right. Grey is now drawn with GL16 (non-flashing, greys), black still with DU. `go_sleep` also draws it with `fbink -w` and waits 1 s before suspending, so the update is done first (first suspected as the cause; it wasn't).
- Battery test: NickelMenu "Shan Shui PwrTst" (commented out in `ShanShui.ini`) runs `run.sh pwrtest`, the viewer with the menu's settings, which appends to `.adds/ShanShui/pwrtest.csv` a `#` line with the settings, then `time,seconds,event,battery,status,light` at the start, on every update and at the end. The Aura only reports whole percent (`capacity`) and the status; its `voltage_now` repeats the percent and `current_now` is a constant.
- Battery (pwrtest.csv, 2026-10-24/25, light off, clock on; whole percent only, so rough):

  | Run | Power-saving | Battery | Per hour |
  |---|---|---|---|
  | 1 h, Redraw every 1 min | Off | 46 -> 42 % | 4 % |
  | 1 h, Redraw every 1 min | On | 39 -> 36 % | 3 % |
  | 4 h, Redraw every 30 min | On | 69 -> 66 % (light 8 until the first sleep) | 0.75 % |
  | 4 h, Scroll every 10 min | On | 58 -> 57 % | about 0.25 % |

  Redraw every minute keeps the Kobo drawing for 20-40 s of each minute, so sleeping saves little there; with longer intervals or Scroll it sleeps nearly all the time.
- Alarm vs. system clock: the alarm was set from the system clock, but the RTC fires it, and the two drift apart by seconds over hours (1 s at the probe, up to 15 s in the 1 h run). Effects: updates late by up to 15 s and some skipped (1 min Redraw); an alarm a few seconds early at 12:00 taken for a power-button wake (bar shown, light back on); and the 4 h timeout at 12:11:10 missed: the alarm came about 2 s early, the timeout wasn't reached yet, and the viewer went back to sleep with an alarm already in the past, until a power press at 12:44. Fixed: `shanshui alarm +SECS` sets the alarm relative to the RTC's own time; the viewer never goes to sleep with less than 6 s to the wake-up time (checked again just before suspending); a wake-up counts as a button only if it comes more than 10 s before the alarm. Checked on the Kobo (4 min run, Scroll every minute, timeout between two updates): woken by the alarm 0-1 s after each minute, and at 13:00:31 for the timeout due at 13:00:30, back in Nickel 4 s later.
- Same log: "power button held 40030 ms: exit". A press as the Kobo went to sleep lost its release; the press that woke it lost its press event, and its release was measured against the old press. `input.sh` now treats a hold over 10 s as a short press.
- `UPDATE`/`TIMEOUT` from the environment that aren't in the list (e.g. 10min) now step to the nearest listed value in the menu; before, the row showed the value without arrows.
- Seen once more (20:12:50, right after a power press brought up the bar on a finished frame): a screenshot with the whole framebuffer black except the bar; the next redraw painted over it and it didn't happen again in the same situation. Same unexplained glitch as after N in version 0.4; whether the panel itself showed black is not known.
- PC (Git Bash, stubbed `fbink`): settings parsing (CRLF, blanks, comments, unknown keys, bad values, `$(...)` and backticks not run), saving, env precedence, update alignment for every interval, menu rows at first/middle/last values and the clock row greying; `input.sh` on crafted events (2500 ms hold, lone release = 0, 300 ms); sleep conditions and the light on light-button / power wake-ups.

## Phase 2: port the generator to C, script block by script block

One C file per JS block, same function names, so the two can be read side by side:

| C file | JS (`index.html`) |
|---|---|
| `prng.c` | `Prng` (lines 1–60): `s = fmod(s*s, m)` in doubles, exactly like JS; `seed()` with `hash()` = base64 of `JSON.stringify(seed)` summed with `128^i` |
| `noise.c` | `Noise` (p5 Perlin, 88–204): lazy 4096-entry table filled on the first `noise()` call |
| `polytools.c` | `midPt`, `triangulate`, `shatter` (206–383) |
| `util.c` | `unNan`, `mapval`, `loopNoise`, `randChoice`, `normRand`, `wtrand`, `randGaussian`, `bezmh` (385–511) |
| `draw.c` | `poly`, `stroke`, `blob`, `div`, `texture` (485–742): they append to a **display list** instead of building SVG strings |
| `tree.c` | `tree01`–`tree08` (743–1726) |
| `mount.c` | `foot`, `mountain`, `flatMount`, `flatDec`, `distMount`, `rock` (1727–2524), `water` |
| `arch.c` | `Arch` and `Man` (2525–3700) |
| `plan.c` | `mountplanner`, `chunkloader` (y-sorted insert), pruning of chunks behind the view (as `render.mjs` does at `x - 3000`) |

Display list: per chunk, one arena with `struct shape { float *pts; int n; gray8 fill; float fill_a; gray8 stroke; float stroke_a; float width; }`. Colours are kept as numbers, not `rgba()` strings, but alpha is rounded like the JS `toFixed` calls. The chunk arena is freed when the chunk is pruned.

JS behaviour that must be copied on purpose (most mismatches will come from these):

- **Evaluation order of `Math.random()`.** JS evaluates arguments and array literals left to right; C doesn't guarantee it. Every expression with two or more `rnd()` calls gets explicit temporaries.
- `MEM.planmtx` is indexed by possibly negative integers, and unset entries are `undefined`: `+= 1` gives `NaN`, and `NaN == 0` is false. Use an offset array with NaN for "unset".
- `Math.round` (rounds .5 towards +∞) differs from C `round`. Copy `toFixed` rounding where a value feeds the output.
- Defaults for `undefined` arguments: an `args` struct per function with "set" flags, or default-filled initialisers.
- Seed: `render.mjs` does **not** run the page's background-texture script, which uses about 66k random numbers. Copy `render.mjs`, not the browser page.

## Phase 3: rasterizer (`raster.c`)

- Canvas 1024×758 8-bit grey, white background. View `x .. x+VW`, `VH = 700`, scale `758/700` (as in `render.mjs`).
- Filled polylines: implicitly closed, nonzero rule, anti-aliased by signed-area coverage accumulation (font-rs style) over the shape's bounding box, then alpha-composited in painter's order.
- Strokes (`stroke-width` > 0): each segment expanded to a quad, plus a join polygon at each vertex, rasterized like fills. Butt caps and miter joins are approximated; the widths are 1–3 px, so it is invisible.
- Grey from RGB by luminance. All colours are grey except a few tints, as in the current `greyscale()` step.
- `shanshui frame --seed S --x X --out file.pgm` renders one frame and prints the generation and raster times.

## Phase 4: plug the generator into `.adds/ShanShui/run.sh`

- `shanshui serve --seed S --step STEP --dir /tmp/shanshui --keep KEEP --fifo /tmp/shanshui.fifo`, started with `nice` after `fb_setup`. The pre-flight runs `shanshui selftest -q` before Nickel is stopped.
- Protocol, kept small:
  - The generator writes `F <n> <path>` lines into the viewer's existing event FIFO (fd 4, the one `input.sh` writes `T`/`P`/`L` to; lines are below `PIPE_BUF`, so writes are atomic).
  - It always renders one frame ahead, then waits for `next` on its own command FIFO.
  - It keeps the last `KEEP` frames in `/tmp/shanshui` (tmpfs, about 0.8 MB each) and deletes older ones.
- `run.sh` changes:
  - `next_frame` shows the frame that's ready and sends `next`. If it isn't ready yet, the `F` event shows it on arrival.
  - Left tap: show `n-1` from `/tmp/shanshui` if it is still kept.
  - Before the first frame: "Painting…" via fbink.
  - `cleanup` and the watchdog stop the generator before Nickel is restarted.
  - The frame-folder code (`FRAME_LIST`, `png_size`) goes away.
- `config.sh`: `SEED` (empty = time-based, so a new landscape each start), `STEP=200`, `KEEP=10`. `MAX_FRAMES=0` means endless.
- FLIP to portrait scales the landscape frames as today. Native portrait frames (a 758×1024 view) can come later as a generator option.

## Phase 5 (later, after it runs)

- Resume: save the PRNG state, noise table, `MEM` bounds, `planmtx` window and position to `.adds/ShanShui/state`; on start, continue the same scroll.
- Speed: NEON, fixed-point coverage. (Drawing only the newly visible strip is done, see "Incremental, live, portrait".)
- Delete the commented-out test entries from `ShanShui.ini`.

## Verification

- **Phase 0:** `Shan Shui` from NickelMenu behaves exactly like `Landscape` (with frames copied to `.adds/ShanShui/frames`). Both apps run independently, and `log.txt` goes to the ShanShui folder.
- **Phase 1:** the `Shan Shui selftest` menu entry prints sane `libm` values and shows the gradient. This proves the ELF loads, VFP, newlib and file I/O work.
- **Phase 2:** `shanshui trace --seed 1 --x 0` on the device (via a `cmd_output` entry, output in the log) prints the first 10 PRNG values, then per chunk: tag, x, y, shape count and point count.
  - Reference: `tools/reference.html`. A Python step embeds the generator scripts from `index.html` the same way `render.mjs` cuts them (up to `<script id="downloader">`). The page prints the same trace, opened in the in-app browser.
  - The PRNG values and the chunk plan must match exactly. Shape counts must match unless a `libm` last-bit difference flips a branch; investigate any mismatch.
- **Phase 3:** `shanshui frame --seed 1 --x 0` on the device, PGM copied off over USB. `reference.html` renders the same viewBox to a 1024×758 PNG via canvas; compare them side by side. The log records the generation and raster times per frame (target: well under `INTERVAL`, 20 s).
- **Phase 4:** a full run with `log`: frames advance every 20 s, previous/next, bar, flip, exit by X and power, Nickel back afterwards. Log the generator's `VmRSS` every 10 frames over a long run to check that memory stays flat.
