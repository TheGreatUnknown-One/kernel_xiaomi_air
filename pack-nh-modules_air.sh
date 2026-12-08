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

DEP_FILE=$(find "$STAGING" -name modules.dep 2>/dev/null | head -1)
if [ -z "$DEP_FILE" ]; then
    echo "ERROR: modules.dep not found under $STAGING" >&2
    exit 1
fi
META_DIR="$(dirname "$DEP_FILE")"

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
    rm -rf "$OUT"/*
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

# Existing vendor_boot modules to replace when present on the target ROM
VENDOR_BOOT_REPLACE_MODULES=(
    8250_mtk.ko
    adapter_class.ko
    aee_aed.ko
    aee_hangdet.ko
    aee_rs.ko
    arm_dsu_pmu.ko
    blocktag.ko
    bootprof.ko
    bus-parity.ko
    cache-parity.ko
    charger_class.ko
    clk-bringup.ko
    clk-chk-mt6835.ko
    clk-common.ko
    clk-dbg-mt6835.ko
    clk-disable-unused.ko
    clk-fmeter-mt6835.ko
    clk-mt6835-adsp.ko
    clk-mt6835-bus.ko
    clk-mt6835-cam.ko
    clk-mt6835-img.ko
    clk-mt6835-imgsys1.ko
    clk-mt6835-mdpsys.ko
    clk-mt6835-mfgcfg.ko
    clk-mt6835-mmsys.ko
    clk-mt6835-nemi_reg.ko
    clk-mt6835-peri.ko
    clk-mt6835-scp_iic.ko
    clk-mt6835-sramrc_apb.ko
    clk-mt6835-vcodec.ko
    clk-mt6835.ko
    clkbuf.ko
    cmdq-platform-mt6835.ko
    cmdq_helper_inf.ko
    cqhci.ko
    dbgtop-drm.ko
    device-apc-common.ko
    device-apc-mt6835.ko
    dsi_panel_c3v_35_03_0b_hd_vdo.ko
    dsi_panel_c3v_43_02_0a_hd_vdo.ko
    dsi_panel_c3v_43_02_0c_hd_vdo.ko
    dsi_panel_c3v_null_hd_vdo.ko
    emi-mpu.ko
    emi.ko
    extcon-mtk-usb.ko
    extdev_io_class.ko
    fusb304.ko
    i2c-mt65xx.ko
    iommu_debug.ko
    iommu_secure.ko
    iommu_test.ko
    irq-dbg.ko
    leds-mtk-disp.ko
    leds-mtk-pwm.ko
    leds-mtk.ko
    load_track.ko
    log_store.ko
    mcDrvModule.ko
    mediatek-cpufreq-hw.ko
    mediatek-drm-gateic.ko
    mediatek-drm-panel-drv.ko
    mediatek-drm.ko
    mitee.ko
    mmprofile.ko
    mmqos-common.ko
    mmqos-mt6835.ko
    monitor_hang.ko
    mrdump.ko
    mt6315-regulator.ko
    mt6375-adc.ko
    mt6375-auxadc.ko
    mt6375-battery.ko
    mt6375.ko
    mt6377-battery.ko
    mt6377-clkbuf.ko
    mt6377-regulator.ko
    mt6577_auxadc.ko
    mt6835_dcm.ko
    mtk-cmdq-drv-ext.ko
    mtk-cqdma.ko
    mtk-dvfsrc-devfreq.ko
    mtk-dvfsrc-helper.ko
    mtk-dvfsrc-regulator.ko
    mtk-dvfsrc.ko
    mtk-emi.ko
    mtk-icc-core.ko
    mtk-kpd.ko
    mtk-mbox-mailbox.ko
    mtk-mmc-dbg.ko
    mtk-mmc.ko
    mtk-mmdvfs-debug.ko
    mtk-mmdvfs-ftrace.ko
    mtk-mmdvfs-v3.ko
    mtk-mmdvfs.ko
    mtk-mminfra-debug.ko
    mtk-mminfra-imax.ko
    mtk-mml.ko
    mtk-pm-domain-disable-unused.ko
    mtk-pmic-keys.ko
    mtk-pmic-wrap.ko
    mtk-scpsys-bringup.ko
    mtk-scpsys-mt6835.ko
    mtk-scpsys.ko
    mtk-smi-dbg.ko
    mtk-smi.ko
    mtk-socinfo.ko
    mtk-spmi-pmic-adc.ko
    mtk-spmi-pmic.ko
    mtk-swpm-perf-arm-pmu.ko
    mtk-uart-apdma.ko
    mtk_charger_algorithm_class.ko
    mtk_charger_framework.ko
    mtk_chg_type_det.ko
    mtk_dcm.ko
    mtk_disp_notify.ko
    mtk_dramc.ko
    mtk_iommu.ko
    mtk_panel_ext.ko
    mtk_pd_adapter.ko
    mtk_pd_charging.ko
    mtk_printk_ctrl.ko
    mtk_slbc.ko
    mtk_sync.ko
    mtk_wdt.ko
    mtu3.ko
    mux_switch.ko
    nvmem_mtk-devinfo.ko
    panel-alpha-jdi-nt36672e-cphy-vdo-no-dsc.ko
    panel-alpha-jdi-nt36672e-cphy-vdo-wo-dsc-60hz.ko
    panel-alpha-jdi-nt36672e-cphy-vdo-wo-dsc-hfp.ko
    panel-alpha-jdi-nt36672e-vdo-120hz-6382.ko
    panel-alpha-jdi-nt36672e-vdo-60hz.ko
    panel-truly-nt35595-cmd.ko
    panel-truly-td4330-cmd.ko
    panel-truly-td4330-vdo.ko
    pd-chk-mt6835.ko
    pd_dbg_info.ko
    phy-mtk-tphy.ko
    phy-mtk-ufs.ko
    pidmap.ko
    pinctrl-mt6835.ko
    pinctrl-mtk-common-v2_debug.ko
    pinctrl-mtk-v2.ko
    powerhal_cpu_ctrl.ko
    ps5169.ko
    pwm-mtk-disp.ko
    reboot-mode.ko
    regmap-spmi.ko
    regulator-vibrator.ko
    reset-ti-syscon.ko
    rpmb-mtk.ko
    rpmb.ko
    rt4831a_drv.ko
    rt5133-regulator.ko
    rt_pd_manager.ko
    rtc-mt6685.ko
    sc8989x_charger.ko
    sec-rng.ko
    sec.ko
    simtray.ko
    spi-mt65xx.ko
    spi_slave.ko
    spmi-mtk-mpu.ko
    spmi-mtk-pmif.ko
    syscon-reboot-mode.ko
    system_heap.ko
    tcpc_class.ko
    tcpc_rt1711h.ko
    tcpci_late_sync.ko
    tee.ko
    teeperf.ko
    timer-mediatek.ko
    tinysys-scmi.ko
    uarthub_drv.ko
    ufs-mediatek-dbg.ko
    ufs-mediatek-mod.ko
    uload_ind.ko
    usb_boost.ko
    usb_meta.ko
    vcp_status.ko
    xhci-mtk-hcd-v2.ko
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

echo "[*] Copying modules..."
MISSING_REQUIRED=0
LOADED_LIST=()
STAGED_LOAD_KOS=()
ALL_STAGED_KOS=()

for mod in "${MODULES[@]}"; do
    found=$(find "$DIST" -maxdepth 2 -name "$mod" 2>/dev/null | head -1)
    if [ -n "$found" ]; then
        echo "  + $(basename "$found")"
        cp -a "$found" "$COPY_DEST/"
        chmod 644 "$COPY_DEST/$(basename "$found")"
        LOADED_LIST+=("${mod%.ko}")
        STAGED_LOAD_KOS+=("$mod")
        ALL_STAGED_KOS+=("$mod")
    else
        echo "  ! Missing required module: $mod" >&2
        MISSING_REQUIRED=$((MISSING_REQUIRED + 1))
    fi
done

for mod in "${OPTIONAL_MODULES[@]}"; do
    found=$(find "$DIST" -maxdepth 2 -name "$mod" 2>/dev/null | head -1)
    if [ -n "$found" ]; then
        echo "  + $(basename "$found") (optional)"
        cp -a "$found" "$COPY_DEST/"
        chmod 644 "$COPY_DEST/$(basename "$found")"
        LOADED_LIST+=("${mod%.ko}")
        STAGED_LOAD_KOS+=("$mod")
        ALL_STAGED_KOS+=("$mod")
    fi
done

if [ -n "$AK3_DIR" ]; then
    for mod in "${GPU_THERMAL_MODULES[@]}"; do
        found=$(find "$DIST" -maxdepth 2 -name "$mod" 2>/dev/null | head -1)
        if [ -n "$found" ]; then
            echo "  + $(basename "$found") (gpu/thermal)"
            cp -a "$found" "$COPY_DEST/"
            chmod 644 "$COPY_DEST/$(basename "$found")"
            STAGED_LOAD_KOS+=("$mod")
            ALL_STAGED_KOS+=("$mod")
        else
            echo "  ! Missing GPU/thermal module: $mod" >&2
            MISSING_REQUIRED=$((MISSING_REQUIRED + 1))
        fi
    done

    for mod in "${VENDOR_BOOT_REPLACE_MODULES[@]}"; do
        found=$(find "$DIST" -maxdepth 2 -name "$mod" 2>/dev/null | head -1)
        if [ -n "$found" ]; then
            cp -a "$found" "$COPY_DEST/"
            chmod 644 "$COPY_DEST/$(basename "$found")"
            ALL_STAGED_KOS+=("$mod")
        fi
    done
    echo "  + Staged ${#ALL_STAGED_KOS[@]} total built modules for AnyKernel3"
fi

if [ "$MISSING_REQUIRED" -gt 0 ]; then
    echo "ERROR: $MISSING_REQUIRED required module(s) missing from $DIST" >&2
    exit 1
fi

if [ -n "$AK3_DIR" ]; then
    echo "[*] Generating AnyKernel3 module metadata..."
    printf '%s\n' "${STAGED_LOAD_KOS[@]}" > "$AK3_NH_DIR/modules.load"
    printf '%s\n' "${ALL_STAGED_KOS[@]}" > "$AK3_NH_DIR/modules.all"
    printf '%s\n' "${XIAOMI_ABI_HOLD_MODULES[@]}" > "$AK3_NH_DIR/xiaomi_hold.list"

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
        "$DEPMOD_BIN" -b "$TMP_DEP" "$KREL"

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

    chmod 644 "$AK3_NH_DIR"/modules.* "$AK3_NH_DIR/xiaomi_hold.list"
    echo "[✓] Staged ${#ALL_STAGED_KOS[@]} modules (${#STAGED_LOAD_KOS[@]} auto-load) into $AK3_NH_DIR"
    exit 0
fi

echo "[*] Copying metadata..."
for f in \
    modules.alias \
    modules.dep \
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
