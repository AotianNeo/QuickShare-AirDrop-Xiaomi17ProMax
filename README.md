# QuickShare-AirDrop-Xiaomi17ProMax

[![Build (Linux arm64 / Ubuntu 26.04)](https://github.com/AotianNeo/QuickShare-AirDrop-Xiaomi17ProMax/actions/workflows/build.yml/badge.svg)](https://github.com/AotianNeo/QuickShare-AirDrop-Xiaomi17ProMax/actions/workflows/build.yml)
[![Release](https://img.shields.io/github/v/release/AotianNeo/QuickShare-AirDrop-Xiaomi17ProMax)](https://github.com/AotianNeo/QuickShare-AirDrop-Xiaomi17ProMax/releases)

Bidirectional **Google Quick Share <-> Apple AirDrop** interoperability for the **Xiaomi 17 Pro Max** (`2509FPN0BC` / `popsicle`, Snapdragon 8 Elite Gen 5 `SM8850` + `WCN7851`, HyperOS 3).

Everything runs non-destructively with **zero physical partition writes** (RAM-only `.ko` hot-swap + reversible KernelSU `meta-overlayfs` + standalone LSPosed module). No proprietary Google or Xiaomi binaries are redistributed here.

## Tested On

- **Device**: Xiaomi 17 Pro Max (`2509FPN0BC`, `popsicle`, `SM8850` / `WCN7851`)
- **System**: HyperOS 3 (`OS3.0.319.0.WPBCNXM`, Android 16, GKI `6.12.23-android16-5-gd8653a69a3aa-mi-4k`)
- **Environment**: Unlocked bootloader, KernelSU + `meta-overlayfs`, Zygisk Next, LSPosed, SELinux `Enforcing`, GMS `26.49.62`
- **Status**: High-speed bidirectional discovery and file transfer verified (**up to 4.81 MB/s TX / 16.6x faster than baseline**, hardware Block-Ack 80 MHz VHT MCS9 A-MSDU RX, **zero STA Wi-Fi disconnect** on same-channel 5 GHz, and active VPN coexistence)

## What's Included

- **`patches/`** — Qualcomm `qcacld-3.0` / `qca-wifi-host-cmn` AWDL + `wondertap` patches (2x2 VHT MCS9 7x A-MSDU coalescing, Silent AP hardware Block-Ack, 200 us `hrtimer` RX poll, and Peach 1544-byte shared `RXDMA_BUF` multi-subframe A-MSDU fix), AOSP `wonder.ko` adaptation patch, and `dataipa` header patch.
- **`mosey-netfix/`** — Open-source LSPosed module (`v1.2`) fixing HyperOS 3 `NETWORK_FACTORY` permissions, preserving same-channel STA Wi-Fi (`wlan0`) without disconnect/off-channel scan stalls during AirDrop, and bypassing VPN local HTTP proxies for `fe80::/10` traffic.
- **`ksu-module/`** — Reversible KernelSU module scripts, SELinux policy, and XML configs (no proprietary blobs).
- **`scripts/` & `.github/workflows/build.yml`** — Native Linux `arm64` (`ubuntu:26.04` + `clang-19` + `ccache`) build & ABI verification pipeline.

## Installation

1. Download the open-source prebuilt artifacts from [Releases](https://github.com/AotianNeo/QuickShare-AirDrop-Xiaomi17ProMax/releases) (or the latest [GitHub Actions](https://github.com/AotianNeo/QuickShare-AirDrop-Xiaomi17ProMax/actions) artifact).
2. Extract your own Google Pixel 10 Quick Share Extension (Mosey) files as listed in [`ksu-module/README_PAYLOAD.txt`](ksu-module/README_PAYLOAD.txt).
3. Connect your phone over ADB and **hand this repository together with [`docs/TECHNICAL.md`](docs/TECHNICAL.md) to your AI coding agent** (e.g., Antigravity, Claude Code, Codex, Cursor) to assemble the KernelSU module, install `MoseyNetFix`, configure LSPosed scopes, and verify live status on your device.

> If you are on a different kernel version than `6.12.23-android16-5-gd8653a69a3aa-mi-4k`, ask your AI agent to extract your phone's `Module.symvers` / `config.gz` and rebuild with `scripts/ci_build.sh`.

## Documentation

For architecture diagrams, root-cause analyses (BTF `struct module` ABI, HyperOS 3 `NETWORK_FACTORY`, KernelSU `umount`, dual-layer VPN coexistence), manual install steps, local Docker/OrbStack builds, and rollback instructions, see **[`docs/TECHNICAL.md`](docs/TECHNICAL.md)**.

## Credits

- [zxd0980/QuickShare-AirDrop-PLJ110](https://github.com/zxd0980/QuickShare-AirDrop-PLJ110)
- [nullhorizon243/QuickShare-AirDrop-PMA110](https://github.com/nullhorizon243/QuickShare-AirDrop-PMA110)
- [Th0rgal/qualcomm-airdrop](https://github.com/Th0rgal/qualcomm-airdrop)
- [thelok1s/mosey-extended](https://github.com/thelok1s/mosey-extended)
- [MiCode/Xiaomi_Kernel_OpenSource](https://github.com/MiCode/Xiaomi_Kernel_OpenSource) & [AOSP `wonder`](https://android.googlesource.com/kernel/common-modules/wonder)

## License

Original scripts, module files, and `MoseyNetFix` are licensed under **MIT**; kernel driver patches under `patches/` are distributed under **GPL-2.0**. See [`LICENSE`](LICENSE) for full notices.
