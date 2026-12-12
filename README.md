# QuickShare-AirDrop-Xiaomi17ProMax

Bidirectional **Google Quick Share <-> Apple AirDrop** interoperability for the **Xiaomi 17 Pro Max** (`2509FPN0BC`, codename `popsicle`, Snapdragon 8 Elite Gen 5 `SM8850` / `WCN7851`, HyperOS 3, **locked bootloader**).

This repository contains **only original open-source code, kernel patches, build/verification tooling, SELinux/KernelSU module scripts, and the `MoseyNetFix` LSPosed module**. It does **not** redistribute any proprietary Google Pixel or Xiaomi binaries, APKs, or vendor blobs.

---

## Verified Environment

| Component | Verified Value |
| --- | --- |
| Device | Xiaomi 17 Pro Max (`2509FPN0BC`, `popsicle`) |
| SoC / WLAN | Qualcomm Snapdragon 8 Elite Gen 5 (`SM8850` / `canoe`) + `WCN7851` (`peach_v2`) |
| OS | HyperOS 3 (`OS3.0.319.0.WPBCNXM`, Android 16 / SDK 36 / `BP2A.250605.031.A3`) |
| Kernel | GKI `6.12.23-android16-5` (`vermagic: 6.12.23-android16-5-gd8653a69a3aa-mi-4k SMP preempt mod_unload modversions aarch64`) |
| Stock WLAN Driver | `qca_cld3_peach_v2.ko` (`5.2.1.137C`) |
| Root / Hooks | Locked Bootloader (`verifiedbootstate=green`), KernelSU + `meta-overlayfs`, Zygisk Next, LSPosed, SELinux `Enforcing` |
| GMS | Google Play Services `26.49.62` (Phenotype Flag `45704091` enabled) |
| Interop Result | **Bidirectional discovery and file transfer verified** (Xiaomi 17 Pro Max <-> Apple devices) |

### Safety Design: Zero Partition Writes

- Never flashes or modifies `/boot`, `/vendor`, or `/vendor_dlkm`.
- Both kernel modules (`qca_cld3_peach_v2-awdl.ko` and `wonder.ko`) are swapped strictly in RAM at boot via `service.sh`.
- Vendor and product configuration overlays are applied strictly via reversible KernelSU `meta-overlayfs`.
- `MoseyNetFix` is a standalone, reversible LSPosed APK. Uninstalling the KernelSU module and APK returns the device to 100% stock HyperOS 3.

---

## Architecture Overview

```text
GMS Quick Share (Phenotype Flag 45704091)
        |  SHARING_PROVIDER Binder
        v
MoseyApp (com.google.android.mosey)  <-- MoseyNetFix (LSPosed: ProxySelector fe80:: bypass)
        |  IMoseyService/default (AIDL Binder, SELinux Enforcing)
        |  mosey0 TUN (IPv6 link-local fe80::/10 + mDNS ff02::/16, pref 10500/10501 VPN bypass)
        |  ConnectivityService WIFI_AWARE_FACTORY <-- MoseyNetFix (system_server: NETWORK_FACTORY)
        v
mosey_server (/vendor/bin/mosey_server)
        |  nl80211 + PF_PACKET + Google OUI 0x001A11 vendor commands
        v
AOSP wonder.ko (/sys/class/ieee80211/wonder -> wonder0)
        |  Linux auxiliary_bus (qca_cld3_peach_v2.wondertap.0, WONDER_VERSION_3_6_6)
        v
Patched qca_cld3_peach_v2.ko (awdlmon0 + WCN7851 AWDL NDI / WMA bridge)
        |  802.11 AWDL Action & QoS Data / A-MSDU frames (2.4 GHz Ch 6 / 5 GHz Ch 149)
        v
Nearby Apple Devices (macOS / iOS / iPadOS AirDrop)
```

---

## Key Engineering Problems Solved

### 1. GKI 6.12 `struct module` ABI Parity & SMMU Stage-1 Alignment

