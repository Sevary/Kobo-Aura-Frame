# Primitive viewer settings. Sourced by run.sh. Environment variables win over these defaults.

# The menu's settings. settings.ini in this folder (written by the menu) overrides them; a key missing there, or a
# value that isn't one of the allowed ones, keeps the value from here.
: "${TRI_TIME:=10s}"       # fast 1s 5s 10s 15s 30s 1min 2min 5min 10min 30min: time per triangle, on the clock
                           # (fast: each one as soon as it is found)
: "${TRIANGLES:=120}"      # 30 60 120 180 240 300 360 420: triangles per image (a change applies to the next image)
: "${KEEP_IMAGE:=4h}"      # 10min 30min 1h 2h 4h 12h 24h: how long a finished image stays before the next one starts
: "${DITHER:=Off}"         # Off On: 31 grey levels instead of the panel's 16, the odd ones as a fine checkerboard of
                           # their two neighbours (applies from the next triangle on; the final refresh shows it all)
: "${TIMEOUT:=inf}"        # 1h 2h 4h 12h 24h 7d 30d inf: back to Nickel this long after the start
: "${CLOCK:=Off}"          # Off On: the time at the top left while the bar is hidden (dark or light, by the picture)
: "${POWER_SAVE:=Off}"     # Off On: sleep between triangles and while an image is kept (see below)
: "${IMAGE_ORDER:=Alphabetical}"  # Alphabetical Random Date: the order of the images (see below; not in the menu)
# ORIENTATION (Portrait Landscape) is kept in settings.ini by Flip; without it, ROTATION below decides.

# Images: images/ in this folder, JPEG, PNG, BMP, GIF or PGM. Portrait mode shows only portrait images (taller than
# wide), landscape mode only landscape ones; square ones in both. Next and the end of KEEP_IMAGE go on to the next
# image in the order of IMAGE_ORDER, wrapping round at the end:
#   Alphabetical  by file name, ignoring case; each start begins at a random image
#   Random        shuffled once at each start, so no image comes twice before all have been shown
#   Date          newest file first (the file's modification time; the date a photo was taken is not read)

# Drawing: each new image starts with one full flashing refresh (its background); its triangles are then only added
# as partial updates of their boxes, and the finished picture gets one more full flashing refresh.
: "${BAR_SECONDS:=10}"     # how long the control bar stays after a tap

# Generator (bin/primitive serve): how hard it searches for each triangle (fogleman/primitive's -r, n, age, m, -a).
: "${WORK_SIZE:=256}"      # the photo is matched at this size (longer side, pixels); the screen is drawn sharp
: "${CANDIDATES:=1000}"    # random triangles per run; the best one is improved by hill climbing
: "${AGE:=100}"            # a hill climb stops after this many mutations in a row that didn't help
: "${RUNS:=4}"             # independent runs per triangle, the best one wins (primitive uses 16; 4 is about 4x faster)
: "${ALPHA:=128}"          # the triangles' opacity, 32-255
: "${AHEAD:=1}"            # triangles found ahead of the one on screen
: "${GEN_NICE:=10}"        # the generator's priority (nice), so taps and the bar stay responsive

# Screen. ROTATION is a canonical fbdepth rotation: UR (portrait), CW, UD or CCW. If a landscape rotation shows the
# picture upside down, use the other one. FLIP switches between UR and the landscape rotation (CW if ROTATION is a
# portrait one).
: "${ROTATION:=UR}"
: "${DEPTH:=8}"            # framebuffer bit depth while the viewer runs (restored on exit)

