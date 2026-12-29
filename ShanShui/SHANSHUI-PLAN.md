# Shan Shui on the Kobo: design

This page describes how the app works now (version 0.5) and what is still planned. `README.md` covers installing, device facts and known problems.

## Overview

The Kobo paints the landscape itself. Two programs work together:

- **Viewer** (`.adds/ShanShui/run.sh`): stops Nickel, shows the frames with `fbink`, and handles taps, buttons, the menu, the light and sleep.
- **Generator** (`bin/shanshui serve`): creates the landscape and paints the frames as grey images (PGM).

The generator is a C port of LingDong's *Shan Shui Infinite*. For the same seed it makes the same landscape as the original in a browser. The one known difference is the angle of a hidden "Pizza Hut" text, which is never drawn.

## Source files

All files are in `src/shanshui/`. Function names follow the original JavaScript.

| File | What it does |
|---|---|
| `prng.c`, `noise.c` | Random numbers and Perlin noise |
| `js.c` | The JavaScript behaviour that the port relies on, such as number formatting |
| `shapes.c` | Polygon helpers and the drawing primitives: stroke, blob, div, texture |
| `tree.c`, `mount.c`, `arch.c` | Trees; mountains, rocks and water; buildings, boats and people |
| `plan.c` | Decides what goes where, and loads and drops chunks (pieces of landscape) |
| `raster.c` | Draws anti-aliased polygons in grey |
| `painter.c` | Paints frames, redrawing only what is new |
| `selftest.c` | Checks that the program works on this Kobo |
| `main.c` | The commands |
| `sys/` | Start-up code, Linux system calls and linker script |

Rules for changing the port:

- C doesn't fix the order in which function arguments are evaluated. Give each random draw its own statement, in the JavaScript order.
- Keep the compiler flags in `tools/build-shanshui.sh`. They keep the results the same as in JavaScript.

## Build

`tools/build-shanshui.sh` builds a static Linux ARM program with `arm-none-eabi-gcc` from STM32CubeCLT. That toolchain is made for devices without an operating system, so `sys/` adds what Linux needs.

## Viewer and generator

They talk through files in `/tmp/shanshui`:

| File | Written by | Content |
|---|---|---|
| `view` | viewer | Screen size, width and height |
| `look` | viewer | Opacity factor of the ink |
| `frames` | viewer | The positions it wants, most urgent first |
| `XXXXXXX-WxH.pgm` | generator | A finished frame at landscape position `XXXXXXX` |
| `live.pgm`, `live.seq` | generator | The drawing so far, and its version number |

- The generator paints the first missing position in `frames` and deletes frames that are no longer listed. When nothing is missing, it checks again every 0.2 s.
- A new size or opacity makes it delete all its frames and paint again.
- It stops when the viewer is gone or when a file named `stop` appears in the folder.

## Painting

- The landscape is 700 units high and fills the screen height. In portrait the view is 523 units wide, in landscape 936.
- The canvas is wider than the screen by `MARGIN` (20 %) on each side. For the next frame the generator shifts it and draws only the new columns.
- A complete drawing is shown while it grows. This happens at the start, after New, Flip or an opacity change, and on each Redraw update.
- `INK` (25) sets how dark the ink is: 0 is black, 100 is the browser's grey. The menu's Opacity makes each stroke stronger, by a factor of 1.0 to 2.0.

## Moving through the landscape

- Each timer update or tap on the right quarter moves the view by `STEP` (10 units).
- A finger resting on the right quarter moves it by `HOLD_STEP` (100 units) per second.
- A tap or a resting finger on the left quarter goes back through the last `KEEP` (6) frames.
- One frame is painted ahead (`AHEAD`).
- Every `FLASH_EVERY` (10) frames, a full flashing refresh removes ghosting. Holding never flashes.

## Menu, settings, power-saving

A tap in the middle of the screen, or a short press of the power button, shows the bar. It has the light control (`-`, level, `+`), the menu and X (exit). It closes after 10 s, the menu after 30 s. Holding the power button for 2 s exits.

The menu has New (a new landscape), Flip (portrait or landscape) and these settings:

| Setting | Values | Default |
|---|---|---|
| `UPDATE` | 1min 2min 5min 10min 15min 30min 1h 8h 12h 24h, on the clock (15min: 13:00, 13:15 ...) | 1min |
| `TIMEOUT` | 1h 2h 4h 12h 24h 7d 30d inf: back to Nickel this long after the start | 24h |
| `ANIMATION` | Scroll (move by `STEP`) or Redraw (a new landscape on each update) | Scroll |
| `OPACITY` | 0 10 20 ... 100 | 20 |
| `CLOCK` | Off On: the time at the top left while the bar is hidden | Off |
| `POWER_SAVE` | Off On | Off |

- The menu saves the settings in `settings.ini`, including the orientation. `config.sh` holds the defaults. A missing or invalid value falls back to `config.sh`.
- Environment variables win over both. This is meant for tests.
- The clock is not drawn while a landscape is being drawn.
- With power-saving on, the clock works only with `UPDATE` 1min, 5min, 10min, 15min, 30min or 1h. Otherwise its menu row is grey.

### Power-saving

With `POWER_SAVE=On`, the Kobo sleeps between updates (suspend to RAM):

1. It waits until nothing is being shown or drawn, the user has been inactive for `AWAKE_SECONDS` (20), and at least 6 s are left. With Scroll, the next frame must be ready too.
2. It turns off the light and Wi-Fi (`KEEP_WIFI=1` keeps Wi-Fi on), and draws the clock in grey.
3. It sets the alarm of the real-time clock (RTC) for the next update or the timeout, at most 65,000 s ahead, and goes to sleep.
4. Woken by the alarm, it shows the update with the light off and sleeps again.
5. Woken by the power button, it shows the bar and turns the light back to its earlier level.

- The light button and taps can't wake the Kobo.
- If the Kobo refuses to sleep, the viewer tries again after 10 s.
- The alarm is set relative to the RTC's own time, because the RTC and the system clock drift apart.
- The battery is checked every 60 s, but only while the Kobo is awake.

## Measured on the Kobo

Speed (2026-10-23):

- The first frame took 20 s for a light landscape and 50 s for a dense one.
- Later frames took 0.1 s to 0.6 s.

Battery (2026-10-24 and 2026-10-25, light off, clock on). The Kobo reports whole percent only, so these values are rough:

| Run | Power-saving | Battery use per hour |
|---|---|---|
| Redraw every 1 min | Off | 4 % |
| Redraw every 1 min | On | 3 % |
| Redraw every 30 min | On | 0.75 % |
| Scroll every 10 min | On | about 0.25 % |

To measure again, enable the "Shan Shui PwrTst" entry in `.adds/nm/ShanShui.ini`. It writes the battery level to `pwrtest.csv` on every update.

## Planned

- Resume: continue the same landscape at the same place after a restart.
- Speed: try the processor's NEON instructions and whole-number arithmetic for drawing.
