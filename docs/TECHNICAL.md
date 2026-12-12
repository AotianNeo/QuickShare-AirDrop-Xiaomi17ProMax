# Technical Architecture & Build Guide

This document holds the full engineering write-up, root-cause analyses, repository layout, manual installation/verification commands, and source-build instructions for **QuickShare-AirDrop-Xiaomi17ProMax**.

---

## Verified Environment

| Component | Verified Value |
| --- | --- |
| Device | Xiaomi 17 Pro Max (`2509FPN0BC`, `popsicle`) |
| SoC / WLAN | Qualcomm Snapdragon 8 Elite Gen 5 (`SM8850` / `canoe`) + `WCN7851` (`peach_v2`) |
| OS | HyperOS 3 (`OS3.0.319.0.WPBCNXM`, Android 16 / SDK 36 / `BP2A.250605.031.A3`) |
| Kernel | GKI `6.12.23-android16-5` (`vermagic: 6.12.23-android16-5-gd8653a69a3aa-mi-4k SMP preempt mod_unload modversions aarch64`) |
| Stock WLAN Driver | `qca_cld3_peach_v2.ko` (`5.2.1.137C`) |
| Root / Hooks | Unlocked bootloader, KernelSU + `meta-overlayfs`, Zygisk Next, LSPosed, SELinux `Enforcing` |
| GMS | Google Play Services `26.49.62` (Phenotype Flag `45704091` enabled) |
| Interop Result | Bidirectional discovery and file transfer verified (Xiaomi 17 Pro Max <-> Apple devices) |

### Non-Destructive Design (Zero Partition Writes)

- Never flashes or modifies `/boot`, `/vendor`, or `/vendor_dlkm`.
- Both kernel modules (`qca_cld3_peach_v2-awdl.ko` and `wonder.ko`) are hot-swapped strictly in RAM at boot via `service.sh`.
- Vendor and product overlays are applied strictly via reversible KernelSU `meta-overlayfs`.
- `MoseyNetFix` is a standalone, reversible LSPosed APK. Uninstalling the KernelSU module and APK restores 100% stock HyperOS 3 on reboot.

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

- **`[permanent]` module trap**: Building out-of-tree without `CONFIG_DEBUG_INFO_BTF_MODULES=y` shifted `struct module`'s `.exit` offset by 24 bytes (`0x5e0` instead of stock `0x5f8`), causing the stock kernel to mark the loaded module `[permanent]` (non-unloadable). Explicitly injecting `CONFIG_DEBUG_INFO_BTF=y` and `CONFIG_DEBUG_INFO_BTF_MODULES=y` in `.config` / `auto.conf` / `autoconf.h` restores exact stock offsets (`init_module=0x188`, `cleanup_module=0x5f8`, `sizeof(struct module)=1600`).
- **IPA / SMMU mismatch**: Compiling without `-DCONFIG_QCOM_IOMMU_UTIL=1` and `CONFIG_ARM_SMMU=m` omitted `qcom_iommu_get_mappings_configuration` in `cds_smmu_mem_map_setup`. `scripts/gen_ddk_kbuild_popsicle.py` injects the exact stock macro set and `scripts/verify_ko_abi_popsicle.py` enforces 14 ABI invariants before deployment (zero unknown symbols, zero CRC mismatches, zero kCFI mismatches; verified 1,075/1,075 `peach_v2` and 4/4 `wonder` kCFI type hashes bit-for-bit identical between Ubuntu 26.04 native `arm64` `clang-19` and AOSP `clang-r536225`).

### 2. Porting Qualcomm AWDL & `wondertap` Bridge to `5.2.1.137C` + AOSP `wonder.ko`

- Ported `Th0rgal/qualcomm-airdrop` AWDL patches to Xiaomi `MiCode/vendor_qcom_opensource_wlan` (`popsicle-w-oss`, commit `36df473`, driver `5.2.1.137C`), adding RTNL-safe `hdd_awdl_ndi_create`/`destroy`, `wlan_hdd_wondertap.h` (`auxiliary_bus` `qca_cld3_peach_v2.wondertap.0`), `wma_awdl_bridge_set_tx_rate()`, and relaxed QoS Data frame control (`(fc & 0x00fc) == 0x0088`) supporting pre-built A-MSDU up to 7935 bytes.
- Adapted AOSP `android16-6.12` `wonder.ko` (commit `3eefafe`): bound to `qca_cld3_peach_v2.wondertap` / `awdlmon0`, forced `IEEE80211_HW_HAS_RATE_CONTROL` (stock Android `mac80211.ko` ships without `minstrel`), reserved `WONDER_TX_ROOM` headroom with `skb_cow_head`, and compiled with `-DWONDER_NO_DEBUGFS`.