# Control bar, two rows. Info row: time and battery, fbink font scale INFO_SIZE (3 -> 24 px high).
# Controls row: fbink font scale BAR_SIZE. One cell is 8 px * BAR_SIZE wide (8 -> 64 px). It needs 11 cells
# ("- 47+  M  X", with gaps between the light, M and X); BAR_SIZE is lowered if the screen is too narrow for that.
: "${INFO_SIZE:=3}"
: "${BAR_SIZE:=8}"
# Menu (the bar's M cell): fbink font scale MENU_SIZE (4 -> 32 px; an item is two lines high), closed this many
# seconds after the last tap on it.
: "${MENU_SIZE:=4}"
: "${MENU_SECONDS:=30}"
: "${LIGHT_STEP:=10}"      # how much the - and + cells change the frontlight (0-100)

# Power-saving (POWER_SAVE=On): the Kobo sleeps (suspend to RAM) until the next triangle or the end of KEEP_IMAGE,
# woken by the RTC alarm or the power button (not by the light button or taps: the Aura's keypad driver only wakes on
# the power key; the light button works while it is awake and then also turns the light on). The clock doesn't wake it:
# while it sleeps, the clock is updated only with the triangles (or the next image). Woken by the power button it stays
# awake AWAKE_SECONDS after the last of: a tap or button, the bar or menu closing; woken by the alarm it sleeps again
# once the triangle is on screen, with the light off. TRI_TIME fast never sleeps while drawing, 1s and 5s don't either
# (too short).
: "${AWAKE_SECONDS:=20}"
: "${POWER_HOLD_MS:=2000}" # holding the power button this long leaves the viewer; a short press shows the bar
# The clock is the time right on the picture (no box); its colour comes from the mean grey of the picture behind it
# (one of the 16 levels; while an image is drawn, of its background, measured once at the start). Awake: black on a
# light picture and white on a dark one. While the Kobo sleeps: a grey this far (%) from the picture's grey to black
# (light picture) or to white (dark one).
: "${CLOCK_DIM_PCT:=60}"
: "${KEEP_WIFI:=0}"        # 1: keep Wi-Fi on while power-saving (for SSH tests; SSH doesn't answer while it sleeps)

# Frontlight directory under /sys/class/backlight (empty = first one found; "run.sh probe" lists them).
: "${FRONTLIGHT_DIR:=}"

# Battery guard: at or below BATTERY_LOW percent (and not charging) the viewer doesn't start, or returns to Nickel.
: "${BATTERY_LOW:=10}"
: "${BATTERY_CHECK:=60}"   # seconds between checks while running
: "${SLEEP_MAX_S:=1800}"   # power-saving: the longest single sleep; the Kobo wakes this often to check the battery
: "${BATTERY_DIR:=}"       # /sys/class/power_supply/... (empty = mc13892_bat, the Aura's, else the first battery found)

# What to do when leaving: "nickel" restarts Nickel (with a reboot if it doesn't come back), "reboot" always reboots.
: "${NICKEL_RESTART:=nickel}"

# Touch panel, in its native portrait orientation (Kobo Aura: 758x1024).
# The Aura's elan-touch reports raw x along the 1024 side and raw y along the 758 side, with y running right to left
# (measured from corner taps), hence swap + mirror x. Raw values are already pixels.
: "${NATIVE_W:=758}"
: "${NATIVE_H:=1024}"
: "${TOUCH_MAX_X:=0}"      # raw range of the native x / y axis if it isn't in pixels (0 = already pixels)
: "${TOUCH_MAX_Y:=0}"
: "${TOUCH_SWAP_XY:=1}"    # 1 if the panel reports x and y the other way round
: "${TOUCH_MIRROR_X:=1}"   # 1 to mirror the native x axis
: "${TOUCH_MIRROR_Y:=0}"   # 1 to mirror the native y axis
: "${TAP_ON:=lift}"        # lift: a tap counts when the finger is lifted; down: when it touches (old way, uses TAP_GAP_MS)
: "${TAP_GAP_MS:=400}"     # TAP_ON=down only: events further apart than this start a new tap

# Input device nodes. Leave empty to detect them from /proc/bus/input/devices.
: "${TOUCH_DEV:=}"
: "${KEY_DEV:=}"
