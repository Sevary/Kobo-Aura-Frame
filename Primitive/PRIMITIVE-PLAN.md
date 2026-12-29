# Plan: Primitive picture frame for the Kobo Aura (`.adds/Primitive`)

## Context

fogleman/primitive rebuilds a photo from geometric shapes, one at a time. Each new shape is the one that brings the picture closest to the photo. On the Kobo Aura this becomes a slow picture frame:

- A photo from `.adds/Primitive/images` is redrawn on screen one grey triangle at a time.
- When the triangles are done, the finished picture stays on screen for a while.
- Then the next photo starts.

The Kobo Aura Shan Shui project (`../ShanShui`, below **SSI**) already solves everything around the drawing, and we reuse it:

- stopping and restarting Nickel
- input, the two-row bar, the menu and `settings.ini`
- frontlight, battery guard, watchdog
- power-saving (suspend to RAM with an RTC alarm)
- the ARM toolchain (STM32CubeCLT `arm-none-eabi-gcc`) and the Unicorn emulator

Only the picture source changes. SSI's `bin/shanshui serve` generator is replaced by a new `bin/primitive serve`. As in SSI, `fbink` draws everything on screen.

Repo today: `.adds/Primitive/bin/{fbink,fbdepth,frontlight}`, `lib/libfbink.so.1`, `images/PUT_IMAGES_HERE`. `.gitignore` already ignores `*.jpg`, `*.png`, `*.pgm`, `settings.ini` and `log.txt`.

Decisions:

- **Shapes:** triangles only.
- **Colour:** grey only.
- **Opacity menu option:** removed.
- **Next button:** "New" becomes "Next".
- **Orientation:** portrait mode uses only portrait images, landscape mode only landscape images. A square image counts as both.
- **"Keep image for":** counted *after the last triangle is drawn*.
- **Image order** (the default; `IMAGE_ORDER` was added later, see `README.md`)**:** each start begins at a random image, then continues alphabetically, wrapping round. Nothing is remembered between runs.
- **Placement:** fill the screen and crop the edges equally, so there are no borders.

## 1. Scaffold (copy from SSI)

- Copy `.adds/ShanShui/{run.sh,config.sh,input.sh,nickel.sh}` to `.adds/Primitive/` and rename:
  - `BASE=/mnt/onboard/.adds/Primitive`
  - `/tmp/shanshui*` → `/tmp/primitive*` (`FIFO`, `PIDFILE`, `CLEANUP_MARK`, `DONE_MARK`, `GEN_DIR`; `TMP` in `input.sh`)
  - "Shan Shui" → "Primitive" in the texts the user sees
  - `nickel.sh` and `input.sh` otherwise stay unchanged.
- Copy `src/shanshui/sys/{start.S,syscalls.c,kobo.ld,kobo.h}` to `src/primitive/sys/`.
- Copy `tools/kobo-run.py` (the Unicorn emulator) and `tools/kobo.ps1` (add `Primitive` to `-App` and make it the default).
- Add `tools/build-primitive.sh`. Base it on `tools/build-shanshui.sh`, with the same flags but without the `-fno-builtin-*` and `-ffp-contract=off` bit-exactness flags.
- Add `.adds/nm/Primitive.ini` with these entries:
  - `Primitive`
  - `Primitive (log)`
  - commented-out test entries: `Primitive selftest` and `Primitive test render`, which renders one image with Nickel still running and shows it.
- `.gitattributes`: add `*.sh text eol=lf` and `.adds/nm/*.ini text eol=lf`, as in SSI.

## 2. The C program `bin/primitive` (`src/primitive/`)

