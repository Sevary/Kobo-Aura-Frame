# Stop and restart Nickel. Sourced by run.sh.
# The restart steps follow what other Kobo launchers (KOReader, Plato) do on firmware 4.x.
# The environment (PLATFORM, WIFI_MODULE, INTERFACE) is inherited from Nickel through NickelMenu.

msleep() { usleep "$(($1 * 1000))" 2>/dev/null || sleep 1; }

nickel_stop() {
    # Like KOReader: flush first (a killed Nickel can leave its database in a bad state), SIGTERM only, never SIGKILL.
    sync
    killall -q -TERM nickel hindenburg sickel fickel strickel fontickel adobehost foxitpdf iink fmon nanoclock.lua
    # Nickel can need several seconds to shut down. If we carried on while it is still alive, it would keep drawing its
    # 32-bit UI into our framebuffer (garbled screen, input still reaching it), so wait until it is really gone.
    n=0
    while pkill -0 nickel 2>/dev/null; do
        [ "$n" -ge 360 ] && break    # 90 s
        msleep 250
        n=$((n + 1))
    done
    if pkill -0 nickel 2>/dev/null; then
        log "nickel_stop: Nickel still running after 90 s, sending SIGKILL"
        killall -q -KILL nickel
        msleep 1000
    else
        log "nickel_stop: Nickel gone after $((n * 250)) ms"
    fi
    rm -f /tmp/nickel-hardware-status
}

wifi_teardown() {
    [ -n "$WIFI_MODULE" ] || return 0
    grep -q "^${WIFI_MODULE} " /proc/modules || return 0
    killall -q -TERM restore-wifi-async.sh enable-wifi.sh obtain-ip.sh
    if [ -x /sbin/dhcpcd ]; then
        dhcpcd -d -k "${INTERFACE:-eth0}"
        killall -q -TERM udhcpc default.script
    else
        killall -q -TERM udhcpc default.script dhcpcd
    fi
    n=0
    while pkill -0 udhcpc 2>/dev/null && [ "$n" -lt 20 ]; do
        msleep 250
        n=$((n + 1))
    done
    wpa_cli -i "${INTERFACE:-eth0}" terminate
    [ "$WIFI_MODULE" = "dhd" ] && wlarm_le -i "${INTERFACE:-eth0}" down
    ifconfig "${INTERFACE:-eth0}" down
    msleep 250
    rmmod "$WIFI_MODULE"
    if grep -q "^sdio_wifi_pwr " /proc/modules; then
        msleep 250
        rmmod sdio_wifi_pwr
    fi
}

# Starts Nickel again and waits until it runs. Reboots if it doesn't (or if NICKEL_RESTART=reboot).
nickel_start() {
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
    if [ -e /etc/init.d/on-animator.sh ]; then
        ( msleep 400; /etc/init.d/on-animator.sh ) &
    fi
    wifi_teardown
    [ -e /dev/mmcblk1p1 ] && umount /mnt/sd 2>/dev/null
    rm -f /tmp/nickel-hardware-status
    mkfifo /tmp/nickel-hardware-status
    sync
    /usr/local/Kobo/hindenburg &
    LIBC_FATAL_STDERR_=1 /usr/local/Kobo/nickel -platform kobo -skipFontLoad &
    [ "$PLATFORM" != "freescale" ] && udevadm trigger &
    n=0
    while ! pkill -0 nickel 2>/dev/null; do
        if [ "$n" -ge 120 ]; then
            echo "$(date): Nickel did not start, rebooting" >> "$LOG"
            /sbin/reboot
            return
        fi
        msleep 250
        n=$((n + 1))
    done
}