- **Hidden `[permanent]` trap**: Building out-of-tree without `CONFIG_DEBUG_INFO_BTF_MODULES=y` shifted `struct module`'s `.exit` offset by 24 bytes (`0x5e0` instead of stock `0x5f8`), causing the stock kernel to treat the loaded module as `[permanent]` (non-unloadable). Explicitly setting `CONFIG_DEBUG_INFO_BTF=y` and `CONFIG_DEBUG_INFO_BTF_MODULES=y` in the Kbuild config restores exact offsets (`init_module=0x188`, `cleanup_module=0x5f8`, `sizeof(struct module)=1600`).
- **IPA / SMMU mismatch**: Compiling without `-DCONFIG_QCOM_IOMMU_UTIL=1` omitted `qcom_iommu_get_mappings_configuration` in `cds_smmu_mem_map_setup`. `scripts/gen_ddk_kbuild_popsicle.py` injects the exact stock macro set and `scripts/verify_ko_abi_popsicle.py` enforces 14 ABI invariants before loading (zero unknown symbols, zero CRC mismatches, zero kCFI mismatches; see `reports/awdl_abi_report.json` and `reports/wonder_abi_report.json`).

### 2. Porting Qualcomm AWDL & `wondertap` Bridge to `5.2.1.137C` + AOSP `wonder.ko`

- Ported `Th0rgal/qualcomm-airdrop` AWDL patches to Xiaomi `MiCode/vendor_qcom_opensource_wlan` (`popsicle-w-oss`, commit `36df473`, driver `5.2.1.137C`), adding RTNL-safe `hdd_awdl_ndi_create`/`destroy`, `wlan_hdd_wondertap.h` (`auxiliary_bus` `qca_cld3_peach_v2.wondertap.0`), `wma_awdl_bridge_set_tx_rate()`, and relaxed QoS Data frame control (`(fc & 0x00fc) == 0x0088`) supporting pre-built A-MSDU up to 7935 bytes.
- Adapted AOSP `android16-6.12` `wonder.ko` (commit `3eefafe`): bound to `qca_cld3_peach_v2.wondertap` / `awdlmon0`, forced `IEEE80211_HW_HAS_RATE_CONTROL` (stock Android `mac80211.ko` ships without `minstrel`), reserved `WONDER_TX_ROOM` headroom with `skb_cow_head`, and compiled with `-DWONDER_NO_DEBUGFS`.

### 3. HyperOS 3 `NETWORK_FACTORY` Signature/Role Restriction (`MoseyNetFix`)

- On Xiaomi HyperOS 3 (`BP2A.250605`), `android.permission.NETWORK_FACTORY` is defined as `signature|role` (exclusively held by `SYSTEM_BLUETOOTH_STACK` / `com.android.bluetooth`). Static `privapp-permissions-mosey.xml` entries cannot grant it, causing `MoseyApp` to crash with `SecurityException: Requires NETWORK_FACTORY` when registering `mosey0`.
- `mosey-netfix/` solves this without modifying `framework-res.apk` or Bluetooth: in `system_server`, it hooks `android.app.ContextImpl.checkPermission` (wrapping `getPackageUid()` in `Binder.clearCallingIdentity()`) and grants `NETWORK_FACTORY` and `CREATE_APP_SPECIFIC_NETWORK` exclusively to `com.google.android.mosey`.

### 4. KernelSU `umount modules` Namespace Visibility

- KernelSU's default `umount modules` unmounts `/product/priv-app/MoseyApp/base.apk` from non-root app mount namespaces, making the APK invisible to `com.google.android.mosey` and GMS.
- `ksu-module/service.sh` automatically installs the identical Google-signed split APKs as a package update into `/data/app` over the `/product/priv-app/MoseyApp` stub (`pm install-create -r -d`), preserving `SYSTEM|PRIVILEGED|UPDATED_SYSTEM_APP` while keeping KernelSU `umount` fully enabled.

### 5. SELinux `Enforcing` & OTA-Safe `vendor_service_contexts` Merge

- `ksu-module/customize.sh` dynamically reads the device's live `/vendor/etc/selinux/vendor_service_contexts` during installation and appends only the single `com.google.pixel.moseyservice.IMoseyService/default` entry, preventing vendor HAL regressions across HyperOS OTAs.
- `ksu-module/sepolicy.rule` is validated by `ksud sepolicy check` and includes `appdomain <-> ksu` Binder rules so `mosey_server` runs cleanly under SELinux `Enforcing`.