| File | Contents |
|---|---|
| `stb_image.h` | Vendored, public domain. Reads JPEG (baseline and progressive), PNG, BMP, GIF and PGM. It is called with `req_comp = 1`, so it returns luminance directly. |
| `exif.c` | Reads the Orientation tag (0x0112) from a JPEG's APP1 segment, so that phone photos taken upright come out upright. About 60 lines. |
| `image.c` | Loads the image, then rotates it by its EXIF orientation. It crops the image to the screen's aspect ratio (cover, centred). It box-filters the result down to the **target** the optimiser works on (longest side `--size`, default 256). The screen picture is drawn from the triangles alone (see `render.c`), so no full-resolution copy is kept. |
| `model.c`, `triangle.c` (as built: `core.c` and `optimize.c` went into `model.c`) | A grey-only port of primitive's core: <br>• `Model`: target, current and score (RMS). <br>• `Triangle`: random, mutate, and `Valid` (every angle > 15°), rasterised to scanlines. <br>• `computeColor`: the best grey for alpha `--alpha`, default 128 as in primitive. <br>• `differencePartial`: changes the score only on the triangle's scanlines. <br>• `BestRandomState(n)`, then `HillClimb(age)`, best of `m` runs. <br>A single channel makes it about 4× cheaper than primitive's RGBA. The PRNG is xorshift, seeded from the time or `--seed`. |
| `render.c` | The screen canvas at full resolution, 8-bit, in the size from `DIR/view` (758×1014 or 1014×758). It is filled with the background (the target's mean grey). Each chosen triangle is scaled up and drawn anti-aliased with alpha. The fill is the signed-area coverage method from SSI `src/shanshui/raster.c` (`acc_line`, `acc_begin`, `acc_composite`), reduced to one triangle. It writes PGM (P5), which `fbink` shows. |
| `main.c` | The subcommands below, plus `alarm` (copied from SSI `main.c` `alarm_cmd`) and `version`. |

Subcommands:

- **`primitive selftest [-q]`**
  - Checks malloc (32 MB), writing and reading back a PGM, and timing.
  - `-q` is the pre-flight check `run.sh` runs before Nickel is stopped.
- **`primitive info FILE...`**
  - Prints one line `W H FILE` per image, after EXIF rotation. It reads only the headers (`stbi_info` and EXIF), so it is fast for a whole folder.
  - Unreadable files go to stderr and are skipped.
- **`primitive serve --image F --dir D --count N --pid P [--size 256 --candidates 1000 --age 100 --runs R --alpha 128 --seed S]`** is the generator behind `run.sh`:
  - Step 0 (the background): it writes `D/0000.pgm`, the full screen.
  - Step k: it writes `D/kkkk.pgm` (the full screen after k triangles) and `D/kkkk-X-Y.pgm` (only the triangle's bounding box plus 1 px, placed at X,Y). Both are written to a temporary file first, then renamed.
  - It paces itself by `D/shown`, which `run.sh` writes. It computes until it is `--ahead` (default 1) steps beyond `shown`, or until it reaches N. It then waits, checking every 0.5 s (as built: 0.1 s, see Status).
  - It deletes the files of steps before `shown`, so at most about 3 full frames (2.3 MB) are in tmpfs.
  - After each step it writes `F k` into the viewer's event FIFO (`/tmp/primitive.fifo`, opened `O_WRONLY|O_NONBLOCK` for each line, at most `PIPE_BUF` bytes). This wakes `run.sh` at once, which the "fast" setting needs.
  - It exits when the `--pid` process is gone, when `D/stop` appears, or once step N is written and `shown` has reached N.
- **`primitive render --image F --count N --out file.pgm [--width W --height H ...]`**
  - Runs the whole picture without pacing and prints the time per triangle.
  - For the emulator and the NickelMenu test entry.

Speed knobs go in `config.sh`: `WORK_SIZE`, `CANDIDATES`, `AGE`, `RUNS`. Primitive uses 1000 / 100 / 16. Measure in the emulator and on the Kobo, then set `RUNS` so that "fast" takes about 1 s per triangle; first guess 4.

Memory: a large JPEG is decoded at full size, and Nickel is stopped, so about 77 MB is free. If an image fails to decode, it is logged and skipped. Images above about 12 MP should be scaled down before they are copied to the Kobo; the README says so.

## 3. `run.sh` changes (based on SSI `.adds/ShanShui/run.sh`)

**Settings** (`SETTINGS`, `*_VALUES`, `check_settings`, `apply_setting`, `config.sh` defaults):

| Key | Menu label | Values | Default |
|---|---|---|---|
| `TRI_TIME` | `Draw every:` | fast 1s 5s 10s 15s 30s 1min 2min 5min 10min 30min | 10s |
| `TRIANGLES` | `Triangles:` | 30 60 120 180 240 300 360 420 (300-420 added 2026-10-25) | 120 |
| `DITHER` (added 2026-10-25) | `Dither:` | Off On: 31 grey levels, the odd ones as a checkerboard of the panel's 16 | Off |
| `KEEP_IMAGE` | `Keep image:` | 10min 30min 1h 2h 4h 12h 24h (10min and 30min added later) | 4h |
| `TIMEOUT` | `Timeout:` | 1h 2h 4h 12h 24h 7d 30d inf (unchanged) | inf (picture frame) |
| `CLOCK` | `Show clock:` | Off On (unchanged) | Off |
| `POWER_SAVE` | `Power-Saving:` | Off On (unchanged) | Off |
| `ORIENTATION` | (Flip) | Portrait Landscape (unchanged) | from `ROTATION` |

Notes on the settings:

- **Labels:** `Draw every:` is the menu label for "time per triangle". It is short because portrait has only 23 menu columns, and the label must fit in 11 characters next to the field `< 10min >`.
- **Removed:** `UPDATE`, `ANIMATION`, `OPACITY` (with `write_look` / `repaint_look`) and `INK`. The `pwrtest` mode (`pwr_record`, `pwrtest.csv`) goes too.
- **Durations:** `to_seconds` and `is_duration` learn the `Ns` form. `fast` counts as 0 s.
- **Changes while drawing:**
  - A new `TRIANGLES` value applies to the next image.
  - A new `TRI_TIME` value applies at once (`next_update_at`).
  - A new `KEEP_IMAGE` value also re-times a keep phase that is already running.

**Menu** (`MENU_ITEMS`): `next flip TRI_TIME TRIANGLES KEEP_IMAGE TIMEOUT CLOCK POWER_SAVE`.

- 8 rows, the same height as SSI's menu.
- "Flip" is greyed out, like the clock row in SSI, when there is no image for the other orientation.

**Images** (new functions replacing `start_generator`'s seed handling, `new_seed`, positions and history):

- **`scan_images`:**
  - Runs once at the start (USB copying is impossible while the viewer runs anyway).
  - Lists `$BASE/images/*.{jpg,jpeg,png,bmp,gif,pgm}` (any case), sorted by name.
  - Runs `bin/primitive info` on them and writes `/tmp/primitive.images` with lines `W H name`.
- **`pick_image`:**
  - The first time in a run: a random image of the current orientation (awk `srand()` seeded from the time, over the matching lines).
  - After that: the first image whose name sorts after `CUR_IMAGE` (the one on screen) and matches the orientation (awk string comparison), wrapping round to the first.
  - `CUR_IMAGE` lives only in `run.sh`; nothing is written to `settings.ini`. After Flip, the next image is the first of the new orientation that sorts after `CUR_IMAGE`.
- **`start_image`:**
  - Stops the old generator, clears the screen with a flash (GC16), writes `view`, and starts `primitive serve` with `--count $TRIANGLES` (at `nice $GEN_NICE`).
  - Sets `K=0`, `PHASE=draw`, and shows `0000.pgm` once it exists.
- **`next_triangle`:**
  - If `kkkk-X-Y.pgm` exists, draws only that crop: `fbink $FBV -q -W GL16 -g file=…,x=X,y=Y`. This keeps the e-ink update small and doesn't flash.
  - Then writes `shown`, runs `draw_clock` and deletes the crop.
  - If the crop isn't ready yet, sets `WAITING` and tries again on the next loop or `F` event, as `next_frame` does in SSI.
  - ~~Every `FLASH_EVERY` (default 40) triangles, and always after the last one, it shows the full `kkkk.pgm` with GC16 and a flash, against ghosting.~~ Changed 2026-10-25: no full refresh while an image is drawn. Every triangle is only a partial update of its box. The flashes are the background at the start and one full refresh of the finished picture after the last triangle.
- **`CUR`** is the full `kkkk.pgm` of the step on screen. `hide_bar` and `close_menu` redraw it, as before.

**Main loop:**

- **Drawing phase:**
  - `fast`: shows the next triangle as soon as it is ready. The `F` event wakes `read -t 1` at once.
  - Any other speed: on the clock, `next_update_at`, aligned to midnight as in SSI.
  - While the bar or menu is open, no triangle is shown (as in SSI); the next one comes as soon as it closes.
- **Keep phase:** after triangle N, `PHASE=keep` and `KEEP_UNTIL = now + KEEP_IMAGE`. After that time, `start_image` runs with the next image.
- **Next** (menu): `pick_image` and `start_image`, whatever the phase.
- **Flip:**
  - As in SSI: rotation, `fb_setup`, input watchers restarted, `ORIENTATION` saved.
  - Then the next image *of the new orientation*. Flip doesn't run when there is none.
- **Taps:**
  - SSI's left/right quarters (previous/next frame, holds) are dropped.
  - A tap anywhere outside the bar shows or hides the bar.
  - `D` events are ignored.
  - Bar, light, `X`, the power button (short press: bar; held: exit), battery guard, timeout, clock and watchdog stay as they are.
- **Pre-flight**, before Nickel is stopped:
  - `bin/primitive selftest -q`
  - `scan_images`
  - If there is no image for the starting orientation, show "Primitive: no portrait images in .adds/Primitive/images" and exit, as the battery-low message does.

**Power-saving** (SSI `can_sleep`, `go_sleep`, `suspend_until`, `wake_active`, unchanged apart from these):

- **`can_sleep`** requires everything SSI requires (`POWER_SAVE=On`, not `busy`, `AWAKE_UNTIL` passed, no refused suspend in the last 10 s). In addition:
  - **Drawing phase:** the speed isn't `fast`, the next crop is ready (the counterpart of SSI's "next Scroll frame painted") and `NEXT_AT - NOW >= 5`.
  - **Keep phase:** `KEEP_UNTIL - NOW >= 5`.
- **`go_sleep`:** the alarm is set to `NEXT_AT` (drawing) or `KEEP_UNTIL` (keep), capped at the timeout and at 65000 s. A 24 h keep therefore wakes once after about 18 h and sleeps again.
- **Alarm wake-up:** draws the triangle with the light off and the clock grey, then sleeps again once the generator has the next one.
- **Power-button wake-up:** shows the bar and stays awake for `AWAKE_SECONDS`, as in SSI.
- **`busy`** = bar or menu open, or `WAITING`.
- **Generator while asleep:** it is frozen with everything else and carries on after the wake-up.
- **Batteries:** at 1s and 5s the device never sleeps while drawing (less than 5 s left). From 10s up it sleeps between triangles.

## 4. Documentation

- **`PRIMITIVE-PLAN.md`** in the repo: this plan, updated with results as phases finish (like `SHANSHUI-PLAN.md`).
- **`README.md`:**
  - layout, deploy steps and device facts (copied from SSI's where they still apply)
  - the gotchas that still apply: `-V` in CW, `--` before texts that start with `-`, `read -t`, never SIGKILL Nickel, LF line endings
  - image hints: JPEG or PNG, at most about 12 MP; portrait and landscape images go in the same folder

## Order of work

Everything is tested in the emulator (and with the PC shell tests) first. Nothing goes on the Kobo until the emulator gate in step 6 has passed.

1. Scaffold (section 1). Build a `primitive version` binary and run it in the emulator.
2. `image.c`, `exif.c`, `info`, `render.c`, and `render` with random triangles. Check the PGM output from the emulator on the PC.
3. Optimiser (model, triangle, core, optimize). Check `render` in the emulator: the picture is recognisable after 120 triangles, and note the time per triangle.
4. `serve`, including the protocol, the FIFO and the pacing. Test it in the emulator with a small PC script that plays `run.sh`'s part (writes `shown`, reads the `F k` lines).
5. `run.sh`, `config.sh` and `Primitive.ini`, power-saving included. Test them with the PC shell tests (stubbed `fbink`, `fbdepth`, `frontlight`, suspend files).
6. **Emulator gate:** all emulator and PC shell checks under Verification pass.
7. Deploy to the Kobo and run the device checks.
8. Documentation.

## Verification

- **Build:** `bash tools/build-primitive.sh`, which must have no warnings.
- **Emulator** (`python tools/kobo-run.py --root <scratch> .adds/Primitive/bin/primitive …`):
  - `info` on portrait, landscape and EXIF-rotated JPEGs, a PNG, and a broken file.
  - `render --count 120` on test photos, compared with the original side by side (Pillow). Record ms per triangle at the chosen `RUNS`.
  - `serve` with a stub `shown` file: files appear `--ahead` steps beyond it, old ones are deleted, and `F k` lines arrive in a FIFO file.
- **PC shell tests** (Git Bash with a stubbed `fbink`, as SSI did):
  - Settings parsing: the new keys, the `s` durations, `fast`.
  - `pick_image`: a random first pick (different over several runs), then alphabetical order with wrapping, the orientation filter, file names with spaces, an empty orientation.
  - Menu rows at 23 and 31 columns: every label and value fits.
  - Keep and timeout arithmetic, and `can_sleep` in both phases.
- **On the Kobo** (deploy with `kobo.ps1 deploy -App Primitive` or over USB; log with `run.sh log`):
  - Start from NickelMenu. The background, then triangles at the set speed. With `fast`, check the speed.
  - The crop updates land in the right place in portrait and in landscape CW (`-V`), and the clock stays on top.
  - Bar, light, menu: every setting changes, and `settings.ini` is read back after a restart. A restart begins at a random image; Next goes to the following image in alphabetical order.
  - Flip changes the orientation and the image. It is greyed out when there is no image for the other orientation.
  - The keep phase ends and the next image starts (test with `KEEP_IMAGE`/`TRI_TIME` from the environment, e.g. `KEEP_IMAGE=2min`).
  - Power-saving at 30s: it sleeps between triangles and wakes by alarm with the light off; the power button wakes it and shows the bar; it sleeps in the keep phase.
  - Exit with X and with a held power button: Nickel is back within about 5 s.
## Status (2026-10-25)

All steps are done. `README.md` describes the current behaviour. As built:

- `src/primitive/`: `main.c`, `image.c`, `exif.c`, `model.c` (with what was planned as `core.c` and `optimize.c`), `triangle.c`, `render.c`, `stb_image.h` v2.30, `sys/` from SSI. Built with `tools/build-primitive.sh` without warnings.
- `render`, 240 triangles of a portrait photo in the emulator: 0.45 s per triangle at `RUNS` 4 (RMS 0.0367), 1.55 s at 16 (RMS 0.0355). `RUNS` stays 4.
- `serve` writes `error` when it can't read the image; `run.sh` then goes on to the next one, and returns to Nickel if no image of the orientation can be read. It also treats a generator that died while drawing as a failed image (`gen_alive` reads `/proc/PID/stat`: the shell doesn't reap it).
- With power-saving, the clock doesn't wake the Kobo; it is updated when the Kobo wakes for something else. It is no longer greyed out in the menu.
- The Kobo sleeps only if at least 8 s are left, and at most 30 minutes at a time (`SLEEP_MAX_S`), to check the battery.
- Taps outside the bar only show or hide it; SSI's left/right quarters and holds are gone.
- Tests: `tools/test-run.sh` (BusyBox ash) and `tools/test-viewer.sh` (a whole session on a fake Kobo with the generator in the emulator) pass. See `README.md`.

On the Kobo (2026-10-25): deployed and running. Triangle boxes match the whole-screen frames pixel for pixel in portrait and landscape; menu, Next, Flip and the settings work by taps. Changed after the first run: the generator polls `shown` every 0.1 s instead of 0.5 s ("fast" 0.85 → 0.45 s per triangle), and every new image's background is drawn with a full flashing refresh of the whole screen (`fbink -c -f`), because parts of the old screen showed through. Details in `README.md`.