### 3. HyperOS 3 `NETWORK_FACTORY` Signature/Role Restriction (`MoseyNetFix`)

- On Xiaomi HyperOS 3 (`BP2A.250605`), `android.permission.NETWORK_FACTORY` is defined as `signature|role` (exclusively held by `SYSTEM_BLUETOOTH_STACK` / `com.android.bluetooth`). Static `privapp-permissions-mosey.xml` entries cannot grant it, causing `MoseyApp` to crash with `SecurityException: Requires NETWORK_FACTORY` when registering `mosey0`.
- `mosey-netfix/` solves this without modifying `framework-res.apk` or Bluetooth: in `system_server`, it hooks `android.app.ContextImpl.checkPermission` (wrapping `getApplicationInfo()` in `Binder.clearCallingIdentity()`) and grants `NETWORK_FACTORY` and `CREATE_APP_SPECIFIC_NETWORK` exclusively to `com.google.android.mosey`.

### 4. KernelSU `umount modules` Namespace Visibility

- KernelSU's default `umount modules` unmounts `/product/priv-app/MoseyApp/base.apk` from non-root app mount namespaces, making the APK invisible to `com.google.android.mosey` and GMS.
- `ksu-module/service.sh` automatically installs the identical Google-signed split APKs as a package update into `/data/app` over the `/product/priv-app/MoseyApp` stub (`pm install-create -r -d`), preserving `SYSTEM|PRIVILEGED|UPDATED_SYSTEM_APP` while keeping KernelSU `umount` fully enabled.

### 5. SELinux `Enforcing` & OTA-Safe `vendor_service_contexts` Merge

- `ksu-module/customize.sh` dynamically reads the device's live `/vendor/etc/selinux/vendor_service_contexts` during installation and appends only the single `com.google.pixel.moseyservice.IMoseyService/default` entry, preventing vendor HAL regressions across HyperOS OTAs.
- `ksu-module/sepolicy.rule` is validated by `ksud sepolicy check` and includes `appdomain <-> ksu` Binder rules so `mosey_server` operates cleanly under SELinux `Enforcing`.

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
├── .github/workflows/build.yml                        # Native Linux arm64 (ubuntu:26.04) CI pipeline
├── build-meta/                                        # Stock KMI metadata (Module.symvers, config.gz, ABI JSON, hwid.h)
├── docs/TECHNICAL.md                                  # This technical deep-dive & manual guide
├── patches/
│   ├── 0001-qcacld-3.0-popsicle-awdl-wondertap.patch  # MiCode popsicle-w-oss (36df473) qcacld-3.0 patch
│   ├── 0002-qca-wifi-host-cmn-popsicle-awdl.patch     # MiCode popsicle-w-oss (36df473) monitor filter patch
│   ├── 0003-aosp-wonder-popsicle.patch                # AOSP android16-6.12 wonder (3eefafe) patch
│   └── 0004-dataipa-wdi3-outstanding-buffers.patch    # dataipa ipa_wdi_get_outstanding_buffers header decl
├── scripts/
│   ├── Dockerfile.kbuild                              # Ubuntu 26.04 native arm64 build container
│   ├── ci_build.sh                                    # End-to-end build + 14/14 & 8/8 ABI verification
│   ├── gen_ddk_kbuild_popsicle.py                     # Bazel ddk_module -> Kbuild generator for peach-v2
│   ├── verify_ko_abi.py                               # ELF/CRC/vermagic parser (from qualcomm-airdrop)
│   ├── verify_ko_abi_popsicle.py                      # 14-point ABI verifier for popsicle modules
│   └── package_ksu_module.sh                          # KernelSU module zip assembler
├── ksu-module/
│   ├── module.prop
│   ├── customize.sh                                   # Dynamic vendor_service_contexts merge + SELinux labels
│   ├── service.sh                                     # RAM .ko swap, MoseyApp overlay, IPv6 rules, mosey_server, flag
│   ├── uninstall.sh
│   ├── sepolicy.rule
│   ├── README_PAYLOAD.txt
│   └── system/                                        # Open-source XML permission / VINTF manifests only
├── mosey-netfix/
│   ├── AndroidManifest.xml
│   ├── build.sh                                       # Standalone CLI APK builder (Android SDK or Ubuntu apt)
│   ├── assets/xposed_init
│   ├── res/values/arrays.xml
│   ├── src/com/xiaomi/moseynetfix/MoseyNetFixHook.java
│   └── stubs/                                         # Compile-only Xposed API stubs
├── native/
│   ├── nearby-flag.c                                  # GMS Phenotype Flag 45704091 patcher (from PMA110)
│   └── zlib-LICENSE.txt
└── reports/
    ├── awdl_abi_report.json                           # 14/14 PASS ABI verification report
    └── wonder_abi_report.json                         # 8/8 PASS ABI verification report