### 6. Dual-Layer VPN Coexistence (IPv6 Routing + VPN Local HTTP Proxy)

Active VPN apps (such as sing-box, SagerNet, Exclave, Clash, etc.) block Android -> Apple AirDrop discovery at **two independent layers**:

1. **IPv6 Routing Table Hijack**: VPN `tun0` installs policy rules around `pref 13000` that capture all UID traffic before Android `netd`'s dynamic `mosey0` routing table at `pref 16000`.
   - **Fix** (`ksu-module/service.sh`): installs interface-independent bypass rules at boot:
     ```sh
     /system/bin/ip -6 rule add pref 10500 uidrange 1-99999 to fe80::/10 goto 16000
     /system/bin/ip -6 rule add pref 10501 uidrange 1-99999 to ff02::/16 goto 16000
     ```
2. **VPN Local HTTP Proxy Interception**: VPN clients that expose an Android network `HttpProxy` (e.g., `127.0.0.1:9080`) cause `MoseyApp`'s OkHttp client (`ProxySelector.getDefault()`) to forward AirDrop HTTPS requests (`https://[fe80::...]:8770/Discover`) to the local proxy, which drops the link-local connection with `Error: connection closed`.
   - **Fix** (`mosey-netfix/` v1.1): hooks `java.net.ProxySelector` (`getDefault` / `setDefault`) inside `com.google.android.mosey` with `LinkLocalBypassProxySelector`, returning `Proxy.NO_PROXY` for `fe80::/10` and `%mosey` URIs while leaving normal internet traffic untouched.

---

## Wi-Fi Coexistence Note

- On **DBS (Dual-Band Simultaneous)** combinations (e.g., 5 GHz Wi-Fi STA on Ch 149 + 2.4 GHz AWDL on Ch 6), `wlan0` stays connected with concurrent traffic during AWDL activity.
- On **single-band 5 GHz AWDL** sessions without HBS support, Google's stock `MoseyApp` intentionally pauses STA Wi-Fi during the active AirDrop window and triggers a targeted fast reconnect as soon as Quick Share closes.

---

## Repository Layout

```text
├── LICENSE
├── README.md
├── patches/
│   ├── 0001-qcacld-3.0-popsicle-awdl-wondertap.patch   # MiCode popsicle-w-oss (36df473) qcacld-3.0 patch
│   ├── 0002-qca-wifi-host-cmn-popsicle-awdl.patch      # MiCode popsicle-w-oss (36df473) monitor filter patch
│   └── 0003-aosp-wonder-popsicle.patch                 # AOSP android16-6.12 wonder (3eefafe) patch
├── scripts/
│   ├── Dockerfile.kbuild                               # Out-of-tree Kbuild container definition
│   ├── gen_ddk_kbuild_popsicle.py                      # Bazel ddk_module -> Kbuild generator for peach-v2
│   ├── verify_ko_abi.py                                # ELF/CRC/vermagic parser (from qualcomm-airdrop)
│   ├── verify_ko_abi_popsicle.py                       # 14-point ABI verifier for popsicle modules
│   └── package_ksu_module.sh                           # KernelSU module zip assembler
├── ksu-module/
│   ├── module.prop
│   ├── customize.sh                                    # Dynamic vendor_service_contexts merge + SELinux labels
│   ├── service.sh                                      # RAM .ko swap, MoseyApp overlay, IPv6 rules, mosey_server, flag
│   ├── uninstall.sh
│   ├── sepolicy.rule
│   ├── README_PAYLOAD.txt
│   └── system/                                         # Open-source XML permission / VINTF manifests only
├── mosey-netfix/
│   ├── AndroidManifest.xml
│   ├── build.sh                                        # Standalone CLI APK builder (Android SDK build-tools)
│   ├── assets/xposed_init
│   ├── res/values/arrays.xml
│   ├── src/com/xiaomi/moseynetfix/MoseyNetFixHook.java # system_server + com.google.android.mosey hooks
│   └── stubs/                                          # Compile-only Xposed API stubs
├── native/
│   ├── nearby-flag.c                                   # GMS Phenotype Flag 45704091 patcher (from PMA110)
│   └── zlib-LICENSE.txt
└── reports/
    ├── awdl_abi_report.json                            # 14/14 PASS ABI verification report
    └── wonder_abi_report.json                          # 8/8 PASS ABI verification report
```

