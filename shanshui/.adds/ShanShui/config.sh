# Shan Shui viewer settings. Sourced by run.sh. Environment variables win over these defaults.

# The menu's settings. settings.ini in this folder (written by the menu) overrides them; a key missing there, or a
# value that isn't one of the allowed ones, keeps the value from here.
: "${UPDATE:=1min}"        # 1min 2min 5min 10min 15min 30min 1h 8h 12h 24h: time between updates, on the clock
                           # (15min: 13:00, 13:15, 13:30 ...)
: "${TIMEOUT:=24h}"        # 1h 2h 4h 12h 24h 7d 30d inf: back to Nickel this long after the start
: "${ANIMATION:=Scroll}"   # Scroll: STEP on per update; Redraw: a new landscape per update, drawn live
: "${OPACITY:=20}"         # 0 10 20 ... 100: the ink's opacity factor, 1.0 (0) to 2.0 (100)
: "${CLOCK:=Off}"          # Off On: the time in black at the top left while the bar is hidden
: "${POWER_SAVE:=Off}"     # Off On: sleep between updates (see below)
# ORIENTATION (Portrait Landscape) is kept in settings.ini by Flip; without it, ROTATION below decides.

# Timing
: "${FLASH_EVERY:=10}"     # full flashing refresh every N frames, against ghosting
: "${MAX_FRAMES:=0}"       # stop after this many timer frames (for tests); 0 = no limit, TIMEOUT ends the run
: "${BAR_SECONDS:=10}"     # how long the control bar stays after a tap

# Generator (bin/shanshui serve). SEED empty = a new landscape on every start (the time); set it to repeat one.
: "${SEED:=}"
: "${STEP:=10}"            # how far the view moves per frame, in landscape units (the view is 700 high, 523 wide in
                           # portrait, 936 in landscape); 25 = 36 px in portrait
: "${KEEP:=6}"             # frames kept for going back with left taps or holds (in /tmp, 0.8 MB each)
: "${HOLD_STEP:=100}"      # a finger resting on the right quarter moves the view this far every second
                           # (landscape units; on the left it goes back one kept frame per second)
: "${AHEAD:=1}"            # timer steps painted ahead of the newest frame shown
: "${GEN_NICE:=10}"        # the generator's priority (nice), so taps and the bar stay responsive
: "${MARGIN:=20}"          # percent of the view painted ahead on each side, so scrolling only paints a strip
# Darker than the browser: INK is the grey the generator's usual ink (rgb 100) becomes (0 = black, 100 = browser).
# Every stroke's opacity is multiplied by 1 + OPACITY / 100 (see above).
: "${INK:=25}"

# Screen. ROTATION is a canonical fbdepth rotation: UR (portrait), CW, UD or CCW. The generator paints for whatever
# the screen is: in portrait the landscape fills the height and is cut at the sides. If a landscape rotation shows the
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

# Power-saving (POWER_SAVE=On): the Kobo sleeps (suspend to RAM) between updates, woken by the RTC alarm, the power
# button (not by the light button or taps: the Aura's keypad driver only wakes on the power key; the light button
# works while it is awake and then also turns the light on). Woken by the power button it stays awake AWAKE_SECONDS after the last of:
# a tap or button, the bar or menu closing, a drawing finishing; woken by the alarm it sleeps again once the update is
# on screen, with the light off.
: "${AWAKE_SECONDS:=20}"
: "${POWER_HOLD_MS:=2000}" # holding the power button this long leaves the viewer; a short press shows the bar
: "${CLOCK_DIM:=GRAY6}"    # the clock's colour while the Kobo sleeps or updates on its own (GRAY6: about 60 % black)
: "${KEEP_WIFI:=0}"        # 1: keep Wi-Fi on while power-saving (for SSH tests; SSH doesn't answer while it sleeps)

# Frontlight directory under /sys/class/backlight (empty = first one found; "run.sh probe" lists them).
: "${FRONTLIGHT_DIR:=}"

# Battery guard: at or below BATTERY_LOW percent (and not charging) the viewer doesn't start, or returns to Nickel.
: "${BATTERY_LOW:=10}"
: "${BATTERY_CHECK:=60}"   # seconds between checks while running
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