```

---

## Manual Installation & Verification

### 1. Assemble the KernelSU Module Zip

Prepare your own extracted Google Pixel 10 Mosey files matching `ksu-module/README_PAYLOAD.txt` and assemble the module:

```bash
./scripts/package_ksu_module.sh \
  --awdl-ko ./qca_cld3_peach_v2-awdl.ko \
  --wonder-ko ./wonder.ko \
  --nearby-flag ./nearby-flag-arm64 \
  --mosey-dir /path/to/pixel-mosey-payload \
  --out ./quickshare-airdrop-popsicle-v1.0.0.zip
```

### 2. Flash & Enable LSPosed Module

1. Flash `quickshare-airdrop-popsicle-v1.0.0.zip` in **KernelSU Manager**.
2. Install `MoseyNetFix-v1.1.apk`.
3. In **LSPosed Manager**, enable **MoseyNetFix (Xiaomi AirDrop)** with scope:
   - `System Framework` (`system`)
   - `Quick Share extension` (`com.google.android.mosey`)
4. Reboot and unlock the lock screen (required for FBE CE storage unlock before `service.sh` checks GMS Phenotype Flag `45704091`).

### 3. Live Verification Commands

```bash
adb shell "su -c '
lsmod | grep -E \"^(qca_cld3|wonder)\"
service check com.google.pixel.moseyservice.IMoseyService/default
/system/bin/ip -6 rule show | grep -E \"10500|10501\"
tail -n 20 /data/adb/quickshare-airdrop/service.log
'"
```

Expected:
- Both `qca_cld3_peach_v2` and `wonder` loaded without `[permanent]`.
- `Service com.google.pixel.moseyservice.IMoseyService/default: found`.
- IPv6 rules `10500` (`fe80::/10 goto 16000`) and `10501` (`ff02::/16 goto 16000`) active.
- `GMS Phenotype Flag 45704091 status=enabled`.

---

## Building from Source (Ubuntu 26.04 ARM64 Container)

Everything (both `.ko` modules + 14/14 & 8/8 ABI verification + `nearby-flag-arm64` + `MoseyNetFix-v1.1.apk`) builds natively inside an `ubuntu:26.04` `linux/arm64` container (OrbStack / Docker / GitHub Actions `ubuntu-24.04-arm`):

```bash
docker build --platform linux/arm64 -t popsicle-ci-u2604:arm64 -f scripts/Dockerfile.kbuild scripts
mkdir -p out
docker run --rm --platform linux/arm64 \
  -v "$PWD:/repo:ro" \
  -v "$PWD/out:/out" \
  -v popsicle-ci-work:/ci-work \
  -e WORK_DIR=/ci-work \
  -e OUT_DIR=/out \
  popsicle-ci-u2604:arm64 \
  bash /repo/scripts/ci_build.sh
```

> **Note**: If your Xiaomi 17 Pro Max runs a different kernel build than `6.12.23-android16-5-gd8653a69a3aa-mi-4k`, replace `build-meta/Module.symvers`, `build-meta/config.gz`, and `build-meta/stock_ko_abi_full.json` with extracts from your device before building.

---

## Rollback

1. Disable or uninstall **Quick Share <-> AirDrop (Xiaomi 17 Pro Max)** in KernelSU Manager (`uninstall.sh` cleans `/data/adb/quickshare-airdrop` and removes the IPv6 rules).
2. Uninstall **MoseyNetFix (Xiaomi AirDrop)** (`com.xiaomi.moseynetfix`).
3. Reboot. The untouched stock `/vendor_dlkm/lib/modules/qca_cld3_peach_v2.ko` loads automatically.
