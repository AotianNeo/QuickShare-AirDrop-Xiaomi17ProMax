#!/usr/bin/env python3
"""Verify built popsicle qca_cld3_peach_v2.ko or wonder.ko ABI against stock Xiaomi 17 Pro Max."""
import argparse
import json
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import verify_ko_abi


def get_this_module_relocs(ko_path: Path) -> dict[str, int]:
    out = subprocess.check_output(["readelf", "-rW", str(ko_path)], text=True)
    relocs: dict[str, int] = {}
    in_sec = False
    for line in out.splitlines():
        if line.startswith("Relocation section '"):
            in_sec = "'.rela.gnu.linkonce.this_module'" in line
            continue
        if in_sec:
            parts = line.split()
            if len(parts) >= 5 and parts[2].startswith("R_AARCH64_"):
                relocs[parts[4]] = int(parts[0], 16)
    return relocs


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("ko", type=Path)
    ap.add_argument("--stock-json", type=Path, required=True)
    ap.add_argument("--symvers", type=Path, required=True)
    ap.add_argument("--mode", choices=["peach", "wonder"], default="peach")
    ap.add_argument("--out", type=Path)
    args = ap.parse_args()

    built = verify_ko_abi.parse_ko(args.ko)
    tm_relocs = get_this_module_relocs(args.ko)
    built["this_module_relocs"] = {k: hex(v) for k, v in tm_relocs.items()}
    stock = json.loads(args.stock_json.read_text())
    symvers = verify_ko_abi.load_symvers(args.symvers)

    stock_vermagic = stock["vermagic"]
    unknown_syms = sorted(k for k in built["versions"] if k not in symvers)
    crc_mismatches = {
        k: {"built": built["versions"][k], "symvers": symvers[k]}
        for k in built["versions"]
        if k in symvers and built["versions"][k] != symvers[k]
    }
    stock_versions = {k: f"0x{int(v, 16):08x}" for k, v in stock["versions"].items()}
    stock_crc_mismatches = {
        k: {"built": built["versions"][k], "stock": stock_versions[k]}
        for k in built["versions"]
        if k in stock_versions and built["versions"][k] != stock_versions[k]
    }
    extra_vs_stock = sorted(set(built["versions"]) - set(stock_versions))
    missing_vs_stock = sorted(set(stock_versions) - set(built["versions"]))

    # On Android GKI 6.12 with CONFIG_MODVERSIONS, vermagic prefix "6.12.23-android16-5" + "SMP preempt mod_unload modversions aarch64" must match.
    built_vm_ok = (
        built["vermagic"].startswith("6.12.23-android16-5")
        and built["vermagic"].endswith("SMP preempt mod_unload modversions aarch64")
    )

    if args.mode == "peach":
        checks = {
            "vermagic_exact_or_kmi_match": built_vm_ok,
            "vermagic_exact_match": built["vermagic"] == stock_vermagic,
            "name_match": built["name"] == "qca_cld3_peach_v2",
            "this_module_size_1600": built["this_module_size"] == 1600,
            "this_module_name_offset_24": built["this_module_name_offset"] == 24,
            "this_module_init_offset_0x188": tm_relocs.get("init_module") == 0x188,
            "this_module_exit_offset_0x5f8": tm_relocs.get("cleanup_module") == 0x5f8,
            "zero_unknown_symbols": len(unknown_syms) == 0,
            "zero_symvers_crc_mismatches": len(crc_mismatches) == 0,
            "zero_stock_crc_mismatches": len(stock_crc_mismatches) == 0,
            "zero_cfi_external_symbols": len(built["cfi_undefined"]) == 0,
            "cfg80211_ops_size_1048": built["symbol_sizes"].get("wlan_hdd_cfg80211_ops") == [1048],
            "wlan_drv_ops_sizes_144_720": built["symbol_sizes"].get("wlan_drv_ops") == [144, 720],
            "pld_pcie_ops_size_168": built["symbol_sizes"].get("pld_pcie_ops") == [168],
        }
    else:
        checks = {
            "vermagic_kmi_match": built_vm_ok,
            "this_module_size_1600": built["this_module_size"] == 1600,
            "this_module_name_offset_24": built["this_module_name_offset"] == 24,
            "this_module_init_offset_0x188": tm_relocs.get("init_module") == 0x188,
            "this_module_exit_offset_0x5f8": tm_relocs.get("cleanup_module") == 0x5f8,
            "zero_unknown_symbols": len(unknown_syms) == 0,
            "zero_symvers_crc_mismatches": len(crc_mismatches) == 0,
            "zero_cfi_external_symbols": len(built["cfi_undefined"]) == 0,
        }

    passed = all(checks.values())
    report = {
        "status": "PASS" if passed else "FAIL",
        "checks": checks,
        "built": {k: v for k, v in built.items() if k != "versions"},
        "unknown_symbols": unknown_syms,
        "symvers_crc_mismatches": crc_mismatches,
        "stock_crc_mismatches": stock_crc_mismatches,
        "extra_symbols_vs_stock": extra_vs_stock,
        "missing_symbols_vs_stock": missing_vs_stock,
    }
    text = json.dumps(report, indent=2) + "\n"
    if args.out:
        args.out.write_text(text)
    print(text, end="")
    return 0 if passed else 1


if __name__ == "__main__":
    sys.exit(main())
