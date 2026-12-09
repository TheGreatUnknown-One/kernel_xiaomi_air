#!/usr/bin/env bash

set -eo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Resolve workspace root the same way as AirStorm-air_build.sh
if [ -n "${ROOT_DIR:-}" ] && [ -d "$ROOT_DIR" ]; then
    :
elif [ -f "$SCRIPT_DIR/../build/build.sh" ] && [ -d "$SCRIPT_DIR/../vendor/mediatek/kernel_modules" ] && [ -d "$SCRIPT_DIR/../kernel-5.15" ]; then
    ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
else
    EXISTING_REPO_ROOT=""
    CHECK_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
    while [ "$CHECK_DIR" != "/" ]; do
        if [ -d "$CHECK_DIR/.repo" ]; then
            EXISTING_REPO_ROOT="$CHECK_DIR"
            break
        fi
        CHECK_DIR="$(dirname "$CHECK_DIR")"
    done

    if [ -n "$EXISTING_REPO_ROOT" ]; then
        ROOT_DIR="$EXISTING_REPO_ROOT"
    else
        ROOT_DIR="$SCRIPT_DIR/workspace"
    fi
fi

OUT_BASE="${OUT_DIR:-$ROOT_DIR/out/android13-5.15}"
DIST="$OUT_BASE/dist"
STAGING="$OUT_BASE/staging/lib/modules"
OUT="$OUT_BASE/nethunter_modules"
ZIP="$OUT_BASE/nethunter_modules.zip"
AK3_DIR=""
DO_UPLOAD=1

while [ "$#" -gt 0 ]; do
    case "$1" in
        --no-upload)
            DO_UPLOAD=0
            shift
            ;;
        --zip)
            ZIP="$2"
            shift 2
            ;;
        --ak3-dir)
            AK3_DIR="$2"
            shift 2
            ;;
        -h|--help)
            echo "Usage: $0 [--no-upload] [--zip <output.zip>] [--ak3-dir <AnyKernel3_dir>]"
            exit 0
            ;;
        *)
            echo "ERROR: Unknown argument: $1" >&2
            exit 1
            ;;
    esac
done

if [ ! -d "$DIST" ]; then
    echo "ERROR: Dist directory not found: $DIST" >&2
    exit 1
fi

if [ ! -d "$STAGING" ]; then
    echo "ERROR: Staging modules directory not found: $STAGING" >&2
    exit 1
fi

# Resolve exact kernel release / metadata dir for the latest build
KERNEL_RELEASE=""
for krel_file in "$OUT_BASE"/kernel-*/include/config/kernel.release "$OUT_BASE"/include/config/kernel.release; do
    if [ -f "$krel_file" ]; then
        KERNEL_RELEASE="$(tr -d '[:space:]' < "$krel_file")"
        if [ -n "$KERNEL_RELEASE" ] && [ -f "$STAGING/$KERNEL_RELEASE/modules.dep" ]; then
            META_DIR="$STAGING/$KERNEL_RELEASE"
            break
        fi
    fi
done

if [ -z "${META_DIR:-}" ]; then
    DEP_FILE=$(find "$STAGING" -name modules.dep -printf '%T@ %p\n' 2>/dev/null | sort -rn | head -1 | cut -d' ' -f2-)
    if [ -z "$DEP_FILE" ]; then
        DEP_FILE=$(find "$STAGING" -name modules.dep 2>/dev/null | head -1)
    fi
    if [ -z "$DEP_FILE" ]; then
        echo "ERROR: modules.dep not found under $STAGING" >&2
        exit 1
    fi
    META_DIR="$(dirname "$DEP_FILE")"
fi

KREL="$(basename "$META_DIR")"

if [ -n "$AK3_DIR" ]; then
    AK3_NH_DIR="$AK3_DIR/nh_modules"
    AK3_KO_DIR="$AK3_NH_DIR/ko"
    echo "[*] Cleaning AnyKernel3 module staging dir: $AK3_NH_DIR"
    rm -rf "$AK3_NH_DIR"
    mkdir -p "$AK3_KO_DIR"
    COPY_DEST="$AK3_KO_DIR"
