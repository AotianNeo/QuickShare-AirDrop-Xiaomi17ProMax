#!/system/bin/sh
# Cleanup on module uninstall
PIDFILE="/data/adb/quickshare-airdrop/mosey_server.pid"
if [ -f "$PIDFILE" ]; then
    kill "$(cat "$PIDFILE" 2>/dev/null)" 2>/dev/null || true
fi
/system/bin/ip -6 rule del pref 10500 2>/dev/null || true
/system/bin/ip -6 rule del pref 10501 2>/dev/null || true
rm -rf /data/adb/quickshare-airdrop
exit 0
