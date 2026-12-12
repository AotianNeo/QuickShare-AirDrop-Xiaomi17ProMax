#!/system/bin/sh
# Boot-time service launcher for Quick Share <-> AirDrop on Xiaomi 17 Pro Max (SM8850 / WCN7851)

MODDIR="${0%/*}"
LOGDIR="/data/adb/quickshare-airdrop"
LOGFILE="$LOGDIR/service.log"
RUNLOG="$LOGDIR/mosey_server.log"
PIDFILE="$LOGDIR/mosey_server.pid"

mkdir -p "$LOGDIR" 2>/dev/null
chmod 0700 "$LOGDIR" 2>/dev/null

ts() { /system/bin/date '+%Y-%m-%d %H:%M:%S' 2>/dev/null || echo "ts"; }
log() { echo "$(ts) [qs-airdrop] $*" >> "$LOGFILE"; }

log "=== service.sh starting (MODDIR=$MODDIR) ==="

# 1. Wait for Android boot_completed
i=0
while [ "$i" -lt 180 ]; do
    [ "$(getprop sys.boot_completed 2>/dev/null)" = "1" ] && break
    i=$((i + 1))
    /system/bin/sleep 1
done
log "boot_completed=$(getprop sys.boot_completed 2>/dev/null) after ${i}s"

# Give Wi-Fi HAL a few seconds to finish initial probe
/system/bin/sleep 4

# 2. RAM-only swap of stock qca_cld3_peach_v2 -> AWDL + wondertap driver
AWDL_KO="$MODDIR/modules/qca_cld3_peach_v2-awdl.ko"
WONDER_KO="$MODDIR/modules/wonder.ko"

if [ ! -e /sys/module/qca_cld3_peach_v2/parameters/awdl_status ]; then
    if [ -f "$AWDL_KO" ]; then
        log "Swapping stock qca_cld3_peach_v2 -> $AWDL_KO (RAM-only)"
        WIFI_WAS_ON="$(settings get global wifi_on 2>/dev/null || echo 1)"
        svc wifi disable 2>/dev/null || true
        /system/bin/sleep 3
        if [ -d /sys/module/qca_cld3_peach_v2 ]; then
            if rmmod qca_cld3_peach_v2 2>>"$LOGFILE"; then
                log "rmmod stock qca_cld3_peach_v2 OK"
            else
                log "ERROR: rmmod stock qca_cld3_peach_v2 failed (refcnt=$(cat /sys/module/qca_cld3_peach_v2/refcnt 2>/dev/null))"
            fi
        fi
        if [ ! -d /sys/module/qca_cld3_peach_v2 ]; then
            if insmod "$AWDL_KO" 2>>"$LOGFILE"; then
                log "insmod $AWDL_KO OK"
            else
                log "ERROR: insmod $AWDL_KO failed; restoring stock via wifi enable"
            fi
        fi
        if [ "$WIFI_WAS_ON" != "0" ]; then
            svc wifi enable 2>/dev/null || true
        fi
        # Wait up to 15s for auxiliary device qca_cld3_peach_v2.wondertap.0
        j=0
        while [ "$j" -lt 15 ]; do
            [ -e /sys/bus/auxiliary/devices/qca_cld3_peach_v2.wondertap.0 ] && break
            j=$((j + 1))
            /system/bin/sleep 1
        done
        log "auxiliary device wait finished (${j}s): $(ls -d /sys/bus/auxiliary/devices/*wondertap* 2>/dev/null || echo NONE)"
    else
        log "ERROR: missing $AWDL_KO"
    fi
else
    log "AWDL driver already active"
fi

# 3. Load AOSP wonder.ko
if [ ! -d /sys/class/ieee80211/wonder ]; then
    if [ -f "$WONDER_KO" ]; then
        rmmod wonder 2>/dev/null || true
        if insmod "$WONDER_KO" 2>>"$LOGFILE"; then
            /system/bin/sleep 1
            log "insmod wonder.ko OK -> $(ls -d /sys/class/ieee80211/wonder 2>/dev/null || echo MISSING)"
        else
            log "ERROR: insmod $WONDER_KO failed"
        fi
    else
        log "ERROR: missing $WONDER_KO"
    fi
