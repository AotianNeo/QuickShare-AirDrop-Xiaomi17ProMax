#!/usr/bin/env bash
# Fast native Linux arm64 build & ABI verification pipeline for Xiaomi 17 Pro Max (popsicle).
# Tested inside Ubuntu 26.04 (aarch64) with native clang-19 + lld-19 + ccache + apt Android tools.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK_DIR="${WORK_DIR:-$REPO_ROOT/.ci-work}"
OUT_DIR="${OUT_DIR:-$REPO_ROOT/out}"
JOBS="${JOBS:-$(nproc)}"
LLVM_VER="${LLVM_VER:--19}"

export CCACHE_DIR="${CCACHE_DIR:-$WORK_DIR/ccache}"
export CCACHE_MAXSIZE="${CCACHE_MAXSIZE:-2G}"
export CCACHE_SLOPPINESS="${CCACHE_SLOPPINESS:-time_macros,include_file_mtime,include_file_ctime}"
export CCACHE_COMPRESS=1
export KBUILD_BUILD_USER="builder"
export KBUILD_BUILD_HOST="popsicle-ci"

t0="$(date +%s)"
step_ts() { echo "[+$(( $(date +%s) - t0 ))s] $*"; }

mkdir -p "$WORK_DIR/src" "$OUT_DIR" "$CCACHE_DIR"

step_ts "Host: $(uname -srm), CPUs=$JOBS, clang=$(clang${LLVM_VER} --version | head -n 1)"

# ---------------------------------------------------------------------------
# 1. Fetch public upstream trees in parallel (skipped on cache hit)
# ---------------------------------------------------------------------------
clone_if_missing() {
    local url="$1" branch="$2" dst="$3"
    if [ -d "$dst/.git" ]; then
        step_ts "Cached upstream: $(basename "$dst")"
        return 0
    fi
    rm -rf "$dst"
    git clone --quiet --depth=1 --single-branch --branch "$branch" "$url" "$dst"
    step_ts "Cloned upstream: $(basename "$dst") ($branch)"
}

step_ts "Step 1/6: Ensuring upstream sources (parallel shallow clones)..."
clone_if_missing "https://github.com/MiCode/Xiaomi_Kernel_OpenSource.git" "popsicle-w-oss" "$WORK_DIR/src/Xiaomi_Kernel_OpenSource" &
P1=$!
clone_if_missing "https://github.com/MiCode/vendor_qcom_opensource_wlan.git" "popsicle-w-oss" "$WORK_DIR/src/vendor_qcom_opensource_wlan" &
P2=$!
clone_if_missing "https://github.com/MotorolaMobilityLLC/kernel-msm-techpack-dataipa.git" "MMI-W3WLS36.46-2-9-2" "$WORK_DIR/src/dataipa" &
P3=$!
clone_if_missing "https://android.googlesource.com/kernel/common" "deprecated/android16-6.12-2025-06" "$WORK_DIR/src/common" &
P4=$!
clone_if_missing "https://android.googlesource.com/kernel/common-modules/wonder" "android16-6.12" "$WORK_DIR/src/aosp-wonder" &
P5=$!
wait "$P1" "$P2" "$P3" "$P4" "$P5"

# ---------------------------------------------------------------------------
# 2. Prepare GKI 6.12.23 out-of-tree kbuild-out (skipped on cache hit)
# ---------------------------------------------------------------------------
KOUT="$WORK_DIR/kbuild-out"
KSRC="$WORK_DIR/src/common"
KMAKE_FLAGS=(
    ARCH=arm64
    LLVM="$LLVM_VER"
    LLVM_IAS=1
    LOCALVERSION="-android16-5-gd8653a69a3aa-mi"
)

touch "$KSRC/.scmversion"