---

## Installation Guide

### Prerequisites

1. **Xiaomi 17 Pro Max (`popsicle`)** running HyperOS 3 (`OS3.0.319.0.WPBCNXM`, kernel `6.12.23-android16-5-gd8653a69a3aa-mi-4k`).
   > **Warning**: Kernel modules (`qca_cld3_peach_v2-awdl.ko`, `wonder.ko`) are built for the exact `6.12.23-android16-5-gd8653a69a3aa-mi-4k` KMI. If you are on a different kernel version or HyperOS build, rebuild from source using the patches and scripts below and verify with `verify_ko_abi_popsicle.py` before loading.
2. **KernelSU** (with `meta-overlayfs` metamodule) + **Zygisk Next** + **LSPosed**.
3. **Google Play Services (GMS)** with Quick Share enabled.
4. **Your own extracted Google Pixel 10 Quick Share Extension (Mosey) files** (see `ksu-module/README_PAYLOAD.txt`).

### Step 1: Download Open-Source Prebuilts (or Build from Source)

Download the prebuilt open-source artifacts from the [GitHub Release](../../releases):

- `qca_cld3_peach_v2-awdl.ko`
- `wonder.ko`
- `nearby-flag-arm64`
- `MoseyNetFix-v1.1.apk`

Verify SHA-256 checksums against `SHA256SUMS.txt`.

### Step 2: Assemble the KernelSU Module Zip

Place your extracted Google Pixel 10 Mosey files under a local directory (matching the paths documented in `ksu-module/README_PAYLOAD.txt`) and run:

```bash
./scripts/package_ksu_module.sh \
  --awdl-ko ./qca_cld3_peach_v2-awdl.ko \
  --wonder-ko ./wonder.ko \
  --nearby-flag ./nearby-flag-arm64 \
  --mosey-dir /path/to/pixel-mosey-payload \
  --out ./quickshare-airdrop-popsicle-v1.0.0.zip
```

### Step 3: Flash Module & Activate `MoseyNetFix`

1. Install `quickshare-airdrop-popsicle-v1.0.0.zip` in **KernelSU Manager** (do not reboot yet).
2. Install `MoseyNetFix-v1.1.apk`.
3. Open **LSPosed Manager** -> **Modules** -> enable **MoseyNetFix (Xiaomi AirDrop)** and ensure its scope includes **both**:
   - `System Framework` (`system`)
   - `Quick Share extension` (`com.google.android.mosey`)
4. Reboot the phone once and unlock the lock screen (required for `service.sh` to verify GMS Phenotype Flag `45704091` after FBE unlock).

### Step 4: Verify Live State

```bash
adb shell "su -c '
lsmod | grep -E \"^(qca_cld3|wonder)\"
service check com.google.pixel.moseyservice.IMoseyService/default
/system/bin/ip -6 rule show | grep -E \"10500|10501\"
tail -n 20 /data/adb/quickshare-airdrop/service.log
'"
```

Expected output:

- Both `qca_cld3_peach_v2` and `wonder` loaded without `[permanent]`.
- `Service com.google.pixel.moseyservice.IMoseyService/default: found`.
- IPv6 rules `10500` (`fe80::/10 goto 16000`) and `10501` (`ff02::/16 goto 16000`) present.
- `GMS Phenotype Flag 45704091 status=enabled`.

---

## Building from Source

### 1. Kernel Modules (`qca_cld3_peach_v2-awdl.ko` & `wonder.ko`)

1. Clone the exact upstream sources:
   - `MiCode/Xiaomi_Kernel_OpenSource` (`popsicle-w-oss`, commit `45705be`)
   - `MiCode/vendor_qcom_opensource_wlan` (`popsicle-w-oss`, commit `36df473`)
   - AOSP `common` kernel (`android16-6.12`) + `kernel/common-modules/wonder` (commit `3eefafe`)
   - Android NDK / AOSP prebuilt `clang-r536225` (Clang 19.0.1)
