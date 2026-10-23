# Shan Shui viewer settings. Sourced by run.sh. Environment variables win over these defaults.

# Timing
: "${INTERVAL:=20}"        # seconds per frame
: "${FLASH_EVERY:=10}"     # full flashing refresh every N frames, against ghosting
: "${MAX_FRAMES:=120}"     # 120 frames x 20 s = 40 minutes, then back to Nickel; 0 = endless
: "${BAR_SECONDS:=10}"     # how long the control bar stays after a tap

# Generator (bin/shanshui serve). SEED empty = a new landscape on every start (the time); set it to repeat one.
: "${SEED:=}"
: "${STEP:=200}"           # how far the view moves per frame, in landscape units (the view is 946 wide)
: "${KEEP:=10}"            # frames kept for going back with left taps (in /tmp, 0.8 MB each)
: "${AHEAD:=1}"            # frames painted ahead of the newest one shown
: "${GEN_NICE:=10}"        # the generator's priority (nice), so taps and the bar stay responsive

# Screen. ROTATION is a canonical fbdepth rotation: UR (portrait), CW, UD or CCW.
# Frames are landscape images, so use CW or CCW. If the picture is upside down, switch to the other one.
# The bar's FLIP button switches between UR and this landscape rotation (CW if ROTATION is a portrait one).
: "${ROTATION:=CW}"
: "${DEPTH:=8}"            # framebuffer bit depth while the viewer runs (restored on exit)

# Control bar, two rows. Info row: time and battery, fbink font scale INFO_SIZE (3 -> 24 px high).
# Controls row: fbink font scale BAR_SIZE. One cell is 8 px * BAR_SIZE wide (8 -> 64 px). It needs 11 cells
# ("-  47 + F X"); BAR_SIZE is lowered if the screen is too narrow for that.
: "${INFO_SIZE:=3}"
: "${BAR_SIZE:=8}"
# When the time (and battery) are updated: "tap" = the info row is shown with the bar only (updated when the bar is
# drawn and on the full minute while it is up); "minute" = the info row stays on screen and is updated every minute.
: "${CLOCK_UPDATE:=tap}"
: "${LIGHT_STEP:=10}"      # how much the - and + cells change the frontlight (0-100)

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