if [ ! -f "$KOUT/.prepared_v3" ]; then
    step_ts "Step 2/6: Preparing kbuild-out (GKI 6.12.23 + stock Module.symvers + BTF struct module layout)..."
    rm -rf "$KOUT"
    mkdir -p "$KOUT"
    gzip -dc "$REPO_ROOT/build-meta/config.gz" > "$KOUT/.config"

    "$KSRC/scripts/config" --file "$KOUT/.config" \
        --set-str LOCALVERSION "-4k" \
        --disable LOCALVERSION_AUTO \
        --disable MODULE_SIG \
        --disable MODULE_SIG_ALL \
        --disable TRIM_UNUSED_KSYMS \
        --disable LTO_CLANG_THIN \
        --disable LTO_CLANG_FULL \
        --enable LTO_NONE \
        --disable DEBUG_INFO \
        --disable DEBUG_INFO_DWARF5 \
        --enable DEBUG_INFO_NONE \
        --module CFG80211 \
        --enable NL80211_TESTMODE \
        --module MAC80211 \
        --disable MAC80211_RC_MINSTREL \
        --set-str MAC80211_RC_DEFAULT "" \
        --module QRTR \
        --module QRTR_SMD \
        --module QCOM_QMI_HELPERS \
        --module QCOM_RPROC_COMMON \
        --module ARM_SMMU \
        --module ARM_SMMU_QCOM

    make -C "$KSRC" O="$KOUT" "${KMAKE_FLAGS[@]}" olddefconfig >/dev/null
    make -C "$KSRC" O="$KOUT" "${KMAKE_FLAGS[@]}" -j"$JOBS" modules_prepare >/dev/null

    # Restore CONFIG_DEBUG_INFO_BTF + CONFIG_DEBUG_INFO_BTF_MODULES so struct module
    # keeps stock size=1600 and cleanup_module offset=0x5f8 (avoids [permanent] tag).
    for cfgf in "$KOUT/.config" "$KOUT/include/config/auto.conf"; do
        sed -i '/CONFIG_DEBUG_INFO_BTF/d' "$cfgf"
        printf 'CONFIG_DEBUG_INFO_BTF=y\nCONFIG_DEBUG_INFO_BTF_MODULES=y\n' >> "$cfgf"
    done
    cat >> "$KOUT/include/generated/autoconf.h" <<'EOF'
#ifndef CONFIG_DEBUG_INFO_BTF
#define CONFIG_DEBUG_INFO_BTF 1
#endif
#ifndef CONFIG_DEBUG_INFO_BTF_MODULES
#define CONFIG_DEBUG_INFO_BTF_MODULES 1
#endif
EOF

    cp "$REPO_ROOT/build-meta/Module.symvers" "$KOUT/Module.symvers"
    echo "6.12.23-android16-5-gd8653a69a3aa-mi-4k" > "$KOUT/include/config/kernel.release"
    printf '#define UTS_RELEASE "6.12.23-android16-5-gd8653a69a3aa-mi-4k"\n' > "$KOUT/include/generated/utsrelease.h"
    touch "$KOUT/.prepared_v3"
    step_ts "kbuild-out prepared (utsrelease=$(cat "$KOUT/include/config/kernel.release"))"
else
    cp "$REPO_ROOT/build-meta/Module.symvers" "$KOUT/Module.symvers"
    step_ts "Step 2/6: Reusing cached kbuild-out"
fi

# ---------------------------------------------------------------------------
# 3. Build qca_cld3_peach_v2-awdl.ko + ABI verify (14/14 hard gate)
# ---------------------------------------------------------------------------
step_ts "Step 3/6: Patching and building qca_cld3_peach_v2-awdl.ko (-j$JOBS with ccache)..."
WLAN_BUILD="$WORK_DIR/build-wlan"
rm -rf "$WLAN_BUILD"
# Hardlink copy is instant (~0.1s) and preserves pristine cached upstream
cp -al "$WORK_DIR/src/vendor_qcom_opensource_wlan" "$WLAN_BUILD"

# Break hardlinks on files touched by patches so cached upstream stays untouched
for f in \
    qcacld-3.0/components/target_if/p2p/src/target_if_p2p.c \
    qcacld-3.0/core/hdd/src/wlan_hdd_main.c \
    qcacld-3.0/core/hdd/src/wlan_hdd_nan_datapath.c \
    qcacld-3.0/core/wma/src/wma_data.c \
    qcacld-3.0/core/wma/src/wma_dev_if.c \
    qca-wifi-host-cmn/dp/wifi3.0/monitor/1.0/dp_rx_mon_dest_1.0.c \
    qca-wifi-host-cmn/dp/wifi3.0/monitor/dp_mon_filter.c; do
    cp --remove-destination "$WORK_DIR/src/vendor_qcom_opensource_wlan/$f" "$WLAN_BUILD/$f"
done

patch -s -d "$WLAN_BUILD" -p1 < "$REPO_ROOT/patches/0001-qcacld-3.0-popsicle-awdl-wondertap.patch"
patch -s -d "$WLAN_BUILD" -p1 < "$REPO_ROOT/patches/0002-qca-wifi-host-cmn-popsicle-awdl.patch"

DATAIPA_BUILD="$WORK_DIR/build-dataipa"
rm -rf "$DATAIPA_BUILD"
cp -al "$WORK_DIR/src/dataipa" "$DATAIPA_BUILD"
cp --remove-destination \
    "$WORK_DIR/src/dataipa/drivers/platform/msm/include/linux/ipa_wdi3.h" \
    "$DATAIPA_BUILD/drivers/platform/msm/include/linux/ipa_wdi3.h"
patch -s -d "$DATAIPA_BUILD" -p1 < "$REPO_ROOT/patches/0004-dataipa-wdi3-outstanding-buffers.patch"