else
    log "wiphy wonder already registered"
fi

# 4. Ensure MoseyApp is overlaid into /data/app (bypasses KSU umount while keeping SYSTEM|PRIVILEGED)
MOSEY_CODEPATH="$(dumpsys package com.google.android.mosey 2>/dev/null | grep -m1 'codePath=' | cut -d= -f2)"
MOSEY_APK_SRC="/data/adb/metamodule/mnt/quickshare-airdrop-popsicle/product/priv-app/MoseyApp"
[ -d "$MOSEY_APK_SRC" ] || MOSEY_APK_SRC="$MODDIR/product/priv-app/MoseyApp"
if [ "$MOSEY_CODEPATH" = "/product/priv-app/MoseyApp" ] && [ -f "$MOSEY_APK_SRC/base.apk" ]; then
    log "Installing MoseyApp update into /data/app to bypass KSU umount while preserving PRIVILEGED"
    TMP_INST="/data/local/tmp/mosey_inst"
    rm -rf "$TMP_INST" && mkdir -p "$TMP_INST"
    for f in base.apk split_config.arm64_v8a.apk split_config.xxhdpi.apk split_config.en.apk; do
        cp "$MOSEY_APK_SRC/$f" "$TMP_INST/$f" 2>>"$LOGFILE" && chmod 644 "$TMP_INST/$f"
    done
    SID="$(pm install-create -r -d --user 0 2>>"$LOGFILE" | grep -oE '[0-9]+')"
    if [ -n "$SID" ]; then
        for n in base split_config.arm64_v8a split_config.xxhdpi split_config.en; do
            SZ="$(wc -c < "$TMP_INST/${n}.apk" 2>/dev/null)"
            pm install-write -S "$SZ" "$SID" "$n" "$TMP_INST/${n}.apk" >>"$LOGFILE" 2>&1 || true
        done
        pm install-commit "$SID" >>"$LOGFILE" 2>&1 || true
    fi
    rm -rf "$TMP_INST"
fi

if pm list packages com.google.android.mosey 2>/dev/null | grep -q "package:com.google.android.mosey"; then
    for perm in \
        android.permission.BLUETOOTH_SCAN \
        android.permission.BLUETOOTH_ADVERTISE \
        android.permission.NEARBY_WIFI_DEVICES \
        android.permission.ACCESS_FINE_LOCATION \
        android.permission.ACCESS_COARSE_LOCATION \
        android.permission.ACCESS_BACKGROUND_LOCATION; do
        pm grant com.google.android.mosey "$perm" 2>/dev/null || true
    done
    cmd apphibernation set-inactive com.google.android.mosey false 2>/dev/null || true
    am set-standby-bucket com.google.android.mosey active 2>/dev/null || true
    cmd deviceidle whitelist +com.google.android.mosey 2>/dev/null || true
    if pm dump com.google.android.mosey 2>/dev/null | grep -q "stopped=true"; then
        pm clear com.google.android.mosey >>"$LOGFILE" 2>&1 || true
        for perm in \
            android.permission.BLUETOOTH_SCAN \
            android.permission.BLUETOOTH_ADVERTISE \
            android.permission.NEARBY_WIFI_DEVICES \
            android.permission.ACCESS_FINE_LOCATION \
            android.permission.ACCESS_COARSE_LOCATION \
            android.permission.ACCESS_BACKGROUND_LOCATION; do
            pm grant com.google.android.mosey "$perm" 2>/dev/null || true
        done
    fi
    log "MoseyApp permissions & standby configured"
else
    log "WARN: com.google.android.mosey package not found"
fi

# 5. Add IPv6 link-local bypass rules so VPN (tun0 at pref 13000) never hijacks AirDrop fe80::/10 or mDNS ff02::/16
/system/bin/ip -6 rule del pref 10500 2>/dev/null || true
/system/bin/ip -6 rule del pref 10501 2>/dev/null || true
/system/bin/ip -6 rule add pref 10500 uidrange 1-99999 to fe80::/10 goto 16000 2>>"$LOGFILE" || true
/system/bin/ip -6 rule add pref 10501 uidrange 1-99999 to ff02::/16 goto 16000 2>>"$LOGFILE" || true
log "Added IPv6 VPN bypass rules: pref 10500/10501 uidrange 1-99999 fe80::/10 & ff02::/16 goto 16000"