else
    mkdir -p "$OUT" "$(dirname "$ZIP")"
    echo "[*] Cleaning output..."
    rm -rf "${OUT:?}"/*
    rm -f "$ZIP"
    COPY_DEST="$OUT"
fi

echo "[*] Workspace root: $ROOT_DIR"
echo "[*] Metadata dir:   $META_DIR"

# Core & hardware NetHunter modules in dependency load order
MODULES=(
    # Core WiFi stack
    cfg80211.ko
    mac80211.ko
    # Atheros
    ath.ko
    ath9k_hw.ko
    ath9k_common.ko
    ath9k_htc.ko
    carl9170.ko
    # ZyDAS
    zd1211rw.ko
    # Ralink
    crc-itu-t.ko
    rt2x00lib.ko
    rt2x00usb.ko
    rt2800lib.ko
    rt2500usb.ko
    rt73usb.ko
    rt2800usb.ko
    # MediaTek USB Wi-Fi
    mt7601u.ko
    mt76.ko
    mt76-usb.ko
    mt76-connac-lib.ko
    mt76x02-lib.ko
    mt76x02-usb.ko
    mt76x0-common.ko
    mt76x0u.ko
    mt76x2-common.ko
    mt76x2u.ko
    mt7615-common.ko
    mt7663-usb-sdio-common.ko
    mt7663u.ko
    # Realtek
    eeprom_93cx6.ko
    rtl8187.ko
    rtl8xxxu.ko
    rtlwifi.ko
    rtl_usb.ko
    rtl8192c-common.ko
    rtl8192cu.ko
    # Bluetooth USB
    btintel.ko
    btrtl.ko
    btusb.ko
    bcm203x.ko
    bpa10x.ko
    bfusb.ko
    # SDR
    airspy.ko
    hackrf.ko
    # CAN Bus
    vcan.ko
    slcan.ko
    gs_usb.ko
    peak_usb.ko
    kvaser_usb.ko
    ems_usb.ko
    usb_8dev.ko
    mcp251x.ko
    # USB Serial
    ch341.ko
    cp210x.ko
    ftdi_sio.ko
    pl2303.ko
)

# Optional out-of-tree Realtek modules if built into DIST
OPTIONAL_MODULES=(
    rtl8188eu.ko
    8812au.ko
    rtl8812au.ko
    88x2bu.ko
    rtl88x2bu.ko
)

# GPU OC (1072 MHz MT6835M), thermal fixes, and ZRAM (LZ4KD) modules to auto-load
GPU_THERMAL_MODULES=(
    mtk-mbox.ko
    mtk_rpmsg_mbox.ko
    mtk_tinysys_ipi.ko
    pmic_lbat_service.ko
    pmic_lvsys_notify.ko
    mtk_mdpm.ko
    mtk_low_battery_throttling.ko
    mtk_dynamic_loading_throttling.ko
    mtk_pbm.ko
    mtk_battery_oc_throttling.ko
    mtk_bp_thl.ko
    gpueb.ko
    mtk_gpu_hal.ko
    mtk_gpufreq_wrapper.ko
    mtk_gpufreq_mt6835.ko
    board_temp.ko
    charger_cooling.ko
    zsmalloc.ko
    zram.ko
)

# Stock HyperOS 2 modules whose ABI differs from OSS (held when Xiaomi stock-only modules exist)
XIAOMI_ABI_HOLD_MODULES=(
    aee_rs.ko
    blocktag.ko
    charger_class.ko
    clkbuf.ko
    cqhci.ko
    dsi_panel_c3v_35_03_0b_hd_vdo.ko
    dsi_panel_c3v_43_02_0a_hd_vdo.ko
    dsi_panel_c3v_43_02_0c_hd_vdo.ko
    dsi_panel_c3v_46_02_0c_hd_vdo.ko
    dsi_panel_c3v_null_hd_vdo.ko
    extcon-mtk-usb.ko
    leds-mtk-disp.ko
    leds-mtk-pwm.ko
    leds-mtk.ko
    mediatek-drm-gateic.ko
    mediatek-drm-panel-drv.ko
    mediatek-drm.ko
    mi-memory.ko
    mi_rmap_efficiency.ko
    miev.ko
    mt6375-battery.ko
    mt6377-battery.ko
    mt6377-clkbuf.ko
    mtk-dvfsrc-helper.ko
    mtk-mmc-dbg.ko
    mtk-mmc.ko
    mtk-mml.ko
    mtk_charger_framework.ko
    mtk_chg_type_det.ko
    mtk_panel_ext.ko
    mtk_pd_adapter.ko
    mtk_pd_charging.ko
    mtu3.ko
    perf_helper.ko
    rpmb-mtk.ko
    rt_pd_manager.ko
    sc8989x_charger.ko
    tcpc_class.ko
    tcpc_rt1711h.ko
    tcpci_late_sync.ko
    ufs-mediatek-dbg.ko
    ufs-mediatek-mod.ko
    usb_boost.ko
    xm_smart_chg.ko
)

read_list_items() {
    sed -e 's/#.*//' -e 's/[[:space:]]//g' -e '/^$/d' "$1"
}