ln -sfn ../fw-api "$WLAN_BUILD/qcacld-3.0/api"
ln -sfn ../qca-wifi-host-cmn "$WLAN_BUILD/qcacld-3.0/cmn"

python3 "$REPO_ROOT/scripts/gen_ddk_kbuild_popsicle.py" \
    --qcacld-dir "$WLAN_BUILD/qcacld-3.0" \
    --kernel-src "$KSRC" \
    --soc-repo "$WORK_DIR/src/Xiaomi_Kernel_OpenSource" \
    --kernel-out "$KOUT" \
    --wlan-platform-inc "$WLAN_BUILD/platform/inc" \
    --dataipa-inc "$DATAIPA_BUILD/drivers/platform/msm/include" \
    --extra-inc "$REPO_ROOT/build-meta/extra-inc" \
    --disable-panic-on-bug

make -C "$KOUT" \
    M="$WLAN_BUILD/qcacld-3.0" \
    "${KMAKE_FLAGS[@]}" \
    CC="ccache clang${LLVM_VER}" \
    -j"$JOBS" \
    modules

cp "$WLAN_BUILD/qcacld-3.0/qca_cld3_peach_v2.ko" "$OUT_DIR/qca_cld3_peach_v2-awdl.ko"
llvm-strip${LLVM_VER} --strip-debug "$OUT_DIR/qca_cld3_peach_v2-awdl.ko"

python3 "$REPO_ROOT/scripts/verify_ko_abi_popsicle.py" \
    "$OUT_DIR/qca_cld3_peach_v2-awdl.ko" \
    --stock-json "$REPO_ROOT/build-meta/stock_ko_abi_full.json" \
    --symvers "$REPO_ROOT/build-meta/Module.symvers" \
    --mode peach \
    --out "$OUT_DIR/awdl_abi_report.json"

step_ts "qca_cld3_peach_v2-awdl.ko PASS (14/14 ABI checks)"

# ---------------------------------------------------------------------------
# 4. Build wonder.ko + ABI verify (8/8 hard gate)
# ---------------------------------------------------------------------------
step_ts "Step 4/6: Patching and building wonder.ko..."
WONDER_BUILD="$WORK_DIR/build-wonder"
rm -rf "$WONDER_BUILD"
cp -a "$WORK_DIR/src/aosp-wonder" "$WONDER_BUILD"
patch -s -d "$WONDER_BUILD" -p1 < "$REPO_ROOT/patches/0003-aosp-wonder-popsicle.patch"

make -C "$KOUT" \
    M="$WONDER_BUILD" \
    "${KMAKE_FLAGS[@]}" \
    CC="ccache clang${LLVM_VER}" \
    -j"$JOBS" \
    modules

cp "$WONDER_BUILD/wonder.ko" "$OUT_DIR/wonder.ko"
llvm-strip${LLVM_VER} --strip-debug "$OUT_DIR/wonder.ko"

python3 "$REPO_ROOT/scripts/verify_ko_abi_popsicle.py" \
    "$OUT_DIR/wonder.ko" \
    --stock-json "$REPO_ROOT/build-meta/stock_ko_abi_full.json" \
    --symvers "$REPO_ROOT/build-meta/Module.symvers" \
    --mode wonder \
    --out "$OUT_DIR/wonder_abi_report.json"

step_ts "wonder.ko PASS (8/8 ABI checks)"

# ---------------------------------------------------------------------------
# 5. Build native static ARM64 nearby-flag
# ---------------------------------------------------------------------------
step_ts "Step 5/6: Building static arm64 nearby-flag..."
gcc -O2 -Wall -Wextra -static "$REPO_ROOT/native/nearby-flag.c" -lz -o "$OUT_DIR/nearby-flag-arm64"
strip "$OUT_DIR/nearby-flag-arm64"
file "$OUT_DIR/nearby-flag-arm64"

# ---------------------------------------------------------------------------
# 6. Build MoseyNetFix-v1.1.apk
# ---------------------------------------------------------------------------
step_ts "Step 6/6: Building MoseyNetFix-v1.1.apk..."
BUILD_DIR="$WORK_DIR/mosey-netfix-build" "$REPO_ROOT/mosey-netfix/build.sh" "$OUT_DIR/MoseyNetFix-v1.1.apk"

# ---------------------------------------------------------------------------
# Summary & checksums
# ---------------------------------------------------------------------------
(cd "$OUT_DIR" && sha256sum qca_cld3_peach_v2-awdl.ko wonder.ko MoseyNetFix-v1.1.apk nearby-flag-arm64 > SHA256SUMS.txt)
cat "$OUT_DIR/SHA256SUMS.txt"
ccache -s || true
step_ts "ALL BUILDS AND ABI CHECKS PASSED!"