# 6. Launch mosey_server (runs in ksu domain with full net_admin/net_raw + binder policy)
BIN="/vendor/bin/mosey_server"
if [ -x "$BIN" ]; then
    if [ -f "$PIDFILE" ] && kill -0 "$(cat "$PIDFILE" 2>/dev/null)" 2>/dev/null; then
        log "mosey_server already running (pid=$(cat "$PIDFILE"))"
    else
        : > "$RUNLOG"
        /system/bin/sh -c "LD_LIBRARY_PATH=/vendor/lib64 exec \"$BIN\" >>\"$RUNLOG\" 2>&1" &
        echo $! > "$PIDFILE"
        /system/bin/sleep 2
        MPID="$(cat "$PIDFILE" 2>/dev/null)"
        if [ -n "$MPID" ] && kill -0 "$MPID" 2>/dev/null; then
            log "mosey_server started OK (pid=$MPID, service=$(service check com.google.pixel.moseyservice.IMoseyService/default 2>&1))"
        else
            log "ERROR: mosey_server exited early! Tail of $RUNLOG:"
            tail -n 30 "$RUNLOG" >> "$LOGFILE" 2>/dev/null || true
        fi
    fi
else
    log "ERROR: $BIN not found or not executable"
fi

# 7. Wait for FBE user 0 unlock, then ensure GMS Phenotype Flag 45704091 is enabled (idempotent)
NEARBY_FLAG="$MODDIR/bin/nearby-flag"
SNAP="/data/user/0/com.google.android.gms/app_phenotype_shared/KeTgk-dDGtvD0Gfx7A2Otg==/h6omGAQ-2fOaCXXuzmJOPA==.pb"
u=0
while [ "$u" -lt 600 ]; do
    [ -f "$SNAP" ] && break
    u=$((u + 1))
    /system/bin/sleep 2
done
if [ -x "$NEARBY_FLAG" ] && [ -f "$SNAP" ]; then
    STATUS="$("$NEARBY_FLAG" --status "$SNAP" 2>/dev/null || echo error)"
    log "GMS Phenotype Flag 45704091 status=$STATUS (after ${u}x2s unlock wait)"
    if [ "$STATUS" != "enabled" ] && [ "$STATUS" != "error" ]; then
        TMP_SNAP="$LOGDIR/snap.new.pb"
        OWNER="$(stat -c '%u:%g' "$SNAP")"
        MODE="$(stat -c '%a' "$SNAP")"
        CTX="$(stat -c '%C' "$SNAP")"
        if "$NEARBY_FLAG" "$SNAP" "$TMP_SNAP" 2>>"$LOGFILE"; then
            am force-stop com.google.android.gms 2>/dev/null || true
            /system/bin/sleep 2
            cp "$TMP_SNAP" "$SNAP"
            chown "$OWNER" "$SNAP"
            chmod "$MODE" "$SNAP"
            chcon "$CTX" "$SNAP" 2>/dev/null || true
            rm -f "$TMP_SNAP"
            NEW_STATUS="$("$NEARBY_FLAG" --status "$SNAP" 2>/dev/null || echo error)"
            log "GMS Phenotype Flag 45704091 updated -> $NEW_STATUS"
        else
            log "ERROR: nearby-flag failed to patch snapshot"
        fi
    fi
else
    log "WARN: GMS phenotype snapshot not found after wait"
fi

# 8. Notify GMS to re-scan SHARING_PROVIDER if needed
MOSEY_UID="$(pm list packages -U com.google.android.mosey 2>/dev/null | grep -oE 'uid:[0-9]+' | grep -oE '[0-9]+')"
if [ -n "$MOSEY_UID" ]; then
    /system/bin/sleep 3
    am broadcast -a android.intent.action.PACKAGE_ADDED \
        -d package:com.google.android.mosey \
        --ei android.intent.extra.UID "$MOSEY_UID" \
        --ez android.intent.extra.REPLACING false >>"$LOGFILE" 2>&1 || true
fi

log "=== service.sh complete ==="
exit 0