if [ -n "$AK3_DIR" ] && [ -d "$AK3_DIR/modules" ]; then
    echo "[*] Loading module lists from $AK3_DIR/modules..."
    [ -f "$AK3_DIR/modules/modules.list.nethunter" ] && \
        mapfile -t MODULES < <(read_list_items "$AK3_DIR/modules/modules.list.nethunter")
    [ -f "$AK3_DIR/modules/modules.list.nethunter_optional" ] && \
        mapfile -t OPTIONAL_MODULES < <(read_list_items "$AK3_DIR/modules/modules.list.nethunter_optional")
    [ -f "$AK3_DIR/modules/modules.list.gpu_thermal" ] && \
        mapfile -t GPU_THERMAL_MODULES < <(read_list_items "$AK3_DIR/modules/modules.list.gpu_thermal")
    [ -f "$AK3_DIR/modules/xiaomi_hold.list" ] && \
        mapfile -t XIAOMI_ABI_HOLD_MODULES < <(read_list_items "$AK3_DIR/modules/xiaomi_hold.list")
fi

echo "[*] Kernel release: $KREL"
echo "[*] Copying modules..."

MODINFO_BIN=$(command -v modinfo 2>/dev/null || true)
if [ -z "$MODINFO_BIN" ]; then
    for cand in /usr/sbin/modinfo /sbin/modinfo; do
        if [ -x "$cand" ]; then
            MODINFO_BIN="$cand"
            break
        fi
    done
fi

get_mod_vermagic() {
    local ko="$1" vm=""
    if [ -n "$MODINFO_BIN" ]; then
        vm=$("$MODINFO_BIN" -F vermagic "$ko" 2>/dev/null || true)
    fi
    if [ -z "$vm" ] && command -v strings >/dev/null 2>&1; then
        vm=$(strings "$ko" 2>/dev/null | sed -n 's/^vermagic=//p' | head -n1 || true)
    fi
    printf '%s' "$vm"
}

vermagic_matches_krel() {
    local vm="$1"
    case "$vm" in
        "$KREL "*) return 0 ;;
        *) return 1 ;;
    esac
}

find_fresh_ko() {
    local mod="$1" cand vm
    while IFS= read -r cand; do
        [ -f "$cand" ] || continue
        vm=$(get_mod_vermagic "$cand")
        if vermagic_matches_krel "$vm"; then
            printf '%s\n' "$cand"
            return 0
        fi
        if [ -z "$vm" ] && [ -z "$MODINFO_BIN" ] && ! command -v strings >/dev/null 2>&1; then
            printf '%s\n' "$cand"
            return 0
        fi
    done < <(
        find "$DIST" -maxdepth 2 -type f -name "$mod" 2>/dev/null
        find "$META_DIR" -type f -name "$mod" 2>/dev/null
    )
    return 1
}