2. Apply the three patches under `patches/`:
   ```bash
   patch -d vendor_qcom_opensource_wlan -p1 < patches/0001-qcacld-3.0-popsicle-awdl-wondertap.patch
   patch -d vendor_qcom_opensource_wlan -p1 < patches/0002-qca-wifi-host-cmn-popsicle-awdl.patch
   patch -d wonder -p1 < patches/0003-aosp-wonder-popsicle.patch
   ```
3. Build the Kbuild container (`docker build -f scripts/Dockerfile.kbuild -t popsicle-kbuild .`), prepare the GKI `6.12.23-android16-5` out-of-tree `kbuild-out/` with `CONFIG_DEBUG_INFO_BTF=y` and `CONFIG_DEBUG_INFO_BTF_MODULES=y` + stock `Module.symvers`, then generate `qcacld-3.0/Kbuild` using `scripts/gen_ddk_kbuild_popsicle.py`.
4. Compile both `qca_cld3_peach_v2.ko` and `wonder.ko` with `LLVM=1 ARCH=arm64`, then verify every ABI check before testing on device:
   ```bash
   python3 scripts/verify_ko_abi_popsicle.py qca_cld3_peach_v2-awdl.ko \
     --stock-json stock_peach_v2.json --symvers Module.symvers --mode peach
   python3 scripts/verify_ko_abi_popsicle.py wonder.ko \
     --stock-json stock_peach_v2.json --symvers Module.symvers --mode wonder
   ```

### 2. `MoseyNetFix` LSPosed Module

Requires JDK 17+ and Android SDK Build-Tools (API 36):

```bash
chmod +x mosey-netfix/build.sh
./mosey-netfix/build.sh out/MoseyNetFix-v1.1.apk
```

### 3. `nearby-flag` Static ARM64 Binary

Compile `native/nearby-flag.c` statically against `zlib` for `aarch64-linux-musl` (e.g., via `zig cc -target aarch64-linux-musl -O2 -static`).

---

## Rollback

1. Disable or uninstall **Quick Share <-> AirDrop (Xiaomi 17 Pro Max)** in KernelSU Manager (`uninstall.sh` removes `/data/adb/quickshare-airdrop` and the IPv6 bypass rules).
2. Uninstall **MoseyNetFix (Xiaomi AirDrop)** (`com.xiaomi.moseynetfix`).
3. Reboot. The stock `/vendor_dlkm/lib/modules/qca_cld3_peach_v2.ko` loads cleanly untouched.

---

## Credits & Upstream Projects

- [zxd0980/QuickShare-AirDrop-PLJ110](https://github.com/zxd0980/QuickShare-AirDrop-PLJ110) — inspiration and OPPO Find X9 reference architecture.
- [nullhorizon243/QuickShare-AirDrop-PMA110](https://github.com/nullhorizon243/QuickShare-AirDrop-PMA110) — `nearby-flag.c` (MIT) and Mosey deployment methodology.
- [Th0rgal/qualcomm-airdrop](https://github.com/Th0rgal/qualcomm-airdrop) — Qualcomm `qcacld-3.0` AWDL driver patches and `verify_ko_abi.py` (MIT / GPL-2.0).
- [thelok1s/mosey-extended](https://github.com/thelok1s/mosey-extended) — Mosey SELinux policy and service integration reference (GPL-2.0).
- [MiCode/Xiaomi_Kernel_OpenSource](https://github.com/MiCode/Xiaomi_Kernel_OpenSource) & [MiCode/vendor_qcom_opensource_wlan](https://github.com/MiCode/vendor_qcom_opensource_wlan) (`popsicle-w-oss`).
- [AOSP `kernel/common-modules/wonder`](https://android.googlesource.com/kernel/common-modules/wonder) (`android16-6.12`, GPL-2.0).

---

## Disclaimer

This project is provided strictly for personal research and interoperability testing on devices you own. You are responsible for extracting any proprietary Google or vendor files from official images and complying with applicable software licenses and local regulations.
