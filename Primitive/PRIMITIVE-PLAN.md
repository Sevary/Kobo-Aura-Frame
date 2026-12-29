# Primitive on the Kobo: design

This page describes how the app works now (version 0.1). `README.md` covers installing, testing and the open items.

## Overview

The Kobo redraws a photo with grey triangles, one at a time. The finished picture stays on screen for a while, then the next photo starts. Two programs work together:

- **Viewer** (`.adds/Primitive/run.sh`): stops Nickel, picks the photos, shows the picture with `fbink`, and handles taps, buttons, the menu, the light and sleep.
- **Generator** (`bin/primitive serve`): finds the triangles for one photo and writes them as grey images (PGM).

The method comes from [fogleman/primitive](https://github.com/fogleman/primitive). This version is written in C and uses only triangles and only grey. The parts around the drawing are shared with the Shan Shui app (`../ShanShui`).

## Source files

All files are in `src/primitive/`.

| File | What it does |
|---|---|
| `image.c` | Loads a photo, crops and scales it, and writes PGM files |
| `exif.c` | Reads how a JPEG must be turned to be upright |
| `triangle.c` | Makes random triangles, changes them, and finds the pixels they cover |
| `model.c` | Searches for the best triangle and its grey |
| `render.c` | Draws the triangles smoothly at screen size |
| `main.c` | The commands |
| `stb_image.h` | Decodes the image files (third-party) |
| `sys/` | Start-up code, Linux system calls and linker script |

`tools/build-primitive.sh` builds the program with `arm-none-eabi-gcc` from STM32CubeCLT.

## Choosing photos

- At the start, the viewer lists all readable photos in `images/` with their sizes.
- Portrait mode uses only portrait photos, landscape mode only landscape photos. Square photos count as both.
- `IMAGE_ORDER` sets the order: `Alphabetical` (default, starting at a random photo), `Random` or `Date` (newest first).
- After the last photo, the list starts again. The current place is not saved between runs.
- A photo that can't be read is skipped. If none can be read, the viewer returns to Nickel.

## Finding the triangles

1. The photo fills the whole screen. Edges that don't fit are cropped equally on both sides.
2. The generator scales the photo down to 256 pixels on its longer side (`WORK_SIZE`) and searches at that size.
3. The picture starts as one flat grey: the average grey of the photo.
4. For each triangle, it tries `CANDIDATES` (1000) random ones and improves the best one in small steps. It stops after `AGE` (100) steps in a row without progress.
5. It does this `RUNS` (4) times and keeps the best result. The original uses 16 runs; 4 is faster.
6. The triangle is half transparent (`ALPHA`, 128 of 255) and is drawn at full screen size.

## Viewer and generator

They talk through files in `/tmp/primitive`:

| File | Written by | Content |
|---|---|---|
| `view` | viewer | Screen size, width and height |
| `shown` | viewer | Number of the triangle on screen |
| `dither` | viewer | 1 if dithering is on, otherwise 0 |
| `0000.pgm` | generator | The background |
| `kkkk.pgm` | generator | The whole screen after triangle `kkkk` |
| `kkkk-X-Y.pgm` | generator | Only the area around that triangle, to be placed at X,Y |
| `error` | generator | Why it couldn't draw the photo |

- The generator works one triangle ahead of the screen (`AHEAD`) and deletes older files.
- After each triangle it sends `F` and the number to the viewer through a pipe (`/tmp/primitive.fifo`). In "fast" mode the viewer can then show it at once.
- It stops after the last triangle is shown, when the viewer is gone, or when a file named `stop` appears in the folder.

## Showing the picture

- Each new photo starts with a full flashing refresh, so nothing of the old picture is left.
- Each triangle updates only its own area, without a flash.
- The finished picture gets one more full flashing refresh.
- With dithering on, the picture has 31 grey levels instead of the screen's 16. The extra levels are a fine checkerboard of two neighbouring greys.
- The clock is drawn directly on the picture. It is black on a light picture and white on a dark one.

## Menu, settings, power-saving

A tap anywhere, or a short press of the power button, shows the bar. It has the light control (`-`, level, `+`), the menu and X (exit). It closes after 10 s, the menu after 30 s. Holding the power button for 2 s exits.

The menu has Next (the next photo), Flip (portrait or landscape) and these settings:

| Setting | Menu label | Values | Default |
|---|---|---|---|
| `TRI_TIME` | Draw every | fast 1s 5s 10s 15s 30s 1min 2min 5min 10min 30min | 10s |
| `TRIANGLES` | Triangles | 30 60 120 180 240 300 360 420 | 120 |
| `KEEP_IMAGE` | Keep image | 10min 30min 1h 2h 4h 12h 24h, counted from the last triangle | 4h |
| `DITHER` | Dither | Off On | Off |
| `TIMEOUT` | Timeout | 1h 2h 4h 12h 24h 7d 30d inf: back to Nickel this long after the start | inf |
| `CLOCK` | Show clock | Off On | Off |
| `POWER_SAVE` | Power-Saving | Off On | Off |

- A new number of triangles applies from the next photo. Dithering applies from the next triangle the generator finds. The other settings apply at once.
- Flip is grey when there is no photo for the other orientation.
- The menu saves the settings in `settings.ini`, including the orientation. `config.sh` holds the defaults. A missing or invalid value falls back to `config.sh`.
- Environment variables win over both. This is meant for tests.

### Power-saving

With `POWER_SAVE=On`, the Kobo sleeps between triangles and while a finished picture is kept (suspend to RAM):

1. It waits until the bar is closed, the user has been inactive for `AWAKE_SECONDS` (20), and at least 8 s are left. While drawing, the next triangle must be ready too.
2. It turns off the light and Wi-Fi (`KEEP_WIFI=1` keeps Wi-Fi on), and draws the clock in a weaker grey.
3. It sets the alarm of the real-time clock (RTC) and goes to sleep, for at most 30 minutes at a time (`SLEEP_MAX_S`).
4. Woken by the alarm, it does what is due with the light off and sleeps again.
5. Woken by the power button, it shows the bar and turns the light back to its earlier level.

- With "Draw every" at fast, 1s or 5s, it never sleeps while drawing.
- The clock doesn't wake the Kobo, so the time on screen can be old while it sleeps.
- The light button and taps can't wake the Kobo.
- If the battery is at `BATTERY_LOW` (10 %) or less and not charging, it returns to Nickel instead of sleeping.
- If the Kobo refuses to sleep, the viewer tries again after 10 s.

## Measured on the Kobo

Measured on 2026-10-25 with `RUNS` 4:

- Finding a triangle took 0.28 s while Nickel was running.
- In "fast" mode, a new triangle appeared every 0.45 s.
- 60 triangles in "fast" mode took 22 s to 23 s.