MISSING_REQUIRED=0
LOADED_LIST=()
STAGED_LOAD_KOS=()
ALL_STAGED_KOS=()
declare -A STAGED_SET

stage_ko() {
    local src="$1"
    local name
    name="$(basename "$src")"
    if [ -n "${STAGED_SET[$name]:-}" ]; then
        return 0
    fi
    cp -a "$src" "$COPY_DEST/$name"
    chmod 644 "$COPY_DEST/$name"
    STAGED_SET["$name"]=1
    ALL_STAGED_KOS+=("$name")
}

for mod in "${MODULES[@]}"; do
    found=$(find_fresh_ko "$mod" || true)
    if [ -n "$found" ]; then
        echo "  + $(basename "$found")"
        stage_ko "$found"
        LOADED_LIST+=("${mod%.ko}")
        STAGED_LOAD_KOS+=("$mod")
    else
        echo "  ! Missing required module (or vermagic != $KREL): $mod" >&2
        MISSING_REQUIRED=$((MISSING_REQUIRED + 1))
    fi
done

for mod in "${OPTIONAL_MODULES[@]}"; do
    found=$(find_fresh_ko "$mod" || true)
    if [ -n "$found" ]; then
        echo "  + $(basename "$found") (optional)"
        stage_ko "$found"
        LOADED_LIST+=("${mod%.ko}")
        STAGED_LOAD_KOS+=("$mod")
    fi
done

