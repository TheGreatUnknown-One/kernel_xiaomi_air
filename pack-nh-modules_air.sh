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
        -h|--help)
            echo "Usage: $0 [--no-upload] [--zip <output.zip>]"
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

mkdir -p "$OUT" "$(dirname "$ZIP")"

echo "[*] Cleaning output..."
rm -rf "$OUT"/*
rm -f "$ZIP"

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

echo "[*] Copying modules..."
MISSING_REQUIRED=0
LOADED_LIST=()

for mod in "${MODULES[@]}"; do
    found=$(find "$DIST" -maxdepth 2 -name "$mod" 2>/dev/null | head -1)
    if [ -n "$found" ]; then
        echo "  + $(basename "$found")"
        cp -a "$found" "$OUT/"
        LOADED_LIST+=("${mod%.ko}")
    else
        echo "  ! Missing required module: $mod" >&2
        MISSING_REQUIRED=$((MISSING_REQUIRED + 1))
    fi
done

for mod in "${OPTIONAL_MODULES[@]}"; do
    found=$(find "$DIST" -maxdepth 2 -name "$mod" 2>/dev/null | head -1)
    if [ -n "$found" ]; then
        echo "  + $(basename "$found") (optional)"
        cp -a "$found" "$OUT/"
        LOADED_LIST+=("${mod%.ko}")
    fi
done

if [ "$MISSING_REQUIRED" -gt 0 ]; then
    echo "ERROR: $MISSING_REQUIRED required NetHunter module(s) missing from $DIST" >&2
    exit 1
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
