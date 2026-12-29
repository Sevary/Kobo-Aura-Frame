# Stop and restart Nickel. Sourced by run.sh.
# The restart steps follow what other Kobo launchers (KOReader, Plato) do on firmware 4.x.
# The environment (PLATFORM, WIFI_MODULE, INTERFACE) is inherited from Nickel through NickelMenu.

msleep() { usleep "$(($1 * 1000))" 2>/dev/null || sleep 1; }

# Is the user partition mounted on the device? (It is not while the PC has the Kobo in USB storage mode.)
onboard_mounted() { grep -q " /mnt/onboard " "${MOUNTS_FILE:-/proc/mounts}" 2>/dev/null; }

# Returns 1 (and leaves everything as it is) if Nickel doesn't exit. We never SIGKILL it: that can leave its database in a
# bad state ("first start" screen after the next boot).
nickel_stop() {
    sync
    killall -q -TERM nickel hindenburg sickel fickel strickel fontickel adobehost foxitpdf iink fmon nanoclock.lua
    # Nickel can need several seconds to shut down. If we carried on while it is still alive, it would keep drawing its
    # 32-bit UI into our framebuffer (garbled screen, input still reaching it), so wait until it is really gone.
    n=0
    while pkill -0 nickel 2>/dev/null; do
        [ "$n" -ge 240 ] && break    # 60 s
        # A live Nickel that goes into USB storage mode takes /mnt/onboard (and this script's files) away: stop here.
        onboard_mounted || { echo "/mnt/onboard vanished while waiting for Nickel, giving up" >&2; return 1; }
        msleep 250
        n=$((n + 1))
    done
    if pkill -0 nickel 2>/dev/null; then
        log "nickel_stop: Nickel did not exit within 60 s, giving up"
        return 1
    fi
    log "nickel_stop: Nickel gone after $((n * 250)) ms"
    rm -f /tmp/nickel-hardware-status
}

wifi_teardown() {
    [ -n "$WIFI_MODULE" ] || return 0
    grep -q "^${WIFI_MODULE} " /proc/modules || return 0
    killall -q -TERM restore-wifi-async.sh enable-wifi.sh obtain-ip.sh
    if [ -x /sbin/dhcpcd ]; then
        dhcpcd -d -k "${INTERFACE:-eth0}" > /dev/null 2>&1
        killall -q -TERM udhcpc default.script
    else
        killall -q -TERM udhcpc default.script dhcpcd
    fi
    n=0
    while pkill -0 udhcpc 2>/dev/null && [ "$n" -lt 20 ]; do
        msleep 250
        n=$((n + 1))
    done
    wpa_cli -i "${INTERFACE:-eth0}" terminate > /dev/null 2>&1
    [ "$WIFI_MODULE" = "dhd" ] && wlarm_le -i "${INTERFACE:-eth0}" down > /dev/null 2>&1
    ifconfig "${INTERFACE:-eth0}" down
    msleep 250
    rmmod "$WIFI_MODULE"
    if grep -q "^sdio_wifi_pwr " /proc/modules; then
        msleep 250
        rmmod sdio_wifi_pwr
    fi
    log "wifi_teardown: $WIFI_MODULE $(grep -q "^${WIFI_MODULE} " /proc/modules && echo 'still loaded' || echo removed)"
}

# Starts Nickel again and waits until it runs. Reboots if it doesn't (or if NICKEL_RESTART=reboot).
nickel_start() {
    # Never run two Nickels.
    if pkill -0 nickel 2>/dev/null; then
        log "nickel_start: Nickel is already running, not starting another"
        return
    fi
    # Nickel started without its data partition shows the first-start setup screen. Reboot so the system mounts it properly.
    if ! onboard_mounted; then
        echo "nickel_start: /mnt/onboard is not mounted (USB storage mode?), rebooting instead" >&2
        sync
        /sbin/reboot
        return
    fi
    if [ "$NICKEL_RESTART" = "reboot" ]; then
        sync
        /sbin/reboot
        return
    fi
    PATH="/sbin:/bin:/usr/sbin:/usr/bin:/usr/lib:"
    export LD_LIBRARY_PATH="/usr/local/Kobo"
    export QT_GSTREAMER_PLAYBIN_AUDIOSINK=alsasink
    export QT_GSTREAMER_PLAYBIN_AUDIOSINK_DEVICE_PARAMETER=bluealsa:DEV=00:00:00:00:00:00
    cd / || true
    unset OLDPWD
    # Our own settings must not leak into Nickel (KOReader does the same: a polluted env can upset USB storage mode).
    unset SSH_CLIENT SSH_CONNECTION SSH_PUBKEYINFO LOGNAME
    unset INTERVAL FLASH_EVERY MAX_FRAMES BAR_SECONDS BAR_SIZE ROTATION DEPTH NICKEL_RESTART FRONTLIGHT_DIR         NATIVE_W NATIVE_H TOUCH_MAX_X TOUCH_MAX_Y TOUCH_SWAP_XY TOUCH_MIRROR_X TOUCH_MIRROR_Y TAP_GAP_MS TOUCH_DEV KEY_DEV         BASE KOBO_CONF NTX_IO SEED STEP KEEP AHEAD GEN_NICE         UPDATE TIMEOUT ANIMATION OPACITY CLOCK POWER_SAVE ORIENTATION KEEP_WIFI         TRI_TIME TRIANGLES KEEP_IMAGE DITHER WORK_SIZE CANDIDATES AGE RUNS ALPHA
    # The viewer's cleanup runs with SIGINT/SIGTERM ignored. Ignored signals are inherited, so everything started below
    # starts from the default dispositions, otherwise the next "killall -TERM nickel" would be ignored.
    # Their output goes to /dev/null: the viewer's stdout is log.txt on /mnt/onboard, and Nickel (and every script it runs
    # until the next reboot) would otherwise keep that file open, which also gets in the way of USB storage mode.
    if [ -e /etc/init.d/on-animator.sh ]; then
        ( trap - HUP INT TERM; msleep 400; /etc/init.d/on-animator.sh ) < /dev/null > /dev/null 2>&1 &
    fi
    wifi_teardown
    [ -e /dev/mmcblk1p1 ] && grep -q " /mnt/sd " /proc/mounts && umount /mnt/sd 2>/dev/null
    rm -f /tmp/nickel-hardware-status
    mkfifo /tmp/nickel-hardware-status
    sync
    ( trap - HUP INT TERM; exec /usr/local/Kobo/hindenburg ) < /dev/null > /dev/null 2>&1 &
    ( trap - HUP INT TERM; LIBC_FATAL_STDERR_=1 exec /usr/local/Kobo/nickel -platform kobo -skipFontLoad ) < /dev/null > /dev/null 2>&1 &
    [ "$PLATFORM" != "freescale" ] && ( trap - HUP INT TERM; exec udevadm trigger ) < /dev/null > /dev/null 2>&1 &
    n=0
    while ! pkill -0 nickel 2>/dev/null; do
        if [ "$n" -ge 120 ]; then
            log "Nickel did not start, rebooting"
            /sbin/reboot
            return
        fi
        msleep 250
        n=$((n + 1))
    done
}
