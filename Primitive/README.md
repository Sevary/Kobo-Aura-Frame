# Primitive on the Kobo Aura

## Goal

A picture frame on a **Kobo Aura, 1st gen (N514)**, after [fogleman/primitive](https://github.com/fogleman/primitive):

1. A photo from `.adds/Primitive/images` is redrawn on screen one grey triangle at a time.
2. When all triangles are drawn, the picture stays for "Keep image", then the next photo starts.
3. A NickelMenu entry starts the viewer. It stops Nickel while it runs and gives the device back on exit.

Everything around the drawing (Nickel, input, the bar and menu, light, battery guard, watchdog, power-saving) comes from the Shan Shui project (`../ShanShui`, below **SSI**); its `README.md` has the device facts and the history behind them. The plan and its decisions are in `PRIMITIVE-PLAN.md`.

## Repository layout

| Path | What it is |
|---|---|
| `.adds/Primitive/run.sh` | The viewer: start, main loop, bar, menu, settings, images, power-saving, cleanup. `run.sh [log]`, `run.sh probe`, `run.sh debug [secs]`, `run.sh stop`. |
| `.adds/Primitive/config.sh` | All settings and their defaults, including the generator's effort (`WORK_SIZE`, `CANDIDATES`, `AGE`, `RUNS`, `ALPHA`). Environment variables override it. |
| `.adds/Primitive/input.sh`, `nickel.sh` | As in SSI, except for the temporary file's name and the list of settings that `nickel.sh` clears. |
| `.adds/Primitive/bin/primitive` | The generator (static ARM, built from `src/primitive`): `selftest`, `info`, `render`, `serve`, `alarm`, `clockbg`, `version`. |
| `.adds/Primitive/bin/fbink`, `fbdepth`, `frontlight`, `lib/libfbink.so.1` | As in SSI: FBInk v1.25.0 and the frontlight helper. |
| `.adds/Primitive/images/` | The photos (git-ignored). JPEG, PNG, BMP, GIF or PGM; portrait and landscape in the same folder. |
| `.adds/nm/Primitive.ini` | NickelMenu entries "Primitive" and "Primitive (log)", plus commented-out test entries. |
| `src/primitive/` | C sources: `image.c` (stb_image, crop, scale), `exif.c` (EXIF orientation), `model.c` (error, best grey, random search and hill climbing), `triangle.c` (random, mutate, scan-convert), `render.c` (anti-aliased triangles at screen size), `main.c` (subcommands), `sys/` (start-up code, system calls, linker script, from SSI), `stb_image.h` (v2.30, vendored). |
| `tools/build-primitive.sh` | Builds `bin/primitive` with STM32CubeCLT's `arm-none-eabi-gcc` (`ARM_GCC_BIN` for another; `KEEP_SYMBOLS=1` unstripped). |
| `tools/kobo-run.py` | Runs the Kobo binary on the PC in the Unicorn emulator (`pip install unicorn`). From SSI; now also handles UTF-8 file names and `kill(pid, 0)`. |
| `tools/test-run.sh` | PC tests for `run.sh`'s functions with stubbed `fbink` and `bin/primitive`: `busybox ash tools/test-run.sh` (or `dash`). STM32CubeCLT ships a BusyBox: `C:\ST\STM32CubeCLT_1.22.0\Make\bin\busybox.exe`. |
| `tools/test-viewer.sh` | A whole viewer session on the PC (Git Bash): the real `run.sh` on a fake Kobo, the real `bin/primitive` in the emulator, generated test images, taps written into the FIFO. Start, triangles, keep, Next, menu settings, Flip, X. A few minutes. |
| `tools/kobo.ps1` | Remote control over Wi-Fi SSH, from SSI: `deploy` (images only with `-Images`), `start`, `stop`, `log`, `shot`, `tap`, `key`. |

## How it works

`run.sh` starts `bin/primitive serve` per image. The generator:

1. Loads the photo upright (EXIF), crops it to the screen's aspect ratio (cover) and scales it to `WORK_SIZE` (256) on its longer side.
2. Writes `/tmp/primitive/0000.pgm`: the screen filled with the photo's mean grey.
3. For each triangle k, searches `RUNS` times: the best of `CANDIDATES` random triangles, improved by hill climbing until `AGE` mutations in a row don't help. The triangle's grey is the best one for opacity `ALPHA`.
4. Draws it anti-aliased at screen size and writes `kkkk.pgm` (the whole screen), then `kkkk-X-Y.pgm` (only the triangle's box, at X,Y). Then it writes `F k` into the viewer's FIFO.
5. Stays `AHEAD` (1) steps ahead of `/tmp/primitive/shown`, deletes older steps, and exits after the last one is shown. If it can't read the photo it writes `/tmp/primitive/error`.

`run.sh` shows the background with one full flashing refresh, then adds each triangle as a partial, non-flashing GL16 update of its box (`fbink -g file=…,x=X,y=Y`). There is no full refresh while an image is drawn (`FLASH_EVERY` is gone). Once the last triangle is in, the finished picture gets one full flashing refresh. Hiding the bar or menu redraws the whole picture, without a flash.

Dithering (menu "Dither: On"): the panel shows 16 greys (0, 17, … 255). With dithering on, the generator writes 31 levels instead (the 16 panel greys and 15 in between). Each pixel goes to the nearest of 31 levels; an odd level is a 2×2 checkerboard of its two neighbouring panel greys. The checkerboard follows screen coordinates, so triangle boxes match the whole picture exactly (checked in the emulator). `run.sh` writes `/tmp/primitive/dither`, and the generator reads it before each step, so a change applies from the next triangle on and the final refresh shows it everywhere. Against the 8-bit picture, viewed at 2×2, the mean error drops from 6.5 to 3.0 grey levels. FBInk's own options don't fit: `-D` is hardware dithering, which needs EPDC v2 (the Aura is Mark 5). `-g …,dither` is an ordered 8×8 pattern, and it isn't known whether that pattern lines up with screen coordinates across separately drawn triangle boxes.

Images: `scan_images` runs `bin/primitive info` over the folder once at the start and keeps `/tmp/primitive.images` (`W H path`). `IMAGE_ORDER` sets the order. Next, the end of "Keep image" and Flip go to the next image of the current orientation in that order, wrapping round:

- `Alphabetical` (default): by name, ignoring case. A run starts at a random image.
- `Random`: shuffled once at each start.
- `Date`: newest file first, by modification time.

## Settings (menu)

| Menu row | Key | Values | Default |
|---|---|---|---|
| Next | | the next image | |
| Flip | `ORIENTATION` | portrait / landscape, with the next image of that orientation; greyed out if there is none | from `ROTATION` |
| Draw every: | `TRI_TIME` | fast 1s 5s 10s 15s 30s 1min 2min 5min 10min 30min | 10s |
| Triangles: | `TRIANGLES` | 30 60 120 180 240 300 360 420 (from the next image on) | 120 |
| Keep image: | `KEEP_IMAGE` | 10min 30min 1h 2h 4h 12h 24h, counted from the last triangle | 4h |
| Dither: | `DITHER` | Off On: 31 grey levels instead of 16 (from the next triangle on) | Off |
| Timeout: | `TIMEOUT` | 1h 2h 4h 12h 24h 7d 30d inf | inf |
| Show clock: | `CLOCK` | Off On | Off |
| Power-Saving: | `POWER_SAVE` | Off On | Off |

`IMAGE_ORDER` is not in the menu. Set it in `config.sh` or `settings.ini`.

`settings.ini` is written on each change and read at the start, as in SSI. For tests, `TRI_TIME` and `KEEP_IMAGE` from the environment may be any `Ns`/`Nmin`/`Nh`.

Power-saving works as in SSI. The Kobo sleeps until the next triangle (only once it is found, and only if at least 8 s are left, so from 10s up), or until the end of "Keep image". It sleeps at most 30 minutes at a time (`SLEEP_MAX_S`), then checks the battery. The clock doesn't wake it, so the time on screen can be old while it sleeps.

## Deploying

1. NickelMenu must be installed (see SSI).
2. Copy `.adds/Primitive/` (with your photos in `images/`) and `.adds/nm/Primitive.ini` to `/mnt/onboard/.adds/` on the Kobo, then eject. Over Wi-Fi: `powershell -File tools/kobo.ps1 deploy -Images`.
3. Shell files must keep LF line endings; `.gitattributes` enforces it.

Photos: at most about 12 MP. A larger JPEG may not fit in memory (the decoder needs several bytes per pixel); it is then skipped and logged.

## State

Tested on the PC (2026-10-25):

- Build without warnings; `selftest` passes in the emulator.
- `info` and EXIF orientations 1, 3, 6 and 8; a broken file is skipped.
- `render`: 240 triangles of a portrait photo at `RUNS` 4: 0.45 s per triangle in the emulator (RMS 0.0367); at `RUNS` 16: 1.55 s (RMS 0.0355). The Kobo was about three times faster than the emulator for SSI, so expect about 0.15 s per triangle there.
- `serve` against a script playing `run.sh`'s part: steps appear one ahead, old ones are deleted, `F k` lines arrive, the last full screen stays, an unreadable image writes `error`.
- `tools/test-run.sh`: 374 checks under BusyBox ash (2026-12-29). On Windows, 2 to 5 of them fail if the temporary folder's path contains backslashes; this is a limit of the test, not of the viewer.
- `tools/test-viewer.sh`: the whole session passes. A random portrait image to start, 30 triangles at "fast", 15 s kept, the next image, then Next from the menu. Alphabetical order wrapped round (b → C → d). "Draw every" went fast → 1s and "Triangles" 30 → 60 from the menu. Flip went to landscape (`-V` path, 1014×758) and wrapped to the first landscape image. X exited and Nickel was "restarted". All 33 triangles as boxes without a flash; exactly 5 flashes: 4 image backgrounds (start, after the keep, Next, Flip) and the one finished picture. Dither switched on from the menu reached the generator. Nothing left in `/tmp`.

On the Kobo (2026-10-25, over SSH, started with `run.sh log`):

- Deployed with `kobo.ps1 deploy -Images` (24 images: 12 portrait, 13 landscape; one square counts as both). `selftest` passes.
- `render` with Nickel running: 0.28 s per triangle, identical results to the emulator.
- Start: Nickel gone after 0.75 s, the background on screen 1 s later, then a triangle every 10 s.
- The framebuffer equals the generator's whole-screen frame pixel for pixel, in portrait and in landscape CW (`-V`): the triangle boxes land exactly.
- Menu by taps (`kobo.ps1 tap`): "Draw every" 10s → 5s → 1s → fast, Flip to a landscape image, Next to the following image; `settings.ini` written. `run.sh stop` brought Nickel back after 4 s.
- "Fast": 0.85 s per triangle at first. The generator checked `shown` only every 0.5 s; now every 0.1 s, which gives 0.45 s.
- Some of the old screen showed through: the start only cleared to white with DU, and the background covered only the view (FB_W × FB_H). Every new image (start, Next, Flip, the end of "Keep image") now shows its background with `fbink -c -f` (the whole screen cleared, one full flashing refresh). Checked: the 10 hidden columns in CW are white now.
- After the viewer exits, Nickel restarts Wi-Fi and the Kobo gets a new DHCP address; `kobo.ps1 ping` finds it again after about a minute.

Dithering and the final refresh, on the Kobo (2026-10-25, 02:03, portrait, "fast", 60 triangles):

- Deployed with `kobo.ps1 deploy` (the photos were already there; `settings.ini` kept).
- Mucha_1 drawn to the end in 22 s ("image done, keeping it for 4h"); the finished picture's full flashing refresh is on that path (a screenshot can't show a flash).
- Menu by taps: "Dither" Off → On; `/tmp/primitive/dither` became 1 and `settings.ini` got `DITHER=On`. Next started Mucha_2 with "dither On", drawn in 23 s.
- The framebuffer then equalled the generator's dithered final frame exactly (0 of 768,612 pixels differ). It held only panel greys (multiples of 17), and about half of the sampled pixels sat in checkerboard areas.

## Open items

1. Power-saving on the device: sleeping between triangles at 30s and during "Keep image".
2. The end of "Keep image" and the next image on the device (tested on the PC only).
3. Look at the dithered pictures on the panel itself: whether the checkerboard reads as an even in-between grey.

## Gotchas (from SSI, still true)

- In CW, FBInk reports a bogus view origin; `fb_setup` then draws with `-V` and the layout keeps to the 1014 visible pixels.
- `fbink` takes a text starting with `-` for options: put `--` before it.
- BusyBox `read -t` returns 1 on timeout.
- Never SIGKILL Nickel, never start it without `/mnt/onboard`, never from a shell that ignores signals.
- Git Bash rewrites arguments that start with `/`: run `kobo-run.py` with `MSYS_NO_PATHCONV=1` or with Windows paths.
- BusyBox for Windows can't rename over an existing file, so `tools/test-run.sh` replaces `mv`; the Kobo's `mv -f` is atomic.
