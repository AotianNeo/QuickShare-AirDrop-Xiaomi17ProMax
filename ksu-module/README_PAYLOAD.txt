# Proprietary Pixel Payload Layout (NOT distributed in this repository)

To assemble a flashable KernelSU / Magisk module zip, supply your own extracted
Google Pixel 10 Quick Share Extension (Mosey) binaries and run:

    ./scripts/package_ksu_module.sh \
        --awdl-ko /path/to/qca_cld3_peach_v2-awdl.ko \
        --wonder-ko /path/to/wonder.ko \
        --nearby-flag /path/to/nearby-flag-arm64 \
        --mosey-dir /path/to/pixel-mosey-payload \
        --out quickshare-airdrop-popsicle-v1.0.0.zip

Expected layout inside `--mosey-dir`:

    product/priv-app/MoseyApp/base.apk
    product/priv-app/MoseyApp/split_config.arm64_v8a.apk
    product/priv-app/MoseyApp/split_config.xxhdpi.apk
    product/priv-app/MoseyApp/split_config.en.apk
    vendor/bin/mosey_server
    vendor/lib64/libmosey_daemon_ffi.so

Note:
- `vendor/etc/selinux/vendor_service_contexts` is NEVER hard-copied into the
  repository; `customize.sh` merges your phone's live stock file at install
  time and appends only the `IMoseyService/default` line.