if [ -n "$AK3_DIR" ]; then
    for mod in "${GPU_THERMAL_MODULES[@]}"; do
        found=$(find_fresh_ko "$mod" || true)
        if [ -n "$found" ]; then
            echo "  + $(basename "$found") (gpu/thermal)"
            stage_ko "$found"
            STAGED_LOAD_KOS+=("$mod")
        else
            echo "  ! Missing GPU/thermal module (or vermagic != $KREL): $mod" >&2
            MISSING_REQUIRED=$((MISSING_REQUIRED + 1))
        fi
    done

    STALE_SKIPPED=0
    while IFS= read -r ko_path; do
        [ -f "$ko_path" ] || continue
        ko_name="$(basename "$ko_path")"
        [ -n "${STAGED_SET[$ko_name]:-}" ] && continue
        vm=$(get_mod_vermagic "$ko_path")
        if vermagic_matches_krel "$vm" || { [ -z "$vm" ] && [ -z "$MODINFO_BIN" ] && ! command -v strings >/dev/null 2>&1; }; then
            stage_ko "$ko_path"
        else
            echo "  ! Skipping stale module ($ko_name: vermagic='$vm', expected '$KREL ...')" >&2
            STALE_SKIPPED=$((STALE_SKIPPED + 1))
        fi
    done < <(
        find "$DIST" -maxdepth 2 -type f -name '*.ko' 2>/dev/null | sort
        find "$META_DIR" -type f -name '*.ko' 2>/dev/null | sort
    )

    if [ "$STALE_SKIPPED" -gt 0 ]; then
        echo "  ! Skipped $STALE_SKIPPED stale module(s) not matching $KREL" >&2
    fi

    # Strip debug symbols from unsigned modules (preserves .modinfo, __versions, symtab, and signed .ko trailers)
    if ! grep -q '^CONFIG_MODULE_SIG_ALL=y$' "$OUT_BASE"/*/.config "$OUT_BASE"/.config 2>/dev/null; then
        STRIP_BIN="${STRIP:-}"
        if [ -z "$STRIP_BIN" ] || [ ! -x "$STRIP_BIN" ]; then
            for cand in \
                "$ROOT_DIR/tc/zyc_clang/bin/llvm-strip" \
                "$(command -v llvm-strip 2>/dev/null || true)" \
                "$(command -v aarch64-linux-gnu-strip 2>/dev/null || true)"
            do
                if [ -n "$cand" ] && [ -x "$cand" ]; then
                    STRIP_BIN="$cand"
                    break
                fi
            done
        fi
        if [ -n "$STRIP_BIN" ] && [ -x "$STRIP_BIN" ] && [ "${#ALL_STAGED_KOS[@]}" -gt 0 ]; then
            STRIP_LIST=()
            for ko in "$AK3_KO_DIR"/*.ko; do
                [ -f "$ko" ] || continue
                if tail -c 40 "$ko" 2>/dev/null | grep -aq '~Module signature appended~'; then
                    continue
                fi
                STRIP_LIST+=("$ko")
            done
            if [ "${#STRIP_LIST[@]}" -gt 0 ]; then
                echo "[*] Stripping debug info from ${#STRIP_LIST[@]} unsigned module(s) with $STRIP_BIN..."
                "$STRIP_BIN" --strip-debug "${STRIP_LIST[@]}"
            fi
        fi
    fi

    echo "  + Staged ${#ALL_STAGED_KOS[@]} total built modules for AnyKernel3"
fi

if [ "$MISSING_REQUIRED" -gt 0 ]; then
    echo "ERROR: $MISSING_REQUIRED required module(s) missing from $DIST" >&2
    exit 1
fi

if [ -n "$AK3_DIR" ]; then
    echo "[*] Generating AnyKernel3 module metadata..."
    printf '%s\n' "${STAGED_LOAD_KOS[@]}" > "$AK3_NH_DIR/modules.load"
    printf '%s\n' "${ALL_STAGED_KOS[@]}" | LC_ALL=C sort -u > "$AK3_NH_DIR/modules.all"
    printf '%s\n' "${XIAOMI_ABI_HOLD_MODULES[@]}" > "$AK3_NH_DIR/xiaomi_hold.list"
    printf '%s\n' "$KREL" > "$AK3_NH_DIR/krel"

    DEPMOD_BIN=$(command -v depmod 2>/dev/null || true)
    if [ -z "$DEPMOD_BIN" ]; then
        for cand in /usr/sbin/depmod /sbin/depmod; do
            if [ -x "$cand" ]; then
                DEPMOD_BIN="$cand"
                break
            fi
        done
    fi

    if [ -n "$DEPMOD_BIN" ]; then
        TMP_DEP=$(mktemp -d)
        TMP_MOD_DIR="$TMP_DEP/lib/modules/$KREL"
        mkdir -p "$TMP_MOD_DIR"
        for ko in "$AK3_KO_DIR"/*.ko; do
            ln -s "$(realpath "$ko")" "$TMP_MOD_DIR/$(basename "$ko")"
        done
        : > "$TMP_MOD_DIR/modules.order"
        : > "$TMP_MOD_DIR/modules.builtin"
        SYS_MAP=""
        for sm_cand in "$OUT_BASE"/kernel-*/System.map "$OUT_BASE"/System.map; do
            if [ -f "$sm_cand" ]; then
                SYS_MAP="$sm_cand"
                break
            fi
        done
        if [ -n "$SYS_MAP" ]; then
            DEP_OUT=$("$DEPMOD_BIN" -e -F "$SYS_MAP" -b "$TMP_DEP" "$KREL" 2>&1 || true)
            if [ -n "$DEP_OUT" ]; then
                printf '%s\n' "$DEP_OUT" >&2
                if printf '%s\n' "$DEP_OUT" | grep -q 'needs unknown symbol'; then
                    echo "ERROR: Unresolved kernel symbol(s) detected by depmod -e -F $SYS_MAP!" >&2
                    rm -rf "$TMP_DEP"
                    exit 1
                fi
            fi
        else
            "$DEPMOD_BIN" -b "$TMP_DEP" "$KREL"
        fi

        sed -E 's/(^| )([A-Za-z0-9_.+-]+\.ko)/\1@PREFIX@\2/g' \
            "$TMP_MOD_DIR/modules.dep" > "$AK3_NH_DIR/modules.dep"

        grep -v '^#' "$TMP_MOD_DIR/modules.alias" | sed '/^[[:space:]]*$/d' > "$AK3_NH_DIR/modules.alias" || true

        SOFTDEP_LINES=$(grep -v '^#' "$TMP_MOD_DIR/modules.softdep" | sed '/^[[:space:]]*$/d' || true)
        if [ -n "$SOFTDEP_LINES" ]; then
            printf '%s\n' "$SOFTDEP_LINES" > "$AK3_NH_DIR/modules.softdep"
        fi
        rm -rf "$TMP_DEP"
    else
        echo "  ! depmod not found; filtering staging metadata..." >&2
        awk '
            NR==FNR { want[$1]=1; next }
            {
                t=$0; sub(/:.*/, "", t); sub(/.*\//, "", t);
                if (t in want) {
                    n=split($0, a, " ");
                    out="";
                    for (i=1; i<=n; i++) {
                        sub(/.*\//, "", a[i]);
                        if (i == 1) out = "@PREFIX@" a[i];
                        else out = out " @PREFIX@" a[i];
                    }
                    print out;
                }
            }
        ' "$AK3_NH_DIR/modules.all" "$META_DIR/modules.dep" > "$AK3_NH_DIR/modules.dep"

        awk '
            NR==FNR { m=$1; sub(/\.ko$/, "", m); gsub(/-/, "_", m); want[m]=1; next }
            $1 == "alias" { last=$NF; gsub(/-/, "_", last); if (last in want) print $0 }
        ' "$AK3_NH_DIR/modules.all" "$META_DIR/modules.alias" > "$AK3_NH_DIR/modules.alias"
    fi

    chmod 644 "$AK3_NH_DIR"/modules.* "$AK3_NH_DIR/xiaomi_hold.list" "$AK3_NH_DIR/krel"
    echo "[✓] Staged ${#ALL_STAGED_KOS[@]} modules (${#STAGED_LOAD_KOS[@]} auto-load) into $AK3_NH_DIR"
    exit 0
fi

echo "[*] Copying metadata..."
for f in \
    modules.alias \
    modules.softdep \
    modules.order \
    modules.load \
    modules.load.recovery
do
    if [ -f "$META_DIR/$f" ]; then
        echo "  + $f"
        cp -a "$META_DIR/$f" "$OUT/"
    fi
done

if [ -f "$META_DIR/modules.dep" ]; then
    echo "  + modules.dep (flattened)"
    printf '%s\n' "${ALL_STAGED_KOS[@]}" | awk '
        NR==FNR { want[$1]=1; next }
        {
            t=$0; sub(/:.*/, "", t); sub(/.*\//, "", t);
            if (t in want) {
                n=split($0, a, " ");
                out="";
                for (i=1; i<=n; i++) {
                    sub(/.*\//, "", a[i]);
                    out = (i == 1) ? a[i] : (out " " a[i]);
                }
                print out;
            }
        }
    ' - "$META_DIR/modules.dep" > "$OUT/modules.dep"
fi

if [ ! -f "$OUT/modules.load" ]; then
    printf '%s\n' "${LOADED_LIST[@]}" > "$OUT/modules.load"
    echo "  + modules.load (generated)"
fi

echo "[*] Final contents:"
ls -lh "$OUT"

echo
echo "[*] Creating ZIP..."
(
    cd "$OUT"
    zip -r9 "$ZIP" .
)

echo
echo "[✓] Created:"
echo "$ZIP"

if [ "$DO_UPLOAD" -eq 1 ]; then
    echo
    echo "[*] Uploading to sendit.sh..."
    UPLOAD_URL=$(curl -fsSL -T "$ZIP" https://sendit.sh)
    if [ -z "$UPLOAD_URL" ]; then
        echo "ERROR: Upload failed!" >&2
        exit 1
    fi
    echo "URL: $UPLOAD_URL"
fi

echo
echo "[✓] Done."
