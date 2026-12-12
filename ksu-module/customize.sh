#!/system/bin/sh
# KernelSU customize.sh for quickshare-airdrop-popsicle

ui_print "- Installing Quick Share <-> AirDrop for Xiaomi 17 Pro Max (popsicle)"

# Dynamically merge live stock /vendor/etc/selinux/vendor_service_contexts
# so we NEVER overwrite any Xiaomi vendor HAL service entries across OTAs.
LIVE_VSC="/vendor/etc/selinux/vendor_service_contexts"
MOD_VSC="$MODPATH/system/vendor/etc/selinux/vendor_service_contexts"
if [ -f "$LIVE_VSC" ]; then
    ui_print "- Merging live $LIVE_VSC with IMoseyService entry"
    mkdir -p "$(dirname "$MOD_VSC")"
    grep -v "com.google.pixel.moseyservice.IMoseyService" "$LIVE_VSC" > "$MOD_VSC"
    printf '\ncom.google.pixel.moseyservice.IMoseyService/default                 u:object_r:mosey_service:s0\n' >> "$MOD_VSC"
fi

# Permissions
set_perm_recursive "$MODPATH" 0 0 0755 0644
set_perm "$MODPATH/service.sh" 0 0 0755
set_perm "$MODPATH/uninstall.sh" 0 0 0755
set_perm_recursive "$MODPATH/bin" 0 0 0755 0755

set_perm "$MODPATH/system/vendor" 0 2000 0755 u:object_r:vendor_file:s0
set_perm "$MODPATH/system/vendor/etc" 0 2000 0755 u:object_r:vendor_configs_file:s0
set_perm_recursive "$MODPATH/system/vendor/bin" 0 2000 0755 0755 u:object_r:vendor_file:s0
set_perm_recursive "$MODPATH/system/vendor/lib64" 0 2000 0755 0644 u:object_r:vendor_file:s0
set_perm_recursive "$MODPATH/system/vendor/etc/vintf" 0 2000 0755 0644 u:object_r:vendor_configs_file:s0
set_perm "$MODPATH/system/vendor/etc/selinux" 0 2000 0755 u:object_r:vendor_configs_file:s0
set_perm "$MODPATH/system/vendor/etc/selinux/vendor_service_contexts" 0 0 0644 u:object_r:vendor_service_contexts_file:s0

set_perm_recursive "$MODPATH/system/product/priv-app" 0 0 0755 0644 u:object_r:system_file:s0
set_perm_recursive "$MODPATH/system/product/etc" 0 0 0755 0644 u:object_r:system_file:s0

ui_print "- Permissions and SELinux contexts configured"
